extends SceneTree
## DSH6 整合冒烟（2026-12-31）：DSH4 ExplorationService（20 关副本） + 真实 DSH1/DSH2/DSH3 链。
## 不走 DSH4 的 mock：resolver = DSH3 Dsh1Bridge（真 DSH1 引擎 + 八悖论钩子 + DSH2 队伍 + DSH3 敌人）。
## 记录真实战斗结果（可能 wiped）并校验整合契约：BattleRequest/BattleResult/ExpeditionResult/结算幂等。
## 不属于 DSH4 的 3 套测试，也不是平衡验收；真实平衡结论见输出。
const Contracts = preload("res://core/contracts/contracts.gd")
const Presets = preload("res://core/integration/presets.gd")
const Data = preload("res://core/integration/data_loader.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const Exploration = preload("res://core/dungeon/exploration_service.gd")
const DungeonCatalog = preload("res://core/dungeon/dungeon_catalog.gd")
const Settlement = preload("res://core/rewards/settlement.gd")
const BridgeResolver = preload("res://tests/dsh4_bridge_resolver.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _auto_choose(state: Dictionary) -> bool:
	var exp: Dictionary = state.get("expedition", {})
	if str(exp.get("run_status", "")) != "awaiting_choice":
		return false
	var pending: Array = exp.get("pending_choices", [])
	if pending.is_empty():
		return false
	for choice in pending[0].get("choices", []):
		if bool(choice.get("can_choose", false)):
			return bool(Exploration.choose(state, str(choice.get("choice_id", ""))).get("ok", false))
	return false

## 跑一个副本直到结束；返回 {status, stage, battles, advances, request_ok}
func _run(state: Dictionary, label: String) -> Dictionary:
	var req: Dictionary = ExpeditionService.build_default_request(state, {
		"dungeon_id": "dungeon_forest_ruins", "mode": "dungeon", "control_mode": "manual",
		"supplies": {"food": 30}, "random_seed": 20261228, "expedition_id": "exp_dsh4_real_" + label})
	var started: Dictionary = Exploration.start(state, req)
	check(bool(started.get("ok", false)), label + "：ExplorationService.start 成功 " + str(started.get("message", "")))
	var resolver = BridgeResolver.new()
	var guard := 0
	var advances := 0
	var request_ok := true
	while guard < 160:
		guard += 1
		var status := str(state.get("expedition", {}).get("run_status", ""))
		if Exploration.ENDED_STATUSES.has(status) or status == "settled" or status == "awaiting_settlement":
			break
		if status == "awaiting_choice":
			if not _auto_choose(state):
				break
			continue
		if status != "in_progress":
			break
		var battle_req: Dictionary = Exploration.battle_request(state)
		if not battle_req.is_empty():
			var vr := Contracts.validate_battle_request(battle_req)
			if not vr.ok:
				request_ok = false
				printerr(label + " battle_request invalid: " + Contracts.summary(vr))
				break
		var adv: Dictionary = Exploration.advance(state, {}, resolver)
		if bool(adv.get("ok", false)):
			advances += 1
		else:
			printerr(label + " advance failed: " + str(adv.get("message", "")))
			break
	var status2 := str(state.get("expedition", {}).get("run_status", ""))
	var battles := 0
	if state.get("expedition", {}).get("battle_history") is Array:
		battles = (state.expedition.battle_history as Array).size()
	print("[DSH4 real flow] %s: status=%s current_stage=%s battles=%d advances=%d guards=%d" % [label, status2, str(state.expedition.get("current_stage", "?")), battles, advances, guard])
	return {"status": status2, "stage": int(state.expedition.get("current_stage", 0)), "battles": battles, "advances": advances, "request_ok": request_ok, "guard_hit": guard >= 160}

func _finish(state: Dictionary, label: String) -> void:
	# 结束时结算（DSH6 Settlement 消费 DSH4 状态）
	var status := str(state.get("expedition", {}).get("run_status", ""))
	if not Exploration.ENDED_STATUSES.has(status):
		return
	var result: Dictionary = Settlement.build_result(state)
	check(not result.is_empty(), label + "：DSH6 Settlement 可从 DSH4 状态生成 ExpeditionResult")
	if result.is_empty():
		return
	var vr := Contracts.validate_expedition_result(result)
	check(vr.ok, label + "：结果过契约 " + Contracts.summary(vr))
	var applied: Dictionary = Settlement.apply_result(state, result)
	check(bool(applied.get("ok", false)) and not bool(applied.get("already_applied", true)), label + "：DSH6 结算入账成功")
	var warehouse_before: Dictionary = (state.warehouse as Dictionary).duplicate(true)
	var again: Dictionary = Settlement.apply_result(state, result)
	check(bool(again.get("already_applied", false)), label + "：重复结算幂等")
	check(state.warehouse == warehouse_before, label + "：重复结算不改仓库")

func _initialize() -> void:
	check(int(DungeonCatalog.stage_count("dungeon_forest_ruins")) == 20, "林间废墟 20 关")

	# ---- 场景 1：正常开局（10 名成年民兵） ----
	var s1: Dictionary = Presets.normal_starter()
	var r1: Dictionary = _run(s1, "normal_starter")
	check(r1.request_ok, "normal_starter：ExplorationService 生成的 BattleRequest 始终过契约")
	check(r1.advances >= 1, "normal_starter：至少成功推进 1 次（真实 DSH1 战斗 %d 场）" % r1.battles)
	check(not r1.guard_hit, "normal_starter：无死循环")
	check(Exploration.ENDED_STATUSES.has(r1.status), "normal_starter：真实链路最终进入结束状态（%s）" % r1.status)
	check(int(s1.expedition.get("highest_stage", 0)) >= 1, "normal_starter：记录最高到达关卡")
	_finish(s1, "normal_starter")

	# ---- 场景 2：高等级测试预设（10 名 12 级剑士） ----
	var s2: Dictionary = Presets.build_state(Data.preset("preset_high_level"))
	var r2: Dictionary = _run(s2, "high_level")
	check(r2.request_ok, "high_level：BattleRequest 始终过契约")
	check(r2.battles >= r1.battles, "high_level：推进得比新手远（%d 场 vs %d 场）" % [r2.battles, r1.battles])
	check(not r2.guard_hit, "high_level：无死循环")
	check(Exploration.ENDED_STATUSES.has(r2.status), "high_level：进入结束状态（%s）" % r2.status)
	_finish(s2, "high_level")

	print("DUNGEON DSH4 REAL FLOW: %d checks, %d failures" % [checks, failures])
	print("BALANCE FINDING: normal_starter status=%s stage=%d battles=%d | high_level status=%s stage=%d battles=%d" % [r1.status, r1.stage, r1.battles, r2.status, r2.stage, r2.battles])
	quit(1 if failures > 0 else 0)
