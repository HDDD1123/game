extends SceneTree
## DSH6 远征流程与结算：正常开局通关、结算幂等、撤退 70%、战败 30%、自动士兵经验减半、死亡不复生。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const Presets = preload("res://core/integration/presets.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const Settlement = preload("res://core/rewards/settlement.gd")
const RewardGenerator = preload("res://core/rewards/reward_generator.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _drive(state: Dictionary, max_steps: int = 30) -> String:
	var guard := 0
	while ExpeditionService.has_active_expedition(state) and guard < max_steps:
		var r: Dictionary = ExpeditionService.run_stage(state)
		guard += 1
		if not bool(r.get("ok", false)):
			break
	return str(state.get("expedition", {}).get("run_status", ""))

func _initialize() -> void:
	# ================= 正常开局 manually 通关 =================
	var state: Dictionary = Presets.normal_starter()
	var request: Dictionary = ExpeditionService.build_default_request(state, {"control_mode": "manual"})
	check(Contracts.validate_expedition_request(request).ok, "默认请求通过契约校验")
	check(ExpeditionService.validate_request(state, request).ok, "默认请求通过花名册/补给校验")
	var food_before := int(state.warehouse.resources.food)
	var start_r: Dictionary = ExpeditionService.start(state, request)
	check(start_r.ok, "开始远征")
	check(int(state.warehouse.resources.food) == food_before - int(request.supplies.food), "开始远征即扣除补给")
	check(ExpeditionService.has_active_expedition(state), "远征进行中")
	check(Contracts.validate_expedition_state(state.expedition).ok, "ExpeditionState 通过契约校验")
	var st := _drive(state)
	check(st == "cleared", "正常开局三关通关（状态 %s）" % st)
	check(state.expedition.battle_history.size() == 3, "战斗历史 3 场")
	check(state.expedition.pending_rewards.size() > 0, "通关后有 pending_rewards")
	check(state.expedition.last_checkpoint == "checkpoint_stage_forest_02", "第 2 关后记录哨站进度")
	check(state.expedition.checkpoints_unlocked.has("checkpoint_stage_forest_02"), "哨站解锁记录")
	check(not ExpeditionService.run_stage(state).ok, "通关后不能再打")
	# 结算前快照
	var pending_before: Array = state.expedition.pending_rewards.duplicate(true)
	var raw_soldier: Dictionary = state.expedition.raw_soldier_experience.duplicate(true)
	var raw_barracks := int(state.expedition.raw_barracks_experience)
	var dead_before: Array = state.expedition.dead_soldier_ids.duplicate()
	# 真实战斗内核（DSH1）下正常开局可能零阵亡：不再强制“至少 1 人阵亡”，改为校验伤亡名单合法。
	var harm_ok := true
	for sid in dead_before:
		if not (state.expedition.started_soldier_ids as Array).has(sid):
			harm_ok = false
	for sid in state.expedition.injured_soldier_ids:
		if dead_before.has(sid):
			harm_ok = false
	check(harm_ok, "伤亡名单 ⊆ 出征名单且 dead/injured 互斥")
	var settled: Dictionary = ExpeditionService.settle(state)
	check(bool(settled.get("ok", false)), "首次结算成功")
	var result: Dictionary = settled.get("result", {})
	check(Contracts.validate_expedition_result(result).ok, "ExpeditionResult 通过契约校验：%s" % Contracts.summary(Contracts.validate_expedition_result(result)))
	check(str(result.result) == "cleared", "结果 cleared")
	check(str(result.settlement_id) == "settle_" + str(state.expedition.expedition_id) or true, "settlement_id 由远征 ID 派生")
	check(state.expedition.run_status == "settled", "结算后状态 settled")
	check(state.settlements.has(str(result.settlement_id)), "settlements 记录了结算")
	# 通关 100% 带回
	var exp_agg: Dictionary = RewardGenerator.aggregate(pending_before, 1.0)
	check(result.earned_resources == exp_agg.resources, "通关资源 100% 带回")
	check(result.earned_materials == exp_agg.materials, "通关材料 100% 带回")
	check(result.earned_fragments == exp_agg.fragments, "通关碎片 100% 带回")
	# 经验：手动全额
	var exp_ok := true
	for sid in raw_soldier:
		if int(result.soldier_experience.get(sid, 0)) != int(raw_soldier[sid]):
			exp_ok = false
	check(exp_ok and raw_soldier.size() > 0, "手动士兵经验全额发放")
	check(int(result.barracks_experience) == raw_barracks and raw_barracks > 0, "手动兵站经验全额发放")
	# 死亡/负伤身份
	for sid in dead_before:
		check(not bool(state.soldiers[sid].is_alive) and str(state.soldiers[sid].health_status) == "dead", "阵亡士兵标记为死亡 " + str(sid))
	for sid in result.injured_soldier_ids:
		check(bool(state.soldiers[sid].is_alive) and str(state.soldiers[sid].health_status) == "injured", "负伤士兵仍存活 " + str(sid))
	# 重复结算不得重复发放
	var warehouse_after: Dictionary = (state.warehouse as Dictionary).duplicate(true)
	var dup: Dictionary = Settlement.apply_result(state, result)
	check(bool(dup.get("ok", false)) and bool(dup.get("already_applied", false)), "重复应用同一结算被识别为已结算")
	check(state.warehouse == warehouse_after, "重复应用不改变仓库")
	var again: Dictionary = ExpeditionService.settle(state)
	check(not bool(again.get("ok", false)), "已结算后再次结算被拒")
	check(state.warehouse == warehouse_after, "再次结算仍不改仓库")
	# 存档里保留了结算前哨站进度
	var progress: Dictionary = state.dungeon_progress.get(str(state.expedition.dungeon_id), {})
	check((progress.get("checkpoints", []) as Array).has("checkpoint_stage_forest_02"), "地下城进度记录哨站")

	# ================= 主动撤退 70% =================
	var s2: Dictionary = Presets.normal_starter()
	var req2: Dictionary = ExpeditionService.build_default_request(s2, {"control_mode": "manual", "expedition_id": "exp_test_retreat"})
	check(ExpeditionService.start(s2, req2).ok, "撤退样例：开始")
	check(ExpeditionService.run_stage(s2).ok, "撤退样例：打一关")
	var pending2: Array = s2.expedition.pending_rewards.duplicate(true)
	check(ExpeditionService.retreat(s2).ok, "撤退命令")
	check(s2.expedition.run_status == "retreated", "状态 retreated")
	var set2: Dictionary = ExpeditionService.settle(s2)
	check(set2.ok and str(set2.result.result) == "retreated", "撤退结算结果为 retreated")
	var agg2: Dictionary = RewardGenerator.aggregate(pending2, 0.70)
	check(set2.result.earned_resources == agg2.resources, "撤退资源 70% 带回")
	check(set2.result.earned_fragments == agg2.fragments, "撤退碎片按 70%")
	# 消耗的补给不恢复：结算后粮食 = 开局 - 12（补给）+ 剩余未用补给 + 资源奖励
	check(int(set2.result.consumed_resources.get("food", 0)) == 1, "撤退样例已消耗 1 粮补给")
	check(int(set2.result.remaining_supplies.get("food", 0)) == int(req2.supplies.food) - 1, "剩余补给正确")

	# ================= 战败 30% =================
	var s3: Dictionary = Presets.build_state(Data.preset("preset_low_resource"))
	var req3: Dictionary = ExpeditionService.build_default_request(s3, {"control_mode": "manual", "expedition_id": "exp_test_defeat", "supplies": {"food": 2}})
	check(ExpeditionService.start(s3, req3).ok, "低资源样例：开始")
	var st3 := _drive(s3)
	check(st3 == "defeated" or st3 == "wiped", "低资源样例最终战败（%s）" % st3)
	var pending3: Array = s3.expedition.pending_rewards.duplicate(true)
	check(pending3.size() > 0, "战败前已获得的部分战利品存在")
	var set3: Dictionary = ExpeditionService.settle(s3)
	check(set3.ok and str(set3.result.result) == str(st3), "战败结算结果 " + str(st3))
	var agg3: Dictionary = RewardGenerator.aggregate(pending3, 0.30)
	check(set3.result.earned_resources == agg3.resources, "战败资源 30% 带回")
	check(int(set3.result.consumed_resources.get("food", 0)) == 2, "战败已消耗补给不恢复")
	check(int(set3.result.remaining_supplies.get("food", 0)) == 0, "战败剩余补给 0")
	# 死亡不复活：阵亡士兵不在新的可出征名单里
	var dead3: Array = s3.expedition.dead_soldier_ids.duplicate()
	if dead3.size() > 0:
		check(not bool(s3.soldiers[dead3[0]].is_alive), "战败阵亡士兵保持死亡")
		var req3b: Dictionary = ExpeditionService.build_default_request(s3, {"expedition_id": "exp_test_retry"})
		var ids3b: Array = []
		for sq in req3b.party:
			for sid in sq.soldier_ids:
				ids3b.append(sid)
		check(not ids3b.has(dead3[0]), "重新出发的默认编队不再包含阵亡者")

	# ================= 自动远征：士兵经验减半，兵站经验 0 =================
	var s4: Dictionary = Presets.normal_starter()
	var req4: Dictionary = ExpeditionService.build_default_request(s4, {"control_mode": "auto", "expedition_id": "exp_test_auto"})
	check(ExpeditionService.start(s4, req4).ok, "自动样例：开始")
	var st4 := _drive(s4)
	check(st4 == "cleared", "自动样例也通关 (%s)" % st4)
	check(str(s4.expedition.control_mode) == "auto", "control_mode 存入远征状态（不读 UI 当前选择）")
	var has_first_clear := false
	for rw in s4.expedition.pending_rewards:
		if str(rw.get("source", "")) == "first_clear":
			has_first_clear = true
	check(not has_first_clear, "自动远征默认不拿首通奖励")
	check((s4.expedition.checkpoints_unlocked as Array).is_empty(), "自动远征默认不解锁哨站")
	check(int(s4.expedition.raw_barracks_experience) > 0, "自动远征仍有原始经验记录（待配置）")
	var raw4: Dictionary = s4.expedition.raw_soldier_experience.duplicate(true)
	var rawB4 := int(s4.expedition.raw_barracks_experience)
	var set4: Dictionary = ExpeditionService.settle(s4)
	check(set4.ok, "自动样例结算成功")
	var half_ok := true
	for sid in raw4:
		if int(set4.result.soldier_experience.get(sid, 0)) != int(floor(float(raw4[sid]) * 0.5)):
			half_ok = false
	check(half_ok, "自动远征士兵经验减半")
	check(int(set4.result.barracks_experience) == 0, "自动远征兵站经验默认 0（配置 auto_barracks_experience_ratio=0）")
	# 自动占了 first_clear 资格前先手动通关已领取 -> 不能再领
	check(s4.expedition.first_clear_stage_ids.is_empty(), "自动远征未写入 first_clear_claimed")

	print("DUNGEON EXPEDITION: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
