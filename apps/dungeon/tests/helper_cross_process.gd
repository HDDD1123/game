extends SceneTree
## 跨进程存档验证（两次独立 Godot 进程）：
##   step1: 正常开局 → 开始手动远征 → 打第 1 关 → 保存 → 退出进程
##   step2: 新进程读取存档 → 确认同一远征/同一进度 → 打完 → 结算 → 再次保存
##   step3: 新进程读取 → 确认结算已入账且重复结算不发放
## 用法：godot --headless --path apps/dungeon --script res://tests/helper_cross_process.gd -- step1|step2|step3
const Presets = preload("res://core/integration/presets.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const SaveStore = preload("res://core/persistence/save_store.gd")

func _save_path() -> String:
	return "user://cross_process_save.json"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var step: String = str(args[0]) if args.size() > 0 else "step1"
	var store = SaveStore.new()
	var path := _save_path()
	if step == "step1":
		for suffix in ["", ".bak", ".tmp"]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
		var state: Dictionary = Presets.normal_starter()
		var request: Dictionary = ExpeditionService.build_default_request(state, {"control_mode": "manual", "expedition_id": "exp_cross_0001"})
		var started: Dictionary = ExpeditionService.start(state, request)
		var ran: Dictionary = ExpeditionService.run_stage(state)
		var saved: Dictionary = store.save_game(state, path)
		print("CROSS step1 start=", started.ok, " stage1=", ran.ok, " status=", state.expedition.run_status, " stage=", state.expedition.current_stage, " pending=", state.expedition.pending_rewards.size(), " save=", saved.ok)
		quit(0 if (started.ok and ran.ok and saved.ok) else 1)
		return
	if step == "step2":
		var loaded: Dictionary = store.load_game(path)
		if not loaded.ok:
			print("CROSS step2 load failed: ", loaded.get("message", ""))
			quit(1)
			return
		var state2: Dictionary = loaded.state
		var exp: Dictionary = state2.expedition
		var same: bool = str(exp.expedition_id) == "exp_cross_0001" and str(exp.run_status) == "in_progress" and int(exp.current_stage) == 2
		var pending_before: int = (exp.pending_rewards as Array).size()
		var guard := 0
		while ExpeditionService.has_active_expedition(state2) and guard < 10:
			ExpeditionService.run_stage(state2)
			guard += 1
		var settled: Dictionary = ExpeditionService.settle(state2)
		var saved2: Dictionary = store.save_game(state2, path)
		print("CROSS step2 loaded_same=", same, " pending_before=", pending_before, " final=", state2.expedition.run_status, " settled=", settled.ok, " save=", saved2.ok, " settlements=", state2.settlements.size())
		quit(0 if (same and pending_before > 0 and settled.ok and saved2.ok and state2.settlements.size() == 1) else 1)
		return
	var loaded3: Dictionary = store.load_game(path)
	if not loaded3.ok:
		print("CROSS step3 load failed: ", loaded3.get("message", ""))
		quit(1)
		return
	var state3: Dictionary = loaded3.state
	var exp3: Dictionary = state3.expedition
	var settled_ok: bool = str(exp3.get("run_status", "")) == "settled" and state3.settlements.size() == 1
	var before: Dictionary = state3.warehouse.duplicate(true)
	var dup: Dictionary = ExpeditionService.settle(state3)
	var after: Dictionary = state3.warehouse
	var no_double: bool = (not bool(dup.get("ok", false))) or bool(dup.get("already_applied", false))
	print("CROSS step3 settled=", settled_ok, " repeat_blocked_or_already=", no_double, " warehouse_unchanged=", before == after)
	quit(0 if (settled_ok and no_double and before == after) else 1)
