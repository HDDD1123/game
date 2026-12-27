extends RefCounted
## 地下城独立存档（DSH6）。user:// 目录由独立应用名 "Dungeon Prototype D0.9" 与 2.1 隔离。
## 文件格式：{"version": 1, "saved_at": <unix 秒>, "state": <GameState>}
## 写入：validate_state → 写 .tmp → 回读校验 → 旧档改名 .bak → .tmp 改名为主档 → 成功。
## 读取：校验失败不修改调用方状态，不静默回退；allow_backup=true 时才显式读 .bak（E11）。
const Contracts = preload("res://core/contracts/contracts.gd")
const VERSION := 1
const MAX_BYTES := 4194304
var primary_path := "user://dungeon-save-v1.json"

func validate_state(state: Variant) -> Dictionary:
	var e: Array = []
	if not state is Dictionary:
		return Contracts.result(["GameState 必须是 Dictionary"])
	if not Contracts.is_whole(state.get("schema_version")) or int(state.get("schema_version", -1)) != Contracts.SAVE_SCHEMA_VERSION:
		e.append("schema_version 不兼容（需要 %d）" % Contracts.SAVE_SCHEMA_VERSION)
	for key in ["kingdom_id", "generation_id"]:
		if not state.get(key) is String or str(state.get(key)).is_empty():
			e.append(key + " 缺失")
	var wh = state.get("warehouse")
	if not wh is Dictionary:
		e.append("warehouse 缺失")
	else:
		for bucket in ["resources", "materials", "fragments", "equipment", "accessories"]:
			var b = wh.get(bucket)
			if not b is Dictionary:
				e.append("warehouse." + bucket + " 缺失")
				continue
			for k in b:
				if not Contracts.is_whole(b[k]) or int(b[k]) < 0:
					e.append("warehouse.%s.%s 必须是非负整数" % [bucket, str(k)])
	var soldiers = state.get("soldiers")
	if not soldiers is Dictionary:
		e.append("soldiers 缺失")
	else:
		for sid in soldiers:
			var v := Contracts.validate_soldier(soldiers[sid])
			if not v.ok:
				e.append("soldiers.%s: %s" % [str(sid), Contracts.summary(v)])
			elif str((soldiers[sid] as Dictionary).get("soldier_id", "")) != str(sid):
				e.append("soldiers 的 key 与 soldier_id 不一致：" + str(sid))
	var talents = state.get("talents")
	if not talents is Dictionary:
		e.append("talents 缺失")
	else:
		for tid in talents:
			var v := Contracts.validate_talent(talents[tid])
			if not v.ok:
				e.append("talents.%s: %s" % [str(tid), Contracts.summary(v)])
	var barracks = state.get("barracks")
	if not barracks is Dictionary or not Contracts.is_whole(barracks.get("experience")) or int(barracks.get("experience", -1)) < 0:
		e.append("barracks.experience 必须是非负整数")
	if not state.get("dungeon_progress") is Dictionary:
		e.append("dungeon_progress 必须是 Dictionary")
	if not state.get("permanent") is Dictionary:
		e.append("permanent 必须是 Dictionary")
	if not state.get("equipped") is Dictionary:
		e.append("equipped 必须是 Dictionary")
	if not state.get("settlements") is Dictionary:
		e.append("settlements 必须是 Dictionary")
	if not state.get("history") is Array:
		e.append("history 必须是 Array")
	var exp = state.get("expedition")
	if exp is Dictionary:
		if not exp.is_empty():
			var v := Contracts.validate_expedition_state(exp)
			if not v.ok:
				e.append("expedition: " + Contracts.summary(v))
	else:
		e.append("expedition 必须是 Dictionary（空集表示没有远征）")
	return Contracts.result(e)

func save_game(state: Dictionary, path: String = "") -> Dictionary:
	if path.is_empty():
		path = primary_path
	var check := validate_state(state)
	if not check.ok:
		return {"ok": false, "message": "存档数据校验失败，未写入：" + Contracts.summary(check)}
	var raw := JSON.stringify({"version": VERSION, "saved_at": int(Time.get_unix_time_from_system()), "state": state}, "\t")
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "message": "无法创建临时存档：" + str(FileAccess.get_open_error())}
	file.store_string(raw)
	file.flush()
	var write_error: Error = file.get_error()
	file.close()
	if write_error != OK:
		return {"ok": false, "message": "写入失败，原存档未替换。"}
	# 回读校验：必须能重新解析并通过校验，才允许替换旧档
	var reread := _read_json(temporary)
	if reread.is_empty() or int(reread.get("version", -1)) != VERSION or not validate_state(reread.get("state")).ok:
		_remove(temporary)
		return {"ok": false, "message": "临时存档回读校验失败，原存档未替换。"}
	var backup := path + ".bak"
	var had_original := FileAccess.file_exists(path)
	if had_original:
		if FileAccess.file_exists(backup) and DirAccess.remove_absolute(backup) != OK:
			_remove(temporary)
			return {"ok": false, "message": "无法更新备份，原存档未替换。"}
		if DirAccess.rename_absolute(path, backup) != OK:
			_remove(temporary)
			return {"ok": false, "message": "无法备份原存档，保存中止。"}
	if DirAccess.rename_absolute(temporary, path) != OK:
		if had_original:
			DirAccess.rename_absolute(backup, path)
		return {"ok": false, "message": "替换存档失败，原文件已恢复。"}
	return {"ok": true, "message": "已保存地下城存档（v1）。"}

## allow_backup=false（默认）：主档损坏只报告，不静默回退。
func load_game(path: String = "", allow_backup: bool = false) -> Dictionary:
	if path.is_empty():
		path = primary_path
	var result := _load_path(path)
	if bool(result.get("ok", false)):
		return result
	if allow_backup:
		var alt := _load_path(path + ".bak")
		if bool(alt.get("ok", false)):
			alt["from_backup"] = true
			alt["message"] = "已从备份（.bak）恢复。"
			return alt
	result["backup_available"] = FileAccess.file_exists(path + ".bak")
	return result

func _load_path(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "message": "没有存档文件。"}
	var parsed := _read_json(path)
	if parsed.is_empty():
		return {"ok": false, "message": "存档无法解析（文件损坏）。"}
	if not Contracts.is_whole(parsed.get("version")) or int(parsed.get("version", -1)) != VERSION:
		return {"ok": false, "message": "存档版本不兼容或缺失。"}
	var state = parsed.get("state")
	if not state is Dictionary:
		return {"ok": false, "message": "存档缺少 state。"}
	var check := validate_state(state)
	if not check.ok:
		return {"ok": false, "message": "存档校验失败：" + Contracts.summary(check)}
	return {"ok": true, "message": "已读取地下城存档。", "state": _normalize(state)}

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	if file.get_length() > MAX_BYTES:
		file.close()
		return {}
	var text := file.get_as_text()
	file.close()
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {}
	var parsed = parser.data
	return parsed if parsed is Dictionary else {}

## JSON 数字都是 float：把整数值还原为 int，保证状态一致（0.7 这类比例不进入状态）。
func _normalize(value: Variant) -> Variant:
	if value is Dictionary:
		var out: Dictionary = {}
		for key in value:
			out[key] = _normalize(value[key])
		return out
	if value is Array:
		var out_array: Array = []
		for item in value:
			out_array.append(_normalize(item))
		return out_array
	if value is float and is_finite(value) and value == floor(value):
		return int(value)
	return value

func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
