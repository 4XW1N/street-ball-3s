class_name Ball
extends Node
## The rock. Held / loose / in flight (shots and passes are scripted flights
## so every peer renders the exact same arc). Visuals live in Ball3D.

enum B { HELD, LOOSE, SHOT, PASS }

const R := 0.42            # radius in feet
const Z_VIS := 0.62        # visual squash so high arcs stay on screen
const GRAVITY := 34.0

var pos := Vector2(Court.CHECK.x, Court.CHECK.y)
var z := R
var vel := Vector2.ZERO
var vz := 0.0
var state: int = B.LOOSE
var holder := -1
var spin := 0.0
var anim: Dictionary = {}
var dribble_t := 0.0
var players: Array = []       # set by Match; used to ride the handler's hand
var colors := {}
var _dribble_sfx := 0.0

func reset(p: Vector2) -> void:
	pos = p
	z = R
	vel = Vector2.ZERO
	vz = 0.0
	state = B.LOOSE
	holder = -1
	anim.clear()
	dribble_t = 0.0

# ------------------------------------------------------------------ flight

func start_shot(from: Vector2, to: Vector2, dur: float, peak: float) -> void:
	anim = {"kind": "shot", "t": 0.0, "dur": maxf(dur, 0.1), "from": from, "to": to,
		"fz": 7.2, "tz": 10.4, "peak": peak}
	state = B.SHOT
	holder = -1
	z = 7.2

func start_pass(from: Vector2, to: Vector2, dur: float, target: int) -> void:
	anim = {"kind": "pass", "t": 0.0, "dur": maxf(dur, 0.1), "from": from, "to": to,
		"fz": 3.4, "tz": 3.0, "peak": 1.1, "target": target}
	state = B.PASS
	holder = -1
	z = 3.4

func anim_done() -> bool:
	return anim.is_empty()

func progress() -> float:
	if anim.is_empty():
		return 1.0
	return clampf(float(anim["t"]) / float(anim["dur"]), 0.0, 1.0)

## Flight endpoint, used by the host to place the ball when an arc finishes.
func anim_end() -> Vector2:
	if anim.is_empty():
		return pos
	return anim["to"]

func anim_target() -> int:
	return int(anim.get("target", -1))

func drop(v: Vector2, height := 4.0) -> void:
	anim.clear()
	state = B.LOOSE
	holder = -1
	vel = v
	vz = height
	z = maxf(z, height)

func to_net() -> Array:
	return [int(round(pos.x * 100.0)), int(round(pos.y * 100.0)), int(round(z * 100.0)),
		holder, int(state), int(round(vel.x * 100.0)), int(round(vel.y * 100.0)),
		int(round(vz * 100.0))]

func from_net(a: Array) -> void:
	pos = Vector2(int(a[0]) / 100.0, int(a[1]) / 100.0)
	z = int(a[2]) / 100.0
	holder = int(a[3])
	state = int(a[4])
	vel = Vector2(int(a[5]) / 100.0, int(a[6]) / 100.0)
	vz = int(a[7]) / 100.0

# ------------------------------------------------------------------ step

func step(dt: float) -> void:
	if not anim.is_empty():
		_anim_step(dt)
	elif state == B.LOOSE:
		_physics(dt)
	elif state == B.HELD and holder >= 0:
		_follow_holder(dt)

func _anim_step(dt: float) -> void:
	anim["t"] = float(anim["t"]) + dt
	var u := progress()
	var from: Vector2 = anim["from"]
	var to: Vector2 = anim["to"]
	pos = from.lerp(to, u)
	var fz := float(anim["fz"])
	var tz := float(anim["tz"])
	z = lerpf(fz, tz, u) + float(anim["peak"]) * 4.0 * u * (1.0 - u)
	spin += dt * 14.0
	if u >= 1.0:
		# Hand the outcome back to Match (it decides make / miss / catch).
		anim.clear()

func _physics(dt: float) -> void:
	if z <= R and vz < 0.0:
		vz = -vz * 0.6
		vel *= 0.78
		if absf(vz) < 1.2:
			vz = 0.0
			z = R
		if absf(vz) > 2.0:
			Sfx.play("dribble", int(pos.x) % 2, 1.0, 0.35)
	elif z > R or vz != 0.0:
		vz -= GRAVITY * dt
		z += vz * dt
	else:
		# rolling on the deck
		vel = vel.move_toward(Vector2.ZERO, 9.0 * dt)
	pos += vel * dt
	spin += vel.length() * dt * 1.6 + dt * 2.0

func _follow_holder(dt: float) -> void:
	# Dribble bounce next to the handler, or held tight while shooting/passing.
	var hp := holder_pos()
	pos = hp + Vector2(0.95, -0.4)
	dribble_t += dt
	var t := sin(dribble_t * 9.5)
	var new_z := 0.55 + absf(t) * 2.9
	if _dribble_sfx <= 0.0 and new_z < 0.8:
		_dribble_sfx = 0.17
		Sfx.play("dribble", int(absf(hp.x)) % 2, 1.0, 0.5)
	_dribble_sfx = maxf(0.0, _dribble_sfx - dt)
	z = new_z
	spin += dt * 9.0

func holder_pos() -> Vector2:
	if holder >= 0 and holder < players.size():
		var p = players[holder]
		if p != null:
			return p.pos
	return pos

