extends Node
## Net autoload — matchmaker client (WebSocket), ENet rooms and lobby sync.
##
## Flow (online):  connect_matchmaker -> queue_match -> [you_are_host opens an
## ENet server + host_ready] -> match info -> connect ENet -> lobby -> start_match.
## Flow (LAN):     host_game(ip) / join_game(ip) -> lobby -> start_match.

signal connection_changed(connected: bool)
signal queue_update(position: int, players: int, target: int)
signal match_found(info: Dictionary)
signal lobby_changed()
signal matchmaking_error(reason: String)
signal match_starting(config: Dictionary)

enum Role { OFFLINE, HOST, CLIENT }

const AI_NAMES := ["AJ", "Dre", "Kev", "Rook", "Sly", "Zae", "Moe", "Tee", "Bo"]
const CONNECT_TIMEOUT := 7.0

var player_name := "Player"
var team_size := 3          # 1 = 1v1, 2 = 2v2, 3 = 3v3
var matchmaker_url := "ws://127.0.0.1:8080"
var queued := false
var room_info: Dictionary = {}
var role: int = Role.OFFLINE

var _ws := WebSocketPeer.new()
var _ws_on := false
var _ws_t := 0.0
var _ws_url := ""
var _handshook := false
var _sent_hello := false
var _peers: Dictionary = {}          # ENet peer id -> display name
var _bound := false
var _hosting_enet := false

# ------------------------------------------------------------------ state

func is_host() -> bool:
	return role != Role.CLIENT

func is_online() -> bool:
	return role != Role.OFFLINE

func my_id() -> int:
	if role == Role.OFFLINE:
		return 1
	return multiplayer.get_unique_id()

func set_player_name(n: String) -> void:
	player_name = n.strip_edges().left(18)
	if player_name.is_empty():
		player_name = "Player"
	# keep the lobby in sync if we are already in a room
	if role == Role.HOST:
		_peers[1] = player_name
		_broadcast_lobby()
	elif role == Role.CLIENT and multiplayer.multiplayer_peer != null:
		rpc_id(1, "register_name", player_name)

# ------------------------------------------------------------------ matchmaker

func connect_matchmaker(url := "") -> void:
	if not url.is_empty():
		matchmaker_url = url
	_ws_url = matchmaker_url
	_ws = WebSocketPeer.new()
	var err := _ws.connect_to_url(_ws_url)
	if err != OK:
		matchmaking_error.emit("Could not reach %s" % _ws_url)
		connection_changed.emit(false)
		return
	_ws_on = true
	_ws_t = 0.0
	_handshook = false
	_sent_hello = false

func disconnect_matchmaker() -> void:
	_ws_on = false
	_handshook = false
	_sent_hello = false
	queued = false
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.close()
	connection_changed.emit(false)

func queue_match(count := 6) -> void:
	if not _handshook:
		matchmaking_error.emit("Not connected to the matchmaker")
		return
	_send_ws({"type": "queue", "count": int(count), "min": 2})
	queued = true
	queue_update.emit(0, 0, int(count))

func cancel_queue() -> void:
	queued = false
	if _handshook:
		_send_ws({"type": "cancel"})
	queue_update.emit(0, 0, 6)

func _send_ws(d: Dictionary) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(d))

func _process(delta: float) -> void:
	if not _ws_on:
		return
	_ws.poll()
	_ws_t += delta
	var st := _ws.get_ready_state()
	match st:
		WebSocketPeer.STATE_OPEN:
			if not _sent_hello:
				_sent_hello = true
				_send_ws({"type": "hello", "name": player_name, "version": "1.0"})
			while _ws.get_available_packet_count() > 0:
				var pkt := _ws.get_packet()
				var parsed = JSON.parse_string(pkt.get_string_from_utf8())
				if parsed is Dictionary:
					_on_ws(parsed)
		WebSocketPeer.STATE_CLOSED:
			var code := _ws.get_close_code()
			_ws_on = false
			_handshook = false
			_sent_hello = false
			queued = false
			if code <= 0 and _ws_t < CONNECT_TIMEOUT:
				matchmaking_error.emit("Matchmaker unreachable")
			connection_changed.emit(false)
		_:
			if _ws_t > CONNECT_TIMEOUT:
				_ws_on = false
				_ws.close()
				matchmaking_error.emit("Matchmaker timed out")
				connection_changed.emit(false)

func _on_ws(m: Dictionary) -> void:
	match String(m.get("type", "")):
		"welcome":
			_handshook = true
			connection_changed.emit(true)
		"queued":
			queued = true
			queue_update.emit(int(m.get("position", 0)), int(m.get("players", 0)), int(m.get("target", 6)))
		"you_are_host":
			room_info = {"room": String(m.get("room", ""))}
			var port := int(m.get("port", 7777))
			if _open_enet_server(port):
				_send_ws({"type": "host_ready", "port": port})
			else:
				matchmaking_error.emit("Could not open game port %d" % port)
				_send_ws({"type": "cancel"})
		"match":
			queued = false
			room_info = m
			match_found.emit(m)
			if role != Role.HOST:
				var ip := String(m.get("host", "127.0.0.1"))
				var port := int(m.get("port", 7777))
				if not join_game(ip, port):
					matchmaking_error.emit("Could not join %s:%d" % [ip, port])
		"match_cancelled":
			queued = false
			matchmaking_error.emit(String(m.get("reason", "Room closed")))
		"error":
			matchmaking_error.emit(String(m.get("reason", "Matchmaker error")))
		"pong":
			pass

# ------------------------------------------------------------------ ENet room

func host_game(port := 7777) -> String:
	if not _open_enet_server(port):
		return ""
	_peers = {"1": player_name}
	_broadcast_lobby()
	return local_ip()

func join_game(ip: String, port := 7777) -> bool:
	var e := ENetMultiplayerPeer.new()
	if e.create_client(ip, port) != OK:
		return false
	_bind_multiplayer()
	multiplayer.multiplayer_peer = e
	role = Role.CLIENT
	_peers = {"1": "??"}
	lobby_changed.emit()
	return true

func _open_enet_server(port: int) -> bool:
	var e := ENetMultiplayerPeer.new()
	if e.create_server(port, 8) != OK:
		return false
	_bind_multiplayer()
	multiplayer.multiplayer_peer = e
	role = Role.HOST
	_hosting_enet = true
	_peers = {"1": player_name}
	_try_upnp(port)
	lobby_changed.emit()
	return true

func _bind_multiplayer() -> void:
	if _bound:
		return
	_bound = true
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

func _on_peer_connected(id: int) -> void:
	if role == Role.HOST:
		_peers[str(id)] = "Player%d" % id
		_broadcast_lobby()
	lobby_changed.emit()

func _on_peer_disconnected(id: int) -> void:
	_peers.erase(str(id))
	if role == Role.HOST:
		_broadcast_lobby()
	lobby_changed.emit()

func _on_connected_to_server() -> void:
	if player_name != "":
		rpc_id(1, "register_name", player_name)
	lobby_changed.emit()

func _on_connection_failed() -> void:
	matchmaking_error.emit("Connection failed")
	leave_game()
	lobby_changed.emit()

func _on_server_disconnected() -> void:
	matchmaking_error.emit("Host closed the room")
	leave_game()
	lobby_changed.emit()

func leave_game() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer = null
	role = Role.OFFLINE
	_peers = {}
	_hosting_enet = false
	lobby_changed.emit()

func lobby_peers() -> Array:
	var out := []
	for k in _peers.keys():
		out.append({"id": int(String(k)), "name": String(_peers[k])})
	out.sort_custom(func(a, b): return int(a["id"]) < int(b["id"]))
	return out

func is_ready_to_start() -> bool:
	return role == Role.HOST and _peers.size() >= 2

func peer_count() -> int:
	return _peers.size()

# ------------------------------------------------------------------ lobby RPCs

@rpc("any_peer", "call_remote", "reliable")
func register_name(n: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	_peers[str(id)] = str(n).left(18)
	_broadcast_lobby()

func _broadcast_lobby() -> void:
	if role != Role.HOST:
		return
	if multiplayer.multiplayer_peer == null:
		return
	rpc("sync_lobby", _peers)

@rpc("authority", "call_remote", "reliable")
func sync_lobby(names: Dictionary) -> void:
	_peers = names
	lobby_changed.emit()

## Host: lock the roster and tell everyone to load the match scene.
func start_match() -> void:
	if role != Role.HOST:
		return
	var config := _build_roster()
	_send_start(config)

func _send_start(config: Dictionary) -> void:
	match_starting.emit(config)
	if role == Role.HOST and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty():
		rpc("start_match_rpc", config)

@rpc("authority", "call_remote", "reliable")
func start_match_rpc(config: Dictionary) -> void:
	match_starting.emit(config)

## Slot 0..N, alternating teams; humans first, remaining slots filled with AI.
func _build_roster() -> Dictionary:
	var humans := []
	for p in lobby_peers():
		humans.append(p)
	var total := clampi(team_size, 1, 3) * 2
	var roster := []
	var i := 0
	for h in humans:
		if i >= total:
			break
		roster.append({"peer": int(h["id"]), "team": i % 2, "name": String(h["name"])})
		i += 1
	while i < total:
		roster.append({"peer": 0, "team": i % 2, "name": AI_NAMES[i % AI_NAMES.size()]})
		i += 1
	return {"mode": "online", "room": String(room_info.get("room", "")), "team_size": team_size, "roster": roster}

# ------------------------------------------------------------------ helpers

func local_ip() -> String:
	for a in IP.get_local_addresses():
		if ":" in a:
			continue                       # IPv6: skip, lan hosts use IPv4
		if a.begins_with("127."):
			continue
		if a.begins_with("192.168.") or a.begins_with("10."):
			return a
		if a.begins_with("172."):
			return a
	return "127.0.0.1"

func _try_upnp(port: int) -> void:
	# Best effort: open the port on the router so friends can join online.
	var u := UPNP.new()
	if u.discover(1500, 2, "239.255.255.250") != OK:
		return
	var ext := u.get_gateway()
	if ext == null or not ext.is_valid_gateway():
		return
	ext.add_port_mapping(port, port, "streetball3s", "UDP", 0)

## Test helper used by headless smoke tests.
func reset_for_test() -> void:
	disconnect_matchmaker()
	leave_game()
