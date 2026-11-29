extends Control
## Room lobby: who is in the game, the address to share, and start/leave.

var _list: VBoxContainer
var _status: Label
var _start: Button
var _room_label: Label
var _auto_t := -1.0

func _ready() -> void:
	_build_ui()
	# Named handlers: method connections are dropped when this scene is freed.
	Net.lobby_changed.connect(_refresh)
	Net.matchmaking_error.connect(_on_matchmaking_error)
	Net.connection_changed.connect(_on_connection_changed)
	Net.match_starting.connect(_on_match_starting)
	_refresh()

func _on_matchmaking_error(reason: String) -> void:
	if is_inside_tree():
		_status.text = reason

func _on_connection_changed(ok: bool) -> void:
	if not ok and Net.role == Net.Role.OFFLINE and is_inside_tree():
		Game.go(Game.SCENE_MENU)

func _on_match_starting(cfg: Dictionary) -> void:
	Game.match_config = cfg
	Game.go(Game.SCENE_MATCH)

func _process(dt: float) -> void:
	# Matchmade rooms auto-start a few seconds after everyone has checked in
	# (LAN rooms keep the manual START button).
	if Net.role != Net.Role.HOST:
		return
	if String(Net.room_info.get("room", "")).is_empty():
		return
	if Net.is_ready_to_start():
		if _auto_t < 0.0:
			_auto_t = 3.0
		_auto_t -= dt
		if _auto_t <= 0.0:
			_auto_t = -1.0
			_on_start()
	else:
		_auto_t = -1.0

# ---------------------------------------------------------------- ui

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.03, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 16)
	center.add_child(col)

	var title := Label.new()
	title.text = "LOBBY"
	title.label_settings = UiKit.title_settings(64)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)

	_room_label = Label.new()
	_room_label.label_settings = UiKit.small_settings(19, Color(0.7, 0.85, 1.0))
	_room_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_room_label)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiKit.style_panel())
	panel.custom_minimum_size = Vector2(520, 0)
	col.add_child(panel)

	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 8)
	panel.add_child(_list)

	_status = Label.new()
	_status.text = "Waiting for players..."
	_status.label_settings = UiKit.small_settings(18, Color(1, 0.85, 0.4))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_status)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 18)
	col.add_child(row)

	_start = Button.new()
	_start.text = "START GAME"
	_start.custom_minimum_size = Vector2(300, 56)
	_start.add_theme_font_size_override("font_size", 21)
	_start.add_theme_stylebox_override("normal", UiKit.style_btn())
	_start.add_theme_stylebox_override("hover", UiKit.style_btn(true))
	_start.add_theme_stylebox_override("pressed", UiKit.style_btn(true))
	_start.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_start.pressed.connect(_on_start)
	row.add_child(_start)

	var leave := Button.new()
	leave.text = "LEAVE"
	leave.custom_minimum_size = Vector2(180, 56)
	leave.add_theme_font_size_override("font_size", 21)
	leave.add_theme_stylebox_override("normal", UiKit.style_btn())
	leave.add_theme_stylebox_override("hover", UiKit.style_btn(true))
	leave.add_theme_stylebox_override("pressed", UiKit.style_btn(true))
	leave.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	leave.pressed.connect(_on_leave)
	row.add_child(leave)

# ---------------------------------------------------------------- data

func _refresh() -> void:
	if not is_inside_tree():
		return
	var online := Net.role != Net.Role.OFFLINE and not String(Net.room_info.get("room", "")).is_empty()
	_room_label.text = "ONLINE \u2022 room %s" % String(Net.room_info.get("room", "?")) if online \
		else "LAN \u2022 host address: %s:7777" % Net.local_ip()

	for c in _list.get_children():
		c.queue_free()
	var peers := Net.lobby_peers()
	if peers.is_empty():
		peers = [{"id": 1, "name": Net.player_name}]
	for p in peers:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var dot := ColorRect.new()
		dot.color = Color(0.3, 1.0, 0.55) if int(p["id"]) == 1 else Color(0.5, 0.6, 0.8)
		dot.custom_minimum_size = Vector2(14, 14)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(dot)
		var n := Label.new()
		n.text = "%s  (peer %d)" % [String(p["name"]), int(p["id"])]
		n.label_settings = UiKit.small_settings(20, Color(1, 1, 1, 0.92))
		row.add_child(n)
		_list.add_child(row)

	# AI filler note
	var note := Label.new()
	note.text = "Empty spots are filled with AI ballers"
	note.label_settings = UiKit.small_settings(15, Color(1, 1, 1, 0.45))
	_list.add_child(note)

	if Net.role == Net.Role.HOST:
		_start.visible = true
		_start.text = "START GAME"
		_status.text = "You are the host \u2014 start when ready"
	else:
		_start.visible = false
		_status.text = "Waiting for the host to start..."

# ---------------------------------------------------------------- actions

func _on_start() -> void:
	if Net.role != Net.Role.HOST:
		return
	Sfx.play("ui")
	Net.start_match()

func _on_leave() -> void:
	Sfx.play("ui")
	Net.leave_game()
	Net.disconnect_matchmaker()
	Game.go(Game.SCENE_MENU)
