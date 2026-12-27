extends RefCounted
## 远征结算（DSH6）：把远征状态转换为 ExpeditionResult，并幂等地写回王国状态。
## 结算只发生一次：state.settlements[settlement_id] 存在即拒绝再次发放。
## 战斗结果（BattleResult）只提供事实；资源入账、人口状态、经验发放统一在这里处理。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const RewardGenerator = preload("res://core/rewards/reward_generator.gd")

const ENDED_STATUSES := ["cleared", "ended", "retreated", "defeated", "wiped"]

static func result_kind_for_status(status: String) -> String:
	return status if ENDED_STATUSES.has(status) else ""

static func carry_ratio(kind: String) -> float:
	var cfg: Dictionary = Data.settlement_config()
	return float((cfg.get("carry_ratios", {}) as Dictionary).get(kind, 0.0))

## 依据当前远征状态生成 ExpeditionResult（纯构造，不修改 state；可重复调用，结果一致）。
static func build_result(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		return {}
	var kind := result_kind_for_status(str(exp.get("run_status", "")))
	if kind.is_empty():
		return {}
	var cfg: Dictionary = Data.settlement_config()
	var exp_cfg: Dictionary = cfg.get("experience", {})
	var control := str(exp.get("control_mode", "manual"))
	var agg: Dictionary = RewardGenerator.aggregate(exp.get("pending_rewards", []), carry_ratio(kind))
	var soldier_ratio := float(exp_cfg.get("manual_ratio", 1.0)) if control == "manual" else float(exp_cfg.get("auto_ratio", 0.5))
	var barracks_ratio := float(exp_cfg.get("barracks_ratio", 1.0)) if control == "manual" else float(exp_cfg.get("auto_barracks_experience_ratio", 0.0))
	var soldier_experience: Dictionary = {}
	var raw_soldier: Dictionary = exp.get("raw_soldier_experience", {})
	for sid in raw_soldier:
		var amount := int(floor(float(raw_soldier[sid]) * soldier_ratio))
		if amount > 0:
			soldier_experience[str(sid)] = amount
	var barracks_experience := int(floor(float(exp.get("raw_barracks_experience", 0)) * barracks_ratio))
	var started: Array = exp.get("started_soldier_ids", [])
	var dead: Array = exp.get("dead_soldier_ids", [])
	var injured: Array = exp.get("injured_soldier_ids", [])
	var surviving: Array = []
	for sid in started:
		if not dead.has(sid):
			surviving.append(sid)
	var consumed: Dictionary = {}
	var initial_supplies: Dictionary = exp.get("initial_supplies", {})
	var remaining: Dictionary = exp.get("remaining_supplies", {})
	for key in initial_supplies:
		var used := int(initial_supplies[key]) - int(remaining.get(key, 0))
		if used > 0:
			consumed[key] = used
	var earned_equipment: Array = agg.equipment.duplicate()
	for acc in agg.accessories:
		for i in range(int(agg.accessories[acc])):
			earned_equipment.append(acc)
	var records: Array = []
	for record in exp.get("battle_history", []):
		if record is Dictionary:
			records.append(str(record.get("summary", "")))
	var result := {
		"expedition_id": str(exp.get("expedition_id", "")),
		"result": kind,
		"start_stage": int(exp.get("start_stage", 1)),
		"end_stage": int(exp.get("current_stage", 1)),
		"highest_stage": int(exp.get("highest_stage", 1)),
		"checkpoint_progress": {"dungeon_id": str(exp.get("dungeon_id", "")),
			"last_checkpoint": str(exp.get("last_checkpoint", "")),
			"checkpoints_unlocked": (exp.get("checkpoints_unlocked", []) as Array).duplicate(),
			"highest_stage": int(exp.get("highest_stage", 1))},
		"surviving_soldier_ids": surviving,
		"dead_soldier_ids": dead.duplicate(),
		"injured_soldier_ids": injured.duplicate(),
		"consumed_resources": consumed,
		"remaining_supplies": remaining.duplicate(),
		"earned_resources": agg.resources,
		"earned_materials": agg.materials,
		"earned_fragments": agg.fragments,
		"earned_equipment": earned_equipment,
		"soldier_experience": soldier_experience,
		"barracks_experience": barracks_experience,
		"permanent_rewards": (exp.get("permanent_rewards", []) as Array).duplicate(),
		"threat_changes": (exp.get("threat_changes", {}) as Dictionary).duplicate(),
		"elapsed_time": exp.get("battle_history", []).size(),
		"history_records": records,
		"settlement_id": "settle_" + str(exp.get("expedition_id", ""))
	}
	return result

## 应用结算：只发一次；重复调用返回 already_applied=true 且不修改状态。
static func apply_result(state: Dictionary, result: Dictionary) -> Dictionary:
	var check := Contracts.validate_expedition_result(result)
	if not check.ok:
		return {"ok": false, "already_applied": false, "message": "结算数据非法：" + Contracts.summary(check)}
	var settlement_id := str(result.get("settlement_id", ""))
	if not state.get("settlements", {}) is Dictionary:
		state["settlements"] = {}
	if state.settlements.has(settlement_id):
		return {"ok": true, "already_applied": true, "message": "该结算已入账，不重复发放。"}
	var soldiers: Dictionary = state.get("soldiers", {})
	for sid in result.dead_soldier_ids:
		if not soldiers.has(sid):
			return {"ok": false, "already_applied": false, "message": "结算引用了不存在的士兵：" + str(sid)}
	for sid in result.injured_soldier_ids:
		if not soldiers.has(sid):
			return {"ok": false, "already_applied": false, "message": "结算引用了不存在的士兵：" + str(sid)}
	for sid in result.soldier_experience:
		if not soldiers.has(sid):
			return {"ok": false, "already_applied": false, "message": "结算引用了不存在的士兵：" + str(sid)}
	var warehouse: Dictionary = state.warehouse
	for key in result.earned_resources:
		warehouse.resources[key] = int(warehouse.resources.get(key, 0)) + int(result.earned_resources[key])
	for key in result.earned_materials:
		warehouse.materials[key] = int(warehouse.materials.get(key, 0)) + int(result.earned_materials[key])
	for key in result.earned_fragments:
		warehouse.fragments[key] = int(warehouse.fragments.get(key, 0)) + int(result.earned_fragments[key])
	var item_defs: Dictionary = Data.items()
	for item_id in result.earned_equipment:
		var defn: Dictionary = item_defs.get(item_id, {})
		if str(defn.get("kind", "")) == "accessory":
			warehouse.accessories[item_id] = int(warehouse.accessories.get(item_id, 0)) + 1
		else:
			warehouse.equipment[item_id] = int(warehouse.equipment.get(item_id, 0)) + 1
	# 未消耗的补给退回仓库
	for key in result.remaining_supplies:
		var amount := int(result.remaining_supplies[key])
		if amount <= 0:
			continue
		if warehouse.resources.has(key):
			warehouse.resources[key] = int(warehouse.resources[key]) + amount
		elif warehouse.materials.has(key):
			warehouse.materials[key] = int(warehouse.materials[key]) + amount
		else:
			warehouse.resources[key] = int(warehouse.resources.get(key, 0)) + amount
	var exp_cfg: Dictionary = Data.settlement_config().get("experience", {})
	var step := maxi(1, int(exp_cfg.get("level_experience_step", 100)))
	for sid in result.soldier_experience:
		var soldier: Dictionary = soldiers[sid]
		var gain := int(result.soldier_experience[sid])
		soldier.experience = int(soldier.experience) + gain
		soldier.lifetime_experience = int(soldier.lifetime_experience) + gain
		soldier.level = maxi(int(soldier.level), 1 + int(soldier.experience) / step)
	for sid in result.dead_soldier_ids:
		soldiers[sid].is_alive = false
		soldiers[sid].health_status = "dead"
	for sid in result.injured_soldier_ids:
		if bool(soldiers[sid].is_alive):
			soldiers[sid].health_status = "injured"
	state.barracks.experience = int(state.barracks.experience) + int(result.barracks_experience)
	var permanent: Dictionary = state.get("permanent", {"rewards": []})
	for reward in result.permanent_rewards:
		if not permanent.rewards.has(reward):
			permanent.rewards.append(reward)
	state["permanent"] = permanent
	# 地下城进度与哨站（只保留已解锁的进度，不回退人口和资源）
	var exp: Dictionary = state.get("expedition", {})
	if not exp.is_empty():
		var dungeon_id := str(exp.get("dungeon_id", ""))
		var progress: Dictionary = state.get("dungeon_progress", {})
		var entry: Dictionary = progress.get(dungeon_id, {"cleared_stages": [], "checkpoints": [], "highest_cleared": 0})
		for stage_id in exp.get("cleared_stage_ids", []):
			if not (entry.cleared_stages as Array).has(stage_id):
				entry.cleared_stages.append(stage_id)
		for cp in exp.get("checkpoints_unlocked", []):
			if not (entry.checkpoints as Array).has(cp):
				entry.checkpoints.append(cp)
		entry.highest_cleared = maxi(int(entry.get("highest_cleared", 0)), int(result.highest_stage))
		progress[dungeon_id] = entry
		state["dungeon_progress"] = progress
		exp["temporary_modifiers"] = []
		exp["pending_rewards"] = []
		exp["pending_choices"] = []
		exp["run_status"] = "settled"
		exp["result"] = result
		state["expedition"] = exp
	state.settlements[settlement_id] = {"applied": true, "expedition_id": str(result.expedition_id),
		"result": str(result.result), "settlement_id": settlement_id, "earned_resources": result.earned_resources}
	var history: Array = state.get("history", [])
	history.append({"expedition_id": str(result.expedition_id), "settlement_id": settlement_id,
		"result": str(result.result), "start_stage": int(result.start_stage), "end_stage": int(result.end_stage),
		"summary": "；".join(result.history_records)})
	state["history"] = history
	return {"ok": true, "already_applied": false, "message": "结算已入账，重复提交不会重复发放。"}
