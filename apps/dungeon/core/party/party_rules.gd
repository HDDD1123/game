extends RefCounted
## DSH2 小队、兵种与军事人才（Phase 1 独立数据与规则）。
## 只读 data/units/、data/talents/ 与 data/items/items.json；不改公共契约、不写存档。
## 所有函数返回 Dictionary（ok/errors/...），不依赖 UI 与真实战斗内核。

const Contracts = preload("res://core/contracts/contracts.gd")

const UNITS_PATH := "res://data/units/professions.json"
const SKILLS_PATH := "res://data/units/skills.json"
const TALENTS_PATH := "res://data/talents/talents.json"
const ITEMS_PATH := "res://data/items/items.json"
const MAX_SQUADS := 9
const MAX_SOLDIERS := 500
const MAX_ACCESSORIES_PER_SOLDIER := 1
const MAX_EQUIPMENT_PER_SOLDIER := 2

var _cache: Dictionary = {}

func _load_json(path: String) -> Dictionary:
	if _cache.has(path):
		return _cache[path]
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	_cache[path] = parsed
	return parsed

func professions() -> Array:
	return (_load_json(UNITS_PATH).get("professions", []) as Array)

func prof_skills() -> Array:
	return (_load_json(SKILLS_PATH).get("skills", []) as Array)

func talents() -> Array:
	return (_load_json(TALENTS_PATH).get("talents", []) as Array)

func talent_skills() -> Array:
	return (_load_json(TALENTS_PATH).get("talent_skills", []) as Array)

func items() -> Dictionary:
	var result := {}
	for item in _load_json(ITEMS_PATH).get("items", []):
		result[String((item as Dictionary).get("item_id", ""))] = item
	return result

func profession(profession_id: String) -> Dictionary:
	for p in professions():
		if String((p as Dictionary).get("profession_id", "")) == profession_id:
			return p
	return {}

func skill(skill_id: String) -> Dictionary:
	for s in prof_skills():
		if String((s as Dictionary).get("skill_id", "")) == skill_id:
			return s
	for s in talent_skills():
		if String((s as Dictionary).get("skill_id", "")) == skill_id:
			return s
	return {}

func talent(talent_id: String) -> Dictionary:
	for t in talents():
		if String((t as Dictionary).get("talent_id", "")) == talent_id:
			return t
	return {}

## 数据自检：6 职业、6+ 人才、技能引用、ModifierData 合法。
func validate_data() -> Dictionary:
	var errors: Array = []
	var prof_ids := {}
	for p in professions():
		var pid := String((p as Dictionary).get("profession_id", ""))
		if pid.is_empty():
			errors.append("职业缺少 profession_id")
			continue
		if prof_ids.has(pid):
			errors.append("职业 ID 重复：" + pid)
		prof_ids[pid] = true
		for key in ["max_hp", "attack", "defense", "speed", "attack_range", "attack_interval"]:
			if not (p as Dictionary).has(key):
				errors.append("%s 缺少 %s" % [pid, key])
		for sid in (p as Dictionary).get("skills", []):
			if skill(String(sid)).is_empty():
				errors.append("%s 引用不存在的技能：%s" % [pid, str(sid)])
		for target in (p as Dictionary).get("promotable_to", []):
			if not prof_ids.has(String(target)) and profession(String(target)).is_empty():
				errors.append("%s 转职目标不存在：%s" % [pid, str(target)])
	if profession_count() != 6:
		errors.append("职业数量应为 6（实际 %d）" % profession_count())
	var talent_ids := {}
	for t in talents():
		var tid := String((t as Dictionary).get("talent_id", ""))
		if tid.is_empty():
			errors.append("人才缺少 talent_id")
			continue
		if talent_ids.has(tid):
			errors.append("人才 ID 重复：" + tid)
		talent_ids[tid] = true
		var validated := Contracts.validate_talent(t)
		if not bool(validated.get("ok", false)):
			for message in validated.get("errors", []):
				errors.append("%s：%s" % [tid, str(message)])
		for mod in (t as Dictionary).get("command_modifiers", []):
			var mv := Contracts.validate_modifier(mod)
			if not bool(mv.get("ok", false)):
				errors.append("%s 的 ModifierData 非法：%s" % [tid, str(mv.get("errors", []))])
		for sid in (t as Dictionary).get("active_skills", []) + (t as Dictionary).get("passive_skills", []):
			if skill(String(sid)).is_empty():
				errors.append("%s 引用不存在的技能：%s" % [tid, str(sid)])
	if talent_ids.size() < 6:
		errors.append("人才数量至少 6（实际 %d）" % talent_ids.size())
	return {"ok": errors.is_empty(), "errors": errors, "professions": prof_ids.size(), "talents": talent_ids.size()}

func profession_count() -> int:
	return professions().size()

## 士兵名单索引（按 soldier_id），逐条用公共契约校验。
func index_soldiers(soldiers: Array) -> Dictionary:
	var result := {"ok": true, "errors": [], "soldiers": {}}
	var seen := {}
	for s in soldiers:
		var v := Contracts.validate_soldier(s)
		if not bool(v.get("ok", false)):
			for message in v.get("errors", []):
				result.errors.append(str(message))
			result.ok = false
			continue
		var sid := String((s as Dictionary).get("soldier_id", ""))
		if seen.has(sid):
			result.errors.append("士兵 ID 重复：" + sid)
			result.ok = false
			continue
		seen[sid] = true
		result.soldiers[sid] = (s as Dictionary).duplicate(true)
	return result

## 组队：按职业把士兵编成一个小队（SquadData）。
func form_squad(squad_id: String, profession_id: String, soldier_ids: Array, soldiers: Dictionary, position: int = 0) -> Dictionary:
	var errors: Array = []
	if not Contracts.is_stable_id(squad_id):
		errors.append("squad_id 非法")
	if profession(profession_id).is_empty():
		errors.append("未知职业：" + profession_id)
	if soldier_ids.is_empty():
		errors.append("小队至少 1 人")
	if soldier_ids.size() > MAX_SOLDIERS:
		errors.append("小队人数超过上限")
	var seen := {}
	var alive := 0
	var injured := 0
	for raw in soldier_ids:
		var sid := String(raw)
		if seen.has(sid):
			errors.append("士兵重复：" + sid)
			continue
		seen[sid] = true
		if not soldiers.has(sid):
			errors.append("不存在的士兵：" + sid)
			continue
		var s: Dictionary = soldiers[sid]
		if not bool(s.get("is_alive", false)) or String(s.get("health_status", "")) == "dead":
			errors.append("阵亡士兵不能编队：" + sid)
			continue
		if String(s.get("health_status", "")) == "injured":
			errors.append("负伤士兵不能编队：" + sid)
			continue
		if String(s.get("age_stage", "")) != "adult":
			errors.append("仅成年人可参战：" + sid)
			continue
		if String(s.get("profession_id", "")) != profession_id:
			errors.append("士兵职业与小队不一致：" + sid)
			continue
		alive += 1
	var prof := profession(profession_id)
	var squad := {
		"squad_id": squad_id,
		"profession_id": profession_id,
		"soldier_ids": seen.keys(),
		"initial_count": seen.size(),
		"alive_count": alive,
		"injured_count": injured,
		"dead_count": seen.size() - alive,
		"formation_position": position,
		"base_stats": {
			"max_hp": int(prof.get("max_hp", 0)),
			"attack": int(prof.get("attack", 0)),
			"defense": int(prof.get("defense", 0)),
			"speed": int(prof.get("speed", 0)),
			"attack_range": int(prof.get("attack_range", 1)),
			"attack_interval": float(prof.get("attack_interval", 1.0)),
		},
		"modifiers": [],
		"skill_ids": (prof.get("skills", []) as Array).duplicate(),
		"equipment_ids": [],
	}
	if errors.is_empty():
		var check: Dictionary = Contracts.validate_squad(squad)
		if not bool(check.get("ok", false)):
			errors.append_array(check.get("errors", []))
	return {"ok": errors.is_empty(), "errors": errors, "squad": squad}

## 整队校验：请求内小队数、阵位、职业白名单、不重复分配与年龄/健康限制。
func validate_party(party: Array, soldiers: Dictionary) -> Dictionary:
	var allowed: Array = []
	for p in professions():
		allowed.append(String((p as Dictionary).get("profession_id", "")))
	var request := {"party": party}
	var result := Contracts.validate_request_against_roster(request, soldiers, allowed)
	var errors: Array = (result.get("errors", []) as Array).duplicate()
	if party.size() > MAX_SQUADS:
		errors.append("小队数超过 %d" % MAX_SQUADS)
	for squad in party:
		var v := Contracts.validate_squad(squad)
		if not bool(v.get("ok", false)):
			errors.append_array(v.get("errors", []))
		for sid in (squad as Dictionary).get("soldier_ids", []):
			var s: Dictionary = soldiers.get(String(sid), {})
			if not s.is_empty() and String(s.get("health_status", "")) == "injured":
				errors.append("负伤士兵不能出征：" + str(sid))
	return {"ok": errors.is_empty(), "errors": errors}

## 战力预估：人数 × 单体战力 + 防御/射程/速度权重；带人才修饰时线性叠加。
func power_estimate(squad: Dictionary, talent_id: String = "") -> int:
	var base: Dictionary = squad.get("base_stats", {})
	var count := int(squad.get("alive_count", 0))
	var unit_power := float(base.get("attack", 0)) * 2.0 + float(base.get("max_hp", 0)) * 0.5 + float(base.get("defense", 0)) * 1.2 + float(base.get("speed", 0)) * 0.8 + float(base.get("attack_range", 1)) * 1.5
	var total := unit_power * float(count)
	if not talent_id.is_empty():
		var t := talent(talent_id)
		for mod in (t.get("command_modifiers", []) as Array):
			var m: Dictionary = mod
			var scope := String(m.get("scope", ""))
			if scope in ["this_expedition", "this_generation", "permanent"]:
				var stat := String(m.get("stat", ""))
				var op := String(m.get("op", "add"))
				var value := float(m.get("value", 0))
				var stat_weight := _stat_weight(stat)
				if op == "add":
					total += value * stat_weight * float(count)
				elif op == "mul":
					total *= value
	return int(round(total))

func _stat_weight(stat: String) -> float:
	match stat:
		"attack": return 2.0
		"max_hp", "hp": return 0.5
		"defense": return 1.2
		"speed": return 0.8
		"attack_range": return 1.5
		"heal": return 1.0
		_: return 0.5

## 拆队：把一个小队按人数拆成两个，人数与身份守恒。
func split_squad(squad: Dictionary, keep_count: int, new_squad_id: String, new_position: int) -> Dictionary:
	var ids: Array = (squad.get("soldier_ids", []) as Array).duplicate()
	if keep_count < 1 or keep_count >= ids.size():
		return {"ok": false, "errors": ["拆分人数必须在 1 与 %d 之间" % (ids.size() - 1)]}
	if not Contracts.is_stable_id(new_squad_id):
		return {"ok": false, "errors": ["new_squad_id 非法"]}
	var first: Dictionary = (squad as Dictionary).duplicate(true)
	first["soldier_ids"] = ids.slice(0, keep_count)
	first["initial_count"] = keep_count
	first["alive_count"] = keep_count
	first["injured_count"] = 0
	first["dead_count"] = 0
	var second: Dictionary = (squad as Dictionary).duplicate(true)
	second["squad_id"] = new_squad_id
	second["soldier_ids"] = ids.slice(keep_count, ids.size())
	second["initial_count"] = ids.size() - keep_count
	second["alive_count"] = ids.size() - keep_count
	second["injured_count"] = 0
	second["dead_count"] = 0
	second["formation_position"] = new_position
	var errors: Array = []
	if int(first.formation_position) == new_position:
		errors.append("拆分后阵位重复")
	if int(first.initial_count) + int(second.initial_count) != ids.size():
		errors.append("拆队后人数不守恒")
	return {"ok": errors.is_empty(), "errors": errors, "squads": [first, second]}

## 合并：两个同职业小队合并（阵位以第一个为准）。
func merge_squads(first: Dictionary, second: Dictionary, merged_id: String) -> Dictionary:
	var errors: Array = []
	if String(first.get("profession_id", "")) != String(second.get("profession_id", "")):
		errors.append("不同职业不能合并")
	var ids: Array = (first.get("soldier_ids", []) as Array) + (second.get("soldier_ids", []) as Array)
	var merged: Dictionary = (first as Dictionary).duplicate(true)
	merged["squad_id"] = merged_id
	merged["soldier_ids"] = ids
	merged["initial_count"] = int(first.get("initial_count", 0)) + int(second.get("initial_count", 0))
	merged["alive_count"] = int(first.get("alive_count", 0)) + int(second.get("alive_count", 0))
	merged["injured_count"] = int(first.get("injured_count", 0)) + int(second.get("injured_count", 0))
	merged["dead_count"] = int(first.get("dead_count", 0)) + int(second.get("dead_count", 0))
	if ids.size() > MAX_SOLDIERS:
		errors.append("合并后超过人数上限")
	return {"ok": errors.is_empty(), "errors": errors, "squad": merged}

## 应用战斗结果：只按 dead/injured 列表与实际参战士兵结算；同一士兵不会同时死伤。
## xp_per_level 阶梯：每级所需经验 = level * 100。
func apply_battle_result(soldiers: Dictionary, squads: Array, result: Dictionary) -> Dictionary:
	var errors: Array = []
	var dead_ids: Array = ((result.get("dead_soldier_ids", []) as Array) as Array).duplicate()
	var injured_ids: Array = ((result.get("injured_soldier_ids", []) as Array) as Array).duplicate()
	var party_ids := {}
	for squad in squads:
		for sid in (squad as Dictionary).get("soldier_ids", []):
			party_ids[String(sid)] = true
	for sid in dead_ids:
		if injured_ids.has(sid):
			errors.append("同一士兵同时判死与负伤：" + str(sid))
		if not party_ids.has(String(sid)):
			errors.append("死亡士兵不在本队：" + str(sid))
	for sid in injured_ids:
		if not party_ids.has(String(sid)):
			errors.append("负伤士兵不在本队：" + str(sid))
	var updates: Dictionary = {}
	for sid in party_ids:
		var s: Dictionary = (soldiers.get(sid, {}) as Dictionary).duplicate(true)
		if s.is_empty():
			continue
		if dead_ids.has(sid):
			s["health_status"] = "dead"
			s["is_alive"] = false
		elif injured_ids.has(sid):
			s["health_status"] = "injured"
		var xp_gain := _xp_gain(result, s)
		s["experience"] = int(s.get("experience", 0)) + xp_gain
		s["lifetime_experience"] = int(s.get("lifetime_experience", 0)) + xp_gain
		while int(s.get("experience", 0)) >= int(s.get("level", 1)) * 100:
			s["experience"] = int(s["experience"]) - int(s.get("level", 1)) * 100
			s["level"] = int(s.get("level", 1)) + 1
		updates[sid] = s
		soldiers[sid] = s
	# 同步小队计数
	for squad in squads:
		var q: Dictionary = squad
		var alive := 0
		var dead := 0
		var injured := 0
		for sid in (q.get("soldier_ids", []) as Array):
			var s2: Dictionary = soldiers.get(String(sid), {})
			if s2.is_empty():
				continue
			if not bool(s2.get("is_alive", true)) or String(s2.get("health_status", "")) == "dead":
				dead += 1
			else:
				alive += 1
				if String(s2.get("health_status", "")) == "injured":
					injured += 1
		q["alive_count"] = alive
		q["dead_count"] = dead
		q["injured_count"] = injured
	return {"ok": errors.is_empty(), "errors": errors, "soldiers": updates, "squads": squads}

func _xp_gain(result: Dictionary, s: Dictionary) -> int:
	var base := int(result.get("xp_per_soldier", 0))
	if String(result.get("result", "")) == "win":
		base += 20
	elif String(result.get("result", "")) == "timeout" or String(result.get("result", "")) == "draw":
		base += 5
	# 人才经验加成在队伍层做（由 talent_rules 注入 multiplier）
	return int(base)

## 转职：仅 unit_militia 可转，转职后不可逆。
func promote(soldier: Dictionary, new_profession_id: String) -> Dictionary:
	var current := String(soldier.get("profession_id", ""))
	var prof := profession(current)
	if prof.is_empty():
		return {"ok": false, "errors": ["未知职业：" + current]}
	if current != "unit_militia":
		return {"ok": false, "errors": ["职业不可逆：%s 不能转职" % current]}
	var targets: Array = prof.get("promotable_to", [])
	if not targets.has(new_profession_id):
		return {"ok": false, "errors": ["%s 不能转为 %s" % [current, new_profession_id]]}
	if profession(new_profession_id).is_empty():
		return {"ok": false, "errors": ["未知转职目标：" + new_profession_id]}
	var updated: Dictionary = (soldier as Dictionary).duplicate(true)
	updated["profession_id"] = new_profession_id
	return {"ok": true, "errors": [], "soldier": updated, "fact": "profession_promoted:%s:%s" % [current, new_profession_id]}

## 退役：老年士兵退役时把经验转为兵站经验（接口，只返回换算值）。
func retirement_experience(soldier: Dictionary, ratio: float = 0.5) -> Dictionary:
	if String(soldier.get("age_stage", "")) != "elder":
		return {"ok": false, "errors": ["只有老年人可退役"]}
	var converted := int(floor(float(soldier.get("lifetime_experience", 0)) * ratio))
	var updated: Dictionary = (soldier as Dictionary).duplicate(true)
	updated["is_alive"] = false
	updated["health_status"] = "dead"
	return {"ok": true, "errors": [], "barracks_experience": converted, "soldier": updated,
		"fact": "retired_to_barracks:%d" % converted}

## 装备与饰品：按 item kind 校验，每人最多 2 件装备、1 件饰品。
func validate_equipment(soldier: Dictionary, item_ids: Array, all_items: Dictionary) -> Dictionary:
	var errors: Array = []
	var equip := 0
	var accessory := 0
	var equip_ids: Array = []
	var accessory_ids: Array = []
	for raw in item_ids:
		var iid := String(raw)
		if not all_items.has(iid):
			errors.append("不存在的物品：" + iid)
			continue
		var kind := String((all_items[iid] as Dictionary).get("kind", ""))
		if kind == "equipment":
			equip += 1
			equip_ids.append(iid)
		elif kind == "accessory":
			accessory += 1
			accessory_ids.append(iid)
		else:
			errors.append("物品 %s 不能装备（kind=%s）" % [iid, kind])
	if equip > MAX_EQUIPMENT_PER_SOLDIER:
		errors.append("每人最多 %d 件装备" % MAX_EQUIPMENT_PER_SOLDIER)
	if accessory > MAX_ACCESSORIES_PER_SOLDIER:
		errors.append("每人最多 %d 件饰品" % MAX_ACCESSORIES_PER_SOLDIER)
	return {"ok": errors.is_empty(), "errors": errors, "equipment_ids": equip_ids, "accessory_ids": accessory_ids,
		"soldier_id": String(soldier.get("soldier_id", ""))}

## 阵容保存：只保留重建所需字段，稳定顺序。
func save_party(squads: Array) -> Array:
	var out: Array = []
	for squad in squads:
		var q: Dictionary = squad
		out.append({
			"squad_id": q.get("squad_id", ""),
			"profession_id": q.get("profession_id", ""),
			"soldier_ids": (q.get("soldier_ids", []) as Array).duplicate(),
			"formation_position": q.get("formation_position", 0),
			"equipment_ids": (q.get("equipment_ids", []) as Array).duplicate(),
		})
	return out

func load_party(saved: Array, soldiers: Dictionary) -> Dictionary:
	var errors: Array = []
	var squads: Array = []
	for entry in saved:
		var e: Dictionary = entry
		var formed := form_squad(String(e.get("squad_id", "")), String(e.get("profession_id", "")), e.get("soldier_ids", []), soldiers, int(e.get("formation_position", 0)))
		if not bool(formed.get("ok", false)):
			errors.append_array(formed.get("errors", []))
			continue
		squads.append(formed.squad)
	var check: Dictionary = validate_party(squads, soldiers)
	if not bool(check.get("ok", false)):
		errors.append_array(check.get("errors", []))
	return {"ok": errors.is_empty(), "errors": errors, "squads": squads}


## 生成模拟士兵名册（确定性：同 seed 同结果，唯一身份，混合职业与年龄）。
func generate_roster(seed_value: int, count: int = 10) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var prof_ids: Array = []
	for prof in professions():
		prof_ids.append(String((prof as Dictionary).get("profession_id", "")))
	var out: Array = []
	for index in count:
		var pid := String(prof_ids[index % prof_ids.size()])
		if index % 4 == 3 and prof_ids.size() > 1:
			pid = "unit_militia"
		var age := 200 + int(rng.randi_range(0, 480))
		if index == 0:
			age = 100
		elif index == 1:
			age = 780
		out.append({
			"soldier_id": "soldier_g_%04d" % (index + 1),
			"age": age,
			"age_stage": Contracts.age_stage_for(age),
			"profession_id": pid,
			"level": 1 + int(rng.randi_range(0, 2)),
			"experience": int(rng.randi_range(0, 60)),
			"lifetime_experience": int(rng.randi_range(0, 200)),
			"health_status": "healthy",
			"equipment_ids": [],
			"traits": [],
			"is_alive": true,
		})
	return out

## 装备/饰品效果汇总：返回所有合法 ModifierData（数值加成由 DSH1/DSH6 执行）。
func equipment_modifiers(item_ids: Array, all_items: Dictionary) -> Dictionary:
	var errors: Array = []
	var mods: Array = []
	var seen := {}
	for raw in item_ids:
		var iid := String(raw)
		if not all_items.has(iid):
			errors.append("不存在的物品：" + iid)
			continue
		if seen.has(iid):
			continue
		seen[iid] = true
		var item: Dictionary = all_items[iid]
		if not ["equipment", "accessory"].has(String(item.get("kind", ""))):
			errors.append("物品 %s 不能装备" % iid)
			continue
		for mod in (item.get("effects", []) as Array):
			var valid: Dictionary = Contracts.validate_modifier(mod)
			if bool(valid.get("ok", false)):
				mods.append((mod as Dictionary).duplicate(true))
			else:
				errors.append("物品 %s 的修正非法：%s" % [iid, str(valid.get("errors", []))])
	return {"ok": errors.is_empty(), "errors": errors, "modifiers": mods}

## 带额外修正的战力预估（装备/饰品）。
func power_estimate_with_modifiers(squad: Dictionary, modifiers: Array) -> int:
	var base := power_estimate(squad)
	var count := int(squad.get("alive_count", 0))
	var total := float(base)
	for mod in modifiers:
		var m: Dictionary = mod
		if not ["this_expedition", "this_generation", "permanent", "this_battle"].has(String(m.get("scope", ""))):
			continue
		var stat := String(m.get("stat", ""))
		var weight := _stat_weight(stat)
		var value := float(m.get("value", 0))
		if String(m.get("op", "add")) == "add":
			total += value * weight * float(count)
		elif String(m.get("op", "mul")) == "mul":
			total *= maxf(0.0, value)
	return int(round(total))

## 自动编队偏好（人才 auto_expedition 用）：成年健康士兵按职业分组、按等级降序，最多 9 队。
func auto_form_party(soldiers: Dictionary, talent_id: String = "") -> Dictionary:
	var by_prof := {}
	for sid in soldiers:
		var s: Dictionary = soldiers[sid]
		if not bool(s.get("is_alive", false)) or String(s.get("health_status", "")) != "healthy":
			continue
		if String(s.get("age_stage", "")) != "adult":
			continue
		var pid := String(s.get("profession_id", ""))
		if not by_prof.has(pid):
			by_prof[pid] = []
		by_prof[pid].append(s)
	var profs: Array = by_prof.keys()
	profs.sort()
	var squads: Array = []
	var position := 0
	for pid in profs:
		var list: Array = by_prof[pid]
		list.sort_custom(func(a, b): return int(a.get("level", 1)) > int(b.get("level", 1)))
		var ids: Array = []
		for s2 in list:
			ids.append(String((s2 as Dictionary).get("soldier_id", "")))
		var per_squad := 8
		var chunk := 0
		var part := 0
		while chunk < ids.size() and squads.size() < MAX_SQUADS:
			var take: Array = ids.slice(chunk, mini(chunk + per_squad, ids.size()))
			var sq := form_squad("sq_auto_%s_%d" % [str(pid).trim_prefix("unit_"), part], String(pid), take, soldiers, position)
			if bool(sq.get("ok", false)):
				squads.append(sq.squad)
				position += 1
				part += 1
			chunk += take.size()
	return {"ok": true, "errors": [], "squads": squads, "talent_id": talent_id}

## 按 DSH1 约定生成 friendly_units：stats.hp = 整支小队血量总和，等级成长 1+0.1×(avg_level-1)。
## 人才指挥修正（this_expedition 的 add/mul）烘焙进 stats；人才主动技能只挂在首个（阵位最小）小队。
func friendly_units(party: Array, soldiers: Dictionary, talent_id: String = "") -> Array:
	var talent_rules = preload("res://core/party/talent_rules.gd").new()
	var ordered: Array = (party as Array).duplicate(true)
	ordered.sort_custom(func(a, b): return int(a.get("formation_position", 0)) < int(b.get("formation_position", 0)))
	var out: Array = []
	for index in ordered.size():
		var squad: Dictionary = ordered[index]
		if int(squad.get("alive_count", 0)) <= 0:
			continue
		var prof := profession(String(squad.get("profession_id", "")))
		var alive_ids: Array = []
		var total_level := 0
		for sid in (squad.get("soldier_ids", []) as Array):
			var s: Dictionary = soldiers.get(String(sid), {})
			if s.is_empty() or not bool(s.get("is_alive", true)) or String(s.get("health_status", "")) == "dead":
				continue
			alive_ids.append(String(sid))
			total_level += int(s.get("level", 1))
		if alive_ids.is_empty():
			continue
		var avg_level := float(total_level) / float(alive_ids.size())
		var scale := 1.0 + 0.10 * (avg_level - 1.0)
		var hp := float(prof.get("max_hp", 30)) * float(alive_ids.size()) * scale
		var attack := float(prof.get("attack", 5)) * scale
		var defense := float(prof.get("defense", 1))
		var speed := float(prof.get("speed", 4))
		var attack_range := float(prof.get("attack_range", 1))
		# 烘焙人才指挥修正（只处理 this_expedition 的 add / mul）
		for mod in talent_rules.command_modifiers(talent_id):
			if String((mod as Dictionary).get("scope", "")) != "this_expedition":
				continue
			var stat := String((mod as Dictionary).get("stat", ""))
			var op := String((mod as Dictionary).get("op", "add"))
			var value := float((mod as Dictionary).get("value", 0))
			match stat:
				"attack":
					if op == "add": attack += value
					elif op == "mul": attack *= value
				"defense":
					if op == "add": defense += value
					elif op == "mul": defense *= value
				"speed":
					if op == "add": speed += value
					elif op == "mul": speed *= value
				"attack_range":
					if op == "add": attack_range += value
				"max_hp", "hp":
					if op == "add": hp += value * float(alive_ids.size())
					elif op == "mul": hp *= value
		var skills: Array = []
		var skill_rules = preload("res://core/party/skill_rules.gd").new()
		for sid in (prof.get("skills", []) as Array):
			var combat: Dictionary = skill_rules.combat_skill(String(sid))
			if not combat.is_empty():
				skills.append(combat)
		if index == 0 and not talent_id.is_empty():
			var talent_skills_list: Array = talent_rules.active_combat_skills(talent_id)
			# 与职业技能同 skill_id 冲突时去重
			var have := {}
			for sk in skills:
				have[String((sk as Dictionary).get("skill_id", ""))] = true
			for sk2 in talent_skills_list:
				if not have.has(String((sk2 as Dictionary).get("skill_id", ""))):
					skills.append(sk2)
		out.append({
			"unit_id": String(squad.get("squad_id", "")),
			"squad_id": String(squad.get("squad_id", "")),
			"profession_id": String(squad.get("profession_id", "")),
			"count": alive_ids.size(),
			"soldier_ids": alive_ids,
			"stats": {"hp": int(round(hp)), "attack": int(round(attack)), "defense": int(round(defense)),
				"speed": int(round(speed)), "attack_range": int(round(attack_range))},
			"skills": skills,
			"modifiers": talent_rules.command_modifiers(talent_id),
		})
	return out

## 完整 BattleRequest（DSH2 输出；DSH6 也可直接用）。enemy_units 由 DSH3/DSH4 提供。
func build_battle_request(party: Array, soldiers: Dictionary, talent_id: String, enemy_units: Array, meta: Dictionary) -> Dictionary:
	var friendly := friendly_units(party, soldiers, talent_id)
	var positions := {}
	for squad in party:
		positions[String((squad as Dictionary).get("squad_id", ""))] = int((squad as Dictionary).get("formation_position", 0))
	var request := {
		"battle_id": String(meta.get("battle_id", "battle_1")),
		"expedition_id": String(meta.get("expedition_id", "exp_1")),
		"stage_id": String(meta.get("stage_id", "stage_1")),
		"friendly_units": friendly,
		"enemy_units": (enemy_units as Array).duplicate(true),
		"formation": {"positions": positions},
		"battlefield_config": (meta.get("battlefield_config", {"width": 8, "height": 4}) as Dictionary).duplicate(true),
		"active_modifiers": (meta.get("active_modifiers", []) as Array).duplicate(true),
		"random_seed": int(meta.get("random_seed", 1)),
	}
	return request
