extends SceneTree
## T1-07（2.1）：六系人才簿展示年龄/性格/岗位/来源/能力/下一次生效条件；
## 核心未接入时招募按钮禁用并给出可读原因（fixture 不写入存档）。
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

	scene._open_overlay("人才", scene._fill_talents)
	await process_frame

	var rows: Array = []
	for child in scene.overlay_content.get_children():
		if child is HBoxContainer:
			rows.append(child)
	check(rows.size() == 6, "六系人才各一行")

	var first_label: Label = rows[0].get_child(0)
	check(first_label.text.contains("来源"), "显示来源")
	check(first_label.text.contains("年龄"), "显示年龄")
	check(first_label.text.contains("性格"), "显示性格")
	check(first_label.text.contains("岗位"), "显示岗位")
	check(first_label.text.contains("下一次生效"), "显示下一次生效")

	var first_button: Button = rows[0].get_child(1)
	check(first_button.disabled, "核心未接入时招募禁用")
	check(first_button.tooltip_text.contains("等待核心接入"), "禁用原因可读")

	# 目录标未实现的职业给不同原因
	var cook_row: HBoxContainer = rows[2]
	var cook_button: Button = cook_row.get_child(1)
	check(cook_button.tooltip_text.contains("等待核心接入"), "六系统一给接入原因")

	# fixture 不写入存档
	check(scene.game.snapshot().get("talents", {}) == {}, "人才样例不写入存档")

	print("TASK1-21 TALENT BOOK: %d checks, %d failures" % [checks, failures])
	scene.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
