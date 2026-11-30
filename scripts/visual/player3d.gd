class_name Player3D
extends Node3D
## Procedural low-poly baller built from primitive meshes. Read-only view of a
## Player sim node: Match calls sync_from() every frame.

var pl: Player = null

var _root: Node3D          # whole body, lifted by jump
var _body: Node3D          # torso/head/arms, leans with movement
var _leg_l: Node3D
var _leg_r: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _ring: MeshInstance3D          # control ring on the floor
var _charge_pivot: Node3D          # shot meter above the head
var _charge_fill: MeshInstance3D
var _charge_sweet: MeshInstance3D
var _charge_mat: StandardMaterial3D
var _trick_ring: MeshInstance3D
var _stars: Array = []
var _fire: MeshInstance3D
var _pip: MeshInstance3D
var _anim := 0.0

func setup(p: Player) -> void:
	pl = p
	_build()

func _build() -> void:
	var kit: Color = pl.colors.get("kit", Color(0.3, 0.5, 1.0))
	var alt: Color = pl.colors.get("alt", Color.WHITE)
	var skin: Color = pl.colors.get("skin", Color(0.86, 0.66, 0.5))
	var hair: Color = pl.colors.get("hair", Color(0.1, 0.08, 0.07))
	var shoe: Color = pl.colors.get("shoe", Color.WHITE)

	_root = Node3D.new()
	add_child(_root)
	_body = Node3D.new()
	_root.add_child(_body)

	# legs pivot at the hip so they can swing
	_leg_l = _pivot(Vector3(-0.36, 2.15, 0.0))
	_leg_r = _pivot(Vector3(0.36, 2.15, 0.0))
	_capsule(_leg_l, 0.24, 2.0, Vector3(0, -1.05, 0), skin)
	_shoe(_leg_l, Vector3(0, -2.0, 0.12))
	_capsule(_leg_r, 0.24, 2.0, Vector3(0, -1.05, 0), skin)
	_shoe(_leg_r, Vector3(0, -2.0, 0.12))

	# shorts + jersey
	_boxm(_body, Vector3(1.5, 1.1, 0.95), Vector3(0, 2.45, 0), kit.darkened(0.35))
	_capsule(_body, 0.74, 2.5, Vector3(0, 3.55, 0), kit)
	_boxm(_body, Vector3(1.5, 0.22, 1.0), Vector3(0, 2.9, 0), alt)

	# jersey number on the back
	var num := Label3D.new()
	num.text = str(pl.jersey)
	num.font_size = 140
	num.pixel_size = 0.008
	num.modulate = Color(1, 1, 1, 0.95)
	num.position = Vector3(0, 3.7, -0.78)
	num.rotation.y = PI
	_body.add_child(num)

	# arms pivot at the shoulders
	_arm_l = _pivot(Vector3(-0.82, 4.3, 0.0), _body)
	_arm_r = _pivot(Vector3(0.82, 4.3, 0.0), _body)
	_arm(_arm_l, skin, kit)
	_arm(_arm_r, skin, kit)

	# head
	_sphere(_body, 0.62, Vector3(0, 5.28, 0), skin)
	var hm := _sphere(_body, 0.64, Vector3(0, 5.5, 0), hair)
	hm.scale = Vector3(1, 0.6, 1)
	if pl.idx % 3 == 0:
		var band := _cylm(_body, 0.64, 0.64, 0.18, Vector3(0, 5.46, 0), alt)

	# floor ring marking the baller you drive
	_ring = _torso_ring(_root, 1.45, 1.66, Vector3(0, 0.07, 0),
		Color(1, 1, 1, 0.35))
	_ring.visible = pl.is_local_player

	# facing pip
	_pip = _sphere(_root, 0.2, Vector3(0, 0.12, 1.9), Color(1, 1, 1, 0.4))

	# shot meter
	_charge_pivot = Node3D.new()
	_charge_pivot.position = Vector3(0, 6.7, 0)
	_root.add_child(_charge_pivot)
	var bg := _boxm(_charge_pivot, Vector3(1.8, 0.46, 0.18), Vector3.ZERO,
		Color(0, 0, 0, 0.6))
	bg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_charge_fill = _boxm(_charge_pivot, Vector3(1.7, 0.36, 0.16),
		Vector3(-0.85, 0, 0.01), Color(0.4, 0.9, 1.0))
	_charge_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_charge_mat = _charge_fill.material_override as StandardMaterial3D
	# base width 1.0; scaled per frame to the green window for this distance
	_charge_sweet = _boxm(_charge_pivot, Vector3(1.0, 0.58, 0.2),
		Vector3.ZERO, Color(0.3, 1.0, 0.5))
	_charge_sweet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_charge_pivot.visible = false

	# trick sweep ring
	_trick_ring = _torso_ring(_root, 0.95, 1.18, Vector3(0, 0.14, 0),
		Color(0.3, 0.95, 1.0, 0.9))
	_trick_ring.visible = false

	# stun stars
	for i in 3:
		var s := _sphere(_root, 0.17, Vector3.ZERO, Color(1.0, 0.86, 0.2))
		s.visible = false
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_stars.append(s)

	# on-fire aura
	_fire = _sphere(_body, 1.7, Vector3(0, 3.4, 0), Color(1.0, 0.5, 0.1, 0.22))
	var fm := _fire.material_override as StandardMaterial3D
	fm.emission_enabled = true
	fm.emission = Color(1.0, 0.45, 0.08)
	fm.emission_energy_multiplier = 1.6
	_fire.visible = false
	_fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# ------------------------------------------------------------------ frame

func sync_from(dt: float) -> void:
	if pl == null:
		return
	_anim += dt
	position = Vector3(pl.pos.x, pl.jump, pl.pos.y)
	rotation.y = atan2(pl.facing.x, pl.facing.y)

	var moving := clampf(pl.last_move / 12.0, 0.0, 1.0)
	var sw := sin(_anim * 9.5) * 0.85 * moving
	_leg_l.rotation.x = -sw
	_leg_r.rotation.x = sw
	var arm_sw := sin(_anim * 9.5 + PI) * 0.7 * moving

	var lift := arm_sw
	var r_arm := -arm_sw
	match pl.state:
		Player.S.CHARGE, Player.S.RELEASE, Player.S.DUNK, Player.S.LAYUP:
			lift = -2.8
			r_arm = -2.8
		Player.S.JUMP:
			lift = -2.4
			r_arm = -2.4
		Player.S.STEAL:
			lift = -1.55
			r_arm = -1.55
		Player.S.TRICK:
			lift = -1.2 + arm_sw
			r_arm = -1.2 - arm_sw
		Player.S.STUN:
			lift = 0.5
			r_arm = 0.5
	_arm_l.rotation.x = lift
	_arm_r.rotation.x = r_arm

	# body lean
	var lean := 0.12 * moving
	if pl.state == Player.S.TRICK:
		lean = 0.3
	_body.rotation.x = lean
	_body.rotation.z = sin(_anim * 22.0) * 0.2 if pl.state == Player.S.STUN else 0.0

	# shot meter
	var charging := pl.state == Player.S.CHARGE
	_charge_pivot.visible = charging
	if charging:
		_charge_pivot.rotation.y = _yaw_to_cam() - rotation.y
		var c := clampf(pl.charge, 0.0, 1.0)
		_charge_fill.scale.x = maxf(c, 0.02)
		_charge_fill.position.x = -0.85 + 0.85 * c
		# green window: wide at the rim, a sliver from deep (same formula
		# the sim uses, so the bar never lies about what counts)
		var d := pl.pos.distance_to(Court.HOOP)
		var half := Player.green_half(d)
		var lo := maxf(0.0, Player.SWEET - half)
		var hi := minf(1.0, Player.SWEET + half)
		_charge_sweet.position.x = -0.85 + 1.7 * (lo + hi) * 0.5
		_charge_sweet.scale.x = maxf(1.7 * (hi - lo), 0.02)
		if Player.in_green(pl.charge, d):
			_charge_mat.albedo_color = Color(0.3, 1.0, 0.5)
		elif pl.charge < Player.SWEET - half:
			_charge_mat.albedo_color = Color(0.4, 0.9, 1.0)   # still climbing
		else:
			_charge_mat.albedo_color = Color(1.0, 0.45, 0.3)   # overshot

	# trick sweep
	_trick_ring.visible = pl.state == Player.S.TRICK
	if _trick_ring.visible:
		_trick_ring.rotation.y = pl.trick_prog * TAU * 2.0

	# stun stars orbit the head
	var stunned := pl.state == Player.S.STUN
	for i in _stars.size():
		var s: MeshInstance3D = _stars[i]
		s.visible = stunned
		if stunned:
			var a := _anim * 7.0 + TAU * float(i) / float(_stars.size())
			s.position = Vector3(cos(a) * 1.15, 6.2 + sin(a * 1.7) * 0.3, sin(a) * 1.15)

	# fire aura
	_fire.visible = pl.fire_t > 0.0
	if _fire.visible:
		var pulse := 1.0 + 0.12 * sin(_anim * 9.0)
		_fire.scale = Vector3(pulse, pulse, pulse)

	_ring.visible = pl.is_local_player
	_pip.position = Vector3(0, 0.12, 1.9)

func _yaw_to_cam() -> float:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return 0.0
	var d := cam.global_position - global_position
	return atan2(d.x, d.z)

# ------------------------------------------------------------------ build

func _pivot(at: Vector3, parent: Node3D = null) -> Node3D:
	var n := Node3D.new()
	n.position = at
	(parent if parent != null else _root).add_child(n)
	return n

func _arm(pivot: Node3D, skin: Color, kit: Color) -> void:
	_capsule(pivot, 0.2, 1.9, Vector3(0, -0.9, 0), skin)
	_sphere(pivot, 0.24, Vector3(0, -1.85, 0), skin)
	# short sleeve
	_capsule(pivot, 0.26, 0.5, Vector3(0, -0.2, 0), kit)

func _shoe(pivot: Node3D, at: Vector3) -> void:
	var col: Color = pl.colors.get("shoe", Color.WHITE)
	var mi := _boxm(pivot, Vector3(0.5, 0.3, 0.85), at, col)
	mi.rotation.x = 0.0

func _mesh_of(parent: Node3D, mesh: Mesh, col: Color, at: Vector3,
		rough := 0.8, alpha := 1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(col.r, col.g, col.b, alpha)
	m.roughness = rough
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

func _capsule(parent: Node3D, radius: float, height: float, at: Vector3, col: Color) -> MeshInstance3D:
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = maxf(height, radius * 2.0)
	return _mesh_of(parent, m, col, at)

func _boxm(parent: Node3D, size: Vector3, at: Vector3, col: Color) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return _mesh_of(parent, m, col, at)

func _sphere(parent: Node3D, radius: float, at: Vector3, col: Color) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 20
	m.rings = 12
	return _mesh_of(parent, m, col, at)

func _cylm(parent: Node3D, top: float, bottom: float, height: float, at: Vector3, col: Color) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = height
	return _mesh_of(parent, m, col, at)

func _torso_ring(parent: Node3D, inner: float, outer: float, at: Vector3, col: Color) -> MeshInstance3D:
	var m := TorusMesh.new()
	m.inner_radius = inner
	m.outer_radius = outer
	var mi := _mesh_of(parent, m, col, at, 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
