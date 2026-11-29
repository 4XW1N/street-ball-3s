class_name Ball3D
extends Node3D
## 3D rock: sphere with seam rings, driven by the Ball sim node.

var b: Ball = null

func setup(ball: Ball) -> void:
	b = ball

	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = Ball.R
	sm.height = Ball.R * 2.0
	sm.radial_segments = 24
	sm.rings = 16
	mi.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.85, 0.42, 0.15)
	mat.roughness = 0.65
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)

	# two seam rings, perpendicular to each other
	_seam(0.0, 0.0)
	_seam(PI / 2.0, 0.0)

func _seam(rx: float, rz: float) -> void:
	var m := TorusMesh.new()
	m.inner_radius = Ball.R - 0.015
	m.outer_radius = Ball.R + 0.015
	var mi := MeshInstance3D.new()
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.09, 0.05)
	mat.roughness = 0.9
	mi.material_override = mat
	mi.rotation = Vector3(rx, 0.0, rz)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func sync_from() -> void:
	if b == null:
		return
	position = Vector3(b.pos.x, b.z, b.pos.y)
	rotation = Vector3(b.spin, b.spin * 0.7, b.spin * 0.35)
