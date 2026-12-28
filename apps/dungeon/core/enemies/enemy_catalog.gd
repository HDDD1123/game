extends RefCounted
## DSH3 敌人正式数据目录：普通怪物/首领/召唤物、属性成长、怪物池与确定性阵容生成。
## 所有对外输出均为可 JSON 序列化的 Dictionary；无 UI、无时钟依赖。

const Contracts = preload("res://core/contracts/contracts.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

const ENEMIES_PATH := "res://data/enemies/enemies.json"
const BOSSES_PATH := "res://data/enemies/bosses.json"
const GROWTH_PATH := "res://data/enemies/growth.json"
const POOLS_PATH := "res://data/enemies/pools.json"
const KNOWN_EFFECT_TYPES := ["damage", "heal", "apply_status", "shield", "summon", "revive"]
const KNOWN_TARGET_PREFERENCES := ["nearest", "lowest_hp", "lowest_hp_ratio", "highest_hp", "highest_attack", "enemy_lowest_hp", "enemy_highest_attack", "random_enemy"]

static var _cache: Dictionary = {}

static func reload() -> void:
	_cache.clear()

static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

static func _ensure_loaded() -> void:
	if not _cache.is_empty():
		return
	var normal_raw := _read_json(ENEMIES_PATH)
	var boss_raw := _read_json(BOSSES_PATH)
	var by_id: Dictionary = {}
	var order: Array = []
	var normal_ids: Array = []
	var boss_ids: Array = []
	var summon_ids: Array = []
	for source in [normal_raw, boss_raw]:
		for d in source.get("enemies", []):
			if not d is Dictionary or not d.get("enemy_id") is String:
				continue
			var eid := str(d["enemy_id"])
			by_id[eid] = d
			order.append(eid)
			match str(d.get("rank", "")):
				"normal": normal_ids.append(eid)
				"boss": boss_ids.append(eid)
				"summon": summon_ids.append(eid)
	_cache = {
		"by_id": by_id, "order": order, "normal_ids": normal_ids, "boss_ids": boss_ids, "summon_ids": summon_ids,
		"growth": _read_json(GROWTH_PATH), "pools_raw": _read_json(POOLS_PATH)
	}

static func all_ids() -> Array:
	_ensure_loaded()
	return (_cache["order"] as Array).duplicate()

static func normal_ids() -> Array:
	_ensure_loaded()
	return (_cache["normal_ids"] as Array).duplicate()

static func boss_ids() -> Array:
	_ensure_loaded()
	return (_cache["boss_ids"] as Array).duplicate()

static func summon_ids() -> Array:
	_ensure_loaded()
	return (_cache["summon_ids"] as Array).duplicate()

static func get_enemy(enemy_id: String) -> Dictionary:
	_ensure_loaded()
	var d: Variant = (_cache["by_id"] as Dictionary).get(enemy_id, null)
	return (d as Dictionary).duplicate(true) if d is Dictionary else {}

static func has_enemy(enemy_id: String) -> bool:
	_ensure_loaded()
	return (_cache["by_id"] as Dictionary).has(enemy_id)

static func all_enemies() -> Array:
	_ensure_loaded()
	var out: Array = []
	for eid in _cache["order"]:
		out.append((_cache["by_id"][eid] as Dictionary).duplicate(true))
	return out

static func growth_config() -> Dictionary:
	_ensure_loaded()
	return (_cache["growth"] as Dictionary).duplicate(true)

static func pools() -> Dictionary:
	_ensure_loaded()
	return ((_cache["pools_raw"] as Dictionary).get("pools", {}) as Dictionary).duplicate(true)

static func _round_half_up(value: float) -> int:
	return int(floor(value + 0.5))

## 深度成长：depth=1 为基准；深度系数封顶，普通怪物可再用精英倍率。只缩放数值型可成长属性。
static func scale_stats(base_stats: Dictionary, depth: int = 1, elite: bool = false, rank: String = "normal") -> Dictionary:
	var growth := growth_config()
	var out: Dictionary = base_stats.duplicate(true)
	if growth.is_empty():
		return out
	var base_depth := int(growth.get("depth_base", 1))
	var steps := maxi(0, depth - base_depth)
	var maximum := float(growth.get("max_growth_multiplier", 25.0))
	var rates_all: Dictionary = growth.get("per_depth_rates", {})
	var rate_key := rank
	if elite and rank == "normal":
		rate_key = "elite"
	if not rates_all.has(rate_key):
		rate_key = "normal"
	var rates: Dictionary = rates_all.get(rate_key, {})
	var elite_bonus: Dictionary = growth.get("elite_bonus_multiplier", {})
	for stat_variant in growth.get("scalable_stats", []):
		var stat := str(stat_variant)
		if not out.has(stat):
			continue
		var base_value := float(out[stat])
		var rate := float(rates.get(stat, 0.0))
		var factor := minf(maximum, 1.0 + rate * float(steps))
		var scaled := base_value * factor
		if elite and rank == "normal":
			scaled *= float(elite_bonus.get(stat, 1.0))
		out[stat] = _round_half_up(scaled)
	return out

## 普通/首领敌人 → 可直接放进 DSH4 enemy_units 的条目（带完整行为数据供 DSH1 使用）。
## 只接受基础敌人 ID；黑暗悖论体请调用 build_paradox_entity。
static func to_battle_unit(enemy_id: String, count: int = 1, options: Dictionary = {}) -> Dictionary:
	var d := get_enemy(enemy_id)
	if d.is_empty():
		return {}
	var rank := str(d.get("rank", "normal"))
	var elite := bool(options.get("elite", false)) and rank == "normal"
	var depth := maxi(1, int(options.get("depth", 1)))
	var stats := scale_stats(d.get("stats", {}), depth, elite, rank)
	var entry := {
		"unit_id": enemy_id, "base_enemy_id": enemy_id, "name": str(d.get("name", enemy_id)),
		"count": maxi(0, int(count)), "rank": "elite" if elite else rank, "base_rank": rank,
		"role": str(d.get("role", "")), "role_label": str(d.get("role_label", "")),
		"description": str(d.get("description", "")), "tags": (d.get("tags", []) as Array).duplicate(),
		"attack_type": str(d.get("attack_type", "physical")), "stats": stats,
		"behavior": (d.get("behavior", {}) as Dictionary).duplicate(true),
		"skills": (d.get("skills", []) as Array).duplicate(true),
		"passives": (d.get("passives", []) as Array).duplicate(true),
		"phases": (d.get("phases", []) as Array).duplicate(true),
		"paradox_ids": [], "fragment_ids": [], "paradox_entity": false,
		"depth": depth, "module": "DSH3", "schema_version": 1
	}
	return entry

## 普通怪物 + 悖论 buff = 黑暗悖论体。单位 ID 采用 <基础敌人ID>__<悖论ID...>（按字典序），可稳定映射碎片。
static func build_paradox_entity(base_enemy_id: String, paradox_ids: Array, options: Dictionary = {}) -> Dictionary:
	var errors: Array = []
	var d := get_enemy(base_enemy_id)
	if d.is_empty():
		return {"ok": false, "errors": ["未知基础敌人：" + base_enemy_id], "unit": {}}
	var rank := str(d.get("rank", "normal"))
	var check := ParadoxCatalog.validate_attachment(rank, paradox_ids)
	if not check.ok:
		errors.append_array(check.errors)
	if errors.size() > 0:
		return {"ok": false, "errors": errors, "unit": {}}
	var sorted_ids: Array = []
	for pid in paradox_ids:
		sorted_ids.append(str(pid))
	sorted_ids.sort()
	var count := int(options.get("count", 1))
	var unit := to_battle_unit(base_enemy_id, count, options)
	var composite := base_enemy_id
	var paradox_names: Array = []
	var fragment_ids: Array = []
	for pid in sorted_ids:
		composite += "__" + str(pid)
		var p := ParadoxCatalog.get_paradox(str(pid))
		paradox_names.append(str(p.get("name", pid)))
		fragment_ids.append(str(p.get("fragment_id", "")))
	unit["unit_id"] = composite
	unit["paradox_entity"] = true
	unit["paradox_ids"] = sorted_ids
	unit["paradox_names"] = paradox_names
	unit["fragment_ids"] = fragment_ids
	unit["fragment_id"] = str(fragment_ids[0]) if fragment_ids.size() == 1 else ""
	if not paradox_names.is_empty():
		unit["name"] = str(d.get("name", base_enemy_id)) + "·" + "／".join(paradox_names)
	return {"ok": true, "errors": [], "unit": unit}

## 解析普通 ID 或悖论复合 ID。返回 {valid, base_enemy_id, paradox_ids}。
static func parse_entity_unit_id(unit_id: String) -> Dictionary:
	var parts := unit_id.split("__")
	var base := parts[0] if parts.size() > 0 else ""
	if not has_enemy(base):
		return {"valid": false, "base_enemy_id": "", "paradox_ids": []}
	var pids: Array = []
	for i in range(1, parts.size()):
		pids.append(parts[i])
	return {"valid": true, "base_enemy_id": base, "paradox_ids": pids}

## DSH6 碎片映射：普通怪物/首领无悖论时返回 []；悖论体返回对应碎片（双悖论首领返回两个）。
static func fragment_ids_for_unit(unit_id: String) -> Array:
	var parsed := parse_entity_unit_id(unit_id)
	if not parsed.valid:
		return []
	var out: Array = []
	for pid in parsed.paradox_ids:
		var p := ParadoxCatalog.get_paradox(str(pid))
		if not p.is_empty():
			out.append(str(p.get("fragment_id", "")))
	return out

static func fragment_id_for_enemy(unit_id: String) -> String:
	var ids := fragment_ids_for_unit(unit_id)
	return str(ids[0]) if ids.size() == 1 else ""

static func _validate_status_and_modifiers(status: Dictionary, prefix: String, errors: Array) -> void:
	var st := Contracts.validate_status_effect(status)
	if not st.ok:
		for e in st.errors:
			errors.append(prefix + ": " + str(e))
	if status.get("duration") is float and int(status.get("duration", 0)) < 1:
		errors.append(prefix + ": duration 必须 >= 1（非永久状态）")
	for m in status.get("modifiers", []):
		var mv := Contracts.validate_modifier(m)
		if not mv.ok:
			for e in mv.errors:
				errors.append(prefix + ".modifiers: " + str(e))

static func _validate_effects(effects: Array, prefix: String, errors: Array) -> void:
	if effects.is_empty():
		errors.append(prefix + " 至少需要 1 个 effect")
	for i in range(effects.size()):
		var eff: Variant = effects[i]
		if not eff is Dictionary:
			errors.append("%s[%d] 必须是 Dictionary" % [prefix, i])
			continue
		var t := str(eff.get("type", ""))
		if not KNOWN_EFFECT_TYPES.has(t):
			errors.append("%s[%d] 未知效果类型 %s" % [prefix, i, t])
			continue
		if t == "damage":
			if not (eff.get("ratio") is float or eff.get("ratio") is int) or float(eff.get("ratio", 0.0)) < 0.0:
				errors.append("%s[%d] damage.ratio 必须为非负数字" % [prefix, i])
			if not ["physical", "magic"].has(str(eff.get("damage_type", ""))):
				errors.append("%s[%d] damage.damage_type 必须是 physical/magic" % [prefix, i])
		elif t == "apply_status":
			if not eff.get("status") is Dictionary:
				errors.append("%s[%d] apply_status 缺少 status" % [prefix, i])
			else:
				_validate_status_and_modifiers(eff["status"], "%s[%d].status" % [prefix, i], errors)
		elif t == "summon":
			if not eff.get("enemy_id") is String or not has_enemy(str(eff.get("enemy_id", ""))):
				errors.append("%s[%d] summon 引用不存在的敌人" % [prefix, i])
			for key in ["max_active", "max_total", "count"]:
				if not Contracts.is_whole(eff.get(key)) or int(eff.get(key, 0)) < 1:
					errors.append("%s[%d] summon.%s 必须 >= 1" % [prefix, i, key])
			if int(eff.get("max_total", 0)) < int(eff.get("max_active", 0)):
				errors.append("%s[%d] summon.max_total 不能小于 max_active" % [prefix, i])
		elif t == "revive":
			if not Contracts.is_whole(eff.get("max_revives")) or int(eff.get("max_revives", 0)) < 1:
				errors.append("%s[%d] revive.max_revives 必须 >= 1" % [prefix, i])
			var ratio := float(eff.get("hp_ratio", 0.0))
			if ratio <= 0.0 or ratio > 1.0:
				errors.append("%s[%d] revive.hp_ratio 必须在 (0,1]" % [prefix, i])
		elif t == "shield":
			if float(eff.get("ratio", 0.0)) < 0.0:
				errors.append("%s[%d] shield.ratio 不能为负" % [prefix, i])

static func validate_enemy_definition(d: Dictionary) -> Dictionary:
	var errors: Array = []
	var eid := str(d.get("enemy_id", ""))
	if not Contracts.is_stable_id(eid):
		errors.append("enemy_id 必须是稳定ID")
	if not eid.begins_with("enemy_"):
		errors.append("敌人稳定ID必须以 enemy_ 开头")
	var rank := str(d.get("rank", ""))
	if not ["normal", "boss", "summon"].has(rank):
		errors.append("rank 必须是 normal/boss/summon")
	if rank == "boss" and not eid.begins_with("enemy_boss_"):
		errors.append("首领ID必须以 enemy_boss_ 开头")
	if rank != "boss" and eid.begins_with("enemy_boss_"):
		errors.append("非首领不能使用 enemy_boss_ 前缀")
	for key in ["name", "role", "role_label", "description"]:
		if not d.get(key) is String or str(d.get(key, "")).is_empty():
			errors.append(key + " 必须是非空 String")
	if not d.get("tags") is Array or (d.get("tags", []) as Array).is_empty():
		errors.append("tags 必须是非空 Array")
	if not ["physical", "magic"].has(str(d.get("attack_type", ""))):
		errors.append("attack_type 必须是 physical/magic")
	var stats: Dictionary = d.get("stats", {}) if d.get("stats") is Dictionary else {}
	for key in ["hp", "attack", "defense", "magic_resist", "speed", "attack_range", "attack_speed"]:
		if not stats.has(key) or not (stats.get(key) is int or stats.get(key) is float) or float(stats.get(key, -1)) < 0.0:
			errors.append("stats.%s 必须是非负数字" % key)
	if float(stats.get("hp", 0)) < 1.0 or float(stats.get("attack_speed", 0)) <= 0.0:
		errors.append("stats.hp 必须 >=1 且 attack_speed 必须 >0")
	var behavior: Dictionary = d.get("behavior", {}) if d.get("behavior") is Dictionary else {}
	if not KNOWN_TARGET_PREFERENCES.has(str(behavior.get("target_preference", ""))):
		errors.append("behavior.target_preference 不受支持")
	var skill_ids := {}
	if not d.get("skills") is Array:
		errors.append("skills 必须是 Array")
	for sk in d.get("skills", []):
		if not sk is Dictionary:
			errors.append("skill 必须是 Dictionary")
			continue
		var check_skill := Contracts.validate_skill(sk)
		if not check_skill.ok:
			for e in check_skill.errors:
				errors.append("skill: " + str(e))
		var sid := str(sk.get("skill_id", ""))
		if skill_ids.has(sid):
			errors.append("同一敌人的 skill_id 重复：" + sid)
		skill_ids[sid] = true
		if not sk.get("effects") is Array:
			errors.append("skill %s: effects 必须是 Array" % sid)
		else:
			_validate_effects(sk["effects"], "skill " + sid, errors)
	if not d.get("passives") is Array:
		errors.append("passives 必须是 Array")
	for passive in d.get("passives", []):
		if not passive is Dictionary:
			errors.append("passive 必须是 Dictionary")
			continue
		if not Contracts.is_stable_id(passive.get("passive_id")):
			errors.append("passive_id 必须是稳定ID")
		if str(passive.get("trigger", "")) != "on_fatal":
			errors.append("仅支持 on_fatal 被动：" + str(passive.get("passive_id", "")))
		if passive.get("effects") is Array:
			_validate_effects(passive["effects"], "passive " + str(passive.get("passive_id", "")), errors)
		else:
			errors.append("passive.effects 必须是 Array")
	if not d.get("phases") is Array:
		errors.append("phases 必须是 Array")
	var phase_list: Array = d.get("phases", []) if d.get("phases") is Array else []
	if rank != "boss" and not phase_list.is_empty():
		errors.append("只有首领可以定义阶段")
	if rank == "boss":
		if phase_list.is_empty():
			errors.append("首领必须定义阶段")
		else:
			var previous_threshold := 1.01
			var phase_ids := {}
			for phase in phase_list:
				if not phase is Dictionary:
					errors.append("phase 必须是 Dictionary")
					continue
				var ph_id := str(phase.get("phase_id", ""))
				if not Contracts.is_stable_id(ph_id) or phase_ids.has(ph_id):
					errors.append("phase_id 非法或重复：" + ph_id)
				phase_ids[ph_id] = true
				var threshold := float(phase.get("enter_at_hp_ratio", -1.0))
				if threshold <= 0.0 or threshold > previous_threshold or threshold > 1.0:
					errors.append("phase %s 的 enter_at_hp_ratio 必须严格递减且在 (0,1]" % ph_id)
				previous_threshold = threshold
				for sid_ref in phase.get("skill_ids", []):
					if not skill_ids.has(str(sid_ref)):
						errors.append("phase %s 引用不存在的 skill_id %s" % [ph_id, str(sid_ref)])
				var enter: Array = phase.get("enter_effects", []) if phase.get("enter_effects") is Array else []
				for eff in enter:
					if not eff is Dictionary or not KNOWN_EFFECT_TYPES.has(str(eff.get("type", ""))):
						errors.append("phase %s 含未知 enter_effect" % ph_id)
						continue
					if str(eff.get("type", "")) == "apply_status":
						_validate_status_and_modifiers(eff.get("status", {}), "phase %s enter_effect" % ph_id, errors)
					elif str(eff.get("type", "")) == "summon":
						if not has_enemy(str(eff.get("enemy_id", ""))):
							errors.append("phase %s summon 引用不存在的敌人" % ph_id)
						if int(eff.get("max_total", 0)) < int(eff.get("max_active", 0)):
							errors.append("phase %s summon.max_total 不能小于 max_active" % ph_id)
			if float((phase_list[0] as Dictionary).get("enter_at_hp_ratio", 0.0)) != 1.0:
				errors.append("首领第一阶段 enter_at_hp_ratio 必须为 1.0")
	if bool(d.get("summon_only", false)) and rank != "summon":
		errors.append("summon_only 仅用于 rank=summon")
	if rank == "summon" and not bool(d.get("summon_only", false)):
		errors.append("rank=summon 的数据必须标记 summon_only=true")
	return {"ok": errors.is_empty(), "errors": errors}

static func validate_pool(pool_id: String, pool: Dictionary) -> Dictionary:
	var errors: Array = []
	if not pool.get("entries") is Array or (pool.get("entries", []) as Array).is_empty():
		errors.append("怪物池 %s 没有 entries" % pool_id)
		return {"ok": false, "errors": errors}
	var max_units := int(pool.get("max_units", 0))
	if max_units < 1:
		errors.append("怪物池 %s 的 max_units 必须 >=1" % pool_id)
	for entry in pool["entries"]:
		var eid := str(entry.get("enemy_id", ""))
		var d := get_enemy(eid)
		if d.is_empty():
			errors.append("怪物池 %s 引用未知敌人 %s" % [pool_id, eid])
			continue
		if str(d.get("rank", "")) != "normal":
			errors.append("普通怪物池 %s 不得放入非普通敌人 %s" % [pool_id, eid])
		if int(entry.get("cost", 0)) < 1 or float(entry.get("weight", 0.0)) <= 0.0:
			errors.append("怪物池 %s 的 %s cost 必须 >=1、weight 必须 >0" % [pool_id, eid])
		if int(entry.get("max_count", 0)) < 1:
			errors.append("怪物池 %s 的 %s max_count 必须 >=1" % [pool_id, eid])
		if int(entry.get("min_depth", 1)) > int(entry.get("max_depth", 9999)):
			errors.append("怪物池 %s 的 %s 深度区间倒置" % [pool_id, eid])
	return {"ok": errors.is_empty(), "errors": errors}

static func validate_all() -> Dictionary:
	_ensure_loaded()
	var errors: Array = []
	var seen := {}
	for d in all_enemies():
		var eid := str(d.get("enemy_id", ""))
		if seen.has(eid):
			errors.append("enemy_id 重复：" + eid)
		seen[eid] = true
		var result := validate_enemy_definition(d)
		if not result.ok:
			for e in result.errors:
				errors.append("%s: %s" % [eid, str(e)])
	# 第二遍交叉检查召唤引用（所有敌人均已加载）。
	for d in all_enemies():
		for sk in d.get("skills", []):
			for eff in sk.get("effects", []):
				if str(eff.get("type", "")) == "summon" and not has_enemy(str(eff.get("enemy_id", ""))):
					errors.append("%s/%s 引用了不存在的召唤物" % [str(d.get("enemy_id", "")), str(sk.get("skill_id", ""))])
		var phases_list: Array = d.get("phases", [])
		for phase in phases_list:
			for eff in phase.get("enter_effects", []):
				if str(eff.get("type", "")) == "summon" and not has_enemy(str(eff.get("enemy_id", ""))):
					errors.append("%s/%s 引用了不存在的召唤物" % [str(d.get("enemy_id", "")), str(phase.get("phase_id", ""))])
	if normal_ids().size() != 12:
		errors.append("普通怪物必须恰为 12 种，当前 %d" % normal_ids().size())
	if boss_ids().size() < 3:
		errors.append("副本首领至少 3 个，当前 %d" % boss_ids().size())
	if growth_config().is_empty():
		errors.append("缺少成长配置 growth.json")
	_ensure_loaded()
	for pool_id in ((_cache["pools_raw"] as Dictionary).get("pools", {}) as Dictionary).keys():
		var check_pool := validate_pool(str(pool_id), pools()[pool_id])
		if not check_pool.ok:
			errors.append_array(check_pool.errors)
	var paradox_check := ParadoxCatalog.validate_all()
	if not paradox_check.ok:
		errors.append_array(paradox_check.errors)
	return {
		"ok": errors.is_empty(), "errors": errors, "normal_count": normal_ids().size(), "boss_count": boss_ids().size(),
		"summon_count": summon_ids().size(), "paradox_count": ParadoxCatalog.all_ids().size(),
		"pool_count": pools().size(), "proposed_item_count": ParadoxCatalog.proposed_items().size()
	}

## 确定性加权阵容生成。预算、深度、随机种子与排除列表均为显式输入；不会读取全局 RNG 或系统时钟。
static func generate_lineup(pool_id: String, budget: int, depth: int = 1, rng_seed: int = 1, options: Dictionary = {}) -> Dictionary:
	var all_pools := pools()
	if not all_pools.has(pool_id):
		return {"ok": false, "errors": ["未知怪物池：" + pool_id], "pool_id": pool_id}
	var pool: Dictionary = all_pools[pool_id]
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var total_budget := maxi(0, budget)
	var use_depth := maxi(1, depth)
	var max_units := maxi(0, int(options.get("max_units", int(pool.get("max_units", 6)))))
	var excluded: Array = options.get("excluded_ids", [])
	var eligible: Array = []
	for raw_entry in pool.get("entries", []):
		var entry: Dictionary = (raw_entry as Dictionary).duplicate(true)
		var eid := str(entry.get("enemy_id", ""))
		var d := get_enemy(eid)
		if d.is_empty() or str(d.get("rank", "")) != "normal" or excluded.has(eid):
			continue
		if use_depth < int(entry.get("min_depth", 1)) or use_depth > int(entry.get("max_depth", 9999)):
			continue
		eligible.append(entry)
	var counts: Dictionary = {}
	var order: Array = []
	var selected: Array = []
	var spent := 0
	var total := 0
	for entry in eligible:
		var eid := str(entry["enemy_id"])
		counts[eid] = 0
	# 可选的保底数量；预算不足时不为凑保底而超支。
	for entry in eligible:
		var eid := str(entry["enemy_id"])
		var cost := int(entry.get("cost", 1))
		var required := mini(int(entry.get("min_count", 0)), int(entry.get("max_count", 1)))
		while int(counts[eid]) < required and total < max_units and spent + cost <= total_budget:
			counts[eid] = int(counts[eid]) + 1
			if not order.has(eid):
				order.append(eid)
			selected.append(eid)
			spent += cost
			total += 1
	while total < max_units:
		var candidates: Array = []
		var weight_sum := 0.0
		for entry in eligible:
			var eid := str(entry["enemy_id"])
			var cost := int(entry.get("cost", 1))
			if int(counts[eid]) >= int(entry.get("max_count", 1)):
				continue
			if spent + cost > total_budget:
				continue
			candidates.append(entry)
			weight_sum += float(entry.get("weight", 1.0))
		if candidates.is_empty() or weight_sum <= 0.0:
			break
		var roll := rng.randf() * weight_sum
		var chosen: Dictionary = candidates[candidates.size() - 1]
		var acc := 0.0
		for entry in candidates:
			acc += float(entry.get("weight", 1.0))
			if roll < acc:
				chosen = entry
				break
		var chosen_id := str(chosen["enemy_id"])
		counts[chosen_id] = int(counts[chosen_id]) + 1
		if not order.has(chosen_id):
			order.append(chosen_id)
		selected.append(chosen_id)
		spent += int(chosen.get("cost", 1))
		total += 1
	var enemy_units: Array = []
	for eid in order:
		var n := int(counts[eid])
		if n > 0:
			enemy_units.append(to_battle_unit(str(eid), n, {"depth": use_depth}))
	return {
		"ok": true, "errors": [], "pool_id": pool_id, "depth": use_depth, "seed": rng_seed,
		"budget": total_budget, "spent": spent, "remaining": total_budget - spent,
		"total_units": total, "selected_ids": selected, "counts": counts, "enemy_units": enemy_units
	}
