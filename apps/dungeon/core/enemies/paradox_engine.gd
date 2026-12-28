extends RefCounted
## DSH3 黑暗悖论的确定性规则函数（无 UI、无时钟、无全局随机）。
## 敌方规则与友方纯强化版本共用同一套数值语义；DSH1 可把这些输入/输出直接作为执行规范。
## 运行时状态（层数、已触发次数、锁定集合）由调用方持有；本文件只计算单步结果。

const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

const FRIENDLY_STAT_TO_PARADOX := {
	"damage_cap_ratio": "paradox_zeno",
	"periodic_copy_power": "paradox_theseus",
	"schrodinger_boon": "paradox_schrodinger",
	"quantum_double_chance": "paradox_schrodinger",
	"observer_reduction": "paradox_observer",
	"observed_damage_reduction": "paradox_observer",
	"rewind_hp_ratio": "paradox_grandfather",
	"heap_threshold_bonus": "paradox_sorites",
	"red_queen_attack_per_stack": "paradox_red_queen",
	"survivor_bias_per_stack": "paradox_survivor_bias"
}

## DSH1 v2 接口包约定：这些 stat 由 DSH3 规则解释，不能在直通真实内核时误当成 DSH1 内置效果重复执行。
const DSH3_OWNED_MODIFIER_STATS := [
	"damage_cap_ratio", "damage_cap_min", "schrodinger", "schrodinger_boon", "quantum_double_chance",
	"observer_reduction", "observer_reduction_max", "observed_damage_reduction", "periodic_copy_power",
	"rewind_hp_ratio", "heap_threshold_bonus", "red_queen_attack_per_stack", "survivor_bias_per_stack"
]

static func _rule(paradox_id: String, friendly: bool = false) -> Dictionary:
	var p: Dictionary = ParadoxCatalog.get_paradox(paradox_id)
	return p.get("friendly_rule" if friendly else "enemy_rule", {})

static func _tags_overlap(tags: Array, forbidden: Array) -> bool:
	for tag in tags:
		if forbidden.has(tag):
			return true
	return false

## 芝诺的乌龟：只限制单次最终物理/魔法伤害。cap 具有固定最低值，但永远不会抬高低伤害。
static func zeno_cap(current_hp: int, raw_damage: int, damage_type: String = "physical", tags: Array = [], cfg: Dictionary = {}) -> Dictionary:
	var rule: Dictionary = cfg if not cfg.is_empty() else _rule("paradox_zeno")
	var original := maxi(0, raw_damage)
	if original == 0:
		return {"qualifies": false, "original_damage": 0, "damage": 0, "cap": 0, "capped": false, "reason": "non_positive_damage"}
	var allowed: Array = rule.get("qualifying_damage_types", ["physical", "magic"])
	if not allowed.has(damage_type):
		return {"qualifies": false, "original_damage": original, "damage": original, "cap": -1, "capped": false, "reason": "damage_type_not_qualified"}
	if _tags_overlap(tags, rule.get("bypass_tags", [])):
		return {"qualifies": false, "original_damage": original, "damage": original, "cap": -1, "capped": false, "reason": "bypass_tag"}
	var ratio := float(rule.get("ratio", 0.5))
	var min_cap := int(rule.get("min_cap", 8))
	var half_cap := int(floor(float(maxi(0, current_hp)) * ratio + 0.000001))
	var cap := maxi(min_cap, half_cap)
	var final_damage := mini(original, cap)
	return {
		"qualifies": true, "original_damage": original, "damage": final_damage, "cap": cap,
		"capped": final_damage < original, "ratio": ratio, "min_cap": min_cap, "current_hp": maxi(0, current_hp),
		"reason": "capped" if final_damage < original else "below_cap_unchanged"
	}

## 观察者效应：仅按真实锁定该单位的存活棋子数（去重）计算减伤，封顶。
static func observer_reduction(locked_count: int, cfg: Dictionary = {}) -> Dictionary:
	var rule: Dictionary = cfg if not cfg.is_empty() else _rule("paradox_observer")
	var n := maxi(0, locked_count)
	var per_lock := float(rule.get("per_lock", 0.1))
	var maximum := clampf(float(rule.get("max_reduction", 0.4)), 0.0, 1.0)
	var raw_reduction := per_lock * float(n)
	var reduction := minf(maximum, maxf(0.0, raw_reduction))
	return {
		"locked_count": n, "per_lock": per_lock, "max_reduction": maximum,
		"reduction": reduction, "multiplier": 1.0 - reduction, "capped": raw_reduction >= maximum - 0.000000001
	}

static func observer_apply(damage: int, locked_count: int, cfg: Dictionary = {}) -> int:
	if damage <= 0:
		return 0
	var rule: Dictionary = cfg if not cfg.is_empty() else _rule("paradox_observer")
	var info := observer_reduction(locked_count, rule)
	var reduction := float(info["reduction"])
	var raw := int(floor(float(damage) * (1.0 - reduction) + 0.000001))
	if reduction <= 0.0:
		return damage
	return maxi(int(rule.get("minimum_positive_damage", 1)), raw)

## 薛定谔的猫。mode: enemy_incoming / enemy_outgoing / friendly_outgoing / friendly_incoming。
## roll 由调用方的确定性随机流给出，范围 [0,1)。敌方低结果=1、高结果=双倍；友方只保留有利分支。
static func schrodinger_transform(damage: int, roll: float, mode: String = "enemy_incoming", cfg: Dictionary = {}) -> Dictionary:
	var original := maxi(0, damage)
	var result := {
		"mode": mode, "original_damage": original, "damage": original, "roll": roll,
		"triggered": false, "outcome": "unchanged"
	}
	if original <= 0:
		result["outcome"] = "non_positive_damage"
		return result
	var rule: Dictionary
	if mode.begins_with("enemy"):
		rule = cfg if not cfg.is_empty() else _rule("paradox_schrodinger", false)
		var low_chance := float(rule.get("low_chance", 0.5))
		if roll < low_chance:
			result["damage"] = int(rule.get("low_damage", 1))
			result["outcome"] = "low_one"
			result["triggered"] = true
		else:
			result["damage"] = original * int(rule.get("high_multiplier", 2))
			result["outcome"] = "high_double"
			result["triggered"] = true
		return result
	rule = cfg if not cfg.is_empty() else _rule("paradox_schrodinger", true)
	if mode == "friendly_outgoing":
		var high_chance := float(rule.get("outgoing_high_chance", rule.get("double_chance_default", 0.25)))
		if roll < high_chance:
			result["damage"] = original * int(rule.get("high_multiplier", 2))
			result["outcome"] = "boon_double"
			result["triggered"] = true
	else:
		var low_chance_friendly := float(rule.get("incoming_low_chance", rule.get("guard_chance_default", 0.25)))
		if roll < low_chance_friendly:
			result["damage"] = int(rule.get("low_damage", 1))
			result["outcome"] = "boon_one"
			result["triggered"] = true
	return result

## 忒修斯之船：从不可变基础属性快照计算一次周期拼装。
## owner_base 是持有者基础攻防；sources 是已经过滤好的可复制来源 [{id, base_stats, ...}]；
## existing_bonus 是之前周期已累计的攻防加成。计算只产出新增量，绝不读取 effective_stats 或已复制结果。
static func theseus_plan(owner_base: Dictionary, sources: Array, existing_bonus: Dictionary, cycles_used: int, cfg: Dictionary) -> Dictionary:
	var max_cycles := int(cfg.get("max_cycles", 3))
	if cycles_used >= max_cycles:
		return {"triggered": false, "reason": "cycle_cap", "cycles_used": cycles_used, "chosen_ids": [], "added": {}, "new_bonus": existing_bonus.duplicate(true), "capped": true}
	var ratios: Dictionary = cfg.get("copy_ratios", {"attack": 0.15, "defense": 0.15})
	var caps: Dictionary = cfg.get("max_bonus_ratio_of_owner", {"attack": 0.3, "defense": 0.3})
	var stats: Array = cfg.get("copy_stats", ["attack", "defense"])
	var max_sources := int(cfg.get("max_sources", 1))
	var remaining := {}
	var cap_limit := {}
	for stat in stats:
		var owner_value := float(owner_base.get(stat, 0))
		var cap_value := int(floor(owner_value * float(caps.get(stat, 0.3)) + 0.000001))
		cap_limit[stat] = cap_value
		remaining[stat] = maxi(0, cap_value - int(existing_bonus.get(stat, 0)))
	var candidates: Array = []
	for src in sources:
		if not src is Dictionary:
			continue
		var sb: Dictionary = src.get("base_stats", src.get("stats", {}))
		var score := 0
		for stat in stats:
			var gain := int(floor(float(sb.get(stat, 0)) * float(ratios.get(stat, 0.0)) + 0.000001))
			score += mini(int(remaining[stat]), gain)
		if score > 0:
			candidates.append({"id": str(src.get("actor_id", src.get("id", ""))), "base_stats": sb, "score": score})
	candidates.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))
	candidates.sort_custom(func(a, b): return int(a["score"]) > int(b["score"]))
	var chosen: Array = []
	var added := {}
	var new_bonus: Dictionary = existing_bonus.duplicate(true)
	for stat in stats:
		added[stat] = 0
		new_bonus[stat] = int(existing_bonus.get(stat, 0))
	for i in range(mini(max_sources, candidates.size())):
		var src: Dictionary = candidates[i]
		chosen.append(str(src["id"]))
		for stat in stats:
			var raw_gain := int(floor(float((src["base_stats"] as Dictionary).get(stat, 0)) * float(ratios.get(stat, 0.0)) + 0.000001))
			var gain_now := mini(int(remaining[stat]), raw_gain)
			if gain_now > 0:
				remaining[stat] = int(remaining[stat]) - gain_now
				added[stat] = int(added[stat]) + gain_now
				new_bonus[stat] = int(new_bonus[stat]) + gain_now
	var capped_now := false
	for stat in stats:
		if float(owner_base.get(stat, 0)) > 0.0 and int(new_bonus[stat]) >= int(cap_limit[stat]):
			capped_now = true
	return {
		"triggered": true, "cycle_index": cycles_used + 1, "cycles_used_after": cycles_used + 1,
		"chosen_ids": chosen, "added": added, "new_bonus": new_bonus,
		"cleanse_budget": int(cfg.get("cleanse_debuff_count", 0)), "capped": capped_now
	}

static func red_queen_next_stack(current_stacks: int, cfg: Dictionary = {}) -> Dictionary:
	var rule: Dictionary = cfg if not cfg.is_empty() else _rule("paradox_red_queen")
	var maximum := int(rule.get("max_stacks", 10))
	var gain := int(rule.get("gain_per_round", 1))
	var before := maxi(0, current_stacks)
	var after := mini(maximum, before + gain)
	return {"stacks_before": before, "stacks": after, "gain": after - before, "max_stacks": maximum, "capped": after >= maximum}

## 堆垛：一次主动进攻最多增加一次层数，满阈值触发一次并立刻清零。trigger_damage=false 时不会叠层。
static func sorites_next_stack(current_stacks: int, action_dealt_positive_damage: bool, cfg: Dictionary = {}) -> Dictionary:
	var rule: Dictionary = cfg if not cfg.is_empty() else _rule("paradox_sorites")
	var threshold := maxi(1, int(rule.get("threshold", 5)))
	var stack_cap := maxi(threshold, int(rule.get("stack_cap", 5)))
	var before := clampi(current_stacks, 0, stack_cap)
	if not action_dealt_positive_damage or int(rule.get("gain_per_qualifying_action", 1)) <= 0:
		return {"stacks_before": before, "stacks": before, "peak": before, "trigger": false, "threshold": threshold}
	var after := mini(stack_cap, before + int(rule.get("gain_per_qualifying_action", 1)))
	var triggered := after >= threshold
	var peak := after
	if triggered:
		after = int(rule.get("reset_to", 0))
	return {"stacks_before": before, "stacks": after, "peak": peak, "trigger": triggered, "threshold": threshold, "bonus_ratio": float(rule.get("bonus_ratio", 0.25))}

static func survivor_next_stack(current_stacks: int, cfg: Dictionary) -> Dictionary:
	var maximum := int(cfg.get("max_stacks", 4))
	var before := clampi(current_stacks, 0, maximum)
	var gain := int(cfg.get("gain_per_trigger", 1))
	var after := mini(maximum, before + maxi(0, gain))
	return {"stacks_before": before, "stacks": after, "gain": after - before, "max_stacks": maximum, "capped": after >= maximum}

static func grandfather_restore_hp(max_hp: int, ratio: float, minimum: int = 1) -> int:
	if max_hp <= 0:
		return 0
	return clampi(int(floor(float(max_hp) * clampf(ratio, 0.0, 1.0) + 0.000001)), maxi(1, minimum), max_hp)

## 把 DSH6 的 ModifierData（碎片/饰品/其他来源）转换成友方强化描述；未知属性返回 {}。
static func modifier_to_boon(modifier: Dictionary) -> Dictionary:
	var stat := str(modifier.get("stat", ""))
	if not FRIENDLY_STAT_TO_PARADOX.has(stat):
		return {}
	return {
		"paradox_id": FRIENDLY_STAT_TO_PARADOX[stat], "stat": stat,
		"value": float(modifier.get("value", 0.0)),
		"modifier_id": str(modifier.get("modifier_id", "")),
		"source": str(modifier.get("source", "")),
		"scope": str(modifier.get("scope", "")),
		"op": str(modifier.get("op", "add"))
	}

static func boons_from_modifiers(modifiers: Array) -> Array:
	var out: Array = []
	for m in modifiers:
		if m is Dictionary:
			var b := modifier_to_boon(m)
			if not b.is_empty():
				out.append(b)
	# 伴随修饰符只补充同一友方规则参数，不单独成为新 boon。
	for m in modifiers:
		if not m is Dictionary:
			continue
		var stat := str(m.get("stat", ""))
		var value := float(m.get("value", 0.0))
		if stat == "damage_cap_min":
			for b in out:
				if str(b.get("paradox_id", "")) == "paradox_zeno":
					b["min_cap"] = int(round(value))
		elif stat == "observer_reduction_max":
			for b in out:
				if str(b.get("paradox_id", "")) == "paradox_observer":
					b["max_reduction"] = clampf(value, 0.0, 1.0)
	return out
