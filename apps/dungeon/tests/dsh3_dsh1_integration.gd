extends SceneTree
## DSH3 × 真实 DSH1 内核（接口包 b042046）验收。
## 两类实证：
## 1) Adapter 数据转换后直接交给 DSH1 原生 Battle.simulate_battle / CombatEngine（无 DSH3 扩展钩子）；
## 2) Bridge 创建真实 DSH1 CombatEngine 并由公开 hooks 执行 DSH3 八条悖论（不修改 core/combat/）。

const Contracts = preload("res://core/contracts/contracts.gd")
const CombatEngine = preload("res://core/combat/combat_engine.gd")
const Battle = preload("res://core/combat/battle_runner.gd")
const Adapter = preload("res://core/enemies/dsh1_adapter.gd")
const Bridge = preload("res://core/enemies/dsh1_bridge.gd")
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _ally(unit_id: String, hp: float, attack: float, defense: float = 0.0, speed: float = 5.0, atk_range: int = 1, extra: Dictionary = {}) -> Dictionary:
	var entry := {"unit_id": unit_id, "count": 1, "stats": {"hp": hp, "attack": attack, "defense": defense, "magic_resist": 0.0, "magic_attack": attack, "speed": speed, "attack_range": atk_range, "attack_speed": 1.0, "crit_chance": 0.0, "dodge_chance": 0.0}}
	for key in extra:
		entry[key] = extra[key]
	return entry

func _request(enemies: Array, friends: Array, seed_value: int = 42, max_ms: int = 12000) -> Dictionary:
	return {
		"battle_id": "battle_dsh3_dsh1_%d" % seed_value, "expedition_id": "exp_dsh3_dsh1", "stage_id": "stage_dsh3_dsh1",
		"friendly_units": friends, "enemy_units": enemies, "formation": {"positions": {}},
		"battlefield_config": {"width": 8, "height": 4, "max_time_ms": max_ms}, "active_modifiers": [], "random_seed": seed_value
	}

func _dsh3_effects(result: Dictionary, effect_name: String = "") -> Array:
	var out: Array = []
	for ev in result.get("triggered_effects", []):
		if ev is Dictionary and str(ev.get("type", "")) == "dsh3_paradox" and (effect_name.is_empty() or str(ev.get("effect", "")) == effect_name):
			out.append(ev)
	return out

func _events(result: Dictionary, event_type: String) -> Array:
	var out: Array = []
	for ev in result.get("events", []):
		if str(ev.get("type", "")) == event_type:
			out.append(ev)
	return out

func _dsh3_unit(enemy_id: String, paradox_ids: Array = [], hp: float = -1.0) -> Dictionary:
	var converted := Adapter.to_dsh1_unit(enemy_id, 1, {"paradox_ids": paradox_ids} if not paradox_ids.is_empty() else {})
	if hp > 0.0:
		converted["stats"]["hp"] = hp
	return converted

func _initialize() -> void:
	EnemyCatalog.reload()
	ParadoxCatalog.reload()

	# ================= A. 数据适配完整性（全部 15 普通/首领均可进真实 DSH1） =================
	var allowed_targets := ["self", "all_enemies", "all_allies", "enemy_lowest_hp", "lowest_hp_ally", "enemy_highest_threat", "random_enemy", "enemy_nearest"]
	var allowed_effects := ["damage", "heal", "shield", "dot", "control", "summon", "revive", "cleanse", "status"]
	for eid in EnemyCatalog.normal_ids() + EnemyCatalog.boss_ids():
		var converted: Dictionary = _dsh3_unit(str(eid))
		check(not converted.is_empty() and converted.stats.has("hp") and converted.stats.has("magic_attack") and converted.stats.has("attack_speed"), "I01 DSH1 转换含必需 stats/hp/magic_attack/attack_speed：" + str(eid))
		check(bool(Contracts.validate_battle_request(_request([converted], [_ally("unit_probe", 100.0, 10.0)])).ok), "I01 转换结果可通过 DSH1 请求公共契约：" + str(eid))
		for sk in converted.skills:
			check(allowed_targets.has(str(sk.targeting)) and int(sk.cooldown_ms) >= 0, "I02 DSH1 原生 skill targeting/cooldown_ms 合法：" + str(eid) + "/" + str(sk.skill_id))
			for eff in sk.effects:
				check(allowed_effects.has(str(eff.type)), "I02 DSH1 原生 effect type 合法：" + str(eff.type))
	var gob_conv := _dsh3_unit("enemy_goblin")
	check(str(gob_conv.skills[0].targeting) == "enemy_lowest_hp" and int(gob_conv.skills[0].cooldown_ms) == 3000 and bool(gob_conv.skills[0].effects[0].magic) == false, "I03 哥布林伏击→enemy_lowest_hp/3000ms/物理")
	var archer_conv := _dsh3_unit("enemy_archer")
	check(str(archer_conv.skills[0].targeting) == "enemy_highest_threat", "I03 enemy_highest_attack 映射为 DSH1 enemy_highest_threat")
	var cult_conv := _dsh3_unit("enemy_cultist_healer")
	check(str(cult_conv.skills[0].targeting) == "lowest_hp_ally" and is_equal_approx(float(cult_conv.skills[0].effects[0].amount), 9.6) and is_equal_approx(float(cult_conv.skills[0].effects[0].ratio), 0.0), "I03 腐根祭司治疗→lowest_hp_ally，按施法时攻击冻结 4+1.4×4=9.6")
	var wraith_conv := _dsh3_unit("enemy_wraith")
	check(str(wraith_conv.skills[0].effects[0].type) == "control" and str(wraith_conv.skills[0].effects[0].control) == "stun" and int(wraith_conv.skills[0].effects[0].duration_ms) == 1000, "I03 哀嚎→DSH1 唯一已实现的 stun/1000ms")
	var venom_conv := _dsh3_unit("enemy_venom_spitter")
	check(str(venom_conv.skills[0].effects[0].type) == "dot" and bool(venom_conv.skills[0].effects[0].magic) and int(venom_conv.skills[0].effects[0].duration_ms) == 3000 and int(venom_conv.skills[0].effects[0].interval_ms) == 1000, "I03 腐毒→magic dot/持续3000ms/每1000ms跳")
	var iron_conv := _dsh3_unit("enemy_ironback")
	check(str(iron_conv.skills[0].effects[0].type) == "shield" and is_equal_approx(float(iron_conv.skills[0].effects[0].amount), 20.24), "I03 岩龟护盾→原生固定护盾，按面板最大生命 92×22%=20.24")
	var necro_conv := _dsh3_unit("enemy_necromancer")
	check(str(necro_conv.skills[0].effects[0].type) == "summon" and str(necro_conv.skills[0].effects[0].template.unit_id) == "enemy_skeleton_familiar" and (necro_conv.skills[0].effects[0].template.stats as Dictionary).has("magic_attack"), "I03 唤骨→DSH1 原生 summon template 带可执行 stats")
	# 悖论 stat 与 DSH1 b042046 内置名统一。
	check(Adapter.native_modifiers_for(["paradox_zeno"]).size() == 2 and str(Adapter.native_modifiers_for(["paradox_zeno"])[0].stat) == "damage_cap_ratio" and str(Adapter.native_modifiers_for(["paradox_zeno"])[1].stat) == "damage_cap_min" and int(Adapter.native_modifiers_for(["paradox_zeno"])[1].value) == 8, "I04 敌方芝诺使用 DSH1 内置 damage_cap_ratio + damage_cap_min=8")
	check(Adapter.native_modifiers_for(["paradox_schrodinger"]).size() == 1 and str(Adapter.native_modifiers_for(["paradox_schrodinger"])[0].stat) == "schrodinger", "I04 敌方薛定谔使用 DSH1 内置 stat schrodinger")
	check(Adapter.native_modifiers_for(["paradox_observer"]).size() == 2 and str(Adapter.native_modifiers_for(["paradox_observer"])[0].stat) == "observer_reduction" and str(Adapter.native_modifiers_for(["paradox_observer"])[1].stat) == "observer_reduction_max" and is_equal_approx(float(Adapter.native_modifiers_for(["paradox_observer"])[1].value), 0.4), "I04 敌方观察者使用 DSH1 内置 observer_reduction + observer_reduction_max=.4")
	check(Adapter.native_modifiers_for(["paradox_theseus", "paradox_grandfather", "paradox_sorites", "paradox_red_queen", "paradox_survivor_bias"]).is_empty(), "I04 其余五条不谎称 DSH1 原生内置，仅由扩展桥执行")
	var boss_t := _dsh3_unit("enemy_boss_treant")
	check(boss_t.skills.size() == 2 and not str(boss_t.skills[0].skill_id).contains("thorn_storm") and not str(boss_t.skills[1].skill_id).contains("thorn_storm"), "I05 首领原生适配只暴露第一阶段技能，不把第三阶段万棘怒涛提前给 DSH1")

	# ================= B. 真实 DSH1 原生内核（无 DSH3 钩子） =================
	# B1 普通怪真实技能、伤害、移动、事件、结果契约、同种子逐字段一致。
	var req_goblin := _request([_dsh3_unit("enemy_goblin")], [_ally("unit_probe", 100.0, 30.0)], 42, 12000)
	var native_goblin: Dictionary = Battle.simulate_battle(req_goblin)
	check(str(native_goblin.get("result", "")) == "win" and bool(Contracts.validate_battle_result(native_goblin).ok), "I06 真实 DSH1 原生模拟哥布林可胜且返回合法 BattleResult")
	var native_skill_ok := false
	var native_dmg_ok := false
	for ev in _events(native_goblin, "skill"):
		if str(ev.get("skill_id", "")) == "skill_goblin_ambush":
			native_skill_ok = true
	for ev in _events(native_goblin, "damage"):
		if str(ev.get("cause", "")) == "skill" and int(ev.get("amount", 0)) == 9 and bool(ev.get("magic", true)) == false:
			native_dmg_ok = true
	check(native_skill_ok and native_dmg_ok, "I06 真实 DSH1 执行转换后的伏击 skill/damage 事件：150%×6 - 防御0=9 物理")
	var native_goblin2: Dictionary = Battle.simulate_battle(req_goblin)
	check(native_goblin == native_goblin2, "I06 真实 DSH1 消费转换条目的同请求同种子输出逐字段一致")

	# B2 DSH1 原生内置芝诺：真实攻击从 30 递减到20/10/8/8，最低上限8，最后可击杀。
	var zeno_native := _dsh3_unit("enemy_goblin", ["paradox_zeno"], 1000.0)
	var native_zeno: Dictionary = Battle.simulate_battle(_request([zeno_native], [_ally("unit_probe", 5000.0, 30.0)], 42, 60000))
	var hits_to_enemy: Array = []
	for ev in _events(native_zeno, "damage"):
		if int(ev.get("uid", 0)) == 2 and int(ev.get("source_uid", 0)) == 1 and str(ev.get("cause", "")) == "attack":
			hits_to_enemy.append(int(ev.amount))
	check(str(native_zeno.result) == "win" and hits_to_enemy.size() >= 5, "I07 DSH1 原生内置芝诺在真实普攻下可被击杀（不锁血），实际命中 %d 次" % hits_to_enemy.size())
	check(hits_to_enemy.slice(hits_to_enemy.size() - 5) == [30, 28, 14, 8, 8], "I07 DSH1 原生浮点内置上限序列体现当前生命一半→最低8（实际尾部 %s）" % [str(hits_to_enemy.slice(maxi(0, hits_to_enemy.size() - 7)))])
	check(not hits_to_enemy.has(31) and hits_to_enemy[0] == 30, "I07 高生命时每击30不误触发，低于60后才封顶")

	# B3 DSH1 原生内置薛定谔：实际受到伤害只出现1或20×2=40。
	var sch_native := _dsh3_unit("enemy_goblin", ["paradox_schrodinger"], 1000.0)
	var native_sch: Dictionary = Battle.simulate_battle(_request([sch_native], [_ally("unit_probe", 100000.0, 20.0)], 777, 20000))
	var quantum_hits: Array = []
	for ev in _events(native_sch, "damage"):
		if int(ev.get("uid", 0)) == 2 and int(ev.get("source_uid", 0)) == 1 and str(ev.get("cause", "")) == "attack":
			quantum_hits.append(int(ev.amount))
	var quantum_only_states := true
	for amount in quantum_hits:
		if amount != 1 and amount != 39:
			quantum_only_states = false
	check(quantum_hits.size() >= 6 and quantum_only_states and quantum_hits.count(1) > 0 and quantum_hits.count(39) > 0, "I08 DSH1 原生 schrodinger 普攻原始19.5→事件1或双倍39，两态均出现：%s" % [str(quantum_hits)])

	# B4 DSH1 原生内置观察者：3个存活棋子锁定，20 攻击→14；与 DSH1 target_uid 口径一致。
	var obs_native := _dsh3_unit("enemy_archer", ["paradox_observer"], 1000.0)
	obs_native["stats"]["defense"] = 0.0
	var three_attackers: Array = [_ally("unit_a", 100000.0, 20.0), _ally("unit_b", 100000.0, 20.0), _ally("unit_c", 100000.0, 20.0)]
	var native_obs: Dictionary = Battle.simulate_battle(_request([obs_native], three_attackers, 99, 12000))
	var obs_hits: Array = []
	for ev in _events(native_obs, "damage"):
		if int(ev.get("uid", 0)) == 4 and str(ev.get("cause", "")) == "attack" and int(ev.get("source_uid", 0)) in [1, 2, 3]:
			obs_hits.append(int(ev.amount))
	check(obs_hits.size() >= 3, "I09 DSH1 原生观察者真实战斗产生多次普攻命中")
	var all_fourteen := true
	for amount in obs_hits:
		if amount != 14:
			all_fourteen = false
	check(all_fourteen, "I09 DSH1 内置观察者按3个真实锁定减30 percent，20→14：%s" % [str(obs_hits)])

	# B5 真实 DSH1 原生治疗/召唤：用公开 CombatEngine 建局后仅调整被治疗目标生命，再 run_to_end。
	var heal_engine = CombatEngine.new()
	var heal_req := _request([_dsh3_unit("enemy_goblin"), _dsh3_unit("enemy_cultist_healer")], [_ally("unit_probe", 100000.0, 0.0)], 7, 1000)
	heal_engine.setup(Adapter.convert_request(heal_req))
	heal_engine._unit_by_uid(2).hp = 10.0
	heal_engine.run_to_end()
	var native_heal: Dictionary = heal_engine.get_result()
	var healed_ally := false
	for ev in _events(native_heal, "heal"):
		if int(ev.get("uid", 0)) == 2 and int(ev.get("amount", 0)) == 10:
			healed_ally = true
	check(healed_ally and heal_engine._unit_by_uid(2).hp > 10.0, "I10 真实 DSH1 原生 heal 执行转换后的腐根祭司：10 血友方实际回复约 9.6，事件四舍五入10")
	var summon_engine = CombatEngine.new()
	summon_engine.setup(Adapter.convert_request(_request([_dsh3_unit("enemy_necromancer")], [_ally("unit_probe", 100000.0, 0.0)], 8, 1000)))
	summon_engine.run_to_end()
	var native_summon: Dictionary = summon_engine.get_result()
	var summoned_ok := false
	for ev in _events(native_summon, "summon"):
		if str(ev.get("unit_id", "")) == "enemy_skeleton_familiar":
			summoned_ok = true
	check(summoned_ok and summon_engine.units.size() == 3, "I10 真实 DSH1 原生 summon 执行唤骨术士：我方1+术士+骸骨仆从=3个棋子")

	# ================= C. Bridge：在真实 DSH1 引擎上由扩展钩子执行八条悖论 =================
	# C1 友方纯强化：新规范 Schu/观察者/Zeno 从 unit.modifiers 抽取，不污染 active_modifiers，不误加给敌人。
	var prep_req := _request([_dsh3_unit("enemy_goblin")], [_ally("unit_probe", 1000.0, 10.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_zeno").effects})])
	var prepared := Bridge.prepare_request(prep_req)
	check((prepared.active_modifiers as Array).is_empty() and (prepared.friendly_units[0].modifiers as Array).is_empty() and (prepared.friendly_units[0]._dsh3_boons as Array).size() == 1 and int(prepared.friendly_units[0]._dsh3_boons[0].min_cap) == 8, "I11 Bridge 抽出友方规范 Zeno 两个修饰符为同一 boon（ratio=.5,min_cap=8），不留在 DSH1 原生 active_modifiers 误伤敌方")
	var prep_sch := Bridge.prepare_request(_request([_dsh3_unit("enemy_goblin")], [_ally("unit_s", 1000.0, 10.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_schrodinger").effects})]))
	check(str(prep_sch.friendly_units[0]._dsh3_boons[0].stat) == "schrodinger_boon" and (prep_sch.active_modifiers as Array).is_empty(), "I11 新规范 schrodinger_boon 被桥识别为友方纯增益，不交给 DSH1 坏随机内置")
	var prep_obs := Bridge.prepare_request(_request([_dsh3_unit("enemy_goblin")], [_ally("unit_o", 1000.0, 10.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_observer").effects})]))
	check((prep_obs.friendly_units[0]._dsh3_boons as Array).size() == 1 and is_equal_approx(float(prep_obs.friendly_units[0]._dsh3_boons[0].max_reduction), 0.4), "I11 observer_reduction + observer_reduction_max 合并为纯强化 boon")
	var prep_legacy := Bridge.prepare_request(_request([_dsh3_unit("enemy_goblin")], [_ally("unit_l", 1000.0, 10.0, 0.0, 5.0, 1, {"modifiers": [{"modifier_id": "mod_old", "source": "accessory", "scope": "this_battle", "stat": "quantum_double_chance", "op": "add", "value": 0.25}]})]))
	check(str(prep_legacy.friendly_units[0]._dsh3_boons[0].paradox_id) == "paradox_schrodinger" and str(prep_legacy.friendly_units[0]._dsh3_boons[0].stat) == "quantum_double_chance", "I11 旧 DSH6 暂定名 quantum_double_chance 仍能兼容读出；待 DSH6 按提案改名")

	# C2 芝诺：友方纯保护真实 DSH1 战斗，最低上限8，不抬高低伤害。
	var zeno_ally := _ally("unit_zeno_holder", 10.0, 0.0, 0.0, 1.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_zeno").effects})
	var zeno_friend: Dictionary = Bridge.simulate_battle(_request([_dsh3_unit("enemy_brute")], [zeno_ally], 301, 5000))
	var first_hit_to_ally := -1
	for ev in _events(zeno_friend, "damage"):
		if int(ev.get("uid", 0)) == 1 and int(ev.get("source_uid", 0)) == 2 and first_hit_to_ally < 0:
			first_hit_to_ally = int(ev.amount)
	check(first_hit_to_ally == 8 and _dsh3_effects(zeno_friend, "friendly_zeno_cap").size() >= 1, "I12 真实 DSH1 桥+友方芝诺：10血我方受到重击15先封顶8（不是原生默认最低1），友方 side 触发")
	var zeno_enemy_bridge := _dsh3_unit("enemy_goblin", ["paradox_zeno"], 50.0)
	var zeno_enemy_res: Dictionary = Bridge.simulate_battle(_request([zeno_enemy_bridge], [_ally("unit_probe", 100000.0, 30.0)], 302, 5000))
	var enemy_zeno_hits: Array = []
	for ev in _events(zeno_enemy_res, "damage"):
		if int(ev.get("uid", 0)) == 2 and int(ev.get("source_uid", 0)) == 1:
			enemy_zeno_hits.append(int(ev.amount))
	check(enemy_zeno_hits.size() >= 1 and enemy_zeno_hits[0] == 25 and _dsh3_effects(zeno_enemy_res, "zeno_cap").size() >= 1, "I12 真实 DSH1 桥+敌方芝诺：50血第一击30封顶25，随后仍可被击杀（总事件 %s）" % [str(enemy_zeno_hits.slice(0, 5))])

	# C3 薛定谔：真实 DSH1 敌方全随机两态；友方纯增益只出现有利方向；桥内独立种子可复现。
	var sch_enemy := _dsh3_unit("enemy_goblin", ["paradox_schrodinger"], 100000.0)
	var sch_req := _request([sch_enemy], [_ally("unit_probe", 100000.0, 20.0)], 401, 15000)
	var sch_a: Dictionary = Bridge.simulate_battle(sch_req)
	var sch_b: Dictionary = Bridge.simulate_battle(sch_req)
	var sch_a_hits: Array = []
	for ev in _events(sch_a, "damage"):
		if int(ev.get("uid", 0)) == 2 and str(ev.get("cause", "")) == "attack":
			sch_a_hits.append(int(ev.amount))
	var sch_states_ok := not sch_a_hits.is_empty()
	for amount in sch_a_hits:
		if amount != 1 and amount != 40:
			sch_states_ok = false
	check(sch_states_ok, "I13 真实 DSH1 桥+敌方薛定谔：每次造成伤害后仅1或40：%s" % [str(sch_a_hits)])
	# 同一种子序列应重复；不同种子不要求每次不同，但这里强绑定独立流。
	var sch_tri := _dsh3_effects(sch_a, "schrodinger_incoming")
	var sch_tri2 := _dsh3_effects(sch_b, "schrodinger_incoming")
	check(sch_a == sch_b and sch_tri == sch_tri2 and str(_events(sch_a, "battle_end")[0].result) == str(_events(sch_b, "battle_end")[0].result), "I13 真实 DSH1 桥同请求同种子返回 BattleResult 含悖论触发日志逐字段一致")
	# 友方纯 Double：伤害只20或40，不出现1。
	var ally_sch_out := _ally("unit_quantum", 100000.0, 20.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_schrodinger").effects})
	var enemy_dummy := _dsh3_unit("enemy_goblin", [], 100000.0)
	enemy_dummy["stats"]["defense"] = 0.0
	var f_sch_out: Dictionary = Bridge.simulate_battle(_request([enemy_dummy], [ally_sch_out], 402, 15000))
	var f_out_hits: Array = []
	for ev in _events(f_sch_out, "damage"):
		if int(ev.get("source_uid", 0)) == 1 and int(ev.get("uid", 0)) == 2 and str(ev.get("cause", "")) == "attack":
			f_out_hits.append(int(ev.amount))
	var f_out_ok := not f_out_hits.is_empty()
	for amount in f_out_hits:
		if amount != 20 and amount != 40:
			f_out_ok = false
		if amount < 20:
			f_out_ok = false
	check(f_out_ok, "I13 真实 DSH1 桥+友方 schrodinger_boon 造成伤害：真实普攻只20或翻倍40，绝不1：%s" % [str(f_out_hits)])
	# 友方纯 Guard：敌方多段普攻/技能命中我方只出现原值或1，绝不翻倍。
	var ally_sch_in := _ally("unit_guard", 1000000.0, 0.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_schrodinger").effects})
	var f_sch_in: Dictionary = Bridge.simulate_battle(_request([_dsh3_unit("enemy_goblin")], [ally_sch_in], 403, 15000))
	var f_in_hits: Array = []
	for ev in _events(f_sch_in, "damage"):
		if int(ev.get("uid", 0)) == 1 and str(ev.get("source_uid", "")) != "1":
			f_in_hits.append(int(ev.amount))
	var f_in_ok := not f_in_hits.is_empty()
	for amount in f_in_hits:
		if amount != 1 and amount != 6 and amount != 9:
			f_in_ok = false
	check(f_in_ok and f_in_hits.count(1) > 0, "I13 真实 DSH1 桥+友方 schrodinger_boon 受到伤害：只出现1或原值9/6，从不变双倍：%s" % [str(f_in_hits)])

	# C4 观察者：桥对敌方与友方都按真实 target_uid 锁定者去重、上限40%。
	var obs_enemy := _dsh3_unit("enemy_archer", ["paradox_observer"], 100000.0)
	obs_enemy["stats"]["defense"] = 0.0
	var obs_enemy_res: Dictionary = Bridge.simulate_battle(_request([obs_enemy], [_ally("unit_a", 100000.0, 20.0), _ally("unit_b", 100000.0, 20.0), _ally("unit_c", 100000.0, 20.0)], 501, 12000))
	var bridge_obs_hits: Array = []
	for ev in _events(obs_enemy_res, "damage"):
		if int(ev.get("uid", 0)) == 4 and int(ev.get("source_uid", 0)) in [1, 2, 3] and str(ev.get("cause", "")) == "attack":
			bridge_obs_hits.append(int(ev.amount))
	var obs_ev := _dsh3_effects(obs_enemy_res, "observer_reduction")
	check(bridge_obs_hits.size() >= 3 and bridge_obs_hits.min() == 14 and bridge_obs_hits.max() == 14 and obs_ev.size() >= 1 and int(obs_ev[0].locked_count) == 3, "I14 真实 DSH1 桥+敌方观察者：3个真实锁定者减30%，每次20→14，记录锁定数3")
	var guard_mods: Array = ParadoxCatalog.proposed_item("accessory_observer").effects
	var ally_obs := _ally("unit_observee", 1000000.0, 0.0, 0.0, 1.0, 1, {"modifiers": guard_mods})
	var plain_gob := _dsh3_unit("enemy_goblin")
	plain_gob["skills"] = []
	var f_obs_res: Dictionary = Bridge.simulate_battle(_request([plain_gob.duplicate(true), plain_gob.duplicate(true), plain_gob.duplicate(true)], [ally_obs], 502, 15000))
	var f_obs_hits: Array = []
	for ev in _events(f_obs_res, "damage"):
		if int(ev.get("uid", 0)) == 1:
			f_obs_hits.append(int(ev.amount))
	var f_obs_trig := _dsh3_effects(f_obs_res, "friendly_observer_reduction")
	check(f_obs_hits.size() >= 3 and f_obs_hits.max() == 4 and f_obs_trig.size() >= 1 and int(f_obs_trig[0].locked_count) == 3, "I14 真实 DSH1 桥+友方观察者：3敌锁定每击6→4，绝不加倍/伤己：%s" % [str(f_obs_hits.slice(0, 8))])

	# C5 忒修斯：真实 DSH1 引擎时间节拍 3000/6000/9000ms，基础快照复制、攻防硬封顶、只净化1个负面。
	var th_enemy := _dsh3_unit("enemy_ironback", ["paradox_theseus"], 100000.0)
	var th_res: Dictionary = Bridge.simulate_battle(_request([th_enemy], [_ally("unit_alpha", 100000.0, 100.0, 80.0), _ally("unit_beta", 100000.0, 80.0, 20.0)], 601, 12000))
	var th_enemy_ev := _dsh3_effects(th_res, "theseus_ship")
	var th_rounds: Array = []
	for ev in th_enemy_ev:
		if int(ev.uid) == 3:
			th_rounds.append(int(ev.time))
	check(th_rounds == [3000, 6000, 9000], "I15 真实 DSH1 桥+敌方忒修斯：在真实引擎时钟 3000/6000/9000ms 各触发一次，共3次后停止：%s" % [str(th_rounds)])
	var th_first: Dictionary = {}
	for ev in th_enemy_ev:
		if int(ev.uid) == 3 and int(ev.cycle_index) == 1:
			th_first = ev
	check(not th_first.is_empty() and (th_first.chosen_ids as Array).size() == 2 and int(th_first.added.attack) == 1 and int(th_first.added.defense) == 3, "I15 敌方忒修斯首周期真实拼装两个来源，攻4/防12→新增1/3硬封顶")
	var later_added_zero := true
	for ev in th_enemy_ev:
		if int(ev.uid) == 3 and int(ev.cycle_index) >= 2 and (int(ev.added.attack) != 0 or int(ev.added.defense) != 0):
			later_added_zero = false
	check(later_added_zero, "I15 达到上限后的周期不再增加属性，时间继续到12秒仍不第四次触发")
	var ally_th_holder := _ally("unit_holder", 1000000000.0, 20.0, 5.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_theseus").effects})
	var ally_th_src := _ally("unit_friend", 1000000000.0, 100.0, 80.0)
	var th_boss := _dsh3_unit("enemy_boss_forgemaw", [], 1000000000.0)
	th_boss["stats"]["attack"] = 1.0
	th_boss["stats"]["magic_attack"] = 1.0
	th_boss["skills"] = []
	var f_th_res: Dictionary = Bridge.simulate_battle(_request([th_boss], [ally_th_holder, ally_th_src], 602, 12000))
	var f_th_ev := _dsh3_effects(f_th_res, "theseus_ship")
	var f_holder_ev: Array = []
	for ev in f_th_ev:
		if int(ev.uid) == 1:
			f_holder_ev.append(ev)
	check(f_holder_ev.size() == 3 and f_holder_ev[0].chosen_ids == ["2"] and not (f_holder_ev[0].chosen_ids as Array).has("3"), "I16 友方忒修斯真实 DSH1 桥：只有持有者 uid1 触发3次，只从友方 uid2 基础快照复制，不复制敌方 uid3")
	check(int(f_holder_ev[0].added.attack) == 6 and int(f_holder_ev[0].added.defense) == 1 and str(f_holder_ev[0].side) == "friendly", "I16 友方忒修斯新增加成按持有者基础20/5的30%封顶→6/1，side=friendly")
	check(_dsh3_effects(f_th_res, "theseus_ship").size() == 3, "I16 全体友方只有携带饰品者获得忒修斯增益，其他友方不凭空获得")

	# C6 祖父：真实 DSH1 致命伤害在 before_damage 被回档，第一次无死亡、第二次真死亡。
	var gf_enemy := _dsh3_unit("enemy_goblin", ["paradox_grandfather"], 26.0)
	var gf_res: Dictionary = Bridge.simulate_battle(_request([gf_enemy], [_ally("unit_probe", 1000.0, 30.0)], 701, 12000))
	var gf_revives: Array = []
	for ev in _events(gf_res, "revive"):
		if int(ev.get("uid", 0)) == 2:
			gf_revives.append(ev)
	check(str(gf_res.result) == "win" and gf_revives.size() == 1 and int(gf_revives[0].hp_after) == 13 and str(gf_revives[0].dsh3_source) == "paradox_grandfather", "I17 真实 DSH1 桥+敌方祖父：26血首次致命回档13，真实 revive 事件1次")
	check(_events(gf_res, "death").size() == 1 and _dsh3_effects(gf_res, "timeline_rewind").size() == 1, "I17 回档后第二次致命 DSH1 只发1条 death；整场只回档1次")
	var gf_ally := _ally("unit_rewind", 10.0, 0.0, 0.0, 1.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_grandfather").effects})
	var gf_ally_res: Dictionary = Bridge.simulate_battle(_request([_dsh3_unit("enemy_brute")], [gf_ally], 702, 8000))
	var friendly_rev: Array = []
	for ev in _events(gf_ally_res, "revive"):
		if int(ev.get("uid", 0)) == 1:
			friendly_rev.append(ev)
	check(friendly_rev.size() == 1 and int(friendly_rev[0].hp_after) == 2 and str(friendly_rev[0].dsh3_source) == "paradox_grandfather", "I18 真实 DSH1 桥+友方纯强化祖父：10血首次致命回到floor(2.5)=2，仅我方 revive")
	check(_events(gf_ally_res, "death").size() == 1 and _dsh3_effects(gf_ally_res, "timeline_rewind").size() == 1 and _dsh3_effects(gf_ally_res, "friendly_zeno_cap").is_empty(), "I18 友方祖父只回档1次、第二次真死亡；没有触发敌方回档")

	# C7 堆垛：真实 DSH1 事件推进层数，每5次非DoT正伤害触发追加全体魔法；递归伤害不叠层。
	var sor_enemy := _dsh3_unit("enemy_goblin", ["paradox_sorites"], 100000.0)
	var sor_res: Dictionary = Bridge.simulate_battle(_request([sor_enemy], [_ally("unit_probe", 1000000.0, 0.0)], 801, 12000))
	var sor_heap := _dsh3_effects(sor_res, "sorites_heap")
	var sor_gain := _dsh3_effects(sor_res, "sorites_gain")
	var bonus_events: Array = []
	for ev in _events(sor_res, "damage"):
		if str(ev.get("cause", "")) == "dsh3_paradox_sorites":
			bonus_events.append(ev)
	check(sor_heap.size() >= 1 and sor_gain.size() >= 4 and bonus_events.size() == sor_heap.size(), "I19 真实 DSH1 桥+敌方堆垛：层数事件累积到5触发 sorites_heap，每次触发恰有1轮追加伤害")
	var sor_sides_ok := true
	for ev in sor_heap:
		if str(ev.side) != "enemy" or int(ev.stacks_after) != 0 or int(ev.peak) != 5:
			sor_sides_ok = false
	for ev in bonus_events:
		if int(ev.amount) != 2 or bool(ev.magic) == false or int(ev.uid) != 1:
			sor_sides_ok = false
	check(sor_sides_ok, "I19 敌方压垮伤害 floor(6×35%)=2 魔法只打敌方目标；每次清零；追加事件不被递归计层")
	var ally_sor := _ally("unit_sorites_holder", 100000.0, 20.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_sorites").effects})
	var evil_for_s := _dsh3_unit("enemy_ironback", [], 100000.0)
	evil_for_s["skills"] = []
	evil_for_s["stats"]["attack"] = 1.0
	var f_sor_res: Dictionary = Bridge.simulate_battle(_request([evil_for_s], [ally_sor], 802, 12000))
	var f_sor_heap := _dsh3_effects(f_sor_res, "sorites_heap")
	var f_bonus: Array = []
	var f_self_harm := false
	for ev in _events(f_sor_res, "damage"):
		if str(ev.get("cause", "")) == "dsh3_paradox_sorites":
			f_bonus.append(ev)
		if int(ev.get("uid", 0)) == 1 and int(ev.get("source_uid", 0)) == 1:
			f_self_harm = true
	var f_sor_ok := f_sor_heap.size() >= 1 and f_bonus.size() == f_sor_heap.size() and not f_self_harm
	for ev in f_bonus:
		if int(ev.uid) != 2 or bool(ev.magic) == false or int(ev.amount) != 5:
			f_sor_ok = false
	check(f_sor_ok, "I20 真实 DSH1 桥+友方堆垛：25%×20=5 魔法只追加给敌人，绝不自伤/自控；每次触发对应追加事件")

	# C8 红皇后：真实时间每秒抽象回合，+6%/层至10层；友方实际伤害随之增长。
	var rq_enemy := _dsh3_unit("enemy_goblin", ["paradox_red_queen"], 100000.0)
	var rq_res: Dictionary = Bridge.simulate_battle(_request([rq_enemy], [_ally("unit_probe", 1000000.0, 0.0, 0.0, 1.0)], 901, 12000))
	var rq_ev := _dsh3_effects(rq_res, "red_queen_escalation")
	var rq_times: Array = []
	var rq_stacks: Array = []
	for ev in rq_ev:
		if int(ev.uid) == 2:
			rq_times.append(int(ev.time))
			rq_stacks.append(int(ev.stacks_after))
	check(rq_times == [1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10000] and rq_stacks == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], "I21 真实 DSH1 桥+敌方红皇后：每1000ms增1层，到第10秒封顶10层，12秒不再增长")
	var rq_state_time_based := true
	for ev in rq_ev:
		if int(ev.uid) == 2 and not bool(ev.get("time_based", false)):
			rq_state_time_based = false
	check(rq_state_time_based, "I21 红皇后桥事件明确 time_based=true（已如实标注与逐行动参考运行时差异）")
	var ally_rq := _ally("unit_racer", 1000000.0, 20.0, 0.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_red_queen").effects})
	var dummy_rq := _dsh3_unit("enemy_ironback", [], 100000.0)
	dummy_rq["skills"] = []
	dummy_rq["stats"]["attack"] = 0.0
	dummy_rq["stats"]["magic_attack"] = 0.0
	var f_rq_res: Dictionary = Bridge.simulate_battle(_request([dummy_rq], [ally_rq], 902, 12000))
	var f_rq_ev := _dsh3_effects(f_rq_res, "red_queen_escalation")
	var f_rq_hits: Array = []
	for ev in _events(f_rq_res, "damage"):
		if int(ev.get("source_uid", 0)) == 1 and int(ev.get("uid", 0)) == 2 and str(ev.get("cause", "")) == "attack":
			f_rq_hits.append(int(ev.amount))
	check(f_rq_ev.size() == 10 and f_rq_ev[0].side == "friendly" and f_rq_hits.size() >= 5, "I22 真实 DSH1 桥+友方红皇后：每1000ms增长10次且标记友方，真实普攻读取增长后的攻击")
	check(f_rq_hits.max() >= f_rq_hits[0] + 5 and f_rq_hits.max() <= 32, "I22 友方红皇后实际伤害随有效攻击增长且封顶不超过32：早期%d→最高%d" % [int(f_rq_hits[0]), int(f_rq_hits.max())])

	# C9 幸存者偏差：真实 DSH1 死亡事件触发，每层+8%攻防封顶4层；友方只在敌方阵亡后增益。
	var sv_owner := _dsh3_unit("enemy_goblin", ["paradox_survivor_bias"], 100000.0)
	var enemies_sv: Array = []
	for i in range(4):
		var fodder := _dsh3_unit("enemy_goblin")
		enemies_sv.append(fodder)
	# 把持有者放在最后：DSH1 同距离取更小 uid 为目标，友方会先清掉四个同伴再面对持有者。
	enemies_sv.append(sv_owner)
	var sv_res: Dictionary = Bridge.simulate_battle(_request(enemies_sv, [_ally("unit_cleaver", 1000000.0, 100.0)], 1001, 30000))
	var sv_ev := _dsh3_effects(sv_res, "survivor_bias_gain")
	var sv_stacks: Array = []
	for ev in sv_ev:
		if int(ev.uid) == 6:
			sv_stacks.append(int(ev.stacks_after))
	check(sv_stacks == [1, 2, 3, 4] and _events(sv_res, "death").size() >= 4, "I23 真实 DSH1 桥+敌方幸存者：真实同伴阵亡依次+1层至4层封顶，后续死亡不再加：%s" % [str(sv_stacks)])
	var ally_sv := _ally("unit_survivor", 1000000.0, 100.0, 5.0, 5.0, 1, {"modifiers": ParadoxCatalog.proposed_item("accessory_survivor_bias").effects})
	var six_fodder: Array = []
	for i in range(6):
		six_fodder.append(_dsh3_unit("enemy_goblin"))
	var f_sv_res: Dictionary = Bridge.simulate_battle(_request(six_fodder, [ally_sv], 1002, 30000))
	var f_sv_ev := _dsh3_effects(f_sv_res, "survivor_bias_gain")
	var f_stacks: Array = []
	for ev in f_sv_ev:
		if int(ev.uid) == 1:
			f_stacks.append(int(ev.stacks_after))
	check(f_stacks == [1, 2, 3, 4] and str(f_sv_res.result) == "win", "I24 真实 DSH1 桥+友方幸存者：6个敌人阵亡仅前四次触发增益至4层封顶，友方最终胜利/存活")
	var self_harm_sv := false
	for ev in _events(f_sv_res, "damage"):
		if int(ev.get("uid", 0)) == 1 and str(ev.get("cause", "")) == "dsh3_paradox_survivor_bias":
			self_harm_sv = true
	check(not self_harm_sv, "I24 友方幸存者偏差只提供攻防正面属性，不产生自伤伤害事件")

	print("DSH3 × DSH1 INTEGRATION: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
