class_name Match
extends Node3D
## Authoritative half-court 3s match: rules, possession, tricks, shots and
## network sync. The host simulates everyone; clients predict their own baller.
## Sim nodes are plain Nodes; Arena3D / Player3D / Ball3D / FX3D render them.

enum Phase { CHECK, LIVE, GAMEOVER }

const SNAP_RATE := 1.0 / 20.0
const MOVE_RATE := 1.0 / 30.0
const INTERP_DELAY := 0.09

var phase: int = Phase.CHECK
var score := [0, 0]
var clock := 0.0
var shot_clock := 14.0
var winner := 0
var paused := false
var intro_t := 0.0
var banner := {"text": "", "color": Color.WHITE, "t": 0.0, "dur": 1.0}

var players: Array[Player] = []
var ais: Array = []
var views: Array = []
var ball: Ball = null
var ball_view = null
var fx = null
var hud = null
var cam: Camera3D = null
var _cam_pos := Vector3(Court.W / 2.0, 27.0, 63.0)

var local_idx := -1
var local_input := InputState.new()

var _host := false
var _started := false
var _wait_t := 0.0
var _ready_peers: Dictionary = {}
var _check_t := 0.0
var _last_touch_team := 0
var _active_shot: Dictionary = {}
var _active_pass: Dictionary = {}
var _call_t := 0.0
var _call_by := -1
var _rng := RandomNumberGenerator.new()

var _human_input: Dictionary = {}
var _snaps: Array = []
var _send_t := 0.0
var _move_t := 0.0
var _out_events: Array[int] = []

func _ready() -> void:
	_rng.seed = 20261129
	_host = Net.is_host()

	var ap := load("res://scripts/visual/arena3d.gd")
	if ap != null:
		add_child(ap.new())

	cam = Camera3D.new()
	cam.fov = 44.0
	cam.near = 0.3
	cam.far = 400.0
	cam.position = _cam_pos
	add_child(cam)
	cam.look_at(Vector3(Court.W / 2.0, 5.0, 18.0))
	cam.current = true

	var fxp := load("res://scripts/visual/fx3d.gd")
	if fxp != null:
		fx = fxp.new()
		add_child(fx)

	ball = load("res://scripts/match/ball.gd").new()
	ball.colors = Models.ball_style()
	add_child(ball)

	var bvp := load("res://scripts/visual/ball3d.gd")
	if bvp != null:
		ball_view = bvp.new()
		ball_view.setup(ball)
		add_child(ball_view)

	_spawn_roster()

	var hp := load("res://scripts/match/hud.gd")
	if hp != null:
		hud = hp.new()
		hud.match_ref = self
		# HUD lives on its own canvas layer so the game camera can't move it.
		var layer := CanvasLayer.new()
		layer.layer = 20
		layer.add_child(hud)
		add_child(layer)

	# Thumbstick + action buttons for touch devices, above the HUD.
	if Game.touch:
		var tcp := load("res://scripts/match/touch_controls.gd")
		if tcp != null:
			var tc = tcp.new()
			tc.match_ref = self
			var tlayer := CanvasLayer.new()
			tlayer.layer = 21
			tlayer.add_child(tc)
			add_child(tlayer)

	ball.players = players
	_layout(0, _closest_to(0, Court.CHECK))
	start_check(0)

	if _host:
		if not Net.is_online():
			_started = true
		else:
			_wait_t = 8.0
	else:
		rpc_id(1, "ready_in_match")

func _spawn_roster() -> void:
	var ts := clampi(int(Game.match_config.get("team_size", 3)), 1, 3)
	var roster: Array = Game.match_config.get("roster", [])
	if roster.is_empty():
		roster = []
		for i in ts * 2:
			roster.append({"peer": 1 if i == 0 else 0, "team": i % 2, "name": "YOU" if i == 0 else "AI"})
	var mp := load("res://scripts/visual/models.gd")
	var n := maxi(roster.size(), ts * 2)
	for i in n:
		var e: Dictionary = roster[i] if i < roster.size() else {"peer": 0, "team": i % 2, "name": "AI"}
		var p = load("res://scripts/match/player.gd").new()
		var team := int(e.get("team", i % 2))
		var pal: Dictionary = mp.player_colors(i, team) if mp != null else {"kit": Color.BLUE, "alt": Color.WHITE, "skin": Color(0.8, 0.6, 0.45), "hair": Color(0.1, 0.1, 0.1), "shoe": Color.WHITE, "accent": Color.BLUE}
		p.setup(i, team, int(e.get("peer", 0)), String(e.get("name", "AI")), pal)
		p.pos = Vector2(10 + i * 6, 35 if team == 0 else 15)
		add_child(p)
		players.append(p)
		var vpp := load("res://scripts/visual/player3d.gd")
		if vpp != null:
			var v = vpp.new()
			v.setup(p)
			add_child(v)
			views.append(v)
		if int(e.get("peer", 0)) == Net.my_id():
			local_idx = i
			p.is_local_player = true
		elif int(e.get("peer", 0)) == 0 and _host:
			var brain = load("res://scripts/match/ai.gd").new()
			brain.setup(p, self, i)
			ais.append(brain)

# ------------------------------------------------------------------ frame

func _process(delta: float) -> void:
	for i in players.size():
		if i < views.size():
			views[i].sync_from(delta)
	if ball_view != null:
		ball_view.sync_from()
	_camera(delta)

## Broadcast camera: sits high behind the half-court line and eases towards
## wherever the ball is, with a little screen shake on big plays.
func _camera(dt: float) -> void:
	if cam == null:
		return
	var bx := Court.W * 0.5
	var bz := 24.0
	if ball != null:
		bx = ball.pos.x
		bz = ball.pos.y
	var want := Vector3(clampf(bx, 12.0, 38.0), 27.0, 63.0)
	_cam_pos = _cam_pos.lerp(want, clampf(dt * 2.4, 0.0, 1.0))
	var shake := Vector3.ZERO
	if fx != null and fx.shake_amt > 0.0:
		shake = Vector3(randf_range(-1, 1), randf_range(-1, 1), 0.0) * fx.shake_amt * 0.4
	cam.position = _cam_pos + shake
	var tx := lerpf(Court.W * 0.5, bx, 0.35)
	var tz := lerpf(18.0, bz, 0.5)
	cam.look_at(Vector3(tx, 5.0, tz))

func _physics_process(delta: float) -> void:
	_handle_ui()
	_tick_timers(delta)
	if paused or phase == Phase.GAMEOVER:
		return

	var dt := clampf(delta, 0.001, 1.0 / 30.0)
	if _host:
		if not _started:
			_wait_t -= dt
			_try_begin()
			return
		# The host simulates everyone, including the local baller, so it has
		# to poll the keyboard itself (clients do this in _client_step).
		if local_idx >= 0:
			local_input.collect_local(players[local_idx].has_ball)
		_host_step(dt)
		if local_idx >= 0:
			local_input.clear_events()
	else:
		_client_step(dt)
	_send_input(dt)
	_send_snap(dt)

func _host_step(dt: float) -> void:
	match phase:
		Phase.CHECK:
			_check_t -= dt
			_step_players(dt, true)
			ball.step(dt)
			if _check_t <= 0.0:
				phase = Phase.LIVE
				shot_clock = float(Game.RULES.shot_clock)
				intro_t = 0.0
		Phase.GAMEOVER:
			_step_players(dt, true)
			ball.step(dt)
		_:
			_step_players(dt, false)
			_resolve_actions()
			_separation()
			_ball_rules(dt)
			_clock(dt)
			ball.step(dt)

func _client_step(dt: float) -> void:
	local_input = InputState.new()
	if local_idx >= 0:
		local_input.collect_local(players[local_idx].has_ball)
		players[local_idx].step(dt, local_input)
		for ev in local_input.events:
			_out_events.append(ev)
		local_input.clear_events()
	ball.step(dt)
	_interp()

func _step_players(dt: float, frozen: bool) -> void:
	for i in players.size():
		var p = players[i]
		var inp := _input_for(i, dt, frozen)
		p.step(dt, inp)
		if not _host:
			p.pending.clear()
		elif p.owner_peer != 0 and p.owner_peer != Net.my_id():
			var h: InputState = _human_input.get(p.owner_peer)
			if h != null:
				h.clear_events()

func _input_for(i: int, dt: float, frozen: bool) -> InputState:
	if frozen:
		return InputState.new()
	var p = players[i]
	if p.owner_peer == 0:
		for a in ais:
			if a.p == p:
				return a.think(dt)
		return InputState.new()
	if p.owner_peer == Net.my_id():
		return local_input
	var h: InputState = _human_input.get(p.owner_peer)
	if h == null:
		h = InputState.new()
		_human_input[p.owner_peer] = h
	return h

# ------------------------------------------------------------------ actions

func _resolve_actions() -> void:
	for p in players:
		# a defender who jumps into the shot path swats it on the spot:
		# no release, no roll — the ball is just punched loose.
		if p.charging and p.has_ball:
			var b := _blocker(p)
			if b != null:
				_charge_block(p, b)
		for ev in p.pending:
			_resolve_pending(p, ev)
		p.pending.clear()
		if p.impact_ready():
			p.impact_done = true
			_trick_impact(p)
	_flights()

func _resolve_pending(p: Player, ev: int) -> void:
	match ev:
		InputState.EV_SHOOT_UP:
			if p.has_ball:
				_shoot(p)
		InputState.EV_PASS:
			if p.has_ball:
				_pass(p)
			else:
				_call_ball(p)
		InputState.EV_STEAL:
			_steal(p)

func _shoot(p: Player) -> void:
	var from := p.pos
	var d := from.distance_to(Court.HOOP)
	var pts := 3 if Court.is_three(from) else 2
	var blocker := _blocker(p)

	if blocker != null:
		blocker.blocks += 1
		_ev(["block", {"by": blocker.idx, "shooter": p.idx,
			"at": from + p.facing * 1.5}])
		return

	# pure timing: the shot drops only when the meter's line lands in green.
	# The window shrinks with range, so the rim is a gimme and deep is a dart.
	var made := Player.in_green(p.charge, d)
	var dunk := d < 4.6
	_ev(["shot", {"shooter": p.idx, "from": from, "make": made, "points": pts,
		"dunk": dunk, "team": p.team}])

## Shot swatted out of the shooter's hands mid-charge: the release never
## happens and the ball is punched loose.
func _charge_block(p: Player, b: Player) -> void:
	p.pending.clear()
	p.charging = false
	p.charge = 0.0
	p.set_state(Player.S.RUN, 0.0)
	b.blocks += 1
	_ev(["block", {"by": b.idx, "shooter": p.idx, "at": p.pos + p.facing * 1.2}])

## The defender who is airborne inside the shooter's line to the rim.
func _blocker(p: Player) -> Player:
	var to_hoop := Court.HOOP - p.pos
	if to_hoop.length_squared() < 0.04:
		return null
	to_hoop = to_hoop.normalized()
	for o in players:
		if o.team == p.team:
			continue
		if o.state != Player.S.JUMP or o.jump < 0.45:
			continue
		if o.pos.distance_to(p.pos) > 4.2:
			continue
		# must have jumped in FRONT: between the shooter and the hoop
		var rel := o.pos - p.pos
		if rel.length_squared() > 0.01 and rel.normalized().dot(to_hoop) < 0.2:
			continue
		return o
	return null

func _pass(p: Player) -> void:
	var target := _best_receiver(p)
	if target == null:
		return
	var dur := clampf(p.pos.distance_to(target.pos) / 44.0, 0.18, 0.8)
	_ev(["pass", {"shooter": p.idx, "from": p.pos, "to": target.idx,
		"to_pos": target.pos, "dur": dur}])

func _best_receiver(p: Player) -> Player:
	var best: Player = null
	var bestv := -9999.0
	for m in players:
		if m.team != p.team or m.idx == p.idx:
			continue
		var d := p.pos.distance_to(m.pos)
		if d < 2.0:
			continue
		var v := _openness(m, 30.0) * 1.5 - d * 0.1
		if m.pos.y < p.pos.y:
			v += 2.0
		if v > bestv:
			bestv = v
			best = m
	return best

func _call_ball(p: Player) -> void:
	_call_t = 0.55
	_call_by = p.idx
	p.set_state(Player.S.STEAL, 0.3)

func _steal(p: Player) -> void:
	if not _active_shot.is_empty() or not _active_pass.is_empty():
		return
	var h := ball_holder()
	if h == null or h.idx == p.idx or h.team == p.team:
		return
	if h.state in [Player.S.CHARGE, Player.S.RELEASE, Player.S.DUNK, Player.S.LAYUP, Player.S.PASS]:
		return
	if h.state == Player.S.TRICK and h.trick_id in [InputState.EV_TRICK_SPIN, InputState.EV_TRICK_BACK]:
		return
	var d := p.pos.distance_to(h.pos)
	if d > 3.2:
		return
	var chance := 0.55
	if h.state == Player.S.TRICK:
		chance -= 0.3
	if h.last_move > 8.0:
		chance -= 0.12
	if h.combo >= 3:
		chance -= 0.08
	if _rng.randf() < chance:
		_ev(["stolen", {"by": p.idx, "from": h.idx, "at": h.pos}])
	else:
		Sfx.play("squeak", 0, 1.0, 0.45)

func _trick_impact(p: Player) -> void:
	var def: Dictionary = Player.TRICKS[p.trick_id]
	var reach := float(def["range"])
	var victims: Array = []
	for o in players:
		if o.team == p.team or o.state == Player.S.STUN:
			continue
		var d := p.pos.distance_to(o.pos)
		if d > reach:
			continue
		var dir := (o.pos - p.pos).normalized()
		if dir.dot(p.facing) < -0.2 and p.trick_id != InputState.EV_TRICK_STEP:
			continue
		var chance := 0.82
		if o.vel.length() > 6.0:
			chance += 0.12
		if d < 2.6:
			chance += 0.08
		if o.state == Player.S.JUMP:
			chance += 0.15
		if _rng.randf() < chance:
			victims.append(o.idx)
	if victims.is_empty():
		return
	var name := String(def["name"])
	if victims.size() >= 2:
		name = "DOUBLE " + name
	_ev(["trick", {"idx": p.idx, "id": p.trick_id, "victims": victims,
		"name": name, "stun": float(def["stun"]), "style": float(def["style"])}])

# ------------------------------------------------------------------ flights

func _flights() -> void:
	if not _active_shot.is_empty():
		if ball.anim_done():
			_shot_landed()
		return
	if not _active_pass.is_empty():
		_pass_flight()

func _pass_flight() -> void:
	var ap: Dictionary = _active_pass
	if ball.anim_done():
		_active_pass = {}
		_ev(["loose", {"at": ball.pos}])
		return
	var recv: Player = players[int(ap["to"])]
	if ball.pos.distance_to(recv.pos) < 1.9 and ball.z < 7.0:
		_ev(["caught", {"idx": recv.idx}])
		return
	for o in players:
		if o.team == recv.team or o.state == Player.S.STUN:
			continue
		if ball.pos.distance_to(o.pos) < 1.3 and ball.z < 6.0:
			_ev(["picked", {"idx": o.idx}])
			return

func _shot_landed() -> void:
	var s: Dictionary = _active_shot
	_active_shot = {}
	var p: Player = players[int(s["shooter"])]
	if bool(s["make"]):
		var team := int(s["team"])
		var pts := int(s["points"])
		score[team] += pts
		p.pts += pts
		p.style = minf(100.0, p.style + 8.0)
		if _game_over():
			_ev(["gameover", {"team": team}])
		else:
			_ev(["scored", {"team": team, "points": pts, "s0": score[0], "s1": score[1]}])
	else:
		_ev(["missed", {"at": Court.HOOP + Vector2(_rng.randf_range(-2.5, 2.5), _rng.randf_range(-0.5, 3.0)),
			"vel": Vector2(_rng.randf_range(-8, 8), _rng.randf_range(-4, 10))}])

# ------------------------------------------------------------------ ball rules

func _ball_rules(dt: float) -> void:
	if not _active_shot.is_empty() or not _active_pass.is_empty():
		return
	if not Court.in_bounds(ball.pos, 0.6):
		_ev(["turnover", {"reason": "OUT OF BOUNDS", "team": 1 - _last_touch_team}])
		return

	if ball.state == Ball.B.HELD and ball.holder >= 0:
		var h: Player = players[ball.holder]
		if not h.has_ball or h.state == Player.S.STUN:
			h.has_ball = false
			ball.state = Ball.B.LOOSE
			ball.holder = -1
			ball.vel = h.vel * 0.5
			ball.vz = 2.0
	elif ball.state == Ball.B.LOOSE and ball.z < 6.5:
		var best := -1
		var bd := 1.75
		for p in players:
			if p.state == Player.S.STUN:
				continue
			var d := p.pos.distance_to(ball.pos)
			if d < bd:
				bd = d
				best = p.idx
		if best >= 0:
			_ev(["caught", {"idx": best}])

	# AI ball-handler decides to honour a "call for the ball"
	if _call_t > 0.0:
		_call_t -= dt
		var h2 := ball_holder()
		if h2 != null and h2.owner_peer == 0 and _call_t <= 0.0:
			var caller: Player = players[_call_by]
			if caller != null and caller.pos.distance_to(h2.pos) < 28.0 and _openness(caller, 30.0) > 3.0:
				_pass(h2)
		if _call_t <= 0.0:
			_call_by = -1

func _clock(dt: float) -> void:
	clock += dt
	shot_clock -= dt
	if shot_clock <= 0.0:
		shot_clock = 0.0
		_ev(["turnover", {"reason": "SHOT CLOCK", "team": 1 - _last_touch_team}])

# ------------------------------------------------------------------ possession

func ball_holder() -> Player:
	if ball != null and ball.holder >= 0 and ball.holder < players.size():
		return players[ball.holder]
	return null

func start_check(team: int) -> void:
	phase = Phase.CHECK
	_check_t = float(Game.RULES.check_time)
	shot_clock = float(Game.RULES.shot_clock)
	_active_shot = {}
	_active_pass = {}
	intro_t = 1.2
	_last_touch_team = team
	var handler := _closest_to(team, Court.CHECK)
	_layout(team, handler)
	for p in players:
		p.has_ball = false
		p.combo = 0
		p._combo_timer = 0.0
	var h: Player = players[handler]
	h.has_ball = true
	h.state = Player.S.RUN
	ball.reset(Court.CHECK)
	ball.state = Ball.B.HELD
	ball.holder = handler
	show_banner("CHECK", Models.team_colors(team).kit, 0.9)

func _layout(team: int, handler: int) -> void:
	var oi := 0
	for i in players.size():
		var p: Player = players[i]
		if p.team != team:
			continue
		if i == handler:
			p.reset(Court.CHECK, Vector2(0, -1))
		else:
			var s: Vector2 = Court.SPOTS[1 + oi] if oi + 1 < Court.SPOTS.size() else Court.SPOTS[0]
			oi += 1
			p.reset(s, Court.towards_hoop(s))
	var offense: Array = []
	for i in players.size():
		if players[i].team == team and i != handler:
			offense.append(players[i])
	var di := 0
	for o in players:
		if o.team == team:
			continue
		var mark: Player = null
		if not offense.is_empty():
			mark = offense[di % offense.size()]
			di += 1
		var at: Vector2 = Court.HOOP if mark == null else mark.pos.lerp(Court.HOOP, 0.38)
		o.reset(at, Court.towards_hoop(at))

func _closest_to(team: int, at: Vector2) -> int:
	var best := -1
	var bd := 1.0e9
	for i in players.size():
		if players[i].team != team:
			continue
		var d := players[i].pos.distance_to(at)
		if d < bd:
			bd = d
			best = i
	return best

func _openness(p: Player, maxd: float) -> float:
	var best := maxd
	for o in players:
		if o.team == p.team:
			continue
		best = minf(best, p.pos.distance_to(o.pos))
	return best

func double_teamed(p: Player) -> bool:
	var n := 0
	for o in players:
		if o.team != p.team and o.pos.distance_to(p.pos) < 6.5:
			n += 1
	return n >= 2

func nearest_opponent(p: Player, maxd: float) -> Player:
	var best: Player = null
	var bd := maxd
	for o in players:
		if o.team == p.team:
			continue
		var d := p.pos.distance_to(o.pos)
		if d < bd:
			bd = d
			best = o
	return best

func man_assignment(p: Player) -> Player:
	var mark: Player = null
	var bd := 1.0e9
	for o in players:
		if o.team == p.team:
			continue
		var d := p.pos.distance_to(o.pos)
		if d < bd:
			bd = d
			mark = o
	return mark

func _separation() -> void:
	for i in players.size():
		for j in range(i + 1, players.size()):
			var a: Player = players[i]
			var b: Player = players[j]
			var d: Vector2 = b.pos - a.pos
			var dist := d.length()
			if dist < 0.001:
				d = Vector2(0.2, 0.05)
				dist = d.length()
			var min_d := 1.8
			if dist < min_d:
				var n := d / dist
				var push := (min_d - dist) * 0.5
				a.pos -= n * push
				b.pos += n * push

func _game_over() -> bool:
	var hi := maxi(score[0], score[1])
	var lo := mini(score[0], score[1])
	if hi >= int(Game.RULES.max_score):
		return true
	return hi >= int(Game.RULES.target_score) and hi - lo >= int(Game.RULES.win_by)

func local_player() -> Player:
	if local_idx < 0 or local_idx >= players.size():
		return null
	return players[local_idx]

# ------------------------------------------------------------------ events

## Broadcast to peers (host) and apply everywhere.
func _ev(data: Array) -> void:
	if _host and Net.is_online() and multiplayer.multiplayer_peer != null:
		if not multiplayer.get_peers().is_empty():
			rpc("ev", data)
	_apply_ev(data)

@rpc("authority", "call_remote", "reliable")
func ev(data: Array) -> void:
	if _host:
		return
	_apply_ev(data)

func _apply_ev(data: Array) -> void:
	var kind := String(data[0])
	var m: Dictionary = data[1] if data.size() > 1 else {}
	match kind:
		"banner":
			show_banner(String(m.get("text", "")), m.get("color", Color.WHITE), float(m.get("dur", 1.0)))
		"shot":
			_apply_shot(m)
		"pass":
			var p: Player = players[int(m["shooter"])]
			p.has_ball = false
			p.set_state(Player.S.PASS, float(m["dur"]))
			ball.start_pass(m["from"], m["to_pos"], float(m["dur"]), int(m["to"]))
			_active_pass = {"to": int(m["to"])}
			Sfx.play("whoosh", 1, 1.2, 0.5)
		"caught":
			_catch(players[int(m["idx"])])
		"picked":
			_catch(players[int(m["idx"])])
			show_banner("PICKED OFF!", Color(1.0, 0.55, 0.35), 0.9)
			fx.popup("INTERCEPT!", players[int(m["idx"])].pos + Vector2(0, -7), Color(1.0, 0.6, 0.4), 1.6)
			Sfx.play("steal")
		"stolen":
			_ev_stolen(m)
		"block":
			_ev_block(m)
		"trick":
			_ev_trick(m)
		"loose":
			ball.state = Ball.B.LOOSE
			ball.holder = -1
			ball.anim.clear()
			ball.pos = m.get("at", ball.pos)
			ball.z = 1.5
			ball.vz = 1.5
			_active_pass = {}
			_active_shot = {}
		"missed":
			ball.state = Ball.B.LOOSE
			ball.holder = -1
			ball.anim.clear()
			ball.pos = m.get("at", Court.HOOP)
			ball.z = 10.4
			ball.vz = -1.0
			ball.vel = m.get("vel", Vector2.ZERO)
			_active_shot = {}
			shot_clock = maxf(shot_clock, 6.0)
			Sfx.play("rim")
			fx.popup("OFF THE IRON", Court.HOOP + Vector2(0, -3), Color(1, 1, 1, 0.7), 1.5)
		"scored":
			score[0] = int(m["s0"])
			score[1] = int(m["s1"])
			var team := int(m["team"])
			Sfx.play("swish")
			Sfx.play("cheer", 0, 1.0, 0.6)
			fx.burst(Court.HOOP, Color(1.0, 0.9, 0.3), 26)
			fx.popup("+%d" % int(m["points"]), Court.HOOP + Vector2(0, -4), Color(1.0, 0.9, 0.35), 2.4)
			fx.shake(1.6)
			show_banner("BUCKET!", Models.team_colors(team).kit, 1.0)
			_last_touch_team = team
			if _host:
				start_check(1 - team)
		"turnover":
			show_banner(String(m.get("reason", "TURNOVER")), Color(1.0, 0.55, 0.4), 1.0)
			Sfx.play("whistle")
			if _host:
				start_check(int(m.get("team", 0)))
		"gameover":
			phase = Phase.GAMEOVER
			winner = int(m.get("team", 0))
			Sfx.play("buzzer")
			Sfx.play("cheer", 0, 1.0, 0.7)
			show_banner("GAME OVER", Color.WHITE, 2.5)

func _apply_shot(m: Dictionary) -> void:
	var p: Player = players[int(m["shooter"])]
	var from: Vector2 = m["from"]
	p.has_ball = false
	ball.holder = -1
	var d := from.distance_to(Court.HOOP)
	var dur := 0.62 + d * 0.014
	var peak := 6.0 + d * 0.16
	var dunk := bool(m.get("dunk", false))
	p.set_state(Player.S.DUNK if dunk else Player.S.RELEASE, dur)
	ball.start_shot(from, Court.HOOP, dur, peak)
	_active_shot = {"shooter": int(m["shooter"]), "make": bool(m.get("make", false)),
		"points": int(m.get("points", 2)), "team": int(m.get("team", 0))}
	Sfx.play("dunk" if dunk else "whoosh", 0, 1.0, 0.75)
	fx.shake(1.6 if dunk else 0.5)
	if dunk:
		show_banner("POSTER!", Color(1.0, 0.7, 0.2), 1.0)

func _ev_stolen(m: Dictionary) -> void:
	var by: Player = players[int(m["by"])]
	var frm: Player = players[int(m["from"])]
	var at: Vector2 = m["at"]
	frm.get_stunned(0.6)
	frm.has_ball = false
	ball.state = Ball.B.LOOSE
	ball.holder = -1
	ball.anim.clear()
	ball.pos = at + (at - by.pos).normalized() * 1.5
	ball.z = 2.0
	ball.vel = (at - by.pos).normalized() * 7.0
	ball.vz = 3.0
	_active_shot = {}
	_active_pass = {}
	_last_touch_team = frm.team
	by.steals += 1
	show_banner("STEAL!", Color(0.4, 1.0, 0.6), 0.9)
	fx.popup("STEAL!", by.pos + Vector2(0, -7), Color(0.4, 1.0, 0.6), 1.8)
	fx.shake(1.2)
	Sfx.play("steal")

func _ev_block(m: Dictionary) -> void:
	var by: Player = players[int(m["by"])]
	var at: Vector2 = m["at"]
	if m.has("shooter"):
		# the swat happens before the release, so drop the ball from the
		# shooter's hands here (host and clients run this same path)
		var sh: Player = players[int(m["shooter"])]
		sh.has_ball = false
		sh.charging = false
	_active_shot = {}
	_active_pass = {}
	ball.state = Ball.B.LOOSE
	ball.holder = -1
	ball.anim.clear()
	ball.pos = at
	ball.z = 6.5
	ball.vel = Vector2(_rng.randf_range(-6, 6), _rng.randf_range(-2, 8))
	ball.vz = 3.0
	show_banner("REJECTED!", Color(0.5, 0.95, 1.0), 1.0)
	fx.popup("BLOCK!", by.pos + Vector2(0, -7), Color(0.5, 0.95, 1.0), 1.8)
	fx.burst(at, Color(0.6, 0.9, 1.0), 18)
	fx.shake(1.8)
	Sfx.play("block")

func _ev_trick(m: Dictionary) -> void:
	var p: Player = players[int(m["idx"])]
	var stun := float(m["stun"])
	for i in m["victims"]:
		var o: Player = players[int(i)]
		o.get_stunned(stun)
		o.vel *= 0.25
		fx.burst(o.pos, Color(1.0, 0.9, 0.3), 16)
	p.tricks_landed += 1
	p.add_style(float(m["style"]) * (1.0 + 0.5 * (m["victims"].size() - 1)))
	var name := String(m["name"]) + "!"
	fx.popup(name, p.pos + Vector2(0, -8), Color(0.4, 0.95, 1.0), 1.8)
	fx.shake(1.6)
	show_banner(name, Color(0.4, 0.95, 1.0), 1.0)
	Sfx.play("whoosh", 2, 1.6, 0.7)
	Sfx.play("cheer", 0, 1.6, 0.45)

func _catch(p: Player) -> void:
	_active_pass = {}
	_active_shot = {}
	for q in players:
		q.has_ball = false
	p.has_ball = true
	ball.state = Ball.B.HELD
	ball.holder = p.idx
	ball.anim.clear()
	ball.z = 2.5
	if _last_touch_team != p.team:
		shot_clock = float(Game.RULES.shot_clock)
	_last_touch_team = p.team
	Sfx.play("catch")

# ------------------------------------------------------------------ ui

func _tick_timers(delta: float) -> void:
	if intro_t > 0.0:
		intro_t = maxf(0.0, intro_t - delta)
	if not banner["text"].is_empty():
		banner["t"] = float(banner["t"]) + delta
		if float(banner["t"]) > float(banner["dur"]):
			banner["text"] = ""

func _handle_ui() -> void:
	if Input.is_action_just_pressed("pause"):
		if phase == Phase.GAMEOVER:
			_leave()
		else:
			paused = not paused
			Sfx.play("ui")
			return
	if paused:
		if Input.is_action_just_pressed("ui_accept"):
			paused = false
			Sfx.play("ui")
		elif Input.is_physical_key_pressed(KEY_Q):
			_leave()
	elif phase == Phase.GAMEOVER and Input.is_action_just_pressed("ui_accept"):
		_leave()

func _leave() -> void:
	Net.leave_game()
	call_deferred("_go_menu")

func _go_menu() -> void:
	Game.go(Game.SCENE_MENU)

func show_banner(text: String, color: Color, dur := 1.0) -> void:
	banner = {"text": text, "color": color, "t": 0.0, "dur": dur}

# ------------------------------------------------------------------ net

@rpc("any_peer", "call_remote", "reliable")
func ready_in_match() -> void:
	if not _host:
		return
	_ready_peers[str(multiplayer.get_remote_sender_id())] = true
	_try_begin()

func _try_begin() -> void:
	if _host and not _started:
		if _ready_peers.size() >= multiplayer.get_peers().size() or _wait_t <= 0.0:
			_started = true
			start_check(0)

@rpc("any_peer", "call_remote", "unreliable")
func req_move(data: Array) -> void:
	if not _host:
		return
	var h := _human(multiplayer.get_remote_sender_id())
	h.mx = float(data[0])
	h.my = float(data[1])
	h.sprint = int(data[2]) == 1

@rpc("any_peer", "call_remote", "reliable")
func req_cmd(ev: int) -> void:
	if not _host:
		return
	_human(multiplayer.get_remote_sender_id()).add(int(ev))

func _human(id: int) -> InputState:
	var h: InputState = _human_input.get(id)
	if h == null:
		h = InputState.new()
		_human_input[id] = h
	return h

func _send_input(dt: float) -> void:
	if _host or not Net.is_online() or local_idx < 0:
		return
	if multiplayer.multiplayer_peer == null:
		return
	_move_t += dt
	if _move_t >= MOVE_RATE:
		_move_t = 0.0
		rpc_id(1, "req_move", [snappedf(local_input.mx, 0.01), snappedf(local_input.my, 0.01),
			1 if local_input.sprint else 0])
	for ev in _out_events:
		rpc_id(1, "req_cmd", ev)
	_out_events.clear()

func _send_snap(dt: float) -> void:
	if not _host or not Net.is_online() or not _started:
		return
	if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_send_t += dt
	if _send_t < SNAP_RATE:
		return
	_send_t = 0.0
	rpc("snap", _build_snap())

func _build_snap() -> Array:
	var ps := []
	for p in players:
		ps.append(p.to_net())
	return [int(phase), int(round(_check_t * 100.0)), int(round(shot_clock * 100.0)),
		score[0], score[1], int(round(clock * 100.0)), ps, ball.to_net(),
		_last_touch_team, winner]

@rpc("authority", "call_remote", "unreliable")
func snap(data: Array) -> void:
	if _host:
		return
	_snaps.append({"t": Time.get_ticks_msec() / 1000.0, "d": data})
	while _snaps.size() > 14:
		_snaps.pop_front()

func _interp() -> void:
	if _snaps.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	var target := now - INTERP_DELAY
	var a: Dictionary = _snaps[0]
	var b: Dictionary = _snaps[_snaps.size() - 1]
	for i in range(_snaps.size() - 1, 0, -1):
		if float(_snaps[i - 1]["t"]) <= target:
			a = _snaps[i - 1]
			b = _snaps[i]
			break
	var alpha := 1.0
	var span := float(b["t"]) - float(a["t"])
	if span > 0.0001:
		alpha = clampf((target - float(a["t"])) / span, 0.0, 1.0)

	var nd: Array = b["d"]
	phase = int(nd[0])
	_check_t = int(nd[1]) / 100.0
	shot_clock = int(nd[2]) / 100.0
	score[0] = int(nd[3])
	score[1] = int(nd[4])
	clock = int(nd[5]) / 100.0
	_last_touch_team = int(nd[8])
	winner = int(nd[9])

	var aps: Array = a["d"][6]
	var bps: Array = nd[6]
	for i in players.size():
		var p: Player = players[i]
		if i == local_idx:
			_reconcile(p, bps[i])
			continue
		var pa := Vector2(int(aps[i][0]) / 100.0, int(aps[i][1]) / 100.0)
		var pb := Vector2(int(bps[i][0]) / 100.0, int(bps[i][1]) / 100.0)
		p.pos = pa.lerp(pb, alpha)
		p.from_net(bps[i], true)

	if ball.anim.is_empty():
		var ba: Array = a["d"][7]
		var bb: Array = nd[7]
		var pa2 := Vector2(int(ba[0]) / 100.0, int(ba[1]) / 100.0)
		var pb2 := Vector2(int(bb[0]) / 100.0, int(bb[1]) / 100.0)
		ball.from_net(bb)
		ball.pos = pa2.lerp(pb2, alpha)

func _reconcile(p: Player, data: Array) -> void:
	p.from_net(data, true)
	var hp := Vector2(int(data[0]) / 100.0, int(data[1]) / 100.0)
	var err := hp - p.pos
	var l := err.length()
	if l > 3.0:
		p.pos = hp
	elif l > 0.45:
		p.pos += err * 0.3
