class_name Player
extends Node
## A single baller: movement, dribble, tricks and shooting form.
## The simulation here is deterministic; all outcome rolls (makes, steals,
## trick success) happen in Match on the host only. Rendering lives in
## Player3D, which reads this node's state every frame.

enum S { RUN, CHARGE, RELEASE, PASS, TRICK, STUN, JUMP, STEAL, DUNK, LAYUP }

const RADIUS := 1.1
const BASE_SPEED := 10.4
const SPRINT_SPEED := 14.3
const ACCEL := 44.0
const CHARGE_TIME := 0.72
const SWEET := 0.78
const JUMP_V := 9.5
const GRAVITY := 26.0

## Half-width of the green release window: generous at the rim, a sliver from
## deep. Shared by the sim (make/break) and the meter, so what you see is
## exactly what counts.
static func green_half(d: float) -> float:
	return clampf(0.36 - d * 0.0095, 0.07, 0.34)

## True when the meter's line lands inside the green window.
static func in_green(charge_v: float, d: float) -> bool:
	return absf(charge_v - SWEET) <= green_half(d)

## Trick table: dur (s), range (ft), stun (s), style gain, stamina cost, speed mul.
const TRICKS := {
	InputState.EV_TRICK_CROSS: {"name": "CROSSOVER", "dur": 0.44, "range": 4.8, "stun": 0.9, "style": 14, "stam": 6.0, "mul": 1.45, "impact": 0.45},
	InputState.EV_TRICK_SPIN: {"name": "SPIN MOVE", "dur": 0.52, "range": 4.2, "stun": 0.7, "style": 13, "stam": 9.0, "mul": 1.3, "impact": 0.4},
	InputState.EV_TRICK_BACK: {"name": "BEHIND THE BACK", "dur": 0.46, "range": 4.4, "stun": 0.75, "style": 14, "stam": 8.0, "mul": 1.5, "impact": 0.5},
	InputState.EV_TRICK_STEP: {"name": "STEPBACK", "dur": 0.42, "range": 5.2, "stun": 0.6, "style": 12, "stam": 7.0, "mul": 1.35, "impact": 0.35},
	InputState.EV_TRICK_EURO: {"name": "EURO STEP", "dur": 0.6, "range": 4.6, "stun": 0.7, "style": 17, "stam": 10.0, "mul": 1.5, "impact": 0.32},
	InputState.EV_DRIVE: {"name": "DRIVE", "dur": 0.5, "range": 0.0, "stun": 0.0, "style": 7, "stam": 5.0, "mul": 1.6, "impact": 0.99},
}

var idx := 0
var team := 0
var owner_peer := 0          # 0 = AI
var pname := "AI"
var jersey := 0

var pos := Vector2(Court.HOOP.x, Court.CHECK.y)
var vel := Vector2.ZERO
var facing := Vector2(0, -1)
var jump := 0.0
var jump_v := 0.0

var state: int = S.RUN
var state_t := 0.0
var trick_id := 0
var trick_prog := 0.0
var impact_done := true
var has_ball := false
var charging := false
var charge := 0.0
var stun_t := 0.0
var steal_cd := 0.0
var block_t := 0.0
var fire_t := 0.0
var stamina := 100.0
var style := 0.0
var combo := 0
var dribble_t := 0.0
var trick_dir := Vector2(0, -1)
var anim_t := 0.0
var stride := 0.0
var last_move := 0.0
var layup := false
## Discrete actions waiting for the host to resolve them.
var pending: Array[int] = []

# live stats shown on the end screen
var pts := 0
var tricks_landed := 0
var steals := 0
var blocks := 0
var rebounds := 0

var colors := {}

func setup(i: int, t: int, peer: int, who: String, pal: Dictionary) -> void:
	idx = i
	team = t
	owner_peer = peer
	pname = who
	colors = pal
	jersey = [3, 7, 11, 13, 21, 23, 24, 30, 32][i % 9]

func reset(p: Vector2, face: Vector2 = Vector2(0, -1)) -> void:
	pos = p
	vel = Vector2.ZERO
	facing = face
	state = S.RUN
	state_t = 0.0
	trick_id = 0
	charge = 0.0
	charging = false
	jump = 0.0
	jump_v = 0.0
	stun_t = 0.0
	steal_cd = 0.0
	has_ball = false

# ------------------------------------------------------------------ queries

func busy() -> bool:
	return state in [S.CHARGE, S.RELEASE, S.PASS, S.TRICK, S.STUN, S.STEAL, S.DUNK, S.LAYUP]

func stun_locked() -> bool:
	return state == S.STUN

func can_act() -> bool:
	return state != S.STUN and state != S.CHARGE and state != S.RELEASE and state != S.TRICK and state != S.DUNK and state != S.LAYUP

func speed() -> float:
	var s := SPRINT_SPEED if _want_sprint else BASE_SPEED
	if fire_t > 0.0:
		s *= 1.14
	if stamina < 18.0:
		s *= 0.88
	if state == S.TRICK:
		s *= float(TRICKS[trick_id].get("mul", 1.0))
	return s

var _want_sprint := false

func fire_active() -> bool:
	return fire_t > 0.0

# ------------------------------------------------------------------ sim

## Deterministic step. Runs on the host for everyone and on clients for the
## locally owned player (prediction).
func step(dt: float, inp: InputState) -> void:
	anim_t += dt
	dribble_t += dt
	_steal_cd(dt)
	_timers(dt)
	_handle_events(inp)
	_move(dt, inp)

func _steal_cd(dt: float) -> void:
	if steal_cd > 0.0:
		steal_cd = maxf(0.0, steal_cd - dt)
	if block_t > 0.0:
		block_t = maxf(0.0, block_t - dt)

func _timers(dt: float) -> void:
	if fire_t > 0.0:
		fire_t -= dt
		if fire_t <= 0.0:
			fire_t = 0.0
			combo = 0
			style = 0.0
	if stun_t > 0.0:
		stun_t = maxf(0.0, stun_t - dt)
	if state == S.STUN:
		state_t -= dt
		if state_t <= 0.0:
			state = S.RUN
			stun_t = 0.0
	elif state in [S.PASS, S.STEAL, S.RELEASE, S.DUNK, S.LAYUP]:
		state_t -= dt
		if state_t <= 0.0:
			state = S.RUN
			layup = false
	elif state == S.TRICK:
		state_t -= dt
		trick_prog = 1.0 - maxf(state_t, 0.0) / maxf(float(TRICKS[trick_id]["dur"]), 0.01)
		if state_t <= 0.0:
			state = S.RUN
			trick_id = 0
			trick_prog = 0.0
	elif state == S.CHARGE:
		if charging:
			charge = minf(1.0, charge + dt / CHARGE_TIME)
	# jump physics
	if jump > 0.0 or jump_v != 0.0:
		jump_v -= GRAVITY * dt
		jump += jump_v * dt
		if jump <= 0.0:
			jump = 0.0
			jump_v = 0.0
			if state == S.JUMP:
				state = S.RUN
	# stamina
	var draining := _want_sprint and vel.length() > 1.0
	if draining:
		stamina = maxf(0.0, stamina - 19.0 * dt)
	else:
		stamina = minf(100.0, stamina + 12.0 * dt)
	# combo window decay
	if combo > 0 and fire_t <= 0.0:
		_combo_timer += dt
		if _combo_timer > 4.5:
			_combo_timer = 0.0
			combo = maxi(0, combo - 1)

var _combo_timer := 0.0

func _handle_events(inp: InputState) -> void:
	_want_sprint = inp.sprint and stamina > 4.0
	var want := inp.move_vec()
	for ev in inp.events:
		_fire_event(ev, want)

func _fire_event(ev: int, want: Vector2 = Vector2.ZERO) -> void:
	match ev:
		InputState.EV_SHOOT_DOWN:
			if has_ball and can_act():
				charging = true
				charge = 0.0
				state = S.CHARGE
				state_t = 999.0
				Sfx.play("catch", 0, 1.0, 0.4)
			elif not has_ball and can_act() and jump == 0.0:
				state = S.JUMP
				jump_v = JUMP_V
				block_t = 0.42
		InputState.EV_SHOOT_UP:
			if charging:
				charging = false
				if state == S.CHARGE:
					state = S.RELEASE
					state_t = 0.3
				pending.append(InputState.EV_SHOOT_UP)
		InputState.EV_PASS:
			if has_ball:
				pending.append(InputState.EV_PASS)
			elif can_act() and not has_ball and jump == 0.0:
				state = S.STEAL
				state_t = 0.18
				steal_cd = 0.5
		InputState.EV_STEAL:
			if can_act() and not has_ball and steal_cd <= 0.0:
				state = S.STEAL
				state_t = 0.3
				steal_cd = 0.75
				pending.append(InputState.EV_STEAL)
		_:
			if TRICKS.has(ev) and has_ball:
				if can_act():
					_start_trick(ev, want)
				elif ev == InputState.EV_TRICK_EURO and state == S.TRICK \
						and trick_id != InputState.EV_TRICK_EURO and trick_prog < 0.55:
					# J+L chord gathers out of an in-progress move (cross/drive)
					_start_trick(ev, want)

func _start_trick(id: int, want: Vector2 = Vector2.ZERO) -> void:
	var def: Dictionary = TRICKS[id]
	if stamina < float(def["stam"]) + 4.0:
		return
	stamina = maxf(0.0, stamina - float(def["stam"]))
	trick_id = id
	state = S.TRICK
	state_t = float(def["dur"])
	trick_prog = 0.0
	impact_done = false
	match id:
		InputState.EV_TRICK_CROSS:
			trick_dir = facing.orthogonal()
		InputState.EV_TRICK_STEP:
			trick_dir = -facing
			vel = trick_dir * BASE_SPEED * 1.45
		InputState.EV_TRICK_EURO:
			# lateral gather with a forward lean; the stick steers the finish
			trick_dir = (facing.orthogonal() + facing).normalized()
		_:
			trick_dir = facing
	if want.length() > 0.3:
		if id == InputState.EV_TRICK_STEP:
			trick_dir = (-facing * 1.2 + want).normalized()
		trick_dir = trick_dir.normalized()
	Sfx.play("whoosh", id % 3, 1.0 + 0.1 * id, 0.5)

## True once the trick reaches its impact frame (host resolves it).
func impact_ready() -> bool:
	return state == S.TRICK and not impact_done and trick_prog >= float(TRICKS[trick_id].get("impact", 0.45))

func _move(dt: float, inp: InputState) -> void:
	var want := inp.move_vec()

	if state == S.STUN:
		vel = vel.move_toward(Vector2.ZERO, 26.0 * dt)
	else:
		match state:
			S.TRICK:
				var target := trick_dir * BASE_SPEED * float(TRICKS[trick_id].get("mul", 1.0))
				if trick_id != InputState.EV_TRICK_SPIN:
					target += want * BASE_SPEED * 0.55
				vel = vel.move_toward(target, ACCEL * 1.3 * dt)
			S.CHARGE, S.RELEASE, S.DUNK, S.LAYUP:
				# tiny drift while shooting, still contestable
				vel = vel.move_toward(want * speed() * 0.25, ACCEL * 0.7 * dt)
			S.JUMP:
				vel = vel.move_toward(want * speed() * 0.55, ACCEL * 0.6 * dt)
			_:
				vel = vel.move_toward(want * speed(), ACCEL * dt)

	# facing: spin moves rotate the body, otherwise follow travel direction
	if state == S.TRICK and trick_id == InputState.EV_TRICK_SPIN:
		facing = facing.rotated(dt * 13.0)
	elif vel.length() > 0.4:
		facing = facing.slerp(vel.normalized(), clampf(dt * 11.0, 0.0, 1.0)).normalized()

	pos += vel * dt
	var m := RADIUS * 0.55
	pos.x = clampf(pos.x, -m, Court.W + m)
	pos.y = clampf(pos.y, -m, Court.H + m)
	last_move = vel.length()

func set_state(s: int, t: float) -> void:
	state = s
	state_t = t

## Knock the ball-handler off balance (steal or ankle-breaker).
func get_stunned(strength: float) -> void:
	state = S.STUN
	state_t = strength
	stun_t = strength
	charging = false
	charge = 0.0
	vel = vel * 0.25 - facing * 1.5

func add_style(n: float) -> void:
	if fire_t > 0.0:
		return
	style = minf(100.0, style + n)
	combo += 1
	_combo_timer = 0.0
	if style >= 100.0:
		fire_t = 12.0
		Sfx.play("fire", 0, 1.0, 0.7)

# ------------------------------------------------------------------ net

func to_net() -> Array:
	return [
		int(round(pos.x * 100.0)), int(round(pos.y * 100.0)),
		state, int(round(maxf(state_t, 0.0) * 100.0)),
		int(round(jump * 100.0)),
		1 if has_ball else 0,
		int(round(stamina)), int(round(style)), combo,
		int(round(fire_t * 100.0)), trick_id,
		int(round(charge * 100.0)),
		int(round(facing.x * 100.0)), int(round(facing.y * 100.0)),
		int(round(vel.x * 100.0)), int(round(vel.y * 100.0)),
	]

func from_net(a: Array, keep_pos := false) -> void:
	if not keep_pos:
		pos = Vector2(int(a[0]) / 100.0, int(a[1]) / 100.0)
	var st := int(a[2])
	state = st
	state_t = int(a[3]) / 100.0
	jump = int(a[4]) / 100.0
	has_ball = int(a[5]) == 1
	stamina = float(a[6])
	style = float(a[7])
	combo = int(a[8])
	fire_t = int(a[9]) / 100.0
	trick_id = int(a[10])
	charge = int(a[11]) / 100.0
	var f := Vector2(int(a[12]) / 100.0, int(a[13]) / 100.0)
	if f.length_squared() > 0.01:
		facing = f.normalized()
	vel = Vector2(int(a[14]) / 100.0, int(a[15]) / 100.0)
	charging = state == S.CHARGE
	stun_t = state_t if state == S.STUN else 0.0


var is_local_player := false
