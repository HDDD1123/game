extends SceneTree
## T1-19/T1-20（2.1）：720/960 窄屏取舍与字号切换。
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var scene = load("res://ui/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	scene._apply_font_scale(1.0)
	check(scene.theme.default_font_size == 15, "字号 1.0 -> 15")
	scene._apply_font_scale(1.25)
	check(scene.theme.default_font_size == 19, "字号 1.25 -> 19")
	scene._apply_font_scale(0.9)
	check(scene.theme.default_font_size == 14, "字号 0.9 -> 14")
	scene._apply_font_scale(1.0)

	root.size = Vector2i(720, scene.STREET_HEIGHT)
	await process_frame
	await process_frame
	scene._refresh()
	check(scene.slot_buttons[1].text.contains("管理"), "720 窄屏保留管理入口")
	check(not scene.slot_buttons[1].text.contains("待收"), "720 窄屏隐藏待收明细")

	root.size = Vector2i(960, scene.STREET_HEIGHT)
	await process_frame
	await process_frame
	scene._refresh()
	check(scene.slot_buttons[1].text.contains("待收"), "960 宽屏显示待收明细")

	print("TASK1-21 READABILITY: %d checks, %d failures" % [checks, failures])
	scene.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
