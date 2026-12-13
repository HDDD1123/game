extends SceneTree
## 任务4 T4-12 适配器测试：默认关、显式开启、暂停/满田/读档丢弃积压、恢复新会话、只提交一次。
## 用假桥与假会话，不启动真实进程（真实进程/管道测试在 test_platform_services 与 Python 侧）。
## 运行：
##   godot --headless --path apps/desktop --script res://tests/task4/test_typing_adapter.gd

const Adapter = preload("res://platform/typing/typing_session_adapter.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)


class FakeBridge:
	var running := false
	var pending := 0
	var starts := 0
	var stops := 0
	var last_error := ""
	var start_ok := true

	func start(_path: String) -> Dictionary:
		if not start_ok:
			return {"ok": false, "message": "spawn-failed"}
		running = true
		starts += 1
		return {"ok": true, "message": "ok"}

	func stop() -> void:
		running = false
		stops += 1

	func drain_count() -> int:
		var value := pending
		pending = 0
		return value

	func status() -> Dictionary:
		return {"enabled": running, "helper_running": running, "last_error": last_error}


class FakeSession:
	var calls: Array = []
	var reply_ok := true

	func command(name: String, args: Dictionary = {}) -> Dictionary:
		calls.append({"name": name, "args": args})
		return {"ok": reply_ok, "message": "fake"}


func _initialize() -> void:
	var bridge := FakeBridge.new()
	var session := FakeSession.new()
	var adapter = Adapter.new()
	adapter.attach(bridge, session)

	# 1) 默认关闭：没有意图时 pump 不提交、不启动
	check(adapter.status().intent == false, "默认关闭")
	var idle: Dictionary = adapter.pump(true)
	check(not idle.ok and bridge.starts == 0, "未开启时不启动、不提交")

	# 2) 显式开启：启动一次会话
	var on: Dictionary = adapter.set_intent(true, "helper.exe")
	check(on.ok and bridge.starts == 1 and bridge.running, "显式开启后启动一次")

	# 3) 正常提交：drain 一次、只提交一次
	bridge.pending = 7
	var pumped: Dictionary = adapter.pump(true)
	check(pumped.ok and pumped.submitted == 7, "提交 7 次计数")
	check(session.calls.size() == 1, "只调用一次会话命令")
	check(session.calls[0].name == "assist_farm" and session.calls[0].args.source == "typing", "命令是 assist_farm(source=typing)")
	check(adapter.pump(true).submitted == 0, "同一批不重复提交")

	# 4) 暂停/满田：丢弃积压并停会话
	bridge.pending = 5
	adapter.block("paused")
	check(not adapter.pump(true).ok, "阻塞时 pump 不提交")
	check(bridge.pending == 0 and not bridge.running, "阻塞时清空积压并停会话")
	check(session.calls.size() == 1, "阻塞期间没有新提交")

	# 5) 恢复：只有意图仍开启才建立新会话
	var unblocked: Dictionary = adapter.unblock()
	check(unblocked.ok, "解除阻塞")
	bridge.pending = 3
	var resumed: Dictionary = adapter.pump(true)
	check(resumed.submitted == 3, "恢复后提交新会话的计数（不补发旧计数）")
	check(bridge.starts == 2, "恢复建立的是新会话（第 2 次 start）")

	# 6) 读档：停机并丢弃积压
	bridge.pending = 9
	adapter.after_load()
	check(bridge.pending == 0 and not bridge.running, "读档清空积压并停会话")
	check(session.calls.size() == 2, "读档不提交旧计数")

	# 7) 助手故障：不抛错、只清理；主玩法不受影响（适配器返回 ok=false）
	bridge.start_ok = true
	adapter.pump(true)
	bridge.running = false
	bridge.last_error = "helper-exited"
	bridge.pending = 4
	var broken: Dictionary = adapter.pump(true)
	check(not broken.ok and broken.submitted == 0, "助手退出后不提交")
	check(adapter.status().last_error == "helper-exited", "记录错误原因（不含键值/文本）")

	# 8) 关闭意图：停会话，之后 pump 不提交
	var off: Dictionary = adapter.set_intent(false)
	check(off.ok and not bridge.running, "关闭意图后停会话")
	bridge.pending = 2
	check(adapter.pump(true).submitted == 0, "关闭后即使有计数也不提交")
	check(session.calls.size() == 2, "关闭后没有新命令")

	# 9) 内核拒绝：不重复尝试、返回原因
	adapter.set_intent(true, "helper.exe")
	bridge.pending = 1
	session.reply_ok = false
	var rejected: Dictionary = adapter.pump(true)
	check(not rejected.ok and rejected.submitted == 0, "内核拒绝时不报告提交成功")

	print("TASK4 TYPING ADAPTER TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
