extends SceneTree
## 任务3 T3-15/16（2.1）：继承经济与路线结算测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_inheritance_rules.gd

const Inherit = preload("res://core/content/inheritance_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var h := Inherit.new()

	# 遗产：10% 向下取整，各自封顶
	var small := h.legacy_from({"food": 100, "wood": 50, "ore": 20})
	check(int(small.food) == 10 and int(small.wood) == 5 and int(small.ore) == 2, "10% 向下取整")
	var rich := h.legacy_from({"food": 500, "wood": 400, "ore": 200})
	check(int(rich.food) == 30 and int(rich.wood) == 20 and int(rich.ore) == 8, "封顶 30/20/8")
	var exact := h.legacy_from({"food": 299, "wood": 199, "ore": 79})
	check(int(exact.food) == 29 and int(exact.wood) == 19 and int(exact.ore) == 7, "封顶前边界值")

	# 研究点：基础最多 2，高级看前置
	var advanced := [{"id": "res_metallurgy", "requires": ["res_smelting"]},
		{"id": "res_irrigation", "requires": ["res_farming"]}]
	var carry := h.carry_points(5, advanced, ["res_smelting"])
	check(int(carry.base) == 2, "基础点最多带 2")
	check((carry.advanced_kept as Array).size() == 1, "满足前置的高级点保留 1 个")
	check((carry.advanced_dropped as Array) == ["res_irrigation"], "不满足前置的被丢弃")

	# 收据幂等
	var legacy := h.legacy_from({"food": 200, "wood": 100, "ore": 40})
	var first := h.claim("run_1", "run_2", [], legacy)
	check(first.ok and String(first.receipt) == "receipt:run_1>run_2", "首次领取成功且收据可读")
	check(int(first.granted.food) == 20, "领取内容与遗产一致")
	var again := h.claim("run_1", "run_2", ["receipt:run_1>run_2"], legacy)
	check(not again.ok and again.problem_code == "E_ALREADY_CLAIMED", "重复领取被拒")
	var other := h.claim("run_1", "run_3", ["receipt:run_1>run_2"], legacy)
	check(other.ok, "不同子局可另领")

	# 两代模拟：二代开局 = 一代遗产
	var two := h.simulate_two_generations({"food": 400, "wood": 300, "ore": 120}, {"food": 100, "wood": 100, "ore": 50})
	check(int(two.legacy1.food) == 30 and int(two.gen2_start.food) == 30, "二代开局继承一代粮食上限 30")
	check(int(two.legacy2.ore) == 5, "二代遗产按二代库存另算")
	check(bool(two.gen2_start_non_zero), "二代非空仓开局")

	# 空仓
	var empty := h.empty_inventory_case()
	check(int(empty.legacy.food) == 0 and int(empty.gen2_start.food) == 0, "空仓遗产为 0，二代按新局")

	# 路线结算四结局
	var victory := h.route_end("grain_trade", "victory")
	check(victory.ok and (victory.facts as Array).has("route_stage3_completed"), "胜利给三段完成事实")
	var failure := h.route_end("frontier_mine", "failure")
	check(failure.ok and (failure.facts as Array).has("kingdom_ended"), "失败给王国结束事实")
	var retire := h.route_end("grain_trade", "retire")
	check(retire.ok and (retire.facts as Array).has("voluntary_retire"), "隐退给主动隐退事实")
	var handover := h.route_end("frontier_mine", "handover")
	check(handover.ok and (handover.facts as Array).has("heir_handover"), "交接给继承人事实")
	for result in [victory, failure, retire, handover]:
		check((result.facts as Array).has("legacy_eligible"), "四种结局都能进遗产结算")
	check(h.route_end("unknown", "victory").problem_code == "E_UNKNOWN_ROUTE", "未知路线被拒")
	check(h.route_end("grain_trade", "nuke").problem_code == "E_UNKNOWN_OUTCOME", "未知结局被拒")

	print("T3-15/16 inheritance: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
