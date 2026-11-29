class_name InputState
extends RefCounted
## One frame of player intent. Movement is continuous (sent often, unreliable),
## discrete actions are queued as events (sent reliably).

const EV_SHOOT_DOWN := 1
const EV_SHOOT_UP := 2
const EV_PASS := 3
const EV_STEAL := 4
const EV_TRICK_CROSS := 5
const EV_TRICK_SPIN := 6
const EV_TRICK_BACK := 7
const EV_TRICK_STEP := 8
const EV_TRICK_EURO := 9
const EV_DRIVE := 10

const ALL_TRICKS := [
	EV_TRICK_CROSS, EV_TRICK_SPIN, EV_TRICK_BACK, EV_TRICK_STEP,
	EV_TRICK_EURO, EV_DRIVE,
]

## Two presses within this window count as a J+L chord (euro step).
const CHORD_MS := 300

var mx := 0.0
var my := 0.0
var sprint := false
var events: Array[int] = []

var _j_at := -999999
var _l_at := -999999

func clear_events() -> void:
	events.clear()

func add(ev: int) -> void:
	events.append(ev)

func move_vec() -> Vector2:
	var v := Vector2(mx, my)
	if v.length_squared() > 1.0:
		v = v.normalized()
	return v

## Read the local keyboard/mouse into this state.
## `possession` = our local baller currently holds the ball (J then means
## crossover instead of steal).
func collect_local(possession := true) -> void:
	mx = Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	my = Input.get_action_strength("move_down") - Input.get_action_strength("move_up")
	sprint = Input.is_action_pressed("sprint")
	if Input.is_action_just_pressed("shoot"):
		add(EV_SHOOT_DOWN)
	if Input.is_action_just_released("shoot"):
		add(EV_SHOOT_UP)
	if Input.is_action_just_pressed("pass"):
		add(EV_PASS)
	if Input.is_action_just_pressed("trick_spin"):
		add(EV_TRICK_SPIN)
	if Input.is_action_just_pressed("trick_back"):
		add(EV_TRICK_BACK)
	if Input.is_action_just_pressed("trick_step"):
		add(EV_TRICK_STEP)

	# J and L: chord-aware. J alone = steal (defense) / crossover (offense),
	# L alone = drive, J+L pressed together = euro step.
	var now := Time.get_ticks_msec()
	var j_now := Input.is_action_just_pressed("btn_j")
	var l_now := Input.is_action_just_pressed("btn_l")
	if j_now:
		_j_at = now
	if l_now:
		_l_at = now
	var chord := false
	if possession:
		chord = (j_now and (l_now or now - _l_at <= CHORD_MS)) \
			or (l_now and (j_now or now - _j_at <= CHORD_MS))
	if chord:
		add(EV_TRICK_EURO)
	elif j_now:
		add(EV_TRICK_CROSS if possession else EV_STEAL)
	elif l_now:
		add(EV_DRIVE)

func encode() -> Array:
	return [snappedf(mx, 0.01), snappedf(my, 0.01), 1 if sprint else 0, events.duplicate()]

func decode(a: Array) -> void:
	mx = float(a[0])
	my = float(a[1])
	sprint = int(a[2]) == 1
	events.clear()
	for e in a[3]:
		events.append(int(e))
