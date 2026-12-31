extends RefCounted
## DSH4 Phase 1 模拟战斗（仅用于独立测试探索流程；**不是** DSH1 战斗内核，不参与正式结算）。
## 固定随机种子，确定性输出；输入 BattleRequest，输出契约合法的 BattleResult。
## 标记：SIMULATION = true。

const Contracts = preload("res://core/contracts/contracts.gd")
const SIMULATION := true

static func _friendly_power(units: Array) -> float:
	var total := 0.0
	for u in units:
		if not u is Dictionary:
			continue
		var stats: Dictionary = u.get("stats", {}) if u.get("stats") is Dictionary else {}
		var hp := float(stats.get("hp", 20))
		var attack := float(stats.get("attack", 4))
		var skills_bonus := 1.0 + 0.08 * float((u.get("skills", []) as Array).size())
		total += hp * maxf(attack, 1.0) * skills_bonus
	return total

static func _enemy_power(units: Array) -> float:
	var total := 0.0
	for u in units:
		if not u is Dictionary:
			continue
		var stats: Dictionary = u.get("stats", {}) if u.get("stats") is Dictionary else {}
		var hp := float(stats.get("hp", 20))
		var attack := float(stats.get("attack", 4))
		var count := float(maxi(1, int(u.get("count", 1))))
		total += hp * maxf(attack, 1.0) * count
	return total

static func _all_soldier_ids(units: Array) -> Array:
	var ids: Array = []
	for u in units:
		if u is Dictionary and u.get("soldier_ids") is Array:
			for sid in u["soldier_ids"]:
				if not ids.has(sid):
					ids.append(sid)
	return ids

## 按战力 + 种子变差决定胜负与伤亡。options: {"force_result": "win"/"lose", "dead_ratio": float, "injured_ratio": float}
static func simulate(request: Dictionary, options: Dictionary = {}) -> Dictionary:
	var friendly: Array = request.get("friendly_units", []) if request.get("friendly_units") is Array else []
	var enemy: Array = request.get("enemy_units", []) if request.get("enemy_units") is Array else []
	var fp := _friendly_power(friendly)
	var ep := _enemy_power(enemy)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(request.get("random_seed", 1))
	var variance := rng.randf_range(0.9, 1.1)
	var won := fp * variance >= ep
	if str(options.get("force_result", "")) == "win":
		won = true
	elif str(options.get("force_result", "")) == "lose":
		won = false

	var soldier_ids := _all_soldier_ids(friendly)
	var dead: Array = []
	var injured: Array = []
	if not soldier_ids.is_empty():
		var n := soldier_ids.size()
		var dead_ratio := float(options.get("dead_ratio", 0.08 if won else 0.45))
		var injured_ratio := float(options.get("injured_ratio", 0.12 if won else 0.2))
		var dead_count := clampi(int(floor(float(n) * dead_ratio)), 0, n)
		var injured_count := clampi(int(ceil(float(n) * injured_ratio)), 0, n - dead_count)
		# 确定性抽取：按种子打乱后取前 k 个
		var order: Array = soldier_ids.duplicate()
		var srng := RandomNumberGenerator.new()
		srng.seed = int(request.get("random_seed", 1)) * 31 + 7
		for i in range(order.size() - 1, 0, -1):
			var j := srng.randi_range(0, i)
			var tmp: Variant = order[i]
			order[i] = order[j]
			order[j] = tmp
		for i in dead_count:
			dead.append(order[i])
		for i in injured_count:
			injured.append(order[dead_count + i])
	return {
		"battle_id": str(request.get("battle_id", "battle_mock")),
		"result": "win" if won else "lose",
		"duration": 8 + int(absf(fp - ep) / 37.0),
		"surviving_units": [],
		"dead_soldier_ids": dead,
		"injured_soldier_ids": injured,
		"defeated_enemies": [],
		"triggered_effects": [],
		"event_log": ["simulation"],
		"talent_status": {},
		"remaining_health": {},
		"damage_statistics": {"simulation": true},
		"reward_facts": {},
	}

## 测试用：直接构造一个契约合法的结果。
static func make_result(request: Dictionary, won: bool, dead: Array = [], injured: Array = []) -> Dictionary:
	return {
		"battle_id": str(request.get("battle_id", "battle_mock")),
		"result": "win" if won else "lose",
		"duration": 6,
		"surviving_units": [],
		"dead_soldier_ids": dead.duplicate(),
		"injured_soldier_ids": injured.duplicate(),
		"defeated_enemies": [],
		"triggered_effects": [],
		"event_log": [],
		"talent_status": {},
		"remaining_health": {},
		"damage_statistics": {},
		"reward_facts": {},
	}
