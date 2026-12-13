extends SceneTree
## T2-08：六系能力、性格分支、冷却与来源键。
## godot --headless --path apps/desktop --script res://tests/task2/test_t2_08_talents.gd

const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _rich() -> Kingdom:
	var g = Kingdom.new()
	var snap: Dictionary = g.snapshot()
	snap.food = 200
	snap.wood = 100
	snap.ore = 20
	check(g.import_snapshot(snap), "初始样例导入")
	return g

func _advance(g, months: int) -> void:
	for i in range(months):
		var pend: Dictionary = g.snapshot().pending
		if not pend.is_empty():
			g.act("reject_refugees", {"event_id": pend.id})
		g.act("advance_month")

func _initialize() -> void:
	var g = _rich()
	for id in ["steward", "cook", "smith", "scholar", "scout", "general"]:
		check(g.act("recruit_talent", {"candidate_id": id}).ok, "招募 " + id)

	check(str(g.view().talents.steward.ability) == "auto_harvest", "农务官能力标记")
	check(str(g.view().talents.general.ability) == "repeat_cleared", "将军能力标记")

	# 农务官：每月代收一批
	check(g.act("assign_talent", {"talent_id": "steward", "assignment_id": "farm_steward"}).ok, "委任农务官")
	var s: Dictionary = g.snapshot()
	s.farm.ready = [12]
	s.farm.progress = 0
	check(g.import_snapshot(s), "放入待收批次")
	var before_food: int = int(g.snapshot().food)
	g.act("advance_month")
	check(int(g.snapshot().food) == before_food - 10 + 12, "农务官代收一批，口粮另算")
	check(int(g.snapshot().farm.ready.size()) <= 1, "代收后最多剩一批（当月新长）")

	# 厨师：口粮 -10%
	check(g.act("assign_talent", {"talent_id": "cook", "assignment_id": "kitchen"}).ok, "委任厨师")
	check(int(g.view().effective_demand) == 9, "厨师使有效口粮需求 10 -> 9")

	# 铁匠：装备准备矿耗 3 -> 2
	check(g.act("assign_talent", {"talent_id": "smith", "assignment_id": "forge"}).ok, "委任铁匠")
	var ore_before: int = int(g.snapshot().ore)
	check(g.act("prepare_equipment").ok, "准备装备")
	check(int(g.snapshot().ore) == ore_before - 2, "铁匠使矿耗降到 2")
	check(int(g.snapshot().equipment_bonus) == 1, "装备加成入账")

	# 学者：研究冷却后给内容点
	check(g.act("assign_talent", {"talent_id": "scholar", "assignment_id": "library"}).ok, "委任学者")
	var points_before: int = int(g.snapshot().content_points.trading_post)
	_advance(g, 1)
	check(int(g.snapshot().content_points.trading_post) == points_before + 1, "学者研究给 1 点")
	check(int(g.view().talents.scholar.cooldown) > 0, "研究进入冷却")

	# 斥候：预警标记
	check(g.act("assign_talent", {"talent_id": "scout", "assignment_id": "patrol"}).ok, "委任斥候")
	_advance(g, 1)
	check(bool(g.view().scout_warning), "斥候揭示威胁预警")

	# 将军：只清已通关区域
	var h = _rich()
	h.act("recruit_talent", {"candidate_id": "general"})
	h.act("assign_talent", {"talent_id": "general", "assignment_id": "expedition_general"})
	check(not h.act("auto_clear", {"site": "ruins"}).ok, "未通关区域拒绝自动清剿")
	var hs: Dictionary = h.snapshot()
	hs.progress.ruins = 3
	check(h.import_snapshot(hs), "设为已通关")
	check(h.act("auto_clear", {"site": "ruins"}).ok, "已通关区域可自动清剿")
	check(not (h.snapshot().expedition as Dictionary).is_empty(), "将军派出队伍")

	# 性格：谨慎将军带 2 人
	var c = _rich()
	c.act("recruit_talent", {"candidate_id": "general"})
	c.act("assign_talent", {"talent_id": "general", "assignment_id": "expedition_general"})
	var cs: Dictionary = c.snapshot()
	cs.progress.ruins = 3
	cs.talents.general.personality = "cautious"
	check(c.import_snapshot(cs), "设置谨慎性格")
	check(c.act("auto_clear", {"site": "ruins"}).ok, "谨慎将军出发")
	check(int(c.snapshot().expedition.troops) == 2, "谨慎性格只带 2 人")

	print("T2-08 TALENTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

