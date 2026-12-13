extends RefCounted
## 24 条随机事件的运行器（任务4 T4-09 的组件部分；与 T2-12 的抽取/期限对齐）。
##
## 职责：
##   * 从 data/narrative/events_24.json 读事件；
##   * 按 counters/月份过滤条件、冷却与"近期已发生"，给出可抽列表；
##   * 用**确定性**权重选择（种子来自调用方，不依赖随机数状态），因此读档不会重抽；
##   * 管理"正在处理"的事件与期限；到期用 default_choice 结算；
##   * 只返回计划（costs/effects/facts/feedback），不扣资源、不写存档——那是 T2 的事。
##
## 明确不做：不创建计时器、不读文件以外的 I/O、不推进月份、不校验资源是否足够（T2 校验）。

const EVENTS_PATH := "res://data/narrative/events_24.json"

var _events: Dictionary = {}     # id -> event
var _warnings: Array[String] = []
var _active: Dictionary = {}     # {event_id, start_month, deadline_month}
var _resolved: Dictionary = {}   # event_id -> month resolved

func load_events() -> Dictionary:
	_events = {}
	_warnings = []
	if not FileAccess.file_exists(EVENTS_PATH):
		_warnings.append("事件数据缺失：%s" % EVENTS_PATH)
		return {"ok": false, "count": 0, "message": "事件数据缺失。"}
	var file := FileAccess.open(EVENTS_PATH, FileAccess.READ)
	if file == null:
		_warnings.append("事件数据无法打开")
		return {"ok": false, "count": 0, "message": "事件数据无法打开。"}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("events")) != TYPE_ARRAY:
		_warnings.append("事件数据格式不符")
		return {"ok": false, "count": 0, "message": "事件数据格式不符。"}
	for item: Variant in parsed["events"]:
		if typeof(item) != TYPE_DICTIONARY or not item.has("id"):
			_warnings.append("忽略一条缺少 id 的事件")
			continue
		_events[str(item["id"])] = item
	return {"ok": true, "count": _events.size(), "message": "已载入 %d 条事件。" % _events.size()}

func event(event_id: String) -> Dictionary:
	return (_events.get(event_id, {}) as Dictionary).duplicate(true)

func active() -> Dictionary:
	return _active.duplicate(true)

func warnings() -> Array[String]:
	return _warnings.duplicate()

## 可抽列表：条件全部满足、不在冷却、不是当前事件。
func eligible(counters: Dictionary, month: int) -> Array[String]:
	var result: Array[String] = []
	for id: String in _events.keys():
		if _active.get("event_id", "") == id:
			continue
		if _in_cooldown(id, month):
			continue
		if not _conditions_met(_events[id].get("conditions", []), counters):
			continue
		result.append(id)
	result.sort()
	return result

func _in_cooldown(event_id: String, month: int) -> bool:
	if not _resolved.has(event_id):
		return false
	var cooldown := int(_events[event_id].get("cooldown_months", 0))
	return month - int(_resolved[event_id]) < cooldown

func _conditions_met(conditions: Variant, counters: Dictionary) -> bool:
	if typeof(conditions) != TYPE_ARRAY:
		return true
	for item: Variant in conditions:
		if typeof(item) != TYPE_DICTIONARY:
			return false
		var name := str(item.get("counter", ""))
		if name.is_empty():
			continue
		if not counters.has(name):
			return false
		var value: Variant = counters[name]
		if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
			return false
		if not _compare(int(value), str(item.get("op", ">=")), int(item.get("value", 0))):
			return false
	return true

func _compare(value: int, op: String, expected: int) -> bool:
	match op:
		">=": return value >= expected
		"<=": return value <= expected
		">": return value > expected
		"<": return value < expected
		"==": return value == expected
		"!=": return value != expected
		_: return false

## 确定性选择：同一个 seed + 同一可抽列表 -> 同一个事件；读档后传同一个 seed 不会重抽。
func pick(seed_value: int, counters: Dictionary, month: int) -> Dictionary:
	var candidates := eligible(counters, month)
	if candidates.is_empty():
		return {"ok": false, "event_id": "", "message": "当前没有可抽取的事件。"}
	var total := 0
	for id: String in candidates:
		total += maxi(1, int(_events[id].get("weight", 1)))
	var offset: int = absi(hash(str(seed_value) + "|" + str(month))) % total
	for id: String in candidates:
		var weight := maxi(1, int(_events[id].get("weight", 1)))
		if offset < weight:
			return {"ok": true, "event_id": id, "message": "抽取到 %s。" % id}
		offset -= weight
	return {"ok": true, "event_id": candidates[candidates.size() - 1], "message": "抽取到末尾候选。"}

func start(event_id: String, month: int) -> Dictionary:
	if not _events.has(event_id):
		return {"ok": false, "message": "未知事件 ID：%s" % event_id}
	if not _active.is_empty():
		return {"ok": false, "message": "已有事件在处理中，不能同时开始两件。"}
	var deadline := int(_events[event_id].get("deadline_months", 1))
	_active = {"event_id": event_id, "start_month": month, "deadline_month": month + maxi(1, deadline)}
	return {
		"ok": true,
		"message": "开始处理事件。",
		"event": event(event_id),
		"deadline_month": _active["deadline_month"],
	}

func choose(choice_id: String, month: int) -> Dictionary:
	if _active.is_empty():
		return {"ok": false, "message": "当前没有待处理事件。"}
	var current := event(str(_active["event_id"]))
	var plan := {}
	for item: Variant in current.get("choices", []):
		if typeof(item) == TYPE_DICTIONARY and str(item.get("id", "")) == choice_id:
			plan = item
			break
	if plan.is_empty():
		return {"ok": false, "message": "无效选项：%s" % choice_id}
	_resolved[str(_active["event_id"])] = month
	_active = {}
	return {
		"ok": true,
		"message": str(plan.get("feedback", "已处理。")),
		"choice_id": choice_id,
		"costs": plan.get("costs", {}),
		"effects": plan.get("effects", {}),
		"facts": plan.get("facts", []),
	}

## 到期：用 default_choice 结算（不静默消失）。
func expire(month: int) -> Dictionary:
	if _active.is_empty():
		return {"ok": false, "message": "当前没有待处理事件。"}
	var current := event(str(_active["event_id"]))
	var default_id := str(current.get("default_choice", ""))
	if default_id.is_empty():
		return {"ok": false, "message": "事件没有 default_choice，不能自动结算。"}
	var result := choose(default_id, month)
	if result.ok:
		result["expired"] = true
		result["message"] = "事件到期，按默认后果结算：" + str(result.message)
	return result

## 存档：只存"正在处理的事件 + 已发生月份"，不含 UI 状态。
func save_state() -> Dictionary:
	return {"version": 1, "active": _active.duplicate(true), "resolved": _resolved.duplicate(true)}

func load_state(state: Dictionary) -> Dictionary:
	_active = {}
	_resolved = {}
	if typeof(state) != TYPE_DICTIONARY:
		return {"ok": false, "message": "事件状态格式不符。"}
	var active_value: Variant = state.get("active", {})
	if typeof(active_value) == TYPE_DICTIONARY:
		var event_id := str(active_value.get("event_id", ""))
		if not event_id.is_empty() and _events.has(event_id):
			_active = active_value.duplicate(true)
	var resolved_value: Variant = state.get("resolved", {})
	if typeof(resolved_value) == TYPE_DICTIONARY:
		for key: Variant in resolved_value.keys():
			var value: Variant = resolved_value[key]
			if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
				_resolved[str(key)] = int(value)
	return {"ok": true, "message": "事件状态已恢复；正在处理的事件不会被重抽。", "active": _active.duplicate(true)}
