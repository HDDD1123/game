extends SceneTree
## 任务2 T2-01/02/03/04/05/07/18：内容动作经 plan 原子提交、去重键、视图与存档。
const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _rich(game) -> Dictionary:
	var snap: Dictionary = game.snapshot()
	snap.food = 200
	snap.wood = 100
	snap.ore = 20
	return snap

func _advance(game, months: int) -> void:
	for i in range(months):
		var pend: Dictionary = game.snapshot().pending
		if not pend.is_empty():
			game.act("reject_refugees", {"event_id": pend.id})
		game.act("advance_month")

func _initialize() -> void:
	var g = Kingdom.new()
	check(g.view().features.content_mode == false, "新局基础模式")
	check((g.view().buildings as Array).is_empty(), "新局无内容建筑")
	check(g.act("construct_building", {"building_id": "trading_post"}).ok == false, "资源不足拒绝建造")
	check(int(g.snapshot().wood) == 20, "拒绝后木材不变")

	check(g.import_snapshot(_rich(g)), "导入资源充足的样例")
	_advance(g, 3)
	check(int(g.snapshot().months) == 3, "推进到第 3 月")

	var before_build: Dictionary = g.snapshot()
	var built: Dictionary = g.act("construct_building", {"building_id": "trading_post"})
	check(built.ok, "建成商栈")
	check((g.view().buildings as Array).has("trading_post"), "视图含商栈")
	check(int(g.snapshot().wood) == int(before_build.wood) - 30 and int(g.snapshot().ore) == int(before_build.ore) - 6, "建造扣费正确")

	var before_trade: Dictionary = g.snapshot()
	var bought: Dictionary = g.act("trade_resources", {"offer_id": "food", "quantity": 5})
	check(bought.ok, "买入 5 食物")
	check(int(g.snapshot().food) == int(before_trade.food) + 5 and int(g.snapshot().wood) == int(before_trade.wood) - 18, "交易扣费与入账正确")
	check(int(g.snapshot().trade_used_this_month) == 5, "月额度已用 5")

	var before_limit: Dictionary = g.snapshot()
	var limited: Dictionary = g.act("trade_resources", {"offer_id": "food", "quantity": 5})
	check(limited.ok == false, "超过月额度拒绝")
	check(int(g.snapshot().wood) == int(before_limit.wood), "额度拒绝不扣款")

	var again: Dictionary = g.act("construct_building", {"building_id": "trading_post"})
	check(again.ok == false, "重复建造拒绝")

	var recruited: Dictionary = g.act("recruit_talent", {"candidate_id": "steward"})
	check(recruited.ok, "招募农务官")
	check(g.view().talents.has("steward"), "人才视图含农务官")
	check(g.act("recruit_talent", {"candidate_id": "steward"}).ok == false, "重复招募拒绝")

	check(g.act("assign_talent", {"talent_id": "steward", "assignment_id": "farm_steward"}).ok, "委任农务官")
	check(str(g.view().talents.steward.assignment) == "farm_steward", "视图显示岗位")
	check(g.act("assign_talent", {"talent_id": "general", "assignment_id": "expedition_general"}).ok == false, "未招募不能委任")

	check(g.act("withdraw_talent", {"talent_id": "steward"}).ok, "撤回岗位")
	check(str(g.view().talents.steward.assignment) == "", "撤回后岗位为空")

	var skill: Dictionary = g.act("unlock_content_skill", {"tree_id": "trading_post", "node_id": "trade_haggle"})
	check(skill.ok, "解锁商栈技能")
	check((g.view().content_skills.get("trading_post", []) as Array).has("trade_haggle"), "视图含已解锁技能")
	check(g.act("unlock_content_skill", {"tree_id": "trading_post", "node_id": "trade_haggle"}).ok == false, "重复解锁拒绝")

	# 存档往返
	var snap: Dictionary = g.snapshot()
	var loaded = Kingdom.new()
	check(loaded.import_snapshot(snap), "快照可往返")
	check((loaded.view().buildings as Array).has("trading_post"), "存档保留建筑")
	check(loaded.view().talents.has("steward"), "存档保留人才")
	check((loaded.view().content_skills.get("trading_post", []) as Array).has("trade_haggle"), "存档保留技能")
	check(int(loaded.snapshot().trade_used_this_month) == 5, "存档保留月额度")

	# 去重：同一笔交易重放被拒
	var replay: Dictionary = loaded.act("trade_resources", {"offer_id": "food", "quantity": 5})
	check(replay.ok == false, "重放同一交易被拒")

	# 跨月额度重置
	var pend: Dictionary = loaded.snapshot().pending
	if not pend.is_empty():
		loaded.act("reject_refugees", {"event_id": pend.id})
	for active in loaded.view().events.active:
		if bool(active.major):
			var eid := str(active.id)
			var choice := "emergency"
			if eid.begins_with("threat_"):
				var now: Dictionary = loaded.snapshot()
				if int(now.food) >= 9 and int(now.wood) >= 6:
					choice = "pay"
				elif int(now.food) >= 6 and int(now.wood) >= 4:
					choice = "clear"
			else:
				var ev: Dictionary = loaded._events.by_id(eid)
				if not ev.is_empty() and not (ev.get("choices", []) as Array).is_empty():
					choice = str(ev.choices[0])
			loaded.act("resolve_event", {"event_id": eid, "choice_id": choice})
	loaded.act("advance_month")
	var next_month: Dictionary = loaded.act("trade_resources", {"offer_id": "food", "quantity": 5})
	check(next_month.ok, "跨月后同额交易可再做")
	check(int(loaded.snapshot().trade_used_this_month) == 5, "跨月额度已重置")

	# 坏档：talents 不是字典
	var bad: Dictionary = g.snapshot()
	bad.talents = []
	check(Kingdom.new().import_snapshot(bad) == false, "坏人才字段被拒")

	print("TASK2-21 CONTENT CORE: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
