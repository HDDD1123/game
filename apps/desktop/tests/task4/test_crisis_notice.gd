extends SceneTree
## 任务4 T4-11 危机通告测试：四种状态区分、静音/减动画、绝不抢焦点、信息不足不编造。
## 运行：
##   godot --headless --path apps/desktop --script res://tests/task4/test_crisis_notice.gd

const CrisisNotice = preload("res://platform/narrative/crisis_notice.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var notice = CrisisNotice.new()

	var warning: Dictionary = notice.describe({"state": "warning", "months_left": 2, "site_id": "ruins"})
	check(warning.ok and warning.state == "warning", "预警状态识别")
	check(warning.text.find("2 个月") >= 0, "预警写出剩余月份")
	check(warning.urgency == 1, "预警紧急度 1")
	check(warning.focus_steal == false, "预警不抢焦点")

	var imminent: Dictionary = notice.describe({"state": "imminent", "site_id": "mine"})
	check(imminent.state == "imminent" and imminent.urgency == 3, "即将袭击紧急度最高")
	check(imminent.animate == true, "未开减少动画时即将袭击有动画")

	var muted: Dictionary = notice.describe({"state": "imminent"}, {"muted": true})
	check(muted.sound == false, "静音时不播提示音")
	check(muted.urgency == 3, "静音不降低紧急度")

	var quiet: Dictionary = notice.describe({"state": "imminent"}, {"reduce_motion": true})
	check(quiet.animate == false, "减少动画时不播动画")
	check(quiet.sound == true, "减少动画不影响提示音")

	var zero_volume: Dictionary = notice.describe({"state": "warning", "months_left": 1}, {"sfx_volume": 0.0})
	check(zero_volume.sound == false, "音量为 0 时不播")

	var settled: Dictionary = notice.describe({"state": "settled", "outcome": "defended"})
	check(settled.ok and settled.state == "settled", "结算状态识别")
	check(settled.text.find("defended") >= 0, "结算写出结果字段")
	check(settled.sound == false, "结算不再提示音")
	check(settled.dismissible, "通告可关闭")

	var recaptured: Dictionary = notice.describe({"state": "recaptured", "site_id": "mine"})
	check(recaptured.state == "recaptured" and recaptured.urgency == 1, "夺回状态识别")

	var warning_no_months: Dictionary = notice.describe({"state": "warning"})
	check(warning_no_months.text.find("没给剩余月份") >= 0, "缺月份时不编数字")

	var unknown: Dictionary = notice.describe({"state": "meteor"})
	check(not unknown.ok and unknown.state == "unknown", "未知状态不假装识别")
	check(unknown.focus_steal == false, "未知状态也不抢焦点")

	# 四种状态两两可区分（title 不重复）
	var titles := {}
	for state: String in CrisisNotice.STATES:
		var info: Dictionary = notice.describe({"state": state, "months_left": 1, "outcome": "x"})
		titles[info.title] = true
	check(titles.size() == 4, "四种状态的标题互不重复")

	print("TASK4 CRISIS NOTICE TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
