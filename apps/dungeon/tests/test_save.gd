extends SceneTree
## 存档专项（E 组）：往返/备份/损坏保护/版本不兼容/远征途中保存/读档后随机一致。
const Contracts = preload("res://core/contracts/contracts.gd")
const Presets = preload("res://core/integration/presets.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const SaveStore = preload("res://core/persistence/save_store.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _clean(paths: Array) -> void:
	for p in paths:
		for suffix in ["", ".bak", ".tmp"]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(str(p) + suffix))

func _initialize() -> void:
	var path := "user://test_save_roundtrip.json"
	_clean([path])
	check(OS.get_user_data_dir().contains("Dungeon Prototype D0.9"), "user:// 目录使用独立应用名（与 2.1 不同）")
	var store = SaveStore.new()
	var state: Dictionary = Presets.normal_starter()
	check(store.validate_state(state).ok, "正常开局状态通过存档校验")
	var saved: Dictionary = store.save_game(state, path)
	check(saved.ok, "E01/E02 保存成功：" + str(saved.get("message", "")))
	check(FileAccess.file_exists(path), "存档文件已生成")
	check(not FileAccess.file_exists(path + ".tmp"), "临时文件已改名")
	var loaded: Dictionary = store.load_game(path)
	check(loaded.ok, "E02 读档成功")
	check(loaded.state == store._normalize(state), "读档后状态与保存前完全一致（数值规范化为整数）")
	# 再次保存生成 .bak
	state.warehouse.resources.food = int(state.warehouse.resources.food) + 1
	check(store.save_game(state, path).ok, "第二次保存成功")
	check(FileAccess.file_exists(path + ".bak"), "E11 第二次保存保留 .bak 备份")
	var loaded2: Dictionary = store.load_game(path)
	check(loaded2.ok and int(loaded2.state.warehouse.resources.food) == int(state.warehouse.resources.food), "读档读到最新一份")
	# 损坏主档：不静默回退，但报告备份可用；显式 allow_backup 才读备份
	var bad_file := FileAccess.open(path, FileAccess.WRITE)
	bad_file.store_string("{ this is not json")
	bad_file.close()
	var bad_load: Dictionary = store.load_game(path)
	check(not bad_load.ok, "E10 主档损坏时读取失败")
	check(bool(bad_load.get("backup_available", false)), "E11 损坏时报告有 .bak 备份")
	var backup_load: Dictionary = store.load_game(path, true)
	check(backup_load.ok and bool(backup_load.get("from_backup", false)), "E11 显式 allow_backup 从 .bak 恢复")
	check(int(backup_load.state.warehouse.resources.food) == int(state.warehouse.resources.food) - 1, "备份是上一份有效存档")
	# 写坏文件后再保存，恢复可用
	check(store.save_game(state, path).ok, "坏档之后仍可保存新档")
	var after_fix: Dictionary = store.load_game(path)
	check(after_fix.ok, "修复后读取成功")
	# 非法状态拒绝写入，原文件不变
	var before_text := FileAccess.get_file_as_string(path)
	var invalid: Dictionary = state.duplicate(true)
	invalid.warehouse.resources.food = -5
	var rej: Dictionary = store.save_game(invalid, path)
	check(not bool(rej.get("ok", true)), "E09 非法状态拒绝保存（负资源）")
	check(FileAccess.get_file_as_string(path) == before_text, "E09 拒绝保存后原文件不变")
	# 结构被改坏
	var invalid2: Dictionary = state.duplicate(true)
	invalid2.soldiers.erase(invalid2.soldiers.keys()[0])
	# 删掉一个士兵但仍被引用不是本层校验范围；换掉士兵的 health_status 更直接
	invalid2 = state.duplicate(true)
	var sid0 = invalid2.soldiers.keys()[0]
	invalid2.soldiers[sid0].health_status = "zombie"
	check(not bool(store.save_game(invalid2, path).get("ok", true)), "E09 非法士兵状态拒绝保存")
	# 版本不兼容
	var env := {"version": 99, "saved_at": 0, "state": state}
	var f2 := FileAccess.open(path, FileAccess.WRITE)
	f2.store_string(JSON.stringify(env))
	f2.close()
	var vload: Dictionary = store.load_game(path)
	check(not vload.ok, "E15 版本不兼容被拒")
	_clean([path])

	# ---------- 远征途中保存 / 读档 / 随机结果一致 ----------
	var p2 := "user://test_save_expedition.json"
	_clean([p2])
	var s: Dictionary = Presets.normal_starter()
	var req: Dictionary = ExpeditionService.build_default_request(s, {"control_mode": "manual", "expedition_id": "exp_save_test"})
	ExpeditionService.start(s, req)
	ExpeditionService.run_stage(s)
	check(s.expedition.current_stage == 2, "打完第 1 关后当前关卡=2")
	check(store.save_game(s, p2).ok, "E04 战斗途中保存成功")
	var mid: Dictionary = store.load_game(p2)
	check(mid.ok, "E04 战斗途中读档成功")
	check(mid.state.expedition == s.expedition, "读档后远征状态完全一致（含 pending_rewards/随机状态/历史）")
	check(mid.state.expedition.pending_rewards.size() > 0, "既有待领奖励仍在，未被重抽")
	# 用读档后的状态继续战斗（若重抽会得到不同结果）；同时从存档再读一份独立继续
	var other: Dictionary = store.load_game(p2).state
	ExpeditionService.run_stage(mid.state)
	ExpeditionService.run_stage(other)
	check(mid.state.expedition.dead_soldier_ids == other.expedition.dead_soldier_ids, "E13 读档后继续战斗结果确定一致（不是新随机）")
	check(mid.state.expedition.pending_rewards == other.expedition.pending_rewards, "E13 读档后继续掉落一致")
	# 反复读取不叠加
	var w0: Dictionary = (mid.state.warehouse as Dictionary).duplicate(true)
	for i in range(3):
		var again: Dictionary = store.load_game(p2)
		check(again.ok, "重复读档成功")
		check(again.state.warehouse == w0, "E14 重复读取不改变仓库/不叠加强化")
	_clean([p2])

	# ---------- 读取不污染当前运行状态：load不存在时返回失败且不涉及state ----------
	var missing: Dictionary = store.load_game("user://definitely_missing_save.json")
	check(not missing.ok, "缺失存档返回失败")

	print("DUNGEON SAVE: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
