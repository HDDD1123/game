extends SceneTree
## 任务3 T3-07/08/09（2.1）：六职业能力与性格分支测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_talent_rules.gd

const Talents = preload("res://core/content/talent_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(assignments: Dictionary = {}, roster: Dictionary = {}) -> Dictionary:
	return {"talents": roster, "assignments": assignments}

func _roster(id: String, personality: String = "diligent", dead: bool = false, garrison: int = 0) -> Dictionary:
	return {id: {"dead": dead, "garrison": garrison, "personality": personality}}

func _initialize() -> void:
	var t := Talents.new()
	var table: Array = t.ability_table()
	check(table.size() == 6, "六职业都在目录里")

	# 六职业能力各一条
	check(int(t.effect_for("steward", "diligent").get("auto_harvest_batches", 0)) == 2, "农务官·尽责每月代收 2 批")
	check(int(t.effect_for("cook", "").get("food_per_month", 0)) >= 1, "厨师每月加成粮")
	check(int(t.effect_for("general", "brave").get("attack_flat", 0)) == 2, "将军·勇猛 +2 攻击")
	check(int(t.effect_for("scout", "prudent").get("warning_months", 0)) == 3, "斥候·谨慎预警 3 月")
	check(int(t.effect_for("smith", "diligent").get("equipment_discount_percent", 0)) == 15, "铁匠·尽责装备 -15%")
	check(int(t.effect_for("scholar", "").get("free_skill_points_per_10_months", 0)) == 1, "学者每 10 月 +1 技能点")

	# 性格分支存在差异（至少四个职业有分支）
	var branched := 0
	for row in table:
		if not (row.personality_branches as Dictionary).is_empty():
			branched += 1
	check(branched >= 4, "至少 4 个职业有性格分支（实际 %d）" % branched)

	# 委任成功与效果合并
	var plan: Dictionary = t.assign_plan(_ctx({}, _roster("steward")), "steward", "farm_steward")
	check(plan.ok and int(plan.effect.auto_harvest_batches) == 2, "委任农务官带入个性效果")
	var wrong: Dictionary = t.assign_plan(_ctx({}, _roster("steward")), "steward", "expedition_general")
	check(not wrong.ok and wrong.problem_code == "E_BAD_ASSIGNMENT", "岗位不匹配被拒")
	var dead: Dictionary = t.assign_plan(_ctx({}, _roster("steward", "diligent", true)), "steward", "farm_steward")
	check(not dead.ok and dead.problem_code == "E_DEAD", "死亡人才不能委任")
	var occupied: Dictionary = t.assign_plan(_ctx({"other": "farm_steward"}, _roster("steward")), "steward", "farm_steward")
	check(not occupied.ok and occupied.problem_code == "E_SLOT_TAKEN", "岗位被占用被拒")
	var not_recruited: Dictionary = t.assign_plan(_ctx({}, {}), "steward", "farm_steward")
	check(not not_recruited.ok and not_recruited.problem_code == "E_NOT_RECRUITED", "不在册不能委任")

	# 离任与死亡回收
	var revoke: Dictionary = t.revoke_plan(_ctx({"steward": "farm_steward"}, _roster("steward")), "steward")
	check(revoke.ok and String(revoke.freed) == "farm_steward", "离任归还岗位")
	check((revoke.facts as Array).has("talent_revoked:steward"), "离任产生事实")
	var death: Dictionary = t.death_plan(_ctx({"steward": "farm_steward"}, _roster("steward")), "steward")
	check(death.ok, "死亡流程可执行")
	check((death.facts as Array).has("talent_dead:steward"), "死亡产生事实")
	check(t.revoke_plan(_ctx({}, _roster("steward")), "steward").problem_code == "E_NOT_ASSIGNED", "无岗位离任被拒")

	# 汇总：在岗才生效，死亡不计
	var active_ctx := _ctx({"steward": "farm_steward", "general": "expedition_general"},
		{"steward": {"dead": false, "personality": "diligent", "garrison": 0},
		 "general": {"dead": false, "personality": "brave", "garrison": 0}})
	var active: Dictionary = t.active_effects(active_ctx)
	check(int(active.auto_harvest_batches) == 2, "汇总含农务官 2 批")
	check(int(active.attack_flat) == 2, "汇总含将军 +2 攻击")
	var dead_ctx := _ctx({"steward": "farm_steward"}, {"steward": {"dead": true, "personality": "diligent", "garrison": 0}})
	check(int(t.active_effects(dead_ctx).auto_harvest_batches) == 0, "死亡人才效果不生效")
	var garrison_ctx := _ctx({"general": "expedition_general"}, {"general": {"dead": false, "personality": "brave", "garrison": 2}})
	check(t.assign_plan(garrison_ctx, "general", "expedition_general").problem_code == "E_CONFLICT", "驻军中不能委任")

	print("T3-07/08/09 talents: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
