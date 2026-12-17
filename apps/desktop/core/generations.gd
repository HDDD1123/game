extends RefCounted
## 世代档（交付单 12-14：父局 ID 唯一绑定子局与收据）。
## 独立于主存档，先写临时文件再替换，保留 .bak。

const VERSION := 1
var path := "user://generations-v1.json"

func load_all() -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"version": VERSION, "records": [], "corrupt": false}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"version": VERSION, "records": [], "corrupt": true, "error": "世代档无法打开"}
	var raw := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(raw)
	if not parsed is Dictionary:
		return {"version": VERSION, "records": [], "corrupt": true, "error": "世代档不是合法 JSON"}
	if not parsed.get("records") is Array:
		return {"version": VERSION, "records": [], "corrupt": true, "error": "世代档缺少 records"}
	return parsed

func save_all(data: Dictionary) -> bool:
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.flush()
	var err := file.get_error()
	file.close()
	if err != OK:
		return false
	if FileAccess.file_exists(path):
		var backup := path + ".bak"
		if FileAccess.file_exists(backup):
			DirAccess.remove_absolute(backup)
		if DirAccess.rename_absolute(path, backup) != OK:
			return false
	if DirAccess.rename_absolute(temporary, path) != OK:
		return false
	return true

func find_parent(parent_id: String) -> Dictionary:
	var data: Dictionary = load_all()
	for record in data.get("records", []):
		if str(record.get("parent_id", "")) == parent_id:
			return record
	return {}

func record_child(parent_id: String, child_id: String, receipt: String, child_initial: Dictionary) -> Dictionary:
	var data: Dictionary = load_all()
	if bool(data.get("corrupt", false)):
		return {"ok": false, "error": "世代档损坏，不能当作空档重新发放"}
	var existing: Dictionary = find_parent(parent_id)
	if not existing.is_empty():
		return {"ok": false, "existing": existing}
	data.records.append({"parent_id": parent_id, "child_id": child_id, "receipt": receipt,
		"child_initial": child_initial.duplicate(true), "created_month": int(child_initial.get("months", 0))})
	if not save_all(data):
		return {"ok": false, "error": "写入世代档失败"}
	return {"ok": true, "record": data.records[data.records.size() - 1]}
