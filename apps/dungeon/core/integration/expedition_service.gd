extends RefCounted
## 远征服务（DSH6）：请求校验 → 开始 → 逐关战斗（临时模拟适配器）→ 撤退/失败/通关 → 结算。
## 所有状态都在 GameState 字典里，函数只改传入的 state / 返回结果，不依赖 UI。
## 战斗部分现在调用 core/integration/sim_battle.gd（PROVISIONAL 临时模拟），
## 待 DSH1 的 core/combat 交付后，只需替换 _battle_request 的调用对象（保持 BattleRequest/BattleResult 契约）。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const SimBattle = preload("res://core/integration/sim_battle.gd")
const Battle = preload("res://core/combat/battle_runner.gd")
const RewardGenerator = preload("res://core/rewards/reward_generator.gd")
const Settlement = preload("res://core/rewards/settlement.gd")

const ACTIVE_STATUSES := ["in_progress", "in_battle", "paused", "awaiting_choice"]
const ENDED_STATUSES := ["cleared", "ended", "retreated", "defeated", "wiped"]

static func has_active_expedition(state: Dictionary) -> bool:
	var exp: Dictionary = state.get("expedition", {})
	return not exp.is_empty() and ACTIVE_STATUSES.has(str(exp.get("run_status", "")))

static func validate_request(state: Dictionary, request: Dictionary) -> Dictionary:
	var check := Contracts.validate_expedition_request(request)
	if not bool(check.get("ok", false)):
		return check
	var roster := Contracts.validate_request_against_roster(request, state.get("soldiers", {}), Data.profession_ids())
	if not bool(roster.get("ok", false)):
		return roster
	var wh: Dictionary = state.get("warehouse", {})
	for key in request.get("supplies", {}):
		var amount := int(request.supplies[key])
		var have := int((wh.get("resources", {}) as Dictionary).get(key, (wh.get("materials", {}) as Dictionary).get(key, 0)))
		if amount > have:
			return {"ok": false, "errors": ["补给不足：%s 需要 %d，仓库只有 %d" % [str(key), amount, have]]}
	var dungeon := Data.dungeon(str(request.get("dungeon_id", "")))
	if dungeon.is_empty():
		return {"ok": false, "errors": ["未知地下城：" + str(request.get("dungeon_id", ""))]}
	var stages: Array = dungeon.get("stages", [])
	if str(request.get("mode", "")) == "dungeon" and int(request.get("start_stage", 1)) > stages.size():
		return {"ok": false, "errors": ["start_stage 超出地下城关卡数 %d" % stages.size()]}
	if has_active_expedition(state):
		return {"ok": false, "errors": ["已有远征进行中，请先继续或结算。"]}
	return {"ok": true, "errors": []}

static func start(state: Dictionary, request: Dictionary) -> Dictionary:
	var check := validate_request(state, request)
	if not bool(check.get("ok", false)):
		return {"ok": false, "message": "远征请求无效：" + Contracts.summary(check)}
	var wh: Dictionary = state.warehouse
	for key in request.supplies:
		var amount := int(request.supplies[key])
		if (wh.resources as Dictionary).has(key):
			wh.resources[key] = int(wh.resources[key]) - amount
		else:
			wh.materials[key] = int(wh.materials.get(key, 0)) - amount
	var started: Array = []
	for squad in request.party:
		for sid in squad.soldier_ids:
			if not started.has(sid):
				started.append(sid)
	var exp := {
		"expedition_id": str(request.expedition_id), "dungeon_id": str(request.dungeon_id),
		"mode": str(request.mode), "control_mode": str(request.control_mode),
		"start_stage": int(request.start_stage), "current_stage": int(request.start_stage),
		"highest_stage": int(request.start_stage), "last_checkpoint": str(request.start_checkpoint_id),
		"current_party": (request.party as Array).duplicate(true),
		"remaining_supplies": (request.supplies as Dictionary).duplicate(true),
		"initial_supplies": (request.supplies as Dictionary).duplicate(true),
		"temporary_modifiers": [], "pending_rewards": [], "carried_items": {}, "consumed_items": {},
		"encounter_history": [], "battle_history": [], "pending_choices": [],
		"random_state": {"seed": int(request.random_seed), "step": 0},
		"run_status": "in_progress",
		"started_soldier_ids": started, "dead_soldier_ids": [], "injured_soldier_ids": [],
		"raw_soldier_experience": {}, "raw_barracks_experience": 0,
		"cleared_stage_ids": [], "first_clear_stage_ids": [], "checkpoints_unlocked": [],
		"permanent_rewards": [], "threat_changes": {}, "talents": (request.talents as Array).duplicate()
	}
	state["expedition"] = exp
	if not state.get("counters") is Dictionary:
		state["counters"] = {"expedition_seq": 0}
	state.counters["expedition_seq"] = int(state.counters.get("expedition_seq", 0)) + 1
	var control_label := "自动" if str(request.control_mode) == "auto" else "手动"
	return {"ok": true, "message": "远征开始：%s（%s，起点第 %d 关）" % [str(exp.dungeon_id), control_label, int(exp.start_stage)]}

static func stage_for(exp: Dictionary, stage_number: int) -> Dictionary:
	var dungeon := Data.dungeon(str(exp.get("dungeon_id", "")))
	if dungeon.is_empty():
		return {}
	var stages: Array = dungeon.get("stages", [])
	if stages.is_empty():
		return {}
	if stage_number <= stages.size():
		return stages[stage_number - 1]
	# 无限模式：循环最后一段，按深度缩放（临时样例）
	var base: Dictionary = (stages[stages.size() - 1] as Dictionary).duplicate(true)
	var depth := stage_number - stages.size() + 1
	base["stage_id"] = "stage_infinite_%03d" % stage_number
	base["name"] = "无限深度 %d（临时样例）" % stage_number
	base["kind"] = "normal"
	base["checkpoint"] = false
	base.erase("first_clear_rewards")
	var scale: Dictionary = dungeon.get("infinite", {}).get("enemy_scaling", {})
	for unit in base.get("enemy_units", []):
		var stats: Dictionary = unit.get("stats", {})
		stats["hp"] = int(round(float(stats.get("hp", 10)) * (1.0 + float(scale.get("hp", 0.08)) * depth)))
		stats["attack"] = int(round(float(stats.get("attack", 1)) * (1.0 + float(scale.get("attack", 0.05)) * depth)))
		unit["stats"] = stats
	base["reward_table"] = "tbl_forest_normal"
	return base

static func _battle_request(state: Dictionary, exp: Dictionary, stage: Dictionary) -> Dictionary:
	var units := Data.units()
	var friendly: Array = []
	for squad in exp.current_party:
		if int(squad.alive_count) <= 0:
			continue
		var defn: Dictionary = units.get(str(squad.profession_id), {})
		var alive_ids: Array = []
		var total_level := 0
		for sid in squad.soldier_ids:
			if not exp.dead_soldier_ids.has(sid):
				alive_ids.append(sid)
				total_level += int(state.soldiers.get(sid, {}).get("level", 1))
		if alive_ids.is_empty():
			continue
		var avg_level := float(total_level) / float(alive_ids.size())
		var scale: float = 1.0 + 0.10 * (avg_level - 1.0)
		# DSH1 战斗内核约定（core/combat/README.md）：单位级 HP = 整支小队血量总和；attack 为小队每次攻击伤害。
		# 职业表的 max_hp/attack 是单兵值：HP 乘 alive 人数（再乘等级成长），attack 仍按单兵值传入（DSH1 一次普攻一支部队）。
		var squad_hp := int(round(float(defn.get("max_hp", 30)) * float(alive_ids.size()) * scale))
		friendly.append({"unit_id": str(squad.squad_id), "squad_id": str(squad.squad_id), "profession_id": str(squad.profession_id),
			"count": alive_ids.size(), "soldier_ids": alive_ids,
			"stats": {"hp": squad_hp, "attack": int(round(float(defn.get("attack", 5)) * scale)),
				"defense": int(defn.get("defense", 1)), "speed": int(defn.get("speed", 4)), "attack_range": int(defn.get("attack_range", 1))}})
	if friendly.is_empty():
		return {}
	var positions := {}
	for squad in exp.current_party:
		positions[str(squad.squad_id)] = int(squad.formation_position)
	return {"battle_id": "battle_%s_s%02d" % [str(exp.expedition_id), int(exp.current_stage)],
		"expedition_id": str(exp.expedition_id), "stage_id": str(stage.stage_id),
		"friendly_units": friendly, "enemy_units": (stage.get("enemy_units", []) as Array).duplicate(true),
		"formation": {"positions": positions},
		"battlefield_config": {"width": 8, "height": 4},
		"active_modifiers": (exp.get("temporary_modifiers", []) as Array).duplicate(true),
		"random_seed": int(exp.random_state.seed) + int(exp.current_stage) * 7919}

static func _battle_summary(result: Dictionary) -> String:
	return "%s；阵亡 %d 人，负伤 %d 人。" % ["胜利" if str(result.get("result", "")) == "win" else "失败",
		(result.get("dead_soldier_ids", []) as Array).size(), (result.get("injured_soldier_ids", []) as Array).size()]

## 进行当前关卡的战斗并立即应用战果（伤亡、奖励、经验原始值、进度）。
static func run_stage(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		return {"ok": false, "message": "当前没有远征。"}
	if str(exp.get("run_status", "")) != "in_progress":
		return {"ok": false, "message": "当前状态不能进行下一关（%s）。" % str(exp.get("run_status", ""))}
	var stage := stage_for(exp, int(exp.current_stage))
	if stage.is_empty():
		return {"ok": false, "message": "关卡数据缺失。"}
	for key in stage.get("supply_cost", {}):
		var need := int(stage.supply_cost[key])
		var have := int(exp.remaining_supplies.get(key, 0))
		if have < need:
			exp["run_status"] = "defeated"
			exp.battle_history.append({"battle_id": "supply_shortage", "stage_id": str(stage.stage_id), "result": "lose",
				"duration": 0, "dead_count": 0, "injured_count": 0, "summary": "补给不足，远征中断。"})
			return {"ok": false, "message": "补给不足，远征失败；可以结算。"}
		exp.remaining_supplies[key] = have - need
	var battle := _battle_request(state, exp, stage)
	if battle.is_empty():
		return {"ok": false, "message": "没有可出战的存活小队。"}
	var result: Dictionary = Battle.simulate_battle(battle)
	if result.is_empty():
		return {"ok": false, "message": "战斗模拟失败（请求非法）。"}
	var result_check := Contracts.validate_battle_result(result)
	if not bool(result_check.get("ok", false)):
		return {"ok": false, "message": "战斗结果不符合契约：" + Contracts.summary(result_check)}
	var dead: Array = result.dead_soldier_ids
	var injured: Array = result.injured_soldier_ids
	for sid in dead:
		if not exp.dead_soldier_ids.has(sid):
			exp.dead_soldier_ids.append(sid)
		# 之前负伤、这一战阵亡的士兵：从负伤名单移除（负伤与阵亡互斥，不留重复计数）
		if exp.injured_soldier_ids.has(sid):
			exp.injured_soldier_ids.erase(sid)
		if state.soldiers.has(sid):
			state.soldiers[sid].is_alive = false
			state.soldiers[sid].health_status = "dead"
	for sid in injured:
		if not exp.dead_soldier_ids.has(sid) and not exp.injured_soldier_ids.has(sid):
			exp.injured_soldier_ids.append(sid)
		if state.soldiers.has(sid) and bool(state.soldiers[sid].is_alive):
			state.soldiers[sid].health_status = "injured"
	for squad in exp.current_party:
		var sq_dead := 0
		var sq_injured := 0
		for sid in squad.soldier_ids:
			if exp.dead_soldier_ids.has(sid):
				sq_dead += 1
			elif exp.injured_soldier_ids.has(sid):
				sq_injured += 1
		squad.dead_count = sq_dead
		squad.injured_count = sq_injured
		squad.alive_count = (squad.soldier_ids as Array).size() - sq_dead
	var won := str(result.result) == "win"
	var exp_cfg: Dictionary = Data.settlement_config().get("experience", {})
	var survivors: Array = []
	for sid in exp.started_soldier_ids:
		if not exp.dead_soldier_ids.has(sid):
			survivors.append(sid)
	if won:
		var gain := int(exp_cfg.get("win_per_battle", 10))
		for sid in survivors:
			exp.raw_soldier_experience[sid] = int(exp.raw_soldier_experience.get(sid, 0)) + gain
		exp.raw_barracks_experience = int(exp.raw_barracks_experience) + int(exp_cfg.get("barracks_win_per_battle", 2))
	else:
		var gain_loss := int(exp_cfg.get("loss_per_battle", 3))
		for sid in survivors:
			exp.raw_soldier_experience[sid] = int(exp.raw_soldier_experience.get(sid, 0)) + gain_loss
	exp.battle_history.append({"battle_id": str(result.battle_id), "stage_id": str(stage.stage_id), "result": str(result.result),
		"duration": int(result.duration), "dead_count": dead.size(), "injured_count": injured.size(),
		"summary": "%s：%s；阵亡 %d，负伤 %d" % [str(stage.get("name", stage.stage_id)), "胜利" if won else "失败", dead.size(), injured.size()]})
	exp.random_state["step"] = int(exp.random_state.get("step", 0)) + 1
	if won:
		var cfg: Dictionary = Data.settlement_config()
		var control := str(exp.control_mode)
		var stage_id := str(stage.stage_id)
		var dungeon_id := str(exp.dungeon_id)
		var prog: Dictionary = state.get("dungeon_progress", {}).get(dungeon_id, {})
		var already_claimed: bool = ((prog.get("first_clear_claimed", []) as Array)).has(stage_id)
		var first_clear := not already_claimed and (control != "auto" or bool(cfg.get("auto_first_clear_enabled", false)))
		var rewards := RewardGenerator.generate_stage_rewards(stage, {"expedition_id": str(exp.expedition_id),
			"control_mode": control, "mode": str(exp.mode), "depth": int(exp.current_stage),
			"first_clear": first_clear, "seed": int(exp.random_state.seed)})
		for r in rewards:
			exp.pending_rewards.append(r)
		if not exp.cleared_stage_ids.has(stage_id):
			exp.cleared_stage_ids.append(stage_id)
		if first_clear and not exp.first_clear_stage_ids.has(stage_id):
			exp.first_clear_stage_ids.append(stage_id)
		if bool(stage.get("checkpoint", false)) and (control != "auto" or bool(cfg.get("auto_checkpoint_unlock_enabled", false))):
			var cp := "checkpoint_" + stage_id
			if not exp.checkpoints_unlocked.has(cp):
				exp.checkpoints_unlocked.append(cp)
				exp["last_checkpoint"] = cp
		exp.highest_stage = maxi(int(exp.highest_stage), int(exp.current_stage))
		var stages_count: int = (Data.dungeon(dungeon_id).get("stages", []) as Array).size()
		if str(exp.mode) == "dungeon" and int(exp.current_stage) >= stages_count:
			exp["run_status"] = "cleared"
		else:
			exp.current_stage = int(exp.current_stage) + 1
			exp.highest_stage = maxi(int(exp.highest_stage), int(exp.current_stage))
		return {"ok": true, "result": result, "message": "%s 胜利。%s" % [str(stage.get("name", stage_id)), _battle_summary(result)]}
	if survivors.is_empty():
		exp["run_status"] = "wiped"
	else:
		exp["run_status"] = "defeated"
	return {"ok": true, "result": result, "message": "%s 失败。%s" % [str(stage.get("name", stage.stage_id)), _battle_summary(result)]}

## 主动撤退（副本）/ 主动结束（无限模式）
static func retreat(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or not ACTIVE_STATUSES.has(str(exp.get("run_status", ""))):
		return {"ok": false, "message": "没有进行中的远征。"}
	exp["run_status"] = "ended" if str(exp.get("mode", "")) == "infinite" else "retreated"
	exp.battle_history.append({"battle_id": "retreat", "stage_id": "", "result": "retreat", "duration": 0,
		"dead_count": 0, "injured_count": 0, "summary": "主动%s；等待结算。" % ("结束" if str(exp.mode) == "infinite" else "撤退")})
	return {"ok": true, "message": "已%s，等待结算。" % ("结束远征" if str(exp.run_status) == "ended" else "撤退")}

static func pause(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or str(exp.get("run_status", "")) != "in_progress":
		return {"ok": false, "message": "当前没有可暂停的远征。"}
	exp["run_status"] = "paused"
	return {"ok": true, "message": "远征已暂停（不等于撤退）。"}

static func resume(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or str(exp.get("run_status", "")) != "paused":
		return {"ok": false, "message": "当前没有已暂停的远征。"}
	exp["run_status"] = "in_progress"
	return {"ok": true, "message": "远征继续。"}

## 结算：生成 ExpeditionResult 并幂等写回；返回的 result 可用于展示/存档。
static func settle(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		return {"ok": false, "message": "当前没有可结算的远征。", "result": {}}
	if not ENDED_STATUSES.has(str(exp.get("run_status", ""))):
		return {"ok": false, "message": "远征尚未结束，不能结算。", "result": {}}
	var result := Settlement.build_result(state)
	if result.is_empty():
		return {"ok": false, "message": "无法生成远征结果。", "result": {}}
	var applied := Settlement.apply_result(state, result)
	return {"ok": bool(applied.get("ok", false)), "already_applied": bool(applied.get("already_applied", false)),
		"message": str(applied.get("message", "")), "result": result}

## 默认请求：把当前所有“成年、存活、健康”的士兵按职业编队，取仓库补给。仅用于演示/正常开局。
## options: dungeon_id, mode, control_mode, start_stage, start_checkpoint_id, random_seed, supplies, talents, expedition_id
static func build_default_request(state: Dictionary, options: Dictionary = {}) -> Dictionary:
	var by_prof := {}
	var roster: Dictionary = state.get("soldiers", {})
	var soldier_ids: Array = roster.keys()
	soldier_ids.sort()
	for sid in soldier_ids:
		var soldier: Dictionary = roster[sid]
		if not bool(soldier.get("is_alive", false)) or str(soldier.get("health_status", "")) != "healthy":
			continue
		if str(soldier.get("age_stage", "")) != "adult":
			continue
		var prof := str(soldier.get("profession_id", "unit_militia"))
		if not by_prof.has(prof):
			by_prof[prof] = []
		by_prof[prof].append(sid)
	var party: Array = []
	var pos := 0
	var professions: Array = by_prof.keys()
	professions.sort()
	for prof in professions:
		var ids: Array = by_prof[prof]
		var n := ids.size()
		var squad_id := "squad_" + str(prof).trim_prefix("unit_") + "_a"
		party.append({"squad_id": squad_id, "profession_id": str(prof), "soldier_ids": ids.duplicate(),
			"initial_count": n, "alive_count": n, "injured_count": 0, "dead_count": 0,
			"formation_position": pos % Contracts.FORMATION_POSITIONS, "base_stats": {}, "modifiers": [],
			"skill_ids": [], "equipment_ids": []})
		pos += 1
	if party.size() > Contracts.MAX_SQUADS_PER_REQUEST:
		party = party.slice(0, Contracts.MAX_SQUADS_PER_REQUEST)
	var seq := int((state.get("counters", {}) as Dictionary).get("expedition_seq", 0)) + 1
	var expedition_id := str(options.get("expedition_id", "exp_%04d" % seq))
	var supplies: Dictionary = options.get("supplies", {"food": 12})
	if int(supplies.get("food", 0)) > int((state.get("warehouse", {}).get("resources", {}) as Dictionary).get("food", 0)):
		supplies = {"food": mini(int(supplies.get("food", 0)), int((state.get("warehouse", {}).get("resources", {}) as Dictionary).get("food", 0)))}
	return {"schema_version": Contracts.SCHEMA_VERSION, "expedition_id": expedition_id,
		"kingdom_id": str(state.get("kingdom_id", "kingdom_demo_001")), "generation_id": str(state.get("generation_id", "generation_001")),
		"dungeon_id": str(options.get("dungeon_id", "dungeon_forest_ruins")), "mode": str(options.get("mode", "dungeon")),
		"control_mode": str(options.get("control_mode", "manual")), "start_checkpoint_id": str(options.get("start_checkpoint_id", "")),
		"start_stage": int(options.get("start_stage", 1)), "random_seed": int(options.get("random_seed", 20261227)),
		"party": party, "talents": options.get("talents", (state.get("talents", {}) as Dictionary).keys()),
		"equipment": options.get("equipment", []), "accessories": options.get("accessories", []),
		"supplies": supplies, "building_modifiers": options.get("building_modifiers", []),
		"research_modifiers": options.get("research_modifiers", []), "permanent_modifiers": options.get("permanent_modifiers", [])}
