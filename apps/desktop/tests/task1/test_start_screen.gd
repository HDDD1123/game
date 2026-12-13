extends SceneTree
## T1-06（2.1）：首屏只读检查存档并给出新局/继续/旧档/试玩入口。
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var scene = load("res://ui/start.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	check(scene.title_label != null and scene.title_label.text.contains("2.1"), "标题显示 2.1")
	check(scene.button_texts().size() == 4, "四个入口")
	check(scene.new_button != null and scene.preview_button != null, "新局与预览入口存在")
	check(scene.continue_button != null and scene.legacy_button != null, "继续与旧档入口存在")

	# 没有存档
	scene.apply_report({"primary": {"status": "missing"}, "legacy": [],
		"can_continue": false, "message": "没有存档：可以新建。"})
	check(scene.continue_button.disabled, "无存档时继续禁用")
	check(scene.legacy_button.disabled, "无旧档时迁移说明禁用")
	check(not scene.new_button.disabled, "新局始终可用")
	check(scene.status_label.text.contains("没有存档"), "状态文案显示")

	# 可读存档
	scene.apply_report({"primary": {"status": "readable"}, "legacy": [],
		"can_continue": true, "message": "已有可继续的存档。"})
	check(not scene.continue_button.disabled, "可读时继续可用")

	# 损坏存档
	scene.apply_report({"primary": {"status": "corrupt"}, "legacy": [],
		"can_continue": false, "message": "存档损坏：建议保留原文件并新建。"})
	check(scene.continue_button.disabled, "损坏时继续禁用")
	check(scene.status_label.text.contains("损坏"), "损坏文案")

	# 有旧档
	scene.apply_report({"primary": {"status": "missing"}, "legacy": [{"status": "readable"}],
		"can_continue": false, "message": "没有存档。"})
	check(not scene.legacy_button.disabled, "有旧档时迁移说明可用")

	print("TASK1-21 START SCREEN: %d checks, %d failures" % [checks, failures])
	scene.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
