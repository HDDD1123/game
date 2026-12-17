extends SceneTree
## 2.1 交付单：第一幕目标、粮贸线、边境线、阶段小结、遗产继承。
const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _advance_clean(game, months: int) -> void:
	for i in range(months):
		var view: Dictionary = game.view()
		for active in view.events.active:
			if bool(active.major):
				var ev: Dictionary = game._events.by_id(str(active.id))
				var choice := "emergency"
				if not ev.is_empty() and not (ev.get("choices", []) as Array).is_empty():
					choice = str(ev.choices[0])
				game.act("resolve_event", {"event_id": str(active.id), "choice_id": choice})
		var pend: Dictionary = game.snapshot().pending
		if not pend.is_empty():
			game.act("reject_refugees", {"event_id": pend.id})
		game.act("advance_month")

func _initialize() -> void:
	# 第一幕
	var g = Kingdom.new()
	g.act("new_game", {"enable_content_preview": true})
	check(str(g.view().journey.goal).contains("收一次粮"), "第一幕目标先收粮")
	g.act("advance_month")
	g.act("harvest_farm")
	var pend: Dictionary = g.snapshot().pending
	if not pend.is_empty():
		g.act("reject_refugees", {"event_id": pend.id})
	check(bool(g.view().journey.act1), "收粮+处理来访完成第一幕")
	check(str(g.view().journey.goal).contains("商栈"), "第一幕后指向路线")

	# 粮贸线：建商栈 -> 正收益交易 -> 安全旱季 -> 小结
	_advance_clean(g, 2)
	var rich: Dictionary = g.snapshot()
	rich.food = 200
	rich.wood = 100
	rich.ore = 20
	check(g.import_snapshot(rich), "导入富余样例")
	check(g.act("construct_building", {"building_id": "trading_post"}).ok, "建成商栈")
	check(g.act("trade_resources", {"offer_id": "food", "quantity": 5}).ok, "成交一笔")
	_advance_clean(g, 6)
	check((g.view().journey.facts as Array).has("drought_survived_0"), "旱季安全度过")
	check(str(g.view().summary) == "粮贸线", "粮贸线阶段小结")
	check(g.act("continue_after_summary").ok and str(g.view().summary) == "", "继续经营后小结关闭")

	# 边境线：废墟 3 -> 前哨 -> 驻军 2 -> 连续 3 月产矿
	var h = Kingdom.new()
	h.act("new_game", {"enable_content_preview": true})
	var hrich: Dictionary = h.snapshot()
	hrich.food = 200
	hrich.wood = 100
	hrich.ore = 20
	h.import_snapshot(hrich)
	_advance_clean(h, 3)
	var s2: Dictionary = h.snapshot()
	s2.progress = {"ruins": 3, "mine": 0}
	check(h.import_snapshot(s2), "设置废墟进度 3")
	check(h.act("construct_building", {"building_id": "outpost_camp"}).ok, "建成前哨")
	check(h.act("assign_garrison", {"count": 2}).ok, "派驻 2 人")
	_advance_clean(h, 3)
	check(int(h.view().outpost_garrison) == 2, "驻军保留")
	check(int(h.view().journey.counters.get("ore_streak", 0)) >= 3, "连续产矿 3 月")
	check(h.act("assign_garrison", {"count": 1}).ok and int(h.view().outpost_garrison) == 3, "可追加驻军 1 人")
	check(h.act("withdraw_garrison").ok and int(h.view().outpost_garrison) == 0, "撤回驻军")

	# 继承：357/87/96 -> 30/8/8，二代落地 30/20/0 + 30/8/8 = 60/28/8
	var k = Kingdom.new()
	k.act("new_game", {"enable_content_preview": true})
	var s3: Dictionary = k.snapshot()
	s3.food = 357
	s3.wood = 87
	s3.ore = 96
	s3.summary_done = true
	check(k.import_snapshot(s3), "导入库存样例（已达成路线）")
	check(k.act("preview_inheritance").ok, "生成遗产预览")
	var preview: Dictionary = k.view().preview
	check(int(preview.food) == 30 and int(preview.wood) == 8 and int(preview.ore) == 8, "10% 封顶 30/8/8")
	check(k.act("confirm_inheritance").ok, "确认交接")
	check(int(k.view().generation) == 2, "进入第二代")
	check(int(k.snapshot().food) == 60 and int(k.snapshot().wood) == 28 and int(k.snapshot().ore) == 8, "二代落地 60/28/8")
	check(int(k.snapshot().carry_points) == 2, "携带 2 点基础研究点")
	check(k.act("confirm_inheritance").ok == false, "不能重复领取")

	print("T2-21 JOURNEY: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
