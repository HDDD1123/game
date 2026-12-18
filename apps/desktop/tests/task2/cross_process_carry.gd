extends SceneTree
## 跨进程继承研究点：step1 造二代并在花掉 1 个继承点后保存；step2 新进程继续并花掉剩余点再保存；
## step3 新进程核对解锁节点、余额与局信息。
## 用法：godot --headless --path apps/desktop --script res://tests/task2/cross_process_carry.gd -- step1|step2|step3
const Kingdom = preload("res://core/kingdom.gd")
const SaveStore = preload("res://core/save_store.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var step := str(args[0]) if args.size() > 0 else "step1"
	var gen_path := "user://cross-carry-gen.json"
	var save_path := "user://cross-carry-save.json"
	var store = SaveStore.new()
	if step == "step1":
		for p in [gen_path, save_path]:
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
			print("CARRY step1 import failed"); quit(1); return
		if not g.act("confirm_inheritance").ok:
			print("CARRY step1 confirm failed"); quit(1); return
		g.act("advance_month")
		var p: Dictionary = g.snapshot().pending
		if not p.is_empty():
			g.act("reject_refugees", {"event_id": p.id})
		if not g.act("unlock_skill", {"tree": "farm", "node": "farm_tools"}).ok:
			print("CARRY step1 unlock tools failed"); quit(1); return
		if not g.act("unlock_skill", {"tree": "farm", "node": "farm_irrigation"}).ok:
			print("CARRY step1 unlock irrigation failed"); quit(1); return
		var saved: Dictionary = store.save_game(g, save_path)
		if not saved.ok:
			print("CARRY step1 save failed: ", saved.message); quit(1); return
		print("CARRY step1 OK game_id=", g.view().game_id, " carry=", g.snapshot().carry_points, "/", g.snapshot().carry_total, " alloc=", g.snapshot().carry_alloc, " unlocked=", g.view().skills.farm.nodes[0].unlocked, ",", g.view().skills.farm.nodes[1].unlocked)
		quit(0)
		return
	if step == "step2":
		var loaded = Kingdom.new()
		loaded._generations.path = gen_path
		var saved: Dictionary = store.load_game(loaded, save_path)
		if not saved.ok:
			print("CARRY step2 load failed: ", saved.message); quit(1); return
		var ok1: bool = int(loaded.snapshot().carry_points) == 1 and int(loaded.snapshot().carry_total) == 2 and bool(loaded.view().skills.farm.nodes[0].unlocked) and bool(loaded.view().skills.farm.nodes[1].unlocked)
		# 余额 1 -> 民居加固屋梁（自有点），再加建阁楼（跨树用掉最后一个继承点）
		var beams: Dictionary = loaded.act("unlock_skill", {"tree": "housing", "node": "housing_beams"})
		var lofts: Dictionary = loaded.act("unlock_skill", {"tree": "housing", "node": "housing_lofts"})
		var saved2: Dictionary = store.save_game(loaded, save_path)
		print("CARRY step2 loaded_ok=", ok1, " beams=", beams.ok, " lofts=", lofts.ok, " save2=", saved2.ok, " carry=", loaded.snapshot().carry_points, " alloc=", loaded.snapshot().carry_alloc)
		quit(0 if (ok1 and beams.ok and lofts.ok and saved2.ok) else 1)
		return
	var final = Kingdom.new()
	final._generations.path = gen_path
	var saved3: Dictionary = store.load_game(final, save_path)
	if not saved3.ok:
		print("CARRY step3 load failed: ", saved3.message); quit(1); return
	var nodes_ok: bool = bool(final.view().skills.farm.nodes[0].unlocked) and bool(final.view().skills.farm.nodes[1].unlocked) and bool(final.view().skills.housing.nodes[0].unlocked) and bool(final.view().skills.housing.nodes[1].unlocked)
	var carry_ok: bool = int(final.snapshot().carry_points) == 0 and int(final.snapshot().carry_total) == 2 and int(final.snapshot().carry_alloc.get("farm", 0)) == 1 and int(final.snapshot().carry_alloc.get("housing", 0)) == 1
	print("CARRY step3 game_id=", final.view().game_id, " gen=", final.view().generation, " months=", final.snapshot().months, " unlocked_ok=", nodes_ok, " carry_ok=", carry_ok)
	quit(0 if (nodes_ok and carry_ok) else 1)
