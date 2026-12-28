extends SceneTree
## DSH2 Phase 1：军事人才能力（模拟战斗事件触发）+ 指挥修正注入。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_talent_events.gd

const Talents = preload("res://core/party/talent_rules.gd")
const Party = preload("res://core/party/party_rules.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var t := Talents.new()
	var p := Party.new()

	# 元帅：开场全军攻击 +1
	var st := t.create_state("talent_marshal")
	var wrong := t.handle_event(st, {"type": "attack"})
	check(not bool(wrong.triggered), "元帅攻击事件不触发")
	var r := t.handle_event(st, {"type": "battle_start"})
	check(bool(r.triggered) and String(r.kind) == "team_buff", "元帅开场触发团队增益")
	check(bool(Contracts.validate_modifier(r.effects[0].modifier).ok), "元帅修正 ModifierData 合法")
	check(int(r.effects[0].modifier.value) == 1 and String(r.effects[0].modifier.stat) == "attack", "元帅 +1 攻击")

	# 神射手：攻击事件额外 2 次追击，最多 2 次触发
	var ranger := t.create_state("talent_ranger")
	var r1 := t.handle_event(ranger, {"type": "attack"})
	check(bool(r1.triggered) and int(r1.effects[0].count) == 2, "神射手攻击追射 2 次")
	var r2 := t.handle_event(ranger, {"type": "attack"})
	check(bool(r2.triggered), "神射手第 2 次仍触发")
	var r3 := t.handle_event(ranger, {"type": "attack"})
	check(not bool(r3.triggered) and String(r3.get("reason", "")) == "trigger_limit", "神射手超过 2 次不再触发")

	# 重甲统领：开场防御 +2
	var guardian := t.create_state("talent_guardian")
	var g := t.handle_event(guardian, {"type": "battle_start"})
	check(bool(g.triggered) and int(g.effects[0].modifier.value) == 2 and String(g.effects[0].modifier.stat) == "defense", "重甲统领 +2 防御")

	# 亡灵法师：友军阵亡召唤骷髅，最多 3 次
	var summoner := t.create_state("talent_summoner")
	var count := 0
	for i in 4:
		var s := t.handle_event(summoner, {"type": "ally_death"})
		if bool(s.triggered):
			count += 1
	check(count == 3, "亡灵法师最多召唤 3 次（实际 %d）" % count)
	check((summoner.summons as Array).size() == 3, "召唤列表 3 只")
	check(String(summoner.summons[0].unit_id) == "summon_skeleton", "召唤物为骷髅")

	# 圣职者：每回合回复 3
	var banner := t.create_state("talent_banner")
	for i in 3:
		t.handle_event(banner, {"type": "turn_start"})
	check(int(banner.heal_total) == 9, "圣职者 3 回合共回复 9")

	# 学士：开场无视 15% 防御
	var scholar := t.create_state("talent_scholar")
	var sc := t.handle_event(scholar, {"type": "battle_start"})
	check(bool(sc.triggered) and int(sc.effects[0].modifier.value) == 15 and String(sc.effects[0].modifier.stat) == "armor_pierce", "学士无视 15% 防御")

	# 狂战领主：生命低于 50% 才触发，每场一次
	var berserker := t.create_state("talent_berserker")
	var no_trigger := t.handle_event(berserker, {"type": "hp_below", "hp_ratio": 0.8})
	check(not bool(no_trigger.triggered) and String(no_trigger.get("reason", "")) == "threshold_not_met", "狂战高于 50% 不触发")
	var trigger := t.handle_event(berserker, {"type": "hp_below", "hp_ratio": 0.4})
	check(bool(trigger.triggered) and int(trigger.effects[0].modifier.value) == 3, "狂战低于 50% 全队攻击 +3")
	var again := t.handle_event(berserker, {"type": "hp_below", "hp_ratio": 0.2})
	check(not bool(again.triggered), "狂战每场只触发一次")

	# 指挥修正注入小队
	var squad := p.form_squad("sq_m1", "unit_militia", ["soldier_a1", "soldier_a2"], {
		"soldier_a1": {"soldier_id": "soldier_a1", "age": 300, "age_stage": "adult", "profession_id": "unit_militia", "level": 1, "experience": 0, "lifetime_experience": 0, "health_status": "healthy", "equipment_ids": [], "traits": [], "is_alive": true},
		"soldier_a2": {"soldier_id": "soldier_a2", "age": 300, "age_stage": "adult", "profession_id": "unit_militia", "level": 1, "experience": 0, "lifetime_experience": 0, "health_status": "healthy", "equipment_ids": [], "traits": [], "is_alive": true},
	})
	check(bool(squad.ok), "测试小队编队成功")
	var injected := t.apply_command_modifiers([squad.squad], "talent_marshal")
	check(bool(injected.ok) and (injected.squads[0].modifiers as Array).size() == 1, "元帅修正注入小队 modifiers")
	var duplicate := t.apply_command_modifiers(injected.squads, "talent_marshal")
	check((duplicate.squads[0].modifiers as Array).size() == 1, "重复注入不会叠加")

	print("dsh2_talent_events: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
