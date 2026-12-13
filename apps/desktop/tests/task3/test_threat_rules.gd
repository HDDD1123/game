extends SceneTree
## 任务3 T3-13/14（2.1）：威胁时钟与魔王阶段测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_threat_rules.gd

const Threat = preload("res://core/content/threat_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _ctx(ruins: int = 0, mine: int = 0, troops: int = 6, food: int = 40, wood: int = 40) -> Dictionary:
	return {
		"threat": {"ruins": {"months_since_clear": ruins, "months_since_response": 999},
			"mine": {"months_since_clear": mine, "months_since_response": 999}},
		"available_troops": troops,
		"resources": {"food": food, "wood": wood, "ore": 10, "population": 14},
	}

func _initialize() -> void:
	var t := Threat.new()

	# 时钟：4 月预警、6 月来袭
	check(String(t.site_status(_ctx(3), "ruins").status) == "calm", "第 3 月平静")
	check(String(t.site_status(_ctx(4), "ruins").status) == "warning", "第 4 月预警")
	check(String(t.site_status(_ctx(6), "ruins").status) == "attacked", "第 6 月来袭")
	check(String(t.site_status(_ctx(0, 7), "mine").status) == "attacked", "矿井第 7 月才来袭（两地独立）")
	check(int(t.site_status(_ctx(1), "ruins").months_to_warning) == 3, "距离预警还剩 3 月")
	check(t.site_status(_ctx(), "unknown").problem_code == "E_UNKNOWN_SITE", "未知地点被拒")

	# 推进：两地都加 1
	var ticked := t.tick_sites(_ctx(1, 2), 1)
	check(int(ticked.threat.ruins.months_since_clear) == 2, "废墟推进到第 2 月")
	check(int(ticked.threat.mine.months_since_clear) == 3, "矿井推进到第 3 月")

	# 三种响应
	var defend := t.response_plan(_ctx(), "ruins", "defend")
	check(defend.ok and int(defend.troops) == 2 and int(defend.loss_percent) == 50, "守城：2 兵、损失减半")
	var clear := t.response_plan(_ctx(), "ruins", "clear")
	check(clear.ok and bool(clear.resets_threat), "清剿会重置威胁")
	var supplies := t.response_plan(_ctx(), "ruins", "supplies")
	check(supplies.ok and int(supplies.costs.food) == 10 and int(supplies.costs.wood) == 8, "付物资：粮 10 木 8")
	var weak := t.response_plan(_ctx(0, 0, 1), "ruins", "clear")
	check(not weak.ok and weak.problem_code == "E_INSUFFICIENT_TROOPS", "兵力不足被拒")
	var poor := t.response_plan(_ctx(0, 0, 6, 5, 40), "ruins", "supplies")
	check(not poor.ok and poor.problem_code == "E_INSUFFICIENT", "物资不足被拒")
	check(t.response_plan(_ctx(), "ruins", "nuke").problem_code == "E_UNKNOWN_RESPONSE", "未知响应被拒")

	# 结算：守城损失 50%（受上限），清剿损失 0 并重置，物资不重置
	var settled_defend := t.resolve_attack(_ctx(6), "ruins", "defend")
	check(int(settled_defend.losses.food) == 4 and int(settled_defend.losses.wood) == 3, "守城损失为上限的 50%")
	check(int(settled_defend.losses.population) == 1, "人口损失受上限约束")
	check(int(settled_defend.threat.ruins.months_since_clear) == 4, "未清剿时回落到预警点")
	var settled_clear := t.resolve_attack(_ctx(6), "ruins", "clear")
	check(int(settled_clear.losses.food) == 0, "清剿无物资损失")
	check(int(settled_clear.threat.ruins.months_since_clear) == 0, "清剿后计时归零")
	var settled_supplies := t.resolve_attack(_ctx(6), "ruins", "supplies")
	check(int(settled_supplies.losses.food) == 0 and int(settled_supplies.threat.ruins.months_since_clear) == 4, "付物资免损但不重置")

	# 冷却
	var fresh := _ctx()
	fresh.threat.ruins.months_since_response = 1
	check(not bool(t.site_status(fresh, "ruins").cooldown_ready), "刚响应后冷却未就绪")
	var ready := _ctx()
	ready.threat.ruins.months_since_response = 5
	check(bool(t.site_status(ready, "ruins").cooldown_ready), "5 月后冷却就绪")

	# 魔王三阶段与胜利降级
	check(int(t.boss_stage(0).production_percent) == 100, "0 危机产出 100%")
	check(int(t.boss_stage(1).production_percent) == 90, "1 危机产出 90%")
	check(int(t.boss_stage(2).combat_delta) == -2, "2 危机战斗 -2")
	check(int(t.boss_stage(5).production_percent) == 70, "3 级以上封顶 70%")
	check(t.boss_win(2) == 1, "胜利使危机降 1 级")
	check(t.boss_win(0) == 0, "危机不低于 0")

	print("T3-13/14 threat: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
