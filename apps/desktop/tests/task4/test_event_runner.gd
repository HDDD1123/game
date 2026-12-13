extends SceneTree
## 任务4 T4-09 事件运行器测试：条件/冷却/确定性抽取/期限/默认后果/读档不重抽。
## 运行：
##   godot --headless --path apps/desktop --script res://tests/task4/test_event_runner.gd

const EventRunner = preload("res://platform/events/event_runner.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var runner = EventRunner.new()
	var loaded: Dictionary = runner.load_events()
	check(loaded.ok and loaded.count == 24, "载入 24 条事件（实际 %d）" % loaded.count)
	check(runner.warnings().is_empty(), "载入无警告")

	# 1) 条件：months_played 太低时，需要 >=2 月的事件不可抽
	var month1: Array = runner.eligible({"months_played": 1}, 1)
	var month5: Array = runner.eligible({"months_played": 5}, 5)
	check(month5.size() > month1.size(), "月份推进后可抽事件变多（1→%d, 5→%d）" % [month1.size(), month5.size()])
	# 数据里所有事件都要求至少 2 个月，因此第 1 月没有可抽事件是符合设计的；有事件即可抽才算异常。
	check(month1.size() == 0, "第 1 月没有满足条件的事件（数据如此设计）")

	# 2) 确定性：同 seed 同月同列表 -> 同结果；换月允许不同
	var counters := {"months_played": 12, "trade_count": 2, "border_clear_count": 1}
	var pick_a: Dictionary = runner.pick(42, counters, 12)
	var pick_b: Dictionary = runner.pick(42, counters, 12)
	check(pick_a.ok and pick_a.event_id == pick_b.event_id, "同 seed 同月抽到同一事件")
	check(runner.event(pick_a.event_id).has("title"), "抽到的事件有标题")

	# 3) 开始 -> 期限 -> 选择
	var start: Dictionary = runner.start(pick_a.event_id, 12)
	check(start.ok, "开始事件")
	var deadline := int(start.deadline_month)
	check(deadline >= 13 and deadline <= 15, "期限在 1–3 个月内（实际 %d）" % deadline)
	check(not runner.start(pick_a.event_id, 12).ok, "已有事件时不能再开一件")
	var invalid: Dictionary = runner.choose("no-such-choice", 12)
	check(not invalid.ok, "无效选项被拒")
	var choice_id := str((runner.event(pick_a.event_id).choices[0] as Dictionary).id)
	var chosen: Dictionary = runner.choose(choice_id, 12)
	check(chosen.ok and chosen.choice_id == choice_id, "选择被接受")
	check(chosen.has("costs") and chosen.has("effects") and chosen.has("facts"), "返回计划（costs/effects/facts）")
	check(runner.active().is_empty(), "选择后清空当前事件")

	# 4) 冷却：刚结算的事件在冷却期内不再出现
	var again: Array = runner.eligible(counters, 12)
	check(not again.has(pick_a.event_id), "冷却期内不重复出现")
	var late: Array = runner.eligible(counters.is_empty() if false else counters, 40)
	check(late.has(pick_a.event_id), "冷却结束后可再次出现")

	# 5) 到期：按 default_choice 结算，不静默消失
	var second_pick: Dictionary = runner.pick(7, counters, 20)
	runner.start(second_pick.event_id, 20)
	var expiry: Dictionary = runner.expire(21)
	check(expiry.ok and expiry.expired, "到期按默认后果结算")
	var default_id := str(runner.event(second_pick.event_id).default_choice)
	check(expiry.choice_id == default_id, "结算用的是 default_choice")

	# 6) 读档不重抽：保存 active 后恢复，active 仍是同一事件
	var third: Dictionary = runner.pick(99, counters, 30)
	runner.start(third.event_id, 30)
	var state: Dictionary = runner.save_state()
	var fresh_runner = EventRunner.new()
	fresh_runner.load_events()
	var restored: Dictionary = fresh_runner.load_state(state)
	check(restored.ok and restored.active.event_id == third.event_id, "读档后仍在处理同一事件")
	check(fresh_runner.pick(99, counters, 30).ok, "读档后仍能抽取新事件（当前事件被排除）")

	# 7) 坏状态不崩：空/错类型
	var empty_state: Dictionary = fresh_runner.load_state({})
	check(empty_state.ok, "空状态可恢复")
	var bad_state: Dictionary = fresh_runner.load_state({"active": "oops", "resolved": 5})
	check(bad_state.ok and fresh_runner.active().is_empty(), "坏状态被忽略而不是崩溃")

	# 8) 未知事件 ID 不能开始
	check(not fresh_runner.start("no-such-event", 1).ok, "未知事件 ID 不能开始")

	print("TASK4 EVENT RUNNER TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
