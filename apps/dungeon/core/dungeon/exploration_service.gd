extends RefCounted
## DSH4 地下城探索流程服务（Phase 1：可注入的战斗结果，不依赖 UI 节点；Phase 2 接真实战斗）。
##
## 职责：地下城选择 / 出发点（入口或哨站）/ 探索状态 / 节点推进（战斗、精英、首领、奇遇、奖励、强化）/
## 撤退 / 失败 / 暂停 / 恢复 / 读档 / 重新挑战（从哨站或入口）/ 通关 / 无限模式（深度、最高纪录）。
## 状态：全部放在 state["expedition"]（字段对齐 core/contracts/contracts.gd 的 ExpeditionState），
## 进度另记 state["dungeon_progress"][dungeon_id]（与 DSH6 结算写入的同结构）。
##
## 战斗：advance(state, battle_result) 接受 DSH1 的 BattleResult；或者传 resolver（Callable / 有 resolve 或
## simulate_battle 方法的对象），本服务会先用 battle_request(state) 生成请求（DSH2 Party 可用时生成完整
## BattleRequest，否则生成最小请求）。Phase 1 的模拟战斗在 tests/ 里（dsh4_mock_battle.gd），不在这里。
##
## 明确不做：不决定最终奖励折算/入账（DSH6 Settlement），不写存档文件，不推进威胁（只给 threat_sites/请求入口）。

const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const Catalog = preload("res://core/dungeon/dungeon_catalog.gd")
const RewardGenerator = preload("res://core/rewards/reward_generator.gd")

const ACTIVE_STATUSES := ["in_progress", "awaiting_choice", "in_battle", "paused"]
const ENDED_STATUSES := ["cleared", "ended", "retreated", "defeated", "wiped"]
const RESOURCE_NAMES := {"food": "粮", "wood": "木", "ore": "矿"}

# ---------------- 查询 ----------------

static func has_active_expedition(state: Dictionary) -> bool:
	var exp: Dictionary = state.get("expedition", {})
	return not exp.is_empty() and ACTIVE_STATUSES.has(str(exp.get("run_status", "")))

static func current_stage(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		return {}
	return Catalog.stage_for(str(exp.get("dungeon_id", "")), str(exp.get("mode", "dungeon")), int(exp.get("current_stage", 1)))

static func progress_entry(state: Dictionary, dungeon_id: String) -> Dictionary:
	var progress: Dictionary = state.get("dungeon_progress", {}) if state.get("dungeon_progress") is Dictionary else {}
	var entry: Dictionary = progress.get(dungeon_id, {}) if progress.get(dungeon_id) is Dictionary else {}
	if not entry.get("cleared_stages") is Array:
		entry["cleared_stages"] = []
	if not entry.get("checkpoints") is Array:
		entry["checkpoints"] = []
	if not entry.get("first_clear_claimed") is Array:
		entry["first_clear_claimed"] = []
	entry["highest_cleared"] = int(entry.get("highest_cleared", 0))
	entry["infinite_best"] = int(entry.get("infinite_best", 0))
	progress[dungeon_id] = entry
	state["dungeon_progress"] = progress
	return entry

## 可选出发点：地下城入口 + 该副本已解锁的哨站（哨站关的下一关）。
static func available_start_points(state: Dictionary, dungeon_id: String) -> Array:
	var entry := progress_entry(state, dungeon_id)
	var total := Catalog.stage_count(dungeon_id)
	var points: Array = [{"checkpoint_id": "", "start_stage": 1, "label": "地下城入口", "unlocked": true}]
	for cp in entry.get("checkpoints", []):
		var cp_id := str(cp)
		var start:= Catalog.checkpoint_start_stage(dungeon_id, cp_id)
		if start <= 0:
			continue
		points.append({
			"checkpoint_id": cp_id,
			"start_stage": mini(start, total),
			"label": "第 %d 关哨站" % (start - 1),
			"unlocked": true,
			"stage_id": Catalog.checkpoint_stage_id(cp_id),
		})
	return points

# ---------------- 开始 / 重新挑战 ----------------

static func start(state: Dictionary, request: Dictionary) -> Dictionary:
	if has_active_expedition(state):
		return {"ok": false, "message": "已有远征进行中，请先继续或结算。"}
	var check := Contracts.validate_expedition_request(request)
	if not bool(check.get("ok", false)):
		return {"ok": false, "message": "远征请求无效：" + Contracts.summary(check), "errors": check.get("errors", [])}
	var soldiers: Variant = state.get("soldiers", {})
	if soldiers is Dictionary and not (soldiers as Dictionary).is_empty():
		var roster := Contracts.validate_request_against_roster(request, soldiers, Data.profession_ids())
		if not bool(roster.get("ok", false)):
			return {"ok": false, "message": "出征名单无效：" + Contracts.summary(roster), "errors": roster.get("errors", [])}
	var dungeon_id := str(request.get("dungeon_id", ""))
	var mode := str(request.get("mode", "dungeon"))
	if not Catalog.has_dungeon(dungeon_id):
		return {"ok": false, "message": "未知地下城：" + dungeon_id}
	var total := Catalog.stage_count(dungeon_id)
	var start_stage := int(request.get("start_stage", 1))
	var checkpoint_id := str(request.get("start_checkpoint_id", ""))
	if mode == "dungeon":
		if start_stage < 1 or start_stage > total:
			return {"ok": false, "message": "出发点超出地下城关卡数 %d" % total}
		if not checkpoint_id.is_empty():
			var expected := Catalog.checkpoint_start_stage(dungeon_id, checkpoint_id)
			if expected <= 0:
				return {"ok": false, "message": "哨站不存在或不可用：%s" % checkpoint_id}
			if start_stage != expected:
				return {"ok": false, "message": "出发点与哨站不一致：哨站应从第 %d 关出发" % expected}
			var entry := progress_entry(state, dungeon_id)
			if not (entry.get("checkpoints", []) as Array).has(checkpoint_id):
				return {"ok": false, "message": "哨站尚未解锁：%s" % checkpoint_id}
	else:
		if checkpoint_id != "":
			return {"ok": false, "message": "无限模式不使用哨站出发点。"}
		if start_stage < 1:
			return {"ok": false, "message": "无限模式深度必须 ≥1。"}

	var supplies: Dictionary = request.get("supplies", {}) if request.get("supplies") is Dictionary else {}
	var warehouse: Dictionary = state.get("warehouse", {}) if state.get("warehouse") is Dictionary else {}
	var resources: Dictionary = warehouse.get("resources", {}) if warehouse.get("resources") is Dictionary else {}
	var materials: Dictionary = warehouse.get("materials", {}) if warehouse.get("materials") is Dictionary else {}
	for key in supplies:
		var amount := int(supplies[key])
		var have := int(resources.get(key, materials.get(key, 0)))
		if amount > have:
			return {"ok": false, "message": "补给不足：%s 需要 %d，仓库只有 %d" % [str(key), amount, have]}
	for key in supplies:
		var amount := int(supplies[key])
		if resources.has(key):
			resources[key] = int(resources[key]) - amount
		else:
			materials[key] = int(materials.get(key, 0)) - amount
	warehouse["resources"] = resources
	warehouse["materials"] = materials
	state["warehouse"] = warehouse

	var started: Array = []
	for squad in request.get("party", []):
		for sid in squad.get("soldier_ids", []):
			if not started.has(sid):
				started.append(sid)
	var exp := {
		"expedition_id": str(request.get("expedition_id", "")),
		"dungeon_id": dungeon_id,
		"mode": mode,
		"control_mode": str(request.get("control_mode", "manual")),
		"start_stage": start_stage,
		"current_stage": start_stage,
		"highest_stage": start_stage,
		"last_checkpoint": checkpoint_id,
		"start_checkpoint_id": checkpoint_id,
		"current_party": (request.get("party", []) as Array).duplicate(true),
		"remaining_supplies": supplies.duplicate(true),
		"initial_supplies": supplies.duplicate(true),
		"temporary_modifiers": [],
		"pending_rewards": [],
		"carried_items": {},
		"consumed_items": {},
		"encounter_history": [],
		"battle_history": [],
		"pending_choices": [],
		"random_state": {"seed": int(request.get("random_seed", 0)), "step": 0},
		"run_status": "in_progress",
		"started_soldier_ids": started,
		"dead_soldier_ids": [],
		"injured_soldier_ids": [],
		"raw_soldier_experience": {},
		"raw_barracks_experience": 0,
		"cleared_stage_ids": [],
		"first_clear_stage_ids": [],
		"checkpoints_unlocked": [],
		"talents": (request.get("talents", []) as Array).duplicate(),
		"permanent_rewards": [],
		"threat_changes": {},
		"stage_history": [],
		"infinite_best_depth": 0,
	}
	state["expedition"] = exp
	if not state.get("counters") is Dictionary:
		state["counters"] = {"expedition_seq": 0}
	state.counters["expedition_seq"] = int(state.counters.get("expedition_seq", 0)) + 1
	progress_entry(state, dungeon_id)
	return {"ok": true, "message": "远征开始：%s（%s，从第 %d 关出发）" % [str(dungeon_id), "自动" if str(exp.control_mode) == "auto" else "手动", start_stage]}

## 重新挑战：从入口或指定（已解锁）哨站开始新一次远征。
## 不恢复：阵亡/负伤士兵仍在 state.soldiers 中保持原状态；已消耗的补给不退回；已用临时强化清空。
static func restart(state: Dictionary, options: Dictionary = {}) -> Dictionary:
	if has_active_expedition(state):
		return {"ok": false, "message": "已有远征进行中，先结束并结算后再重新挑战。"}
	var previous: Dictionary = state.get("expedition", {}) if state.get("expedition") is Dictionary else {}
	var dungeon_id := str(options.get("dungeon_id", previous.get("dungeon_id", Catalog.all_ids()[0] if not Catalog.all_ids().is_empty() else "")))
	var mode := str(options.get("mode", previous.get("mode", "dungeon")))
	var checkpoint_id := str(options.get("checkpoint_id", ""))
	if mode == "infinite":
		checkpoint_id = ""
	var start_stage := 1
	if not checkpoint_id.is_empty():
		var entry := progress_entry(state, dungeon_id)
		if not (entry.get("checkpoints", []) as Array).has(checkpoint_id):
			return {"ok": false, "message": "哨站尚未解锁：%s" % checkpoint_id}
		start_stage = Catalog.checkpoint_start_stage(dungeon_id, checkpoint_id)
		if start_stage <= 0:
			return {"ok": false, "message": "哨站不可用：%s" % checkpoint_id}
	elif options.has("start_stage"):
		start_stage = int(options.get("start_stage", 1))
	var request: Dictionary = {}
	if options.get("request") is Dictionary and not (options.get("request") as Dictionary).is_empty():
		request = (options.get("request") as Dictionary).duplicate(true)
		request["dungeon_id"] = dungeon_id
		request["mode"] = mode
		request["start_stage"] = start_stage
		request["start_checkpoint_id"] = checkpoint_id
		if not request.has("control_mode"):
			request["control_mode"] = str(previous.get("control_mode", "manual"))
	else:
		var seq := int((state.get("counters", {}) as Dictionary).get("expedition_seq", 0)) + 1
		request = _default_request(state, {
			"dungeon_id": dungeon_id, "mode": mode, "start_stage": start_stage,
			"start_checkpoint_id": checkpoint_id,
			"control_mode": str(options.get("control_mode", previous.get("control_mode", "manual"))),
			"supplies": options.get("supplies", {"food": 12}),
			"random_seed": int(options.get("random_seed", 20261227)),
			"expedition_id": str(options.get("expedition_id", "exp_%04d" % seq)),
		})
	return start(state, request)

## 建立默认请求：从 state.soldiers 里取成年、存活、健康的士兵按职业编队（与 DSH6 的默认请求一致）。
static func _default_request(state: Dictionary, options: Dictionary) -> Dictionary:
	var by_prof: Dictionary = {}
	var roster: Dictionary = state.get("soldiers", {}) if state.get("soldiers") is Dictionary else {}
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
	var supplies: Dictionary = (options.get("supplies", {"food": 12}) as Dictionary).duplicate(true)
	var resources: Dictionary = (state.get("warehouse", {}) as Dictionary).get("resources", {}) if state.get("warehouse") is Dictionary else {}
	if int(supplies.get("food", 0)) > int(resources.get("food", 0)):
		supplies["food"] = mini(int(supplies.get("food", 0)), int(resources.get("food", 0)))
	return {
		"schema_version": Contracts.SCHEMA_VERSION,
		"expedition_id": str(options.get("expedition_id", "exp_0001")),
		"kingdom_id": str(state.get("kingdom_id", "kingdom_demo_001")),
		"generation_id": str(state.get("generation_id", "generation_001")),
		"dungeon_id": str(options.get("dungeon_id", "dungeon_forest_ruins")),
		"mode": str(options.get("mode", "dungeon")),
		"control_mode": str(options.get("control_mode", "manual")),
		"start_checkpoint_id": str(options.get("start_checkpoint_id", "")),
		"start_stage": int(options.get("start_stage", 1)),
		"random_seed": int(options.get("random_seed", 20261227)),
		"party": party,
		"talents": (state.get("talents", {}) as Dictionary).keys() if state.get("talents") is Dictionary else [],
		"equipment": [], "accessories": [], "supplies": supplies,
		"building_modifiers": [], "research_modifiers": [], "permanent_modifiers": [],
	}

# ---------------- 战斗请求 / 推进 ----------------

## 当前节点的战斗请求（DSH2 Party 可用时生成完整 BattleRequest；否则最小请求供模拟器/测试用）。
static func battle_request(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		return {}
	var stage := Catalog.stage_for(str(exp.get("dungeon_id", "")), str(exp.get("mode", "dungeon")), int(exp.get("current_stage", 1)))
	if stage.is_empty() or not Catalog.is_combat_stage(stage):
		return {}
	var meta := {
		"battle_id": "battle_%s_s%02d" % [str(exp.get("expedition_id", "exp")), int(exp.get("current_stage", 1))],
		"expedition_id": str(exp.get("expedition_id", "exp")),
		"stage_id": str(stage.get("stage_id", "")),
		"battlefield_config": {"width": 8, "height": 4},
		"active_modifiers": (exp.get("temporary_modifiers", []) as Array).duplicate(true),
		"random_seed": int((exp.get("random_state", {}) as Dictionary).get("seed", 0)) + int(exp.get("current_stage", 1)) * 7919,
	}
	var enemy_units: Array = (stage.get("enemy_units", []) as Array).duplicate(true)
	var soldiers: Variant = state.get("soldiers", {})
	if ResourceLoader.exists("res://core/party/party_rules.gd") and soldiers is Dictionary and not (soldiers as Dictionary).is_empty():
		var party_rules = load("res://core/party/party_rules.gd").new()
		var talents: Array = exp.get("talents", []) if exp.get("talents") is Array else []
		var talent_id := str(talents[0]) if not talents.is_empty() else ""
		var battle: Dictionary = party_rules.build_battle_request(exp.get("current_party", []), soldiers, talent_id, enemy_units, meta)
		if not battle.is_empty() and (battle.get("friendly_units", []) as Array).size() > 0:
			return battle
	var alive := 0
	for sid in exp.get("started_soldier_ids", []):
		if not (exp.get("dead_soldier_ids", []) as Array).has(sid):
			alive += 1
	if alive <= 0:
		return {}
	return {
		"battle_id": meta["battle_id"], "expedition_id": meta["expedition_id"], "stage_id": meta["stage_id"],
		"friendly_units": [{"unit_id": "squad_party", "count": maxi(1, alive)}],
		"enemy_units": enemy_units, "formation": {"positions": {}},
		"battlefield_config": meta["battlefield_config"],
		"active_modifiers": meta["active_modifiers"], "random_seed": meta["random_seed"],
	}

## 推进当前节点。
## battle_result：DSH1 BattleResult（战斗节点必填，或传 resolver 让本服务取请求并模拟）。
## 返回 {ok, finished, awaiting_choice, lost, run_status, message, ...}。
static func advance(state: Dictionary, battle_result: Dictionary = {}, resolver: Variant = null) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		return {"ok": false, "message": "当前没有远征。"}
	var status := str(exp.get("run_status", ""))
	if status == "awaiting_choice":
		return {"ok": false, "message": "当前在等待选择，请先调用 choose()。", "awaiting_choice": true}
	if status == "paused":
		return {"ok": false, "message": "远征已暂停，先调用 resume()。"}
	if status != "in_progress":
		return {"ok": false, "message": "当前状态不能推进（%s）。" % status}
	var stage := Catalog.stage_for(str(exp.get("dungeon_id", "")), str(exp.get("mode", "dungeon")), int(exp.get("current_stage", 1)))
	if stage.is_empty():
		return {"ok": false, "message": "关卡数据缺失。"}
	var kind := str(stage.get("kind", ""))
	if Catalog.is_combat_stage(stage):
		return _advance_combat(state, exp, stage, battle_result, resolver)
	if kind == "event":
		return _enter_event(state, exp, stage)
	if kind == "reward":
		return _advance_reward(state, exp, stage)
	if kind == "upgrade":
		return _enter_upgrade(state, exp, stage)
	return {"ok": false, "message": "未知节点类型：%s" % kind}

static func _advance_combat(state: Dictionary, exp: Dictionary, stage: Dictionary, battle_result: Dictionary, resolver: Variant) -> Dictionary:
	var result: Dictionary = battle_result if battle_result is Dictionary else {}
	if result.is_empty() and resolver != null:
		var request := battle_request(state)
		if request.is_empty():
			return {"ok": false, "message": "没有可出战的存活小队，无法生成战斗请求。"}
		result = _call_resolver(resolver, request)
		if result.has("ok") and result.get("result") is Dictionary:
			result = result.get("result", {})
	if result.is_empty():
		return {"ok": false, "need": "battle_result", "message": "战斗节点需要 BattleResult（或提供 resolver）。"}
	var result_check := Contracts.validate_battle_result(result)
	if not bool(result_check.get("ok", false)):
		return {"ok": false, "message": "战斗结果不符合契约：" + Contracts.summary(result_check)}
	var supply_interrupt := _consume_stage_supplies(exp, stage)
	if not supply_interrupt.is_empty():
		return supply_interrupt

	var stage_id := str(stage.get("stage_id", ""))
	var won := str(result.get("result", "")) == "win"
	var started: Array = exp.get("started_soldier_ids", [])
	var dead_raw: Array = result.get("dead_soldier_ids", []) if result.get("dead_soldier_ids") is Array else []
	var injured_raw: Array = result.get("injured_soldier_ids", []) if result.get("injured_soldier_ids") is Array else []
	var dead: Array = []
	for sid in dead_raw:
		if started.has(sid) and not dead.has(sid):
			dead.append(sid)
	var injured: Array = []
	for sid in injured_raw:
		if started.has(sid) and not dead.has(sid) and not injured.has(sid):
			injured.append(sid)
	for sid in dead:
		if not (exp.get("dead_soldier_ids", []) as Array).has(sid):
			(exp["dead_soldier_ids"] as Array).append(sid)
		if (exp.get("injured_soldier_ids", []) as Array).has(sid):
			(exp["injured_soldier_ids"] as Array).erase(sid)
		if state.get("soldiers") is Dictionary and (state.soldiers as Dictionary).has(sid):
			state.soldiers[sid]["is_alive"] = false
			state.soldiers[sid]["health_status"] = "dead"
	for sid in injured:
		if not (exp.get("dead_soldier_ids", []) as Array).has(sid) and not (exp.get("injured_soldier_ids", []) as Array).has(sid):
			(exp["injured_soldier_ids"] as Array).append(sid)
		if state.get("soldiers") is Dictionary and (state.soldiers as Dictionary).has(sid) and bool(state.soldiers[sid].get("is_alive", false)):
			state.soldiers[sid]["health_status"] = "injured"
	for squad in exp.get("current_party", []):
		if not squad is Dictionary:
			continue
		var sq_dead := 0
		var sq_injured := 0
		for sid in squad.get("soldier_ids", []):
			if (exp.get("dead_soldier_ids", []) as Array).has(sid):
				sq_dead += 1
			elif (exp.get("injured_soldier_ids", []) as Array).has(sid):
				sq_injured += 1
		squad["dead_count"] = sq_dead
		squad["injured_count"] = sq_injured
		squad["alive_count"] = (squad.get("soldier_ids", []) as Array).size() - sq_dead

	var summary := "%s：%s；阵亡 %d，负伤 %d" % [str(stage.get("name", stage_id)), "胜利" if won else "失败", dead.size(), injured.size()]
	(exp["battle_history"] as Array).append({
		"battle_id": str(result.get("battle_id", "")), "stage_id": stage_id, "result": str(result.get("result", "")),
		"duration": int(result.get("duration", 0)), "dead_count": dead.size(), "injured_count": injured.size(),
		"summary": summary, "kind": str(stage.get("kind", "")), "depth": int(stage.get("depth", 0)),
	})
	(exp["stage_history"] as Array).append({"stage_id": stage_id, "kind": str(stage.get("kind", "")), "depth": int(stage.get("depth", 0)), "outcome": str(result.get("result", ""))})
	var rstate: Dictionary = exp.get("random_state", {}) if exp.get("random_state") is Dictionary else {}
	rstate["step"] = int(rstate.get("step", 0)) + 1
	exp["random_state"] = rstate

	var exp_cfg: Dictionary = Data.settlement_config().get("experience", {}) if Data.settlement_config().get("experience") is Dictionary else {}
	var survivors: Array = []
	for sid in started:
		if not (exp.get("dead_soldier_ids", []) as Array).has(sid):
			survivors.append(sid)
	var raw_xp: Dictionary = exp.get("raw_soldier_experience", {}) if exp.get("raw_soldier_experience") is Dictionary else {}
	if won:
		var gain := int(exp_cfg.get("win_per_battle", 10))
		for sid in survivors:
			raw_xp[sid] = int(raw_xp.get(sid, 0)) + gain
		exp["raw_barracks_experience"] = int(exp.get("raw_barracks_experience", 0)) + int(exp_cfg.get("barracks_win_per_battle", 2))
	else:
		var gain_loss := int(exp_cfg.get("loss_per_battle", 3))
		for sid in survivors:
			raw_xp[sid] = int(raw_xp.get(sid, 0)) + gain_loss
	exp["raw_soldier_experience"] = raw_xp

	if not won:
		exp["run_status"] = "wiped" if survivors.is_empty() else "defeated"
		return {"ok": true, "finished": true, "lost": true, "run_status": str(exp["run_status"]), "message": summary, "result": result}

	# ---- 胜利：奖励 / 首通 / 哨站 / 进度 ----
	var dungeon_id := str(exp.get("dungeon_id", ""))
	var control := str(exp.get("control_mode", "manual"))
	var cfg: Dictionary = Data.settlement_config()
	var entry := progress_entry(state, dungeon_id)
	var already_claimed: bool = (entry.get("first_clear_claimed", []) as Array).has(stage_id) or (exp.get("first_clear_stage_ids", []) as Array).has(stage_id)
	var first_clear: bool = (not already_claimed) and (control != "auto" or bool(cfg.get("auto_first_clear_enabled", false)))
	var rewards: Array = RewardGenerator.generate_stage_rewards(stage, {
		"expedition_id": str(exp.get("expedition_id", "")), "control_mode": control, "mode": str(exp.get("mode", "dungeon")),
		"depth": int(exp.get("current_stage", 1)), "first_clear": first_clear,
		"seed": int((exp.get("random_state", {}) as Dictionary).get("seed", 0)),
	})
	for r in rewards:
		(exp["pending_rewards"] as Array).append(r)
	var reward_facts: Variant = result.get("reward_facts", {})
	if reward_facts is Dictionary and reward_facts.get("defeated_enemy_ids") is Array:
		for r in RewardGenerator.fragments_for_defeated(reward_facts["defeated_enemy_ids"]):
			(exp["pending_rewards"] as Array).append(r)
	if not (exp.get("cleared_stage_ids", []) as Array).has(stage_id):
		(exp["cleared_stage_ids"] as Array).append(stage_id)
	if not (entry.get("cleared_stages", []) as Array).has(stage_id):
		(entry["cleared_stages"] as Array).append(stage_id)
	if first_clear:
		if not (exp.get("first_clear_stage_ids", []) as Array).has(stage_id):
			(exp["first_clear_stage_ids"] as Array).append(stage_id)
		if not (entry.get("first_clear_claimed", []) as Array).has(stage_id):
			(entry["first_clear_claimed"] as Array).append(stage_id)
	if bool(stage.get("checkpoint", false)) and (control != "auto" or bool(cfg.get("auto_checkpoint_unlock_enabled", false))):
		var cp := Catalog.checkpoint_id(stage_id)
		if not (exp.get("checkpoints_unlocked", []) as Array).has(cp):
			(exp["checkpoints_unlocked"] as Array).append(cp)
		exp["last_checkpoint"] = cp
		if not (entry.get("checkpoints", []) as Array).has(cp):
			(entry["checkpoints"] as Array).append(cp)
	var current := int(exp.get("current_stage", 1))
	exp["highest_stage"] = maxi(int(exp.get("highest_stage", 1)), current)
	if str(exp.get("mode", "dungeon")) == "infinite":
		exp["infinite_best_depth"] = maxi(int(exp.get("infinite_best_depth", 0)), current)
		entry["infinite_best"] = maxi(int(entry.get("infinite_best", 0)), current)
	entry["highest_cleared"] = maxi(int(entry.get("highest_cleared", 0)), current)
	var threat := _threat_changes_for_stage(stage)
	if not threat.is_empty():
		var house: Dictionary = exp.get("threat_changes", {}) if exp.get("threat_changes") is Dictionary else {}
		house["last_site_id"] = threat.get("site_id", "")
		house["last_kind"] = threat.get("kind", "")
		exp["threat_changes"] = house
	var finished := _complete_node(exp, state, stage_id)
	return {"ok": true, "finished": finished, "lost": false, "run_status": str(exp.get("run_status", "")),
		"message": summary, "result": result, "rewards": rewards}

static func _consume_stage_supplies(exp: Dictionary, stage: Dictionary) -> Dictionary:
	var cost: Dictionary = stage.get("supply_cost", {}) if stage.get("supply_cost") is Dictionary else {}
	var remaining: Dictionary = exp.get("remaining_supplies", {}) if exp.get("remaining_supplies") is Dictionary else {}
	for key in cost:
		var need := int(cost[key])
		var have := int(remaining.get(key, 0))
		if have < need:
			var stage_id := str(stage.get("stage_id", ""))
			exp["run_status"] = "defeated"
			(exp.get("battle_history", []) as Array).append({"battle_id": "supply_shortage", "stage_id": stage_id, "result": "lose",
				"duration": 0, "dead_count": 0, "injured_count": 0, "summary": "补给不足，远征中断。",
				"kind": str(stage.get("kind", "")), "depth": int(stage.get("depth", 0))})
			(exp.get("stage_history", []) as Array).append({"stage_id": stage_id, "kind": str(stage.get("kind", "")), "depth": int(stage.get("depth", 0)), "outcome": "supply_shortage"})
			return {"ok": false, "finished": true, "run_status": "defeated", "message": "补给不足，远征失败；可以结算。"}
	for key in cost:
		remaining[key] = int(remaining.get(key, 0)) - int(cost[key])
	exp["remaining_supplies"] = remaining
	return {}

static func _complete_node(exp: Dictionary, state: Dictionary, stage_id: String) -> bool:
	var dungeon_id := str(exp.get("dungeon_id", ""))
	var total := Catalog.stage_count(dungeon_id)
	if not stage_id.is_empty():
		if not (exp.get("cleared_stage_ids", []) as Array).has(stage_id):
			(exp["cleared_stage_ids"] as Array).append(stage_id)
		var entry := progress_entry(state, dungeon_id)
		if not (entry.get("cleared_stages", []) as Array).has(stage_id):
			(entry["cleared_stages"] as Array).append(stage_id)
	if str(exp.get("mode", "dungeon")) == "dungeon" and int(exp.get("current_stage", 1)) >= total:
		exp["run_status"] = "cleared"
		return true
	exp["current_stage"] = int(exp.get("current_stage", 1)) + 1
	exp["highest_stage"] = maxi(int(exp.get("highest_stage", 1)), int(exp["current_stage"]))
	return false

static func _call_resolver(resolver: Variant, request: Dictionary) -> Dictionary:
	if resolver is Callable:
		var raw: Variant = resolver.call(request)
		return raw if raw is Dictionary else {}
	if resolver is Object:
		for method in ["resolve", "simulate_battle"]:
			if resolver.has_method(method):
				var raw: Variant = resolver.call(method, request)
				return raw if raw is Dictionary else {}
	return {}

static func _enter_event(state: Dictionary, exp: Dictionary, stage: Dictionary) -> Dictionary:
	var supply_interrupt := _consume_stage_supplies(exp, stage)
	if not supply_interrupt.is_empty():
		return supply_interrupt
	var enc := Catalog.encounter(str(stage.get("encounter_id", "")))
	if enc.is_empty():
		return {"ok": false, "message": "奇遇数据缺失：%s" % str(stage.get("encounter_id", ""))}
	var choices: Array = []
	for c in enc.get("choices", []):
		if not c is Dictionary:
			continue
		var can_choose := true
		var reason := ""
		for eff in c.get("effects", []):
			if eff is Dictionary and str(eff.get("kind", "")) == "cost":
				var have := int((exp.get("remaining_supplies", {}) as Dictionary).get(str(eff.get("target_id", "")), 0))
				var need := int(eff.get("amount", 0))
				if have < need:
					can_choose = false
					reason = "补给不足：%s 需要 %d，剩余 %d" % [str(eff.get("target_id", "")), need, have]
		choices.append({
			"choice_id": str(c.get("choice_id", "")), "label": str(c.get("label", "")),
			"preview": _effects_preview(c.get("effects", [])), "can_choose": can_choose, "reason": reason,
		})
	var pending := {"type": "encounter", "stage_id": str(stage.get("stage_id", "")),
		"encounter_id": str(enc.get("encounter_id", "")), "title": str(enc.get("name", "")),
		"text": str(enc.get("text", "")), "choices": choices}
	exp["pending_choices"] = [pending]
	exp["run_status"] = "awaiting_choice"
	return {"ok": true, "awaiting_choice": true, "finished": false, "pending_choice": pending.duplicate(true), "message": str(enc.get("text", ""))}

static func _enter_upgrade(state: Dictionary, exp: Dictionary, stage: Dictionary) -> Dictionary:
	var supply_interrupt := _consume_stage_supplies(exp, stage)
	if not supply_interrupt.is_empty():
		return supply_interrupt
	var pool: Array = (stage.get("upgrade_pool", []) as Array).duplicate()
	pool.sort()
	var picks: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s:%d:upgrade" % [str((exp.get("random_state", {}) as Dictionary).get("seed", 0)), int(exp.get("current_stage", 1))])
	while picks.size() < 3 and not pool.is_empty():
		var idx := rng.randi_range(0, pool.size() - 1)
		picks.append(str(pool[idx]))
		pool.remove_at(idx)
	var choices: Array = []
	for mid in picks:
		var def := Catalog.upgrade(mid)
		choices.append({"choice_id": mid, "label": str(def.get("name", mid)), "preview": str(def.get("description", "")),
			"can_choose": true, "reason": ""})
	var pending := {"type": "upgrade", "stage_id": str(stage.get("stage_id", "")),
		"title": "强化三选一", "text": "选择本次远征的临时强化（远征结束后清除）。", "choices": choices}
	exp["pending_choices"] = [pending]
	exp["run_status"] = "awaiting_choice"
	return {"ok": true, "awaiting_choice": true, "finished": false, "pending_choice": pending.duplicate(true), "message": "选择本次远征的临时强化。"}

static func _advance_reward(state: Dictionary, exp: Dictionary, stage: Dictionary) -> Dictionary:
	var supply_interrupt := _consume_stage_supplies(exp, stage)
	if not supply_interrupt.is_empty():
		return supply_interrupt
	var granted: Array = []
	var reward: Dictionary = stage.get("stage_reward", {}) if stage.get("stage_reward") is Dictionary else {}
	if not reward.is_empty():
		var rw := {"reward_id": "rw_%s_node" % str(stage.get("stage_id", "")),
			"kind": str(reward.get("kind", "resource")), "target_id": str(reward.get("target_id", "")),
			"amount": int(reward.get("amount", 0)), "source": "event", "stage_id": str(stage.get("stage_id", ""))}
		(exp["pending_rewards"] as Array).append(rw)
		granted.append(rw)
	(exp["stage_history"] as Array).append({"stage_id": str(stage.get("stage_id", "")), "kind": "reward", "depth": int(stage.get("depth", 0)), "outcome": "granted"})
	var finished := _complete_node(exp, state, str(stage.get("stage_id", "")))
	return {"ok": true, "finished": finished, "awaiting_choice": false, "granted": granted, "run_status": str(exp.get("run_status", "")), "message": "补给点：已记入本次远征的待结算奖励。"}

static func choose(state: Dictionary, choice_id: String) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or str(exp.get("run_status", "")) != "awaiting_choice":
		return {"ok": false, "message": "当前没有待处理的选择。"}
	var pending_choices: Array = exp.get("pending_choices", [])
	if pending_choices.is_empty() or not pending_choices[0] is Dictionary:
		return {"ok": false, "message": "选择数据缺失。"}
	var pending: Dictionary = pending_choices[0]
	var chosen: Dictionary = {}
	for c in pending.get("choices", []):
		if c is Dictionary and str(c.get("choice_id", "")) == choice_id:
			chosen = c
			break
	if chosen.is_empty():
		return {"ok": false, "message": "无效选项：%s" % choice_id}
	if pending.get("type") == "encounter":
		var enc := Catalog.encounter(str(pending.get("encounter_id", "")))
		var choice_def: Dictionary = {}
		for c in enc.get("choices", []):
			if c is Dictionary and str(c.get("choice_id", "")) == choice_id:
				choice_def = c
				break
		if choice_def.is_empty():
			return {"ok": false, "message": "奇遇选项数据缺失。"}
		for eff in choice_def.get("effects", []):
			if eff is Dictionary and str(eff.get("kind", "")) == "cost":
				var have := int((exp.get("remaining_supplies", {}) as Dictionary).get(str(eff.get("target_id", "")), 0))
				var need := int(eff.get("amount", 0))
				if have < need:
					return {"ok": false, "message": "补给不足：%s 需要 %d，剩余 %d" % [str(eff.get("target_id", "")), need, have]}
		for eff in choice_def.get("effects", []):
			if not eff is Dictionary:
				continue
			match str(eff.get("kind", "")):
				"cost":
					exp["remaining_supplies"][str(eff.get("target_id", ""))] = int((exp.get("remaining_supplies", {}) as Dictionary).get(str(eff.get("target_id", "")), 0)) - int(eff.get("amount", 0))
				"resource":
					(exp["pending_rewards"] as Array).append({
						"reward_id": "rw_event_%s_%s_%d" % [str(pending.get("stage_id", "")), choice_id, (exp.get("pending_rewards", []) as Array).size()],
						"kind": "resource", "target_id": str(eff.get("target_id", "")), "amount": int(eff.get("amount", 0)),
						"source": "event", "stage_id": str(pending.get("stage_id", "")),
					})
				"fragment":
					(exp["pending_rewards"] as Array).append({
						"reward_id": "rw_event_%s_%s_frag_%d" % [str(pending.get("stage_id", "")), choice_id, (exp.get("pending_rewards", []) as Array).size()],
						"kind": "fragment", "target_id": str(eff.get("target_id", "")), "amount": int(eff.get("amount", 1)),
						"source": "event", "stage_id": str(pending.get("stage_id", "")),
					})
				"temporary_modifier":
					(exp["temporary_modifiers"] as Array).append(_modifier_for(str(eff.get("target_id", "")), "event"))
		(exp["encounter_history"] as Array).append({
			"stage_id": str(pending.get("stage_id", "")), "encounter_id": str(pending.get("encounter_id", "")),
			"choice_id": choice_id, "result_text": str(choice_def.get("result_text", "")),
			"effects": (choice_def.get("effects", []) as Array).duplicate(true),
		})
		(exp["stage_history"] as Array).append({"stage_id": str(pending.get("stage_id", "")), "kind": "event", "depth": int(exp.get("current_stage", 1)), "outcome": choice_id})
		exp["pending_choices"] = []
		exp["run_status"] = "in_progress"
		var finished := _complete_node(exp, state, str(pending.get("stage_id", "")))
		return {"ok": true, "finished": finished, "run_status": str(exp.get("run_status", "")),
			"message": str(choice_def.get("result_text", "")), "choice_id": choice_id}
	if pending.get("type") == "upgrade":
		(exp["temporary_modifiers"] as Array).append(_modifier_for(choice_id, "upgrade"))
		(exp["stage_history"] as Array).append({"stage_id": str(pending.get("stage_id", "")), "kind": "upgrade", "depth": int(exp.get("current_stage", 1)), "outcome": choice_id})
		exp["pending_choices"] = []
		exp["run_status"] = "in_progress"
		var finished := _complete_node(exp, state, str(pending.get("stage_id", "")))
		return {"ok": true, "finished": finished, "run_status": str(exp.get("run_status", "")),
			"message": "获得临时强化：%s" % str(Catalog.upgrade(choice_id).get("name", choice_id)), "choice_id": choice_id}
	return {"ok": false, "message": "未知选择类型。"}

static func _modifier_for(modifier_id: String, source: String) -> Dictionary:
	var def := Catalog.upgrade(modifier_id)
	return {"modifier_id": modifier_id, "source": source, "stat": str(def.get("stat", modifier_id)),
		"description": str(def.get("description", "")), "scope": "this_expedition",
		"op": str(def.get("op", "add")), "value": def.get("value", 0)}

static func _effects_preview(effects: Variant) -> String:
	if not effects is Array:
		return ""
	var parts: Array[String] = []
	for eff in effects:
		if not eff is Dictionary:
			continue
		var kind := str(eff.get("kind", ""))
		var target := str(eff.get("target_id", ""))
		match kind:
			"resource":
				parts.append("%s +%d" % [str(RESOURCE_NAMES.get(target, target)), int(eff.get("amount", 0))])
			"cost":
				parts.append("%s -%d" % [str(RESOURCE_NAMES.get(target, target)), int(eff.get("amount", 0))])
			"fragment":
				parts.append("碎片 +1")
			"temporary_modifier":
				parts.append("临时强化：%s" % str(Catalog.upgrade(target).get("name", target)))
	return "；".join(parts)

# ---------------- 暂停 / 恢复 / 撤退 ----------------

static func pause(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or str(exp.get("run_status", "")) != "in_progress":
		return {"ok": false, "message": "当前没有可暂停的远征。"}
	exp["run_status"] = "paused"
	return {"ok": true, "message": "远征已暂停（不等于撤退，不改变进度和资源）。"}

static func resume(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or str(exp.get("run_status", "")) != "paused":
		return {"ok": false, "message": "当前没有已暂停的远征。"}
	exp["run_status"] = "in_progress"
	return {"ok": true, "message": "远征继续。"}

static func retreat(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or not ACTIVE_STATUSES.has(str(exp.get("run_status", ""))):
		return {"ok": false, "message": "当前没有进行中的远征。"}
	exp["run_status"] = "ended" if str(exp.get("mode", "dungeon")) == "infinite" else "retreated"
	(exp["battle_history"] as Array).append({"battle_id": "retreat", "stage_id": str(Catalog.stage_for(str(exp.get("dungeon_id", "")), str(exp.get("mode", "dungeon")), int(exp.get("current_stage", 1))).get("stage_id", "")),
		"result": "retreat", "duration": 0, "dead_count": 0, "injured_count": 0,
		"summary": "主动%s；等待结算。" % ("结束" if str(exp.get("mode", "dungeon")) == "infinite" else "撤退")})
	return {"ok": true, "message": "已%s，等待结算。" % ("结束远征" if str(exp.get("run_status", "")) == "ended" else "撤退")}

# ---------------- 存档快照 ----------------

static func save_snapshot(state: Dictionary) -> Dictionary:
	return {
		"expedition": (state.get("expedition", {}) as Dictionary).duplicate(true) if state.get("expedition") is Dictionary else {},
		"dungeon_progress": (state.get("dungeon_progress", {}) as Dictionary).duplicate(true) if state.get("dungeon_progress") is Dictionary else {},
	}

static func restore_snapshot(state: Dictionary, snapshot: Dictionary) -> bool:
	if not snapshot is Dictionary:
		return false
	if not snapshot.get("expedition") is Dictionary or not snapshot.get("dungeon_progress") is Dictionary:
		return false
	state["expedition"] = (snapshot.get("expedition", {}) as Dictionary).duplicate(true)
	state["dungeon_progress"] = (snapshot.get("dungeon_progress", {}) as Dictionary).duplicate(true)
	return true

# ---------------- UI 视图 ----------------

static func view(state: Dictionary) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {}) if state.get("expedition") is Dictionary else {}
	if exp.is_empty():
		return {"active": false, "message": "当前没有远征。"}
	var stage := Catalog.stage_for(str(exp.get("dungeon_id", "")), str(exp.get("mode", "dungeon")), int(exp.get("current_stage", 1)))
	var kind := str(stage.get("kind", ""))
	var total := Catalog.stage_count(str(exp.get("dungeon_id", "")))
	var status := str(exp.get("run_status", ""))
	var labels: Dictionary = {"in_progress": "探索中", "awaiting_choice": "等待选择", "paused": "已暂停",
		"cleared": "已通关", "ended": "已结束", "retreated": "已撤退", "defeated": "战败", "wiped": "全军覆没",
		"in_battle": "战斗中", "awaiting_settlement": "待结算", "settled": "已结算"}
	var status_label: String = str(labels.get(status, status))
	var pending_choice: Dictionary = {}
	if status == "awaiting_choice" and not (exp.get("pending_choices", []) as Array).is_empty():
		var pc: Variant = (exp.get("pending_choices", []) as Array)[0]
		if pc is Dictionary:
			pending_choice = (pc as Dictionary).duplicate(true)
		return {
			"active": true, "dungeon_id": str(exp.get("dungeon_id", "")),
			"dungeon_name": str(Catalog.get_dungeon(str(exp.get("dungeon_id", ""))).get("name", exp.get("dungeon_id", ""))),
			"mode": str(exp.get("mode", "dungeon")), "run_status": status, "run_status_label": status_label,
			"stage_number": int(exp.get("current_stage", 1)), "stage_name": str(stage.get("name", "")),
			"stage_kind": kind, "stage_kind_label": Catalog.format_stage_kind(kind),
			"total_stages": total, "depth": int(exp.get("current_stage", 1)),
			"checkpoints_unlocked": (exp.get("checkpoints_unlocked", []) as Array).duplicate(),
			"last_checkpoint": str(exp.get("last_checkpoint", "")),
			"infinite_best_depth": int(exp.get("infinite_best_depth", 0)),
			"pending_choice": pending_choice,
			"can_advance": false, "can_choose": true, "can_pause": false, "can_resume": false, "can_retreat": false, "can_restart": true,
			"pending_rewards_count": (exp.get("pending_rewards", []) as Array).size(),
			"dead_count": (exp.get("dead_soldier_ids", []) as Array).size(),
			"injured_count": (exp.get("injured_soldier_ids", []) as Array).size(),
		}
	return {
		"active": ACTIVE_STATUSES.has(status), "dungeon_id": str(exp.get("dungeon_id", "")),
		"dungeon_name": str(Catalog.get_dungeon(str(exp.get("dungeon_id", ""))).get("name", exp.get("dungeon_id", ""))),
		"mode": str(exp.get("mode", "dungeon")), "run_status": status, "run_status_label": status_label,
		"stage_number": int(exp.get("current_stage", 1)), "stage_name": str(stage.get("name", "")),
		"stage_kind": kind, "stage_kind_label": Catalog.format_stage_kind(kind),
		"total_stages": total, "depth": int(exp.get("current_stage", 1)),
		"checkpoints_unlocked": (exp.get("checkpoints_unlocked", []) as Array).duplicate(),
		"last_checkpoint": str(exp.get("last_checkpoint", "")),
		"infinite_best_depth": int(exp.get("infinite_best_depth", 0)),
		"pending_choice": {},
		"can_advance": status == "in_progress", "can_choose": false,
		"can_pause": status == "in_progress", "can_resume": status == "paused",
		"can_retreat": ACTIVE_STATUSES.has(status), "can_restart": ENDED_STATUSES.has(status) or status == "settled",
		"pending_rewards_count": (exp.get("pending_rewards", []) as Array).size(),
		"dead_count": (exp.get("dead_soldier_ids", []) as Array).size(),
		"injured_count": (exp.get("injured_soldier_ids", []) as Array).size(),
	}

# ---------------- 威胁 / 入侵预留入口（Phase 1 仅接口，不推进真实威胁） ----------------

static func threat_site_for(dungeon_id: String) -> String:
	match dungeon_id:
		"dungeon_forest_ruins": return "ruins"
		"dungeon_abandoned_mine": return "mine"
		"dungeon_necropolis": return "necropolis"
		_: return ""

static func _threat_changes_for_stage(stage: Dictionary) -> Dictionary:
	var dungeon_id := str(stage.get("dungeon_id", ""))
	var site := threat_site_for(dungeon_id)
	if site.is_empty():
		return {}
	var kind := str(stage.get("kind", ""))
	if kind == "boss":
		return {"site_id": site, "kind": "cleared"}
	if kind == "elite":
		return {"site_id": site, "kind": "pushed"}
	return {}

static func build_invasion_request(state: Dictionary, site_id: String, threat_level: int = 1) -> Dictionary:
	var dungeon_id := ""
	match site_id:
		"ruins": dungeon_id = "dungeon_forest_ruins"
		"mine": dungeon_id = "dungeon_abandoned_mine"
		"necropolis": dungeon_id = "dungeon_necropolis"
	if dungeon_id.is_empty() or not Catalog.has_dungeon(dungeon_id):
		return {"ok": false, "message": "未知威胁地点：%s" % site_id}
	var level := clampi(threat_level, 1, 3)
	var stage := Catalog.stage_for(dungeon_id, "dungeon", 5)
	var units: Array = (stage.get("enemy_units", []) as Array).duplicate(true)
	for u in units:
		if u is Dictionary:
			u["count"] = maxi(1, int(u.get("count", 1)) * level)
	return {"ok": true, "request_kind": "invasion", "site_id": site_id, "dungeon_id": dungeon_id,
		"threat_level": level, "enemy_units": units, "message": "入侵战斗请求（预留入口，威胁推进由 DSH6/2.1 侧负责）。"}

static func invasion_settlement(site_id: String, battle_result: Dictionary) -> Dictionary:
	if str(battle_result.get("result", "")) == "win":
		return {"ok": true, "site_id": site_id, "threat_delta": -1, "message": "击退入侵，威胁下降。"}
	return {"ok": true, "site_id": site_id, "threat_delta": 1, "message": "入侵造成损失，威胁上升。"}
