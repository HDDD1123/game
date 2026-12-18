extends SceneTree
## 2.1 回执：正常开局（不注资、不直接改进度、不跳解锁）经公开核心命令走通两线。
const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _events(game) -> void:
	for active in game.view().events.active:
		var event_id := str(active.id)
		var choice := "emergency"
		if event_id.begins_with("threat_"):
			var now: Dictionary = game.snapshot()
			if int(now.food) >= 9 and int(now.wood) >= 6:
				choice = "pay"
			elif int(now.food) >= 6 and int(now.wood) >= 4:
				choice = "clear"
		else:
			var event: Dictionary = game._events.by_id(event_id)
			if not event.is_empty() and not (event.get("choices", []) as Array).is_empty():
				choice = str(event.choices[0])
		game.act("resolve_event", {"event_id": event_id, "choice_id": choice})

func _advance(game, accept_first: bool) -> void:
	_events(game)
	game.act("advance_month")
	var pend: Dictionary = game.snapshot().pending
	if not pend.is_empty():
		if accept_first and int(game.snapshot().population) == 10:
			game.act("accept_refugees", {"event_id": pend.id})
		else:
			game.act("reject_refugees", {"event_id": pend.id})
	game.act("harvest_farm")

func _initialize() -> void:
	# 粮贸线：正常开局 -> 收粮/接纳 -> 废墟 12 人探索 -> 建商栈 -> 买 1 粮 -> 过旱季
	var g = Kingdom.new()
	g.act("new_game", {"enable_content_preview": true})
	check(bool(g.view().features.content_mode), "新局启用 2.1 内容")
	_advance(g, true)
	check(int(g.snapshot().months) == 1 and int(g.snapshot().population) == 14, "第1月接纳 4 人")
	check(g.act("dispatch", {"site": "ruins", "mode": "explore", "troops": 12}).ok, "派 12 名成年人探索废墟（老人留守）")
	for i in range(3):
		_advance(g, false)
	check(int(g.snapshot().progress.ruins) == 3, "第4次月结后废墟三层已通")
	check(g.act("construct_building", {"building_id": "trading_post"}).ok, "建商栈")
	check(g.act("trade_resources", {"offer_id": "food", "quantity": 1}).ok, "买 1 粮成交")
	for i in range(6):
		_advance(g, false)
		if not str(g.view().summary).is_empty():
			break
	check(str(g.view().summary) == "粮贸线", "正常开局走到粮贸线小结")
	check(int(g.snapshot().months) == 9, "第9次月结出现粮贸小结")
	check(g.act("preview_inheritance").ok, "小结后可预览遗产")
	var preview: Dictionary = g.view().preview
	check(g.act("abdicate").ok, "小结后可隐退预览")
	check(bool(g.view().retire_pending), "隐退暂停时间")
	check(g.act("advance_month").ok == false, "隐退期间不能推进月份")
	check(g.act("cancel_retire").ok and not bool(g.view().retire_pending), "取消隐退可继续经营")
	check(g.act("abdicate").ok, "再次隐退")
	var parent_food := int(g.snapshot().food)
	var parent_wood := int(g.snapshot().wood)
	var parent_ore := int(g.snapshot().ore)
	var expect_food := mini(30, int(floor(parent_food * 0.1)))
	var expect_wood := mini(20, int(floor(parent_wood * 0.1)))
	var expect_ore := mini(8, int(floor(parent_ore * 0.1)))
	check(preview.food == expect_food and preview.wood == expect_wood and preview.ore == expect_ore, "预览与库存 10% 一致")
	var confirm: Dictionary = g.act("confirm_inheritance")
	check(confirm.ok, "确认交接")
	check(int(g.view().generation) == 2, "进入第二代")
	check(int(g.snapshot().food) == 30 + int(preview.food) and int(g.snapshot().wood) == 20 + int(preview.wood) and int(g.snapshot().ore) == int(preview.ore), "二代落地 30/20/0 + 增量")

	# 边境线：另一局正常开局
	var h = Kingdom.new()
	h.act("new_game", {"enable_content_preview": true})
	_advance(h, true)
	check(h.act("dispatch", {"site": "ruins", "mode": "explore", "troops": 12}).ok, "边境局派 12 名成年人探索废墟")
	for i in range(3):
		_advance(h, false)
	check(int(h.snapshot().progress.ruins) == 3, "边境局废墟三层已通")
	check(h.act("construct_building", {"building_id": "outpost_camp"}).ok, "建前哨营地")
	check(h.act("assign_garrison", {"count": 2}).ok, "派驻 2 人")
	for i in range(6):
		_advance(h, false)
		if not str(h.view().summary).is_empty():
			break
	check(str(h.view().summary) == "边境线", "正常开局走到边境线小结")
	check(int(h.snapshot().months) == 7, "第7次月结出现边境小结")
	check(int(h.view().journey.counters.get("ore_streak", 0)) >= 3, "连续产矿 3 月")

	# 用人：驻军 2、总人口 12 时不能派 11 人
	var over: Dictionary = h.act("dispatch", {"site": "ruins", "mode": "explore", "troops": 11})
	check(over.ok == false, "驻军占用的在城队伍不能再外派 11 人")

	print("T2-21 NORMAL START: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
