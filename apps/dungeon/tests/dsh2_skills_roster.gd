extends SceneTree
## DSH2 Phase 1：兵种职业技能触发 + 装备/饰品修正 + 名册生成 + 自动编队。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_skills_roster.gd

const Party = preload("res://core/party/party_rules.gd")
const Skills = preload("res://core/party/skill_rules.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var p := Party.new()
	var s := Skills.new()

	# 兵种技能触发
	var shield := s.create_state("skill_shield_wall")
	var sw := s.handle_event(shield, {"type": "battle_start"})
	check(bool(sw.triggered) and int(sw.effects[0].modifier.value) == 3, "盾墙开场防御 +3")
	check(bool(Contracts.validate_modifier(sw.effects[0].modifier).ok), "盾墙修正合法")

	var militia := s.create_state("skill_militia_brace")
	var mb := s.handle_event(militia, {"type": "damaged"})
	check(bool(mb.triggered) and int(mb.effects[0].modifier.value) == 1, "民兵受击后防御 +1")

	var sword := s.create_state("skill_sword_double")
	var sd := s.handle_event(sword, {"type": "attack"})
	check(bool(sd.triggered) and String(sd.effects[0].type) == "extra_attack", "快剑触发额外攻击")

	var volley := s.create_state("skill_volley_shot")
	s.handle_event(volley, {"type": "turn_start"})
	var v1 := s.handle_event(volley, {"type": "attack"})
	check(bool(v1.triggered) and is_equal_approx(float(v1.effects[0].modifier.value), 1.5), "齐射 1.5 倍伤害")
	# 冷却：3 回合内（turn - last < 3）不再触发
	s.handle_event(volley, {"type": "turn_start"})
	var v2 := s.handle_event(volley, {"type": "attack"})
	check(not bool(v2.triggered) and String(v2.get("reason", "")) == "cooldown", "齐射冷却中不触发")
	for i in 2:
		s.handle_event(volley, {"type": "turn_start"})
	var v3 := s.handle_event(volley, {"type": "attack"})
	check(bool(v3.triggered), "冷却结束后再次触发")

	var spear := s.create_state("skill_spear_wall")
	var sp := s.handle_event(spear, {"type": "attack"})
	check(bool(sp.triggered) and String(sp.effects[0].modifier.stat) == "armor_pierce", "枪阵无视 20% 防御")

	var healer := s.create_state("skill_heal_light")
	s.handle_event(healer, {"type": "turn_start"})
	s.handle_event(healer, {"type": "turn_start"})
	var h1 := s.handle_event(healer, {"type": "turn_start"})
	check(bool(h1.triggered) and int(h1.effects[0].amount) == 12, "微光治疗 12 点")
	check(s.handle_event(healer, {"type": "turn_start"}).triggered == false, "治疗冷却中")

	# 装备/饰品效果汇总
	var items := p.items()
	var acc_ids: Array = []
	for iid in items:
		if String((items[iid] as Dictionary).get("kind", "")) == "accessory":
			acc_ids.append(iid)
	var acc_mods := p.equipment_modifiers([acc_ids[0]], items)
	check(bool(acc_mods.ok) and (acc_mods.modifiers as Array).size() >= 1, "饰品修正可汇总")
	check(bool(Contracts.validate_modifier(acc_mods.modifiers[0]).ok), "饰品修正合法")
	var frag := ""
	for iid in items:
		if String((items[iid] as Dictionary).get("kind", "")) == "fragment":
			frag = iid
	check(not bool(p.equipment_modifiers([frag], items).ok), "碎片不提供装备修正")

	# 名册生成：确定性 + 唯一身份 + 混合年龄
	var roster_a := p.generate_roster(12345, 12)
	var roster_b := p.generate_roster(12345, 12)
	check(roster_a.size() == 12, "生成 12 名士兵")
	check(JSON.stringify(roster_a) == JSON.stringify(roster_b), "同种子生成结果一致")
	var indexed := p.index_soldiers(roster_a)
	check(bool(indexed.ok), "生成名册通过公共契约: %s" % str(indexed.errors))
	var stages := {}
	for soldier in roster_a:
		stages[String(soldier.age_stage)] = true
	check(stages.size() >= 2, "名册含多种年龄阶段")
	check(String(roster_a[0].profession_id) != String(roster_a[1].profession_id), "名册职业有混合")

	# 自动编队：只收成年健康，最多 9 队
	var adults := 0
	for soldier in roster_a:
		if String(soldier.age_stage) == "adult" and bool(soldier.is_alive):
			adults += 1
	var auto := p.auto_form_party(indexed.soldiers, "talent_marshal")
	check(bool(auto.ok), "自动编队成功")
	check((auto.squads as Array).size() <= 9, "自动编队不超过 9 队")
	var total := 0
	for squad in auto.squads:
		total += int(squad.alive_count)
	check(total == adults, "自动编队覆盖全部可战成年人（%d/%d）" % [total, adults])
	check(bool(p.validate_party(auto.squads, indexed.soldiers).ok), "自动编队阵容合法")

	# 带装备修正的战力预估
	var sample_squad: Dictionary = auto.squads[0]
	var base_power := p.power_estimate(sample_squad)
	var mod_power := p.power_estimate_with_modifiers(sample_squad, acc_mods.modifiers)
	check(mod_power >= 0 and base_power > 0, "带装备修正战力可计算")

	print("dsh2_skills_roster: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
