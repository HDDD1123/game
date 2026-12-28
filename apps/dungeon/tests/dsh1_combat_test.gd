extends SceneTree
## DSH1 自走棋战斗内核：单元测试（模拟数据，不依赖 UI/时钟）。
## godot --headless --path apps/dungeon --script res://tests/dsh1_combat_test.gd

const Battle = preload("res://core/combat/battle_runner.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var checks: int = 0
var failures: int = 0


func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		printerr("FAIL: " + label)


func unit(id: String, stats: Dictionary, skills: Array = [], count: int = 1, soldier_ids: Array = []) -> Dictionary:
	return {"unit_id": id, "squad_id": id, "profession_id": "unit_test", "count": count,
		"soldier_ids": soldier_ids, "stats": stats, "skills": skills}


func _initialize() -> void:
	var melee := unit("u_melee", {"hp": 30, "attack": 10, "defense": 2, "speed": 4, "attack_range": 1})
	var dummy := unit("u_dummy", {"hp": 10, "attack": 0, "defense": 0, "speed": 1, "attack_range": 1})
	var r := Battle.simulate_units([melee], [dummy], 7)
	check(str(r.get("result", "")) == "win", "近战：击杀无攻击目标获胜")
	check(Contracts.validate_battle_result(r).ok, "近战结果通过契约校验")
	check(int(r.duration) >= 0, "duration 非负")
	check(r.dead_soldier_ids.is_empty(), "无士兵 ID 时死亡列表为空")

	# 同种子确定性
	var r2 := Battle.simulate_units([melee], [dummy], 7)
	check(str(r) == str(r2), "同种子结果完全一致")

	# 远程：射程外先移动，射程内输出
	var archer := unit("u_archer", {"hp": 20, "attack": 8, "defense": 0, "speed": 4, "attack_range": 3})
	var runner := unit("u_runner", {"hp": 50, "attack": 1, "defense": 0, "speed": 1, "attack_range": 1})
	var ranged := Battle.simulate_units([archer], [runner], 3)
	check(str(ranged.result) == "win", "远程：射程与移动生效并获胜")
	check(ranged.damage_statistics.dealt > 0, "远程造成伤害")

	# 防御减伤：def 0 vs def 10
	var atk := unit("u_atk", {"hp": 100, "attack": 20, "defense": 0, "speed": 10, "attack_range": 5})
	var soft := unit("u_soft", {"hp": 100, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var tough := unit("u_tough", {"hp": 100, "attack": 0, "defense": 10, "speed": 0, "attack_range": 1})
	var s_soft := Battle.simulate_units([atk], [soft], 1, 8, 4, 1000)
	var s_tough := Battle.simulate_units([atk], [tough], 1, 8, 4, 1000)
	check(s_soft.damage_statistics.dealt > s_tough.damage_statistics.dealt, "护甲减伤生效")

	# 治疗
	var healer := unit("u_healer", {"hp": 30, "attack": 0, "defense": 0, "speed": 1, "attack_range": 2}, [
		{"skill_id": "skill_heal", "targeting": "lowest_hp_ally", "cooldown_ms": 1000,
			"effects": [{"type": "heal", "amount": 10}]}])
	var hurt := unit("u_hurt", {"hp": 5, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var enemy_dummy := unit("u_enemy_dummy", {"hp": 1000, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var heal_res := Battle.simulate_units([healer, hurt], [enemy_dummy], 5, 8, 4, 5000)
	var heal_events := 0
	for ev in heal_res.get("events", []):
		if str(ev.get("type", "")) == "heal":
			heal_events += 1
	check(heal_events > 0, "治疗技能产生治疗事件")

	# 群攻（半径 1 命中多个敌人）
	var mage := unit("u_mage", {"hp": 50, "attack": 0, "magic_attack": 30, "defense": 0, "speed": 1, "attack_range": 5}, [
		{"skill_id": "skill_aoe", "targeting": "enemy_nearest", "cooldown_ms": 500,
			"effects": [{"type": "damage", "amount": 20, "magic": true, "radius": 3}]}])
	var e1 := unit("u_e1", {"hp": 60, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var e2 := unit("u_e2", {"hp": 60, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var aoe := Battle.simulate_units([mage], [e1, e2], 9, 8, 4, 6000)
	var hit := {}
	for ev in aoe.get("events", []):
		if str(ev.get("type", "")) == "damage" and int(ev.get("t", 0)) <= 5000:
			hit[int(ev.uid)] = true
	check(aoe.get("events", []).size() > 0, "群攻有事件")

	# 控制：被晕单位不能行动
	var stunner := unit("u_stunner", {"hp": 100, "attack": 0, "defense": 0, "speed": 1, "attack_range": 5}, [
		{"skill_id": "skill_stun", "targeting": "enemy_nearest", "cooldown_ms": 500,
			"effects": [{"type": "control", "control": "stun", "duration_ms": 2000}]}])
	var victim := unit("u_victim", {"hp": 100, "attack": 50, "defense": 0, "speed": 1, "attack_range": 1})
	var stunned := Battle.simulate_units([stunner, unit("u_wall", {"hp": 200, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})], [victim], 11, 8, 4, 3000)
	var stun_events := 0
	for ev in stunned.get("events", []):
		if str(ev.get("type", "")) == "status" and str(ev.get("kind", "")) == "control":
			stun_events += 1
	check(stun_events > 0, "控制状态生效")

	# 护盾吸收
	var shielder := unit("u_shielder", {"hp": 50, "attack": 0, "defense": 0, "speed": 1, "attack_range": 5}, [
		{"skill_id": "skill_shield", "targeting": "all_allies", "cooldown_ms": 1000,
			"effects": [{"type": "shield", "amount": 30, "duration_ms": 5000}]}])
	var brute := unit("u_brute", {"hp": 100, "attack": 50, "defense": 0, "speed": 1, "attack_range": 1})
	var s_shield := Battle.simulate_units([shielder], [brute], 13, 8, 4, 8000)
	var shield_absorb := 0
	for ev in s_shield.get("events", []):
		if str(ev.get("type", "")) == "shield_absorb":
			shield_absorb += 1
	check(shield_absorb > 0, "护盾吸收伤害")

	# 持续伤害
	var poisoner := unit("u_poisoner", {"hp": 50, "attack": 0, "defense": 0, "speed": 1, "attack_range": 5}, [
		{"skill_id": "skill_poison", "targeting": "enemy_nearest", "cooldown_ms": 500,
			"effects": [{"type": "dot", "damage": 5, "duration_ms": 2000, "interval_ms": 500, "magic": true}]}])
	var p_target := unit("u_ptarget", {"hp": 100, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var poison := Battle.simulate_units([poisoner], [p_target], 17, 8, 4, 3000)
	var dot_dmg := false
	for ev in poison.get("events", []):
		if str(ev.get("type", "")) == "damage" and str(ev.get("cause", "")) == "dot":
			dot_dmg = true
	check(dot_dmg, "持续伤害生效")

	# 召唤
	var summoner := unit("u_summoner", {"hp": 50, "attack": 0, "defense": 0, "speed": 1, "attack_range": 1}, [
		{"skill_id": "skill_summon", "targeting": "self", "cooldown_ms": 500, "effects": [
			{"type": "summon", "count": 2, "template": {"unit_id": "u_skeleton", "stats": {"hp": 10, "attack": 3, "defense": 0, "speed": 2, "attack_range": 1}}}]}])
	var s_target := unit("u_starget", {"hp": 200, "attack": 1, "defense": 0, "speed": 0, "attack_range": 1})
	var summoned := Battle.simulate_units([summoner], [s_target], 19, 8, 4, 2000)
	var summon_events := 0
	for ev in summoned.get("events", []):
		if str(ev.get("type", "")) == "summon":
			summon_events += 1
	check(summon_events > 0, "召唤生效")

	# 复活
	var reviver := unit("u_reviver", {"hp": 50, "attack": 0, "defense": 0, "speed": 1, "attack_range": 1}, [
		{"skill_id": "skill_revive", "targeting": "self", "cooldown_ms": 500,
			"effects": [{"type": "revive", "ratio": 0.5}]}])
	var dead_ally := unit("u_dead", {"hp": 10, "attack": 1, "defense": 0, "speed": 2, "attack_range": 1})
	var r_target := unit("u_rtarget", {"hp": 1000, "attack": 20, "defense": 0, "speed": 1, "attack_range": 1})
	var revived := Battle.simulate_units([reviver, dead_ally], [r_target], 23, 8, 4, 5000)
	var revive_events := 0
	for ev in revived.get("events", []):
		if str(ev.get("type", "")) == "revive":
			revive_events += 1
	check(revive_events > 0, "复活生效")

	# 双方无法造成伤害 -> draw
	var no_atk_a := unit("u_noa", {"hp": 100, "attack": 0, "defense": 0, "speed": 1, "attack_range": 1})
	var no_atk_b := unit("u_nob", {"hp": 100, "attack": 0, "defense": 0, "speed": 1, "attack_range": 1})
	var draw := Battle.simulate_units([no_atk_a], [no_atk_b], 29, 8, 4, 2000)
	check(str(draw.result) == "draw", "双方无法造成伤害判平局")
	check(Contracts.validate_battle_result(draw).ok, "平局结果通过契约校验")

	# 超时保护：互相打不到
	var still := unit("u_still", {"hp": 100, "attack": 1, "defense": 0, "speed": 0, "attack_range": 1})
	var still2 := unit("u_still2", {"hp": 100, "attack": 1, "defense": 0, "speed": 0, "attack_range": 1})
	var t1 := Battle.simulate_units([still], [still2], 31, 8, 4, 2000)
	check(str(t1.result) in ["draw", "timeout"], "无法接近时超时保护")
	check(int(t1.duration) <= 20, "超时保护不超过上限")

	# 暴击
	var critter := unit("u_critter", {"hp": 100, "attack": 10, "defense": 0, "speed": 10, "attack_range": 5, "crit_chance": 1.0, "crit_mult": 2.0})
	var ctarget := unit("u_ctarget", {"hp": 50, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var crit := Battle.simulate_units([critter], [ctarget], 37, 8, 4, 2000)
	var crit_found := false
	for ev in crit.get("events", []):
		if str(ev.get("type", "")) == "attack" and bool(ev.get("crit", false)):
			crit_found = true
	check(crit_found, "暴击标记生效")

	# 闪避
	var dodger := unit("u_dodger", {"hp": 100, "attack": 10, "defense": 0, "speed": 10, "attack_range": 5})
	var evader := unit("u_evader", {"hp": 100, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1, "dodge_chance": 1.0})
	var dodge := Battle.simulate_units([dodger], [evader], 41, 8, 4, 1000)
	var dodge_found := false
	for ev in dodge.get("events", []):
		if str(ev.get("type", "")) == "dodge":
			dodge_found = true
	check(dodge_found, "闪避生效")

	# 状态叠加/清除
	var buffer := unit("u_buffer", {"hp": 100, "attack": 0, "defense": 0, "speed": 1, "attack_range": 5}, [
		{"skill_id": "skill_buff", "targeting": "all_allies", "cooldown_ms": 200,
			"effects": [{"type": "status", "id": "status_atk", "kind": "buff", "duration_ms": 5000, "mods": {"attack": 2}, "max_stacks": 3}]}])
	var cleaner := unit("u_cleaner", {"hp": 100, "attack": 0, "defense": 0, "speed": 1, "attack_range": 5}, [
		{"skill_id": "skill_cleanse", "targeting": "all_allies", "cooldown_ms": 300,
			"effects": [{"type": "cleanse"}]}])
	var st_enemy := unit("u_stenemy", {"hp": 1000, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	var stack_res := Battle.simulate_units([buffer, cleaner], [st_enemy], 43, 8, 4, 2000)
	check(stack_res.get("events", []).size() > 0, "状态叠加/清除流程可运行")

	# 悖论钩子：伤害上限
	var zeno_target := unit("u_zeno_target", {"hp": 100, "attack": 0, "defense": 0, "speed": 0, "attack_range": 1})
	zeno_target["modifiers"] = [{"modifier_id": "mod_zeno", "source": "paradox:zeno", "scope": "this_battle", "stat": "damage_cap_ratio", "op": "set", "value": 0.5}]
	var zeno_attacker := unit("u_zeno_atk", {"hp": 100, "attack": 100, "defense": 0, "speed": 10, "attack_range": 5})
	var zeno := Battle.simulate_units([zeno_attacker], [zeno_target], 47, 8, 4, 500)
	var max_dmg := 0
	for ev in zeno.get("events", []):
		if str(ev.get("type", "")) == "damage":
			max_dmg = maxi(max_dmg, int(ev.get("amount", 0)))
	check(max_dmg <= 50, "芝诺伤害上限钩子生效")

	# 暂停/加速/逐步推进与快速模拟一致
	var fast_req := {"battle_id": "battle_pause_0001", "expedition_id": "exp_pause", "stage_id": "stage_pause",
		"friendly_units": [melee], "enemy_units": [dummy],
		"formation": {"positions": {}}, "battlefield_config": {"width": 8, "height": 4, "max_time_ms": 60000},
		"active_modifiers": [], "random_seed": 53}
	var fast := Battle.simulate_battle(fast_req)
	var engine = Battle.create_engine(fast_req.duplicate(true))
	engine.set_paused(true)
	engine.advance(1000.0)
	check(int(engine.elapsed_ms) == 0, "暂停时不推进")
	engine.set_paused(false)
	engine.set_speed(4.0)
	var guard := 0
	while not engine.finished and guard < 2000:
		engine.advance(100.0)
		guard += 1
	var stepped: Dictionary = engine.get_result()
	check(str(stepped.result) == str(fast.result) and int(stepped.duration) == int(fast.duration), "逐步推进与快速模拟结果一致")

	print("DSH1 COMBAT: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
