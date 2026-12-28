extends SceneTree
## DSH2 Phase 1：用公共契约生成 BattleRequest 并与 DSH6 的请求校验对接。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_battle_request.gd

const Party = preload("res://core/party/party_rules.gd")
const Talents = preload("res://core/party/talent_rules.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _soldier(id: String, prof: String) -> Dictionary:
	return {"soldier_id": id, "age": 300, "age_stage": "adult", "profession_id": prof,
		"level": 1, "experience": 0, "lifetime_experience": 0, "health_status": "healthy",
		"equipment_ids": [], "traits": [], "is_alive": true}

func _initialize() -> void:
	var p := Party.new()
	var t := Talents.new()
	var soldiers := {}
	for id in ["soldier_m1", "soldier_m2", "soldier_sh1", "soldier_ar1"]:
		soldiers[id] = _soldier(id, "unit_militia" if id.begins_with("soldier_m") else ("unit_shield" if id.begins_with("soldier_sh") else "unit_archer"))
	var m := p.form_squad("sq_m1", "unit_militia", ["soldier_m1", "soldier_m2"], soldiers, 0)
	var sh := p.form_squad("sq_sh1", "unit_shield", ["soldier_sh1"], soldiers, 1)
	var ar := p.form_squad("sq_ar1", "unit_archer", ["soldier_ar1"], soldiers, 2)
	check(bool(m.ok) and bool(sh.ok) and bool(ar.ok), "三个小队编队成功")

	var squads: Array = [m.squad, sh.squad, ar.squad]
	var with_talent := t.apply_command_modifiers(squads, "talent_marshal")
	check(bool(with_talent.ok), "元帅修正注入成功")

	# 组 BattleRequest
	var friendly_units: Array = []
	for squad in with_talent.squads:
		var q: Dictionary = squad
		var stats: Dictionary = (q.get("base_stats", {}) as Dictionary).duplicate(true)
		friendly_units.append({
			"unit_id": q.squad_id,
			"profession_id": q.profession_id,
			"squad_id": q.squad_id,
			"count": int(q.alive_count),
			"soldier_ids": q.soldier_ids,
			"stats": stats,
			"modifiers": q.modifiers,
		})
	var request := {
		"battle_id": "battle_test_1",
		"expedition_id": "exp_test_1",
		"stage_id": "stage_test_1",
		"friendly_units": friendly_units,
		"enemy_units": [{"unit_id": "enemy_goblin_1", "count": 3, "stats": {"max_hp": 20, "attack": 4, "defense": 1, "speed": 4, "attack_range": 1}}],
		"formation": {"positions": [{"squad_id": "sq_m1", "position": 0}, {"squad_id": "sq_sh1", "position": 1}, {"squad_id": "sq_ar1", "position": 2}]},
		"battlefield_config": {"width": 9, "height": 9},
		"active_modifiers": t.command_modifiers("talent_marshal"),
		"random_seed": 20261228,
	}
	var valid := Contracts.validate_battle_request(request)
	check(bool(valid.ok), "BattleRequest 通过公共契约: %s" % str(valid.errors))
	check(friendly_units.size() == 3, "3 个友方单位条目")
	check(int(friendly_units[0].count) == 2, "小队棋子 count 等于存活人数")
	check((friendly_units[0].soldier_ids as Array).size() == 2, "保留真实士兵身份")
	check((friendly_units[0].modifiers as Array).size() == 1, "小队带人才修正")

	# 请求级名单校验：出征请求里的 party 与士兵名单对齐
	var roster_request := {"party": squads}
	var roster_valid := Contracts.validate_request_against_roster(roster_request, soldiers, p.professions().map(func(x): return x["profession_id"]))
	check(bool(roster_valid.ok), "出征请求通过名单校验: %s" % str(roster_valid.errors))
	# 儿童混入被拒
	var soldier_child: Dictionary = _soldier("soldier_child", "unit_militia")
	soldier_child.age = 120
	soldier_child.age_stage = "child"
	var soldiers2 := soldiers.duplicate(true)
	soldiers2["soldier_child"] = soldier_child
	var bad := p.form_squad("sq_child", "unit_militia", ["soldier_child"], soldiers2)
	check(not bool(bad.ok), "儿童不能编入出征小队")

	print("dsh2_battle_request: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
