extends RefCounted
## DSH3 敌人/首领/黑暗悖论的独立无界面参考运行时。
## REFERENCE_ONLY=true：它不是 DSH1 的正式自走棋内核（不处理寻路、棋盘距离、正式伤害公式等），
## 而是把 DSH3 数据中的每个 DSH3 机制真实执行一遍的确定性模拟宿主，用于第一阶段独立验收与给 DSH1 对照。
## 纯规则函数在 paradox_engine.gd；本文件负责状态、事件日志、上限与触发时机。

const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")
const ParadoxEngine = preload("res://core/enemies/paradox_engine.gd")

const REFERENCE_ONLY := true
const BASIC_SKILL_ID := "basic_attack"

var battle_seed: int = 1
var turn_round: int = 0
var seq: int = 0
var actors: Dictionary = {}
var actor_order: Array = []
var events: Array = []
var finished: bool = false
var timed_out: bool = false
var result: String = ""

var _enemy_seq: int = 0
var _ally_seq: int = 0
var _summon_seq: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _paradox_rngs: Dictionary = {}
var _battle_started: bool = false

func _init(p_battle_seed: int = 1) -> void:
	battle_seed = p_battle_seed
	_rng.seed = _stable_seed("battle|" + str(battle_seed))

static func _stable_seed(text: String) -> int:
	var h: int = 5381
	for b in text.to_utf8_buffer():
		h = ((h * 33) ^ int(b)) & 0x7fffffff
	return h

func _emit(event_type: String, fields: Dictionary = {}) -> Dictionary:
	seq += 1
	var ev: Dictionary = {"seq": seq, "round": turn_round, "type": event_type}
	for key in fields:
		ev[key] = fields[key]
	events.append(ev)
	return ev

func _actor_from_unit(unit: Dictionary, team: String, actor_id: String, is_summon: bool = false) -> Dictionary:
	var stats: Dictionary = (unit.get("stats", {}) as Dictionary).duplicate(true)
	var base: Dictionary = {}
	for key in ["hp", "attack", "defense", "magic_resist", "speed", "attack_range", "attack_speed"]:
		base[key] = float(stats.get(key, 0.0))
	var skills_by_id: Dictionary = {}
	for sk in unit.get("skills", []):
		if sk is Dictionary:
			skills_by_id[str(sk.get("skill_id", ""))] = (sk as Dictionary).duplicate(true)
	var phases: Array = (unit.get("phases", []) as Array).duplicate(true)
	var rules: Dictionary = {}
	if not phases.is_empty():
		rules = ((phases[0] as Dictionary).get("rules", {}) as Dictionary).duplicate(true)
	return {
		"id": actor_id, "team": team, "unit_id": str(unit.get("unit_id", "")),
		"name": str(unit.get("name", actor_id)), "rank": str(unit.get("base_rank", unit.get("rank", "normal"))),
		"role": str(unit.get("role", "")), "tags": (unit.get("tags", []) as Array).duplicate(),
		"attack_type": str(unit.get("attack_type", "physical")),
		"depth": int(unit.get("depth", 1)),
		"base_stats": base, "max_hp": int(round(float(base["hp"]))),
		"hp": int(round(float(base["hp"]))), "shield": 0, "alive": true,
		"skills": (unit.get("skills", []) as Array).duplicate(true), "skills_by_id": skills_by_id,
		"passives": (unit.get("passives", []) as Array).duplicate(true), "phases": phases,
		"phase_index": 0, "behavior": (unit.get("behavior", {}) as Dictionary).duplicate(true),
		"cooldowns": {}, "statuses": [], "revive_uses": {}, "revive_count": 0, "death_emissions": 0,
		"summon_totals": {}, "summoned_by": "", "summon_group": "", "is_summon": is_summon,
		"actions_taken": 0, "locked_by": [],
		"paradox_ids": (unit.get("paradox_ids", []) as Array).duplicate(),
		"boons": [], "active_rules": rules,
		"theseus_bonus": {"attack": 0, "defense": 0}, "theseus_cycles": 0,
		"red_queen_stacks": 0, "sorites_stacks": 0, "survivor_stacks": 0
	}

## 添加普通敌人 / 首领 / 已构造的悖论复合 ID。返回新 actor_id 数组（每个 count 创建一个独立棋子）。
func add_enemy(enemy_id: String, count: int = 1, options: Dictionary = {}) -> Array:
	var base_id := enemy_id
	var pids: Array = []
	if options.get("paradox_ids") is Array:
		pids.append_array(options["paradox_ids"])
	if enemy_id.contains("__"):
		var parsed := EnemyCatalog.parse_entity_unit_id(enemy_id)
		if not parsed.valid:
			return []
		base_id = str(parsed.base_enemy_id)
		for pid in parsed.paradox_ids:
			if not pids.has(pid):
				pids.append(pid)
	if not EnemyCatalog.has_enemy(base_id):
		return []
	var depth := maxi(1, int(options.get("depth", 1)))
	var elite := bool(options.get("elite", false))
	var unit: Dictionary
	if not pids.is_empty():
		var built := EnemyCatalog.build_paradox_entity(base_id, pids, {"count": 1, "depth": depth, "elite": elite})
		if not built.ok:
			return []
		unit = built.unit
	else:
		unit = EnemyCatalog.to_battle_unit(base_id, 1, {"depth": depth, "elite": elite})
	if unit.is_empty():
		return []
	var out: Array = []
	for i in range(maxi(0, count)):
		_enemy_seq += 1
		var aid := "%s#%d" % [str(unit["unit_id"]), _enemy_seq]
		actors[aid] = _actor_from_unit(unit, "enemy", aid, false)
		actor_order.append(aid)
		out.append(aid)
	return out

## 添加友方测试棋子（不是 DSH2 正式小队数据）。可用 stats、skills、boons 或 active_modifiers。
func add_ally(spec: Dictionary = {}) -> String:
	_ally_seq += 1
	var aid := str(spec.get("id", "ally#%d" % _ally_seq))
	if actors.has(aid):
		aid = "ally#%d" % _ally_seq
	var stats_in: Dictionary = spec.get("stats", {}) if spec.get("stats") is Dictionary else {}
	var stats: Dictionary = {}
	for key in ["hp", "attack", "defense", "magic_resist", "speed", "attack_range", "attack_speed"]:
		if stats_in.has(key):
			stats[key] = float(stats_in[key])
		elif spec.has(key):
			stats[key] = float(spec[key])
		else:
			var defaults := {"hp": 120.0, "attack": 10.0, "defense": 0.0, "magic_resist": 0.0, "speed": 5.0, "attack_range": 1.0, "attack_speed": 1.0}
			stats[key] = float(defaults[key])
	var unit := {
		"unit_id": "ally_dummy", "name": str(spec.get("name", "训练棋子")), "rank": "ally", "role": "ally",
		"tags": spec.get("tags", ["ally"]), "attack_type": str(spec.get("attack_type", "physical")),
		"stats": stats, "behavior": spec.get("behavior", {"target_preference": "lowest_hp"}),
		"skills": spec.get("skills", []), "passives": [], "phases": [], "paradox_ids": []
	}
	var actor := _actor_from_unit(unit, "ally", aid, false)
	var boons: Array = []
	if spec.get("boons") is Array:
		for b in spec["boons"]:
			if b is Dictionary and b.has("paradox_id"):
				boons.append((b as Dictionary).duplicate(true))
			elif b is String:
				boons.append({"paradox_id": str(b)})
	if spec.get("active_modifiers") is Array:
		boons.append_array(ParadoxEngine.boons_from_modifiers(spec["active_modifiers"]))
	actor["boons"] = boons
	actors[aid] = actor
	actor_order.append(aid)
	return aid

func _boon(actor: Dictionary, paradox_id: String) -> Dictionary:
	for b in actor.get("boons", []):
		if b is Dictionary and str(b.get("paradox_id", "")) == paradox_id:
			return b
	return {}

func _has_enemy_paradox(actor: Dictionary, paradox_id: String) -> bool:
	return (actor.get("paradox_ids", []) as Array).has(paradox_id)

func _survivor_per_stack(actor: Dictionary) -> float:
	if _has_enemy_paradox(actor, "paradox_survivor_bias"):
		return float(ParadoxCatalog.enemy_rule("paradox_survivor_bias").get("per_stack", 0.08))
	var boon := _boon(actor, "paradox_survivor_bias")
	if not boon.is_empty():
		return float(boon.get("value", 0.08))
	return 0.0

func _red_queen_per_stack(actor: Dictionary) -> float:
	if _has_enemy_paradox(actor, "paradox_red_queen"):
		return float(ParadoxCatalog.enemy_rule("paradox_red_queen").get("per_stack", 0.06))
	var boon := _boon(actor, "paradox_red_queen")
	if not boon.is_empty():
		return float(boon.get("value", 0.06))
	return 0.0

## 计算当前有效属性：基础 + 忒修斯已累计的固定加成，再乘悖论层数加成与状态 ModifierData。
func get_effective_stat(actor_id: String, stat: String) -> float:
	if not actors.has(actor_id):
		return 0.0
	var actor: Dictionary = actors[actor_id]
	if stat == "max_hp":
		return float(actor["max_hp"])
	var base: Dictionary = actor["base_stats"]
	if not base.has(stat):
		return 0.0
	var value := float(base[stat])
	var bonus: Dictionary = actor["theseus_bonus"]
	if bonus.has(stat):
		value += float(bonus[stat])
	var percent := 0.0
	if stat == "attack" or stat == "defense":
		if int(actor["survivor_stacks"]) > 0:
			percent += float(actor["survivor_stacks"]) * _survivor_per_stack(actor)
	if stat == "attack" and int(actor["red_queen_stacks"]) > 0:
		percent += float(actor["red_queen_stacks"]) * _red_queen_per_stack(actor)
	value *= 1.0 + percent
	for status in actor["statuses"]:
		for mod in status.get("modifiers", []):
			if str(mod.get("stat", "")) != stat:
				continue
			var op := str(mod.get("op", "add"))
			var mv := float(mod.get("value", 0.0))
			if op == "mul":
				value *= mv
			elif op == "set":
				value = mv
			else:
				value += mv
	return value

func _team_alive(team: String) -> bool:
	for id in actor_order:
		var a: Dictionary = actors[id]
		if str(a["team"]) == team and bool(a["alive"]):
			return true
	return false

func _living_ids(team_filter: String = "") -> Array:
	var out: Array = []
	for id in actor_order:
		var a: Dictionary = actors[id]
		if bool(a["alive"]) and (team_filter.is_empty() or str(a["team"]) == team_filter):
			out.append(id)
	return out

func _turn_order() -> Array:
	var ids := _living_ids()
	ids.sort_custom(func(a, b):
		var sa := get_effective_stat(str(a), "speed")
		var sb := get_effective_stat(str(b), "speed")
		if sa == sb:
			return str(a) < str(b)
		return sa > sb
	)
	return ids

func _is_negative_status(status: Dictionary, kinds: Array) -> bool:
	return kinds.has(str(status.get("kind", "")))

func _cleanse(actor: Dictionary, kinds: Array, count: int) -> Array:
	var removed: Array = []
	if count <= 0:
		return removed
	var kept: Array = []
	for status in actor["statuses"]:
		if removed.size() < count and _is_negative_status(status, kinds):
			removed.append(str(status.get("effect_id", "")))
			_emit("status_cleansed", {"target": actor["id"], "status_id": str(status.get("effect_id", "")), "name": str(status.get("name", ""))})
		else:
			kept.append(status)
	actor["statuses"] = kept
	return removed

func _apply_status(target_id: String, spec: Dictionary, caster_id: String, source_action: String) -> void:
	if not actors.has(target_id):
		return
	var target: Dictionary = actors[target_id]
	if not bool(target["alive"]) or spec.is_empty():
		return
	var incoming: Dictionary = spec.duplicate(true)
	incoming["stacks"] = maxi(1, int(incoming.get("stacks", 1)))
	incoming["duration"] = maxi(0, int(incoming.get("duration", 0)))
	incoming["max_stacks"] = maxi(int(incoming["stacks"]), int(incoming.get("max_stacks", incoming["stacks"])))
	incoming["source_actor"] = caster_id
	incoming["source_action"] = source_action
	var effect_id := str(incoming.get("effect_id", ""))
	for existing in target["statuses"]:
		if str(existing.get("effect_id", "")) == effect_id:
			var cap := int(existing.get("max_stacks", incoming["max_stacks"]))
			existing["stacks"] = mini(cap, int(existing.get("stacks", 1)) + int(incoming["stacks"]))
			if not bool(existing.get("permanent", false)):
				existing["duration"] = maxi(int(existing.get("duration", 0)), int(incoming["duration"]))
			_emit("status_refresh", {"target": target_id, "caster": caster_id, "status_id": effect_id, "name": str(existing.get("name", "")), "kind": str(existing.get("kind", "")), "stacks": int(existing["stacks"]), "duration": int(existing["duration"]), "source_action": source_action})
			return
	target["statuses"].append(incoming)
	_emit("status_applied", {"target": target_id, "caster": caster_id, "status_id": effect_id, "name": str(incoming.get("name", "")), "kind": str(incoming.get("kind", "")), "stacks": int(incoming["stacks"]), "duration": int(incoming["duration"]), "source_action": source_action})

func _has_control(actor: Dictionary) -> bool:
	for status in actor["statuses"]:
		if str(status.get("kind", "")) == "control" and int(status.get("duration", 0)) > 0 and int(status.get("stacks", 1)) > 0:
			return true
	return false

func _end_turn_statuses(actor: Dictionary) -> void:
	if not bool(actor["alive"]):
		return
	var kept: Array = []
	for status in actor["statuses"]:
		if bool(status.get("permanent", false)):
			kept.append(status)
			continue
		status["duration"] = int(status.get("duration", 0)) - 1
		if int(status["duration"]) <= 0:
			_emit("status_expired", {"target": actor["id"], "status_id": str(status.get("effect_id", "")), "name": str(status.get("name", ""))})
		else:
			kept.append(status)
	actor["statuses"] = kept

func _tick_dots(actor: Dictionary) -> void:
	var snapshot: Array = actor["statuses"].duplicate(true)
	for status in snapshot:
		if not bool(actor["alive"]):
			return
		if not status.get("tick_damage") is Dictionary or str(status.get("kind", "")) != "dot":
			continue
		var tick: Dictionary = status["tick_damage"]
		var amount := int(tick.get("flat", 0)) * int(status.get("stacks", 1))
		if amount <= 0:
			continue
		_emit("status_tick", {"target": actor["id"], "status_id": str(status.get("effect_id", "")), "name": str(status.get("name", "")), "stacks": int(status.get("stacks", 1)), "damage_type": str(tick.get("damage_type", "magic")), "damage": amount})
		_deal_damage(str(status.get("source_actor", "")), actor["id"], amount, str(tick.get("damage_type", "magic")), ["dot", str(status.get("effect_id", ""))], str(status.get("effect_id", "")), "dot")

func _heal(target_id: String, amount: int, source_id: String, source_action: String) -> int:
	if amount <= 0 or not actors.has(target_id):
		return 0
	var target: Dictionary = actors[target_id]
	if not bool(target["alive"]):
		return 0
	var before := int(target["hp"])
	var healed := mini(amount, int(target["max_hp"]) - before)
	if healed <= 0:
		return 0
	target["hp"] = before + healed
	_emit("heal", {"source": source_id, "target": target_id, "skill_id": source_action, "requested": amount, "healed": healed, "hp_before": before, "hp_after": int(target["hp"]), "max_hp": int(target["max_hp"])})
	return healed

func _draw_paradox_roll(actor_id: String, paradox_id: String) -> float:
	var key := actor_id + "|" + paradox_id
	if not _paradox_rngs.has(key):
		var rng := RandomNumberGenerator.new()
		rng.seed = _stable_seed("paradox|" + str(battle_seed) + "|" + key)
		_paradox_rngs[key] = rng
	return (_paradox_rngs[key] as RandomNumberGenerator).randf()

func _live_locker_count(target: Dictionary) -> int:
	var seen := {}
	for attacker_id in target.get("locked_by", []):
		if actors.has(attacker_id):
			var attacker: Dictionary = actors[attacker_id]
			if bool(attacker["alive"]):
				seen[attacker_id] = true
	return seen.size()

func _record_step(steps: Array, actor_id: String, paradox_id: String, side: String, effect: String, before: int, after: int, extra: Dictionary = {}) -> void:
	var rec := {"actor_id": actor_id, "paradox_id": paradox_id, "side": side, "effect": effect, "original_damage": before, "final_damage": after}
	for key in extra:
		rec[key] = extra[key]
	steps.append(rec)

## 单次伤害实例的统一管线：攻击方薛定谔 → 受击方观察者 → 受击方薛定谔 → 受击方芝诺 → 护盾 → 生命 → 死亡/复活 → 首领阶段。
## 结果只转化一次，不会对转化后的数值再次掷骰或递归触发悖论。
func _deal_damage(attacker_id: String, target_id: String, raw_damage: int, damage_type: String, tags: Array, skill_id: String, kind: String = "skill") -> Dictionary:
	var empty_result := {"total_damage": 0, "hp_damage": 0, "shield_absorbed": 0, "revived": false}
	if not actors.has(target_id) or raw_damage <= 0:
		return empty_result
	var target: Dictionary = actors[target_id]
	if not bool(target["alive"]):
		return empty_result
	var original := raw_damage
	var stage := raw_damage
	var steps: Array = []
	var attacker: Dictionary = actors.get(attacker_id, {})
	# 1) 攻击方薛定谔：只处理“造成伤害”。
	if not attacker.is_empty():
		if _has_enemy_paradox(attacker, "paradox_schrodinger"):
			var cfg_out := ParadoxCatalog.enemy_rule("paradox_schrodinger")
			var roll := _draw_paradox_roll(str(attacker["id"]), "paradox_schrodinger")
			var transformed := ParadoxEngine.schrodinger_transform(stage, roll, "enemy_outgoing", cfg_out)
			if transformed.triggered:
				var before := stage
				stage = int(transformed.damage)
				_record_step(steps, str(attacker["id"]), "paradox_schrodinger", "enemy", "schrodinger_outgoing", before, stage, {"roll": roll, "outcome": transformed.outcome})
		else:
			var boon_out := _boon(attacker, "paradox_schrodinger")
			if not boon_out.is_empty():
				var cfg_out := ParadoxCatalog.friendly_rule("paradox_schrodinger")
				cfg_out["outgoing_high_chance"] = clampf(float(boon_out.get("value", 0.25)), 0.0, 1.0)
				var roll := _draw_paradox_roll(str(attacker["id"]), "paradox_schrodinger")
				var transformed := ParadoxEngine.schrodinger_transform(stage, roll, "friendly_outgoing", cfg_out)
				if transformed.triggered:
					var before := stage
					stage = int(transformed.damage)
					_record_step(steps, str(attacker["id"]), "paradox_schrodinger", "friendly", "schrodinger_outgoing", before, stage, {"roll": roll, "outcome": transformed.outcome})
	# 2) 受击方观察者：真实存活锁定者去重计数。
	var locks := _live_locker_count(target)
	if _has_enemy_paradox(target, "paradox_observer"):
		var cfg_obs := ParadoxCatalog.enemy_rule("paradox_observer")
		var reduced := ParadoxEngine.observer_apply(stage, locks, cfg_obs)
		if reduced != stage:
			var before := stage
			stage = reduced
			_record_step(steps, str(target["id"]), "paradox_observer", "enemy", "observer_reduction", before, stage, {"locked_count": locks, "reduction": float(ParadoxEngine.observer_reduction(locks, cfg_obs).reduction)})
	else:
		var boon_obs := _boon(target, "paradox_observer")
		if not boon_obs.is_empty():
			var cfg_obs := ParadoxCatalog.friendly_rule("paradox_observer")
			cfg_obs["per_lock"] = float(boon_obs.get("value", 0.1))
			if boon_obs.has("max_reduction"):
				cfg_obs["max_reduction"] = float(boon_obs["max_reduction"])
			var reduced := ParadoxEngine.observer_apply(stage, locks, cfg_obs)
			if reduced != stage:
				var before := stage
				stage = reduced
				_record_step(steps, str(target["id"]), "paradox_observer", "friendly", "observer_reduction", before, stage, {"locked_count": locks, "reduction": float(ParadoxEngine.observer_reduction(locks, cfg_obs).reduction)})
	# 3) 受击方薛定谔：只处理“受到伤害”。
	if _has_enemy_paradox(target, "paradox_schrodinger"):
		var cfg_in := ParadoxCatalog.enemy_rule("paradox_schrodinger")
		var roll_in := _draw_paradox_roll(str(target["id"]), "paradox_schrodinger")
		var transformed_in := ParadoxEngine.schrodinger_transform(stage, roll_in, "enemy_incoming", cfg_in)
		if transformed_in.triggered:
			var before := stage
			stage = int(transformed_in.damage)
			_record_step(steps, str(target["id"]), "paradox_schrodinger", "enemy", "schrodinger_incoming", before, stage, {"roll": roll_in, "outcome": transformed_in.outcome})
	else:
		var boon_in := _boon(target, "paradox_schrodinger")
		if not boon_in.is_empty():
			var cfg_in := ParadoxCatalog.friendly_rule("paradox_schrodinger")
			cfg_in["incoming_low_chance"] = clampf(float(boon_in.get("value", 0.25)), 0.0, 1.0)
			var roll_in := _draw_paradox_roll(str(target["id"]), "paradox_schrodinger")
			var transformed_in := ParadoxEngine.schrodinger_transform(stage, roll_in, "friendly_incoming", cfg_in)
			if transformed_in.triggered:
				var before := stage
				stage = int(transformed_in.damage)
				_record_step(steps, str(target["id"]), "paradox_schrodinger", "friendly", "schrodinger_incoming", before, stage, {"roll": roll_in, "outcome": transformed_in.outcome})
	# 4) 受击方芝诺：仅最终直接物理/魔法伤害，金库固定上限只压高不抬低。
	if _has_enemy_paradox(target, "paradox_zeno"):
		var cfg_zeno := ParadoxCatalog.enemy_rule("paradox_zeno")
		var capped := ParadoxEngine.zeno_cap(int(target["hp"]), stage, damage_type, tags, cfg_zeno)
		if bool(capped.qualifies) and bool(capped.capped):
			var before := stage
			stage = int(capped.damage)
			_record_step(steps, str(target["id"]), "paradox_zeno", "enemy", "zeno_cap", before, stage, {"cap": int(capped.cap), "current_hp": int(target["hp"])})
	else:
		var boon_zeno := _boon(target, "paradox_zeno")
		if not boon_zeno.is_empty():
			var cfg_zeno := ParadoxCatalog.friendly_rule("paradox_zeno")
			cfg_zeno["ratio"] = float(boon_zeno.get("value", 0.5))
			if boon_zeno.has("min_cap"):
				cfg_zeno["min_cap"] = int(boon_zeno["min_cap"])
			var capped := ParadoxEngine.zeno_cap(int(target["hp"]), stage, damage_type, tags, cfg_zeno)
			if bool(capped.qualifies) and bool(capped.capped):
				var before := stage
				stage = int(capped.damage)
				_record_step(steps, str(target["id"]), "paradox_zeno", "friendly", "zeno_cap", before, stage, {"cap": int(capped.cap), "current_hp": int(target["hp"])})
	for step in steps:
		_emit("paradox_triggered", step)
	# 5) 护盾吸收后扣生命。
	var hp_before := int(target["hp"])
	var absorbed := mini(int(target["shield"]), stage)
	target["shield"] = int(target["shield"]) - absorbed
	var hp_damage := mini(hp_before, stage - absorbed)
	target["hp"] = hp_before - hp_damage
	var lethal := int(target["hp"]) <= 0
	var revived := false
	var ev := _emit("damage", {
		"source": attacker_id, "target": target_id, "skill_id": skill_id, "kind": kind,
		"damage_type": damage_type, "tags": tags.duplicate(), "raw": original, "final": stage,
		"shield_absorbed": absorbed, "hp_damage": hp_damage, "hp_before": hp_before, "hp_after": maxi(0, int(target["hp"])),
		"shield_after": int(target["shield"]), "lethal": lethal, "paradox_steps": steps.duplicate(true)
	})
	if lethal:
		revived = _handle_fatal(target, attacker_id)
		ev["revived"] = revived
	if bool(target["alive"]):
		_check_phases(target)
	return {"total_damage": stage, "hp_damage": hp_damage, "shield_absorbed": absorbed, "revived": revived, "event": ev}

func _handle_fatal(target: Dictionary, killer_id: String) -> bool:
	# 每个致命事件最多消耗一个复活来源；优先原生被动，其次敌方祖父悖论，再次友方祖父纯强化。
	var revive_source := ""
	var revive_ratio := 0.0
	var cleanse_kinds: Array = ["debuff", "control", "dot"]
	var reset_shield := true
	for passive in target.get("passives", []):
		if str(passive.get("trigger", "")) != "on_fatal":
			continue
		var key := "passive:" + str(passive.get("passive_id", ""))
		if int(target["revive_uses"].get(key, 0)) > 0:
			continue
		for eff in passive.get("effects", []):
			if str(eff.get("type", "")) != "revive":
				continue
			var max_r := int(eff.get("max_revives", 1))
			if int(target["revive_uses"].get(key, 0)) < max_r:
				target["revive_uses"][key] = int(target["revive_uses"].get(key, 0)) + 1
				revive_source = key
				revive_ratio = float(eff.get("hp_ratio", 0.4))
				reset_shield = true
				if not bool(eff.get("cleanse", false)):
					cleanse_kinds = []
				break
		if not revive_source.is_empty():
			break
	if revive_source.is_empty() and _has_enemy_paradox(target, "paradox_grandfather"):
		var cfg := ParadoxCatalog.enemy_rule("paradox_grandfather")
		var key_g := "paradox_grandfather"
		if int(target["revive_uses"].get(key_g, 0)) < int(cfg.get("max_rewinds", 1)):
			target["revive_uses"][key_g] = int(target["revive_uses"].get(key_g, 0)) + 1
			revive_source = key_g
			revive_ratio = float(cfg.get("revive_hp_ratio", 0.5))
			cleanse_kinds = cfg.get("cleanse_kinds", cleanse_kinds)
			reset_shield = bool(cfg.get("reset_shield", true))
	if revive_source.is_empty():
		var boon_g := _boon(target, "paradox_grandfather")
		if not boon_g.is_empty():
			var key_f := "paradox_grandfather"
			if int(target["revive_uses"].get(key_f, 0)) < 1:
				var cfg_f := ParadoxCatalog.friendly_rule("paradox_grandfather")
				target["revive_uses"][key_f] = int(target["revive_uses"].get(key_f, 0)) + 1
				revive_source = key_f
				revive_ratio = clampf(float(boon_g.get("value", cfg_f.get("revive_hp_ratio_default", 0.25))), 0.0, 1.0)
				cleanse_kinds = cfg_f.get("cleanse_kinds", cleanse_kinds)
				reset_shield = bool(cfg_f.get("reset_shield", true))
	if not revive_source.is_empty():
		target["alive"] = true
		var ratio := clampf(revive_ratio, 0.0, 1.0)
		var restored := ParadoxEngine.grandfather_restore_hp(int(target["max_hp"]), ratio, 1)
		target["hp"] = restored
		if reset_shield:
			target["shield"] = 0
		target["revive_count"] = int(target["revive_count"]) + 1
		var cleansed: Array = []
		if not cleanse_kinds.is_empty():
			cleansed = _cleanse(target, cleanse_kinds, 999)
		if revive_source == "paradox_grandfather":
			_emit("paradox_triggered", {"actor_id": target["id"], "paradox_id": "paradox_grandfather", "side": "enemy" if target["team"] == "enemy" else "friendly", "effect": "timeline_rewind", "hp_restored": restored, "revive_index": int(target["revive_uses"][revive_source])})
		_emit("revive", {"target": target["id"], "source": revive_source, "hp_before": 0, "hp_after": restored, "hp_ratio": ratio, "revive_index": int(target["revive_count"]), "cleansed": cleansed})
		return true
	target["alive"] = false
	target["hp"] = 0
	target["shield"] = 0
	target["statuses"] = []
	target["death_emissions"] = int(target["death_emissions"]) + 1
	_emit("death", {"target": target["id"], "killer": killer_id, "team": target["team"], "unit_id": target["unit_id"], "death_index": int(target["death_emissions"])})
	_on_actor_death(target)
	return false

func _on_actor_death(dead: Dictionary) -> void:
	var dead_team := str(dead["team"])
	var dead_id := str(dead["id"])
	var dead_tags: Array = dead.get("tags", [])
	# 幸存者偏差：只增加存活持有者的层数，硬上限 4。复活后再次阵亡属于新的死亡事件，但仍封顶。
	for id in actor_order:
		if id == dead_id:
			continue
		var holder: Dictionary = actors[id]
		if not bool(holder["alive"]):
			continue
		var applies := false
		var cfg: Dictionary = {}
		var side := ""
		if _has_enemy_paradox(holder, "paradox_survivor_bias") and str(holder["team"]) == dead_team:
			applies = true
			cfg = ParadoxCatalog.enemy_rule("paradox_survivor_bias")
			side = "enemy"
		elif not _boon(holder, "paradox_survivor_bias").is_empty() and str(holder["team"]) != dead_team:
			applies = true
			cfg = ParadoxCatalog.friendly_rule("paradox_survivor_bias")
			side = "friendly"
		if applies:
			var next_s := ParadoxEngine.survivor_next_stack(int(holder["survivor_stacks"]), cfg)
			holder["survivor_stacks"] = int(next_s.stacks)
			if int(next_s["gain"]) > 0:
				_emit("paradox_triggered", {"actor_id": id, "paradox_id": "paradox_survivor_bias", "side": side, "effect": "survivor_bias_gain", "source_death": dead_id, "stacks_before": int(next_s.stacks_before), "stacks_after": int(next_s.stacks), "max_stacks": int(next_s.max_stacks)})
		# 墓冠之主的亡者回响：只对同队存活的首领、且死者带指定标签时生效；治疗量有限，总次数受召唤上限约束。
		if str(holder["team"]) == dead_team and str(holder.get("rank", "")) == "boss":
			var rules_h: Dictionary = holder.get("active_rules", {})
			var harvest_ratio := float(rules_h.get("soul_harvest_ratio", 0.0))
			var harvest_tag := str(rules_h.get("soul_harvest_tag", ""))
			if harvest_ratio > 0.0 and (harvest_tag.is_empty() or dead_tags.has(harvest_tag)):
				var amount := maxi(1, int(floor(float(holder["max_hp"]) * harvest_ratio + 0.000001)))
				_emit("soul_harvest", {"actor_id": id, "source_death": dead_id, "ratio": harvest_ratio, "amount": amount})
				_heal(id, amount, id, "boss_rule:soul_harvest")

func _check_phases(actor: Dictionary) -> void:
	if not bool(actor["alive"]) or str(actor.get("rank", "")) != "boss":
		return
	var phases: Array = actor.get("phases", [])
	while bool(actor["alive"]) and int(actor["phase_index"]) + 1 < phases.size():
		var next_phase: Dictionary = phases[int(actor["phase_index"]) + 1]
		var ratio := float(actor["hp"]) / float(maxi(1, int(actor["max_hp"])))
		if ratio > float(next_phase.get("enter_at_hp_ratio", 0.0)) + 0.0000001:
			break
		var old_index := int(actor["phase_index"])
		actor["phase_index"] = old_index + 1
		_emit("phase_change", {"actor_id": actor["id"], "unit_id": actor["unit_id"], "from_phase_index": old_index, "to_phase_index": int(actor["phase_index"]), "phase_id": str(next_phase.get("phase_id", "")), "phase_name": str(next_phase.get("name", "")), "hp_ratio": ratio, "round": turn_round})
		var rules_next: Dictionary = next_phase.get("rules", {})
		for key in rules_next:
			actor["active_rules"][key] = rules_next[key]
		var enter_effects: Array = next_phase.get("enter_effects", [])
		if not enter_effects.is_empty():
			_execute_effects(actor, enter_effects, str(actor["id"]), "phase:" + str(next_phase.get("phase_id", "")))

func _active_skill_ids(actor: Dictionary) -> Array:
	var phases: Array = actor.get("phases", [])
	if not phases.is_empty():
		var idx := clampi(int(actor["phase_index"]), 0, phases.size() - 1)
		return (phases[idx] as Dictionary).get("skill_ids", [])
	var out: Array = []
	for sk in actor.get("skills", []):
		out.append(str(sk.get("skill_id", "")))
	return out

func _basic_skill(actor: Dictionary) -> Dictionary:
	var behavior: Dictionary = actor.get("behavior", {})
	return {
		"skill_id": BASIC_SKILL_ID, "name": "普通攻击", "cooldown": 0,
		"targeting": str(behavior.get("target_preference", "nearest")),
		"effects": [{"type": "damage", "target": "primary", "damage_type": str(actor.get("attack_type", "physical")), "scaling_stat": "attack", "ratio": 1.0, "flat": 0, "tags": ["basic_attack"]}],
		"description": "普通攻击。", "is_basic": true
	}

func _summon_slots(caster: Dictionary, eff: Dictionary, group: String) -> int:
	var active := 0
	for id in _living_ids(str(caster["team"])):
		var other: Dictionary = actors[id]
		if str(other.get("summoned_by", "")) == str(caster["id"]) and str(other.get("summon_group", "")) == group:
			active += 1
	var already := int(caster["summon_totals"].get(group, 0))
	var count := int(eff.get("count", 1))
	var max_active := int(eff.get("max_active", count))
	var max_total := int(eff.get("max_total", count))
	return maxi(0, mini(count, mini(max_active - active, max_total - already)))

func _skill_is_useful(actor: Dictionary, skill: Dictionary) -> bool:
	var opponents := _living_ids()
	var has_opponent := false
	for id in opponents:
		if str(actors[id]["team"]) != str(actor["team"]):
			has_opponent = true
			break
	var useful := false
	for eff in skill.get("effects", []):
		var t := str(eff.get("type", ""))
		if t == "heal":
			var target_id := _select_target(actor, "ally_lowest_hp")
			if not target_id.is_empty():
				var target: Dictionary = actors[target_id]
				if int(target["hp"]) < int(target["max_hp"]):
					useful = true
		elif t == "summon":
			var group := str(eff.get("group", skill.get("skill_id", "")))
			if _summon_slots(actor, eff, group) > 0:
				useful = true
		elif t == "shield":
			useful = true
		elif t == "apply_status":
			if str(eff.get("target", "primary")) == "self":
				useful = true
			elif has_opponent:
				useful = true
		elif t == "damage":
			if has_opponent:
				useful = true
	return useful

func _choose_action(actor: Dictionary) -> Dictionary:
	var cooldowns: Dictionary = actor["cooldowns"]
	for sid in _active_skill_ids(actor):
		if int(cooldowns.get(sid, 0)) > 0:
			continue
		var sk: Dictionary = actor["skills_by_id"].get(str(sid), {})
		if not sk.is_empty() and _skill_is_useful(actor, sk):
			return sk
	return _basic_skill(actor)

func _select_target(actor: Dictionary, targeting: String) -> String:
	var mode := targeting
	if mode.begins_with("enemy_"):
		mode = mode.substr(6)
	var team := str(actor["team"])
	if mode == "self":
		return str(actor["id"])
	if mode == "all_enemies" or mode == "all_allies":
		return ""
	if mode == "ally_lowest_hp":
		var best_id := ""
		var best_ratio := INF
		for id in actor_order:
			var a: Dictionary = actors[id]
			if str(a["team"]) != team or not bool(a["alive"]):
				continue
			var ratio := float(a["hp"]) / float(maxi(1, int(a["max_hp"])))
			if ratio < best_ratio:
				best_ratio = ratio
				best_id = id
		return best_id
	var opponents: Array = []
	for id in actor_order:
		var a: Dictionary = actors[id]
		if str(a["team"]) != team and bool(a["alive"]):
			opponents.append(id)
	if opponents.is_empty():
		return ""
	if mode == "nearest":
		return str(opponents[0])
	if mode == "random_enemy":
		return str(opponents[_rng.randi_range(0, opponents.size() - 1)])
	var chosen := ""
	var best := 0.0
	for id in opponents:
		var value := 0.0
		if mode == "highest_attack":
			value = get_effective_stat(id, "attack")
		elif mode == "highest_hp":
			value = float(actors[id]["hp"])
		elif mode == "lowest_hp_ratio":
			value = 1.0 / (float(actors[id]["hp"]) / float(maxi(1, int(actors[id]["max_hp"]))) + 0.000001)
		else:
			value = -float(actors[id]["hp"])
		if chosen.is_empty() or value > best:
			chosen = id
			best = value
	return chosen

func _resolve_effect_targets(caster: Dictionary, target_spec: String, primary_id: String) -> Array:
	var team := str(caster["team"])
	if target_spec == "primary" or target_spec == "target":
		return [primary_id] if not primary_id.is_empty() else []
	if target_spec == "self":
		return [str(caster["id"])]
	if target_spec == "all_enemies":
		var enemies: Array = []
		for id in actor_order:
			if str(actors[id]["team"]) != team and bool(actors[id]["alive"]):
				enemies.append(id)
		return enemies
	if target_spec == "all_allies":
		var allies: Array = []
		for id in actor_order:
			if str(actors[id]["team"]) == team and bool(actors[id]["alive"]):
				allies.append(id)
		return allies
	var selected := _select_target(caster, target_spec)
	return [selected] if not selected.is_empty() else []

func _spawn_summon(caster: Dictionary, enemy_id: String, group: String, source_action: String) -> String:
	var unit := EnemyCatalog.to_battle_unit(enemy_id, 1, {"depth": maxi(1, int(caster.get("depth", 1)))})
	if unit.is_empty():
		return ""
	_summon_seq += 1
	var child_id := "%s@%s:%d" % [enemy_id, str(caster["id"]), _summon_seq]
	var child := _actor_from_unit(unit, str(caster["team"]), child_id, true)
	child["summoned_by"] = str(caster["id"])
	child["summon_group"] = group
	actors[child_id] = child
	actor_order.append(child_id)
	caster["summon_totals"][group] = int(caster["summon_totals"].get(group, 0)) + 1
	var active := 0
	for id in _living_ids(str(caster["team"])):
		if str(actors[id].get("summoned_by", "")) == str(caster["id"]) and str(actors[id].get("summon_group", "")) == group:
			active += 1
	_emit("summon", {"caster": caster["id"], "enemy_id": enemy_id, "summon_id": child_id, "group": group, "source_action": source_action, "active_for_group": active, "total_spawned_for_group": int(caster["summon_totals"][group])})
	return child_id

func _execute_effects(caster: Dictionary, effects: Array, primary_id: String, source_action: String) -> Dictionary:
	var dealt_positive := false
	var hp_damage_total := 0
	var total_damage := 0
	for eff in effects:
		if not eff is Dictionary or not bool(caster["alive"]):
			continue
		var t := str(eff.get("type", ""))
		if t == "damage":
			var targets := _resolve_effect_targets(caster, str(eff.get("target", "primary")), primary_id)
			for tid in targets:
				if not actors.has(tid) or not bool(actors[tid]["alive"]):
					continue
				var stat := str(eff.get("scaling_stat", "attack"))
				var amount := int(floor(get_effective_stat(str(caster["id"]), stat) * float(eff.get("ratio", 1.0)) + float(eff.get("flat", 0)) + 0.000001))
				var res := _deal_damage(str(caster["id"]), str(tid), amount, str(eff.get("damage_type", "magic")), eff.get("tags", []), source_action, "skill")
				if int(res["total_damage"]) > 0:
					dealt_positive = true
				hp_damage_total += int(res["hp_damage"])
				total_damage += int(res["total_damage"])
				var steal := float(eff.get("lifesteal_ratio", 0.0))
				if steal > 0.0 and int(res["hp_damage"]) > 0 and bool(caster["alive"]):
					var heal_amount := int(floor(float(res["hp_damage"]) * steal + 0.000001))
					_heal(str(caster["id"]), heal_amount, str(caster["id"]), source_action)
		elif t == "heal":
			for tid in _resolve_effect_targets(caster, str(eff.get("target", "ally_lowest_hp")), primary_id):
				var scaling := str(eff.get("scaling_stat", "attack"))
				var stat_value := float(actors[tid]["max_hp"]) if scaling == "max_hp" else get_effective_stat(str(caster["id"]), scaling)
				var amount_h := int(floor(stat_value * float(eff.get("ratio", 0.0)) + float(eff.get("flat", 0)) + 0.000001))
				_heal(str(tid), amount_h, str(caster["id"]), source_action)
		elif t == "apply_status":
			for tid in _resolve_effect_targets(caster, str(eff.get("target", "primary")), primary_id):
				_apply_status(str(tid), eff.get("status", {}), str(caster["id"]), source_action)
		elif t == "shield":
			for tid in _resolve_effect_targets(caster, str(eff.get("target", "self")), primary_id):
				if not actors.has(tid) or not bool(actors[tid]["alive"]):
					continue
				var scaling_s := str(eff.get("scaling_stat", "max_hp"))
				var base_s := float(actors[tid]["max_hp"]) if (scaling_s == "max_hp" or scaling_s == "hp") else get_effective_stat(str(tid), scaling_s)
				var shield_amount := maxi(0, int(floor(base_s * float(eff.get("ratio", 0.0)) + float(eff.get("flat", 0)) + 0.000001)))
				if shield_amount > 0:
					actors[tid]["shield"] = int(actors[tid]["shield"]) + shield_amount
					_emit("shield_gained", {"target": str(tid), "source": str(caster["id"]), "skill_id": source_action, "amount": shield_amount, "shield_after": int(actors[tid]["shield"])})
		elif t == "summon":
			var group := str(eff.get("group", source_action))
			var slots := _summon_slots(caster, eff, group)
			for i in range(slots):
				_spawn_summon(caster, str(eff.get("enemy_id", "")), group, source_action)
	return {"dealt_positive": dealt_positive, "hp_damage": hp_damage_total, "total_damage": total_damage}

func _maybe_regen(actor: Dictionary) -> void:
	var rules: Dictionary = actor.get("active_rules", {})
	var regen: Dictionary = rules.get("regeneration", {}) if rules.get("regeneration") is Dictionary else {}
	if regen.is_empty():
		return
	var tag := str(regen.get("requires_ally_tag", ""))
	var condition_met := tag.is_empty()
	if not tag.is_empty():
		for id in _living_ids(str(actor["team"])):
			if id == str(actor["id"]):
				continue
			if (actors[id].get("tags", []) as Array).has(tag):
				condition_met = true
				break
	if not condition_met:
		return
	var amount := maxi(1, int(floor(float(actor["max_hp"]) * float(regen.get("hp_ratio_per_turn", 0.0)) + 0.000001)))
	if int(actor["hp"]) < int(actor["max_hp"]):
		_emit("regeneration", {"actor_id": actor["id"], "requires_ally_tag": tag})
		_heal(str(actor["id"]), amount, str(actor["id"]), "boss_rule:regeneration")

func _maybe_theseus(actor: Dictionary) -> void:
	var side := ""
	var cfg: Dictionary = {}
	if _has_enemy_paradox(actor, "paradox_theseus"):
		side = "enemy"
		cfg = ParadoxCatalog.enemy_rule("paradox_theseus")
	else:
		var boon := _boon(actor, "paradox_theseus")
		if boon.is_empty():
			return
		side = "friendly"
		cfg = ParadoxCatalog.friendly_rule("paradox_theseus")
		if bool(cfg.get("max_sources_from_modifier", false)):
			cfg["max_sources"] = maxi(1, int(round(float(boon.get("value", cfg.get("max_sources_default", 1))))))
	var interval := maxi(1, int(cfg.get("periodic_every_actions", 3)))
	if int(actor["actions_taken"]) <= 0 or int(actor["actions_taken"]) % interval != 0:
		return
	if int(actor["theseus_cycles"]) >= int(cfg.get("max_cycles", 3)):
		return
	var sources: Array = []
	for id in actor_order:
		if id == str(actor["id"]):
			continue
		var other: Dictionary = actors[id]
		if not bool(other["alive"]) or bool(other.get("is_summon", false)):
			continue
		if str(cfg.get("source_filter", "all_field")) == "allied_only" and str(other["team"]) != str(actor["team"]):
			continue
		sources.append({"actor_id": id, "base_stats": other["base_stats"].duplicate(true)})
	var plan := ParadoxEngine.theseus_plan(actor["base_stats"], sources, actor["theseus_bonus"], int(actor["theseus_cycles"]), cfg)
	if not bool(plan.get("triggered", false)):
		return
	actor["theseus_bonus"] = (plan["new_bonus"] as Dictionary).duplicate(true)
	actor["theseus_cycles"] = int(plan["cycles_used_after"])
	var cleansed: Array = []
	if int(plan.get("cleanse_budget", 0)) > 0:
		cleansed = _cleanse(actor, cfg.get("cleanse_kinds", []), int(plan["cleanse_budget"]))
	_emit("paradox_triggered", {
		"actor_id": actor["id"], "paradox_id": "paradox_theseus", "side": side, "effect": "theseus_ship",
		"cycle_index": int(plan["cycle_index"]), "chosen_ids": plan["chosen_ids"], "added": plan["added"],
		"new_bonus": plan["new_bonus"], "bonus_cap_reached": bool(plan["capped"]), "cleansed": cleansed,
		"recursive_source_used": false
	})

func _maybe_sorites(actor: Dictionary, action_dealt_positive: bool) -> void:
	var side := ""
	var cfg: Dictionary = {}
	if _has_enemy_paradox(actor, "paradox_sorites"):
		side = "enemy"
		cfg = ParadoxCatalog.enemy_rule("paradox_sorites")
	else:
		var boon := _boon(actor, "paradox_sorites")
		if boon.is_empty():
			return
		side = "friendly"
		cfg = ParadoxCatalog.friendly_rule("paradox_sorites")
		cfg["bonus_ratio"] = float(boon.get("value", cfg.get("bonus_ratio_default", 0.25)))
	if not cfg.has("bonus_ratio"):
		cfg["bonus_ratio"] = float(cfg.get("bonus_ratio_default", 0.25))
	var next_s := ParadoxEngine.sorites_next_stack(int(actor["sorites_stacks"]), action_dealt_positive, cfg)
	if not action_dealt_positive:
		return
	actor["sorites_stacks"] = int(next_s["stacks"])
	if not bool(next_s["trigger"]):
		return
	# 先清零，再追加伤害；追加伤害不回调本函数，不会递归叠层。
	_emit("paradox_triggered", {"actor_id": actor["id"], "paradox_id": "paradox_sorites", "side": side, "effect": "sorites_heap", "threshold": int(next_s["threshold"]), "stacks_before": int(next_s["stacks_before"]), "stacks_after": int(next_s["stacks"]), "bonus_ratio": float(cfg["bonus_ratio"])})
	var amount := int(floor(get_effective_stat(str(actor["id"]), "attack") * float(cfg["bonus_ratio"]) + float(cfg.get("bonus_flat", 0)) + 0.000001))
	if amount <= 0:
		return
	for tid in _living_ids():
		var other: Dictionary = actors[tid]
		if str(other["team"]) == str(actor["team"]) or not bool(other["alive"]):
			continue
		_deal_damage(str(actor["id"]), str(tid), amount, str(cfg.get("bonus_damage_type", "magic")), ["paradox", "sorites_heap", "bonus_damage"], "effect_paradox_sorites", "paradox_bonus")

func _take_turn(actor: Dictionary) -> void:
	if not bool(actor["alive"]):
		return
	_emit("turn_start", {"actor_id": actor["id"], "team": actor["team"], "round": turn_round})
	_maybe_regen(actor)
	_tick_dots(actor)
	if not bool(actor["alive"]):
		return
	if _has_control(actor):
		_emit("action_skipped", {"actor_id": actor["id"], "reason": "control", "round": turn_round})
		_end_turn_statuses(actor)
		return
	var skill := _choose_action(actor)
	var targeting := str(skill.get("targeting", "nearest"))
	var primary_id := _select_target(actor, targeting)
	if primary_id.is_empty() and not ["all_enemies", "all_allies", "self"].has(targeting):
		_end_turn_statuses(actor)
		return
	var skill_id := str(skill.get("skill_id", BASIC_SKILL_ID))
	var is_basic := bool(skill.get("is_basic", false)) or skill_id == BASIC_SKILL_ID
	actor["actions_taken"] = int(actor["actions_taken"]) + 1
	if not is_basic and int(skill.get("cooldown", 0)) > 0:
		actor["cooldowns"][skill_id] = int(skill["cooldown"])
	_emit("skill_used", {"actor_id": actor["id"], "team": actor["team"], "skill_id": skill_id, "skill_name": str(skill.get("name", "普通攻击")), "target_id": primary_id, "is_basic": is_basic, "cooldown": int(skill.get("cooldown", 0))})
	var outcome := _execute_effects(actor, skill.get("effects", []), primary_id, skill_id)
	if bool(actor["alive"]):
		_maybe_theseus(actor)
	if bool(actor["alive"]):
		_maybe_sorites(actor, bool(outcome.get("dealt_positive", false)))
	if bool(actor["alive"]):
		_end_turn_statuses(actor)

func _begin_round() -> void:
	turn_round += 1
	var living := _living_ids()
	for id in living:
		var a: Dictionary = actors[id]
		var cds: Dictionary = a["cooldowns"]
		for sid in cds.keys():
			cds[sid] = maxi(0, int(cds[sid]) - 1)
		var per := _red_queen_per_stack(a)
		if per > 0.0:
			var cfg := ParadoxCatalog.enemy_rule("paradox_red_queen") if _has_enemy_paradox(a, "paradox_red_queen") else ParadoxCatalog.friendly_rule("paradox_red_queen")
			if not _has_enemy_paradox(a, "paradox_red_queen"):
				cfg["per_stack"] = per
			var next_r := ParadoxEngine.red_queen_next_stack(int(a["red_queen_stacks"]), cfg)
			if int(next_r["gain"]) > 0:
				a["red_queen_stacks"] = int(next_r["stacks"])
				_emit("paradox_triggered", {"actor_id": id, "paradox_id": "paradox_red_queen", "side": "enemy" if _has_enemy_paradox(a, "paradox_red_queen") else "friendly", "effect": "red_queen_escalation", "stacks_before": int(next_r["stacks_before"]), "stacks_after": int(next_r["stacks"]), "max_stacks": int(next_r["max_stacks"])})
		a["locked_by"] = []
	_emit("round_start", {"round": turn_round, "living": living.size()})
	_declare_locks()

func _declare_locks() -> void:
	for id in actor_order:
		var a: Dictionary = actors[id]
		if not bool(a["alive"]) or _has_control(a):
			continue
		var action := _choose_action(a)
		var targeting := str(action.get("targeting", "nearest"))
		if targeting == "all_enemies" or targeting == "all_allies" or targeting == "self":
			continue
		var primary := _select_target(a, targeting)
		if primary.is_empty() or not actors.has(primary):
			continue
		# 只有把敌方棋子选为单体攻击/控制主目标才构成“锁定”；治疗、护盾、召唤与范围技能不构成锁定。
		if str(actors[primary]["team"]) != str(a["team"]) and bool(actors[primary]["alive"]):
			if not (actors[primary]["locked_by"] as Array).has(id):
				actors[primary]["locked_by"].append(id)

func run(max_rounds: int = 30) -> Dictionary:
	if finished:
		if result != "timeout":
			return summary()
		# 超时只是本轮模拟的保护性暂停；允许调用方用更大的总回合上限继续观察，不会重置任何状态。
		finished = false
		timed_out = false
		result = ""
	if not _battle_started:
		_emit("battle_start", {"seed": battle_seed, "enemy_count": _living_ids("enemy").size(), "ally_count": _living_ids("ally").size(), "reference_only": true})
		_battle_started = true
	max_rounds = maxi(0, max_rounds)
	while turn_round < max_rounds:
		_begin_round()
		var order_this_round: Array = _turn_order()
		for id in order_this_round:
			if not _team_alive("enemy") or not _team_alive("ally"):
				break
			if not actors.has(id):
				continue
			var actor: Dictionary = actors[id]
			if bool(actor["alive"]):
				_take_turn(actor)
		if not _team_alive("enemy") or not _team_alive("ally"):
			break
	var enemy_left := _team_alive("enemy")
	var ally_left := _team_alive("ally")
	timed_out = enemy_left and ally_left
	if timed_out:
		result = "timeout"
	elif enemy_left:
		result = "enemy_win"
	elif ally_left:
		result = "ally_win"
	else:
		result = "draw"
	finished = true
	_emit("battle_end", {"result": result, "rounds": turn_round, "timed_out": timed_out, "enemy_alive": _living_ids("enemy").size(), "ally_alive": _living_ids("ally").size()})
	return summary()

func summary() -> Dictionary:
	var alive_enemy: Array = []
	var alive_ally: Array = []
	for id in actor_order:
		var a: Dictionary = actors[id]
		if bool(a["alive"]):
			if str(a["team"]) == "enemy":
				alive_enemy.append({"actor_id": id, "unit_id": a["unit_id"], "hp": int(a["hp"]), "shield": int(a["shield"]), "phase_index": int(a["phase_index"])})
			else:
				alive_ally.append({"actor_id": id, "unit_id": a["unit_id"], "hp": int(a["hp"]), "shield": int(a["shield"])})
	return {
		"result": result, "timed_out": timed_out, "rounds": turn_round, "battle_seed": battle_seed,
		"event_count": events.size(), "winners_or_survivors": {"enemy": alive_enemy, "ally": alive_ally},
		"reference_only": true
	}

func snapshot() -> Dictionary:
	return {"seed": battle_seed, "round": turn_round, "result": result, "timed_out": timed_out, "finished": finished, "actors": actors.duplicate(true), "actor_order": actor_order.duplicate(), "events": events.duplicate(true)}

func events_of_type(event_type: String) -> Array:
	var out: Array = []
	for ev in events:
		if str(ev.get("type", "")) == event_type:
			out.append(ev)
	return out
