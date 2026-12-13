extends RefCounted
## 任务3 T3-15/16（2.1）：继承经济与路线结算。
## 纯计算：算遗产、可携带研究点、代际收据幂等；并给出四种结局所需事实。
## 不写盘、不随机；真正的落盘与原子提交由 DSH2 的世代档负责。

const PERCENT := 10
const CAPS := {"food": 30, "wood": 20, "ore": 8}
const BASE_POINTS_CARRY := 2

## 遗产：只算已入库净额，按 10% 向下取整，各自封顶。
func legacy_from(stored: Dictionary) -> Dictionary:
	var result := {}
	for resource in CAPS:
		var amount := maxi(0, int(stored.get(resource, 0)))
		var ten := int(floor(float(amount) * float(PERCENT) / 100.0))
		result[resource] = mini(ten, int(CAPS[resource]))
	return result

## 研究点携带：基础点最多 2，高级点必须满足前置才保留。
func carry_points(base_points: int, advanced: Array, satisfied_prereqs: Array) -> Dictionary:
	var base := clampi(base_points, 0, BASE_POINTS_CARRY)
	var kept: Array = []
	var dropped: Array = []
	for item in advanced:
		var id := String((item as Dictionary).get("id", ""))
		var prereqs: Array = (item as Dictionary).get("requires", [])
		var ok := true
		for prereq in prereqs:
			if not satisfied_prereqs.has(String(prereq)):
				ok = false
				break
		if ok:
			kept.append(item)
		else:
			dropped.append(id)
	return {"base": base, "advanced_kept": kept, "advanced_dropped": dropped}

## 收据 ID：父局 + 子局确定，重复领取可识别。
func receipt_id(parent_run: String, child_run: String) -> String:
	return "receipt:%s>%s" % [parent_run, child_run]

## 领取：幂等；已领取则拒绝并返回原收据。
func claim(parent_run: String, child_run: String, claimed: Array, legacy: Dictionary) -> Dictionary:
	var id := receipt_id(parent_run, child_run)
	if claimed.has(id):
		return {"ok": false, "problem": "该份遗产已领取。", "problem_code": "E_ALREADY_CLAIMED",
			"receipt": id, "granted": {}}
	return {"ok": true, "problem": "", "problem_code": "", "receipt": id,
		"granted": legacy.duplicate(true), "facts": ["legacy_claimed:" + id]}

## 两条路线 × 四种结局所需事实（交给 DSH4 验收）。
func route_end(route: String, outcome: String) -> Dictionary:
	var valid_routes := ["grain_trade", "frontier_mine"]
	var valid_outcomes := ["victory", "failure", "retire", "handover"]
	if not valid_routes.has(route):
		return {"ok": false, "problem": "未知路线: %s" % route, "problem_code": "E_UNKNOWN_ROUTE"}
	if not valid_outcomes.has(outcome):
		return {"ok": false, "problem": "未知结局: %s" % outcome, "problem_code": "E_UNKNOWN_OUTCOME"}
	var facts: Array = ["route_ended:%s:%s" % [route, outcome]]
	match outcome:
		"victory":
			facts.append_array(["route_stage3_completed", "legacy_eligible"])
		"failure":
			facts.append_array(["kingdom_ended", "legacy_eligible"])
		"retire":
			facts.append_array(["voluntary_retire", "legacy_eligible"])
		"handover":
			facts.append_array(["heir_handover", "legacy_eligible"])
	return {"ok": true, "problem": "", "problem_code": "", "route": route, "outcome": outcome, "facts": facts}

## 两代模拟：一代结束 → 遗产 → 二代开局 → 二代结束 → 再算遗产。
func simulate_two_generations(gen1_stored: Dictionary, gen2_stored: Dictionary) -> Dictionary:
	var legacy1 := legacy_from(gen1_stored)
	var gen2_start := legacy1.duplicate(true)
	var legacy2 := legacy_from(gen2_stored)
	return {
		"gen1_stored": gen1_stored.duplicate(true),
		"legacy1": legacy1,
		"gen2_start": gen2_start,
		"gen2_stored": gen2_stored.duplicate(true),
		"legacy2": legacy2,
		"gen2_start_non_zero": int(legacy1.get("food", 0)) + int(legacy1.get("wood", 0)) + int(legacy1.get("ore", 0)) > 0,
	}

## 空仓：遗产全 0，二代按新局开始。
func empty_inventory_case() -> Dictionary:
	return {"legacy": legacy_from({"food": 0, "wood": 0, "ore": 0}), "gen2_start": {"food": 0, "wood": 0, "ore": 0}}
