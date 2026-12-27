extends RefCounted
## 临时模拟战斗适配器（DSH6 占位，PROVISIONAL = true）。
## 正式自走棋战斗内核由 DSH1 的 core/combat/ 提供；在其交付前，用可复现的简化模型跑通“远征→战斗→结果”流程。
## 输入遵循 BattleRequest 契约，输出遵循 BattleResult 契约；同请求同种子结果完全一致。
## 不是正式战斗规则：不实现移动、射程、技能、状态、悖论效果等。
const Contracts = preload("res://core/contracts/contracts.gd")
const PROVISIONAL := true

static func simulate(request: Dictionary) -> Dictionary:
	var check := Contracts.validate_battle_request(request)
	if not check.ok:
		return {}
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(request.get("battle_id", "")) + "|" + str(int(request.get("random_seed", 0))))
	var friendly: Array = request.get("friendly_units", [])
	var enemies: Array = request.get("enemy_units", [])
	var f_power := 0.0
	var total_soldiers := 0
	var soldier_pool: Array = []
	for unit in friendly:
		var stats: Dictionary = unit.get("stats", {})
		var count := int(unit.get("count", 0))
		total_soldiers += count
		f_power += float(count) * (float(stats.get("attack", 1.0)) + float(stats.get("defense", 0.0)) * 0.6 + float(stats.get("hp", stats.get("max_hp", 10))) * 0.08)
		for sid in unit.get("soldier_ids", []):
			if not soldier_pool.has(sid):
				soldier_pool.append(sid)
	var e_power := 0.0
	for enemy in enemies:
		var st: Dictionary = enemy.get("stats", {})
		var n := int(enemy.get("count", 0))
		e_power += float(n) * (float(st.get("hp", 10)) * 0.12 + float(st.get("attack", 1)) + float(st.get("defense", 0)) * 0.5)
	var win: bool = f_power > 0.0 and f_power >= e_power
	var ratio: float = e_power / maxf(f_power, 0.001)
	var dead_rate := 0.0
	var injured_rate := 0.0
	if win:
		dead_rate = clampf(0.03 + 0.10 * ratio, 0.0, 0.45)
		injured_rate = clampf(0.05 + 0.08 * ratio, 0.0, 0.4)
	else:
		dead_rate = clampf(0.30 + 0.12 * minf(ratio, 2.0), 0.0, 0.75)
		injured_rate = 0.12
	var pool: Array = soldier_pool.duplicate()
	for i in range(pool.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = pool[i]
		pool[i] = pool[j]
		pool[j] = tmp
	var dead_total := int(floor(float(total_soldiers) * dead_rate + 0.5))
	if not win and dead_total < 1 and total_soldiers > 0:
		dead_total = 1
	dead_total = clampi(dead_total, 0, total_soldiers)
	var injured_total := int(floor(float(total_soldiers) * injured_rate + 0.5))
	injured_total = clampi(injured_total, 0, total_soldiers - dead_total)
	var dead_ids: Array = pool.slice(0, dead_total)
	var injured_ids: Array = pool.slice(dead_total, dead_total + injured_total)
	var surviving_units: Array = []
	for unit in friendly:
		var unit_dead := 0
		var unit_injured := 0
		for sid in unit.get("soldier_ids", []):
			if dead_ids.has(sid):
				unit_dead += 1
			elif injured_ids.has(sid):
				unit_injured += 1
		surviving_units.append({"unit_id": str(unit.get("unit_id", "")), "squad_id": str(unit.get("squad_id", unit.get("unit_id", ""))),
			"alive_count": int(unit.get("count", 0)) - unit_dead, "injured_count": unit_injured, "dead_count": unit_dead})
	var defeated: Array = []
	if win:
		for enemy in enemies:
			defeated.append({"unit_id": str(enemy.get("unit_id", "")), "count": int(enemy.get("count", 0))})
	var duration := rng.randi_range(6, 20)
	var log_lines: Array = []
	log_lines.append("[模拟战斗] 友军战力 %.1f vs 敌方战力 %.1f" % [f_power, e_power])
	log_lines.append("结果：%s，历时 %d 回合。" % ["胜利" if win else "失败", duration])
	log_lines.append("阵亡 %d 人，负伤 %d 人，存活 %d 人。" % [dead_total, injured_total, total_soldiers - dead_total])
	return {"battle_id": str(request.get("battle_id", "")), "result": "win" if win else "lose",
		"duration": duration, "surviving_units": surviving_units,
		"dead_soldier_ids": dead_ids, "injured_soldier_ids": injured_ids,
		"talent_status": {}, "remaining_health": {},
		"damage_statistics": {"dealt": int(round(f_power)), "taken": int(round(e_power))},
		"defeated_enemies": defeated, "triggered_effects": [], "event_log": log_lines,
		"reward_facts": {"stage_cleared": win, "first_clear_candidate": win,
			"defeated_enemy_ids": defeated.map(func(d): return str(d.get("unit_id", "")))},
		"provisional": true}
