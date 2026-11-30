class_name TouchControls
extends Control
## On-screen controls for phones: a floating left thumbstick plus an action
## button cluster on the right. Everything drives the normal Input actions, so
## the simulation can't tell a finger from a key. Created by the match only
## when Game.touch is set.

const STICK_R := 88.0         # max thumbstick travel, in screen units
const DEAD := 0.16            # ignore tiny drift inside the dead zone

var match_ref: Match = null

var _zone: Control
var _btns: Array = []
var _stick_on := false
var _stick_idx := -1
var _stick_at := Vector2.ZERO
var _knob := Vector2.ZERO
var _gameplay_on := true
var _vp := Vector2(-1, -1)

## A round action button. Press = Input.action_press, release = release, so
## hold-to-charge (SHOOT) and the J+L chord work exactly like the keyboard.
class TouchBtn:
	extends Control
	var action := ""
	var label := ""
	var radius := 46.0
	var col := Color(0.45, 0.7, 1.0)
	var fill := Color(0.04, 0.09, 0.2, 0.72)
	var label_size := 30
	var _held := false

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventScreenTouch:
			if event.pressed:
				hold()
			else:
				let_go()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			# desktop (--touch) testing; on phones the emulated mouse is
			# harmless because hold()/let_go() are idempotent.
			if event.pressed:
				hold()
			else:
				let_go()

	func hold() -> void:
		if _held:
			return
		_held = true
		Input.action_press(action)
		queue_redraw()

	func let_go() -> void:
		if not _held:
			return
		_held = false
		Input.action_release(action)
		queue_redraw()

	func _exit_tree() -> void:
		let_go()

	func _draw() -> void:
		var c := size * 0.5
		var bg := fill
		if _held:
			bg = Color(minf(bg.r + 0.3, 1.0), minf(bg.g + 0.3, 1.0),
				minf(bg.b + 0.3, 1.0), minf(bg.a + 0.15, 1.0))
		draw_circle(c, radius, bg)
		draw_arc(c, radius - 2.0, 0.0, TAU, 48, col, 3.0, true)
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(c.x, c.y + label_size * 0.35), label,
			HORIZONTAL_ALIGNMENT_CENTER, -1, label_size, Color.WHITE)

## Invisible hit area over the left of the screen; forwards events to the host.
class StickZone:
	extends Control
	var host = null

	func _gui_input(event: InputEvent) -> void:
		if host != null:
			host.stick_event(event)

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_zone = StickZone.new()
	_zone.host = self
	_zone.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_zone)

	_add_btn("shoot", "SHOOT", 64.0,
		Color(1.0, 0.6, 0.25), Color(0.25, 0.1, 0.02, 0.72), 24)
	_add_btn("btn_j", "J", 46.0,
		Color(0.45, 0.7, 1.0), Color(0.04, 0.09, 0.2, 0.72), 32)
	_add_btn("btn_l", "L", 46.0,
		Color(0.45, 0.7, 1.0), Color(0.04, 0.09, 0.2, 0.72), 32)
	_add_btn("trick_step", "K", 46.0,
		Color(0.45, 0.7, 1.0), Color(0.04, 0.09, 0.2, 0.72), 32)
	_add_btn("pass", "PASS", 46.0,
		Color(0.9, 0.9, 0.95, 0.8), Color(0.1, 0.1, 0.13, 0.7), 17)
	_add_btn("sprint", "SPRINT", 46.0,
		Color(0.4, 1.0, 0.55), Color(0.03, 0.14, 0.06, 0.72), 15)
	_add_btn("pause", "II", 30.0,
		Color(1, 1, 1, 0.7), Color(0.08, 0.08, 0.1, 0.7), 24)

	_layout()

func _add_btn(act: String, lab: String, r: float, border: Color,
		bg: Color, fs: int) -> void:
	var b := TouchBtn.new()
	b.action = act
	b.label = lab
	b.radius = r
	b.col = border
	b.fill = bg
	b.label_size = fs
	add_child(b)
	_btns.append(b)

## Right-thumb cluster (arc around the bottom-right corner) + pause up top.
## J and L sit side by side so the euro-step chord is a thumb roll away.
func _layout() -> void:
	var vp := get_viewport_rect().size
	_zone.position = Vector2.ZERO
	_zone.size = Vector2(vp.x * 0.45, vp.y)
	var spots := {
		"shoot": Vector2(vp.x - 120, vp.y - 150),
		"btn_j": Vector2(vp.x - 330, vp.y - 110),
		"btn_l": Vector2(vp.x - 225, vp.y - 100),
		"trick_step": Vector2(vp.x - 330, vp.y - 245),
		"pass": Vector2(vp.x - 215, vp.y - 240),
		"sprint": Vector2(vp.x - 95, vp.y - 315),
		"pause": Vector2(vp.x - 46, 46),
	}
	for b in _btns:
		var c: Vector2 = spots.get(b.action, Vector2.ZERO)
		var s: float = b.radius * 2.0
		b.position = c - Vector2(s, s) * 0.5
		b.size = Vector2(s, s)

# ------------------------------------------------------------------ stick

## Called by the zone for every touch/drag/release (and the mouse, for
## desktop testing). First finger down inside the zone owns the stick.
func stick_event(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed and not _stick_on:
			_start_stick(event.position, event.index)
		elif not event.pressed and event.index == _stick_idx:
			_end_stick()
	elif event is InputEventScreenDrag and event.index == _stick_idx:
		_move_stick(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and not _stick_on:
			_start_stick(event.position, 0)
		elif not event.pressed and _stick_on:
			_end_stick()
	elif event is InputEventMouseMotion and _stick_on \
			and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_move_stick(event.position)

func _start_stick(at: Vector2, idx: int) -> void:
	_stick_on = true
	_stick_idx = idx
	_stick_at = at
	_knob = at
	queue_redraw()

func _move_stick(at: Vector2) -> void:
	var d := at - _stick_at
	if d.length() > STICK_R:
		d = d.normalized() * STICK_R
	_knob = _stick_at + d
	var v := d / STICK_R
	if v.length() < DEAD:
		v = Vector2.ZERO
	_feed(v)
	queue_redraw()

func _end_stick() -> void:
	_stick_on = false
	_stick_idx = -1
	_feed(Vector2.ZERO)
	queue_redraw()

## Screen space maps straight onto the move actions (y down = move_down),
## with the analog magnitude preserved: half tilt = walk, full = run.
func _feed(v: Vector2) -> void:
	_set_action("move_right", maxf(v.x, 0.0))
	_set_action("move_left", maxf(-v.x, 0.0))
	_set_action("move_down", maxf(v.y, 0.0))
	_set_action("move_up", maxf(-v.y, 0.0))

func _set_action(act: String, strength: float) -> void:
	if strength > 0.0:
		Input.action_press(act, strength)
	else:
		Input.action_release(act)

# ------------------------------------------------------------------ frame

func _process(_delta: float) -> void:
	var vp := get_viewport_rect().size
	if vp != _vp:
		_vp = vp
		_layout()
	queue_redraw()
	if match_ref == null:
		return
	# Pause / game-over overlays bring their own tappable buttons, so the
	# gameplay pad steps aside (and never leaves a stuck action behind).
	var want := not match_ref.paused and match_ref.phase != Match.Phase.GAMEOVER
	if want != _gameplay_on:
		_gameplay_on = want
		_zone.visible = want
		for b in _btns:
			b.visible = want
			if not want:
				b.let_go()
		if not want and _stick_on:
			_end_stick()

func _exit_tree() -> void:
	if _stick_on:
		_end_stick()
	for b in _btns:
		b.let_go()

func _draw() -> void:
	if not _stick_on:
		return
	draw_circle(_stick_at, STICK_R, Color(0, 0, 0, 0.25))
	draw_arc(_stick_at, STICK_R, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 3.0, true)
	draw_circle(_knob, 40.0, Color(0.5, 0.75, 1.0, 0.6))
	draw_arc(_knob, 40.0, 0.0, TAU, 40, Color(1, 1, 1, 0.5), 2.0, true)
