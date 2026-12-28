extends RefCounted
## DSH2 军事人才能力规则（Phase 1，独立可测）。
## 数据来自 data/talents/talents.json；这里按「模拟战斗事件」验证技能触发与属性变化。
## 不修改公共契约、不写存档、不依赖真实战斗内核。

const Contracts = preload("res://core/contracts/contracts.gd")
const Party = preload("res://core/party/party_rules.gd")

const ABILITY_EVENT_BY_TALENT := {}
const MAX_SUMMONS := 3

var _party: RefCounted = null

func _p() -> RefCounted:
	if _party == null:
		_party = Party.new()
	return _party

func all_talents() -> Array:
	return _p().talents()

func talent(talent_id: String) -> Dictionary:
	return _p().talent(talent_id)

func ability(talent_id: String) -> Dictionary:
	return (talent(talent_id).get("ability", {}) as Dictionary)

## 指挥修正：返回 TalentData 的 command_modifiers（已通过契约校验）。
func command_modifiers(talent_id: String) -> Array:
	var result: Array = []
	for mod in (talent(talent_id).get("command_modifiers", []) as Array):
		if bool(Contracts.validate_modifier(mod).get("ok", false)):
			result.append((mod as Dictionary).duplicate(true))
	return result

## 把人才修正写入每个小队的 modifiers（供 BattleRequest 使用）。
func apply_command_modifiers(squads: Array, talent_id: String) -> Dictionary:
	var mods := command_modifiers(talent_id)
	var out: Array = []
	for squad in squads:
		var q: Dictionary = (squad as Dictionary).duplicate(true)
		var list: Array = (q.get("modifiers", []) as Array).duplicate(true)
		for m in mods:
			if not _has_modifier(list, String((m as Dictionary).get("modifier_id", ""))):
				list.append((m as Dictionary).duplicate(true))
		q["modifiers"] = list
		out.append(q)
	return {"ok": true, "squads": out, "added": mods.size()}

func _has_modifier(list: Array, modifier_id: String) -> bool:
	for m in list:
		if String((m as Dictionary).get("modifier_id", "")) == modifier_id:
			return true
	return false

## 战斗内状态机：按事件触发人才能力，自带次数上限，避免无限触发。
func create_state(talent_id: String) -> Dictionary:
	return {"talent_id": talent_id, "triggers": {}, "modifiers": [], "summons": [], "log": [], "heal_total": 0}

## 处理一条模拟战斗事件，返回新增效果与状态。
## event: {type: "battle_start"|"turn_start"|"attack"|"ally_death"|"hp_below", "hp_ratio": float, "unit_id": str, "attack_index": int}
func handle_event(state: Dictionary, event: Dictionary) -> Dictionary:
	var tid := String(state.get("talent_id", ""))
	var ability_cfg := ability(tid)
	if ability_cfg.is_empty():
		return {"ok": false, "errors": ["人才没有能力定义：" + tid], "state": state}
	var want: String = String(ability_cfg.get("trigger", "")).trim_prefix("on_")
	if want != String(event.get("type", "")):
		return {"ok": true, "errors": [], "triggered": false, "state": state}
	var used := int((state.get("triggers", {}) as Dictionary).get(tid, 0))
	var max_triggers := int(ability_cfg.get("max_triggers", -1))
	if max_triggers >= 0 and used >= max_triggers:
		return {"ok": true, "errors": [], "triggered": false, "reason": "trigger_limit", "state": state}
	if tid == "talent_berserker":
		if float(event.get("hp_ratio", 1.0)) > float(ability_cfg.get("threshold", 0.5)):
			return {"ok": true, "errors": [], "triggered": false, "reason": "threshold_not_met", "state": state}
	var result := {"ok": true, "errors": [], "triggered": true, "kind": String(ability_cfg.get("type", "")), "effects": [], "state": state}
	var kind := String(ability_cfg.get("type", ""))
	if kind == "team_buff":
		var mod := {
			"modifier_id": "mod_%s_ability" % tid,
			"source": tid,
			"scope": String(ability_cfg.get("scope", "this_battle")),
			"stat": String(ability_cfg.get("stat", "attack")),
			"op": String(ability_cfg.get("op", "add")),
			"value": ability_cfg.get("value", 0),
			"description": String(ability_cfg.get("description", "")),
		}
		var valid := Contracts.validate_modifier(mod)
		if not bool(valid.get("ok", false)):
			return {"ok": false, "errors": valid.get("errors", []), "state": state}
		(state.modifiers as Array).append(mod)
		result.effects.append({"type": "modifier", "modifier": mod})
	elif kind == "summon":
		var unit: Dictionary = (ability_cfg.get("unit", {}) as Dictionary).duplicate(true)
		(state.summons as Array).append(unit)
		result.effects.append({"type": "summon", "unit": unit})
	elif kind == "heal":
		var amount := int(ability_cfg.get("value", 0))
		state.heal_total = int(state.get("heal_total", 0)) + amount
		result.effects.append({"type": "heal", "amount": amount})
	elif kind == "extra_attacks":
		var count := int(ability_cfg.get("count", 1))
		result.effects.append({"type": "extra_attacks", "count": count})
	elif kind == "armor_pierce":
		var pierce := int(ability_cfg.get("value", 0))
		var mod2 := {
			"modifier_id": "mod_%s_ability_pierce" % tid,
			"source": tid,
			"scope": String(ability_cfg.get("scope", "this_battle")),
			"stat": "armor_pierce",
			"op": "add",
			"value": pierce,
			"description": String(ability_cfg.get("description", "")),
		}
		(state.modifiers as Array).append(mod2)
		result.effects.append({"type": "modifier", "modifier": mod2})
	(state.triggers as Dictionary)[tid] = used + 1
	(state.log as Array).append("%s:%s" % [tid, kind])
	return result

## 数据自检：六名设计人才（+保留学士）都有能力、技能与技能描述。
func validate_data() -> Dictionary:
	var errors: Array = []
	var seen_abilities := {}
	for t in all_talents():
		var tid := String((t as Dictionary).get("talent_id", ""))
		var ability_cfg: Dictionary = (t as Dictionary).get("ability", {})
		if ability_cfg.is_empty():
			errors.append("%s 缺少 ability 定义" % tid)
			continue
		var trigger := String(ability_cfg.get("trigger", ""))
		if trigger.is_empty():
			errors.append("%s ability 缺少 trigger" % tid)
		if not ["team_buff", "summon", "heal", "extra_attacks", "armor_pierce"].has(String(ability_cfg.get("type", ""))):
			errors.append("%s ability type 未知：%s" % [tid, str(ability_cfg.get("type", ""))])
		seen_abilities[trigger] = int(seen_abilities.get(trigger, 0)) + 1
		for mod in (t as Dictionary).get("command_modifiers", []):
			if not bool(Contracts.validate_modifier(mod).get("ok", false)):
				errors.append("%s command_modifier 非法" % tid)
	var required := ["talent_marshal", "talent_ranger", "talent_guardian", "talent_summoner", "talent_banner", "talent_berserker"]
	for tid in required:
		if talent(tid).is_empty():
			errors.append("缺少设计目标人才：" + tid)
	if all_talents().size() > 0:
		# 能力类型不能全部相同（避免只改名字）
		var types := {}
		for t in all_talents():
			types[String(((t as Dictionary).get("ability", {}) as Dictionary).get("type", ""))] = true
		if types.size() < 3:
			errors.append("人才能力类型过少（%d），需要差异化" % types.size())
	return {"ok": errors.is_empty(), "errors": errors, "talents": all_talents().size()}

## 人才主动技能转成 DSH1 skills[] 条目（由 DSH1 执行）。
func active_combat_skills(talent_id: String) -> Array:
	var out: Array = []
	for sid in (talent(talent_id).get("active_skills", []) as Array):
		var defined: Dictionary = _p().skill(String(sid))
		var combat: Variant = defined.get("combat", null)
		if typeof(combat) == TYPE_DICTIONARY:
			var entry: Dictionary = (combat as Dictionary).duplicate(true)
			entry["skill_id"] = String(sid)
			out.append(entry)
	return out
