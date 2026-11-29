extends Node
## Sfx autoload: tiny procedurally synthesised sound bank (no asset files).

const RATE := 22050

var _sounds := {}
var _pool: Array[AudioStreamPlayer] = []
var _next := 0

func _ready() -> void:
	_make_bank()
	for i in 14:
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_pool.append(p)

func set_volume(v: float) -> void:
	for p in _pool:
		p.volume_db = linear_to_db(clampf(v, 0.0001, 1.0))

## Play a banked sound. `variant` picks a slightly different sample for variety.
func play(name: String, variant: int = 0, pitch: float = 1.0, vol: float = 1.0) -> void:
	if _pool.is_empty():
		return
	var key := "%s#%d" % [name, variant]
	var stream: AudioStream = _sounds.get(key, _sounds.get(name + "#0"))
	if stream == null:
		return
	var p := _pool[_next]
	_next = (_next + 1) % _pool.size()
	p.stream = stream
	p.pitch_scale = clampf(pitch, 0.25, 4.0)
	p.volume_db = linear_to_db(clampf(vol, 0.0001, 1.0))
	p.play()

# ------------------------------------------------------------------ synth

func _make_bank() -> void:
	_sounds["dribble#0"] = _thump(78.0, 0.14, 0.75)
	_sounds["dribble#1"] = _thump(90.0, 0.12, 0.7)
	_sounds["catch#0"] = _thump(140.0, 0.08, 0.5)
	_sounds["swish#0"] = _swish(0.42)
	_sounds["rim#0"] = _clang(0.35)
	_sounds["backboard#0"] = _thump(150.0, 0.2, 0.6)
	_sounds["whoosh#0"] = _whoosh(0.3)
	_sounds["steal#0"] = _noise_burst(0.16, 4000.0, 0.5)
	_sounds["block#0"] = _noise_burst(0.2, 1500.0, 0.8)
	_sounds["squeak#0"] = _squeak(0.16)
	_sounds["buzzer#0"] = _buzzer(1.1)
	_sounds["whistle#0"] = _tone_burst(1900.0, 0.35, 0.35)
	_sounds["cheer#0"] = _cheer(1.6)
	_sounds["ui#0"] = _tone_burst(760.0, 0.09, 0.3)
	_sounds["fire#0"] = _tone_burst(1250.0, 0.4, 0.4)
	_sounds["point#0"] = _tone_burst(980.0, 0.14, 0.4)
	_sounds["dunk#0"] = _thump(60.0, 0.3, 1.0)

func _buf(frames: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(frames.size() * 2)
	for i in frames.size():
		bytes.encode_s16(i * 2, int(clampf(frames[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	return w

func _frames(dur: float) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var f := PackedFloat32Array()
	f.resize(maxi(n, 1))
	return f

## Low decaying sine = basketball bounce / body contact.
func _thump(freq: float, dur: float, gain: float) -> AudioStreamWAV:
	var f := _frames(dur)
	var w := TAU * freq
	for i in f.size():
		var t := float(i) / RATE
		var env := exp(-t * 26.0) * gain
		f[i] = sin(w * t + 0.6 * sin(w * 0.5 * t)) * env
	return _buf(f)

## Filtered noise burst: net swish / steal / contact.
func _noise_burst(dur: float, center: float, gain: float) -> AudioStreamWAV:
	var f := _frames(dur)
	var lp := 0.0
	var prev := 0.0
	var coef := clampf(center / (RATE * 0.5), 0.02, 0.98)
	for i in f.size():
		var t := float(i) / RATE
		var env := pow(1.0 - t / dur, 1.7) * gain
		var white := randf_range(-1.0, 1.0)
		lp += coef * (white - lp)
		var hp := lp - 0.85 * prev
		prev = lp
		f[i] = hp * env
	return _buf(f)

func _swish(dur: float) -> AudioStreamWAV:
	return _noise_burst(dur, 2600.0, 0.55)

func _clang(dur: float) -> AudioStreamWAV:
	var f := _frames(dur)
	var freqs := [1180.0, 1790.0, 2630.0, 3510.0]
	for i in f.size():
		var t := float(i) / RATE
		var env := exp(-t * 14.0)
		var s := 0.0
		for k in freqs.size():
			s += sin(TAU * freqs[k] * t) * (1.0 - float(k) * 0.18)
		f[i] = s * env * 0.18
	return _buf(f)

## Airy sweep used for tricks.
func _whoosh(dur: float) -> AudioStreamWAV:
	var f := _frames(dur)
	var lp := 0.0
	for i in f.size():
		var t := float(i) / RATE
		var x := t / dur
		var env := sin(TAU * x * 0.5) * 0.9
		lp += clampf(0.03 + 0.35 * x, 0.0, 0.6) * (randf_range(-1.0, 1.0) - lp)
		f[i] = lp * env
	return _buf(f)

func _squeak(dur: float) -> AudioStreamWAV:
	var f := _frames(dur)
	for i in f.size():
		var t := float(i) / RATE
		var env := sin(TAU * t / dur) * 0.6
		var freq := lerpf(1500.0, 2600.0, t / dur)
		f[i] = sin(TAU * freq * t) * env
	return _buf(f)

func _buzzer(dur: float) -> AudioStreamWAV:
	var f := _frames(dur)
	for i in f.size():
		var t := float(i) / RATE
		var on := fmod(t, 0.1) < 0.06
		var env := 1.0 if on else 0.15
		f[i] = (signf(sin(TAU * 220.0 * t)) * 0.22 + signf(sin(TAU * 440.0 * t)) * 0.14) * env
	return _buf(f)

func _tone_burst(freq: float, dur: float, gain: float) -> AudioStreamWAV:
	var f := _frames(dur)
	for i in f.size():
		var t := float(i) / RATE
		var env := minf(t * 40.0, 1.0) * pow(1.0 - t / dur, 2.0) * gain
		f[i] = (sin(TAU * freq * t) * 0.7 + sin(TAU * freq * 2.02 * t) * 0.3) * env
	return _buf(f)

func _cheer(dur: float) -> AudioStreamWAV:
	var f := _frames(dur)
	var lp := 0.0
	for i in f.size():
		var t := float(i) / RATE
		var x := t / dur
		var env := sin(TAU * minf(x, 1.0)) * 0.5 * (0.6 + 0.4 * sin(TAU * 5.0 * t))
		lp += 0.12 * (randf_range(-1.0, 1.0) - lp)
		f[i] = lp * env
	return _buf(f)
