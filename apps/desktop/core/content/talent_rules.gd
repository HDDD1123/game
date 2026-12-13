extends RefCounted
## 任务3 T3-07/08/09（2.1）：六职业能力、性格分支与委任回收。
## 纯计算：读目录 talents 配置 + 上下文，不修改 Kingdom、不写文件、不随机。
## 覆盖：农务官、厨师、将军、斥候、铁匠、学者；四种性格（prudent/brave/greedy/diligent）。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

const ASSIGNMENTS := ["farm_steward", "kitchen", "expedition_general", "patrol", "forge", "library"]
const PERSONALITIES := ["prudent", "brave", "greedy", "diligent"]

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func talent(talent_id: String) -> Dictionary:
	for item in _data().get("talents", []):
		if String((item as Dictionary).get("id", "")) == talent_id:
			return item
	return {}

## 合并基础效果与性格分支（性格覆盖同名字段）。
func effect_for(talent_id: String, personality: String = "") -> Dictionary:
	var item := talent(talent_id)
	if item.is_empty():
		return {}
	var base: Dictionary = (item.get("effect", {}) as Dictionary).get("args", {})
	var merged := base.duplicate(true)
	if not personality.is_empty():
		var branch = (item.get("personalities", {}) as Dictionary).get(personality, null)
		if typeof(branch) == TYPE_DICTIONARY:
			for key in branch:
				merged[key] = branch[key]
	return merged

## 委任校验：存在、岗位匹配、未死亡、岗位空、驻军冲突。
func assign_plan(context: Dictionary, talent_id: String, assignment_id: String) -> Dictionary:
	var item := talent(talent_id)
	if item.is_empty():
		return _fail("未知人才: %s" % talent_id, "E_UNKNOWN_TALENT")
	if not (item.get("assignments", []) as Array).has(assignment_id):
		return _fail("%s 不能担任 %s。" % [talent_id, assignment_id], "E_BAD_ASSIGNMENT")
	var roster: Dictionary = context.get("talents", {})
	if not roster.has(talent_id):
		return _fail("该人才不在册。", "E_NOT_RECRUITED")
	var record: Dictionary = roster[talent_id]
	if bool(record.get("dead", false)):
		return _fail("%s 已去世，无法委任。" % talent_id, "E_DEAD")
	if int(record.get("garrison", 0)) > 0:
		return _fail("%s 正在驻军，不能同时委任。" % talent_id, "E_CONFLICT")
	var assignments: Dictionary = context.get("assignments", {})
	for other_id in assignments:
		if String(assignments[other_id]) == assignment_id:
			if String(other_id) == talent_id:
				return _fail("该人才已在此岗位。", "E_ALREADY_ASSIGNED")
			return _fail("岗位 %s 已被 %s 占用。" % [assignment_id, other_id], "E_SLOT_TAKEN")
	var personality := String(record.get("personality", ""))
	if not personality.is_empty() and not PERSONALITIES.has(personality):
		return _fail("未知性格: %s" % personality, "E_BAD_PERSONALITY")
	return {
		"ok": true, "problem": "", "problem_code": "",
		"talent_id": talent_id, "assignment_id": assignment_id, "personality": personality,
		"effect": effect_for(talent_id, personality),
		"facts": ["talent_assigned:%s:%s" % [talent_id, assignment_id]],
	}

## 离任：归还岗位、撤销效果。
func revoke_plan(context: Dictionary, talent_id: String) -> Dictionary:
	var assignments: Dictionary = context.get("assignments", {})
	if not assignments.has(talent_id):
		return _fail("%s 当前没有岗位。" % talent_id, "E_NOT_ASSIGNED")
	return {
		"ok": true, "problem": "", "problem_code": "",
		"talent_id": talent_id, "freed": String(assignments[talent_id]),
		"facts": ["talent_revoked:" + talent_id],
	}

## 死亡/移除：撤销效果、归还岗位，并留事实给史书。
func death_plan(context: Dictionary, talent_id: String) -> Dictionary:
	var roster: Dictionary = context.get("talents", {})
	if not roster.has(talent_id):
		return _fail("该人才不在册。", "E_NOT_RECRUITED")
	var assignments: Dictionary = context.get("assignments", {})
	return {
		"ok": true, "problem": "", "problem_code": "",
		"talent_id": talent_id,
		"freed": String(assignments.get(talent_id, "")),
		"facts": ["talent_dead:%s" % talent_id, "talent_revoked:%s" % talent_id],
	}

## 汇总当前在岗人才的效果（供 DSH2 月结消费）。
func active_effects(context: Dictionary) -> Dictionary:
	var total := {
		"auto_harvest_batches": 0, "food_per_month": 0, "attack_flat": 0,
		"equipment_discount_percent": 0, "warning_months": 0, "research_points_per_10_months": 0,
		"casualty_reduction_percent": 0, "loot_percent": 0, "cook_ration_percent": 0,
	}
	var assignments: Dictionary = context.get("assignments", {})
	var roster: Dictionary = context.get("talents", {})
	for talent_id in assignments:
		if not roster.has(talent_id):
			continue
		var record: Dictionary = roster[talent_id]
		if bool(record.get("dead", false)):
			continue
		var effect := effect_for(String(talent_id), String(record.get("personality", "")))
		for key in total:
			if effect.has(key):
				total[key] = int(total[key]) + int(effect[key])
	return total

## 六职业能力预览表（文档用，也可被 UI 读）。
func ability_table() -> Array:
	var rows: Array = []
	for item in _data().get("talents", []):
		var talent_id := String((item as Dictionary).get("id", ""))
		var base := effect_for(talent_id, "")
		var branches := {}
		for personality in PERSONALITIES:
			var effect := effect_for(talent_id, personality)
			if effect != base:
				branches[personality] = effect
		rows.append({
			"id": talent_id, "name": String((item as Dictionary).get("name", "")),
			"assignments": item.get("assignments", []), "base": base,
			"personality_branches": branches,
		})
	return rows

func _fail(problem: String, code: String) -> Dictionary:
	return {"ok": false, "problem": problem, "problem_code": code}
