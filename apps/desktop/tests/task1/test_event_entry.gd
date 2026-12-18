extends SceneTree
## 12-18 实机反馈：展开管理视图也要有「事件 / 目标」入口，重大事件暂停时能看见原因并处理。
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _find_button(scene, text_part: String) -> Button:
	for node in scene.overlay_content.find_children("*", "Button", true, false):
		if str(node.text).contains(text_part):
			return node
	return null

func _initialize() -> void:
	var scene = load("res://ui/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	scene.game.act("new_game", {"enable_content_preview": true})
	scene._refresh()
	await process_frame
	check(scene.events_button != null and scene.events_button.visible, "展开管理视图有事件入口")
	check(scene.journey_button != null and scene.journey_button.visible, "展开管理视图有目标入口")

	# 放入一个重大事件（目录里的灾害类），时间应暂停并给出可见提示
	var major_id := ""
	for candidate in scene.game._event_catalog():
		if bool(scene.game._events.is_major(candidate)):
			major_id = str(candidate.get("id", ""))
			break
	check(not major_id.is_empty(), "目录存在重大事件")
	var snap: Dictionary = scene.game.snapshot()
	snap.events_active = [{"id": major_id, "month": int(snap.months), "deadline_month": int(snap.months) + 5, "major": true}]
	check(scene.game.import_snapshot(snap), "导入重大事件待决样例")
	scene._refresh()
	await process_frame
	check(scene.next_button.disabled, "重大事件下不能推进月份")
	check(scene.events_button.text.contains("事件(1)"), "事件按钮显示待决数量")
	check(scene.event_label.text.contains("待决事件") and scene.event_label.text.contains("重大事件"), "管理视图显示重大事件暂停原因")

	# 通过「事件」入口打开面板并处理
	scene.events_button.pressed.emit()
	await process_frame
	await process_frame
	check(scene.overlay_panel.visible, "点事件打开事件面板")
	var choice_button := _find_button(scene, "选择：")
	check(choice_button != null, "事件面板有可点选项")
	if choice_button != null:
		choice_button.pressed.emit()
		await process_frame
		await process_frame
	check((scene.game.snapshot().events_active as Array).is_empty(), "选择后事件已处理")
	scene._close_panels()
	scene._refresh()
	await process_frame
	check(not scene.next_button.disabled, "处理重大事件后可继续推进")

	# 「目标」入口
	scene.journey_button.pressed.emit()
	await process_frame
	await process_frame
	check(scene.overlay_panel.visible and scene.overlay_content.find_children("*", "Label", true, false).size() > 0, "点目标打开目标面板")
	scene._close_panels()

	print("TASK1-21 EVENT ENTRY: %d checks, %d failures" % [checks, failures])
	scene.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
