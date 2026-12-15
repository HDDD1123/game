extends SceneTree
## 2.1 交付单：完整第二代（局 ID、继承资源、保存退出重启、旧父局重复确认、子局防重领）。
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
	var gen_path := "user://test-generation-v1.json"
	var save_path := "user://test-generation-save.json"
	for p in [gen_path, save_path, gen_path + ".bak", gen_path + ".tmp", save_path + ".bak", save_path + ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

	var g = Kingdom.new()
	g._generations.path = gen_path
	g.act("new_game", {"enable_content_preview": true})
	var parent_id := str(g.view().game_id)
	check(not parent_id.is_empty(), "新局有局 ID")
	var s: Dictionary = g.snapshot()
	s.food = 357
	s.wood = 87
	s.ore = 96
	check(g.import_snapshot(s), "导入 357/87/96")
	check(g.act("preview_inheritance").ok, "预览遗产")
	check(int(g.view().legacy_preview.food) == 30 and int(g.view().legacy_preview.wood) == 8 and int(g.view().legacy_preview.ore) == 8, "10% 封顶 30/8/8")
	var parent_snapshot: Dictionary = g.snapshot()
	check(g.act("confirm_inheritance").ok, "确认交接")
	check(int(g.view().generation) == 2, "进入第二代")
	var child_id := str(g.view().game_id)
	check(child_id != parent_id, "子局 ID 与父局不同")
	check(str(g.view().legacy_receipt).begins_with("rcpt-"), "收据已记录")
	check(int(g.snapshot().food) == 30 and int(g.snapshot().wood) == 8 and int(g.snapshot().ore) == 8, "二代继承 30/8/8")

	# 二代过一月并改变一项资源，保存 -> 重启 -> 继续
	g.act("advance_month")
	var after_food := int(g.snapshot().food)
	var months_after := int(g.snapshot().months)
	var store = SaveStore.new()
	check(store.save_game(g, save_path).ok, "保存二代")
	var loaded = Kingdom.new()
	loaded._generations.path = gen_path
	check(store.load_game(loaded, save_path).ok, "重启后读取二代")
	check(str(loaded.view().game_id) == child_id, "继续后仍是同一子局")
	check(int(loaded.view().generation) == 2, "继续后仍为第二代")
	check(int(loaded.snapshot().months) == months_after, "日期保留")
	check(int(loaded.snapshot().food) == after_food, "库存保留")
	check(str(loaded.view().legacy_receipt).begins_with("rcpt-"), "收据保留")

	# 恢复旧父档再确认：只回到对应子局，不重复发资源
	var again = Kingdom.new()
	again._generations.path = gen_path
	again.save_store = store
	again.save_path = save_path
	check(again.import_snapshot(parent_snapshot), "恢复父局快照")
	check(again.act("preview_inheritance").ok, "父局再预览")
	var reenter: Dictionary = again.act("confirm_inheritance")
	check(reenter.ok, "旧父局重复确认被受理")
	check(str(again.view().game_id) == child_id, "回到对应子局")
	check(int(again.snapshot().food) == int(loaded.snapshot().food), "不重复发放资源")
	check(int(again.snapshot().months) == months_after, "子局进度保留")

	# 子局不能再次领取
	check(loaded.act("confirm_inheritance").ok == false, "子局不能再次领取")

	for p in [gen_path, save_path, gen_path + ".bak", gen_path + ".tmp", save_path + ".bak", save_path + ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))

	print("T2-21 GENERATION: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
