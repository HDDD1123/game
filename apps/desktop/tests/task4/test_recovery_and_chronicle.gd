extends SceneTree
## 任务4 T4-15（备份预览/恢复）+ T4-07/08（人才生平/年代记）测试。
## 运行：
##   godot --headless --path apps/desktop --script res://tests/task4/test_recovery_and_chronicle.gd

const RestoreService = preload("res://platform/recovery/restore_service.gd")
const Chronicle = preload("res://platform/narrative/chronicle.gd")

const SAVE := "user://test-task4-recovery.json"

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

func _cleanup() -> void:
	for suffix: String in ["", ".bak", ".before-restore", ".restore-tmp"]:
		var path := SAVE + suffix
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _initialize() -> void:
	_test_restore()
	_test_chronicle()
	_cleanup()
	print("TASK4 RECOVERY+CHRONICLE TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _test_restore() -> void:
	_cleanup()
	var service = RestoreService.new(SAVE)
	var missing: Dictionary = service.inspect_backup()
	check(not missing.ok, "没有备份时不可恢复")
	check(not service.restore(true).ok, "没有备份时 restore 拒绝")

	# 正常备份：当前是第 5 月，备份是第 3 月
	_write(SAVE, JSON.stringify({"version": 5, "state": {"month": 5, "population": 12}}))
	_write(SAVE + ".bak", JSON.stringify({"version": 5, "state": {"month": 3, "population": 11}}))
	var info: Dictionary = service.inspect_backup()
	check(info.ok and info.version == 5 and info.month == 3 and info.population == 11, "备份预览读出月份与人口")
	check(info.message.find("第 3 月") >= 0, "预览文案写明月份")

	check(not service.restore(false).ok, "未确认时不恢复")
	var result: Dictionary = service.restore(true)
	check(result.ok, "确认后恢复成功")
	check(result.receipt.month == 3, "收据记录恢复到的月份")
	check(FileAccess.file_exists(SAVE + ".before-restore"), "恢复前把当前档另存了")
	var restored: Dictionary = service.inspect_file(SAVE)
	check(restored.ok and restored.month == 3, "恢复后的文件可解析且是备份内容")

	# 坏备份：拒绝且不动当前档
	_write(SAVE + ".bak", "{not json")
	var before: String = _read(SAVE)
	var bad: Dictionary = service.restore(true)
	check(not bad.ok, "坏备份拒绝恢复")
	check(_read(SAVE) == before, "坏备份时当前档未被改动")

	# 结构不完整的备份：拒绝
	_write(SAVE + ".bak", JSON.stringify({"version": 5}))
	check(not service.restore(true).ok, "缺 state 的备份拒绝恢复")

	# 版本是浮点整数（Godot JSON 常见）也要接受
	_write(SAVE + ".bak", JSON.stringify({"version": 5.0, "state": {"month": 4}}))
	var float_version: Dictionary = service.restore(true)
	check(float_version.ok and float_version.receipt.version == 5, "浮点整数版本也能恢复")

func _read(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	var text := file.get_as_text()
	file.close()
	return text

func _test_chronicle() -> void:
	var chronicle = Chronicle.new()
	var empty: Dictionary = chronicle.render_chronicle([], {})
	check(empty.ok and empty.years.is_empty(), "没有事实时不编造年份")
	check(empty.transitions.births == 0 and empty.transitions.deaths == 0, "空输入不产生转变计数")

	var facts: Array = [
		{"type": "talent_recruited", "fact_id": "f1", "game_month": 0, "talent_id": "t-farmer"},
		{"type": "resident_born", "fact_id": "f2", "game_month": 2, "count": 3},
		{"type": "talent_assigned", "fact_id": "f3", "game_month": 5, "talent_id": "t-farmer", "assignment_id": "farm"},
		{"type": "trade_completed", "fact_id": "f4", "game_month": 13, "gave": "wood", "gave_amount": 20, "got": "food", "got_amount": 18},
		{"type": "resident_adulthood", "fact_id": "f5", "game_month": 14, "count": 2},
		{"type": "resident_retired", "fact_id": "f6", "game_month": 25, "count": 1},
		{"type": "talent_departed", "fact_id": "f7", "game_month": 26, "talent_id": "t-farmer", "reason": "resign"},
		{"type": "resident_died", "fact_id": "f8", "game_month": 26, "count": 2, "cause": "age"},
		{"type": "unknown_thing", "fact_id": "f9", "game_month": 26},
	]
	var result: Dictionary = chronicle.render_chronicle(facts, {"months_played": 30})
	check(result.ok, "年代记可渲染")
	check(result.years.size() == 3, "跨 26 个月分成 3 年（实际 %d）" % result.years.size())
	check(result.years[0].year == 1 and result.years[1].year == 2 and result.years[2].year == 3, "年份编号从 1 开始")
	check(result.years[0].label == "第 1 年", "年份标签中文")
	check(result.years[0].entries.size() == 3, "第 1 年 3 条事实")
	check(result.years[1].entries.size() == 2, "第 2 年 2 条事实")
	check(result.total_entries == 9, "条目总数等于事实数")
	check(result.years[0].text.find("居民出生×3") >= 0, "年份摘要写清数量")
	check(result.years[2].text.find("离世") >= 0, "死亡进入年份摘要")

	check(result.transitions.births == 3, "出生计数")
	check(result.transitions.adulthoods == 2, "成年计数")
	check(result.transitions.retirements == 1, "退休计数")
	check(result.transitions.deaths == 2, "死亡计数（只算 resident_died 的 count）")

	check(result.talents.size() == 1, "人才按 talent_id 聚合")
	var talent: Dictionary = result.talents[0]
	check(talent.talent_id == "t-farmer", "人才 ID")
	check(talent.timeline.size() == 3, "人才生平 3 段")
	check(talent.status == "departed", "离任状态与死亡分开")
	check(talent.timeline[0].month == 0 and talent.timeline[2].month == 26, "时间线按月份排序")

	check(not result.warnings.is_empty(), "未知事实类型留下警告")
	# 同一输入两次渲染一致
	var again: Dictionary = chronicle.render_chronicle(facts, {"months_played": 30})
	check(again.years.size() == result.years.size() and again.total_entries == result.total_entries, "同输入同输出")
