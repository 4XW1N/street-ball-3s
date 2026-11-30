extends Node
## Game autoload: input map, shared config, scene flow, debug helpers.

const SCENE_MENU := "res://scenes/main_menu.tscn"
const SCENE_LOBBY := "res://scenes/lobby.tscn"
const SCENE_MATCH := "res://scenes/match.tscn"

## Match rules shared by every peer.
const RULES := {
	"target_score": 21,
	"win_by": 2,
	"max_score": 28,
	"shot_clock": 14.0,
	"check_time": 1.1,
	"period_time": 0.0,  # 0 = untimed, play to target score
}

var settings := {
	"volume": 0.75,
	"show_fps": false,
	"camera_shake": true,
}

## Filled in by the lobby before a match starts.
## { mode: "online"|"lan"|"offline", room: String, roster: [ {peer:int, team:int, name:String} x6 ] }
var match_config := {}

var _shot_path := ""
var touch := false

func _ready() -> void:
	_build_input_map()
	touch = OS.has_feature("mobile")
	_handle_debug_args()
	if _shot_path != "":
		# Take a screenshot shortly after the game is up, then quit.
		get_tree().create_timer(_shot_at).timeout.connect(_take_shot)
	if _quick:
		call_deferred("start_offline")
	if _lanhost:
		call_deferred("_lan_host")
	if _find:
		call_deferred("_find_match")

## Green-release-window assertions for --test_shot; exits 0/1.
func _shot_test() -> void:
	var fails := 0
	var prev := 99.0
	for d in [1.0, 5.0, 10.0, 15.0, 20.0, 24.0, 28.0, 34.0]:
		var h := Player.green_half(d)
		if h > prev + 0.0001:
			print("FAIL: green_half grew at d=", d, " (", h, " > ", prev, ")")
			fails += 1
		prev = h
	if Player.green_half(1.0) < 0.30:
		print("FAIL: rim window too small: ", Player.green_half(1.0))
		fails += 1
	if Player.green_half(34.0) < 0.069:
		print("FAIL: deep window vanished: ", Player.green_half(34.0))
		fails += 1
	for d in [1.0, 10.0, 24.0, 30.0]:
		if not Player.in_green(Player.SWEET, d):
			print("FAIL: SWEET not green at d=", d)
			fails += 1
		if Player.in_green(0.0, d):
			print("FAIL: charge 0 green at d=", d)
			fails += 1
	if Player.in_green(1.0, 24.0):
		print("FAIL: full charge green from 24 ft")
		fails += 1
	print("window: rim +-", snappedf(Player.green_half(1.0), 0.01),
		"  27ft +-", snappedf(Player.green_half(27.0), 0.01))
	print("shot test: ", ("FAIL x%d" % fails) if fails > 0 else "OK")
	get_tree().quit(1 if fails > 0 else 0)

func _find_match() -> void:
	Net.connection_changed.connect(func(ok: bool):
		if ok:
			# test hook: queue for just 2 players so a match forms immediately
			Net.queue_match(2)
			print("[GAME] queued for a match")
		else:
			print("[GAME] matchmaker unreachable"))
	Net.connect_matchmaker()
	print("[GAME] connecting to matchmaker at ", Net.matchmaker_url)

func _lan_host() -> void:
	var ip := Net.host_game(7777)
	print("[GAME] lan host ip=", ip)
	go(SCENE_LOBBY)

# ---------------------------------------------------------------- input map

func _build_input_map() -> void:
	_bind("move_left", [KEY_A, KEY_LEFT])
	_bind("move_right", [KEY_D, KEY_RIGHT])
	_bind("move_up", [KEY_W, KEY_UP])
	_bind("move_down", [KEY_S, KEY_DOWN])
	_bind("sprint", [KEY_SHIFT])
	_bind("shoot", [KEY_SPACE])
	_bind("pass", [KEY_E])
	_bind("btn_j", [KEY_J])       # J: steal / crossover (context) / euro chord
	_bind("btn_l", [KEY_L])       # L: drive / euro chord
	_bind("trick_step", [KEY_K])
	_bind("trick_spin", [KEY_I])
	_bind("trick_back", [KEY_U])
	_bind("switch", [KEY_Q, KEY_TAB])
	_bind("pause", [KEY_ESCAPE])
	_bind("debug", [KEY_F3])
	_bind("screenshot", [KEY_F12])
	# Mouse shoot alternative.
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("shoot", mb)

func _bind(action: String, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)

# ---------------------------------------------------------------- scene flow

func go(path: String) -> void:
	var where := ""
	for f in get_stack():
		where += "%s:%s " % [String(f.get("function", "?")), String(f.get("source", "?")).get_file()]
	print("[GAME] go -> ", path, "   from: ", where)
	get_tree().change_scene_to_file(path)

func is_offline() -> bool:
	return match_config.is_empty() or String(match_config.get("mode", "offline")) == "offline"

## Quick game: local player + AI ballers, straight into the match.
## team_size: 1 = 1v1, 2 = 2v2, 3 = 3v3 (default).
func start_offline(team_size := 3) -> void:
	team_size = clampi(team_size, 1, 3)
	var names := ["DRE", "KEV", "AJ", "ROOK", "SLY"]
	var roster := [{"peer": 1, "team": 0, "name": Net.player_name}]
	var n := 0
	while roster.size() < team_size * 2:
		var team := int(roster.size()) % 2
		roster.append({"peer": 0, "team": team, "name": names[n % names.size()]})
		n += 1
	match_config = {
		"mode": "offline",
		"room": "",
		"team_size": team_size,
		"roster": roster,
	}
	Net.leave_game()
	go(SCENE_MATCH)

## True when this peer owns the simulation (host runs the authoritative sim).
func is_host() -> bool:
	return Net.is_host()

# ---------------------------------------------------------------- debug

func _handle_debug_args() -> void:
	var args := OS.get_cmdline_user_args()
	print("[GAME] user args: ", args)
	for a in args:
		if a.begins_with("--shot="):
			_shot_path = a.trim_prefix("--shot=")
		if a.begins_with("--shot_at="):
			_shot_at = maxf(0.2, float(a.trim_prefix("--shot_at=")))
		if a.begins_with("--shots="):
			_shots_left = maxi(1, int(a.trim_prefix("--shots=")))
		if a.begins_with("--shot_every="):
			_shot_every = maxf(0.1, float(a.trim_prefix("--shot_every=")))
		if a == "--quick":
			# launch straight into an offline 3s for automated testing
			_quick = true
		if a.begins_with("--mode="):
			_mode = clampi(int(a.trim_prefix("--mode=")), 1, 3)
		if a == "--walk":
			# hold move_right for 1.5s after kickoff, then report distance moved
			_walk = true
		if a == "--lanhost":
			# open a LAN room and land in the lobby (for screenshots/tests)
			_lanhost = true
		if a == "--find":
			# connect to the matchmaker and queue up (e2e test)
			_find = true
		if a == "--keys":
			# exercise the new control scheme in order and report states
			_keys = true
		if a.begins_with("--name="):
			Net.player_name = a.trim_prefix("--name=").left(18)
		if a == "--touch":
			# force the on-screen controls (desktop test)
			touch = true
		if a == "--no_touch":
			touch = false
		if a == "--test_shot":
			# assert the green release window, then exit 0/1 (CI)
			call_deferred("_shot_test")

var _quick := false
var _find := false
var _keys := false
var _keys_t := 0.0
var _keys_step := 0
var _shot_at := 1.6
var _shots_left := 1
var _shot_n := 0
var _shot_every := 1.0
var _walk := false
var _lanhost := false
var _mode := 0
var _walk_state := 0
var _walk_t := 0.0
var _walk_p0 := Vector2.ZERO

func _current_match():
	var cs := get_tree().current_scene
	if cs != null and cs.has_method("local_player"):
		return cs
	return null

## Scripted test of the control scheme: J (cross/steal), L (drive),
## J+L chord (euro step), K (stepback) — printing the resulting state.
func _run_keys() -> void:
	match _keys_step:
		0:
			# wait for live play, then make sure our baller holds the ball
			if _keys_t > 8.0:
				print("[KEYS] never reached LIVE")
				get_tree().quit()
				return
			var m = _current_match()
			if m != null and m.phase == m.Phase.LIVE and m.local_player() != null:
				if not m.local_player().has_ball:
					m._catch(m.local_player())
				_keys_step = 1
		1:
			if _keys_t > 3.0:
				Input.action_press("btn_j")
				_keys_step = 2
		2:
			if _keys_t > 3.15:
				Input.action_release("btn_j")
				_keys_step = 3
		3:
			if _keys_t > 3.2:
				_report_keys("J")
				_keys_step = 4
		4:
			if _keys_t > 4.0:
				Input.action_press("btn_l")
				_keys_step = 5
		5:
			if _keys_t > 4.15:
				Input.action_release("btn_l")
				_keys_step = 6
		6:
			if _keys_t > 4.2:
				_report_keys("L")
				_keys_step = 7
		7:
			if _keys_t > 5.0:
				Input.action_press("btn_j")
				_keys_step = 8
		8:
			if _keys_t > 5.08:
				Input.action_press("btn_l")
				_keys_step = 9
		9:
			if _keys_t > 5.2:
				Input.action_release("btn_j")
				Input.action_release("btn_l")
				_keys_step = 10
		10:
			if _keys_t > 5.35:
				_report_keys("J+L chord")
				_keys_step = 11
		11:
			if _keys_t > 6.0:
				Input.action_press("trick_step")
				_keys_step = 12
		12:
			if _keys_t > 6.15:
				Input.action_release("trick_step")
				_keys_step = 13
		13:
			if _keys_t > 6.25:
				_report_keys("K")
				_keys_step = 14
		14:
			if _keys_t > 6.6:
				print("[KEYS] done")
				get_tree().quit()

const _STATE_NAMES := ["RUN", "CHARGE", "RELEASE", "PASS", "TRICK", "STUN", "JUMP", "STEAL", "DUNK", "LAYUP"]

func _report_keys(label: String) -> void:
	var m = _current_match()
	if m == null or m.local_player() == null:
		print("[KEYS] ", label, ": no local player")
		return
	var p = m.local_player()
	var sname: String = _STATE_NAMES[clampi(p.state, 0, _STATE_NAMES.size() - 1)]
	var extra := ""
	if p.state == Player.S.TRICK:
		var def = Player.TRICKS.get(p.trick_id, {})
		extra = " " + String(def.get("name", "?"))
	print("[KEYS] %-10s state=%s%s  ball=%s  pos=(%.1f, %.1f)" % [
		label, sname, extra, str(p.has_ball), p.pos.x, p.pos.y])

func _take_shot() -> void:
	var cs := get_tree().current_scene
	print("[GAME] shot; current_scene=", cs.name if cs != null else "null",
		" path=", cs.scene_file_path if cs != null else "")
	if cs != null:
		var names := []
		for c in cs.get_children():
			names.append(c.name)
		print("[GAME] menu children: ", names)
	print("[GAME] all root: ", get_tree().root.get_children().map(func(n): return n.name))
	var img := get_viewport().get_texture().get_image()
	_shot_n += 1
	if _shots_left > 1:
		# burst mode: index each frame so one run can catch a short-lived
		# moment (e.g. the shot meter mid-charge)
		img.save_png("%s_%02d.png" % [_shot_path.get_basename(), _shot_n])
	else:
		img.save_png(_shot_path)
	_shots_left -= 1
	if _shots_left > 0:
		get_tree().create_timer(_shot_every).timeout.connect(_take_shot)
	else:
		get_tree().quit()

func _process(delta: float) -> void:
	if _keys:
		_keys_t += delta
		_run_keys()
	if _walk:
		_walk_t += delta
		if _walk_state == 0 and _walk_t > 2.5:
			var m = _current_match()
			if m != null and m.local_player() != null:
				_walk_p0 = m.local_player().pos
				Input.action_press("move_right")
				_walk_state = 1
				print("[WALK] start at ", _walk_p0)
		elif _walk_state == 1 and _walk_t > 4.0:
			Input.action_release("move_right")
			var m2 = _current_match()
			if m2 != null and m2.local_player() != null:
				var p1: Vector2 = m2.local_player().pos
				print("[WALK] end at ", p1, "  distance=", snappedf(_walk_p0.distance_to(p1), 0.01))
			else:
				print("[WALK] no local player at end")
			_walk_state = 2
		elif _walk_state == 2 and _walk_t > 4.2:
			get_tree().quit()
	if Input.is_action_just_pressed("screenshot"):
		var img := get_viewport().get_texture().get_image()
		img.save_png("/tmp/opencode/shot_%d.png" % Time.get_ticks_msec())
	if Input.is_action_just_pressed("debug"):
		settings.show_fps = not settings.show_fps
