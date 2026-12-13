extends RefCounted
## 2.1 目标与路线事实（交付单第一至三幕）。只记事实与计数，不做结算、不改资源。

var _facts: Dictionary = {}
var _counters: Dictionary = {}

func record(fact: String) -> void:
	if not fact.is_empty():
		_facts[fact] = true

func has(fact: String) -> bool:
	return _facts.has(fact)

func set_counter(key: String, value: int) -> void:
	_counters[key] = int(value)

func counter(key: String) -> int:
	return int(_counters.get(key, 0))

func add_counter(key: String, delta: int) -> void:
	set_counter(key, counter(key) + int(delta))

## 第一幕：实际收一次粮 + 处理一次来访。
func act1_done() -> bool:
	return has("harvested") and has("visitor_handled")

## 粮贸线：建成商栈、正收益成交一笔、当年安全度过旱季。
func trade_route_done(year: int) -> bool:
	return has("trading_post_built") and has("positive_trade") and has("drought_survived_" + str(year))

## 边境线：通关废墟、建成前哨、连续三个月实际产矿。
func border_route_done() -> bool:
	return has("ruins_cleared") and has("outpost_built") and counter("ore_streak") >= 3

func route_summary(year: int) -> String:
	if trade_route_done(year) and border_route_done():
		return "双线达成"
	if trade_route_done(year):
		return "粮贸线"
	if border_route_done():
		return "边境线"
	return ""

func current_goal(year: int) -> String:
	if not act1_done():
		if not has("harvested"):
			return "先收一次粮（农田详情里的「收粮」）。"
		return "处理一次来访（接纳或婉拒）。"
	if trade_route_done(year) or border_route_done():
		var summary := route_summary(year)
		return "路线已达成：%s。可继续经营，或隐退交接。" % summary
	var parts: Array = []
	if not has("trading_post_built"):
		parts.append("粮贸线：建成商栈（第 3 月后可建）")
	else:
		parts.append("粮贸线：完成一笔正收益交易 → 安全过旱季")
	if not has("outpost_built"):
		parts.append("边境线：通关林间废墟三层后建前哨")
	else:
		parts.append("边境线：派驻 2 人并连续 3 个月产矿（%d/3）" % counter("ore_streak"))
	return "；".join(parts)

func view() -> Dictionary:
	return {"facts": _facts.keys(), "counters": _counters.duplicate(),
		"act1": act1_done(), "ore_streak": counter("ore_streak"),
		"goal": current_goal(int(_counters.get("year", 0)))}

func snapshot() -> Dictionary:
	return {"facts": _facts.keys(), "counters": _counters.duplicate()}

func restore(value: Variant) -> bool:
	if not value is Dictionary:
		return false
	var facts = value.get("facts")
	var counters = value.get("counters")
	if not facts is Array or not counters is Dictionary:
		return false
	_facts = {}
	for fact in facts:
		if not fact is String:
			return false
		_facts[fact] = true
	_counters = {}
	for key in counters:
		if not counters[key] is int and not (counters[key] is float and is_equal_approx(float(counters[key]), round(float(counters[key])))):
			return false
		_counters[str(key)] = int(counters[key])
	return true
