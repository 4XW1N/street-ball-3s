class_name FX3D
extends Node3D
## World-space popups (billboard labels), particle bursts and screen shake.

var shake_amt := 0.0
var _labels: Array = []

func _process(dt: float) -> void:
	if shake_amt > 0.0:
		shake_amt = maxf(0.0, shake_amt - dt * 6.0)

	if not _labels.is_empty():
		var keep: Array = []
		for e in _labels:
			e["t"] = float(e["t"]) + dt
			var u := clampf(float(e["t"]) / float(e["dur"]), 0.0, 1.0)
			var n: Label3D = e["n"]
			n.position.y += dt * 3.2
			var c: Color = n.modulate
			c.a = 1.0 - u * u
			n.modulate = c
			if u >= 1.0:
				n.queue_free()
			else:
				keep.append(e)
		_labels = keep

## Rising, fading world text. `size` is roughly the text height in feet.
func popup(text: String, at: Vector2, color := Color.WHITE, size := 2.0) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 64
	l.pixel_size = size / 64.0
	l.modulate = color
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.outline_size = 14
	l.outline_modulate = Color(0, 0, 0, 0.75)
	l.position = Vector3(at.x, 5.6, at.y)
	add_child(l)
	_labels.append({"n": l, "t": 0.0, "dur": 1.15})

## Radial particle burst.
func burst(at: Vector2, color: Color, count := 14) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.amount = maxi(count, 4)
	p.lifetime = 0.75
	p.explosiveness = 1.0
	p.direction = Vector3(0, 1, 0)
	p.spread = 180.0
	p.gravity = Vector3(0, -24, 0)
	p.initial_velocity_min = 7.0
	p.initial_velocity_max = 17.0
	p.mesh = _bit(color)
	p.position = Vector3(at.x, 3.0, at.y)
	p.emitting = true
	add_child(p)
	get_tree().create_timer(1.6).timeout.connect(p.queue_free)

func shake(amount: float) -> void:
	shake_amt = clampf(shake_amt + amount, 0.0, 3.0)

func _bit(color: Color) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = Vector3(0.32, 0.32, 0.32)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 1.4
	m.material = mat
	return m
