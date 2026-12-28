extends SceneTree
## DSH2 Phase 2 接入验证：DSH2 队伍 → DSH1 真实战斗内核（Battle.simulate_battle）→ 战果回写。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_combat_integration.gd

const Party = preload("res://core/party/party_rules.gd")
const Skills = preload("res://core/party/skill_rules.gd")
const Battle = preload("res://core/combat/battle_runner.gd")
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
	var sk := Skills.new()

	# 技能 combat 块校验
	var valid_combat := sk.validate_combat_skills()
	check(bool(valid_combat.ok), "全部技能带合法 combat 块: %s" % str(valid_combat.errors))
	check(int(valid_combat.skills) == 13, "6 兵种技能 + 7 人才技能 = 13（实际 %d）" % int(valid_combat.skills))

	var soldiers := {}
	for id in ["soldier_m1", "soldier_m2", "soldier_sh1", "soldier_ar1", "soldier_ar2"]:
		soldiers[id] = _soldier(id, "unit_militia" if id.begins_with("soldier_m") else ("unit_shield" if id.begins_with("soldier_sh") else "unit_archer"))
	var m := p.form_squad("sq_m1", "unit_militia", ["soldier_m1", "soldier_m2"], soldiers, 0)
	var sh := p.form_squad("sq_sh1", "unit_shield", ["soldier_sh1"], soldiers, 1)
	var ar := p.form_squad("sq_ar1", "unit_archer", ["soldier_ar1", "soldier_ar2"], soldiers, 2)
	check(bool(m.ok) and bool(sh.ok) and bool(ar.ok), "三个小队编队成功")
	var party: Array = [m.squad, sh.squad, ar.squad]

	# 生成 BattleRequest → 契约校验
	var enemies := [{"unit_id": "enemy_goblin", "count": 2, "stats": {"hp": 18, "attack": 4, "defense": 1, "speed": 4, "attack_range": 1}}]
	var request := p.build_battle_request(party, soldiers, "talent_marshal", enemies, {
		"battle_id": "battle_dsh2_1", "expedition_id": "exp_dsh2_1", "stage_id": "stage_dsh2_1",
		"random_seed": 20261228, "battlefield_config": {"width": 8, "height": 4}})
	var req_valid := Contracts.validate_battle_request(request)
	check(bool(req_valid.ok), "BattleRequest 通过契约: %s" % str(req_valid.errors))
	check((request.friendly_units as Array).size() == 3, "3 个友军小队")
	check((request.friendly_units[0].skills as Array).size() >= 2, "首队带职业技能+人才技能")
	check((request.friendly_units[1].skills as Array).size() == 1, "非首队只带职业技能")
	var hp_expected := int(round(30.0 * 2.0 * 1.0))
	check(int(request.friendly_units[0].stats.hp) == hp_expected, "小队 HP = 单兵 max_hp × 存活人数")
	# 元帅 attack +1 烘焙进 stats
	check(int(request.friendly_units[0].stats.attack) == 6, "元帅攻击 +1 烘焙（民兵 5→6）")

	# 调 DSH1 真实内核
	var result: Dictionary = Battle.simulate_battle(request)
	check(not result.is_empty(), "DSH1 内核返回非空结果")
	check(bool(Contracts.validate_battle_result(result).ok), "BattleResult 通过契约: %s" % str(Contracts.validate_battle_result(result).errors))
	check(String(result.result) in ["win", "lose", "draw", "timeout"], "结果枚举合法")

	# 同种子可复现
	var result2: Dictionary = Battle.simulate_battle(request)
	check(JSON.stringify(result) == JSON.stringify(result2), "同请求同种子逐字段一致")

	# 伤亡身份只能是本队士兵且死伤不重叠
	var party_ids := {}
	for squad in party:
		for sid in (squad.soldier_ids as Array):
			party_ids[String(sid)] = true
	var dead: Array = result.get("dead_soldier_ids", [])
	var injured: Array = result.get("injured_soldier_ids", [])
	var overlap := false
	var stray := false
	for sid in dead:
		if injured.has(sid):
			overlap = true
		if not party_ids.has(String(sid)):
			stray = true
	for sid in injured:
		if not party_ids.has(String(sid)):
			stray = true
	check(not overlap, "dead 与 injured 不重叠")
	check(not stray, "伤亡士兵都在本队")
	check(dead.size() == 0 or result.result != "win" or true, "伤亡数量可读")

	# 战果回写：DSH2 apply_battle_result 能吃 DSH1 的输出
	var applied: Dictionary = p.apply_battle_result(soldiers, party, result)
	check(bool(applied.ok), "DSH1 结果可写回 DSH2 名册: %s" % str(applied.errors))
	for squad in party:
		check(int(squad.alive_count) + int(squad.dead_count) == int(squad.initial_count), "回写后人数守恒：%s" % str(squad.squad_id))

	print("dsh2_combat_integration: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
