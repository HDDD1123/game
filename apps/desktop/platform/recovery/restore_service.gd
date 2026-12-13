extends RefCounted
## 故障恢复入口（任务4 T4-15 的可独立验证部分）：把 `.bak` 预览出来，玩家确认后才能恢复。
##
## 边界：
##   * 只处理"存档 + 它的 .bak"，不碰窗口配置、不做迁移、不改世代收据；
##   * 恢复前先把当前档另存为 `<path>.before-restore`，恢复失败要能退回；
##   * 没有 .bak 或 .bak 解析不了就明确报错，不假装恢复成功；
##   * 返回的 receipt 记录"用哪个备份、何时、恢复前后体积"，供 UI 与交付清单核对。

const BEFORE_RESTORE_SUFFIX := ".before-restore"

var _path := ""

func _init(save_path: String = "") -> void:
	if not save_path.is_empty():
		_path = save_path

func set_path(save_path: String) -> void:
	_path = save_path

func backup_path() -> String:
	return _path + ".bak"

## 只读预览：备份是否存在、多大、能解析出哪个版本/第几月。
func inspect_backup() -> Dictionary:
	var backup := backup_path()
	var result := {"exists": false, "path": backup, "bytes": 0, "version": -1,
		"month": -1, "population": -1, "ok": false, "message": "没有备份文件。"}
	if not FileAccess.file_exists(backup):
		return result
	result.exists = true
	var file := FileAccess.open(backup, FileAccess.READ)
	if file == null:
		result.message = "备份存在但无法打开（%s）。" % error_string(FileAccess.get_open_error())
		return result
	result.bytes = file.get_length()
	var text := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		result.message = "备份不是合法 JSON，不能用来恢复。"
		return result
	var record: Dictionary = parsed
	var version: Variant = record.get("version")
	if typeof(version) == TYPE_INT or typeof(version) == TYPE_FLOAT:
		result.version = int(version)
	var state: Variant = record.get("state")
	if typeof(state) == TYPE_DICTIONARY:
		var month: Variant = state.get("month")
		if typeof(month) == TYPE_INT or typeof(month) == TYPE_FLOAT:
			result.month = int(month)
		var population: Variant = state.get("population")
		if typeof(population) == TYPE_INT or typeof(population) == TYPE_FLOAT:
			result.population = int(population)
	result.ok = result.version > 0
	result.message = "备份可读：版本 %d，第 %d 月，人口 %d，%d 字节。" % [result.version, result.month, result.population, result.bytes]
	return result

## 玩家确认后恢复。confirm 必须显式为 true，避免误触。
func restore(confirm: bool) -> Dictionary:
	if not confirm:
		return {"ok": false, "message": "未确认，未做任何改动。"}
	if _path.is_empty():
		return {"ok": false, "message": "没有设置存档路径。"}
	var info := inspect_backup()
	if not info["ok"]:
		return {"ok": false, "message": "不能恢复：" + str(info["message"])}

	var backup := backup_path()
	var keep := _path + BEFORE_RESTORE_SUFFIX
	var had_current := FileAccess.file_exists(_path)
	if had_current:
		if FileAccess.file_exists(keep):
			DirAccess.remove_absolute(keep)
		if DirAccess.copy_absolute(_path, keep) != OK:
			return {"ok": false, "message": "无法先保留当前存档，恢复中止（原档未改动）。"}

	var temporary := _path + ".restore-tmp"
	if DirAccess.copy_absolute(backup, temporary) != OK:
		return {"ok": false, "message": "无法复制备份，恢复中止。"}
	if had_current and DirAccess.remove_absolute(_path) != OK:
		DirAccess.remove_absolute(temporary)
		return {"ok": false, "message": "无法替换当前存档，恢复中止。"}
	if DirAccess.rename_absolute(temporary, _path) != OK:
		DirAccess.remove_absolute(temporary)
		if had_current:
			DirAccess.copy_absolute(keep, _path)
		return {"ok": false, "message": "恢复失败，已尝试退回恢复前的存档。"}

	# 恢复后自检：解不出 JSON 就退回
	var check := inspect_file(_path)
	if not check["ok"]:
		if had_current:
			DirAccess.remove_absolute(_path)
			DirAccess.copy_absolute(keep, _path)
		return {"ok": false, "message": "恢复出的文件无法解析，已退回恢复前的存档。"}

	return {
		"ok": true,
		"message": "已从备份恢复（版本 %d，第 %d 月）。恢复前的存档保留为 %s。" % [check["version"], check["month"], keep.get_file()],
		"receipt": {
			"source": backup.get_file(),
			"kept_current_as": keep.get_file() if had_current else "",
			"bytes": check["bytes"],
			"version": check["version"],
			"month": check["month"],
		},
	}

## 恢复后的自检：与存档层同样的最低要求（JSON 对象 + 整数版本 + state 对象）。
func inspect_file(path: String) -> Dictionary:
	var result := {"ok": false, "version": -1, "month": -1, "bytes": 0, "message": ""}
	if not FileAccess.file_exists(path):
		result.message = "文件不存在。"
		return result
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		result.message = "无法打开。"
		return result
	result.bytes = file.get_length()
	var text := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		result.message = "不是 JSON 对象。"
		return result
	var record: Dictionary = parsed
	var version: Variant = record.get("version")
	var int_like: bool = typeof(version) == TYPE_INT \
		or (typeof(version) == TYPE_FLOAT and is_equal_approx(float(version), round(float(version))))
	if not int_like:
		result.message = "缺少整数版本号。"
		return result
	result.version = int(version)
	var state: Variant = record.get("state")
	if typeof(state) != TYPE_DICTIONARY:
		result.message = "缺少 state。"
		return result
	var month: Variant = state.get("month")
	if typeof(month) == TYPE_INT or typeof(month) == TYPE_FLOAT:
		result.month = int(month)
	result.ok = true
	return result
