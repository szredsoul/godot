class_name Sfx
extends Node
## 효과음을 코드로 합성해서 재생한다 (외부 오디오 파일 없음). 들고 놓는 손맛 위주.
## 합성 도구는 공성전(spin-fort)의 sfx.gd와 같다.

const RATE := 22050

static var _cache := {}

var streams := {}
var players: Array[AudioStreamPlayer] = []
var next_player := 0
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	rng.seed = 4321
	for i in 16:
		var p := AudioStreamPlayer.new()
		add_child(p)
		players.append(p)
	if _cache.is_empty():
		_build_all()
		_cache = streams
	streams = _cache


func play(sound: String, pitch: float = 1.0, vol_db: float = 0.0) -> void:
	if not streams.has(sound):
		return
	var p := players[next_player]
	next_player = (next_player + 1) % players.size()
	p.stream = streams[sound]
	p.pitch_scale = pitch
	p.volume_db = vol_db
	p.play()


func _build_all() -> void:
	# 들기: 위로 올라가는 짧은 '끙'
	streams["pickup"] = _wav(_norm(_mix(_tone(0.14, 140.0, 260.0, 1, 0.01, 1.2), _noise(0.06, 900.0, 2.0), 0.0, 0.3), 0.5))
	# 내려놓기: 묵직한 '쿵' (무게에 따라 음높이를 바꿔 재생)
	var thud := _mix(_tone(0.22, 120.0, 50.0, 0, 0.002, 1.8), _noise(0.1, 700.0, 2.5, 0.002), 0.0, 0.7)
	streams["drop"] = _wav(_norm(thud, 0.8))
	# 자리 잡음: 통통 튀는 '뽁'
	streams["place"] = _wav(_norm(_mix(_tone(0.09, 260.0, 620.0, 0, 0.002, 1.6), _tone(0.12, 180.0, 90.0, 0, 0.002, 2.0), 0.06, 0.7), 0.5))
	# 상자 뜯기: '부욱' + '뽁'
	var unbox := _mix(_noise(0.18, 2600.0, 1.4, 0.005), _tone(0.1, 300.0, 800.0, 0, 0.002, 1.5), 0.15, 0.6)
	streams["unbox"] = _wav(_norm(unbox, 0.6))
	# 던지기: 바람 '휙'
	streams["throw"] = _wav(_norm(_noise(0.22, 2200.0, 1.3, 0.03), 0.4))
	# 놓을 수 없음: 낮은 '붑'
	streams["bonk"] = _wav(_norm(_mix(_tone(0.12, 180.0, 170.0, 2, 0.004, 1.2), _tone(0.12, 190.0, 180.0, 2, 0.004, 1.2), 0.0, 0.6), 0.35))
	# 발소리 (무거우면 낮게 재생)
	streams["step"] = _wav(_norm(_mix(_tone(0.06, 110.0, 70.0, 0, 0.002, 2.5), _noise(0.04, 500.0, 3.0), 0.0, 0.5), 0.3))
	# 밀치기
	streams["shove"] = _wav(_norm(_mix(_noise(0.1, 1500.0, 2.0), _tone(0.1, 220.0, 120.0, 0, 0.002, 2.0), 0.0, 0.7), 0.55))
	# 화살
	streams["arrow"] = _wav(_norm(_noise(0.07, 5000.0, 2.0, 0.002), 0.22))
	# 대포 발사 / 착탄
	streams["cannon"] = _wav(_norm(_mix(_tone(0.18, 160.0, 60.0, 0, 0.002, 1.8), _noise(0.12, 1200.0, 2.0), 0.0, 0.8), 0.55))
	var boom := _mix(_tone(0.45, 90.0, 35.0, 0, 0.002, 1.2), _noise(0.35, 800.0, 1.6, 0.002), 0.0, 0.9)
	streams["boom"] = _wav(_norm(boom, 0.75))
	# 얼음종: 맑은 '딩'
	streams["ice"] = _wav(_norm(_mix(_bell(1568.0, 0.35, 9.0), _bell(2349.0, 0.25, 12.0), 0.0, 0.4), 0.3))
	# 자석: 웅웅
	streams["magnet"] = _wav(_norm(_mix(_tone(0.3, 180.0, 90.0, 2, 0.02, 1.0), _tone(0.3, 186.0, 93.0, 2, 0.02, 1.0), 0.0, 0.8), 0.35))
	# 적 쓰러짐
	streams["die"] = _wav(_norm(_mix(_tone(0.08, 300.0, 900.0, 0, 0.002, 2.0), _noise(0.06, 2000.0, 2.0), 0.0, 0.3), 0.35))
	# 집이 맞음
	streams["hurt"] = _wav(_norm(_mix(_tone(0.3, 240.0, 90.0, 1, 0.002, 1.2), _noise(0.12, 1800.0, 2.0), 0.0, 0.6), 0.7))
	# 문 예고: '칭칭'
	streams["warn"] = _wav(_norm(_mix(_bell(1318.0, 0.18, 14.0), _bell(1318.0, 0.18, 14.0), 0.12, 0.8), 0.35))
	# 웨이브 시작 북
	streams["drum"] = _wav(_norm(_mix(_tone(0.35, 110.0, 55.0, 0, 0.002, 1.6), _noise(0.08, 800.0, 3.0), 0.0, 0.5), 0.7))
	# 웨이브를 막음
	streams["clear"] = _wav(_norm(_arp([784.0, 1046.5, 1568.0], 0.07, 0.5), 0.45))
	# 이김
	streams["win"] = _wav(_norm(_arp([523.3, 659.3, 784.0, 1046.5, 1318.5], 0.08, 1.0), 0.55))
	# 짐
	streams["over"] = _wav(_norm(_mix(_bell(196.0, 1.6, 2.0), _bell(146.8, 2.0, 1.6), 0.35, 1.0), 0.6))
# ───────────── 합성 도구 ─────────────

## wave: 0 사인, 1 삼각파, 2 부드러운 사각파 / f0→f1로 주파수 스윕
func _tone(dur: float, f0: float, f1: float, wave: int = 0, attack: float = 0.005, decay: float = 1.5) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in n:
		var x := float(i) / n
		ph = fposmod(ph + f0 * pow(f1 / f0, x) / RATE, 1.0)
		var s := 0.0
		match wave:
			0:
				s = sin(TAU * ph)
			1:
				s = 4.0 * absf(ph - 0.5) - 1.0
			_:
				s = clampf(sin(TAU * ph) * 3.0, -1.0, 1.0) * 0.6
		out[i] = s * minf(1.0, (float(i) / RATE) / attack) * pow(1.0 - x, decay)
	return out


func _noise(dur: float, cutoff: float, decay: float = 2.0, attack: float = 0.002) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var a := 1.0 - exp(-TAU * cutoff / RATE)
	var y := 0.0
	for i in n:
		var x := float(i) / n
		y += a * (rng.randf_range(-1.0, 1.0) - y)
		out[i] = y * minf(1.0, (float(i) / RATE) / attack) * pow(1.0 - x, decay)
	return out


func _bell(freq: float, dur: float, k: float) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var s := sin(TAU * freq * t) + 0.35 * sin(TAU * 2.0 * freq * t) + 0.12 * sin(TAU * 3.01 * freq * t)
		out[i] = s * exp(-t * k) * minf(1.0, t / 0.003)
	return out


func _arp(freqs: Array, step: float, tail: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in freqs.size():
		var last := i == freqs.size() - 1
		out = _mix(out, _bell(freqs[i], tail if last else 0.2, 7.0 if last else 14.0), i * step, 1.0)
	return out


func _mix(base: PackedFloat32Array, add: PackedFloat32Array, offset: float, gain: float) -> PackedFloat32Array:
	var off := int(offset * RATE)
	var out := PackedFloat32Array(base)
	if out.size() < off + add.size():
		out.resize(off + add.size())
	for i in add.size():
		out[off + i] += add[i] * gain
	return out


func _norm(a: PackedFloat32Array, peak: float) -> PackedFloat32Array:
	var m := 0.0001
	for v in a:
		m = maxf(m, absf(v))
	var out := PackedFloat32Array(a)
	for i in out.size():
		out[i] = out[i] / m * peak
	return out


func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.stereo = false
	s.data = data
	return s
