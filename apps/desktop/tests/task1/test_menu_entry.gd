extends SceneTree
## 2.1 回执：首屏作为真实入口（项目 main_scene），新建 2.1 进内容模式，继续读取存档。
const Kingdom = preload("res://core/kingdom.gd")
const SaveStore = preload("res://core/save_store.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	# 项目主场景必须是 start.tscn
	var main_scene := str(ProjectSettings.get_setting("application/run/main_scene"))
	check(main_scene == "res://ui/start.tscn", "主场景是首屏")

	change_scene_to_file("res://ui/start.tscn")
	for i in range(4):
		await process_frame
	var start = current_scene
	check(start != null and start.has_method("apply_report"), "首屏已加载")
	# 新局：点按钮 -> 元数据动作 -> 主场景内容模式
	start.apply_report({"primary": {"status": "missing"}, "legacy": [], "can_continue": false, "message": "没有存档"})
	if start.has_method("button_texts"):
		check(start.button_texts().has("新建 2.1 王国"), "首屏有新建 2.1 按钮")
	start.new_button.pressed.emit()
	for i in range(5):
		await process_frame
	var main = current_scene
	check(main != null and main.has_method("_fill_journey"), "新建按钮进入主场景")
	if main != null and main.has_method("_fill_journey"):
		check(bool(main.game.view().features.content_mode), "新建 2.1 王国启用内容模式")

	# 继续：读取二代存档（用测试专用路径，不碰玩家默认存档）
	var store = SaveStore.new()
	var save_path := "user://test-menu-continue.json"
	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path + suffix))
	var source = Kingdom.new()
	source._generations.path = "user://test-menu-gen.json"
	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test-menu-gen.json" + suffix))
	source.act("new_game", {"enable_content_preview": true})
	var snap: Dictionary = source.snapshot()
	snap.summary_done = true
	snap.food = 357
	snap.wood = 87
	snap.ore = 96
	source.import_snapshot(snap)
	check(source.act("confirm_inheritance").ok, "准备二代存档")
	check(source.act("advance_month").ok, "二代过一月")
	var child_id := str(source.view().game_id)
	var child_months := int(source.snapshot().months)
	check(store.save_game(source, save_path).ok, "写出二代测试存档")

	main.saves.primary_path = save_path
	main.saves.legacy_path = "user://test-menu-none-v4.json"
	main.saves.ancient_path = "user://test-menu-none-v3.json"
	set_meta("start_action", {"action": "continue"})
	main._apply_start_action()
	check(str(main.game.view().game_id) == child_id, "继续后是同一子局")
	check(int(main.game.view().generation) == 2, "继续后仍为二代")
	check(int(main.game.snapshot().months) == child_months, "继续后月份保留")

	# 继续失败：损坏存档时保留当前进度并显示原因
	var before_id := str(main.game.view().game_id)
	var bad_path := "user://test-menu-bad.json"
	var bad_file := FileAccess.open(bad_path, FileAccess.WRITE)
	bad_file.store_string("{ not valid json")
	bad_file.close()
	main.saves.primary_path = bad_path
	set_meta("start_action", {"action": "continue"})
	main._apply_start_action()
	check(str(main.game.view().game_id) == before_id, "继续失败不改变当前进度")
	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(bad_path + suffix))
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test-menu-gen.json" + suffix))

	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path + suffix))
	print("TASK1-21 MENU ENTRY: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
