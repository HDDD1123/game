extends SceneTree
## DSH4 Phase 1 探索流程测试（模拟战斗结果）：开始/推进/奇遇/强化/奖励/哨站/失败/撤退/暂停/读档/重新挑战/通关/无限 100+ 层。
const Presets = preload("res://core/integration/presets.gd")
const Contracts = preload("res://core/contracts/contracts.gd")
const Settlement = preload("res://core/rewards/settlement.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const Exploration = preload("res://core/dungeon/exploration_service.gd")
const Catalog = preload("res://core/dungeon/dungeon_catalog.gd")
const Resolver = preload("res://tests/dsh4_scripted_resolver.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _request(state: Dictionary, options: Dictionary = {}) -> Dictionary:
	var base := {
		"dungeon_id": "dungeon_forest_ruins", "mode": "dungeon", "control_mode": "manual",
		"supplies": {"food": 30}, "random_seed": 20261228, "expedition_id": "exp_test_0001",
	}
	for k in options:
		base[k] = options[k]
	return ExpeditionService.build_default_request(state, base)

func _auto_choose(state: Dictionary) -> bool:
	var exp: Dictionary = state.get("expedition", {})
	if str(exp.get("run_status", "")) != "awaiting_choice":
		return false
	var pending_choices: Array = exp.get("pending_choices", [])
	if pending_choices.is_empty():
		return false
	var pc: Dictionary = pending_choices[0]
	for c in pc.get("choices", []):
		if bool(c.get("can_choose", false)):
			var r: Dictionary = Exploration.choose(state, str(c.get("choice_id", "")))
			if not bool(r.get("ok", false)):
				printerr("choose failed: ", r.get("message", ""))
			return bool(r.get("ok", false))
	return false

func _drive(state: Dictionary, resolver, max_steps: int = 80) -> String:
	var guard := 0
	while guard < max_steps:
		guard += 1
		var status := str(state.get("expedition", {}).get("run_status", ""))
		if Exploration.ENDED_STATUSES.has(status) or status == "settled":
			break
		if status == "awaiting_choice":
			if not _auto_choose(state):
				break
		elif status == "in_progress":
			var adv: Dictionary = Exploration.advance(state, {}, resolver)
			if not bool(adv.get("ok", false)):
				break
		else:
			break
	return str(state.get("expedition", {}).get("run_status", ""))

func _initialize() -> void:
	var catalog_check: Dictionary = Catalog.validate()
	check(bool(catalog_check.get("ok", false)), "地下城数据自检通过：%s" % str(catalog_check.get("errors", [])))

	# ---------- 1. 开始 / 校验 ----------
	var state: Dictionary = Presets.normal_starter()
	var food_before := int(state.warehouse.resources.food)
	var req := _request(state)
	check(bool(Contracts.validate_expedition_request(req).get("ok", false)), "默认请求过契约校验")
	var started: Dictionary = Exploration.start(state, req)
	check(bool(started.get("ok", false)), "开始远征：%s" % started.get("message", ""))
	check(int(state.warehouse.resources.food) == food_before - 30, "开始远征扣除补给")
	check(Exploration.has_active_expedition(state), "远征进行中")
	var exp_check: Dictionary = Contracts.validate_expedition_state(state.expedition)
	check(bool(exp_check.get("ok", false)), "ExpeditionState 符合契约：%s" % str(exp_check.get("errors", [])))
	check(int(state.expedition.current_stage) == 1 and int(state.expedition.highest_stage) == 1, "从第 1 关开始")
	check(not bool(Exploration.start(state, req).get("ok", false)), "已有远征时不能再开始")
	var view := Exploration.view(state)
	check(bool(view.get("active", false)) and str(view.get("dungeon_name", "")) == "林间废墟", "view 给出副本名")
	check(bool(view.get("can_pause", false)) and bool(view.get("can_retreat", false)) and bool(view.get("can_advance", false)), "view 给出可执行操作")
	var stage1: Dictionary = Exploration.current_stage(state)
	check(str(stage1.get("stage_id", "")) == "stage_forest_01" and str(stage1.get("kind", "")) == "normal", "当前关是第 1 关普通战斗")
	check((stage1.get("enemy_units", []) as Array).size() >= 1, "当前关带 enemy_units")
	var breq: Dictionary = Exploration.battle_request(state)
	check(bool(Contracts.validate_battle_request(breq).get("ok", false)), "battle_request 符合 BattleRequest 契约：%s" % Contracts.summary(Contracts.validate_battle_request(breq)))
	check((breq.get("friendly_units", []) as Array).size() >= 1 and (breq.get("enemy_units", []) as Array).size() >= 1, "battle_request 带我方与敌人")
	check(str(breq.get("stage_id", "")) == "stage_forest_01" and int(breq.get("random_seed", 0)) != 0, "battle_request 带关卡与随机种子")
	var fr0: Dictionary = (breq.get("friendly_units", []) as Array)[0]
	check(fr0.get("soldier_ids") is Array and (fr0.get("soldier_ids") as Array).size() >= 1, "friendly_units 保留真实 soldier_ids（供伤亡回写）")

	# 非法请求
	var bad_state: Dictionary = Presets.normal_starter()
	var bad_req := _request(bad_state, {"start_stage": 21})
	check(not bool(Exploration.start(bad_state, bad_req).get("ok", false)), "起点超出关卡数被拒")
	check(not bool(Exploration.start(bad_state, _request(bad_state, {"dungeon_id": "dungeon_nope"})).get("ok", false)), "未知副本被拒")
	check(not bool(Exploration.start(bad_state, _request(bad_state, {"start_checkpoint_id": "checkpoint_stage_forest_05", "start_stage": 6})).get("ok", false)), "未解锁哨站出发被拒")
	var over_supply_req := _request(bad_state)
	over_supply_req["supplies"] = {"food": 999}
	check(not bool(Exploration.start(bad_state, over_supply_req).get("ok", false)), "补给不足被拒")
	check(Exploration.available_start_points(bad_state, "dungeon_forest_ruins").size() == 1, "初始只有入口一个出发点")

	# ---------- 2. 暂停 / 恢复 ----------
	var resolver := Resolver.new()
	var pause_state: Dictionary = Presets.normal_starter()
	check(bool(Exploration.start(pause_state, _request(pause_state, {"expedition_id": "exp_pause"})).get("ok", false)), "暂停样例开始")
	check(bool(Exploration.pause(pause_state).get("ok", false)), "暂停成功")
	check(str(pause_state.expedition.run_status) == "paused", "状态 paused")
	check(not bool(Exploration.advance(pause_state, {}, resolver).get("ok", false)), "暂停时不能推进")
	check(int(pause_state.expedition.current_stage) == 1, "暂停不改变进度")
	var pause_view := Exploration.view(pause_state)
	check(bool(pause_view.get("can_resume", false)) and not bool(pause_view.get("can_advance", false)), "暂停视图给 resume")
	check(bool(Exploration.resume(pause_state).get("ok", false)) and str(pause_state.expedition.run_status) == "in_progress", "恢复成功")

	# ---------- 3. 三个副本完整通关（手动，模拟全胜） ----------
	for dungeon_id in Catalog.all_ids():
		var s: Dictionary = Presets.normal_starter()
		var rq := _request(s, {"dungeon_id": dungeon_id, "supplies": {"food": 40}, "expedition_id": "exp_clear_" + str(dungeon_id).trim_prefix("dungeon_")})
		var st: Dictionary = Exploration.start(s, rq)
		check(bool(st.get("ok", false)), "%s 开始远征：%s" % [dungeon_id, st.get("message", "")])
		var res := Resolver.new()
		var final_status := _drive(s, res, 120)
		check(final_status == "cleared", "%s 20 关全部通关（%s，推进 %d 次战斗）" % [dungeon_id, final_status, res.calls])
		check((s.expedition.cleared_stage_ids as Array).size() == 20, "%s 通关记录 20 关" % dungeon_id)
		var checkpoints: Array = s.expedition.checkpoints_unlocked
		check(checkpoints.size() == 3, "%s 解锁 3 个哨站（实际 %d）" % [dungeon_id, checkpoints.size()])
		check(str(s.expedition.last_checkpoint).begins_with("checkpoint_stage_"), "%s 记录最近哨站" % dungeon_id)
		check((s.expedition.encounter_history as Array).size() == 3, "%s 经历 3 次奇遇" % dungeon_id)
		check((s.expedition.temporary_modifiers as Array).size() >= 1, "%s 获得临时强化" % dungeon_id)
		check((s.expedition.pending_rewards as Array).size() > 0, "%s 有待结算奖励" % dungeon_id)
		check((s.expedition.battle_history as Array).size() == 14, "%s 战斗历史 14 场（实际 %d）" % [dungeon_id, (s.expedition.battle_history as Array).size()])
		check((s.expedition.stage_history as Array).size() >= 20, "%s 节点历史覆盖全部节点" % dungeon_id)
		var prog: Dictionary = s.dungeon_progress.get(dungeon_id, {})
		check((prog.get("checkpoints", []) as Array).size() == 3, "%s 进度记录哨站" % dungeon_id)
		check((prog.get("cleared_stages", []) as Array).size() == 20, "%s 进度记录已清关卡" % dungeon_id)
		var v2 := Exploration.view(s)
		check(str(v2.get("run_status", "")) == "cleared" and bool(v2.get("can_restart", false)), "%s 通关视图允许重新挑战" % dungeon_id)
		var state_check: Dictionary = Contracts.validate_expedition_state(s.expedition)
		check(bool(state_check.get("ok", false)), "%s 通关状态仍符合契约" % dungeon_id)
		# 与 DSH6 结算接口联调
		var result: Dictionary = Settlement.build_result(s)
		check(not result.is_empty() and str(result.get("result", "")) == "cleared", "%s 结算结果 cleared" % dungeon_id)
		var applied: Dictionary = Settlement.apply_result(s, result)
		check(bool(applied.get("ok", false)) and not bool(applied.get("already_applied", false)), "%s 结算应用成功" % dungeon_id)
		var again: Dictionary = Settlement.apply_result(s, result)
		check(bool(again.get("already_applied", false)), "%s 重复结算不重复发放" % dungeon_id)
		var available: Array = Exploration.available_start_points(s, dungeon_id)
		check(available.size() == 4, "%s 入口 + 3 哨站共 4 个出发点（实际 %d）" % [dungeon_id, available.size()])

	# ---------- 4. 失败 / 全灭 / 撤退 ----------
	var s_def: Dictionary = Presets.normal_starter()
	Exploration.start(s_def, _request(s_def, {"expedition_id": "exp_defeat"}))
	var r_def := Resolver.new()
	r_def.outcomes = ["lose"]
	var adv_def: Dictionary = Exploration.advance(s_def, {}, r_def)
	check(bool(adv_def.get("ok", false)) and str(adv_def.get("run_status", "")) == "defeated", "战斗失败 → defeated")
	check(not Exploration.has_active_expedition(s_def), "战败后不能继续推进")
	check(not bool(Exploration.advance(s_def, {}, r_def).get("ok", false)), "战败后 advance 被拒")

	var s_wipe: Dictionary = Presets.normal_starter()
	Exploration.start(s_wipe, _request(s_wipe, {"expedition_id": "exp_wipe"}))
	var all_ids: Array = s_wipe.expedition.started_soldier_ids.duplicate()
	var r_wipe := Resolver.new()
	r_wipe.outcomes = ["lose"]
	r_wipe.dead_by_call[1] = all_ids
	var adv_wipe: Dictionary = Exploration.advance(s_wipe, {}, r_wipe)
	check(str(adv_wipe.get("run_status", "")) == "wiped", "全员阵亡 → wiped")
	var all_dead := true
	for sid in all_ids:
		if bool(s_wipe.soldiers[sid].is_alive):
			all_dead = false
	check(all_dead, "阵亡士兵在 state.soldiers 中标记死亡")
	check((s_wipe.expedition.dead_soldier_ids as Array).size() == all_ids.size(), "死亡名单 ⊆ 出征名单且无重复")
	var restart_after_wipe: Dictionary = Exploration.restart(s_wipe, {"expedition_id": "exp_after_wipe"})
	check(not bool(restart_after_wipe.get("ok", false)), "全员阵亡且默认编队无人时不能开始（需重新编队）")

	var s_ret: Dictionary = Presets.normal_starter()
	Exploration.start(s_ret, _request(s_ret, {"expedition_id": "exp_retreat"}))
	Exploration.advance(s_ret, {}, Resolver.new())
	check(bool(Exploration.retreat(s_ret).get("ok", false)) and str(s_ret.expedition.run_status) == "retreated", "主动撤退 → retreated")
	check(not bool(Exploration.retreat(s_ret).get("ok", false)), "已结束不能再次撤退")
	var ret_settle: Dictionary = Settlement.build_result(s_ret)
	check(str(ret_settle.get("result", "")) == "retreated", "撤退可结算（DSH6 结算接口）")

	# ---------- 5. 哨站进度 + 重新挑战（阵亡不复生、补给不退回） ----------
	var s_cp: Dictionary = Presets.normal_starter()
	var started_cp: Dictionary = Exploration.start(s_cp, _request(s_cp, {"expedition_id": "exp_cp", "supplies": {"food": 40}}))
	check(bool(started_cp.get("ok", false)), "哨站样例开始")
	var cp_started_ids: Array = s_cp.expedition.started_soldier_ids.duplicate()
	var victim_a: String = str(cp_started_ids[0])
	var victim_b: String = str(cp_started_ids[1])
	var r_cp := Resolver.new()
	r_cp.dead_by_call[3] = [victim_a]  # 第 3 场战斗（关卡 3 的精英）阵亡 1 人
	var guard := 0
	while guard < 60 and not (s_cp.expedition.checkpoints_unlocked as Array).has("checkpoint_stage_forest_05"):
		guard += 1
		var st_now := str(s_cp.expedition.run_status)
		if st_now == "awaiting_choice":
			_auto_choose(s_cp)
		elif st_now == "in_progress":
			Exploration.advance(s_cp, {}, r_cp)
		else:
			break
	check((s_cp.expedition.checkpoints_unlocked as Array).has("checkpoint_stage_forest_05"), "清完第 5 关解锁哨站 5")
	check(str(s_cp.expedition.last_checkpoint) == "checkpoint_stage_forest_05", "最近哨站记录为 stage_forest_05")
	check(not bool(s_cp.soldiers[victim_a].is_alive), "阵亡者 victim_a 保持死亡")
	var cp_points: Array = Exploration.available_start_points(s_cp, "dungeon_forest_ruins")
	check(cp_points.size() == 2 and int(cp_points[1].start_stage) == 6, "解锁一个哨站后有入口 + 第 6 关出发点")
	# 让下一次战斗失败（再死一人）
	var food_before_retry := int(s_cp.warehouse.resources.food)
	r_cp.outcomes = ["lose"]
	r_cp.dead_by_call[r_cp.calls + 1] = [victim_b]
	var adv_cp: Dictionary = Exploration.advance(s_cp, {}, r_cp)
	check(not Exploration.has_active_expedition(s_cp), "战败结束，可重新挑战")
	check(not bool(s_cp.soldiers[victim_b].is_alive), "victim_b 阵亡")
	# 重新挑战：从哨站 5（第 6 关）
	var restart_cp: Dictionary = Exploration.restart(s_cp, {"checkpoint_id": "checkpoint_stage_forest_05", "expedition_id": "exp_cp_retry", "supplies": {"food": 10}})
	check(bool(restart_cp.get("ok", false)), "从哨站重新挑战成功：%s" % restart_cp.get("message", ""))
	check(int(s_cp.expedition.start_stage) == 6 and int(s_cp.expedition.current_stage) == 6, "哨站 5 → 从第 6 关重新出发")
	check(int(s_cp.warehouse.resources.food) == food_before_retry - 10, "重新挑战重新扣补给（旧补给不退回）")
	var new_ids: Array = s_cp.expedition.started_soldier_ids
	check(not new_ids.has(victim_a) and not new_ids.has(victim_b), "重新编队不含阵亡者")
	check(not bool(s_cp.soldiers[victim_a].is_alive) and not bool(s_cp.soldiers[victim_b].is_alive), "重新挑战不复生阵亡者")
	check((s_cp.expedition.temporary_modifiers as Array).is_empty(), "重新挑战清空临时强化")
	check((s_cp.expedition.checkpoints_unlocked as Array).is_empty(), "本次远征尚未新解锁哨站")
	# 无哨站：从入口重新开始
	var s_nocp: Dictionary = Presets.normal_starter()
	Exploration.start(s_nocp, _request(s_nocp, {"expedition_id": "exp_nocp"}))
	Exploration.advance(s_nocp, {}, Resolver.new())
	Exploration.retreat(s_nocp)
	check(Exploration.available_start_points(s_nocp, "dungeon_forest_ruins").size() == 1, "未解锁哨站时只有入口")
	var restart_entrance: Dictionary = Exploration.restart(s_nocp, {"dungeon_id": "dungeon_forest_ruins", "expedition_id": "exp_nocp_retry"})
	check(bool(restart_entrance.get("ok", false)) and int(s_nocp.expedition.start_stage) == 1, "无哨站从入口重新开始")

	# ---------- 6. 奇遇：选项效果 / 代价 / 临时强化 / 奖励节点 / 强化节点 ----------
	var s_enc: Dictionary = Presets.normal_starter()
	Exploration.start(s_enc, _request(s_enc, {"expedition_id": "exp_enc", "supplies": {"food": 40}}))
	var r_enc := Resolver.new()
	# 推进到第 4 关（奇遇）
	guard = 0
	while guard < 20 and str(s_enc.expedition.run_status) != "awaiting_choice":
		guard += 1
		Exploration.advance(s_enc, {}, r_enc)
		if str(s_enc.expedition.run_status) == "awaiting_choice":
			break
	check(str(s_enc.expedition.run_status) == "awaiting_choice", "第 4 关进入奇遇等待选择")
	check(int(s_enc.expedition.current_stage) == 4, "奇遇发生在第 4 关")
	var pc: Dictionary = s_enc.expedition.pending_choices[0]
	check(str(pc.get("type", "")) == "encounter" and (pc.get("choices", []) as Array).size() >= 2, "奇遇给至少 2 个选项")
	var ev_view := Exploration.view(s_enc)
	check(bool(ev_view.get("can_choose", false)) and str(ev_view.get("run_status_label", "")) == "等待选择", "奇遇视图给等待选择")
	var before_rewards := (s_enc.expedition.pending_rewards as Array).size()
	var chosen: Dictionary = Exploration.choose(s_enc, "take_food")
	check(bool(chosen.get("ok", false)), "奇遇选择成功")
	check((s_enc.expedition.encounter_history as Array).size() == 1, "记入奇遇历史")
	check((s_enc.expedition.pending_rewards as Array).size() > before_rewards, "奇遇奖励进入待结算")
	check(str(s_enc.expedition.run_status) == "in_progress", "选择后回到 in_progress")
	check(not bool(Exploration.choose(s_enc, "take_food").get("ok", false)), "没有待选择时 choose 被拒")
	check(int(s_enc.expedition.highest_stage) >= 5, "奇遇完成后推进到下一关")
	# 原样核对效果：take_food 应给粮 +8（入 pending_rewards），不再写死
	var found_food := false
	for rw in s_enc.expedition.pending_rewards:
		if str(rw.get("source", "")) == "event" and str(rw.get("kind", "")) == "resource" and str(rw.get("target_id", "")) == "food" and int(rw.get("amount", 0)) == 8:
			found_food = true
	check(found_food, "奇遇选择效果（粮 +8）记入待结算奖励")

	# 奇遇代价不足：荒废矿井第 13 关（enc_trapped_miners 的 rescue 需 3 粮）
	var s_cost: Dictionary = Presets.normal_starter()
	Exploration.start(s_cost, _request(s_cost, {"dungeon_id": "dungeon_abandoned_mine", "expedition_id": "exp_cost", "supplies": {"food": 30}}))
	s_cost.expedition.current_stage = 13
	s_cost.expedition.highest_stage = 13
	s_cost.expedition.remaining_supplies = {"food": 2}
	var adv_cost: Dictionary = Exploration.advance(s_cost, {}, Resolver.new())
	check(bool(adv_cost.get("awaiting_choice", false)), "矿井第 13 关进入奇遇")
	var rescue_can := false
	for c in s_cost.expedition.pending_choices[0].choices:
		if str(c.choice_id) == "rescue":
			rescue_can = bool(c.can_choose)
	check(not rescue_can, "代价 3 粮的选项在只剩 1 粮时不可选")
	check(not bool(Exploration.choose(s_cost, "rescue").get("ok", false)), "不可选选项被拒")
	check(str(s_cost.expedition.run_status) == "awaiting_choice", "被拒后仍停在等待选择")
	var take_gear: Dictionary = Exploration.choose(s_cost, "take_gear")
	check(bool(take_gear.get("ok", false)), "不扣粮的选项可选")
	check(str(s_cost.expedition.run_status) == "in_progress", "选择后继续")

	# 强化节点（林间废墟第 14 关）与奖励节点（第 8 关）：靠自动选择走完用全通测试已覆盖；这里单项核对节点类型存在
	var kinds_seen := {}
	for st in Catalog.raw_stages("dungeon_forest_ruins"):
		kinds_seen[str(st.kind)] = true
	check(kinds_seen.has("event") and kinds_seen.has("reward") and kinds_seen.has("upgrade") and kinds_seen.has("boss"), "副本含奇遇/奖励/强化/首领节点")

	# ---------- 7. 存档 / 读档（JSON 往返后继续） ----------
	var s_save: Dictionary = Presets.normal_starter()
	Exploration.start(s_save, _request(s_save, {"expedition_id": "exp_save", "supplies": {"food": 40}}))
	var r_save := Resolver.new()
	# 推进到第 4 关奇遇（awaiting_choice）
	guard = 0
	while guard < 20 and str(s_save.expedition.run_status) != "awaiting_choice":
		guard += 1
		Exploration.advance(s_save, {}, r_save)
	var snapshot: Dictionary = Exploration.save_snapshot(s_save)
	var json_text := JSON.stringify(snapshot)
	# 新状态 + 恢复
	var s_load: Dictionary = Presets.normal_starter()
	var parsed: Variant = JSON.parse_string(json_text)
	check(parsed is Dictionary, "快照可 JSON 往返")
	check(Exploration.restore_snapshot(s_load, parsed), "快照可恢复到新状态")
	check(str(s_load.expedition.run_status) == "awaiting_choice", "读档后仍是等待选择")
	check(int(s_load.expedition.current_stage) == 4, "读档后仍在第 4 关")
	check((s_load.expedition.dead_soldier_ids as Array) == (s_save.expedition.dead_soldier_ids as Array), "读档后死亡名单一致")
	var load_choice: Dictionary = Exploration.choose(s_load, "take_food")
	check(bool(load_choice.get("ok", false)), "读档后可继续选择")
	var load_res := Resolver.new()
	var load_status := _drive(s_load, load_res, 120)
	check(load_status == "cleared", "读档后连续推进仍能通关（%s）" % load_status)
	var load_exp_check: Dictionary = Contracts.validate_expedition_state(s_load.expedition)
	check(bool(load_exp_check.get("ok", false)), "JSON 往返后 ExpeditionState 仍符合契约")

	# ---------- 8. 无限模式：连续 100+ 层，无通关只有主动结束 ----------
	var s_inf: Dictionary = Presets.normal_starter()
	s_inf.warehouse.resources.food = 5000
	Exploration.start(s_inf, _request(s_inf, {"mode": "infinite", "dungeon_id": "dungeon_forest_ruins", "expedition_id": "exp_inf", "supplies": {"food": 5000}}))
	var r_inf := Resolver.new()
	var inf_status := _drive(s_inf, r_inf, 1400)
	check(inf_status == "in_progress", "无限模式不会自动通关（%s，stage=%d status=%s calls=%d）" % [inf_status, int(s_inf.expedition.current_stage), str(s_inf.expedition.run_status), r_inf.calls])
	check(int(s_inf.expedition.current_stage) >= 101, "无限模式连续推进到 101 层以上（%d）" % int(s_inf.expedition.current_stage))
	check(int(s_inf.expedition.infinite_best_depth) >= 100, "无限模式最高纪录 ≥100")
	check((s_inf.expedition.checkpoints_unlocked as Array).is_empty(), "无限模式不产生哨站")
	var inf_stage: Dictionary = Exploration.current_stage(s_inf)
	check(str(inf_stage.get("stage_id", "")).contains("_inf_"), "无限模式 stage_id 使用 inf 前缀")
	check(int(s_inf.expedition.highest_stage) >= 101, "无限模式最高深度记录")
	check(bool(Exploration.retreat(s_inf).get("ok", false)) and str(s_inf.expedition.run_status) == "ended", "无限模式主动结束 → ended")
	var inf_settle: Dictionary = Settlement.build_result(s_inf)
	check(str(inf_settle.get("result", "")) == "ended", "无限模式结果 ended 可结算")

	# ---------- 9. 自动远征：默认不解锁哨站、不拿首通 ----------
	var s_auto: Dictionary = Presets.normal_starter()
	Exploration.start(s_auto, _request(s_auto, {"control_mode": "auto", "expedition_id": "exp_auto", "supplies": {"food": 40}}))
	var r_auto := Resolver.new()
	guard = 0
	while guard < 30 and int(s_auto.expedition.current_stage) <= 5:
		guard += 1
		if str(s_auto.expedition.run_status) == "awaiting_choice":
			_auto_choose(s_auto)
		elif str(s_auto.expedition.run_status) == "in_progress":
			Exploration.advance(s_auto, {}, r_auto)
		else:
			break
	check((s_auto.expedition.checkpoints_unlocked as Array).is_empty(), "自动远征默认不解锁哨站")
	var auto_first_clear := false
	for rw in s_auto.expedition.pending_rewards:
		if str(rw.get("source", "")) == "first_clear":
			auto_first_clear = true
	check(not auto_first_clear, "自动远征默认不拿首通奖励")
	check((s_auto.dungeon_progress.get("dungeon_forest_ruins", {}).get("first_clear_claimed", []) as Array).is_empty(), "自动远征不消耗首通资格")

	# ---------- 10. 重新挑战（无待结算直接通过 retreat→settle 后） ----------
	var s_re: Dictionary = Presets.normal_starter()
	Exploration.start(s_re, _request(s_re, {"expedition_id": "exp_re"}))
	Exploration.advance(s_re, {}, Resolver.new())
	Exploration.retreat(s_re)
	var settled_re: Dictionary = Settlement.apply_result(s_re, Settlement.build_result(s_re))
	check(bool(settled_re.get("ok", false)), "撤退结算应用成功")
	check(not Exploration.has_active_expedition(s_re), "结算后没有进行中的远征")
	var re_start: Dictionary = Exploration.restart(s_re, {"dungeon_id": "dungeon_forest_ruins", "expedition_id": "exp_re2"})
	check(bool(re_start.get("ok", false)), "结算后可重新挑战")
	check(str(s_re.expedition.expedition_id) == "exp_re2", "重新挑战生成新远征 ID")

	print("DSH4 EXPLORATION: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
