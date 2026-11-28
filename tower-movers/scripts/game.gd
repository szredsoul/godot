extends Node2D
## 타워 이삿짐센터 (시험판, 1주차: 손맛)
## 영웅은 싸우지 않고 타워를 나른다. 타워는 길보다 적어서, 웨이브 도중에
## 적이 오는 길로 타워를 들고 뛰어가 내려놓아야 한다.
## 확인하려는 것: 시키지 않아도 웨이브 도중에 타워를 옮기는가, 그게 재밌는가.
##
## 봇 테스트: godot --headless --fixed-fps 60 -- --bot=static|mover [--seed=N]
##   static = 처음 자리에 고르게 놓고 절대 안 옮김 / mover = 적이 오는 길로 옮김

enum Phase { BUILD, FIGHT, OVER, WIN }

# ───────────── 맵 ─────────────
const SCREEN := Vector2(1280, 720)
const HOUSE := Vector2(640, 400) # 의뢰인의 집
const HOUSE_R := 40.0
const GARDEN_R := 150.0 # 꽃밭: 타워를 놓을 수 없음 (집 앞 한곳에 다 몰아놓기 방지)
const PATH_W := 34.0
const PATHS := [
	[Vector2(-30, 230), Vector2(250, 230), Vector2(250, 500), Vector2(500, 500), Vector2(604, 418)],
	[Vector2(640, -30), Vector2(640, 90), Vector2(880, 90), Vector2(880, 250), Vector2(700, 250), Vector2(652, 362)],
	[Vector2(1310, 620), Vector2(1030, 620), Vector2(1030, 430), Vector2(790, 430), Vector2(679, 408)],
]
const GATE_NAMES: Array[String] = ["서쪽", "북쪽", "동쪽"]
const SAMPLE_STEP := 20.0 # 길 위 판정 점 간격

# ───────────── 영웅 ─────────────
const SPEED_BY_WEIGHT: Array[float] = [220.0, 180.0, 150.0, 120.0] # 빈손, 무게 1, 2, 3 (px/초)
const PICK_R := 46.0 # 이 거리 안의 타워를 든다
const DASH_MUL := 2.2
const DASH_TIME := 0.22
const DASH_CD := 1.2
const SHOVE_CD := 3.0
const SHOVE_R := 70.0
const SHOVE_PUSH := 45.0 # 길을 따라 이만큼 되돌림
const SHOVE_DMG := 3.0
const THROW_RANGE := 220.0
const THROW_TIME := 0.45
const THROW_STUN := 2.0

# ───────────── 타워 ─────────────
const TOWER_R := 24.0 # 타워끼리 이 거리의 두 배보다 가까이 못 놓음
const SETTLE := 1.0 # 내려놓은 뒤 힘을 내기까지
const CARRY_RATE := 0.5 # 들고 있을 때 공격 속도 배율
const TOWERS := {
	"arrow": {"name": "화살탑", "w": 1, "range": 165.0, "rate": 0.45, "dmg": 9.0, "col": Color("c98a4b")},
	"cannon": {"name": "대포", "w": 3, "range": 150.0, "rate": 1.7, "dmg": 30.0, "splash": 60.0, "col": Color("5d6475")},
	"ice": {"name": "얼음종", "w": 2, "range": 115.0, "rate": 1.0, "dmg": 3.0, "slow": 0.5, "slow_t": 1.3, "col": Color("7cc3e0")},
	"magnet": {"name": "자석", "w": 2, "range": 135.0, "rate": 2.2, "dmg": 4.0, "pull": 32.0, "col": Color("d9605a")},
}
const START_TOWERS: Array[String] = ["arrow", "arrow", "cannon"]
const BONUS_TOWERS := {1: "ice", 3: "magnet"} # 이 웨이브를 막으면 상자로 도착
const BOX_SPOT := Vector2(640, 640)

# ───────────── 적·웨이브 ─────────────
const ENEMIES := {
	"grunt": {"name": "졸개", "hp": 40.0, "spd": 46.0, "r": 11.0, "dmg": 1, "col": Color("9a7fd4")},
	"runner": {"name": "달리기꾼", "hp": 18.0, "spd": 100.0, "r": 8.0, "dmg": 1, "col": Color("b8c94a")},
}
const WAVES := 5
const HOUSE_HP := 20
const WARN_TIME := 6.0 # 문 예고
const SPAWN_GAP := 0.9 # 무리 안에서 적 사이 간격
const FIRST_GROUP_AT := 6.0

var phase := Phase.BUILD
var wave := 0 # 막 끝났거나 진행 중인 웨이브 번호 (1부터)
var house_hp := HOUSE_HP
var t := 0.0 # 웨이브 안의 시간
var clock := 0.0 # 전체 시간 (연출용)
var rng := RandomNumberGenerator.new()

var path_pts: Array = [] # 길마다 Array[Vector2]
var path_cum: Array = [] # 길마다 누적 길이 Array[float]
var path_len: Array[float] = []
var path_samples: Array = [] # 길마다 판정 점 Array[Vector2]

var hero_pos := Vector2(640, 600)
var facing := Vector2.RIGHT
var carrying := -1 # 들고 있는 타워 번호
var carry_from := Vector2.ZERO # 들기 시작한 자리 (옮긴 횟수 세기)
var dash_t := 0.0
var dash_cd := 0.0
var shove_cd := 0.0
var step_t := 0.0
var walk_phase := 0.0
var move_dir := Vector2.ZERO

var towers: Array[Dictionary] = []
var enemies: Array[Dictionary] = []
var shots: Array[Dictionary] = []
var fxs: Array[Dictionary] = []
var groups: Array[Dictionary] = [] # 이번 웨이브의 무리 {gate, start, count, warned, spawned, types}
var shake := 0.0
var shake_off := Vector2.ZERO # 이번 프레임 화면 흔들림
var message := ""
var message_t := 0.0

# 기록: 웨이브마다 웨이브 도중 옮긴 횟수
var moves_this_wave := 0
var moves_log: Array[int] = []
var leaks_log: Array[int] = []
var leaks_this_wave := 0

var sfx: Sfx
var font_b: SystemFont
var font_r: SystemFont

# 봇
var bot_mode := ""
var bot_jobs: Array[Dictionary] = [] # {tower, to}
var bot_hot := -1
var bot_wait := 0.0
var bot_drop_try := 0


func _ready() -> void:
	font_b = _font(true)
	font_r = _font(false)
	sfx = Sfx.new()
	add_child(sfx)
	rng.randomize()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bot="):
			bot_mode = a.substr(6)
		elif a.begins_with("--seed="):
			rng.seed = int(a.substr(7))
	_build_paths()
	for i in START_TOWERS.size():
		_add_tower(START_TOWERS[i], Vector2(560 + 80 * i, 610), false)
	_show("Space로 타워를 들고 놓으세요. 준비되면 Enter", 6.0)


static func _font(bold: bool) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR"])
	f.font_weight = 700 if bold else 400
	return f


# ───────────── 길 ─────────────

func _build_paths() -> void:
	for p in PATHS:
		var pts: Array[Vector2] = []
		var cum: Array[float] = [0.0]
		for v in p:
			pts.append(v)
		for i in range(1, pts.size()):
			cum.append(cum[i - 1] + pts[i - 1].distance_to(pts[i]))
		path_pts.append(pts)
		path_cum.append(cum)
		path_len.append(cum[cum.size() - 1])
		var samples: Array[Vector2] = []
		var d := 0.0
		while d < cum[cum.size() - 1]:
			var q := _path_pos(path_pts.size() - 1, d)
			if Rect2(Vector2.ZERO, SCREEN).has_point(q):
				samples.append(q)
			d += SAMPLE_STEP
		path_samples.append(samples)


func _path_pos(p: int, d: float) -> Vector2:
	var pts: Array = path_pts[p]
	var cum: Array = path_cum[p]
	d = clampf(d, 0.0, path_len[p])
	for i in range(1, pts.size()):
		if d <= cum[i]:
			var seg: float = cum[i] - cum[i - 1]
			var k: float = 0.0 if seg <= 0.0 else (d - cum[i - 1]) / seg
			return (pts[i - 1] as Vector2).lerp(pts[i], k)
	return pts[pts.size() - 1]


## 타워가 이 길의 어느 점이라도 사거리 안에 두는가
func _covers(tw: Dictionary, p: int) -> bool:
	var r: float = TOWERS[tw["type"]]["range"]
	for s in path_samples[p]:
		if (s as Vector2).distance_to(tw["pos"]) <= r:
			return true
	return false


func _buildable(pos: Vector2, ignore: int) -> bool:
	if pos.distance_to(HOUSE) < GARDEN_R + TOWER_R * 0.5:
		return false
	if pos.x < 24 or pos.x > SCREEN.x - 24 or pos.y < 56 or pos.y > SCREEN.y - 20:
		return false
	for i in towers.size():
		if i == ignore or towers[i]["state"] != "placed":
			continue
		if (towers[i]["pos"] as Vector2).distance_to(pos) < TOWER_R * 2.0:
			return false
	return true


# ───────────── 타워 ─────────────

func _add_tower(type: String, pos: Vector2, boxed: bool) -> void:
	towers.append({"type": type, "pos": pos, "state": "placed", "boxed": boxed, "settle": 0.0,
			"stun": 0.0, "cd": rng.randf() * 0.5, "squash": 0.0, "aim": Vector2.UP,
			"fly_from": Vector2.ZERO, "fly_to": Vector2.ZERO, "fly_t": 0.0})


func _weight(i: int) -> int:
	return TOWERS[towers[i]["type"]]["w"]


func _nearest_tower(pos: Vector2, max_d: float) -> int:
	var best := -1
	var bd := max_d
	for i in towers.size():
		if towers[i]["state"] != "placed":
			continue
		var d := pos.distance_to(towers[i]["pos"])
		if d < bd:
			bd = d
			best = i
	return best


func _drop_pos() -> Vector2:
	return hero_pos + facing * 6.0


## want: 봇이 특정 타워를 들 때 그 번호 (사람은 -1 = 가장 가까운 것)
func _try_pick_or_drop(want: int = -1) -> void:
	if phase == Phase.OVER or phase == Phase.WIN:
		return
	if carrying >= 0:
		var pos := _drop_pos()
		if not _buildable(pos, carrying):
			sfx.play("bonk")
			_float_text(pos + Vector2(0, -50), "여기엔 못 놔요", Color("c0503f"))
			return
		var tw := towers[carrying]
		tw["state"] = "placed"
		tw["pos"] = pos
		tw["settle"] = SETTLE
		tw["squash"] = 0.45
		var w := _weight(carrying)
		sfx.play("drop", 1.25 - 0.15 * w)
		shake = maxf(shake, 1.5 * w)
		_dust(pos, 6 + 3 * w)
		if tw["boxed"]:
			tw["boxed"] = false
			sfx.play("unbox")
			_float_text(pos + Vector2(0, -56), TOWERS[tw["type"]]["name"] + "!", Color("4a3a32"))
		_count_move(pos)
		carrying = -1
	else:
		var i := _nearest_tower(hero_pos, PICK_R)
		if want >= 0 and towers[want]["state"] == "placed" and hero_pos.distance_to(towers[want]["pos"]) <= PICK_R:
			i = want
		if i < 0:
			return
		carrying = i
		carry_from = towers[i]["pos"]
		towers[i]["state"] = "carried"
		towers[i]["squash"] = -0.3
		sfx.play("pickup", 1.1 - 0.08 * _weight(i))


func _throw(target: Vector2) -> void:
	if carrying < 0:
		return
	if _weight(carrying) > 1:
		sfx.play("bonk")
		_float_text(hero_pos + Vector2(0, -60), "무거워서 못 던져요", Color("c0503f"))
		return
	var to := hero_pos + (target - hero_pos).limit_length(THROW_RANGE)
	if not _buildable(to, carrying):
		sfx.play("bonk")
		_float_text(to + Vector2(0, -30), "여기엔 못 놔요", Color("c0503f"))
		return
	var tw := towers[carrying]
	tw["state"] = "flying"
	tw["fly_from"] = hero_pos + Vector2(0, -36)
	tw["fly_to"] = to
	tw["fly_t"] = 0.0
	carrying = -1
	sfx.play("throw")


func _count_move(to: Vector2) -> void:
	if phase == Phase.FIGHT and to.distance_to(carry_from) > 80.0:
		moves_this_wave += 1


# ───────────── 진행 ─────────────

func _physics_process(delta: float) -> void:
	clock += delta
	if bot_mode != "":
		_bot_tick(delta)
	_update_hero(delta)
	_update_towers(delta)
	if phase == Phase.FIGHT:
		t += delta
		_update_spawns()
		_update_enemies(delta)
		_check_wave_end()
	_update_shots(delta)
	_update_fx(delta)
	shake = maxf(0.0, shake - delta * 12.0)
	message_t = maxf(0.0, message_t - delta)
	queue_redraw()


func _start_wave() -> void:
	if phase != Phase.BUILD:
		return
	wave += 1
	phase = Phase.FIGHT
	t = 0.0
	moves_this_wave = 0
	leaks_this_wave = 0
	groups.clear()
	var n_groups := mini(2 + (wave - 1) / 2, 4)
	var count := 7 + 2 * wave
	var spacing := 18.0 - wave
	var last_gate := -1
	for g in n_groups:
		var gate := rng.randi_range(0, PATHS.size() - 1)
		while gate == last_gate:
			gate = rng.randi_range(0, PATHS.size() - 1)
		last_gate = gate
		var types: Array[String] = []
		for k in count:
			types.append("runner" if wave >= 2 and rng.randf() < 0.25 else "grunt")
		groups.append({"gate": gate, "start": FIRST_GROUP_AT + spacing * g, "types": types, "spawned": 0, "warned": false})
	sfx.play("drum")
	_show("웨이브 %d / %d" % [wave, WAVES], 2.0)


func _update_spawns() -> void:
	for g in groups:
		var start: float = g["start"]
		if not g["warned"] and t >= start - WARN_TIME:
			g["warned"] = true
			sfx.play("warn")
		var types: Array = g["types"]
		while g["spawned"] < types.size() and t >= start + SPAWN_GAP * g["spawned"]:
			_spawn(types[g["spawned"]], g["gate"])
			g["spawned"] += 1


func _spawn(type: String, p: int) -> void:
	var e: Dictionary = ENEMIES[type]
	var hp: float = e["hp"] * (1.0 + 0.15 * (wave - 1))
	enemies.append({"type": type, "path": p, "d": 0.0, "hp": hp, "max": hp, "slow_t": 0.0,
			"flash": 0.0, "dead": false, "wob": rng.randf() * TAU})


func _check_wave_end() -> void:
	for g in groups:
		if g["spawned"] < (g["types"] as Array).size():
			return
	if not enemies.is_empty():
		return
	moves_log.append(moves_this_wave)
	leaks_log.append(leaks_this_wave)
	if bot_mode == "":
		print("웨이브 %d: 웨이브 도중 옮긴 횟수 %d, 집에 닿은 적 %d" % [wave, moves_this_wave, leaks_this_wave])
	if wave >= WAVES:
		phase = Phase.WIN
		sfx.play("win")
		_show("의뢰 완료! 집을 지켰어요", 999.0)
		_bot_finish()
		return
	phase = Phase.BUILD
	sfx.play("clear")
	var msg := "웨이브 %d 막음 · 도중에 옮긴 횟수 %d번 · Enter로 다음 웨이브" % [wave, moves_this_wave]
	if BONUS_TOWERS.has(wave):
		_add_tower(BONUS_TOWERS[wave], BOX_SPOT, true)
		msg = "새 타워 상자가 도착했어요! " + msg
	_show(msg, 999.0)


func _update_hero(delta: float) -> void:
	var dir := Vector2.ZERO
	if bot_mode != "":
		dir = move_dir
	elif phase != Phase.OVER and phase != Phase.WIN:
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			dir.x -= 1
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			dir.x += 1
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			dir.y -= 1
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			dir.y += 1
	dir = dir.limit_length(1.0)
	var w := 0 if carrying < 0 else _weight(carrying)
	var spd: float = SPEED_BY_WEIGHT[mini(w, SPEED_BY_WEIGHT.size() - 1)]
	dash_t = maxf(0.0, dash_t - delta)
	dash_cd = maxf(0.0, dash_cd - delta)
	shove_cd = maxf(0.0, shove_cd - delta)
	if dash_t > 0.0:
		spd *= DASH_MUL
	if dir != Vector2.ZERO:
		facing = dir.normalized()
		var next := hero_pos + dir * spd * delta
		# 집 안으로는 못 들어감
		if next.distance_to(HOUSE) < HOUSE_R + 14.0:
			next = HOUSE + (next - HOUSE).normalized() * (HOUSE_R + 14.0)
		hero_pos = next.clamp(Vector2(14, 40), SCREEN - Vector2(14, 10))
		walk_phase += delta * (14.0 - w * 2.0)
		step_t -= delta
		if step_t <= 0.0:
			step_t = 0.28 + 0.06 * w
			sfx.play("step", 1.2 - 0.15 * w, -6.0 + w * 2.0)
			if w >= 2:
				_dust(hero_pos + Vector2(0, 12), 2)


func _dash() -> void:
	if carrying >= 0 or dash_cd > 0.0:
		return
	dash_t = DASH_TIME
	dash_cd = DASH_CD
	sfx.play("throw", 1.4, -4.0)


func _shove() -> void:
	if shove_cd > 0.0 or phase != Phase.FIGHT:
		return
	shove_cd = SHOVE_CD
	sfx.play("shove")
	fxs.append({"kind": "ring", "pos": hero_pos, "r": SHOVE_R, "t": 0.0, "dur": 0.3, "c": Color("f2d16b")})
	for e in enemies:
		if _enemy_pos(e).distance_to(hero_pos) <= SHOVE_R:
			e["d"] = maxf(0.0, e["d"] - SHOVE_PUSH)
			_hurt(e, SHOVE_DMG)


func _update_towers(delta: float) -> void:
	for i in towers.size():
		var tw := towers[i]
		tw["squash"] = lerpf(tw["squash"], 0.0, minf(1.0, delta * 10.0))
		if tw["state"] == "flying":
			tw["fly_t"] += delta / THROW_TIME
			if tw["fly_t"] >= 1.0:
				tw["state"] = "placed"
				tw["pos"] = tw["fly_to"]
				tw["stun"] = THROW_STUN
				tw["squash"] = 0.5
				sfx.play("drop", 1.3)
				_dust(tw["pos"], 6)
				if tw["boxed"]:
					tw["boxed"] = false
					sfx.play("unbox")
				carry_from = tw["fly_from"]
				_count_move(tw["pos"])
			continue
		if tw["state"] == "carried":
			tw["pos"] = hero_pos + Vector2(0, -36)
		tw["settle"] = maxf(0.0, tw["settle"] - delta)
		tw["stun"] = maxf(0.0, tw["stun"] - delta)
		if tw["boxed"] or tw["settle"] > 0.0 or tw["stun"] > 0.0 or phase != Phase.FIGHT:
			continue
		var rate_mul := CARRY_RATE if tw["state"] == "carried" else 1.0
		tw["cd"] -= delta * rate_mul
		if tw["cd"] > 0.0:
			continue
		var base: Vector2 = hero_pos if tw["state"] == "carried" else tw["pos"]
		if _fire(tw, base):
			tw["cd"] = TOWERS[tw["type"]]["rate"]


## 쏠 대상이 있으면 쏘고 true
func _fire(tw: Dictionary, base: Vector2) -> bool:
	var spec: Dictionary = TOWERS[tw["type"]]
	var r: float = spec["range"]
	match tw["type"]:
		"arrow", "cannon":
			# 집에 가장 가까운(가장 많이 온) 적
			var target: Dictionary = {}
			var best := -1.0
			for e in enemies:
				if _enemy_pos(e).distance_to(base) <= r:
					var prog: float = e["d"] / path_len[e["path"]]
					if prog > best:
						best = prog
						target = e
			if target.is_empty():
				return false
			var tp := _enemy_pos(target)
			tw["aim"] = (tp - base).normalized()
			if tw["type"] == "arrow":
				shots.append({"kind": "arrow", "from": base + Vector2(0, -26), "target": target, "pos": base + Vector2(0, -26), "dmg": spec["dmg"]})
				sfx.play("arrow", rng.randf_range(0.9, 1.2), -4.0)
			else:
				shots.append({"kind": "shell", "from": base + Vector2(0, -16), "to": tp, "t": 0.0, "dur": 0.55, "dmg": spec["dmg"], "splash": spec["splash"]})
				sfx.play("cannon", rng.randf_range(0.9, 1.05))
			tw["squash"] = 0.2
			return true
		"ice":
			var hit := false
			for e in enemies:
				if _enemy_pos(e).distance_to(base) <= r:
					e["slow_t"] = spec["slow_t"]
					_hurt(e, spec["dmg"])
					hit = true
			if hit:
				fxs.append({"kind": "ring", "pos": base, "r": r, "t": 0.0, "dur": 0.4, "c": spec["col"]})
				sfx.play("ice", rng.randf_range(0.95, 1.05), -6.0)
			return hit
		"magnet":
			var hit2 := false
			for e in enemies:
				var ep := _enemy_pos(e)
				if ep.distance_to(base) <= r:
					e["d"] = maxf(0.0, e["d"] - spec["pull"])
					_hurt(e, spec["dmg"])
					fxs.append({"kind": "zap", "from": base + Vector2(0, -20), "to": ep, "t": 0.0, "dur": 0.25, "c": spec["col"]})
					hit2 = true
			if hit2:
				sfx.play("magnet", 1.0, -4.0)
				tw["squash"] = 0.25
			return hit2
	return false


func _enemy_pos(e: Dictionary) -> Vector2:
	return _path_pos(e["path"], e["d"])


func _hurt(e: Dictionary, dmg: float) -> void:
	if e["dead"]:
		return
	e["hp"] -= dmg
	e["flash"] = 0.12
	if e["hp"] <= 0.0:
		e["dead"] = true
		var p := _enemy_pos(e)
		sfx.play("die", rng.randf_range(0.9, 1.2), -3.0)
		_dust(p, 5, ENEMIES[e["type"]]["col"])


func _update_enemies(delta: float) -> void:
	for e in enemies:
		if e["dead"]:
			continue
		var spd: float = ENEMIES[e["type"]]["spd"]
		if e["slow_t"] > 0.0:
			e["slow_t"] -= delta
			spd *= TOWERS["ice"]["slow"]
		e["d"] += spd * delta
		e["flash"] = maxf(0.0, e["flash"] - delta)
		if e["d"] >= path_len[e["path"]]:
			e["dead"] = true
			house_hp -= ENEMIES[e["type"]]["dmg"]
			leaks_this_wave += 1
			shake = maxf(shake, 5.0)
			sfx.play("hurt")
			_float_text(HOUSE + Vector2(0, -60), "-%d" % ENEMIES[e["type"]]["dmg"], Color("c0503f"))
			if house_hp <= 0:
				house_hp = 0
				phase = Phase.OVER
				moves_log.append(moves_this_wave)
				leaks_log.append(leaks_this_wave)
				sfx.play("over")
				_show("집이 무너졌어요… R로 다시", 999.0)
				_bot_finish()
				return
	enemies = enemies.filter(func(e: Dictionary) -> bool: return not e["dead"])


func _update_shots(delta: float) -> void:
	for s in shots:
		if s["kind"] == "arrow":
			var tg: Dictionary = s["target"]
			var to: Vector2 = _enemy_pos(tg)
			var p: Vector2 = s["pos"]
			var step := 760.0 * delta
			if p.distance_to(to) <= step or tg["dead"]:
				if not tg["dead"]:
					_hurt(tg, s["dmg"])
				s["done"] = true
			else:
				s["pos"] = p + (to - p).normalized() * step
		else:
			s["t"] += delta / s["dur"]
			if s["t"] >= 1.0:
				s["done"] = true
				var to2: Vector2 = s["to"]
				for e in enemies:
					if _enemy_pos(e).distance_to(to2) <= s["splash"]:
						_hurt(e, s["dmg"])
				fxs.append({"kind": "ring", "pos": to2, "r": s["splash"], "t": 0.0, "dur": 0.35, "c": Color("f0a050")})
				_dust(to2, 8, Color("8a7a6a"))
				shake = maxf(shake, 2.5)
				sfx.play("boom", rng.randf_range(0.9, 1.1), -2.0)
	shots = shots.filter(func(s: Dictionary) -> bool: return not s.get("done", false))


# ───────────── 연출 ─────────────

func _dust(pos: Vector2, n: int, col: Color = Color("e8dcc4")) -> void:
	for i in n:
		var a := rng.randf() * TAU
		fxs.append({"kind": "dust", "pos": pos, "vel": Vector2(cos(a), sin(a) * 0.5) * rng.randf_range(40, 110),
				"t": 0.0, "dur": rng.randf_range(0.35, 0.6), "r": rng.randf_range(4, 8), "c": col})


func _float_text(pos: Vector2, txt: String, col: Color) -> void:
	fxs.append({"kind": "text", "pos": pos, "txt": txt, "t": 0.0, "dur": 1.2, "c": col})


func _show(txt: String, dur: float) -> void:
	message = txt
	message_t = dur


func _update_fx(delta: float) -> void:
	for f in fxs:
		f["t"] += delta / f["dur"]
		if f["kind"] == "dust":
			f["pos"] += f["vel"] * delta
			f["vel"] *= 0.9
		elif f["kind"] == "text":
			f["pos"] += Vector2(0, -30) * delta
	fxs = fxs.filter(func(f: Dictionary) -> bool: return f["t"] < 1.0)


# ───────────── 입력 ─────────────

func _unhandled_input(event: InputEvent) -> void:
	if bot_mode != "":
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_SPACE, KEY_E:
				_try_pick_or_drop()
			KEY_ENTER, KEY_KP_ENTER:
				_start_wave()
			KEY_Q:
				_shove()
			KEY_SHIFT:
				_dash()
			KEY_R:
				if phase == Phase.OVER or phase == Phase.WIN:
					get_tree().reload_current_scene()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_throw(get_global_mouse_position())
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_try_pick_or_drop()


# ───────────── 그리기 ─────────────

func _draw() -> void:
	shake_off = Vector2(rng.randf_range(-shake, shake), rng.randf_range(-shake, shake)) if shake > 0.0 else Vector2.ZERO
	draw_set_transform(shake_off)
	_draw_ground()
	_draw_paths()
	_draw_house()
	# 앞뒤 정렬: 발 y가 작은 것부터
	var items: Array = []
	for i in towers.size():
		if towers[i]["state"] == "placed":
			items.append([(towers[i]["pos"] as Vector2).y, 0, i])
	for e in enemies:
		items.append([_enemy_pos(e).y, 1, e])
	items.append([hero_pos.y, 2, null])
	items.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	_draw_ranges()
	for it in items:
		match it[1]:
			0:
				_draw_tower(towers[it[2]], towers[it[2]]["pos"], 1.0)
			1:
				_draw_enemy(it[2])
			2:
				_draw_hero()
	for tw in towers:
		if tw["state"] == "flying":
			var k: float = tw["fly_t"]
			var p: Vector2 = (tw["fly_from"] as Vector2).lerp(tw["fly_to"], k) + Vector2(0, -140.0 * k * (1.0 - k))
			_draw_tower(tw, p, 1.0)
	_draw_shots()
	_draw_fx()
	_draw_gate_warnings()
	draw_set_transform(Vector2.ZERO)
	_draw_hud()


func _draw_ground() -> void:
	# 꽃밭
	draw_circle(HOUSE, GARDEN_R, Color("dcebc4"))
	draw_arc(HOUSE, GARDEN_R, 0, TAU, 64, Color("b9d39a"), 3.0, true)
	var frng := RandomNumberGenerator.new()
	frng.seed = 77
	for i in 36:
		var a := frng.randf() * TAU
		var r := frng.randf_range(HOUSE_R + 24, GARDEN_R - 10)
		var c: Color = [Color("f2a7b5"), Color("f5d76e"), Color("ffffff"), Color("c9a7e8")][i % 4]
		draw_circle(HOUSE + Vector2(cos(a), sin(a)) * r, 3.5, c, true, -1.0, true)


func _draw_paths() -> void:
	var active := {}
	for e in enemies:
		active[e["path"]] = true
	for g in groups:
		if phase == Phase.FIGHT and g["warned"] and g["spawned"] < (g["types"] as Array).size():
			active[g["gate"]] = true
	for p in path_pts.size():
		var pts := PackedVector2Array(path_pts[p])
		draw_polyline(pts, Color("e9d9b0"), PATH_W, true)
		for v in pts:
			draw_circle(v, PATH_W * 0.5, Color("e9d9b0"), true, -1.0, true)
		if active.has(p):
			var pulse := 0.25 + 0.15 * sin(clock * 6.0)
			draw_polyline(pts, Color(0.95, 0.6, 0.35, pulse), PATH_W * 0.5, true)
			# 어느 타워도 닿지 않는 길 = 붉은 점
			for s in path_samples[p]:
				if (s as Vector2).distance_to(HOUSE) < GARDEN_R:
					continue
				var covered := false
				for tw in towers:
					if tw["state"] == "flying" or tw["boxed"]:
						continue
					var base: Vector2 = hero_pos if tw["state"] == "carried" else tw["pos"]
					if (s as Vector2).distance_to(base) <= TOWERS[tw["type"]]["range"]:
						covered = true
						break
				if not covered:
					draw_circle(s, 4.0, Color(0.85, 0.25, 0.2, 0.55 + 0.3 * sin(clock * 8.0)), true, -1.0, true)


func _draw_house() -> void:
	var c := HOUSE
	draw_rect(Rect2(c + Vector2(-34, -10), Vector2(68, 44)), Color("f4e6cf"))
	draw_colored_polygon(PackedVector2Array([c + Vector2(-44, -8), c + Vector2(0, -46), c + Vector2(44, -8)]), Color("d9705a"))
	draw_rect(Rect2(c + Vector2(-8, 12), Vector2(16, 22)), Color("8a5a3a"))
	draw_rect(Rect2(c + Vector2(14, 0), Vector2(14, 12)), Color("9fd0e8"))
	# 체력
	var w := 90.0
	var k := float(house_hp) / HOUSE_HP
	draw_rect(Rect2(c + Vector2(-w / 2, 42), Vector2(w, 8)), Color(0, 0, 0, 0.2))
	draw_rect(Rect2(c + Vector2(-w / 2, 42), Vector2(w * k, 8)), Color("e05a4a") if k < 0.35 else Color("6fbf5a"))


func _draw_ranges() -> void:
	if carrying >= 0:
		var tw := towers[carrying]
		var dp := _drop_pos()
		var ok := _buildable(dp, carrying)
		var r: float = TOWERS[tw["type"]]["range"]
		var col := Color(0.3, 0.7, 0.35) if ok else Color(0.85, 0.3, 0.25)
		draw_circle(dp, r, Color(col, 0.10))
		draw_arc(dp, r, 0, TAU, 64, Color(col, 0.6), 2.0, true)
		draw_circle(dp, TOWER_R, Color(col, 0.35), true, -1.0, true)
	else:
		var i := _nearest_tower(hero_pos, PICK_R)
		if i >= 0:
			var tw2 := towers[i]
			draw_arc(tw2["pos"], TOWERS[tw2["type"]]["range"], 0, TAU, 64, Color(1, 1, 1, 0.5), 2.0, true)
			draw_arc(tw2["pos"], TOWER_R + 6, 0, TAU, 32, Color(1, 1, 1, 0.9), 2.5, true)


func _draw_tower(tw: Dictionary, p: Vector2, alpha: float) -> void:
	var sq: float = tw["squash"]
	var sx := 1.0 + sq * 0.6
	var sy := 1.0 - sq * 0.6
	draw_set_transform(p + shake_off, 0.0, Vector2(sx, sy))
	if tw["state"] == "placed":
		draw_circle(Vector2(0, 4), 15, Color(0, 0, 0, 0.12), true, -1.0, true)
	var col: Color = TOWERS[tw["type"]]["col"]
	col.a = alpha
	if tw["boxed"]:
		draw_rect(Rect2(-20, -30, 40, 34), Color("c9a06a"))
		draw_rect(Rect2(-20, -30, 40, 34), Color("8a6a40"), false, 2.0)
		draw_rect(Rect2(-4, -30, 8, 34), Color("e8d8a8"))
		draw_string(font_b, Vector2(-6, -6), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("6a4a20"))
	else:
		match tw["type"]:
			"arrow":
				draw_rect(Rect2(-12, -40, 24, 44), col)
				draw_colored_polygon(PackedVector2Array([Vector2(-17, -38), Vector2(0, -58), Vector2(17, -38)]), Color("7a5a3a"))
				draw_rect(Rect2(-4, -30, 8, 10), Color("4a3a2a"))
			"cannon":
				draw_circle(Vector2(0, -12), 20, col, true, -1.0, true)
				var aim: Vector2 = tw["aim"]
				draw_line(Vector2(0, -14), Vector2(0, -14) + aim * 26, Color("3a3f4a"), 11.0, true)
				draw_circle(Vector2(0, -14), 9, Color("3a3f4a"), true, -1.0, true)
			"ice":
				draw_colored_polygon(PackedVector2Array([Vector2(-18, 2), Vector2(-12, -30), Vector2(0, -38), Vector2(12, -30), Vector2(18, 2)]), col)
				draw_circle(Vector2(0, 2), 5, Color("e8f6ff"), true, -1.0, true)
			"magnet":
				draw_arc(Vector2(0, -16), 15, 0, PI, 16, col, 10.0, true)
				draw_rect(Rect2(-20, -30, 10, 14), col)
				draw_rect(Rect2(10, -30, 10, 14), col)
				draw_rect(Rect2(-20, -34, 10, 6), Color("e8e8e8"))
				draw_rect(Rect2(10, -34, 10, 6), Color("e8e8e8"))
	draw_set_transform(shake_off)
	# 자리 잡는 중 / 멍함
	if tw["state"] == "placed" and tw["settle"] > 0.0:
		draw_arc(p + Vector2(0, -66), 7, -PI / 2, -PI / 2 + TAU * (1.0 - tw["settle"] / SETTLE), 16, Color("4a3a32"), 3.0, true)
	if tw["stun"] > 0.0:
		for k in 3:
			var a: float = clock * 5.0 + k * TAU / 3.0
			draw_string(font_b, p + Vector2(cos(a) * 16 - 5, -64 + sin(a) * 5), "*", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("f2c14e"))


func _draw_hero() -> void:
	var w := 0 if carrying < 0 else _weight(carrying)
	var bob := absf(sin(walk_phase)) * 3.0
	var lean := sin(clock * (3.0 + w)) * (0.04 * w)
	var p := hero_pos + Vector2(0, -bob)
	draw_circle(hero_pos + Vector2(0, 12), 14, Color(0, 0, 0, 0.18))
	draw_set_transform(p + shake_off, lean, Vector2(1.0 + 0.04 * w, 1.0 - 0.05 * w))
	draw_circle(Vector2(0, 0), 13, Color("4a7ac0"), true, -1.0, true) # 작업복
	draw_circle(Vector2(0, -15), 10, Color("f4d2b0"), true, -1.0, true) # 얼굴
	draw_arc(Vector2(0, -17), 10, PI, TAU, 12, Color("e8a33a"), 6.0, true) # 모자
	draw_circle(facing * 4 + Vector2(-3, -15), 1.6, Color("3a2a2a"))
	draw_circle(facing * 4 + Vector2(3, -15), 1.6, Color("3a2a2a"))
	if carrying >= 0:
		draw_line(Vector2(-11, -4), Vector2(-14, -28), Color("4a7ac0"), 5.0, true)
		draw_line(Vector2(11, -4), Vector2(14, -28), Color("4a7ac0"), 5.0, true)
	draw_set_transform(shake_off)
	if carrying >= 0:
		var tw := towers[carrying]
		_draw_tower(tw, p + Vector2(sin(clock * (3.0 + w)) * 2.0 * w, -30), 1.0)


func _draw_enemy(e: Dictionary) -> void:
	var spec: Dictionary = ENEMIES[e["type"]]
	var p := _enemy_pos(e) + Vector2(0, -absf(sin(clock * 10.0 + e["wob"])) * 3.0)
	var r: float = spec["r"]
	draw_circle(p + Vector2(0, r * 0.8), r * 0.9, Color(0, 0, 0, 0.15))
	var col: Color = spec["col"]
	if e["flash"] > 0.0:
		col = Color.WHITE
	elif e["slow_t"] > 0.0:
		col = col.lerp(Color("bfe6ff"), 0.5)
	draw_circle(p, r, col, true, -1.0, true)
	draw_circle(p + Vector2(-r * 0.35, -r * 0.2), r * 0.22, Color.WHITE, true, -1.0, true)
	draw_circle(p + Vector2(r * 0.35, -r * 0.2), r * 0.22, Color.WHITE, true, -1.0, true)
	draw_circle(p + Vector2(-r * 0.35, -r * 0.15), r * 0.1, Color.BLACK)
	draw_circle(p + Vector2(r * 0.35, -r * 0.15), r * 0.1, Color.BLACK)
	if e["hp"] < e["max"]:
		var k: float = e["hp"] / e["max"]
		draw_rect(Rect2(p + Vector2(-r, -r - 8), Vector2(2 * r, 4)), Color(0, 0, 0, 0.3))
		draw_rect(Rect2(p + Vector2(-r, -r - 8), Vector2(2 * r * k, 4)), Color("e05a4a"))


func _draw_shots() -> void:
	for s in shots:
		if s["kind"] == "arrow":
			var p: Vector2 = s["pos"]
			var to := _enemy_pos(s["target"])
			var d := (to - p).normalized()
			draw_line(p - d * 10, p, Color("5a4030"), 2.5, true)
		else:
			var k: float = s["t"]
			var p2: Vector2 = (s["from"] as Vector2).lerp(s["to"], k) + Vector2(0, -90.0 * k * (1.0 - k))
			draw_circle(p2, 6, Color("2a2f3a"), true, -1.0, true)


func _draw_fx() -> void:
	for f in fxs:
		var k: float = f["t"]
		match f["kind"]:
			"dust":
				draw_circle(f["pos"], f["r"] * (1.0 + k), Color(f["c"], 0.7 * (1.0 - k)), true, -1.0, true)
			"ring":
				draw_arc(f["pos"], f["r"] * (0.6 + 0.4 * k), 0, TAU, 48, Color(f["c"], 0.8 * (1.0 - k)), 3.0, true)
			"zap":
				draw_line(f["from"], f["to"], Color(f["c"], 0.8 * (1.0 - k)), 2.0, true)
			"text":
				var pos: Vector2 = f["pos"]
				draw_string_outline(font_b, pos, f["txt"], HORIZONTAL_ALIGNMENT_CENTER, 200, 16, 5, Color(1, 1, 1, 1.0 - k))
				draw_string(font_b, pos, f["txt"], HORIZONTAL_ALIGNMENT_CENTER, 200, 16, Color(f["c"], 1.0 - k))


func _draw_gate_warnings() -> void:
	if phase != Phase.FIGHT:
		return
	for g in groups:
		if not g["warned"]:
			continue
		var left: float = g["start"] - t
		var types: Array = g["types"]
		if g["spawned"] >= types.size():
			continue
		var p: int = g["gate"]
		var gp: Vector2 = (path_pts[p][1] as Vector2).lerp(path_pts[p][0], 0.4)
		gp += ((path_pts[p][1] as Vector2) - (path_pts[p][0] as Vector2)).normalized().orthogonal() * 56.0 # 길 옆에 (적을 가리지 않게)
		gp = gp.clamp(Vector2(40, 70), SCREEN - Vector2(40, 40))
		var pulse := 1.0 + 0.15 * sin(clock * 10.0)
		var col := Color("e0703a")
		draw_circle(gp, 26 * pulse, Color(col, 0.85), true, -1.0, true)
		var txt := "%d" % ceili(left) if left > 0.0 else "!"
		draw_string(font_b, gp + Vector2(-20, 7), txt, HORIZONTAL_ALIGNMENT_CENTER, 40, 22, Color.WHITE)
		draw_string_outline(font_b, gp + Vector2(-60, 46), "%s %d마리" % [GATE_NAMES[p], types.size() - g["spawned"]], HORIZONTAL_ALIGNMENT_CENTER, 120, 14, 5, Color.WHITE)
		draw_string(font_b, gp + Vector2(-60, 46), "%s %d마리" % [GATE_NAMES[p], types.size() - g["spawned"]], HORIZONTAL_ALIGNMENT_CENTER, 120, 14, Color("8a3a20"))


func _draw_hud() -> void:
	draw_rect(Rect2(0, 0, SCREEN.x, 36), Color(1, 1, 1, 0.75))
	var top := "웨이브 %d / %d    집 체력 %d / %d    이번 웨이브에 옮긴 횟수 %d" % [wave, WAVES, house_hp, HOUSE_HP, moves_this_wave]
	if bot_mode != "":
		top += "    [봇: %s]" % bot_mode
	draw_string(font_b, Vector2(16, 24), top, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("4a3a32"))
	draw_string(font_r, Vector2(16, SCREEN.y - 12), "WASD 이동 · Space/왼쪽 클릭 들기·놓기 · 오른쪽 클릭 던지기(가벼운 것만) · Q 밀치기 · Shift 달리기(빈손) · Enter 다음 웨이브",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("5a4a40"))
	if carrying >= 0:
		var tw := towers[carrying]
		draw_string(font_b, Vector2(SCREEN.x - 300, 24), "들고 있음: %s (무게 %d)" % [TOWERS[tw["type"]]["name"], _weight(carrying)], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("2a5a9a"))
	if message_t > 0.0:
		var a := minf(1.0, message_t)
		var mp := Vector2(0, 92)
		draw_string_outline(font_b, mp, message, HORIZONTAL_ALIGNMENT_CENTER, SCREEN.x, 22, 7, Color(1, 1, 1, a))
		draw_string(font_b, mp, message, HORIZONTAL_ALIGNMENT_CENTER, SCREEN.x, 22, Color(0.29, 0.23, 0.2, a))
	if phase == Phase.OVER or phase == Phase.WIN:
		var lines: Array[String] = []
		for i in moves_log.size():
			lines.append("웨이브 %d: 옮김 %d번, 집에 닿은 적 %d" % [i + 1, moves_log[i], leaks_log[i]])
		for i in lines.size():
			draw_string(font_r, Vector2(0, 140 + 22 * i), lines[i], HORIZONTAL_ALIGNMENT_CENTER, SCREEN.x, 16, Color("4a3a32"))


# ───────────── 봇 ─────────────
## 사람 대신 이동 방향과 들기·놓기를 정한다. 판정은 사람과 똑같다.

func _bot_tick(delta: float) -> void:
	move_dir = Vector2.ZERO
	if phase == Phase.OVER or phase == Phase.WIN:
		return
	bot_wait = maxf(0.0, bot_wait - delta)
	if phase == Phase.BUILD:
		if bot_jobs.is_empty() and carrying < 0:
			_bot_plan_spread()
			if bot_jobs.is_empty():
				bot_wait += delta
				if bot_wait > 0.0:
					_start_wave()
					bot_hot = -1
				return
	elif bot_mode == "mover":
		var hot := _bot_hot_path()
		if hot >= 0 and hot != bot_hot:
			bot_hot = hot
			_bot_plan_gather(hot)
	_bot_run_jobs()


## 웨이브 사이: 타워를 길마다 고르게 (안 덮인 길부터). 이미 맡은 길을 덮는 타워는 그대로
func _bot_plan_spread() -> void:
	var cover := []
	for p in PATHS.size():
		cover.append(0)
	var free: Array[int] = []
	for i in towers.size():
		var tw := towers[i]
		if tw["state"] != "placed":
			continue
		var best_p := -1
		if not tw["boxed"]:
			for p in PATHS.size():
				if _covers(tw, p) and (best_p < 0 or cover[p] < cover[best_p]):
					best_p = p
		if best_p >= 0 and cover[best_p] == 0:
			cover[best_p] += 1
		else:
			free.append(i)
	for i in free:
		var target_p := 0
		for p in PATHS.size():
			if cover[p] < cover[target_p]:
				target_p = p
		if not towers[i]["boxed"] and _covers(towers[i], target_p):
			cover[target_p] += 1
			continue
		var spot := _bot_spot(target_p, i)
		if spot != Vector2.INF:
			bot_jobs.append({"tower": i, "to": spot})
			cover[target_p] += 1


## 웨이브 도중: 이 길을 덮지 않는 타워를 가까운 것부터 이 길로
func _bot_plan_gather(p: int) -> void:
	bot_jobs.clear()
	var cand: Array[int] = []
	for i in towers.size():
		var tw := towers[i]
		if tw["boxed"] or tw["state"] == "flying":
			continue
		if tw["state"] == "placed" and _covers(tw, p):
			continue
		cand.append(i)
	var target := _path_pos(p, path_len[p] * 0.45)
	cand.sort_custom(func(a: int, b: int) -> bool:
		return (towers[a]["pos"] as Vector2).distance_to(target) < (towers[b]["pos"] as Vector2).distance_to(target))
	for i in cand:
		var spot := _bot_spot(p, i)
		if spot != Vector2.INF:
			bot_jobs.append({"tower": i, "to": spot})


## 지금 가장 급한 길: 예고 중인 무리 > 적이 가장 많은 길
func _bot_hot_path() -> int:
	for g in groups:
		var types: Array = g["types"]
		if g["warned"] and g["spawned"] < types.size():
			return g["gate"]
	var count := {}
	for e in enemies:
		count[e["path"]] = count.get(e["path"], 0) + 1
	var best := -1
	for p in count:
		if best < 0 or count[p] > count[best]:
			best = p
	return best


## 길 p를 가장 많이 덮는 빈자리 (다른 타워·예약된 자리와 겹치지 않게)
func _bot_spot(p: int, tower_i: int) -> Vector2:
	var r: float = TOWERS[towers[tower_i]["type"]]["range"]
	var best := Vector2.INF
	var best_score := -1
	var samples: Array = path_samples[p]
	for si in range(0, samples.size(), 2):
		var s: Vector2 = samples[si]
		var dir := Vector2.ZERO
		if si + 1 < samples.size():
			dir = ((samples[si + 1] as Vector2) - s).normalized()
		for side in [-1.0, 1.0]:
			var c: Vector2 = s + dir.orthogonal() * (PATH_W * 0.5 + TOWER_R + 4.0) * side
			if not _buildable(c, tower_i):
				continue
			var taken := false
			for j in bot_jobs:
				if (j["to"] as Vector2).distance_to(c) < TOWER_R * 2.0:
					taken = true
			if taken:
				continue
			var score := 0
			for q in samples:
				if (q as Vector2).distance_to(c) <= r:
					score += 1
			if score > best_score:
				best_score = score
				best = c
	return best


func _bot_run_jobs() -> void:
	if bot_jobs.is_empty():
		# 할 일 없이 들고 있으면 그 자리에 내려놓는다
		if carrying >= 0:
			_try_pick_or_drop()
			if carrying >= 0:
				move_dir = Vector2.RIGHT.rotated(rng.randf() * TAU)
		return
	var job: Dictionary = bot_jobs[0]
	var ti: int = job["tower"]
	if ti >= towers.size() or towers[ti]["state"] == "flying":
		bot_jobs.pop_front()
		return
	if carrying < 0:
		var tp: Vector2 = towers[ti]["pos"]
		if hero_pos.distance_to(tp) <= PICK_R * 0.6:
			_try_pick_or_drop(ti)
			if carrying != ti:
				# 다른 타워를 들었으면 내려놓고 다시
				if carrying >= 0:
					_try_pick_or_drop()
				bot_jobs.pop_front()
			bot_drop_try = 0
		else:
			move_dir = (tp - hero_pos).normalized()
	else:
		var to: Vector2 = job["to"]
		if hero_pos.distance_to(to) <= 8.0:
			_try_pick_or_drop()
			if carrying < 0:
				bot_jobs.pop_front()
			else:
				bot_drop_try += 1
				job["to"] = to + Vector2(rng.randf_range(-30, 30), rng.randf_range(-30, 30))
				if bot_drop_try > 20:
					bot_jobs.pop_front()
		else:
			move_dir = (to - hero_pos).normalized()


func _bot_finish() -> void:
	if bot_mode == "":
		return
	print("RESULT bot=%s seed=%d win=%s wave=%d house=%d moves=%s leaks=%s time=%.0f" % [
			bot_mode, rng.seed, str(phase == Phase.WIN), wave, house_hp, str(moves_log), str(leaks_log), clock])
	get_tree().quit()
