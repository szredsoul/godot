extends Node2D
## 개미 대군 (시험판, 1주차: 기술과 핵심)
## 수천 마리 개미 떼가 흐름장(flow field)을 따라 집으로 온다.
## 개미는 벽을 "비싼 길"로 본다. 길을 너무 길게 꼬면 벽을 넘는 쪽이 싸져서,
## 벽 앞에 쌓여 개미 탑이 되고, 탑이 벽 높이에 닿으면 한꺼번에 넘어온다.
## 확인하려는 것: (1) GDScript로 3,000마리가 도는가 (2) "막을지 흘려보낼지" 고민이 생기는가
##
## 성능 시험: godot --headless -- --stress   (화면 포함: godot -- --stress)

enum Phase { BUILD, WAVE, OVER, WIN }
enum Tool { NONE, WATER, SLING, STONE, BLOCK }

# ───────────── 격자 ─────────────
const CELL := 20.0
const GW := 64
const GH := 34
const ORIGIN := Vector2(0, 40) # 격자 왼쪽 위 (위 40px는 정보 줄)
const NESTS: Array[Vector2i] = [Vector2i(0, 7), Vector2i(0, 26)] # 개미 굴
const HOUSE_CELLS := Rect2i(59, 14, 4, 6) # 지킬 곳 (소풍 바구니)
const INF_COST := 1.0e9

# ───────────── 벽 ─────────────
## 레벨: 1 조약돌(1단), 2 장난감 블록(2단)
const WALL_COST: Array[float] = [0.0, 22.0, 55.0] # 개미가 이 벽을 넘을 때 드는 길 비용 (칸 수와 같은 단위)
const CLIMB_NEED: Array[int] = [0, 30, 80] # 탑이 이만큼 쌓이면 넘침
const WALL_PRICE: Array[int] = [0, 5, 15]
const WALL_NAMES: Array[String] = ["", "조약돌", "장난감 블록"]
const RELEASE_RATE := 45.0 # 넘칠 때 초당 넘어오는 수
const REFUND := 0.7

# ───────────── 타워 ─────────────
const TOWERS := {
	"water": {"name": "물총", "price": 20, "range": 4.0, "rate": 0.2, "dmg": 4.0, "col": Color("4a9fd9")},
	"sling": {"name": "고무줄 새총", "price": 35, "range": 5.0, "rate": 1.2, "dmg": 25.0, "splash": 22.0, "pile_kills": 10, "col": Color("c98a4b")},
}
const UPGRADE_MUL: Array[float] = [1.0, 1.0, 1.7, 2.8] # 단계별 피해 배율 (1~3단계)
const UPGRADE_PRICE: Array[float] = [0.0, 0.0, 1.5, 3.0] # 그 단계로 올리는 값 = 타워 값 ×
const TOWER_CAP_START := 6 # 타워 수 상한 (건전지). 짝수 웨이브를 막을 때마다 +1
## 빼곡히 짓기만으로 깨지는 걸 막는다. 화력을 늘리려면 업그레이드하거나 벽으로 길을 꼬아야 한다

# ───────────── 개미·웨이브 ─────────────
const MAX_ANTS := 6000
const ANTS := [ # 0 일개미, 1 병정개미
	{"name": "일개미", "hp": 6.0, "spd": 40.0, "height": 1, "sugar": 0.05, "col": Color("5a3a28")},
	{"name": "병정개미", "hp": 30.0, "spd": 28.0, "height": 2, "sugar": 0.3, "col": Color("a8452e")},
]
const WAVE_BONUS := 40 # 웨이브를 막으면 설탕 40 + 15×웨이브 (잡을 때 주는 설탕은 아주 적게)
const WAVE_BONUS_PER := 15
const HP_GROWTH := 0.15 # 웨이브마다 개미 체력 +15%
const WAVE_ANTS: Array[int] = [150, 300, 500, 800, 1100, 1500, 2000, 3000]
const HOUSE_HP := 50
const START_SUGAR := 150.0
const BUILD_TIME := 20.0 # 웨이브 사이 (Space로 일찍 부르면 남은 초 ×2 설탕)

var phase := Phase.BUILD
var wave := 0
var house_hp := HOUSE_HP
var sugar := START_SUGAR
var build_left := BUILD_TIME
var speed := 1
var clock := 0.0
var rng := RandomNumberGenerator.new()
var stress := false
var stress_frames := 0
var stress_us := 0
var tower_cap := TOWER_CAP_START
var house_log: Array[int] = [] # 웨이브마다 남은 바구니 체력 (봇 기록)

# 봇 (godot --headless --fixed-fps 60 -- --bot=spam|maze --seed=N)
## spam = 타워만 길 옆에 빼곡히 + 업그레이드 / maze = 같은 타워 + 남는 설탕으로 벽을 쌓아 길을 꼰다
var bot_mode := ""

# 격자 상태 (칸 번호 = y * GW + x)
var wall := PackedByteArray() # 0 없음, 1·2 벽 레벨
var tower_at := PackedInt32Array() # 타워 번호 또는 -1
var dist := PackedFloat64Array() # 집까지 길 비용 (32비트면 반올림 때문에 다익스트라가 끝나지 않음)
var next_cell := PackedInt32Array() # 다음에 갈 칸 (-1 = 집)
var is_house := PackedByteArray()
# 개미 탑 (벽 칸마다)
var pile_w := PackedInt32Array()
var pile_s := PackedInt32Array()
var pile_dmg := PackedFloat32Array()
var pile_from := PackedInt32Array() # 개미가 다가온 칸 (탑을 그릴 자리)
var bridged := PackedByteArray() # 넘치는 중
var release_acc := PackedFloat32Array()
var pile_cells: Array[int] = [] # 탑이 있는 칸 목록 (그리기·갱신용)
var pile_warned := {}

# 개미 (배열로)
var n_ants := 0
var a_pos := PackedVector2Array()
var a_hp := PackedFloat32Array()
var a_type := PackedByteArray()
var a_lane := PackedFloat32Array()
var a_cross := PackedInt32Array() # 넘는 중인 벽 칸 + 1 (0 = 아님)
var bucket_head := PackedInt32Array() # 칸마다 첫 개미
var bucket_next := PackedInt32Array()

# 이번 웨이브 생성
var to_spawn := 0
var spawn_acc := 0.0
var spawn_rate := 0.0
var wave_nests: Array[int] = []

var towers: Array[Dictionary] = []
var shots: Array[Dictionary] = []
var fxs: Array[Dictionary] = []
var tool := Tool.NONE
var selected := -1
var dragging := false
var shake := 0.0
var message := ""
var message_t := 0.0
var kills := 0
var overflows := 0

var sfx: Sfx
var font_b: SystemFont
var font_r: SystemFont
var ants_mm: MultiMesh
var ants_node: MultiMeshInstance2D
var mm_buf := PackedFloat32Array()
var cam: Camera2D
var hud: Node2D


func _ready() -> void:
	font_b = _font(true)
	font_r = _font(false)
	sfx = Sfx.new()
	add_child(sfx)
	rng.randomize()
	stress = "--stress" in OS.get_cmdline_user_args()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bot="):
			bot_mode = a.substr(6)
		elif a.begins_with("--seed="):
			rng.seed = int(a.substr(7))
	var n := GW * GH
	wall.resize(n)
	tower_at.resize(n)
	tower_at.fill(-1)
	dist.resize(n)
	next_cell.resize(n)
	is_house.resize(n)
	pile_w.resize(n)
	pile_s.resize(n)
	pile_dmg.resize(n)
	pile_from.resize(n)
	bridged.resize(n)
	release_acc.resize(n)
	bucket_head.resize(n)
	for y in range(HOUSE_CELLS.position.y, HOUSE_CELLS.end.y):
		for x in range(HOUSE_CELLS.position.x, HOUSE_CELLS.end.x):
			is_house[_idx(x, y)] = 1
	a_pos.resize(MAX_ANTS)
	a_hp.resize(MAX_ANTS)
	a_type.resize(MAX_ANTS)
	a_lane.resize(MAX_ANTS)
	a_cross.resize(MAX_ANTS)
	bucket_next.resize(MAX_ANTS)
	_setup_ant_mesh()
	cam = Camera2D.new()
	cam.position = Vector2(640, 380)
	add_child(cam)
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Node2D.new()
	layer.add_child(hud)
	hud.draw.connect(_draw_hud)
	_compute_flow()
	if stress:
		sugar = 99999.0
		_stress_build()
		_start_wave_custom(3000, [0, 1])
		house_hp = 999999
	else:
		_show("벽(3·4)으로 길을 만들고 타워(1·2)를 세우세요. Space로 웨이브 시작", 8.0)


## 성능 시험용 배치: 길 옆에 타워 30개 + 아래 길을 막는 조약돌 벽 (개미 탑이 생기게)
func _stress_build() -> void:
	tool = Tool.WATER
	for x in range(6, 56, 5):
		for y in [5, 9, 24]:
			tool = Tool.SLING if (x / 5) % 3 == 0 else Tool.WATER
			_try_build(_idx(x, y))
	tool = Tool.STONE
	for y in range(20, GH):
		_try_build(_idx(40, y))
	tool = Tool.NONE


static func _font(bold: bool) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR"])
	f.font_weight = 700 if bold else 400
	return f


func _setup_ant_mesh() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(6, 4)
	ants_mm = MultiMesh.new()
	ants_mm.transform_format = MultiMesh.TRANSFORM_2D
	ants_mm.use_colors = true
	ants_mm.mesh = quad
	ants_mm.instance_count = MAX_ANTS
	ants_mm.visible_instance_count = 0
	ants_mm.custom_aabb = AABB(Vector3(-4000, -4000, -10), Vector3(9000, 9000, 20))
	ants_node = MultiMeshInstance2D.new()
	ants_node.multimesh = ants_mm
	ants_node.z_index = 5
	add_child(ants_node)
	mm_buf.resize(MAX_ANTS * 12)


# ───────────── 격자 도구 ─────────────

func _idx(x: int, y: int) -> int:
	return y * GW + x


func _cell_center(c: int) -> Vector2:
	return ORIGIN + Vector2((c % GW) + 0.5, (c / GW) + 0.5) * CELL


func _cell_of(p: Vector2) -> int:
	var x := clampi(int((p.x - ORIGIN.x) / CELL), 0, GW - 1)
	var y := clampi(int((p.y - ORIGIN.y) / CELL), 0, GH - 1)
	return _idx(x, y)


func _in_grid(p: Vector2) -> bool:
	return Rect2(ORIGIN, Vector2(GW, GH) * CELL).has_point(p)


func _enter_cost(c: int) -> float:
	if tower_at[c] >= 0:
		return INF_COST
	return 1.0 + WALL_COST[wall[c]]


## 흐름장: 집에서 거꾸로 다익스트라. 벽은 막힌 칸이 아니라 비싼 칸
func _compute_flow() -> void:
	var n := GW * GH
	dist.fill(INF_COST)
	next_cell.fill(-1)
	var heap: Array = [] # [비용, 칸] 이진 힙
	for c in n:
		if is_house[c]:
			dist[c] = 0.0
			_heap_push(heap, 0.0, c)
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
			Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	while not heap.is_empty():
		var top: Array = _heap_pop(heap)
		var d: float = top[0]
		var u: int = top[1]
		if d > dist[u]:
			continue
		var ux := u % GW
		var uy := u / GW
		var cost_u := _enter_cost(u) if not is_house[u] else 1.0
		if cost_u >= INF_COST:
			continue
		for dv in dirs:
			var vx: int = ux + dv.x
			var vy: int = uy + dv.y
			if vx < 0 or vy < 0 or vx >= GW or vy >= GH:
				continue
			var diag: bool = dv.x != 0 and dv.y != 0
			# 대각선은 양옆이 모두 비어 있을 때만 (벽 모서리 뚫기 방지)
			if diag and (wall[_idx(ux, vy)] > 0 or wall[_idx(vx, uy)] > 0 or tower_at[_idx(ux, vy)] >= 0 or tower_at[_idx(vx, uy)] >= 0):
				continue
			var v := _idx(vx, vy)
			var alt := d + cost_u * (1.4142 if diag else 1.0)
			if alt < dist[v]:
				dist[v] = alt
				next_cell[v] = u
				_heap_push(heap, alt, v)


func _heap_push(h: Array, k: float, v: int) -> void:
	h.append([k, v])
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) / 2
		if h[p][0] <= h[i][0]:
			break
		var tmp: Array = h[p]
		h[p] = h[i]
		h[i] = tmp
		i = p


func _heap_pop(h: Array) -> Array:
	var top: Array = h[0]
	var last: Array = h.pop_back()
	if not h.is_empty():
		h[0] = last
		var i := 0
		var n := h.size()
		while true:
			var l := 2 * i + 1
			var r := l + 1
			var m := i
			if l < n and h[l][0] < h[m][0]:
				m = l
			if r < n and h[r][0] < h[m][0]:
				m = r
			if m == i:
				break
			var tmp: Array = h[m]
			h[m] = h[i]
			h[i] = tmp
			i = m
	return top


## 굴에서 집까지 개미가 갈 길 (미리 보기)
func _trace_path(start: int) -> Array[int]:
	var out: Array[int] = []
	var c := start
	var guard := 0
	while c >= 0 and guard < GW * GH:
		out.append(c)
		if is_house[c]:
			break
		c = next_cell[c]
		guard += 1
	return out


# ───────────── 짓기 ─────────────

func _can_build(c: int) -> bool:
	if is_house[c] or wall[c] > 0 or tower_at[c] >= 0:
		return false
	for nest in NESTS:
		if _idx(nest.x, nest.y) == c:
			return false
	return true


func _try_build(c: int) -> void:
	if not _can_build(c):
		return
	match tool:
		Tool.STONE, Tool.BLOCK:
			var lv := 1 if tool == Tool.STONE else 2
			if sugar < WALL_PRICE[lv]:
				_no_money()
				return
			sugar -= WALL_PRICE[lv]
			wall[c] = lv
			sfx.play("wall", rng.randf_range(0.9, 1.1))
			_compute_flow()
		Tool.WATER, Tool.SLING:
			var type := "water" if tool == Tool.WATER else "sling"
			var price: int = TOWERS[type]["price"]
			if _tower_count() >= tower_cap:
				sfx.play("bonk")
				_show("건전지가 모자라요 (타워 최대 %d개) · 업그레이드하거나 벽으로 길을 꼬아 보세요" % tower_cap, 2.5)
				return
			if sugar < price:
				_no_money()
				return
			tower_at[c] = towers.size()
			_compute_flow()
			# 타워는 못 넘는다. 굴에서 집까지 길이 끊기면 취소
			for nest in NESTS:
				if dist[_idx(nest.x, nest.y)] >= INF_COST:
					tower_at[c] = -1
					_compute_flow()
					sfx.play("bonk")
					_float_text(_cell_center(c), "길을 완전히 막을 순 없어요", Color("c0503f"))
					return
			sugar -= price
			towers.append({"type": type, "cell": c, "pos": _cell_center(c), "lv": 1, "cd": 0.0, "aim": Vector2.RIGHT, "squash": 0.4, "spent": price})
			sfx.play("place")


func _try_remove(c: int) -> void:
	if wall[c] > 0:
		if pile_w[c] + pile_s[c] > 0:
			_float_text(_cell_center(c), "개미 탑이 붙은 벽은 못 치워요", Color("c0503f"))
			sfx.play("bonk")
			return
		sugar += WALL_PRICE[wall[c]] * REFUND
		wall[c] = 0
		sfx.play("remove")
		_compute_flow()
	elif tower_at[c] >= 0:
		var ti := tower_at[c]
		sugar += towers[ti]["spent"] * REFUND
		towers[ti]["dead"] = true
		tower_at[c] = -1
		if selected == ti:
			selected = -1
		sfx.play("remove")
		_compute_flow()


func _upgrade_selected() -> void:
	if selected < 0 or towers[selected].get("dead", false):
		return
	_upgrade(selected)


func _upgrade_price(ti: int) -> int:
	var tw := towers[ti]
	return int(TOWERS[tw["type"]]["price"] * UPGRADE_PRICE[mini(tw["lv"] + 1, 3)])


func _upgrade(ti: int) -> bool:
	var tw := towers[ti]
	if tw["lv"] >= 3:
		_float_text(tw["pos"], "이미 3단계", Color("4a3a32"))
		return false
	var price := _upgrade_price(ti)
	if sugar < price:
		_no_money()
		return false
	sugar -= price
	tw["lv"] += 1
	tw["spent"] += price
	tw["squash"] = 0.5
	sfx.play("upgrade")
	return true


func _tower_count() -> int:
	var n := 0
	for tw in towers:
		if not tw.get("dead", false):
			n += 1
	return n


func _no_money() -> void:
	sfx.play("bonk")
	_show("설탕이 모자라요", 1.2)


# ───────────── 진행 ─────────────

func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	if bot_mode != "":
		_bot_tick()
	for k in speed:
		_step(delta)
	_update_ant_mesh()
	if stress:
		stress_frames += 1
		if stress_frames > 480: # 3,000마리가 다 나온 8초 뒤부터 잰다 (시뮬레이션 + 개미 그림 버퍼)
			stress_us += Time.get_ticks_usec() - t0
		if stress_frames == 1080:
			var ms := stress_us / 600.0 / 1000.0
			print("STRESS ants=%d towers=%d sim_ms=%.2f fps=%.0f piles=%d" % [n_ants, towers.size(), ms, Engine.get_frames_per_second(), pile_cells.size()])
			get_tree().quit()
	queue_redraw()
	hud.queue_redraw()


func _step(delta: float) -> void:
	clock += delta
	shake = maxf(0.0, shake - delta * 10.0)
	message_t = maxf(0.0, message_t - delta)
	if phase == Phase.BUILD:
		build_left -= delta
		if build_left <= 0.0 and wave > 0:
			_start_wave()
	elif phase == Phase.WAVE:
		_spawn_ants(delta)
		_update_ants(delta)
		_update_piles(delta)
		_rebuild_buckets()
		_update_towers(delta)
		_update_shots(delta)
		_remove_dead()
		if to_spawn <= 0 and n_ants == 0 and _pile_total() == 0:
			_end_wave()
	_update_fx(delta)


func _start_wave() -> void:
	if phase != Phase.BUILD:
		return
	if wave > 0 and build_left > 0.0:
		var bonus := int(build_left * 2.0)
		sugar += bonus
		_float_text(Vector2(640, 120), "일찍 불러서 설탕 +%d" % bonus, Color("c28520"))
	wave += 1
	var n: int = WAVE_ANTS[wave - 1]
	var nests: Array[int] = [0, 1]
	if wave <= 2:
		nests = [rng.randi_range(0, 1)]
	_start_wave_custom(n, nests)
	sfx.play("drum")
	_show("웨이브 %d / %d · 개미 %d마리" % [wave, WAVE_ANTS.size(), n], 2.5)


func _start_wave_custom(n: int, nests: Array) -> void:
	phase = Phase.WAVE
	to_spawn = n
	spawn_acc = 0.0
	spawn_rate = n / (20.0 + n / 100.0)
	if stress:
		spawn_rate = 400.0
	wave_nests.clear()
	for k in nests:
		wave_nests.append(k)


func _end_wave() -> void:
	house_log.append(house_hp)
	if wave >= WAVE_ANTS.size():
		phase = Phase.WIN
		sfx.play("win")
		_show("소풍을 지켰어요! (R 다시)", 999.0)
		_bot_finish()
		return
	phase = Phase.BUILD
	build_left = BUILD_TIME
	var bonus := WAVE_BONUS + WAVE_BONUS_PER * wave
	sugar += bonus
	var msg := "웨이브 %d 막음 · 설탕 +%d" % [wave, bonus]
	if wave % 2 == 0:
		tower_cap += 1
		msg += " · 건전지 +1 (타워 최대 %d개)" % tower_cap
	sfx.play("clear")
	_show(msg + " · Space로 다음 웨이브", 4.0)


func _spawn_ants(delta: float) -> void:
	if to_spawn <= 0:
		return
	spawn_acc += spawn_rate * delta
	while spawn_acc >= 1.0 and to_spawn > 0 and n_ants < MAX_ANTS:
		spawn_acc -= 1.0
		to_spawn -= 1
		var nest: Vector2i = NESTS[wave_nests[rng.randi() % wave_nests.size()]]
		var soldier_share := 0.0 if wave < 3 else (0.08 if wave < 6 else 0.15)
		var type := 1 if rng.randf() < soldier_share else 0
		var p := _cell_center(_idx(nest.x, nest.y)) + Vector2(rng.randf_range(-8, 8), rng.randf_range(-8, 8))
		_add_ant(type, p, 0)


func _ant_hp(type: int) -> float:
	if stress:
		return 1.0e6 # 성능 시험: 타워가 계속 쏘되 개미는 안 줄게
	return ANTS[type]["hp"] * (1.0 + HP_GROWTH * maxi(0, wave - 1))


func _add_ant(type: int, p: Vector2, cross: int) -> void:
	if n_ants >= MAX_ANTS:
		return
	var i := n_ants
	a_pos[i] = p
	a_hp[i] = _ant_hp(type)
	a_type[i] = type
	a_lane[i] = rng.randf_range(-7.0, 7.0)
	a_cross[i] = cross
	n_ants += 1


func _update_ants(delta: float) -> void:
	var spd0: float = ANTS[0]["spd"]
	var spd1: float = ANTS[1]["spd"]
	var near := CELL * 0.85
	for i in n_ants:
		if a_hp[i] <= 0.0:
			continue
		var p := a_pos[i]
		var c := _cell_of(p)
		if is_house[c]:
			a_hp[i] = -1.0 # 집에 닿음 (아래에서 처리)
			_hit_house(a_type[i])
			continue
		var cross := a_cross[i]
		if cross > 0 and c != cross - 1 and next_cell[c] != cross - 1:
			a_cross[i] = 0
			cross = 0
		var nc := next_cell[c]
		if nc < 0:
			continue
		var target := _cell_center(nc)
		var dir := target - p
		var dl := dir.length()
		# 벽 앞에 닿았다: 넘는 중이 아니면 탑에 합류
		if wall[nc] > 0 and cross != nc + 1 and dl < near:
			if bridged[nc]:
				a_cross[i] = nc + 1
			else:
				_join_pile(nc, c, a_type[i])
				a_hp[i] = -2.0 # 탑으로 들어감 (죽음 아님)
				continue
		if dl > 0.001:
			dir /= dl
		var perp := Vector2(-dir.y, dir.x)
		var goal := target + perp * a_lane[i]
		var step := (goal - p)
		var gl := step.length()
		var spd := spd1 if a_type[i] == 1 else spd0
		if gl > 0.001:
			p += step / gl * minf(spd * delta, gl)
		a_pos[i] = p


func _hit_house(type: int) -> void:
	if stress:
		return
	house_hp -= 1 if type == 0 else 3
	shake = maxf(shake, 3.0)
	if rng.randf() < 0.3:
		sfx.play("hurt", rng.randf_range(0.9, 1.1), -6.0)
	if house_hp <= 0 and phase != Phase.OVER:
		house_hp = 0
		phase = Phase.OVER
		sfx.play("over")
		_show("소풍 바구니를 빼앗겼어요… (R 다시)", 999.0)
		house_log.append(0)
		_bot_finish()


func _join_pile(wc: int, from: int, type: int) -> void:
	if pile_w[wc] + pile_s[wc] == 0:
		pile_cells.append(wc)
		pile_from[wc] = from
	if type == 0:
		pile_w[wc] += 1
	else:
		pile_s[wc] += 1
	var h := pile_w[wc] + 2 * pile_s[wc]
	var need := CLIMB_NEED[wall[wc]]
	if h >= need and not bridged[wc]:
		bridged[wc] = 1
		release_acc[wc] = 0.0
		overflows += 1
		shake = maxf(shake, 6.0)
		sfx.play("overflow")
		_float_text(_cell_center(wc) + Vector2(0, -40), "넘친다!", Color("c0503f"))
	elif h >= need * 0.7 and not pile_warned.has(wc):
		pile_warned[wc] = true
		sfx.play("tick")


func _pile_total() -> int:
	var s := 0
	for c in pile_cells:
		s += pile_w[c] + pile_s[c]
	return s


func _update_piles(delta: float) -> void:
	var keep: Array[int] = []
	for c in pile_cells:
		if bridged[c]:
			release_acc[c] += RELEASE_RATE * delta
			while release_acc[c] >= 1.0 and pile_w[c] + pile_s[c] > 0:
				release_acc[c] -= 1.0
				var type := 0
				if pile_s[c] > 0 and (pile_w[c] == 0 or rng.randf() < 0.3):
					type = 1
					pile_s[c] -= 1
				else:
					pile_w[c] -= 1
				_add_ant(type, _cell_center(c) + Vector2(rng.randf_range(-6, 6), rng.randf_range(-6, 6)), c + 1)
		if pile_w[c] + pile_s[c] > 0:
			keep.append(c)
		else:
			bridged[c] = 0
			pile_dmg[c] = 0.0
			pile_warned.erase(c)
	pile_cells = keep


## 탑에 피해: 일개미부터 죽는다. max_kills = 한 번에 죽일 수 있는 최대 수
func _damage_pile(c: int, dmg: float, max_kills: int) -> void:
	var killed := 0
	pile_dmg[c] += dmg
	while killed < max_kills and pile_w[c] + pile_s[c] > 0:
		var type := 0 if pile_w[c] > 0 else 1
		var hp := _ant_hp(type)
		if pile_dmg[c] < hp:
			break
		pile_dmg[c] -= hp
		if type == 0:
			pile_w[c] -= 1
		else:
			pile_s[c] -= 1
		killed += 1
		_on_kill(type)
	if killed >= max_kills:
		pile_dmg[c] = 0.0


func _on_kill(type: int) -> void:
	kills += 1
	sugar += ANTS[type]["sugar"]


func _rebuild_buckets() -> void:
	bucket_head.fill(-1)
	for i in n_ants:
		if a_hp[i] <= 0.0:
			continue
		var c := _cell_of(a_pos[i])
		bucket_next[i] = bucket_head[c]
		bucket_head[c] = i


func _remove_dead() -> void:
	var i := 0
	while i < n_ants:
		if a_hp[i] <= 0.0:
			var last := n_ants - 1
			a_pos[i] = a_pos[last]
			a_hp[i] = a_hp[last]
			a_type[i] = a_type[last]
			a_lane[i] = a_lane[last]
			a_cross[i] = a_cross[last]
			n_ants -= 1
		else:
			i += 1


## 개미 하나에 피해. 죽으면 설탕
func _hurt_ant(i: int, dmg: float) -> void:
	if a_hp[i] <= 0.0:
		return
	a_hp[i] -= dmg
	if a_hp[i] <= 0.0:
		a_hp[i] = -3.0 # 죽음
		_on_kill(a_type[i])
		if rng.randf() < 0.15:
			fxs.append({"kind": "pop", "pos": a_pos[i], "t": 0.0, "dur": 0.3})


func _update_towers(delta: float) -> void:
	for tw in towers:
		if tw.get("dead", false):
			continue
		tw["squash"] = lerpf(tw["squash"], 0.0, minf(1.0, delta * 10.0))
		tw["cd"] -= delta
		if tw["cd"] > 0.0:
			continue
		var spec: Dictionary = TOWERS[tw["type"]]
		var dmg: float = spec["dmg"] * UPGRADE_MUL[tw["lv"]]
		var r: float = spec["range"] * CELL
		var base: Vector2 = tw["pos"]
		if tw["type"] == "water":
			var i := _best_ant_in_range(base, r)
			if i >= 0:
				_hurt_ant(i, dmg)
				tw["aim"] = (a_pos[i] - base).normalized()
				fxs.append({"kind": "water", "from": base, "to": a_pos[i], "t": 0.0, "dur": 0.08})
				tw["cd"] = spec["rate"]
				if rng.randf() < 0.3:
					sfx.play("water", rng.randf_range(0.9, 1.2), -8.0)
			else:
				var pc := _best_pile_in_range(base, r)
				if pc >= 0:
					_damage_pile(pc, dmg, 1)
					fxs.append({"kind": "water", "from": base, "to": _pile_pos(pc), "t": 0.0, "dur": 0.08})
					tw["aim"] = (_pile_pos(pc) - base).normalized()
					tw["cd"] = spec["rate"]
		else:
			# 새총: 개미 탑을 먼저 노린다 (범위 공격이 탑에 강함)
			var pc2 := _best_pile_in_range(base, r)
			var to := Vector2.INF
			if pc2 >= 0:
				to = _pile_pos(pc2)
			else:
				var j := _best_ant_in_range(base, r)
				if j >= 0:
					to = a_pos[j]
			if to != Vector2.INF:
				shots.append({"from": base, "to": to, "t": 0.0, "dur": 0.4, "dmg": dmg, "splash": spec["splash"], "pile_kills": spec["pile_kills"]})
				tw["aim"] = (to - base).normalized()
				tw["cd"] = spec["rate"]
				tw["squash"] = 0.25
				sfx.play("sling", rng.randf_range(0.9, 1.1), -4.0)


## 사거리 안에서 집에 가장 가까운(길 비용이 가장 작은) 개미
func _best_ant_in_range(base: Vector2, r: float) -> int:
	var cr := int(ceil(r / CELL))
	var bc := _cell_of(base)
	var bx := bc % GW
	var by := bc / GW
	var best := -1
	var best_d := INF_COST
	var r2 := r * r
	for y in range(maxi(0, by - cr), mini(GH, by + cr + 1)):
		for x in range(maxi(0, bx - cr), mini(GW, bx + cr + 1)):
			var c := _idx(x, y)
			var i := bucket_head[c]
			if i < 0 or dist[c] >= best_d:
				continue
			while i >= 0:
				if a_hp[i] > 0.0 and a_pos[i].distance_squared_to(base) <= r2:
					best = i
					best_d = dist[c]
					break
				i = bucket_next[i]
	return best


func _pile_pos(c: int) -> Vector2:
	return (_cell_center(c) + _cell_center(pile_from[c])) * 0.5


func _best_pile_in_range(base: Vector2, r: float) -> int:
	var best := -1
	var best_h := 0
	for c in pile_cells:
		var h := pile_w[c] + 2 * pile_s[c]
		if h > best_h and _pile_pos(c).distance_to(base) <= r:
			best_h = h
			best = c
	return best


func _update_shots(delta: float) -> void:
	for s in shots:
		s["t"] += delta / s["dur"]
		if s["t"] < 1.0:
			continue
		s["done"] = true
		var to: Vector2 = s["to"]
		var rr: float = s["splash"]
		# 범위 안 개미
		var c0 := _cell_of(to)
		var cx := c0 % GW
		var cy := c0 / GW
		for y in range(maxi(0, cy - 2), mini(GH, cy + 3)):
			for x in range(maxi(0, cx - 2), mini(GW, cx + 3)):
				var i := bucket_head[_idx(x, y)]
				while i >= 0:
					if a_pos[i].distance_to(to) <= rr:
						_hurt_ant(i, s["dmg"])
					i = bucket_next[i]
		# 범위 안 탑
		for pc in pile_cells:
			if _pile_pos(pc).distance_to(to) <= rr + CELL * 0.5:
				_damage_pile(pc, s["dmg"] * s["pile_kills"], s["pile_kills"])
		fxs.append({"kind": "ring", "pos": to, "r": rr, "t": 0.0, "dur": 0.3})
		shake = maxf(shake, 1.5)
		sfx.play("boom", rng.randf_range(0.9, 1.1), -6.0)
	shots = shots.filter(func(s: Dictionary) -> bool: return not s.get("done", false))


# ───────────── 연출 ─────────────

func _float_text(pos: Vector2, txt: String, col: Color) -> void:
	fxs.append({"kind": "text", "pos": pos, "txt": txt, "t": 0.0, "dur": 1.4, "c": col})


func _show(txt: String, dur: float) -> void:
	message = txt
	message_t = dur


func _update_fx(delta: float) -> void:
	for f in fxs:
		f["t"] += delta / f["dur"]
		if f["kind"] == "text":
			f["pos"] += Vector2(0, -25) * delta
	fxs = fxs.filter(func(f: Dictionary) -> bool: return f["t"] < 1.0)


func _update_ant_mesh() -> void:
	var buf := mm_buf
	var k := 0
	var wob := sin(clock * 30.0) * 0.15
	for i in n_ants:
		var p := a_pos[i]
		var t: int = a_type[i]
		var s := 1.0 if t == 0 else 1.5
		# 개미가 가는 방향으로 돌린다
		var c := _cell_of(p)
		var nc := next_cell[c]
		var d := Vector2.RIGHT
		if nc >= 0:
			d = (_cell_center(nc) - p).normalized()
		var sx := d * s * (1.0 + wob)
		var sy := Vector2(-d.y, d.x) * s
		buf[k] = sx.x
		buf[k + 1] = sy.x
		buf[k + 2] = 0.0
		buf[k + 3] = p.x
		buf[k + 4] = sx.y
		buf[k + 5] = sy.y
		buf[k + 6] = 0.0
		buf[k + 7] = p.y
		var col: Color = ANTS[t]["col"]
		buf[k + 8] = col.r
		buf[k + 9] = col.g
		buf[k + 10] = col.b
		buf[k + 11] = 1.0
		k += 12
	ants_mm.buffer = buf
	ants_mm.visible_instance_count = n_ants


# ───────────── 입력 ─────────────

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1:
				tool = Tool.WATER
			KEY_2:
				tool = Tool.SLING
			KEY_3:
				tool = Tool.STONE
			KEY_4:
				tool = Tool.BLOCK
			KEY_ESCAPE:
				tool = Tool.NONE
				selected = -1
			KEY_U:
				_upgrade_selected()
			KEY_SPACE:
				_start_wave()
			KEY_F:
				speed = 2 if speed == 1 else 1
			KEY_R:
				if phase == Phase.OVER or phase == Phase.WIN:
					get_tree().reload_current_scene()
	elif event is InputEventMouseButton:
		var mp := get_global_mouse_position()
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			cam.zoom = (cam.zoom * 1.1).clamp(Vector2(0.6, 0.6), Vector2(2.5, 2.5))
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			cam.zoom = (cam.zoom / 1.1).clamp(Vector2(0.6, 0.6), Vector2(2.5, 2.5))
		elif event.button_index == MOUSE_BUTTON_LEFT:
			dragging = event.pressed
			if event.pressed and _in_grid(mp):
				var c := _cell_of(mp)
				if tool == Tool.NONE:
					selected = tower_at[c]
				else:
					_try_build(c)
		elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and _in_grid(mp):
			_try_remove(_cell_of(mp))
	elif event is InputEventMouseMotion:
		var mp2 := get_global_mouse_position()
		if dragging and (tool == Tool.STONE or tool == Tool.BLOCK) and _in_grid(mp2):
			_try_build(_cell_of(mp2))
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			cam.position -= event.relative / cam.zoom


func _process(delta: float) -> void:
	var pan := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		pan.x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		pan.x += 1
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		pan.y -= 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		pan.y += 1
	cam.position += pan * 500.0 * delta / cam.zoom.x
	if shake > 0.0:
		cam.offset = Vector2(rng.randf_range(-shake, shake), rng.randf_range(-shake, shake))
	else:
		cam.offset = Vector2.ZERO


# ───────────── 그리기 ─────────────

func _draw() -> void:
	var grid_rect := Rect2(ORIGIN, Vector2(GW, GH) * CELL)
	draw_rect(grid_rect, Color("c9dcaa"))
	# 잔디 무늬
	for y in GH:
		for x in GW:
			if (x + y) % 2 == 0:
				draw_rect(Rect2(ORIGIN + Vector2(x, y) * CELL, Vector2(CELL, CELL)), Color(1, 1, 1, 0.05))
	# 굴과 집
	for nest in NESTS:
		var np := _cell_center(_idx(nest.x, nest.y))
		draw_circle(np, 16, Color("6a4a30"), true, -1.0, true)
		draw_circle(np, 9, Color("2a1a10"), true, -1.0, true)
	var hr := Rect2(ORIGIN + Vector2(HOUSE_CELLS.position) * CELL, Vector2(HOUSE_CELLS.size) * CELL)
	draw_rect(hr.grow(-4), Color("f2e0b8"))
	for k in 4:
		draw_rect(Rect2(hr.position + Vector2(4, 4 + k * 28), Vector2(hr.size.x - 8, 12)), Color("e07a6a"))
	draw_string(font_b, hr.get_center() + Vector2(-26, 6), "소풍 바구니", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("6a3a2a"))
	_draw_path_preview()
	# 벽: 높이만큼 위로 솟은 상자 (비스듬한 시점)
	for y in GH:
		for x in GW:
			var c := _idx(x, y)
			if wall[c] > 0:
				_draw_wall(c)
	for tw in towers:
		if not tw.get("dead", false):
			_draw_tower(tw)
	for c in pile_cells:
		_draw_pile(c)
	for s in shots:
		var k: float = s["t"]
		var p: Vector2 = (s["from"] as Vector2).lerp(s["to"], k) + Vector2(0, -50.0 * k * (1.0 - k))
		draw_circle(p, 4, Color("6a6a6a"), true, -1.0, true)
	for f in fxs:
		var k2: float = f["t"]
		match f["kind"]:
			"water":
				draw_line(f["from"], f["to"], Color(0.4, 0.7, 1.0, 0.8 * (1.0 - k2)), 2.0, true)
			"ring":
				draw_arc(f["pos"], f["r"] * (0.5 + 0.5 * k2), 0, TAU, 24, Color(0.9, 0.6, 0.3, 1.0 - k2), 2.5, true)
			"pop":
				draw_circle(f["pos"], 3.0 + 4.0 * k2, Color(1, 1, 1, 0.6 * (1.0 - k2)), true, -1.0, true)
			"text":
				draw_string_outline(font_b, f["pos"] - Vector2(100, 0), f["txt"], HORIZONTAL_ALIGNMENT_CENTER, 200, 15, 5, Color(1, 1, 1, 1.0 - k2))
				draw_string(font_b, f["pos"] - Vector2(100, 0), f["txt"], HORIZONTAL_ALIGNMENT_CENTER, 200, 15, Color(f["c"], 1.0 - k2))
	_draw_cursor()


func _draw_path_preview() -> void:
	var climb := {}
	for nest in NESTS:
		var path := _trace_path(_idx(nest.x, nest.y))
		for k in range(1, path.size()):
			var a := _cell_center(path[k - 1])
			var b := _cell_center(path[k])
			if k % 2 == 0:
				draw_line(a, b, Color(0.45, 0.3, 0.2, 0.35), 2.0, true)
			if wall[path[k]] > 0:
				climb[path[k]] = true
	# 넘을 벽 = 주황 테두리
	for c in climb:
		var r := Rect2(ORIGIN + Vector2(c % GW, c / GW) * CELL, Vector2(CELL, CELL))
		draw_rect(r.grow(2), Color(0.95, 0.55, 0.15, 0.6 + 0.3 * sin(clock * 6.0)), false, 2.5)


func _draw_wall(c: int) -> void:
	var lv := wall[c]
	var h := 7.0 * lv
	var r := Rect2(ORIGIN + Vector2(c % GW, c / GW) * CELL, Vector2(CELL, CELL))
	var side := Color("8a8a8a") if lv == 1 else Color("d96a4a")
	var topc := Color("b8b8b0") if lv == 1 else Color("f08a62")
	draw_rect(Rect2(r.position + Vector2(0, CELL - h * 0.3), Vector2(CELL, h * 0.3 + 2)), Color(0, 0, 0, 0.12))
	draw_rect(Rect2(r.position + Vector2(1, CELL - h), Vector2(CELL - 2, h)), side) # 앞면
	draw_rect(Rect2(r.position + Vector2(1, -h + 1), Vector2(CELL - 2, CELL - 2)), topc) # 윗면
	if lv == 2:
		draw_circle(r.position + Vector2(CELL * 0.5, CELL * 0.5 - h), 3.0, Color("f8b090"), true, -1.0, true)


func _draw_tower(tw: Dictionary) -> void:
	var p: Vector2 = tw["pos"]
	var col: Color = TOWERS[tw["type"]]["col"]
	var sq: float = tw["squash"]
	draw_circle(p + Vector2(0, 5), 9, Color(0, 0, 0, 0.15), true, -1.0, true)
	draw_set_transform(p, 0.0, Vector2(1.0 + sq * 0.5, 1.0 - sq * 0.5))
	draw_circle(Vector2(0, -4), 9, col, true, -1.0, true)
	var aim: Vector2 = tw["aim"]
	draw_line(Vector2(0, -6), Vector2(0, -6) + aim * 12, col.darkened(0.4), 4.0, true)
	for s in tw["lv"] - 1: # 단계 별
		draw_circle(Vector2(-4 + 8 * s - 4 * (tw["lv"] - 2), -15), 3, Color("f5d76e"), true, -1.0, true)
	draw_set_transform(Vector2.ZERO)
	if selected >= 0 and towers[selected] == tw:
		draw_arc(p, TOWERS[tw["type"]]["range"] * CELL, 0, TAU, 48, Color(1, 1, 1, 0.7), 2.0, true)


## 개미 탑: 벽 앞에 위로 쌓인 더미 + 높이 막대 (벽 높이 선)
func _draw_pile(c: int) -> void:
	var h := pile_w[c] + 2 * pile_s[c]
	var need := CLIMB_NEED[wall[c]]
	var k := clampf(float(h) / need, 0.0, 1.0)
	var base := _pile_pos(c) + Vector2(0, 6)
	var height := 4.0 + 26.0 * k * wall[c]
	var w := 10.0 + 10.0 * k
	var col := Color("5a3a28")
	draw_colored_polygon(PackedVector2Array([base + Vector2(-w, 0), base + Vector2(-w * 0.4, -height), base + Vector2(w * 0.4, -height), base + Vector2(w, 0)]), col)
	var prng := RandomNumberGenerator.new()
	prng.seed = c
	for i in mini(h, 30):
		var yy := prng.randf() * height
		var xx := prng.randf_range(-1.0, 1.0) * w * (1.0 - yy / height * 0.6)
		draw_circle(base + Vector2(xx + sin(clock * 8.0 + i) * 0.8, -yy), 1.6, Color("7a5238"))
	# 높이 막대
	var bar := Rect2(base + Vector2(w + 4, -36), Vector2(5, 36))
	draw_rect(bar, Color(0, 0, 0, 0.25))
	var bc := Color("6fbf5a") if k < 0.7 else Color("e05a4a")
	if bridged[c]:
		bc = Color("e05a4a") if int(clock * 8.0) % 2 == 0 else Color("ffffff")
	draw_rect(Rect2(bar.position + Vector2(0, bar.size.y * (1.0 - k)), Vector2(5, bar.size.y * k)), bc)
	draw_line(bar.position + Vector2(-2, 0), bar.position + Vector2(7, 0), Color("3a2a20"), 1.5)
	draw_string(font_b, bar.position + Vector2(9, 10), "%d/%d" % [h, need], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("3a2a20"))


func _draw_cursor() -> void:
	var mp := get_global_mouse_position()
	if tool == Tool.NONE or not _in_grid(mp):
		return
	var c := _cell_of(mp)
	var r := Rect2(ORIGIN + Vector2(c % GW, c / GW) * CELL, Vector2(CELL, CELL))
	var ok := _can_build(c)
	draw_rect(r, Color(0.3, 0.8, 0.3, 0.35) if ok else Color(0.9, 0.3, 0.3, 0.35))
	if tool == Tool.WATER or tool == Tool.SLING:
		var type := "water" if tool == Tool.WATER else "sling"
		draw_arc(r.get_center(), TOWERS[type]["range"] * CELL, 0, TAU, 48, Color(1, 1, 1, 0.6), 1.5, true)


func _draw_hud() -> void:
	hud.draw_rect(Rect2(0, 0, 1280, 36), Color(1, 1, 1, 0.8))
	var phase_txt := ""
	match phase:
		Phase.BUILD:
			phase_txt = "준비 (다음 웨이브까지 %d초, Space로 일찍)" % ceili(build_left) if wave > 0 else "준비 (Space로 시작)"
		Phase.WAVE:
			phase_txt = "개미 %d마리 + 남은 %d" % [n_ants + _pile_total(), to_spawn]
	var tool_names := ["없음 (클릭=타워 고르기)", "물총 20", "고무줄 새총 35", "조약돌 5", "장난감 블록 15"]
	var top := "웨이브 %d/%d   바구니 %d/%d   설탕 %d   타워 %d/%d   %s   도구: %s   %s" % [wave, WAVE_ANTS.size(), house_hp, HOUSE_HP, int(sugar), _tower_count(), tower_cap, phase_txt, tool_names[tool], "2배속" if speed == 2 else ""]
	hud.draw_string(font_b, Vector2(12, 24), top, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("4a3a32"))
	hud.draw_string(font_r, Vector2(1180, 24), "%d fps" % Engine.get_frames_per_second(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("6a5a50"))
	hud.draw_string(font_r, Vector2(12, 712), "1 물총 · 2 새총 · 3 조약돌(1단) · 4 블록(2단) · 왼쪽 클릭 짓기(벽은 끌기) · 오른쪽 클릭 치우기(70% 돌려받음) · U 2단계 · Space 웨이브 · F 2배속 · 휠 확대 · WASD 이동",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("3a3028"))
	if selected >= 0 and not towers[selected].get("dead", false):
		var tw := towers[selected]
		var info := "%s %d단계 · U로 올리기 (%d)" % [TOWERS[tw["type"]]["name"], tw["lv"], _upgrade_price(selected)] if tw["lv"] < 3 else "%s 3단계 (최대)" % TOWERS[tw["type"]]["name"]
		hud.draw_string(font_b, Vector2(12, 60), info, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("2a5a9a"))
	if message_t > 0.0:
		var a := minf(1.0, message_t)
		hud.draw_string_outline(font_b, Vector2(0, 92), message, HORIZONTAL_ALIGNMENT_CENTER, 1280, 22, 7, Color(1, 1, 1, a))
		hud.draw_string(font_b, Vector2(0, 92), message, HORIZONTAL_ALIGNMENT_CENTER, 1280, 22, Color(0.29, 0.23, 0.2, a))
	if phase == Phase.OVER or phase == Phase.WIN:
		hud.draw_string(font_r, Vector2(0, 130), "잡은 개미 %d마리 · 넘친 횟수 %d" % [kills, overflows], HORIZONTAL_ALIGNMENT_CENTER, 1280, 16, Color("4a3a32"))


# ───────────── 봇 ─────────────
## 사람과 같은 짓기 함수(_try_build, _upgrade)를 쓴다. 판정은 사람과 똑같다.

func _bot_tick() -> void:
	if phase == Phase.OVER or phase == Phase.WIN:
		return
	speed = 1
	if bot_mode == "box":
		_box_tick()
		return
	# 타워: 상한까지 길 옆 가장 좋은 자리에 (물총 2 : 새총 1)
	while _tower_count() < tower_cap:
		var type := "sling" if _tower_count() % 3 == 2 else "water"
		if sugar < TOWERS[type]["price"]:
			break
		var c := _bot_best_tower_cell(type)
		if c < 0:
			break
		tool = Tool.WATER if type == "water" else Tool.SLING
		var before := _tower_count()
		_try_build(c)
		tool = Tool.NONE
		if _tower_count() == before:
			break
	if _tower_count() >= tower_cap:
		if bot_mode == "maze" and phase == Phase.BUILD:
			_bot_build_walls()
		# 남는 설탕으로 가장 낮은 단계부터 업그레이드
		var low := -1
		for i in towers.size():
			if not towers[i].get("dead", false) and towers[i]["lv"] < 3 and (low < 0 or towers[i]["lv"] < towers[low]["lv"]):
				low = i
		if low >= 0 and sugar >= _upgrade_price(low):
			_upgrade(low)
	if phase == Phase.BUILD:
		_start_wave()


## 지금 개미가 갈 길(두 굴 모두) 칸 목록
func _bot_path_cells() -> Array[int]:
	var out: Array[int] = []
	for nest in NESTS:
		out.append_array(_trace_path(_idx(nest.x, nest.y)))
	return out


func _bot_best_tower_cell(type: String) -> int:
	var path := _bot_path_cells()
	var r: float = TOWERS[type]["range"] * CELL
	var best := -1
	var best_score := 0
	for c in GW * GH:
		if not _can_build(c):
			continue
		var p := _cell_center(c)
		var score := 0
		for pc in path:
			if _cell_center(pc).distance_to(p) <= r:
				score += 1
		if score > best_score:
			best_score = score
			best = c
	return best


## 길이 타워 사거리 안을 지나는 정도 (타워 피해량으로 가중)
func _bot_exposure() -> float:
	var total := 0.0
	for pc in _bot_path_cells():
		var p := _cell_center(pc)
		for tw in towers:
			if tw.get("dead", false):
				continue
			var spec: Dictionary = TOWERS[tw["type"]]
			if (tw["pos"] as Vector2).distance_to(p) <= spec["range"] * CELL:
				total += spec["dmg"] * UPGRADE_MUL[tw["lv"]] / spec["rate"]
	return total


## 남는 설탕의 절반까지 벽을 하나씩: 길이 타워 사거리 안을 가장 오래 지나게 되는 칸. 개미가 벽을 넘게 되는 칸은 고르지 않는다
func _bot_build_walls() -> void:
	var budget := sugar * 0.5
	var guard := 0
	while budget >= WALL_PRICE[1] and guard < 40:
		guard += 1
		var base_exp := _bot_exposure()
		var path := _bot_path_cells()
		var cand := {}
		for pc in path:
			var x := pc % GW
			var y := pc / GW
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var nx := x + dx
					var ny := y + dy
					if nx >= 0 and ny >= 0 and nx < GW and ny < GH and _can_build(_idx(nx, ny)):
						cand[_idx(nx, ny)] = true
		var best := -1
		var best_exp := base_exp * 1.01
		for c in cand:
			wall[c] = 1
			_compute_flow()
			var climbs := false
			for pc in _bot_path_cells():
				if wall[pc] > 0:
					climbs = true
					break
			if not climbs:
				var e := _bot_exposure()
				if e > best_exp:
					best_exp = e
					best = c
			wall[c] = 0
		_compute_flow()
		if best < 0:
			break
		tool = Tool.STONE
		_try_build(best)
		tool = Tool.NONE
		budget -= WALL_PRICE[1]


func _bot_finish() -> void:
	if bot_mode == "":
		return
	var walls := 0
	for c in GW * GH:
		if wall[c] > 0:
			walls += 1
	var lv := []
	for tw in towers:
		if not tw.get("dead", false):
			lv.append(tw["lv"])
	print("RESULT bot=%s seed=%d win=%s wave=%d house=%s towers=%s walls=%d overflows=%d kills=%d" % [
			bot_mode, rng.seed, str(phase == Phase.WIN), wave, str(house_log), str(lv), walls, overflows, kills])
	get_tree().quit()


# ───────────── 킬박스 봇 (--bot=box) ─────────────
## 계획: x = BOX_X 세로줄 전체를 조약돌로 막으면 개미가 넘을 칸(탑 자리)이 정해진다.
## 그 자리 둘레에 새총부터 타워를 모으고, 설탕이 생기는 대로 벽을 이어 쌓은 뒤 업그레이드한다.
const BOX_X := 44
var box_targets: Array[int] = [] # 탑이 생길 벽 칸
var box_walls: Array[int] = [] # 쌓을 순서
var box_spots: Array[int] = [] # 타워 자리 (가까운 순)


func _box_plan() -> void:
	for y in GH:
		wall[_idx(BOX_X, y)] = 1
	_compute_flow()
	for pc in _bot_path_cells():
		if wall[pc] > 0 and not box_targets.has(pc):
			box_targets.append(pc)
	for y in GH:
		wall[_idx(BOX_X, y)] = 0
	_compute_flow()
	# 벽은 탑 자리에서 먼 칸부터 (탑 자리는 마지막에: 그 전까지는 그 틈으로 몰린다)
	for y in GH:
		box_walls.append(_idx(BOX_X, y))
	box_walls.sort_custom(func(a: int, b: int) -> bool: return _box_target_dist(a) > _box_target_dist(b))
	# 타워 자리: 탑 자리 앞(왼쪽) 둘레, 가까운 순. 벽 줄과 지금 길 위 칸은 뺀다
	var path := _bot_path_cells()
	var cand: Array[int] = []
	for y in GH:
		for x in range(BOX_X - 6, BOX_X + 3):
			var c := _idx(x, y)
			if x == BOX_X or path.has(c) or not _can_build(c):
				continue
			if _box_target_dist(c) <= 4.5 * CELL:
				cand.append(c)
	cand.sort_custom(func(a: int, b: int) -> bool: return _box_target_dist(a) < _box_target_dist(b))
	box_spots = cand


func _box_target_dist(c: int) -> float:
	var best := INF_COST
	for t in box_targets:
		best = minf(best, _cell_center(t).distance_to(_cell_center(c)))
	return best


func _box_tick() -> void:
	if box_spots.is_empty() and box_targets.is_empty():
		_box_plan()
	# 타워: 새총 2개 먼저, 그다음 물총·새총 번갈아
	while _tower_count() < tower_cap and not box_spots.is_empty():
		var n := _tower_count()
		var type := "sling" if n < 2 or n % 2 == 1 else "water"
		if sugar < TOWERS[type]["price"]:
			break
		var c: int = box_spots.pop_front()
		if not _can_build(c):
			continue
		tool = Tool.WATER if type == "water" else Tool.SLING
		_try_build(c)
		tool = Tool.NONE
	# 벽: 다 쌓을 때까지
	while not box_walls.is_empty() and sugar >= WALL_PRICE[1]:
		var w: int = box_walls[0]
		if not _can_build(w):
			box_walls.pop_front()
			continue
		tool = Tool.STONE
		_try_build(w)
		tool = Tool.NONE
		box_walls.pop_front()
	# 업그레이드: 벽을 다 쌓은 뒤, 새총 먼저 낮은 단계부터
	if box_walls.is_empty():
		var low := -1
		for i in towers.size():
			var tw := towers[i]
			if tw.get("dead", false) or tw["lv"] >= 3:
				continue
			if low < 0 or tw["lv"] < towers[low]["lv"] or (tw["lv"] == towers[low]["lv"] and tw["type"] == "sling" and towers[low]["type"] != "sling"):
				low = i
		if low >= 0 and sugar >= _upgrade_price(low):
			_upgrade(low)
	if phase == Phase.BUILD:
		_start_wave()
