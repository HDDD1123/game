extends SceneTree
## 2.1 交付单：完整第二代（局 ID、继承落地 30/20/0+增量、可分配研究点、保存退出重启、旧父局重复确认、子局防重领、坏世代档）。
const Kingdom = preload("res://core/kingdom.gd")
const SaveStore = preload("res://core/save_store.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _cleanup(paths: Array) -> void:
	for p in paths:
		for suffix in ["", ".bak", ".tmp"]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(str(p) + suffix))

func _initialize() -> void:
	var gen_path := "user://test-generation-v1.json"
	var save_path := "user://test-generation-save.json"
	var bad_gen_path := "user://test-generation-bad.json"
	_cleanup([gen_path, save_path, bad_gen_path])

	# 开局直接确认交接必须被拒（首次达成路线或结束才可确认）
	var fresh = Kingdom.new()
	check(fresh.act("confirm_inheritance").ok == false, "开局直接确认交接被拒")
	check(int(fresh.view().generation) == 1, "仍在一代")

	var g = Kingdom.new()
	g._generations.path = gen_path
	g.act("new_game", {"enable_content_preview": true})
	var parent_id := str(g.view().game_id)
	check(not parent_id.is_empty(), "新局有局 ID")
	var s: Dictionary = g.snapshot()
	s.food = 357
	s.wood = 87
	s.ore = 96
	s.summary_done = true
	check(g.import_snapshot(s), "导入 357/87/96 且已达成路线")
	check(int(g.view().preview.food) == 30 and int(g.view().preview.wood) == 8 and int(g.view().preview.ore) == 8, "预览只读 30/8/8")
	# 预览不改状态
	var before_preview: Dictionary = g.snapshot()
	check(g.act("preview_inheritance").ok, "预览遗产")
	check(g.snapshot() == before_preview, "预览无副作用")
	# 9/10/19 -> 0/1/1
	var small: Dictionary = g.snapshot()
	small.food = 9
	small.wood = 10
	small.ore = 19
	check(g.import_snapshot(small), "导入 9/10/19")
	check(int(g.view().preview.food) == 0 and int(g.view().preview.wood) == 1 and int(g.view().preview.ore) == 1, "下限样例 9/10/19 -> 0/1/1")
	check(g.import_snapshot(s), "恢复 357/87/96 样例")
	var parent_snapshot: Dictionary = g.snapshot()
	check(g.act("confirm_inheritance").ok, "确认交接")
	check(int(g.view().generation) == 2, "进入第二代")
	var child_id := str(g.view().game_id)
	check(child_id != parent_id, "子局 ID 与父局不同")
	check(str(g.view().legacy_receipt).begins_with("rcpt-"), "收据已记录")
	check(int(g.snapshot().food) == 60 and int(g.snapshot().wood) == 28 and int(g.snapshot().ore) == 8, "二代落地 30/20/0 + 30/8/8 = 60/28/8")
	check(int(g.snapshot().carry_points) == 2, "最多带入 2 点基础研究点")
	# 研究点实际可分配：农场自有 1 点先花，第 2 次花带入点
	check(g.act("unlock_skill", {"tree": "farm", "node": "farm_tools"}).ok, "花自有研究点解锁精细采收")
	check(int(g.snapshot().carry_points) == 2, "自有点优先，带入点未动")
	check(g.act("unlock_skill", {"tree": "farm", "node": "farm_irrigation"}).ok, "花带入研究点解锁灌溉水渠")
	check(int(g.snapshot().carry_points) == 1, "带入点被消耗 1 点")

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
	check(int(loaded.snapshot().carry_points) == 1, "研究点保留")
	check(str(loaded.view().legacy_receipt).begins_with("rcpt-"), "收据保留")

	# 恢复旧父档再确认：只回到对应子局最新进度，不重复发资源
	var again = Kingdom.new()
	again._generations.path = gen_path
	again.save_store = store
	again.save_path = save_path
	check(again.import_snapshot(parent_snapshot), "恢复父局快照")
	var reenter: Dictionary = again.act("confirm_inheritance")
	check(reenter.ok, "旧父局重复确认被受理")
	check(str(again.view().game_id) == child_id, "回到对应子局")
	check(int(again.snapshot().food) == int(loaded.snapshot().food), "不重复发放资源")
	check(int(again.snapshot().months) == months_after, "子局进度保留")

	# 子局不能再次领取
	check(loaded.act("confirm_inheritance").ok == false, "子局不能再次领取")

	# 坏世代档不能当空档重发
	var bad = Kingdom.new()
	bad._generations.path = bad_gen_path
	bad.act("new_game", {"enable_content_preview": true})
	var bs: Dictionary = bad.snapshot()
	bs.summary_done = true
	check(bad.import_snapshot(bs), "坏档样例已达成路线")
	var fw := FileAccess.open(bad_gen_path, FileAccess.WRITE)
	fw.store_string("{ not valid json")
	fw.close()
	var bad_confirm: Dictionary = bad.act("confirm_inheritance")
	check(bad_confirm.ok == false and str(bad_confirm.message).contains("损坏"), "坏世代档拒绝重发")
	check(int(bad.view().generation) == 1, "坏世代档后仍在一代")

	# 旧版 v5（缺扩展字段）可迁移
	var legacy = Kingdom.new()
	legacy.act("new_game", {"enable_content_preview": true})
	var old: Dictionary = legacy.snapshot()
	for k in ["content_mode", "buildings", "talents", "assignments", "trade_used_this_month", "content_skills", "content_points", "receipts", "policies", "equipment_bonus", "scout_warning", "cohorts", "outpost_garrison", "summary", "summary_done", "generation", "legacy_receipt", "legacy_preview", "retire_pending", "carry_points", "events_active", "event_meta", "threats", "demon_level", "game_id", "journey"]:
		old.erase(k)
	check(Kingdom.new().import_snapshot(old), "旧 v5 缺扩展字段可迁移导入")

	_cleanup([gen_path, save_path, bad_gen_path])
	print("T2-21 GENERATION: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
