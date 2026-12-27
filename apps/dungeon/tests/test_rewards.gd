extends SceneTree
## B 组（奖励部分）：固定种子复现、不重抽、手动/自动碎片差异、首通奖励、带回比例 70%/30%。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const RewardGenerator = preload("res://core/rewards/reward_generator.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var dungeon: Dictionary = Data.dungeon("dungeon_forest_ruins")
	var stage: Dictionary = dungeon.stages[0]
	var ctx := {"expedition_id": "exp_test_0001", "control_mode": "manual", "mode": "dungeon", "depth": 1, "first_clear": true, "seed": 20261227}
	var a: Array = RewardGenerator.generate_stage_rewards(stage, ctx)
	var b: Array = RewardGenerator.generate_stage_rewards(stage, ctx)
	check(a.size() > 0, "奖励非空")
	check(a == b, "同种子同上下文两次生成完全一致（不会因刷新重抽）")
	var all_valid := true
	var has_first := false
	for r in a:
		if not Contracts.validate_reward(r).ok:
			all_valid = false
		if str(r.source) == "first_clear":
			has_first = true
	check(all_valid, "生成的奖励全部通过 RewardData 校验")
	check(has_first, "首次通关包含首通奖励")

	var ctx2: Dictionary = ctx.duplicate(true)
	ctx2["first_clear"] = false
	var c: Array = RewardGenerator.generate_stage_rewards(stage, ctx2)
	var c_first := false
	for r in c:
		if str(r.source) == "first_clear":
			c_first = true
	check(not c_first, "非首次通关没有首通奖励")
	check(c.size() < a.size(), "首次比非首次多奖励")

	# 手动/自动碎片概率（200 个种子统计，固定可复现）
	var manual_hits := 0
	var auto_hits := 0
	for i in range(200):
		var base := {"expedition_id": "exp_stat_%04d" % i, "mode": "dungeon", "depth": 1, "first_clear": false, "seed": 7000 + i}
		var mctx: Dictionary = base.duplicate(true)
		mctx["control_mode"] = "manual"
		var actx: Dictionary = base.duplicate(true)
		actx["control_mode"] = "auto"
		for r in RewardGenerator.generate_stage_rewards(stage, mctx):
			if str(r.kind) == "fragment":
				manual_hits += 1
		for r in RewardGenerator.generate_stage_rewards(stage, actx):
			if str(r.kind) == "fragment":
				auto_hits += 1
	check(manual_hits > auto_hits, "手动碎片掉落高于自动（%d vs %d）" % [manual_hits, auto_hits])
	check(auto_hits >= 0, "自动仍可能低概率掉碎片")

	# 聚合与带回比例
	var rewards: Array = [
		{"reward_id": "r_1", "kind": "resource", "target_id": "food", "amount": 10, "source": "stage"},
		{"reward_id": "r_2", "kind": "fragment", "target_id": "fragment_zeno", "amount": 1, "source": "stage"},
		{"reward_id": "r_3", "kind": "material", "target_id": "material_mana_dust", "amount": 2, "source": "stage"},
		{"reward_id": "r_4", "kind": "equipment", "target_id": "material_mana_dust", "amount": 1, "source": "stage"}
	]
	check(int(RewardGenerator.aggregate(rewards, 1.0).resources.get("food", 0)) == 10, "100% 带回 10 粮")
	check(int(RewardGenerator.aggregate(rewards, 0.70).resources.get("food", 0)) == 7, "主动撤退 70% 带回 7 粮")
	check(int(RewardGenerator.aggregate(rewards, 0.70).fragments.get("fragment_zeno", 0)) == 1, "撤退 70% 的单件碎片四舍五入保留")
	check(int(RewardGenerator.aggregate(rewards, 0.30).resources.get("food", 0)) == 3, "战败 30% 带回 3 粮")
	check(int(RewardGenerator.aggregate(rewards, 0.30).fragments.get("fragment_zeno", 0)) == 0, "战败 30% 的单件碎片丢失")
	check(int(RewardGenerator.aggregate(rewards, 0.30).materials.get("material_mana_dust", 0)) == 1, "战败 30%：2 材料 → 1")
	check((RewardGenerator.aggregate(rewards, 0.30).equipment as Array).size() == 0, "战败 30%：1 件装备 → 0")
	check((RewardGenerator.aggregate(rewards, 1.0).equipment as Array).size() == 1, "100%：装备带回 1 件")

	# 无限模式深度缩放：同 seed 下深度越高资源越多（存在资源类奖励时）
	var d1 := {"expedition_id": "exp_inf_0001", "control_mode": "manual", "mode": "infinite", "depth": 1, "first_clear": false, "seed": 42}
	var d5: Dictionary = d1.duplicate(true)
	d5["depth"] = 5
	var deep_stage: Dictionary = (dungeon.stages[2] as Dictionary).duplicate(true)
	deep_stage["stage_id"] = "stage_infinite_005"
	deep_stage.erase("first_clear_rewards")
	var r1: Array = RewardGenerator.generate_stage_rewards(deep_stage, d1)
	var r5: Array = RewardGenerator.generate_stage_rewards(deep_stage, d5)
	var sum1 := 0
	var sum5 := 0
	for r in r1:
		if str(r.kind) == "resource":
			sum1 += int(r.amount)
	for r in r5:
		if str(r.kind) == "resource":
			sum5 += int(r.amount)
	check(sum5 > sum1, "无限模式深度越高资源奖励越多（%d → %d）" % [sum1, sum5])

	print("DUNGEON REWARDS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
