extends SceneTree
## UI 冒烟（控件信号，不是真人鼠标）：正常开局 → 开始远征 → 逐关 → 结算 → 保存 → 重开场景读回。
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _clean_default() -> void:
	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://dungeon-save-v1.json" + suffix))

func _initialize() -> void:
	_clean_default()
	var scene = load("res://ui/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	check(scene.state.get("kingdom_id", "") == "kingdom_demo_001", "UI 正常开局（无需注资）")
	check(scene.state.soldiers.size() == 10, "UI 显示 10 名民兵")
	check(scene.buttons["start_manual"].disabled == false, "开始远征按钮可用")
	scene.buttons["start_manual"].pressed.emit()
	await process_frame
	check(str(scene.state.expedition.run_status) == "in_progress", "UI 点开始远征进入 in_progress")
	check(scene.buttons["start_manual"].disabled, "远征中开始按钮禁用")
	check(scene.buttons["next"].disabled == false, "下一关按钮可用")
	for i in range(6):
		if str(scene.state.expedition.get("run_status", "")) == "in_progress":
			scene.buttons["next"].pressed.emit()
			await process_frame
	check(str(scene.state.expedition.run_status) == "cleared", "UI 逐关推进到通关（状态 %s）" % str(scene.state.expedition.get("run_status", "")))
	check(scene.buttons["next"].disabled, "通关后下一关禁用")
	check(scene.buttons["settle"].disabled == false, "通关后结算按钮可用")
	scene.buttons["settle"].pressed.emit()
	await process_frame
	check(str(scene.state.expedition.run_status) == "settled", "UI 结算后状态 settled")
	check(scene.state.settlements.size() == 1, "UI 结算写入 settlements")
	check(scene.buttons["settle"].disabled, "结算后按钮禁用")
	check(FileAccess.file_exists("user://dungeon-save-v1.json"), "操作后已自动保存存档文件存在")
	# 重开场景：应从存档读回已结算状态
	scene.queue_free()
	await process_frame
	var scene2 = load("res://ui/main.tscn").instantiate()
	root.add_child(scene2)
	await process_frame
	await process_frame
	check(str(scene2.state.get("expedition", {}).get("run_status", "")) == "settled", "重开 UI 场景后读回已结算状态")
	check(scene2.state.settlements.size() == 1, "读回结算记录")
	# 测试预设入口
	scene2.preset_option.select(0)
	scene2._load_preset()
	await process_frame
	check(str(scene2.state.get("save_kind", "")).begins_with("preset:"), "调试预设入口可加载（标记为预设）")
	# 载入预设后仍可开始自动远征
	scene2.buttons["start_auto"].pressed.emit()
	await process_frame
	check(str(scene2.state.expedition.get("control_mode", "")) == "auto", "UI 自动远征入口写入 control_mode=auto")
	_clean_default()
	print("DUNGEON UI SMOKE: %d checks, %d failures" % [checks, failures])
	scene2.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
