extends Node3D
## Start menu: a slow orbit around the gym with the main buttons on top.

const PORT := 7777

var _cam: Camera3D
var _cam_angle := 0.0
var _status: Label
var _settings: Control
var _join: Control
var _want_queue := false
var _team_size := 3
var _name_edit: LineEdit
var _url_edit: LineEdit
var _ip_edit: LineEdit
var _port_edit: LineEdit

func _ready() -> void:
	var ap := load("res://scripts/visual/arena3d.gd")
	if ap != null:
		add_child(ap.new())

	_cam = Camera3D.new()
	_cam.fov = 46.0
	_cam.current = true
	add_child(_cam)
	_cam.look_at(Vector3(Court.W / 2.0, 5.0, 18.0))

	Sfx.set_volume(Game.settings.volume)
	_build_ui()
	_wire_net()

# ---------------------------------------------------------------- background

func _process(dt: float) -> void:
	_cam_angle += dt * 0.12
	# stay inside the room: walls sit at x[-30,80] z[-16,66], bleachers are
	# below y=9, so an ellipse inside those bounds never gets occluded.
	var rx := 44.0
	var rz := 34.0
	var cx := Court.W * 0.5 + sin(_cam_angle) * rx
	var cz := Court.H * 0.5 + cos(_cam_angle) * rz
	_cam.position = Vector3(cx, 24.0, cz)
	_cam.look_at(Vector3(Court.W / 2.0, 5.0, 16.0))

# ---------------------------------------------------------------- ui

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)

	var dim := ColorRect.new()
	dim.color = Color(0.01, 0.02, 0.04, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)

	# --- main column ---------------------------------------------------
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 14)
	center.add_child(col)

	var logo := TextureRect.new()
	logo.texture = load("res://assets/logo.png")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.custom_minimum_size = Vector2(370, 222)
	logo.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(logo)

	var title := Label.new()
	title.text = "STREET BALL 3S"
	title.label_settings = UiKit.title_settings(78)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)

	var sub := Label.new()
	sub.text = "3s HALF-COURT  \u2022  DRIBBLE TRICKS  \u2022  ONLINE PLAY"
	sub.label_settings = UiKit.small_settings(20, Color(0.7, 0.8, 1.0, 0.85))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(sub)

	var sep := Control.new()
	sep.custom_minimum_size = Vector2(0, 18)
	col.add_child(sep)

	# --- game mode (1v1 / 2v2 / 3v3) -----------------------------------
	var mode_row := HBoxContainer.new()
	mode_row.alignment = BoxContainer.ALIGNMENT_CENTER
	mode_row.add_theme_constant_override("separation", 10)
	col.add_child(mode_row)
	for m in [["1v1", 1], ["2v2", 2], ["3v3", 3]]:
		var mb := _btn(String(m[0]), func(): _set_mode(int(m[1])))
		mb.custom_minimum_size = Vector2(110, 44)
		mb.add_theme_font_size_override("font_size", 18)
		mode_row.add_child(mb)

	for b in [
		["QUICK GAME", _on_quick],
		["FIND MATCH", _on_find],
		["HOST LAN GAME", _on_host],
		["JOIN LAN GAME", _on_join_panel],
		["SETTINGS", _on_settings],
		["QUIT", func(): get_tree().quit()],
	]:
		var btn := _btn(String(b[0]), b[1])
		col.add_child(btn)

	# --- status line ---------------------------------------------------
	_status = Label.new()
	_status.text = ""
	_status.label_settings = UiKit.small_settings(18, Color(1, 0.85, 0.4))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_status.position.y = -56.0
	root.add_child(_status)

	_settings = _settings_panel(root)
	_join = _join_panel(root)

# ---------------------------------------------------------------- panels

func _settings_panel(root: Control) -> Control:
	var wrap := _panel_wrap(root)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	wrap.add_child(col)

	col.add_child(_heading("SETTINGS"))

	_name_edit = _line("Player name", Net.player_name)
	col.add_child(_row("NAME", _name_edit))
	_url_edit = _line("ws://127.0.0.1:8080", Net.matchmaker_url)
	col.add_child(_row("MATCHMAKER", _url_edit))

	var vol := HSlider.new()
	vol.min_value = 0.0
	vol.max_value = 1.0
	vol.step = 0.05
	vol.value = Game.settings.volume
	vol.custom_minimum_size = Vector2(320, 24)
	vol.value_changed.connect(func(v):
		Game.settings["volume"] = v
		Sfx.set_volume(v))
	col.add_child(_row("VOLUME", vol))

	var fps := CheckButton.new()
	fps.text = "Show FPS"
	fps.button_pressed = Game.settings.show_fps
	fps.toggled.connect(func(v): Game.settings["show_fps"] = v)
	col.add_child(fps)

	var shake := CheckButton.new()
	shake.text = "Camera shake"
	shake.button_pressed = Game.settings.camera_shake
	shake.toggled.connect(func(v): Game.settings["camera_shake"] = v)
	col.add_child(shake)

	col.add_child(_btn("BACK", _close_panels))
	return wrap

func _join_panel(root: Control) -> Control:
	var wrap := _panel_wrap(root)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	wrap.add_child(col)

	col.add_child(_heading("JOIN LAN GAME"))
	_ip_edit = _line("192.168.1.20", "127.0.0.1")
	col.add_child(_row("HOST IP", _ip_edit))
	_port_edit = _line("7777", "7777")
	col.add_child(_row("PORT", _port_edit))

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	row.add_child(_btn("JOIN", _on_join))
	row.add_child(_btn("BACK", _close_panels))
	col.add_child(row)
	return wrap

func _panel_wrap(root: Control) -> Control:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.66)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiKit.style_panel())
	panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(panel)
	dim.visible = false
	return dim

func _close_panels() -> void:
	_settings.visible = false
	_join.visible = false
	Sfx.play("ui")

# ---------------------------------------------------------------- actions

func _set_mode(n: int) -> void:
	_team_size = clampi(n, 1, 3)
	Net.team_size = _team_size
	Sfx.play("ui")
	_status.text = "%dv%d selected" % [_team_size, _team_size]

func _on_quick() -> void:
	Sfx.play("ui")
	Game.start_offline(_team_size)

func _on_find() -> void:
	Sfx.play("ui")
	_want_queue = true
	Net.team_size = _team_size
	_status.text = "Connecting to matchmaker..."
	Net.connect_matchmaker(_url_edit.text.strip_edges())

func _on_host() -> void:
	Sfx.play("ui")
	Net.leave_game()
	Net.team_size = _team_size
	var ip := Net.host_game(PORT)
	if ip == "":
		_status.text = "Could not open port %d (already in use?)" % PORT
		return
	Game.go(Game.SCENE_LOBBY)

func _on_join_panel() -> void:
	Sfx.play("ui")
	_settings.visible = false
	_join.visible = true

func _on_join() -> void:
	Sfx.play("ui")
	var ip := _ip_edit.text.strip_edges()
	if ip.is_empty():
		ip = "127.0.0.1"
	var port := int(_port_edit.text.strip_edges())
	if port <= 0:
		port = PORT
	Net.leave_game()
	if Net.join_game(ip, port):
		Game.go(Game.SCENE_LOBBY)
	else:
		_status.text = "Could not reach %s:%d" % [ip, port]

func _on_settings() -> void:
	Sfx.play("ui")
	_join.visible = false
	_settings.visible = true

# ---------------------------------------------------------------- net wiring

func _wire_net() -> void:
	# Named handlers (not lambdas): connections to methods are dropped
	# automatically when this scene is freed, so no stale handlers fire later.
	Net.connection_changed.connect(_on_connection_changed)
	Net.queue_update.connect(_on_queue_update)
	Net.matchmaking_error.connect(_on_matchmaking_error)
	Net.match_starting.connect(_on_match_starting)
	# matchmaking found us a room -> go meet the other players
	Net.match_found.connect(_on_match_found)

func _on_connection_changed(ok: bool) -> void:
	if ok:
		if _want_queue:
			_status.text = "Searching for a game..."
			Net.queue_match(_team_size * 2)
		else:
			_status.text = "Connected to matchmaker"
	elif _want_queue:
		_status.text = "Matchmaker unreachable"
		_want_queue = false

func _on_queue_update(pos: int, players: int, target: int) -> void:
	_status.text = "In queue  %d/%d   (position %d)" % [players, target, pos]

func _on_matchmaking_error(reason: String) -> void:
	_status.text = reason
	_want_queue = false

func _on_match_starting(cfg: Dictionary) -> void:
	Game.match_config = cfg
	Game.go(Game.SCENE_MATCH)

func _on_match_found(_info: Dictionary) -> void:
	Game.go(Game.SCENE_LOBBY)

# ---------------------------------------------------------------- helpers

func _btn(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(360, 54)
	b.add_theme_font_size_override("font_size", 21)
	b.add_theme_stylebox_override("normal", UiKit.style_btn())
	b.add_theme_stylebox_override("hover", UiKit.style_btn(true))
	b.add_theme_stylebox_override("pressed", UiKit.style_btn(true))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.pressed.connect(cb)
	return b

func _heading(text: String) -> Label:
	var h := Label.new()
	h.text = text
	h.label_settings = UiKit.title_settings(34)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return h

func _row(label: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := Label.new()
	l.text = label
	l.label_settings = UiKit.small_settings(15, Color(1, 1, 1, 0.6))
	l.custom_minimum_size = Vector2(140, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row

func _line(placeholder: String, value: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = value
	e.max_length = 48
	return e
