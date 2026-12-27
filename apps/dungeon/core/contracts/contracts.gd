extends RefCounted
## 地下城公共数据契约 v1（维护：DSH6；见 docs/01、02、03）。
## 全部结构均为可 JSON 序列化的 Dictionary，字段名、类型、枚举集中定义在这里。
## 校验函数一律返回 {"ok": bool, "errors": Array[String]}；空 errors 即通过。
## 不依赖任何 UI 节点，可无界面测试。


const SCHEMA_VERSION := 1
const SAVE_SCHEMA_VERSION := 1
const MODES := ["dungeon", "infinite"]
const CONTROL_MODES := ["manual", "auto"]
const AGE_STAGES := ["child", "adult", "elder"]
const HEALTH_STATUSES := ["healthy", "injured", "dead"]
const BATTLE_RESULTS := ["win", "lose", "draw", "timeout"]
const RUN_STATUSES := ["in_progress", "awaiting_choice", "in_battle", "paused", "retreated", "defeated", "cleared", "awaiting_settlement", "settled"]
## cleared=副本通关；ended=无限模式主动结束；retreated=主动撤退；defeated=战斗失败（仍有存活）；wiped=全军覆没
const EXPEDITION_RESULTS := ["cleared", "ended", "retreated", "defeated", "wiped"]
## 效果持续范围（来源追踪；执行由战斗模块负责）
const SCOPES := ["this_attack", "this_battle", "this_expedition", "this_generation", "permanent"]
const REWARD_KINDS := ["resource", "material", "soldier_experience", "barracks_experience", "fragment", "equipment", "accessory", "permanent"]
const ITEM_KINDS := ["material", "equipment", "accessory", "fragment"]
const RARITIES := ["common", "uncommon", "rare", "epic", "legendary"]
const REWARD_SOURCES := ["stage", "elite", "boss", "first_clear", "repeat_clear", "event", "infinite_depth", "bonus"]
const MAX_SQUADS_PER_REQUEST := 9
const MAX_PARTY_SOLDIERS := 500
## 阵型位置：3 行 × 3 列 = 0..8（前排居中优先，具体解释由 DSH1/DSH5 共同约定）
const FORMATION_POSITIONS := 9
## 年龄阶段按“月”判定，与桌面王国 2.1 一致：<192 幼年；192..719 成年；>=720 老年
const AGE_CHILD_MAX := 191
const AGE_ADULT_MAX := 719

static func result(errors: Array) -> Dictionary:
	return {"ok": errors.is_empty(), "errors": errors}

static func is_whole(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value))

static func is_stable_id(value: Variant) -> bool:
	if not (value is String) or (value as String).is_empty():
		return false
	for ch in (value as String):
		if not ((ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_"):
			return false
	return not (value as String).begins_with("_")

static func age_stage_for(age_months: int) -> String:
	if age_months <= AGE_CHILD_MAX:
		return "child"
	if age_months <= AGE_ADULT_MAX:
		return "adult"
	return "elder"

static func validate_soldier(s: Variant) -> Dictionary:
	var e: Array = []
	if not s is Dictionary:
		return result(["SoldierData 必须是 Dictionary"])
	for key in ["soldier_id", "profession_id"]:
		if not is_stable_id(s.get(key)):
			e.append(key + " 必须是稳定ID")
	if not is_whole(s.get("age")) or int(s.get("age", -1)) < 0:
		e.append("age 必须为非负整数（月）")
	if not AGE_STAGES.has(s.get("age_stage")):
		e.append("age_stage 必须是 child/adult/elder")
	if not is_whole(s.get("level")) or int(s.get("level", 0)) < 1:
		e.append("level 必须为 ≥1 的整数")
	for key in ["experience", "lifetime_experience"]:
		if not is_whole(s.get(key)) or int(s.get(key, -1)) < 0:
			e.append(key + " 必须为非负整数")
	if not HEALTH_STATUSES.has(s.get("health_status")):
		e.append("health_status 必须是 healthy/injured/dead")
	if not s.get("equipment_ids") is Array:
		e.append("equipment_ids 必须是 Array")
	if not s.get("traits") is Array:
		e.append("traits 必须是 Array")
	if not s.get("is_alive") is bool:
		e.append("is_alive 必须是 bool")
	if s.get("is_alive") is bool and s.get("health_status") is String and bool(s.get("is_alive")) == (str(s.get("health_status")) == "dead"):
		e.append("is_alive 与 health_status=dead 不一致")
	return result(e)

static func validate_squad(q: Variant) -> Dictionary:
	var e: Array = []
	if not q is Dictionary:
		return result(["SquadData 必须是 Dictionary"])
	for key in ["squad_id", "profession_id"]:
		if not is_stable_id(q.get(key)):
			e.append(key + " 必须是稳定ID")
	for key in ["soldier_ids", "skill_ids", "equipment_ids"]:
		if not q.get(key) is Array:
			e.append(key + " 必须是 Array")
	var ids: Array = q.get("soldier_ids") if q.get("soldier_ids") is Array else []
	var seen := {}
	for sid in ids:
		if not is_stable_id(sid):
			e.append("soldier_ids 含非法ID：" + str(sid))
		if seen.has(sid):
			e.append("soldier_ids 重复：" + str(sid))
		seen[sid] = true
	for key in ["initial_count", "alive_count", "injured_count", "dead_count", "formation_position"]:
		if not is_whole(q.get(key)) or int(q.get(key, -1)) < 0:
			e.append(key + " 必须为非负整数")
	if e.is_empty():
		if int(q.initial_count) != ids.size():
			e.append("initial_count 必须等于 soldier_ids 数量")
		if int(q.initial_count) != int(q.alive_count) + int(q.dead_count):
			e.append("initial_count 必须 = alive_count + dead_count")
		if int(q.injured_count) > int(q.alive_count):
			e.append("injured_count 不能超过 alive_count（负伤仍计存活）")
		if int(q.formation_position) >= FORMATION_POSITIONS:
			e.append("formation_position 超出阵型范围（0..%d）" % (FORMATION_POSITIONS - 1))
	if not q.get("base_stats") is Dictionary:
		e.append("base_stats 必须是 Dictionary")
	if not q.get("modifiers") is Array:
		e.append("modifiers 必须是 Array")
	return result(e)

static func validate_talent(t: Variant) -> Dictionary:
	var e: Array = []
	if not t is Dictionary:
		return result(["TalentData 必须是 Dictionary"])
	if not is_stable_id(t.get("talent_id")):
		e.append("talent_id 必须是稳定ID")
	if not t.get("name") is String:
		e.append("name 必须是 String")
	if not is_whole(t.get("level")) or int(t.get("level", -1)) < 0:
		e.append("level 必须为非负整数")
	if not t.get("role") is String:
		e.append("role 必须是 String")
	for key in ["traits", "active_skills", "passive_skills", "command_modifiers", "automation_capabilities"]:
		if not t.get(key) is Array:
			e.append(key + " 必须是 Array")
	if not t.get("battle_status") is Dictionary:
		e.append("battle_status 必须是 Dictionary")
	return result(e)

static func validate_modifier(m: Variant) -> Dictionary:
	var e: Array = []
	if not m is Dictionary:
		return result(["ModifierData 必须是 Dictionary"])
	if not is_stable_id(m.get("modifier_id")):
		e.append("modifier_id 必须是稳定ID")
	for key in ["source", "stat", "description"]:
		if not m.get(key) is String or str(m.get(key)).is_empty():
			e.append(key + " 必须是非空 String")
	if not SCOPES.has(m.get("scope")):
		e.append("scope 必须是 " + "/".join(SCOPES))
	if not ["add", "mul", "set"].has(m.get("op", "add")):
		e.append("op 必须是 add/mul/set")
	if not (is_whole(m.get("value")) or (m.get("value") is float and is_finite(m.get("value")))):
		e.append("value 必须是有限数字")
	return result(e)

static func validate_item(it: Variant) -> Dictionary:
	var e: Array = []
	if not it is Dictionary:
		return result(["ItemData 必须是 Dictionary"])
	if not is_stable_id(it.get("item_id")):
		e.append("item_id 必须是稳定ID")
	if not it.get("name") is String:
		e.append("name 必须是 String")
	if not ITEM_KINDS.has(it.get("kind")):
		e.append("kind 必须是 " + "/".join(ITEM_KINDS))
	if not RARITIES.has(it.get("rarity", "common")):
		e.append("rarity 必须是 " + "/".join(RARITIES))
	if not it.get("stackable", true) is bool:
		e.append("stackable 必须是 bool")
	if not it.get("effects", []) is Array:
		e.append("effects 必须是 Array")
	if not it.get("description") is String:
		e.append("description 必须是 String")
	return result(e)

static func validate_status_effect(st: Variant) -> Dictionary:
	var e: Array = []
	if not st is Dictionary:
		return result(["StatusEffectData 必须是 Dictionary"])
	for key in ["effect_id", "name", "kind", "description", "source"]:
		if not st.get(key) is String or str(st.get(key)).is_empty():
			e.append(key + " 必须是非空 String")
	if not is_whole(st.get("duration")) or int(st.get("duration", -1)) < 0:
		e.append("duration 必须为非负整数")
	if not is_whole(st.get("stacks", 1)) or int(st.get("stacks", 0)) < 1:
		e.append("stacks 必须为 ≥1 的整数")
	if not st.get("modifiers", []) is Array:
		e.append("modifiers 必须是 Array")
	return result(e)

static func validate_skill(sk: Variant) -> Dictionary:
	var e: Array = []
	if not sk is Dictionary:
		return result(["SkillData 必须是 Dictionary"])
	for key in ["skill_id", "name"]:
		if not is_stable_id(sk.get(key)) and key == "skill_id":
			e.append("skill_id 必须是稳定ID")
		if not sk.get(key) is String or str(sk.get(key)).is_empty():
			e.append(key + " 必须是非空 String")
	if not is_whole(sk.get("cooldown")) or int(sk.get("cooldown", -1)) < 0:
		e.append("cooldown 必须为非负整数")
	if not sk.get("targeting") is String:
		e.append("targeting 必须是 String")
	if not sk.get("effects") is Array:
		e.append("effects 必须是 Array")
	if not sk.get("description") is String:
		e.append("description 必须是 String")
	return result(e)

static func validate_paradox(p: Variant) -> Dictionary:
	var e: Array = []
	if not p is Dictionary:
		return result(["ParadoxData 必须是 Dictionary"])
	if not is_stable_id(p.get("paradox_id")):
		e.append("paradox_id 必须是稳定ID")
	for key in ["name", "description"]:
		if not p.get(key) is String:
			e.append(key + " 必须是 String")
	if not p.get("effect_ids", []) is Array:
		e.append("effect_ids 必须是 Array")
	return result(e)

static func validate_blessing(b: Variant) -> Dictionary:
	var e: Array = []
	if not b is Dictionary:
		return result(["BlessingData 必须是 Dictionary"])
	if not is_stable_id(b.get("blessing_id")):
		e.append("blessing_id 必须是稳定ID")
	if not b.get("name") is String:
		e.append("name 必须是 String")
	if not RARITIES.has(b.get("rarity", "common")):
		e.append("rarity 必须是 " + "/".join(RARITIES))
	if not b.get("modifiers", []) is Array:
		e.append("modifiers 必须是 Array")
	if not b.get("description") is String:
		e.append("description 必须是 String")
	return result(e)

static func validate_reward(r: Variant) -> Dictionary:
	var e: Array = []
	if not r is Dictionary:
		return result(["RewardData 必须是 Dictionary"])
	if not is_stable_id(r.get("reward_id")):
		e.append("reward_id 必须是稳定ID")
	if not REWARD_KINDS.has(r.get("kind")):
		e.append("kind 必须是 " + "/".join(REWARD_KINDS))
	if not is_stable_id(r.get("target_id")):
		e.append("target_id 必须是稳定ID")
	if not is_whole(r.get("amount")) or int(r.get("amount", -1)) < 0:
		e.append("amount 必须为非负整数")
	if not REWARD_SOURCES.has(r.get("source")):
		e.append("source 必须是 " + "/".join(REWARD_SOURCES))
	return result(e)

static func validate_battle_request(r: Variant) -> Dictionary:
	var e: Array = []
	if not r is Dictionary:
		return result(["BattleRequest 必须是 Dictionary"])
	for key in ["battle_id", "expedition_id", "stage_id"]:
		if not is_stable_id(r.get(key)):
			e.append(key + " 必须是稳定ID")
	for key in ["friendly_units", "enemy_units", "active_modifiers"]:
		if not r.get(key) is Array:
			e.append(key + " 必须是 Array")
	for side in ["friendly_units", "enemy_units"]:
		if r.get(side) is Array:
			for entry in r[side]:
				if not entry is Dictionary or not is_stable_id(entry.get("unit_id")) or not is_whole(entry.get("count")):
					e.append(side + " 条目必须含稳定 unit_id 与非负整数 count")
					break
	if r.get("friendly_units") is Array and r["friendly_units"].is_empty():
		e.append("friendly_units 不能为空")
	if not r.get("formation") is Dictionary:
		e.append("formation 必须是 Dictionary")
	if not r.get("battlefield_config") is Dictionary:
		e.append("battlefield_config 必须是 Dictionary")
	if not is_whole(r.get("random_seed")):
		e.append("random_seed 必须是整数")
	return result(e)

static func validate_battle_result(r: Variant) -> Dictionary:
	var e: Array = []
	if not r is Dictionary:
		return result(["BattleResult 必须是 Dictionary"])
	if not is_stable_id(r.get("battle_id")):
		e.append("battle_id 必须是稳定ID")
	if not BATTLE_RESULTS.has(r.get("result")):
		e.append("result 必须是 " + "/".join(BATTLE_RESULTS))
	if not is_whole(r.get("duration")) or int(r.get("duration", -1)) < 0:
		e.append("duration 必须为非负整数")
	for key in ["surviving_units", "dead_soldier_ids", "injured_soldier_ids", "defeated_enemies", "triggered_effects", "event_log"]:
		if not r.get(key) is Array:
			e.append(key + " 必须是 Array")
	for key in ["talent_status", "remaining_health", "damage_statistics", "reward_facts"]:
		if not r.get(key) is Dictionary:
			e.append(key + " 必须是 Dictionary")
	var dead: Array = r.get("dead_soldier_ids") if r.get("dead_soldier_ids") is Array else []
	var injured: Array = r.get("injured_soldier_ids") if r.get("injured_soldier_ids") is Array else []
	var seen := {}
	for sid in dead:
		if not is_stable_id(sid):
			e.append("dead_soldier_ids 含非法ID")
		if seen.has(sid):
			e.append("dead_soldier_ids 重复：" + str(sid))
		seen[sid] = true
	for sid in injured:
		if not is_stable_id(sid):
			e.append("injured_soldier_ids 含非法ID")
		if seen.has(sid):
			e.append("士兵同时出现在 dead 与 injured：" + str(sid))
		seen[sid] = true
	return result(e)

static func validate_expedition_request(r: Variant) -> Dictionary:
	var e: Array = []
	if not r is Dictionary:
		return result(["ExpeditionRequest 必须是 Dictionary"])
	if not is_whole(r.get("schema_version")) or int(r.get("schema_version", -1)) != SCHEMA_VERSION:
		e.append("schema_version 不兼容：需要 %d，收到 %s" % [SCHEMA_VERSION, str(r.get("schema_version"))])
	for key in ["expedition_id", "kingdom_id", "generation_id", "dungeon_id"]:
		if not is_stable_id(r.get(key)):
			e.append(key + " 必须是稳定ID")
	if not MODES.has(r.get("mode")):
		e.append("mode 必须是 " + "/".join(MODES))
	if not CONTROL_MODES.has(r.get("control_mode")):
		e.append("control_mode 必须是 " + "/".join(CONTROL_MODES))
	if not r.get("start_checkpoint_id", "") is String:
		e.append("start_checkpoint_id 必须是 String（可空）")
	if not is_whole(r.get("start_stage")) or int(r.get("start_stage", 0)) < 1:
		e.append("start_stage 必须为 ≥1 的整数")
	if not is_whole(r.get("random_seed")):
		e.append("random_seed 必须是整数")
	var party: Array = r.get("party") if r.get("party") is Array else []
	if not r.get("party") is Array or party.is_empty():
		e.append("party 必须是非空 Array")
	if party.size() > MAX_SQUADS_PER_REQUEST:
		e.append("队伍小队数超过上限 %d" % MAX_SQUADS_PER_REQUEST)
	var total := 0
	var squad_ids := {}
	for squad in party:
		var sq := validate_squad(squad)
		if not sq.ok:
			e.append_array(sq.errors)
		if squad is Dictionary:
			if squad_ids.has(squad.get("squad_id")):
				e.append("squad_id 重复：" + str(squad.get("squad_id")))
			squad_ids[squad.get("squad_id")] = true
			if squad.get("soldier_ids") is Array:
				total += squad["soldier_ids"].size()
	if total > MAX_PARTY_SOLDIERS:
		e.append("出征士兵总数超过上限 %d" % MAX_PARTY_SOLDIERS)
	for key in ["talents", "equipment", "accessories", "building_modifiers", "research_modifiers", "permanent_modifiers"]:
		if not r.get(key) is Array:
			e.append(key + " 必须是 Array")
	if r.get("talents") is Array:
		for tid in r["talents"]:
			if not is_stable_id(tid):
				e.append("talents 含非法ID：" + str(tid))
	if not r.get("supplies") is Dictionary:
		e.append("supplies 必须是 Dictionary")
	elif r.get("supplies") is Dictionary:
		for key in r["supplies"]:
			if not is_whole(r["supplies"][key]) or int(r["supplies"][key]) < 0:
				e.append("supplies.%s 必须是非负整数" % str(key))
	for key in ["building_modifiers", "research_modifiers", "permanent_modifiers"]:
		if r.get(key) is Array:
			for mod in r[key]:
				var mv := validate_modifier(mod)
				if not mv.ok:
					e.append_array(mv.errors)
	return result(e)

## 与花名册/职业表交叉校验（DSH6 的远征服务在开始远征前调用）。
## soldiers: {soldier_id: SoldierData}；allowed_professions: 职业 ID 数组。
## 额外检查：士兵存在、不在多个小队重复、已成年且存活、职业合法、阵型位置不重复、人数不超上限。
static func validate_request_against_roster(request: Dictionary, soldiers: Dictionary, allowed_professions: Array) -> Dictionary:
	var e: Array = []
	var party: Array = request.get("party", []) if request.get("party") is Array else []
	if party.size() > MAX_SQUADS_PER_REQUEST:
		e.append("超出队伍小队数上限 %d" % MAX_SQUADS_PER_REQUEST)
	var seen_soldier := {}
	var seen_squad := {}
	var seen_pos := {}
	for squad in party:
		if not squad is Dictionary:
			continue
		var sid := str(squad.get("squad_id", ""))
		if seen_squad.has(sid):
			e.append("squad_id 重复：" + sid)
		seen_squad[sid] = true
		var pos := int(squad.get("formation_position", -1))
		if seen_pos.has(pos):
			e.append("阵型位置重复：%d" % pos)
		seen_pos[pos] = true
		if not allowed_professions.has(squad.get("profession_id")):
			e.append("非法职业：" + str(squad.get("profession_id")))
		for soldier_id in (squad.get("soldier_ids", []) as Array):
			if not soldiers.has(soldier_id):
				e.append("不存在的士兵ID：" + str(soldier_id))
				continue
			if seen_soldier.has(soldier_id):
				e.append("同一士兵同时属于多个小队：" + str(soldier_id))
			seen_soldier[soldier_id] = true
			var soldier: Dictionary = soldiers[soldier_id]
			if not bool(soldier.get("is_alive", false)):
				e.append("士兵已阵亡不能出征：" + str(soldier_id))
			elif str(soldier.get("health_status", "")) != "healthy":
				e.append("士兵负伤未愈不能出征：" + str(soldier_id))
			var stage := str(soldier.get("age_stage", ""))
			if stage != "adult":
				e.append("未成年人或老年人不得参战（%s，%s）" % [str(soldier_id), stage])
			if str(soldier.get("profession_id", "")) != str(squad.get("profession_id", "")):
				e.append("士兵职业与小队职业不一致：" + str(soldier_id))
	if seen_soldier.size() > MAX_PARTY_SOLDIERS:
		e.append("出征士兵总数超过上限 %d" % MAX_PARTY_SOLDIERS)
	return result(e)

static func validate_expedition_state(s: Variant) -> Dictionary:
	var e: Array = []
	if not s is Dictionary:
		return result(["ExpeditionState 必须是 Dictionary"])
	if not is_stable_id(s.get("expedition_id")):
		e.append("expedition_id 必须是稳定ID")
	for key in ["dungeon_id", "mode", "control_mode"]:
		if not s.get(key) is String:
			e.append(key + " 必须是 String")
	if not is_whole(s.get("current_stage")) or int(s.get("current_stage", 0)) < 1:
		e.append("current_stage 必须为 ≥1 的整数")
	if not is_whole(s.get("highest_stage")) or int(s.get("highest_stage", 0)) < 1:
		e.append("highest_stage 必须为 ≥1 的整数")
	if not s.get("last_checkpoint", "") is String:
		e.append("last_checkpoint 必须是 String（可空）")
	if not s.get("current_party") is Array:
		e.append("current_party 必须是 Array")
	for key in ["temporary_modifiers", "pending_rewards", "encounter_history", "battle_history", "pending_choices"]:
		if not s.get(key) is Array:
			e.append(key + " 必须是 Array")
	for key in ["remaining_supplies", "carried_items", "consumed_items", "random_state"]:
		if not s.get(key) is Dictionary:
			e.append(key + " 必须是 Dictionary")
	if not RUN_STATUSES.has(s.get("run_status")):
		e.append("run_status 必须是 " + "/".join(RUN_STATUSES))
	return result(e)

static func validate_expedition_result(r: Variant) -> Dictionary:
	var e: Array = []
	if not r is Dictionary:
		return result(["ExpeditionResult 必须是 Dictionary"])
	if not is_stable_id(r.get("expedition_id")):
		e.append("expedition_id 必须是稳定ID")
	if not EXPEDITION_RESULTS.has(r.get("result")):
		e.append("result 必须是 " + "/".join(EXPEDITION_RESULTS))
	for key in ["start_stage", "end_stage", "highest_stage", "elapsed_time"]:
		if not is_whole(r.get(key)) or int(r.get(key, -1)) < 0:
			e.append(key + " 必须是非负整数")
	for key in ["checkpoint_progress", "consumed_resources", "remaining_supplies", "earned_resources", "earned_materials", "earned_fragments", "soldier_experience", "threat_changes"]:
		if not r.get(key) is Dictionary:
			e.append(key + " 必须是 Dictionary")
	for key in ["surviving_soldier_ids", "dead_soldier_ids", "injured_soldier_ids", "earned_equipment", "permanent_rewards", "history_records"]:
		if not r.get(key) is Array:
			e.append(key + " 必须是 Array")
	if not is_whole(r.get("barracks_experience")) or int(r.get("barracks_experience", -1)) < 0:
		e.append("barracks_experience 必须为非负整数")
	if not is_stable_id(r.get("settlement_id")):
		e.append("settlement_id 必须是稳定ID")
	return result(e)

## 便捷：把校验结果压成一行，便于日志/测试。
static func summary(check: Dictionary) -> String:
	if bool(check.get("ok", false)):
		return "ok"
	return "；".join(check.get("errors", []))
