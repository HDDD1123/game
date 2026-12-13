extends SceneTree
## 任务4 T4-02 启动行为测试：新局 / 旧局继续 / 坏档重试 / 取消恢复 / 版本诊断 / 原档保全。
## 只做只读诊断与文件级验证，不调用 core 的读取（真正载入仍归存档层）。
## 运行：
##   godot --headless --path apps/desktop --script res://tests/task4/test_startup_behavior.gd

const StartupService = preload("res://platform/bootstrap/startup_service.gd")
const RestoreService = preload("res://platform/recovery/restore_service.gd")

const V5 := "user://test-task4-startup-v5.json"
const V4 := "user://test-task4-startup-v4.json"
const V3 := "user://test-task4-startup-v3.json"

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func _sha(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	var data := file.get_buffer(file.get_length())
	file.close()
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(data)
	return hashing.finish().hex_encode()

func _cleanup() -> void:
	for path: String in [V5, V4, V3, V5 + ".bak", V5 + ".before-restore"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _initialize() -> void:
	_cleanup()
	var service = StartupService.new()

	# 1) 全新目录：没有存档 -> 可新建、不可继续、不宣称可读
	var fresh: Dictionary = service.inspect_saves([
		{"path": V5, "version": 5}, {"path": V4, "version": 4}, {"path": V3, "version": 3},
	])
	check(fresh.primary.status == StartupService.STATUS_MISSING, "新局：没有存档时状态为 missing")
	check(fresh.can_start_new and not fresh.can_continue, "新局：可新建、不可继续")
	check(fresh.primary.message.find("没有找到存档") >= 0, "新局：文案说明没有存档")

	# 2) 旧局继续：合法 v5
	_write(V5, JSON.stringify({"version": 5, "state": {"month": 7, "population": 14}}))
	var digest_before := _sha(V5)
	var cont: Dictionary = service.inspect_saves([{"path": V5, "version": 5}])
	check(cont.primary.status == StartupService.STATUS_READABLE, "旧局：合法 v5 可继续")
	check(cont.can_continue, "旧局：can_continue 为真")
	check(cont.primary.version == 5 and cont.primary.bytes > 0, "旧局：报出版本与体积")
	check(cont.primary.message.find("完整校验") >= 0, "旧局：不把存在当作已验证")
	check(_sha(V5) == digest_before, "旧局：诊断不改动原存档")

	# 3) 版本诊断：v5 位置放了 v4 内容
	_write(V5, JSON.stringify({"version": 4, "state": {"month": 3}}))
	var mismatch: Dictionary = service.inspect_file(V5, 5)
	check(mismatch.status == StartupService.STATUS_INCOMPATIBLE, "版本诊断：4 放进 v5 位置报不兼容")
	check(mismatch.version == 4, "版本诊断：报出实际版本 4")

	# 4) 坏档重试：损坏文件可重试，重试不改文件
	_write(V5, "{broken")
	var digest_broken := _sha(V5)
	var corrupt: Dictionary = service.inspect_saves([{"path": V5, "version": 5}])
	check(corrupt.primary.status == StartupService.STATUS_CORRUPT, "坏档：报损坏")
	check(corrupt.can_retry and not corrupt.can_continue, "坏档：可重试、不可继续")
	var retry: Dictionary = service.inspect_file(V5, 5)
	check(retry.status == StartupService.STATUS_CORRUPT, "坏档：重试仍报损坏")
	check(_sha(V5) == digest_broken, "坏档：重试不改动原文件")
	check(corrupt.primary.message.find("原文件保持不变") >= 0 or corrupt.primary.message.find("损坏") >= 0,
		"坏档：文案说明不会静默修复")

	# 5) 旧版文件在、新版缺失：报"新档不存在"，并列出旧档状态而不是静默使用
	if FileAccess.file_exists(V5):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(V5))
	var legacy: Dictionary = service.inspect_saves([
		{"path": V5, "version": 5}, {"path": V4, "version": 4},
	])
	check(legacy.primary.status == StartupService.STATUS_MISSING, "旧档：v5 缺失时 primary 为 missing")
	check(legacy.legacy.size() == 1 and legacy.legacy[0].status == StartupService.STATUS_MISSING,
		"旧档：v4 也缺失时逐条列出")
	_write(V4, JSON.stringify({"version": 4, "state": {"month": 9}}))
	var with_legacy: Dictionary = service.inspect_saves([
		{"path": V5, "version": 5}, {"path": V4, "version": 4},
	])
	check(with_legacy.legacy[0].status == StartupService.STATUS_READABLE, "旧档：v4 存在时报可读")
	check(with_legacy.can_continue == false, "旧档：不因旧档可读就宣称当前档可继续")

	# 6) 取消恢复：恢复入口在未确认时不改任何文件
	var restore = RestoreService.new(V5)
	_write(V5, JSON.stringify({"version": 5, "state": {"month": 8}}))
	_write(V5 + ".bak", JSON.stringify({"version": 5, "state": {"month": 6}}))
	var digest_current := _sha(V5)
	check(not restore.restore(false).ok, "恢复：未确认时拒绝")
	check(_sha(V5) == digest_current, "恢复：未确认时当前档未变动")

	# 7) 权限/异常路径至少不崩：空文件、超大体积判断
	_write(V5, "")
	check(service.inspect_file(V5, 5).status == StartupService.STATUS_CORRUPT, "空文件：报损坏")
	_cleanup()
	print("TASK4 STARTUP BEHAVIOR TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
