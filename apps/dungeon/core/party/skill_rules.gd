extends RefCounted
## DSH2 兵种职业技能触发规则（Phase 1，模拟战斗事件可测）。
## 技能数据来自 data/units/skills.json；只产出 ModifierData / 事件结果，执行归 DSH1。

const Party = preload("res://core/party/party_rules.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var _party: RefCounted = null

func _p() -> RefCounted:
	if _party == null:
		_party = Party.new()
	return _party

func all_skills() -> Array:
	return _p().prof_skills()

func skill(skill_id: String) -> Dictionary:
	return _p().skill(skill_id)

## 新建技能状态：turn 计数用于冷却。
func create_state(skill_id: String) -> Dictionary:
	return {"skill_id": skill_id, "turn": 0, "last_trigger_turn": -99, "triggers": 0, "log": []}

## 处理一条模拟战斗事件，返回触发的效果（ModifierData 或 heal 值）。
func handle_event(state: Dictionary, event: Dictionary, context: Dictionary = {}) -> Dictionary:
	var sid := String(state.get("skill_id", ""))
	var defined := skill(sid)
	if defined.is_empty():
		return {"ok": false, "errors": ["未知技能：" + sid], "triggered": false, "state": state}
	if String(event.get("type", "")) == "turn_start":
		state.turn = int(state.get("turn", 0)) + 1
	var want := String(defined.get("trigger", "")).trim_prefix("on_")
	if want != String(event.get("type", "")):
		return {"ok": true, "errors": [], "triggered": false, "state": state}
	var cooldown := int(defined.get("cooldown", 0))
	var turn := int(state.get("turn", 0))
	var last := int(state.get("last_trigger_turn", -99))
	# 冷却：两次触发之间至少隔 cooldown 个回合（cooldown=0 表示每次都可触发）
	if cooldown > 0 and last >= 0 and turn - last < cooldown:
		return {"ok": true, "errors": [], "triggered": false, "reason": "cooldown", "state": state}
	var effects: Array = []
	for effect_cfg in (defined.get("effects", []) as Array):
		var e: Dictionary = effect_cfg
		var stat := String(e.get("stat", ""))
		if stat == "heal":
			effects.append({"type": "heal", "amount": int(e.get("value", 0))})
			continue
		if stat == "extra_attack":
			effects.append({"type": "extra_attack", "count": int(e.get("value", 0))})
			continue
		var mod := {
			"modifier_id": "mod_%s_%s" % [sid, stat],
			"source": sid,
			"scope": "this_attack" if int(e.get("duration", 0)) == 0 else "this_battle",
			"stat": stat,
			"op": String(e.get("op", "add")),
			"value": e.get("value", 0),
			"description": defined.get("description", ""),
		}
		var valid := Contracts.validate_modifier(mod)
		if not bool(valid.get("ok", false)):
			return {"ok": false, "errors": valid.get("errors", []), "triggered": false, "state": state}
		effects.append({"type": "modifier", "modifier": mod, "duration": int(e.get("duration", 0))})
	state.last_trigger_turn = turn
	state.triggers = int(state.get("triggers", 0)) + 1
	(state.log as Array).append("%s@%d" % [sid, turn])
	return {"ok": true, "errors": [], "triggered": true, "effects": effects, "state": state}

## 转成 DSH1 BattleRequest 的 skills[] 条目：{skill_id, cooldown_ms, targeting, effects}。
func combat_skill(skill_id: String) -> Dictionary:
	var defined: Dictionary = skill(skill_id)
	if defined.is_empty():
		return {}
	var combat: Variant = defined.get("combat", null)
	if typeof(combat) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = (combat as Dictionary).duplicate(true)
	out["skill_id"] = skill_id
	return out

## 全部兵种/人才技能都带 combat 块，targeting 与 effect 类型符合 DSH1 约定。
func validate_combat_skills() -> Dictionary:
	var errors: Array = []
	var targetings := ["self", "enemy_nearest", "enemy_lowest_hp", "enemy_highest_threat", "all_enemies", "all_allies", "random_enemy", "lowest_hp_ally"]
	var effect_types := ["damage", "heal", "shield", "dot", "control", "summon", "revive", "cleanse", "status"]
	var all_skills: Array = (_p().prof_skills() as Array) + (_p().talent_skills() as Array)
	var active_count := 0
	for entry in all_skills:
		var sid := String((entry as Dictionary).get("skill_id", ""))
		if sid.begins_with("passive_"):
			continue
		active_count += 1
		var combat: Variant = (entry as Dictionary).get("combat", null)
		if typeof(combat) != TYPE_DICTIONARY:
			errors.append("技能缺少 combat 块：" + sid)
			continue
		if not targetings.has(String(combat.get("targeting", ""))):
			errors.append("%s targeting 非法：%s" % [sid, str(combat.get("targeting", ""))])
		for e in (combat.get("effects", []) as Array):
			if not effect_types.has(String((e as Dictionary).get("type", ""))):
				errors.append("%s 效果类型非法：%s" % [sid, str((e as Dictionary).get("type", ""))])
	return {"ok": errors.is_empty(), "errors": errors, "skills": active_count}
