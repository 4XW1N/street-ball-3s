class_name HUD
extends Control
## Screen-space overlay: scoreboard, shot clock, style meters, banners,
## pause menu and the final score card.

var match_ref: Match = null

var _font: Font
var _big: Font
var _click := Rect2()
var _click2 := Rect2()

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_big = ThemeDB.fallback_font
	z_index = 100

func _process(_delta: float) -> void:
	queue_redraw()

## The pause / game-over cards are drawn, not real Buttons: wire the taps
## (touch on phones, mouse everywhere). The touch pad hides while an overlay
## is up, so nothing else swallows these events first.
func _unhandled_input(event: InputEvent) -> void:
	if match_ref == null:
		return
	var pos := Vector2(-1, -1)
	var down := false
	if Game.touch and event is InputEventScreenTouch:
		down = event.pressed
		pos = event.position
	elif not Game.touch and event is InputEventMouseButton \
			and event.button_index == MOUSE_BUTTON_LEFT:
		down = event.pressed
		pos = event.position
	if not down or pos.x < 0.0:
		return
	if match_ref.paused:
		if _click2 != Rect2() and _click2.has_point(pos):
			Sfx.play("ui")
			match_ref._leave()
		elif _click.has_point(pos):
			Sfx.play("ui")
			match_ref.paused = false
	elif match_ref.phase == Match.Phase.GAMEOVER and _click.has_point(pos):
		Sfx.play("ui")
		match_ref._leave()

# ------------------------------------------------------------------ draw

func _draw() -> void:
	if match_ref == null:
		return
	var vp := get_viewport_rect().size
	_scoreboard(vp)
	_style_meters(vp)
	_controls(vp)
	_local_meter(vp)

	if not match_ref.banner["text"].is_empty():
		_banner(vp)
	if match_ref.phase == Match.Phase.GAMEOVER:
		_game_over(vp)
	elif match_ref.paused:
		_pause(vp)
	elif match_ref.intro_t > 0.0:
		_intro(vp)

# top strip -------------------------------------------------------------

func _scoreboard(vp: Vector2) -> void:
	var w := 700.0
	var rect := Rect2((vp.x - w) * 0.5, 6, w, 84)
	_panel(rect)
	var c0: Color = Models.team_colors(0).kit
	var c1: Color = Models.team_colors(1).kit

	_text(Models.team_colors(0).name, rect.position + Vector2(22, 32), 21, c0,
		HORIZONTAL_ALIGNMENT_LEFT, 240)
	_text(Models.team_colors(1).name, rect.position + Vector2(w - 22, 32), 21, c1,
		HORIZONTAL_ALIGNMENT_RIGHT, 240)
	_text("%d  -  %d" % [match_ref.score[0], match_ref.score[1]],
		rect.position + Vector2(w * 0.5, 64), 44, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 340)
	_text("FIRST TO %d" % int(Game.RULES.target_score),
		rect.position + Vector2(w * 0.5, 80), 13, Color(1, 1, 1, 0.45),
		HORIZONTAL_ALIGNMENT_CENTER, 340)

	# shot clock in its own box, right of the board
	var sc := maxi(int(ceil(match_ref.shot_clock)), 0)
	var sc_col := Color(1, 0.35, 0.25) if sc <= 3 else Color(1, 0.92, 0.35)
	var box := Rect2(rect.end.x + 14, rect.position.y, 76, 76)
	draw_rect(box, Color(0, 0, 0, 0.72))
	draw_rect(box, Color(0.5, 0.7, 1.0, 0.5), false, 2.0)
	_text("%02d" % sc, box.position + Vector2(38, 56), 44, sc_col,
		HORIZONTAL_ALIGNMENT_CENTER, 76)
	_text("SHOT", box.position + Vector2(38, 70), 11, Color(1, 1, 1, 0.5),
		HORIZONTAL_ALIGNMENT_CENTER, 76)

	# shot clock / period info on the left of the board
	var box2 := Rect2(rect.position.x - 90, rect.position.y, 76, 76)
	draw_rect(box2, Color(0, 0, 0, 0.72))
	draw_rect(box2, Color(0.5, 0.7, 1.0, 0.5), false, 2.0)
	_text("%d" % maxi(int(ceil(match_ref.clock / 60.0)), 1),
		box2.position + Vector2(38, 52), 34, Color(1, 1, 1, 0.9),
		HORIZONTAL_ALIGNMENT_CENTER, 76)
	_text("PERIOD", box2.position + Vector2(38, 70), 11, Color(1, 1, 1, 0.5),
		HORIZONTAL_ALIGNMENT_CENTER, 76)

# team style -------------------------------------------------------------

func _style_meters(vp: Vector2) -> void:
	for t in 2:
		var col: Color = Models.team_colors(t).kit
		var total := 0.0
		var combo := 0
		var fires := 0
		var count := 0
		for p in match_ref.players:
			if p.team == t:
				total += p.style
				count += 1
				combo = maxi(combo, p.combo)
				if p.fire_t > 0.0:
					fires += 1
		var avg := total / maxf(float(count), 1.0)
		var x := 24.0 if t == 0 else vp.x - 24.0 - 300.0
		var y := 110.0
		_panel(Rect2(x, y, 300, 66))
		var label := "STYLE"
		if combo >= 2:
			label = "x%d COMBO" % combo
		if fires > 0:
			label = "ON FIRE!"
		_text(label, Vector2(x + 16, y + 24), 16,
			Color(1, 0.75, 0.2) if fires > 0 else Color(1, 1, 1, 0.85),
			HORIZONTAL_ALIGNMENT_LEFT, 270)
		# meter track
		var tr := Rect2(x + 16, y + 36, 268, 14)
		draw_rect(tr, Color(0, 0, 0, 0.55))
		var fill := tr.size.x * clampf(avg / 100.0, 0.0, 1.0)
		draw_rect(Rect2(tr.position, Vector2(fill, tr.size.y)), col)
		if fires > 0:
			draw_rect(tr, Color(1, 0.8, 0.3, 0.9), false, 2.0)

# controls ---------------------------------------------------------------

func _controls(vp: Vector2) -> void:
	if Game.touch:
		# the on-screen buttons carry their own labels; one line is enough
		_text("HOLD SHOOT to aim   J crossover   K stepback   L drive   J+L euro   PASS calls it",
			Vector2(vp.x * 0.5, 104), 14, Color(1, 1, 1, 0.55),
			HORIZONTAL_ALIGNMENT_CENTER, vp.x - 60)
		return
	_panel(Rect2(12, vp.y - 96, 730, 92))
	var lines := [
		"WASD move   SHIFT sprint   SPACE shoot / block",
		"J steal / crossover   K stepback   L drive   J+L euro step",
		"E pass / call for ball   I spin   U behind-back",
	]
	for i in lines.size():
		_text(lines[i], Vector2(24, vp.y - 78 + i * 22), 15, Color(1, 1, 1, 0.75),
			HORIZONTAL_ALIGNMENT_LEFT, 700)
	_text("ESC pause", Vector2(vp.x - 24, vp.y - 146), 15, Color(1, 1, 1, 0.55),
		HORIZONTAL_ALIGNMENT_RIGHT, 240)

# local player meter ------------------------------------------------------

func _local_meter(vp: Vector2) -> void:
	var p := match_ref.local_player()
	if p == null:
		return
	var x := vp.x - 324.0
	var y := vp.y - 130.0
	if Game.touch:
		y = 186.0   # clear of the action button cluster
	_panel(Rect2(x, y, 300, 106))
	_text(p.pname, Vector2(x + 16, y + 26), 18, Color(1, 1, 1, 0.95), HORIZONTAL_ALIGNMENT_LEFT, 268)
	_text("PTS %d   TRICKS %d   STEALS %d" % [p.pts, p.tricks_landed, p.steals],
		Vector2(x + 16, y + 50), 13, Color(1, 1, 1, 0.55), HORIZONTAL_ALIGNMENT_LEFT, 268)

	var tr := Rect2(x + 16, y + 64, 268, 16)
	draw_rect(tr, Color(0, 0, 0, 0.55))
	var fill := tr.size.x * clampf(p.style / 100.0, 0.0, 1.0)
	draw_rect(Rect2(tr.position, Vector2(fill, tr.size.y)),
		Color(1, 0.6, 0.1) if p.fire_t > 0.0 else Models.team_colors(p.team).kit)
	# combo chips
	for i in mini(p.combo, 8):
		draw_rect(Rect2(x + 16 + i * 18, y + 86, 14, 8), Color(1, 0.85, 0.3, 0.9))

# banner ------------------------------------------------------------------

func _banner(vp: Vector2) -> void:
	var b: Dictionary = match_ref.banner
	var u := 1.0 - clampf(float(b["t"]) / float(b["dur"]), 0.0, 1.0)
	var col: Color = b["color"]
	col.a = clampf(u * 2.0, 0.0, 1.0)
	var size := 64.0
	_text(String(b["text"]), Vector2(vp.x * 0.5, vp.y * 0.34), size, col,
		HORIZONTAL_ALIGNMENT_CENTER, 1400)

func _intro(vp: Vector2) -> void:
	var col := Color(1, 1, 1, clampf(match_ref.intro_t, 0.0, 1.0))
	_text("CHECK THE BALL", Vector2(vp.x * 0.5, vp.y * 0.42), 40, Color(1, 0.9, 0.5, col.a),
		HORIZONTAL_ALIGNMENT_CENTER, 1200)

# overlays ----------------------------------------------------------------

func _pause(vp: Vector2) -> void:
	draw_rect(Rect2(0, 0, vp.x, vp.y), Color(0, 0, 0, 0.72))
	_text("PAUSED", Vector2(vp.x * 0.5, vp.y * 0.36), 64, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 900)
	var r1 := _button(vp * 0.5 + Vector2(-160, 60), Vector2(320, 58), "RESUME")
	var r2 := _button(vp * 0.5 + Vector2(-160, 130), Vector2(320, 58), "QUIT TO MENU")
	var hint := "ENTER resume    Q quit to menu" if not Game.touch \
		else "TAP RESUME OR QUIT"
	_text(hint, Vector2(vp.x * 0.5, vp.y * 0.5 + 215), 17,
		Color(1, 1, 1, 0.6), HORIZONTAL_ALIGNMENT_CENTER, 800)
	_click = r1
	_click2 = r2

func _game_over(vp: Vector2) -> void:
	draw_rect(Rect2(0, 0, vp.x, vp.y), Color(0, 0, 0, 0.78))
	var winner := match_ref.winner
	var wcol: Color = Models.team_colors(winner).kit
	_text("GAME OVER", Vector2(vp.x * 0.5, vp.y * 0.2), 58, Color(1, 1, 1, 0.95),
		HORIZONTAL_ALIGNMENT_CENTER, 1000)
	_text("%s WINS" % Models.team_colors(winner).name, Vector2(vp.x * 0.5, vp.y * 0.3),
		40, wcol, HORIZONTAL_ALIGNMENT_CENTER, 1000)
	_text("%d  -  %d" % [match_ref.score[0], match_ref.score[1]],
		Vector2(vp.x * 0.5, vp.y * 0.4), 56, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 700)

	# stat lines
	var y := vp.y * 0.47
	for p in match_ref.players:
		var col: Color = Models.team_colors(p.team).kit
		_text("%s  %d pts  %d tricks  %d stls  %d blks" %
			[p.pname, p.pts, p.tricks_landed, p.steals, p.blocks],
			Vector2(vp.x * 0.5, y), 16, col, HORIZONTAL_ALIGNMENT_CENTER, 900)
		y += 24

	var r := _button(vp * 0.5 + Vector2(-170, vp.y * 0.19), Vector2(340, 60), "BACK TO MENU")
	_text("ENTER" if not Game.touch else "TAP", Vector2(vp.x * 0.5, vp.y * 0.9), 16,
		Color(1, 1, 1, 0.5), HORIZONTAL_ALIGNMENT_CENTER, 300)
	_click = r

# helpers -----------------------------------------------------------------

func _button(at: Vector2, size: Vector2, label: String) -> Rect2:
	var r := Rect2(at, size)
	var hover := r.has_point(get_local_mouse_position())
	draw_rect(r, Color(0.16, 0.36, 0.75) if hover else Color(0.08, 0.16, 0.34))
	draw_rect(r, Color(0.5, 0.8, 1.0, 0.8), false, 2.0)
	_text(label, at + Vector2(size.x * 0.5, size.y * 0.62), 24, Color.WHITE,
		HORIZONTAL_ALIGNMENT_CENTER, size.x - 20)
	return r

func _panel(r: Rect2) -> void:
	draw_rect(r, Color(0, 0, 0, 0.62))
	draw_rect(r, Color(0.4, 0.65, 1.0, 0.35), false, 2.0)

func _text(s: String, at: Vector2, size: float, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	# draw_string puts the alignment box's LEFT edge at `at`, so shift it so the
	# text really centres / ends where the caller asked for.
	var pos := at
	if width > 0.0:
		if align == HORIZONTAL_ALIGNMENT_RIGHT:
			pos.x -= width
		elif align == HORIZONTAL_ALIGNMENT_CENTER:
			pos.x -= width * 0.5
	draw_string(_font, pos, s, align, width, size, col)
