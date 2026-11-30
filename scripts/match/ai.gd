class_name Ai
extends RefCounted
## AI brain. Produces the same InputState a human would, so the simulation is
## identical for AI and networked players. Host only.

const DEF_SPACING := 2.6

var p: Player = null
var match_ref = null
var rng := RandomNumberGenerator.new()

var _think := 0.0
var _move := Vector2.ZERO
var _sprint := false
var _events: Array[int] = []
var _spot := Vector2.ZERO
var _spot_t := 0.0
var _cooldown := 0.0
var _steal_try := 0.0
var _hold_shoot := 0.0
var _aggression := 0.7

func setup(player: Player, m, seed_val: int = 0) -> void:
	p = player
	match_ref = m
	rng.seed = 1337 + seed_val * 977
	_aggression = 0.6 + rng.randf() * 0.35
	_spot = Court.SPOTS[rng.randi() % Court.SPOTS.size()]

func think(dt: float) -> InputState:
	var inp := InputState.new()
	_cooldown = maxf(0.0, _cooldown - dt)
	_steal_try = maxf(0.0, _steal_try - dt)
	if _hold_shoot > 0.0:
		_hold_shoot -= dt
		if _hold_shoot <= 0.0:
			_events.append(InputState.EV_SHOOT_UP)
	_think -= dt
	if _think <= 0.0:
		_think = rng.randf_range(0.09, 0.16)
		_decide()
	inp.mx = _move.x
	inp.my = _move.y
	inp.sprint = _sprint
	for e in _events:
		inp.events.append(e)
	_events.clear()
	return inp

# ------------------------------------------------------------------ decide

func _decide() -> void:
	_move = Vector2.ZERO
	_sprint = false
	if p.state == Player.S.STUN:
		return
	if match_ref.phase != Match.Phase.LIVE:
		# hold shape during dead balls
		_move = (_hold_spot() - p.pos) * 0.5
		return

	var ball_holder = match_ref.ball_holder()
	if p.has_ball:
		_with_ball()
	elif ball_holder != null and ball_holder.team == p.team:
		_off_ball(ball_holder)
	elif ball_holder != null:
		_defend_ball(ball_holder)
	else:
		_rebound()

# ------------------------------------------------------------------ offense

func _with_ball() -> void:
	var hoop := Court.HOOP
	var d := p.pos.distance_to(hoop)
	var nearest: Player = match_ref.nearest_opponent(p, 40.0)
	var gap := 99.0
	var defender: Player = null
	if nearest != null:
		defender = nearest
		gap = p.pos.distance_to(nearest.pos)

	# 1. layup / dunk if the lane is wide open
	if d < 5.6 and gap > 3.2:
		_toward(hoop, true)
		_events.append(InputState.EV_SHOOT_DOWN)
		# hold through the gather so the release lands in the green window
		_hold_shoot = 0.42 + rng.randf() * 0.16
		return

	# 2. catch-and-shoot when nobody is near
	if d < 24.0 and gap > 7.0 and _cooldown <= 0.0 and rng.randf() < 0.35:
		_events.append(InputState.EV_SHOOT_DOWN)
		_hold_shoot = 0.5 + rng.randf() * 0.28
		return

	# 3. drive the lane, tricking a defender who cuts us off
	if gap < 6.5 and d > 4.0:
		if _cooldown <= 0.0 and rng.randf() < 0.55:
			var ev := _pick_trick()
			_events.append(ev)
			_cooldown = 1.1 + rng.randf() * 1.2
			var drive := (hoop - p.pos).normalized()
			if defender != null:
				var side := (hoop - defender.pos).normalized().orthogonal()
				drive = (drive + side * rng.randf_range(-0.9, 0.9)).normalized()
			_move = drive
			_sprint = true
			return
		var dir := (hoop - p.pos).normalized()
		if defender != null:
			var away := (p.pos - defender.pos).normalized()
			dir = (dir * 1.2 + away * 0.8).normalized()
		_move = dir
		_sprint = rng.randf() < 0.7
		return

	# 4. pass out to a teammate when we draw a second defender
	if match_ref.double_teamed(p) and rng.randf() < 0.75:
		_events.append(InputState.EV_PASS)
		return

	# 5. rotate to open space and look for a better look
	_spot_t -= 0.16
	if _spot_t <= 0.0:
		_spot_t = rng.randf_range(1.0, 2.0)
		_spot = Court.SPOTS[rng.randi() % Court.SPOTS.size()]
	_toward(_spot, false)
	if d < 22.0 and _cooldown <= 0.0 and rng.randf() < 0.16:
		_events.append(InputState.EV_SHOOT_DOWN)
		_hold_shoot = 0.5 + rng.randf() * 0.28

func _off_ball(handler: Player) -> void:
	_spot_t -= 0.16
	if _spot_t <= 0.0 or p.pos.distance_to(_spot) < 2.0:
		_spot_t = rng.randf_range(1.4, 2.6)
		_spot = Court.SPOTS[rng.randi() % Court.SPOTS.size()]
	# never stand on top of the ball handler
	var sep := p.pos - handler.pos
	if sep.length() < 6.0:
		_spot = _spot + sep.normalized() * 7.0
	_toward(_spot, false)
	# cut to the rim if our defender loses us
	var def = match_ref.man_assignment(p)
	if def != null and p.pos.distance_to(Court.HOOP) < 12.0 and def.pos.distance_to(p.pos) > 5.0:
		_move = (Court.HOOP - p.pos).normalized()
		_sprint = true
	# ask for it if we're open
	if _cooldown <= 0.0 and rng.randf() < 0.05 and p.pos.distance_to(handler.pos) > 7.0:
		_events.append(InputState.EV_PASS)
		_cooldown = 1.4

# ------------------------------------------------------------------ defense

func _defend_ball(handler: Player) -> void:
	var assignment = match_ref.man_assignment(p)
	var target_pos: Vector2
	var pressure := 1.0
	if assignment != null:
		# guard our man, but sag towards the ball
		target_pos = assignment.pos.lerp(handler.pos, 0.32)
		pressure = 1.0 if assignment == handler else 0.55
	else:
		target_pos = handler.pos - (handler.pos - Court.HOOP).normalized() * 2.4
		pressure = 1.0

	var to_man := handler.pos - p.pos
	if to_man.length() < 5.5 and _steal_try <= 0.0:
		# poke at the ball when we are right on the handler
		if rng.randf() < 0.35 * pressure * _aggression:
			_events.append(InputState.EV_STEAL)
			_steal_try = 1.1 + rng.randf() * 0.8

	# contest a shot in the air
	if handler.state == Player.S.CHARGE and p.pos.distance_to(handler.pos) < 4.6:
		if rng.randf() < 0.8:
			_events.append(InputState.EV_SHOOT_DOWN)
			_events.append(InputState.EV_SHOOT_UP)
		_move = (handler.pos - p.pos).normalized()
		return

	_move = (target_pos - p.pos)
	if _move.length() < 0.4:
		_move = Vector2.ZERO
	else:
		_move = _move.normalized()
	_sprint = p.pos.distance_to(target_pos) > 7.0

func _rebound() -> void:
	var bp: Vector2 = match_ref.ball.pos
	_toward(bp, true)
	if p.pos.distance_to(bp) < 1.6 and match_ref.ball.z < 7.0:
		_events.append(InputState.EV_STEAL)   # grab

# ------------------------------------------------------------------ helpers

func _pick_trick() -> int:
	var opts := [
		InputState.EV_TRICK_CROSS, InputState.EV_TRICK_SPIN,
		InputState.EV_TRICK_BACK, InputState.EV_TRICK_STEP,
		InputState.EV_TRICK_EURO, InputState.EV_DRIVE,
	]
	return opts[rng.randi() % opts.size()]

func _toward(target: Vector2, sprint: bool) -> void:
	_move = target - p.pos
	if _move.length() < 0.6:
		_move = Vector2.ZERO
	else:
		_move = _move.normalized()
	_sprint = sprint

func _hold_spot() -> Vector2:
	# offense: spacing, defense: our third of the floor
	if p.team == 0:
		return _spot
	return Vector2(clampf(p.pos.x, 8.0, 42.0), clampf(p.pos.y, 18.0, 44.0))
