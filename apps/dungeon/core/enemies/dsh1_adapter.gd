extends RefCounted
## DSH3 → DSH1 战斗内核（b042046 接口包）数据适配器。
## 把 DSH3 的丰富敌人定义转换成 DSH1 CombatEngine.setup 实际识别的 skills/effects/stats 结构。
## 说明：DSH1 原生仅实现物理/魔法伤害、治疗、固定护盾、DoT、眩晕、召唤、整队复活、状态加减；
## 更完整的 8 条悖论及有界首领/召唤规则由 dsh1_bridge.gd 在真实 DSH1 引擎上注册扩展钩子执行。
## 本文件属于 DSH3 归属目录，不修改 core/combat/。

const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")
const ParadoxEngine = preload("res://core/enemies/paradox_engine.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

const DSH1_VERSION := "b042046"
const PERMANENT_MS := 120000000
const TARGETING := {
	"self": "self", "all_enemies": "all_enemies", "all_allies": "all_allies",
	"enemy_lowest_hp": "enemy_lowest_hp", "lowest_hp": "enemy_lowest_hp",
	"enemy_highest_attack": "enemy_highest_threat", "enemy_highest_threat": "enemy_highest_threat",
	"highest_attack": "enemy_highest_threat",
	"ally_lowest_hp": "lowest_hp_ally", "lowest_hp_ally": "lowest_hp_ally",
	"nearest": "enemy_nearest", "enemy_nearest": "enemy_nearest", "random_enemy": "random_enemy"
}

static func map_targeting(value: String) -> String:
	return str(TARGETING.get(value, "enemy_nearest"))

## 敌人悖论 → DSH1 内置可识别的 ModifierData。仅 Zeno/Schrodinger/Observer 有原生内置实现。
static func native_modifiers_for(paradox_ids: Array) -> Array:
	var out: Array = []
	for pid_variant in paradox_ids:
		var pid := str(pid_variant)
		match pid:
			"paradox_zeno":
				out.append({"modifier_id": "mod_enemy_zeno_cap", "source": "enemy_paradox:paradox_zeno", "scope": "this_battle", "stat": "damage_cap_ratio", "op": "add", "value": 0.5, "description": "芝诺：单次最终物理/魔法伤害至多当前生命一半"})
				out.append({"modifier_id": "mod_enemy_zeno_min", "source": "enemy_paradox:paradox_zeno", "scope": "this_battle", "stat": "damage_cap_min", "op": "add", "value": 8, "description": "芝诺：伤害上限最低值 8，只托底上限"})
			"paradox_schrodinger":
				out.append({"modifier_id": "mod_enemy_schrodinger", "source": "enemy_paradox:paradox_schrodinger", "scope": "this_battle", "stat": "schrodinger", "op": "add", "value": 1, "description": "薛定谔：受/造成伤害随机 1 或双倍（DSH1 内置随机流）"})
			"paradox_observer":
				out.append({"modifier_id": "mod_enemy_observer_step", "source": "enemy_paradox:paradox_observer", "scope": "this_battle", "stat": "observer_reduction", "op": "add", "value": 0.1, "description": "观察者：每个真实锁定者减伤 10%"})
				out.append({"modifier_id": "mod_enemy_observer_max", "source": "enemy_paradox:paradox_observer", "scope": "this_battle", "stat": "observer_reduction_max", "op": "add", "value": 0.4, "description": "观察者：减伤上限 40%"})
	return out

static func _numeric_stats(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in ["hp", "attack", "defense", "magic_resist", "magic_attack", "speed", "attack_range", "attack_speed", "crit_chance", "dodge_chance", "crit_mult"]:
		if raw.has(key):
			out[key] = float(raw[key])
	if not out.has("hp"):
		out["hp"] = float(raw.get("max_hp", 1.0))
	if not out.has("magic_attack"):
		out["magic_attack"] = float(raw.get("attack", 0.0))
	return out

static func _mods_to_dsh1_additive(modifiers: Array, stats: Dictionary) -> Dictionary:
	var mods: Dictionary = {}
	for m in modifiers:
		if not m is Dictionary:
			continue
		var stat := str(m.get("stat", ""))
		if not ["attack", "defense", "magic_attack", "magic_resist", "speed", "crit_chance", "dodge_chance"].has(stat):
			continue
		var base := float(stats.get(stat, stats.get("attack", 0.0) if stat == "magic_attack" else 0.0))
		var value := float(m.get("value", 0.0))
		var op := str(m.get("op", "add"))
		var delta := 0.0
		if op == "mul":
			delta = base * (value - 1.0)
		elif op == "set":
			delta = value - base
		else:
			delta = value
		mods[stat] = float(mods.get(stat, 0.0)) + delta
	return mods

static func _convert_effect(eff: Dictionary, unit: Dictionary, stats: Dictionary, skill_id: String) -> Array:
	var t := str(eff.get("type", ""))
	match t:
		"damage":
			var magic := str(eff.get("damage_type", "physical")) == "magic"
			return [{
				"type": "damage", "magic": magic, "ratio": float(eff.get("ratio", 0.0)),
				"amount": float(eff.get("flat", 0.0)), "ignore_defense": float(eff.get("ignore_defense", 0.0)),
				"_dsh3_tags": (eff.get("tags", []) as Array).duplicate()
			}]
		"heal":
			var scaling := str(eff.get("scaling_stat", "attack"))
			if scaling == "max_hp" or scaling == "hp":
				return [{"type": "heal", "amount": float(eff.get("flat", 0.0)), "ratio": float(eff.get("ratio", 0.0))}]
			# DSH1 原生 heal = amount + ratio × 目标最大生命；DSH3 治疗按施法者攻击缩放，适配时冻结为施法时面板值。
			var base_atk := float(stats.get("attack", 0.0))
			return [{"type": "heal", "amount": float(eff.get("ratio", 0.0)) * base_atk + float(eff.get("flat", 0.0)), "ratio": 0.0}]
		"shield":
			var scaling2 := str(eff.get("scaling_stat", "max_hp"))
			var base := float(stats.get("hp", 0.0)) if (scaling2 == "max_hp" or scaling2 == "hp") else float(stats.get("attack", 0.0))
			# 原生盾只支持固定 amount；按施法者面板最大生命换算。跨目标按目标最大生命计算的盾卫属于已知近似。
			var amount := float(eff.get("ratio", 0.0)) * base + float(eff.get("flat", 0.0))
			return [{"type": "shield", "amount": amount, "duration_ms": PERMANENT_MS}]
		"apply_status":
			var st: Dictionary = eff.get("status", {})
			var kind := str(st.get("kind", "debuff"))
			var duration_ms := PERMANENT_MS if bool(st.get("permanent", false)) else maxi(100, int(st.get("duration", 1)) * 1000)
			if kind == "dot":
				var tick: Dictionary = st.get("tick_damage", {})
				return [{"type": "dot", "damage": float(tick.get("flat", 0.0)), "duration_ms": duration_ms, "interval_ms": 1000, "magic": str(tick.get("damage_type", "magic")) == "magic", "_dsh3_status_id": str(st.get("effect_id", ""))}]
			if kind == "control":
				# DSH1 b042046 只实现 stun；根须/恐惧在适配层统一表达为使其跳过行动的眩晕。
				return [{"type": "control", "control": "stun", "duration_ms": duration_ms, "_dsh3_status_id": str(st.get("effect_id", ""))}]
			if kind == "buff" or kind == "debuff":
				return [{"type": "status", "id": str(st.get("effect_id", "status_" + skill_id)), "kind": kind, "duration_ms": duration_ms, "mods": _mods_to_dsh1_additive(st.get("modifiers", []), stats), "max_stacks": int(st.get("max_stacks", 1))}]
			return []
		"summon":
			var sid := str(eff.get("enemy_id", ""))
			var template := EnemyCatalog.to_battle_unit(sid, 1, {"depth": int(unit.get("depth", 1))})
			if template.is_empty():
				return []
			var converted_template := convert_rich_unit(template, {"include_native_modifiers": false})
			# 原生召唤仅识别 count/template.stats/template.skills/template.unit_id；max_active/max_total 由 bridge 扩展维护。
			return [{"type": "summon", "count": int(eff.get("count", 1)), "template": {"unit_id": sid, "stats": converted_template["stats"], "skills": converted_template["skills"]}, "_dsh3_summon": eff.duplicate(true)}]
	return []

static func convert_skills(unit: Dictionary, stats: Dictionary, options: Dictionary = {}) -> Array:
	var out: Array = []
	var allowed: Array = []
	var phases: Array = unit.get("phases", [])
	if not phases.is_empty() and not bool(options.get("all_phases", false)):
		allowed = (phases[0] as Dictionary).get("skill_ids", [])
	for sk in unit.get("skills", []):
		if not sk is Dictionary:
			continue
		var sid := str(sk.get("skill_id", ""))
		if not allowed.is_empty() and not allowed.has(sid):
			continue
		var converted := {
			"skill_id": sid, "name": str(sk.get("name", sid)), "cooldown_ms": maxi(0, int(sk.get("cooldown", 0)) * 1000),
			"targeting": map_targeting(str(sk.get("targeting", "enemy_nearest"))), "effects": [], "description": str(sk.get("description", ""))
		}
		for eff in sk.get("effects", []):
			if eff is Dictionary:
				converted["effects"].append_array(_convert_effect(eff, unit, stats, sid))
		out.append(converted)
	return out

## 把 EnemyCatalog.to_battle_unit / build_paradox_entity().unit 转为 DSH1 可直接 setup 的单位。
static func convert_rich_unit(unit: Dictionary, options: Dictionary = {}) -> Dictionary:
	var stats := _numeric_stats(unit.get("stats", {}))
	var paradox_ids: Array = (unit.get("paradox_ids", []) as Array).duplicate()
	var include_native := bool(options.get("include_native_modifiers", true))
	var converted := {
		"unit_id": str(unit.get("unit_id", "")),
		"count": maxi(1, int(unit.get("count", 1))),
		"stats": stats,
		"skills": convert_skills(unit, stats, options),
		"modifiers": native_modifiers_for(paradox_ids) if include_native else [],
		"name": str(unit.get("name", unit.get("unit_id", ""))), "role": str(unit.get("role", "")),
		"tags": (unit.get("tags", []) as Array).duplicate(), "attack_type": str(unit.get("attack_type", "physical")),
		"_dsh3_meta": {"base_enemy_id": str(unit.get("base_enemy_id", unit.get("unit_id", ""))), "paradox_ids": paradox_ids, "depth": int(unit.get("depth", 1)), "rank": str(unit.get("base_rank", unit.get("rank", "normal"))), "passives": (unit.get("passives", []) as Array).duplicate(true), "phases": (unit.get("phases", []) as Array).duplicate(true)}
	}
	return converted

static func to_dsh1_unit(enemy_id: String, count: int = 1, options: Dictionary = {}) -> Dictionary:
	var pids: Array = options.get("paradox_ids", []) if options.get("paradox_ids") is Array else []
	var built: Dictionary
	if pids.is_empty():
		built = EnemyCatalog.to_battle_unit(enemy_id, count, options)
	else:
		var made := EnemyCatalog.build_paradox_entity(enemy_id, pids, options)
		built = made.unit if bool(made.ok) else {}
	if built.is_empty():
		return {}
	built["count"] = count
	return convert_rich_unit(built, options)

## 把一个含 DSH3 丰富 enemy_units 的请求转换为 DSH1 原生请求；其他成员字段保持不动。
static func convert_request(request: Dictionary, options: Dictionary = {}) -> Dictionary:
	var out: Dictionary = request.duplicate(true)
	var enemies: Array = []
	for entry in out.get("enemy_units", []):
		if entry is Dictionary and str(entry.get("module", "")) == "DSH3":
			enemies.append(convert_rich_unit(entry, options))
		else:
			enemies.append(entry)
	out["enemy_units"] = enemies
	return out
