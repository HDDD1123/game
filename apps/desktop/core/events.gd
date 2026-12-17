extends RefCounted
## 2.1 随机事件运行器（交付单第三步）。Kingdom 在月界调用；只读目录与状态，不直接改世界。

const MAJOR_CATEGORIES := ["disaster"]

var events: Array = []

func _init(catalog_events: Array = []) -> void:
	events = catalog_events

func by_id(id: String) -> Dictionary:
	for event in events:
		if str(event.get("id", "")) == id:
			return event
	return {}

func is_major(event: Dictionary) -> bool:
	return str(event.get("category", "")) in MAJOR_CATEGORIES

func trigger_met(event: Dictionary, state: Dictionary) -> bool:
	var trigger: Dictionary = event.get("trigger", {})
	var months := int(state.get("months", 0))
	if trigger.has("min_month") and months < int(trigger.min_month):
		return false
	if trigger.has("max_month") and months > int(trigger.max_month):
		return false
	if trigger.has("require_building") and not (state.get("buildings", []) as Array).has(str(trigger.get("require_building", ""))):
		return false
	for site in trigger.get("require_progress", {}):
		if int((state.get("progress", {}) as Dictionary).get(site, 0)) < int(trigger.require_progress[site]):
			return false
	return true

func eligible(event: Dictionary, state: Dictionary) -> bool:
	var id := str(event.get("id", ""))
	var meta: Dictionary = (state.get("event_meta", {}) as Dictionary).get(id, {})
	if int(meta.get("count", 0)) >= int(event.get("repeat_limit", 1)):
		return false
	if int(meta.get("cooldown_until", 0)) > int(state.get("months", 0)):
		return false
	for active in state.get("events_active", []):
		if str(active.get("id", "")) == id:
			return false
	return trigger_met(event, state)

## 确定性抽取：种子 = 局 ID + 月份，界面刷新/读档不会重抽。
func draw(state: Dictionary) -> Dictionary:
	var pool: Array = []
	var total := 0
	for event in events:
		if eligible(event, state):
			pool.append(event)
			total += maxi(1, int(event.get("weight", 1)))
	if pool.is_empty():
		return {}
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s:%d" % [str(state.get("event_seed", 0)), int(state.get("months", 0))])
	var roll := rng.randi_range(1, total)
	var acc := 0
	for event in pool:
		acc += maxi(1, int(event.get("weight", 1)))
		if roll <= acc:
			return event
	return pool[0]
