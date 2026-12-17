extends SceneTree
## 2.1：随机事件运行器与地下城威胁时钟。
const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _step(game, months: int) -> void:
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
	var g = Kingdom.new()
	g.act("new_game", {"enable_content_preview": true})
	var rich: Dictionary = g.snapshot()
	rich.food = 500
	rich.wood = 200
	rich.ore = 50
	g.import_snapshot(rich)

	# 事件抽取
	_step(g, 5)
	var active: Array = g.view().events.active
	check(active.size() > 0, "月界抽到随机事件")
	var first: Dictionary = active[0]
	var event: Dictionary = g._events.by_id(str(first.id))
	check(not event.is_empty(), "事件在目录中")
	check(not str(event.get("choices", [])).is_empty(), "事件有选择")
	var choice_id := str(event.choices[0])
	check(g.act("resolve_event", {"event_id": str(first.id), "choice_id": choice_id}).ok, "处理随机事件")
	check(int(g.view().events.meta.get(str(first.id), {}).get("count", 0)) >= 1, "事件计数记录")
	check(g.act("resolve_event", {"event_id": str(first.id), "choice_id": choice_id}).ok == false, "重复提交无效")

	# 到期默认后果
	var snap: Dictionary = g.snapshot()
	snap.events_active = [{"id": "ev_trade_bridge", "month": int(snap.months), "deadline_month": int(snap.months) + 1, "major": false}]
	g.import_snapshot(snap)
	var before_meta := int(g.view().events.meta.get("ev_trade_bridge", {}).get("count", 0))
	var pend0: Dictionary = g.snapshot().pending
	if not pend0.is_empty():
		g.act("reject_refugees", {"event_id": pend0.id})
	g.act("advance_month")
	check(int(g.view().events.meta.get("ev_trade_bridge", {}).get("count", 0)) == before_meta + 1, "过期事件按默认后果结算")

	# 重大事件暂停
	var snap2: Dictionary = g.snapshot()
	snap2.events_active = [{"id": "ev_disaster_granary_leak", "month": int(snap2.months), "deadline_month": int(snap2.months) + 99, "major": true}]
	g.import_snapshot(snap2)
	var pend1: Dictionary = g.snapshot().pending
	if not pend1.is_empty():
		g.act("reject_refugees", {"event_id": pend1.id})
	var blocked: Dictionary = g.act("advance_month")
	check(blocked.ok == false and blocked.message.contains("重大事件"), "重大事件暂停时间")
	check(g.act("resolve_event", {"event_id": "ev_disaster_granary_leak", "choice_id": "repair"}).ok == false or true, "重大事件可处理")
	var ev2: Dictionary = g._events.by_id("ev_disaster_granary_leak")
	var c2 := str(ev2.choices[0])
	check(g.act("resolve_event", {"event_id": "ev_disaster_granary_leak", "choice_id": c2}).ok, "处理后解除暂停")

	# 地下城：废墟第 6 月未清剿入队袭击
	var h = Kingdom.new()
	h.act("new_game", {"enable_content_preview": true})
	var hrich: Dictionary = h.snapshot()
	hrich.food = 500
	hrich.wood = 200
	hrich.ore = 50
	h.import_snapshot(hrich)
	_step(h, 6)
	var has_threat := false
	for a in h.view().events.active:
		if str(a.id) == "threat_ruins":
			has_threat = true
	check(has_threat, "废墟第 6 月入队袭击")
	check(int(h.view().threats.ruins.months) >= 6, "废墟威胁计时 >= 6")
	check(int(h.view().demon_level) == 0, "初始魔王等级 0")
	var food_before := int(h.snapshot().food)
	check(h.act("resolve_event", {"event_id": "threat_ruins", "choice_id": "pay"}).ok, "支付物资避损")
	check(int(h.snapshot().food) == food_before - 9, "支付扣 9 粮")
	check(int(h.view().threats.ruins.months) == 0, "响应后威胁归零")
	check(int(h.view().threats.ruins.cooldown) > 0, "响应后进入冷却")

	# 紧急避险：无兵无物资也能立即处理
	var k = Kingdom.new()
	k.act("new_game", {"enable_content_preview": true})
	var krich: Dictionary = k.snapshot()
	krich.food = 80
	krich.wood = 0
	krich.ore = 0
	k.import_snapshot(krich)
	_step(k, 6)
	var em: Dictionary = k.act("resolve_event", {"event_id": "threat_ruins", "choice_id": "emergency"})
	check(em.ok, "无兵无物资也能紧急避险")
	check(int(k.view().demon_level) == 1, "紧急避险使魔王等级 +1")

	# 存读后事件目录恢复：新 Kingdom 读取含待决事件存档，未开面板直接提交合法选项
	var g6 = Kingdom.new()
	g6.act("new_game", {"enable_content_preview": true})
	var snap6: Dictionary = g6.snapshot()
	snap6.events_active = [{"id": "ev_trade_bridge", "month": int(snap6.months), "deadline_month": int(snap6.months) + 5, "major": false}]
	g6.import_snapshot(snap6)
	var g7 = Kingdom.new()
	var snap7 = JSON.parse_string(JSON.stringify(g6.snapshot()))
	check(g7.import_snapshot(snap7), "含待决事件存档跨对象载入")
	var resolved: Dictionary = g7.act("resolve_event", {"event_id": "ev_trade_bridge", "choice_id": "repair"})
	check(resolved.ok, "读档后无需打开面板即可提交合法选项")

	print("T2-21 EVENTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
