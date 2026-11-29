class_name UiKit
extends RefCounted

static func title_settings(size: int) -> LabelSettings:
	var s := LabelSettings.new()
	s.font_size = size
	s.font_color = Color(1, 0.95, 0.9)
	s.outline_size = 8
	s.outline_color = Color(0, 0, 0, 0.8)
	return s

static func small_settings(size: int, col: Color) -> LabelSettings:
	var s := LabelSettings.new()
	s.font_size = size
	s.font_color = col
	s.outline_size = 5
	s.outline_color = Color(0, 0, 0, 0.75)
	return s

static func style_panel() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0, 0, 0, 0.75)
	s.set_corner_radius_all(8)
	s.set_border_width_all(2)
	s.border_color = Color(0.3, 0.6, 1.0, 0.5)
	s.content_margin_left = 20
	s.content_margin_right = 20
	s.content_margin_top = 20
	s.content_margin_bottom = 20
	return s

static func style_btn(hover := false) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.2, 0.4, 0.8) if hover else Color(0.1, 0.2, 0.4)
	s.set_corner_radius_all(4)
	s.content_margin_bottom = 12
	s.content_margin_top = 12
	return s
