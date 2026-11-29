class_name Arena3D
extends Node3D
## Procedural streetball gym: hardwood floor with painted lines (drawn into an
## Image at runtime), the hoop assembly, walls, bleachers and lighting.
##
## Court space (x, y) in feet maps to world space (x, 0, y): +Y world is up,
## court y = 0 is the baseline under the hoop, y = 47 the half-court line.

const PPF := 20.0                       # floor texture pixels per foot
const WHITE := Color(0.97, 0.97, 0.95)

var accent := Color(0.12, 0.35, 0.9)

func _ready() -> void:
	_build_floor()
	_build_hoop()
	_build_room()
	_build_lights()

# ------------------------------------------------------------------ floor

func _build_floor() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _court_texture()
	mat.roughness = 0.55
	mat.metallic = 0.0

	var mesh := PlaneMesh.new()
	mesh.size = Vector2(Court.W, Court.H)
	mesh.material = mat

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Vector3(Court.W * 0.5, 0.0, Court.H * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)

## Half-court markings rendered into an image (court y is flipped so the
## texture's top row is the half-court line, matching PlaneMesh UVs).
func _court_texture() -> ImageTexture:
	var w := int(Court.W * PPF)
	var h := int(Court.H * PPF)
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var wood := Color(0.82, 0.64, 0.44)
	img.fill(wood)

	# plank seams running the length of the floor
	var seam := wood.lerp(Color(0.42, 0.31, 0.20), 0.32)
	for x in range(4, int(Court.W), 4):
		_ln(img, Vector2(x, 0), Vector2(x, Court.H), 0.14, seam)

	var lw := 0.22
	# boundary
	_rc(img, Vector2.ZERO, Vector2(Court.W, Court.H), lw, WHITE)
	# the paint
	var kx := Court.W / 2.0 - Court.PAINT_W / 2.0
	var k0 := Vector2(kx, 0.0)
	var k1 := Vector2(kx + Court.PAINT_W, Court.PAINT_D)
	_fill(img, k0, k1, accent.lerp(Color.BLACK, 0.3))
	_rc(img, k0, k1, lw, WHITE)

	# three point arc (angle where it meets the corner line, then across)
	var ca := atan2(Court.CORNER_Y - Court.HOOP.y, Court.CORNER_X)
	_arc(img, Court.HOOP, Court.THREE_R, ca, PI - ca, lw, WHITE)
	_ln(img, Vector2(Court.W / 2.0 - Court.CORNER_X, 0.0),
		Vector2(Court.W / 2.0 - Court.CORNER_X, Court.CORNER_Y), lw, WHITE)
	_ln(img, Vector2(Court.W / 2.0 + Court.CORNER_X, 0.0),
		Vector2(Court.W / 2.0 + Court.CORNER_X, Court.CORNER_Y), lw, WHITE)

	# free throw circle (only the half inside the court matters)
	_arc(img, Court.FT, Court.FT_R, 0.0, PI, lw, WHITE)
	# restricted arc
	_arc(img, Court.HOOP, Court.RESTRICT_R, 0.0, PI, 0.18, WHITE)
	# check spot + half court arc
	_disc_court(img, Court.CHECK, 1.0, WHITE)
	_arc(img, Vector2(Court.W / 2.0, Court.H), 6.0, PI, TAU, lw, WHITE)
	# rim painted on the floor
	_disc_court(img, Court.HOOP, Court.RIM_R, Color(1.0, 0.45, 0.05))

	return ImageTexture.create_from_image(img)

# ------------------------------------------------------------------ hoop

func _build_hoop() -> void:
	var steel := Color(0.14, 0.15, 0.19)
	var hx := Court.W / 2.0

	# pole behind the baseline + padding
	_cyl(Vector3(hx, 6.0, -4.5), 0.55, 0.55, 12.0, steel)
	_cyl(Vector3(hx, 3.0, -4.5), 0.75, 0.75, 6.0, Color(0.1, 0.2, 0.55))
	# arm out to the board (pole at z=-4.5, board at z=4.0 — must span both)
	_box(Vector3(hx, 11.6, -0.25), Vector3(0.7, 0.7, 8.5), steel)
	# backboard
	_box(Vector3(hx, 11.35, Court.BACKBOARD_Y), Vector3(6.0, 3.5, 0.16),
		Color(0.9, 0.95, 1.0, 0.55), true)
	# inner square on the board
	_box(Vector3(hx, 10.7, Court.BACKBOARD_Y - 0.1), Vector3(3.0, 2.0, 0.05),
		Color(1, 1, 1, 0.9))
	# rim
	var rim := TorusMesh.new()
	rim.inner_radius = Court.RIM_R - 0.08
	rim.outer_radius = Court.RIM_R + 0.08
	var rim_mi := MeshInstance3D.new()
	rim_mi.mesh = rim
	rim_mi.material_override = _mat(Color(0.95, 0.35, 0.05), 0.4)
	rim_mi.position = Vector3(hx, 10.0, Court.HOOP.y)
	rim_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(rim_mi)
	# connector from board to rim
	_box(Vector3(hx, 10.0, (Court.BACKBOARD_Y + Court.HOOP.y - Court.RIM_R) * 0.5),
		Vector3(0.3, 0.14, Court.HOOP.y - Court.RIM_R - Court.BACKBOARD_Y + 0.3),
		Color(0.95, 0.35, 0.05))
	# net
	var net := CylinderMesh.new()
	net.top_radius = Court.RIM_R
	net.bottom_radius = 0.4
	net.height = 1.5
	net.radial_segments = 12
	var net_mi := MeshInstance3D.new()
	net_mi.mesh = net
	var nm := StandardMaterial3D.new()
	nm.albedo_color = Color(1, 1, 1, 0.75)
	nm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	nm.cull_mode = BaseMaterial3D.CULL_DISABLED
	nm.roughness = 1.0
	net_mi.material_override = nm
	net_mi.position = Vector3(hx, 9.25, Court.HOOP.y)
	add_child(net_mi)

# ------------------------------------------------------------------ room

func _build_room() -> void:
	# deck the court sits on (top sits just below the playing floor)
	var deck := _box(Vector3(25, -0.3, 23.5), Vector3(180, 0.5, 180), Color(0.07, 0.08, 0.11))
	deck.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# walls (no cast_shadow — a static room just smears shadow wedges on the floor)
	var wall := Color(0.11, 0.12, 0.16)
	for w in [
		_box(Vector3(25, 13, -16), Vector3(130, 26, 1.2), wall),
		_box(Vector3(-30, 13, 23.5), Vector3(1.2, 26, 96), wall),
		_box(Vector3(80, 13, 23.5), Vector3(1.2, 26, 96), wall),
		_box(Vector3(25, 13, 66), Vector3(130, 26, 1.2), wall),
	]:
		w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# banner over the baseline
	var banner := Label3D.new()
	banner.text = "STREETBALL  3V3"
	banner.font_size = 200
	banner.pixel_size = 0.013
	banner.modulate = Color(0.95, 0.97, 1.0)
	banner.outline_size = 24
	banner.outline_modulate = Color(0.05, 0.2, 0.7)
	banner.position = Vector3(25, 15.5, -15.3)
	add_child(banner)

	# tiered bleachers down both sides
	for i in 4:
		var hh := float(i + 1) * 2.2
		var col := Color(0.14, 0.16, 0.24).lerp(Color(0.2, 0.24, 0.36), float(i) / 4.0)
		var bl := _box(Vector3(-15.0 - i * 3.0, hh * 0.5, 26.0), Vector3(3.0, hh, 74.0), col)
		var br := _box(Vector3(65.0 + i * 3.0, hh * 0.5, 26.0), Vector3(3.0, hh, 74.0), col)
		bl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		br.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# ceiling strip lights (pure decoration, emissive)
	for i in 5:
		var lz := 4.0 + i * 13.0
		_lamp(Vector3(8, 23, lz))
		_lamp(Vector3(42, 23, lz))

func _lamp(at: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = Vector3(9, 0.3, 1.6)
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1, 1, 0.96)
	mat.emission_enabled = true
	mat.emission = Color(1, 1, 0.92)
	mat.emission_energy_multiplier = 2.4
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	add_child(mi)

# ------------------------------------------------------------------ lights

func _build_lights() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-54, -32, 0)
	sun.light_energy = 1.3
	sun.light_color = Color(1.0, 0.98, 0.93)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 160.0
	sun.directional_shadow_split_1 = 0.08
	sun.directional_shadow_split_2 = 0.25
	sun.directional_shadow_split_3 = 0.55
	add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-38, 148, 0)
	fill.light_energy = 0.5
	fill.light_color = Color(0.72, 0.82, 1.0)
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.025, 0.04)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.66, 0.8)
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

# ------------------------------------------------------------------ helpers

func _mat(col: Color, rough := 0.8, alpha := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(col.r, col.g, col.b, alpha)
	m.roughness = rough
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func _box(at: Vector3, size: Vector3, col: Color, alpha := 1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.material_override = _mat(col, 0.85, alpha)
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)
	return mi

func _cyl(at: Vector3, top: float, bottom: float, height: float, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = height
	mi.mesh = m
	mi.material_override = _mat(col, 0.7)
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)
	return mi

# ---- image drawing (all inputs in court feet) --------------------------

static func _p(v: Vector2) -> Vector2:
	# PlaneMesh UVs: v = 0 sits on the baseline (z = 0), so texture rows run
	# straight along court y with no flip.
	return Vector2(v.x * PPF, v.y * PPF)

static func _disc(img: Image, c: Vector2, r: float, col: Color) -> void:
	var ir := int(ceil(r))
	var x0 := int(c.x)
	var y0 := int(c.y)
	for dy in range(-ir, ir + 1):
		var yy := y0 + dy
		if yy < 0 or yy >= img.get_height():
			continue
		for dx in range(-ir, ir + 1):
			var xx := x0 + dx
			if xx < 0 or xx >= img.get_width():
				continue
			if dx * dx + dy * dy <= r * r:
				img.set_pixel(xx, yy, col)

static func _disc_court(img: Image, c: Vector2, r_ft: float, col: Color) -> void:
	_disc(img, _p(c), r_ft * PPF, col)

static func _ln(img: Image, a: Vector2, b: Vector2, w_ft: float, col: Color) -> void:
	var pa := _p(a)
	var pb := _p(b)
	var d := pb - pa
	var n := maxi(int(ceil(d.length() / 0.6)), 1)
	var r := w_ft * PPF * 0.5
	for i in n + 1:
		_disc(img, pa.lerp(pb, float(i) / n), r, col)

static func _rc(img: Image, a: Vector2, b: Vector2, w_ft: float, col: Color) -> void:
	_ln(img, Vector2(a.x, a.y), Vector2(b.x, a.y), w_ft, col)
	_ln(img, Vector2(b.x, a.y), Vector2(b.x, b.y), w_ft, col)
	_ln(img, Vector2(b.x, b.y), Vector2(a.x, b.y), w_ft, col)
	_ln(img, Vector2(a.x, b.y), Vector2(a.x, a.y), w_ft, col)

static func _fill(img: Image, a: Vector2, b: Vector2, col: Color) -> void:
	var pa := _p(a)
	var pb := _p(b)
	var x0 := int(minf(pa.x, pb.x))
	var x1 := int(maxf(pa.x, pb.x))
	var y0 := int(minf(pa.y, pb.y))
	var y1 := int(maxf(pa.y, pb.y))
	for y in range(maxi(y0, 0), mini(y1, img.get_height())):
		for x in range(maxi(x0, 0), mini(x1, img.get_width())):
			img.set_pixel(x, y, col)

static func _arc(img: Image, c: Vector2, r_ft: float, a0: float, a1: float,
		w_ft: float, col: Color) -> void:
	var steps := maxi(int(absf(a1 - a0) * r_ft * PPF), 8)
	var r := w_ft * PPF * 0.5
	for i in steps + 1:
		var a := lerpf(a0, a1, float(i) / steps)
		_disc(img, _p(c + Vector2(cos(a), sin(a)) * r_ft), r, col)
