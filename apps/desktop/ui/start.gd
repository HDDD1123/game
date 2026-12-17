extends Control
## T1-06 首屏联调（2.1）：新局/继续/旧档/试玩入口。
## 只读检查存档并导航；不删除、不覆盖任何存档；新建不删旧档。

const StartupService = preload("res://platform/bootstrap/startup_service.gd")

var _service = StartupService.new()
var _report: Dictionary = {}
var title_label: Label
var status_label: Label
var new_button: Button
var preview_button: Button
var continue_button: Button
var legacy_button: Button

func _ready() -> void:
	_build()
	apply_report(_service.inspect_saves())

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color("eef3ec")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var column := VBoxContainer.new()
	column.set_anchors_preset(Control.PRESET_FULL_RECT)
	column.offset_left = 40
	column.offset_top = 40
	column.offset_right = -40
	column.offset_bottom = -40
	column.add_theme_constant_override("separation", 12)
	add_child(column)
	title_label = Label.new()
	title_label.text = "桌面王国 2.1"
	title_label.add_theme_font_size_override("font_size", 32)
	column.add_child(title_label)
	var sub := Label.new()
	sub.text = "先储粮，再选一条路。完成任一路线后，可继续经营或把家业交给下一代。新建不会删除旧存档；继续前会完整校验。"
	sub.add_theme_font_size_override("font_size", 15)
	column.add_child(sub)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(status_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	column.add_child(row)
	new_button = _make_button(row, "新建 2.1 王国", func(): _start_new(true))
	preview_button = _make_button(row, "新局（基础）", func(): _start_new(false))
	continue_button = _make_button(row, "继续上次游戏", func(): _continue_game())
	legacy_button = _make_button(row, "旧档迁移说明", func(): _legacy_hint())
	_button_texts = [new_button.text, preview_button.text, continue_button.text, legacy_button.text]

func _make_button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button

## 供测试与外部注入：报告结构同 StartupService.inspect_saves()。
func apply_report(report: Dictionary) -> void:
	_report = report
	if status_label == null:
		return
	status_label.text = str(report.get("message", ""))
	continue_button.disabled = not bool(report.get("can_continue", false))
	legacy_button.disabled = (report.get("legacy", []) as Array).is_empty()
	new_button.disabled = false
	preview_button.disabled = false

func _start_new(preview: bool) -> void:
	# 新局由主场景创建；动作通过元数据传给主场景，不写存档。
	get_tree().set_meta("start_action", {"action": "new", "preview": preview})
	get_tree().change_scene_to_file("res://ui/main.tscn")

func _continue_game() -> void:
	var report: Dictionary = _report
	if report.is_empty():
		report = _service.inspect_saves()
		apply_report(report)
	if not bool(report.get("can_continue", false)):
		status_label.text = "继续失败：" + str(report.get("message", "没有可读取的存档")) + "（原存档保持不变）"
		return
	get_tree().set_meta("start_action", {"action": "continue"})
	get_tree().change_scene_to_file("res://ui/main.tscn")

func _legacy_hint() -> void:
	status_label.text = "旧档会在读取时按 v3→v5 迁移；原文件保留，不追补产出。"

# 测试辅助：按顺序返回按钮文本。
var _button_texts: Array = []
func button_texts() -> Array:
	return _button_texts.duplicate()
