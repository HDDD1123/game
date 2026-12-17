extends SceneTree
## 跨进程二代验证：第一次调用写父/子存档，第二次调用（新进程）读取并回旧父档确认。
## 用法：godot --headless --path apps/desktop --script res://tests/task2/cross_process_generation.gd -- step1|step2
const Kingdom = preload("res://core/kingdom.gd")
const SaveStore = preload("res://core/save_store.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var step := str(args[0]) if args.size() > 0 else "step1"
	var gen_path := "user://cross-gen-v1.json"
	var save_path := "user://cross-child-save.json"
	var parent_path := "user://cross-parent.json"
	var store = SaveStore.new()
	if step == "step1":
		for p in [gen_path, save_path, parent_path]:
			for s in ["", ".bak", ".tmp"]:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(str(p) + s))
		var g = Kingdom.new()
		g._generations.path = gen_path
		g.act("new_game", {"enable_content_preview": true})
		var snap: Dictionary = g.snapshot()
		snap.food = 357
		snap.wood = 87
		snap.ore = 96
		snap.summary_done = true
		if not g.import_snapshot(snap):
			print("CROSS step1 import failed"); quit(1); return
		var parent_snapshot: Dictionary = g.snapshot()
		# 父档单独保存（用于第二步回旧父档）
		var pf := FileAccess.open(parent_path, FileAccess.WRITE)
		pf.store_string(JSON.stringify(parent_snapshot, "\t"))
		pf.close()
		if not g.act("confirm_inheritance").ok:
			print("CROSS step1 confirm failed"); quit(1); return
		g.act("advance_month")
		if not store.save_game(g, save_path).ok:
			print("CROSS step1 save failed"); quit(1); return
		print("CROSS step1 OK game_id=", g.view().game_id, " gen=", g.view().generation, " months=", g.snapshot().months)
		quit(0)
		return
	# step2: 新进程
	var loaded = Kingdom.new()
	loaded._generations.path = gen_path
	var saved: Dictionary = store.load_game(loaded, save_path)
	if not saved.ok:
		print("CROSS step2 load failed: ", saved.message); quit(1); return
	var child_id := str(loaded.view().game_id)
	print("CROSS step2 loaded game_id=", child_id, " gen=", loaded.view().generation, " months=", loaded.snapshot().months, " food=", loaded.snapshot().food, " carry=", loaded.snapshot().carry_points)
	var base_ok: bool = int(loaded.view().generation) == 2 and int(loaded.snapshot().months) == 1 and int(loaded.snapshot().carry_points) == 2 and not str(loaded.view().legacy_receipt).is_empty()
	# 回旧父档再确认 -> 只回到同一子局当前进度，不重复发资源
	var parent_again = Kingdom.new()
	parent_again._generations.path = gen_path
	parent_again.save_store = store
	parent_again.save_path = save_path
	var pf := FileAccess.open(parent_path, FileAccess.READ)
	if pf == null:
		print("CROSS step2 parent missing"); quit(1); return
	var parent_snap = JSON.parse_string(pf.get_as_text())
	pf.close()
	if not parent_again.import_snapshot(parent_snap):
		print("CROSS step2 parent import failed"); quit(1); return
	var re: Dictionary = parent_again.act("confirm_inheritance")
	var same: bool = re.ok and str(parent_again.view().game_id) == child_id and int(parent_again.snapshot().months) == int(loaded.snapshot().months) and int(parent_again.snapshot().food) == int(loaded.snapshot().food)
	print("CROSS step2 reenter=", same, " game_id=", parent_again.view().game_id, " months=", parent_again.snapshot().months, " food=", parent_again.snapshot().food)
	quit(0 if (base_ok and same) else 1)
