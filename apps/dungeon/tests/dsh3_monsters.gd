extends SceneTree
## DSH3 普通怪物实际行为测试：在独立参考运行时中逐条触发技能/被动，检查真实事件、数值、目标、冷却与上限。

const Runtime = preload("res://core/enemies/enemy_runtime.gd")
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _events(r: Variant, event_type: String) -> Array:
	return r.events_of_type(event_type)

func _dummy(hp: int = 500, attack: int = 0, speed: int = 1) -> Dictionary:
	return {"stats": {"hp": hp, "attack": attack, "speed": speed}}

func _initialize() -> void:
	EnemyCatalog.reload()
	check(Runtime.REFERENCE_ONLY, "M00 参考运行时明确标记 REFERENCE_ONLY，不冒充正式 DSH1 内核")

	# ===== 1 哥布林斥候：近战背刺、冷却、低血量目标 =====
	var r: Variant = Runtime.new(101)
	var goblins: Array = r.add_enemy("enemy_goblin", 1)
	var ally: String = r.add_ally({"stats": {"hp": 200, "attack": 0, "speed": 1}})
	var out: Dictionary = r.run(4)
	var ambush_used: Array = []
	var basic_used_count := 0
	for ev in _events(r, "skill_used"):
		if str(ev.actor_id) == str(goblins[0]):
			if str(ev.skill_id) == "skill_goblin_ambush":
				ambush_used.append(ev)
			elif str(ev.skill_id) == "basic_attack":
				basic_used_count += 1
	check(ambush_used.size() == 2 and int(ambush_used[0].round) == 1 and int(ambush_used[1].round) == 4, "M01 哥布林伏击在第 1/4 回合可用（冷却 3）")
	check(basic_used_count == 2, "M01 哥布林冷却中的第 2/3 回合使用普攻")
	var goblin_hits: Array = []
	for ev in _events(r, "damage"):
		if str(ev.source) == str(goblins[0]) and str(ev.target) == ally:
			goblin_hits.append(int(ev.final))
	check(goblin_hits == [9, 6, 6, 9], "M02 哥布林伤害 150% 普攻=9、普攻=6、6、伏击=9，实际扣血")
	check(int(r.actors[ally].hp) == 170, "M02 木桩 200 血实际降到 170")
	check(bool(out.timed_out) and str(out.result) == "timeout" and int(out.rounds) == 4, "M02 回合上限保护生效，未分胜负时返回 timeout")

	# ===== 2 骸骨弓手：远程点射最高攻击目标 =====
	r = Runtime.new(102)
	var archers: Array = r.add_enemy("enemy_archer", 1)
	var ally_a: String = r.add_ally({"stats": {"hp": 200, "attack": 0, "speed": 1}})
	var ally_b: String = r.add_ally({"stats": {"hp": 200, "attack": 5, "speed": 1}})
	r.run(1)
	var archer_skill: Array = []
	for ev in _events(r, "skill_used"):
		if str(ev.actor_id) == str(archers[0]):
			archer_skill.append(ev)
	check(archer_skill.size() == 1 and str(archer_skill[0].skill_id) == "skill_archer_piercing_arrow" and str(archer_skill[0].target_id) == ally_b, "M03 弓手贯骨箭选择攻击更高的棋子")
	var archer_dmg_ok := false
	for ev in _events(r, "damage"):
		if str(ev.source) == str(archers[0]) and str(ev.target) == ally_b:
			archer_dmg_ok = int(ev.final) == 12 and str(ev.damage_type) == "physical" and (ev.tags as Array).has("ranged")
	check(archer_dmg_ok and int(r.actors[ally_b].hp) == 188, "M03 贯骨箭 8×150%=12 物理远程伤害")
	# ===== 3 铁背岩龟：高防御 + 护盾吸收 =====
	r = Runtime.new(103)
	var ironbacks: Array = r.add_enemy("enemy_ironback", 1)
	ally = r.add_ally({"stats": {"hp": 200, "attack": 10, "speed": 1}})
	r.run(1)
	var ironback: String = ironbacks[0]
	check(int(r.actors[ironback].shield) == 10 and int(r.actors[ironback].hp) == 92, "M04 岩龟先获得 20 护盾，承受 10 普攻后盾余 10 且生命不减")
	var absorbed_ok := false
	for ev in _events(r, "damage"):
		if str(ev.target) == ironback:
			absorbed_ok = int(ev.shield_absorbed) == 10 and int(ev.hp_damage) == 0 and int(ev.hp_before) == 92 and int(ev.hp_after) == 92
	check(absorbed_ok, "M04 伤害日志准确记录护盾吸收、零生命伤害")
	check((_events(r, "shield_gained") as Array).size() == 1 and int(_events(r, "shield_gained")[0].amount) == 20, "M04 磐石甲壳护盾=(92×22%) 向下取整 20")

	# ===== 4 腐根祭司：真实治疗最低生命比例友方；无人受伤时不空奶 =====
	r = Runtime.new(104)
	var gob2: Array = r.add_enemy("enemy_goblin", 1)
	var cultists: Array = r.add_enemy("enemy_cultist_healer", 1)
	ally = r.add_ally(_dummy(500, 0, 1))
	r.actors[gob2[0]]["hp"] = 10
	r.run(1)
	var cultist_used: Array = []
	for ev in _events(r, "skill_used"):
		if str(ev.actor_id) == str(cultists[0]):
			cultist_used.append(ev)
	check(cultist_used.size() == 1 and str(cultist_used[0].skill_id) == "skill_cultist_rotten_mend" and str(cultist_used[0].target_id) == str(gob2[0]), "M05 祭司选择生命比例最低的受伤同伴")
	var healed_ok := false
	for ev in _events(r, "heal"):
		if str(ev.source) == str(cultists[0]) and str(ev.target) == str(gob2[0]):
			healed_ok = int(ev.healed) == 9 and int(ev.hp_before) == 10 and int(ev.hp_after) == 19
	check(healed_ok and int(r.actors[gob2[0]].hp) == 19, "M05 腐殖愈合 4+140%×4=9.6 向下取整 9，生命 10→19")
	r = Runtime.new(105)
	cultists = r.add_enemy("enemy_cultist_healer", 1)
	r.add_ally(_dummy(500, 0, 1))
	r.run(1)
	check(str((_events(r, "skill_used")[0] as Dictionary).skill_id) == "basic_attack" and (_events(r, "heal") as Array).is_empty(), "M06 全员满血时祭司不浪费治疗，改为魔法普攻")

	# ===== 5 唤骨术士：召唤、活跃上限、累计上限，不无限召唤 =====
	r = Runtime.new(106)
	var necros: Array = r.add_enemy("enemy_necromancer", 1)
	ally = r.add_ally(_dummy(5000, 0, 1))
	r.run(6)
	check((_events(r, "summon") as Array).size() == 2 and int(r.actors[necros[0]].summon_totals.get("necro_acolytes", 0)) == 2, "M07 术士第 1/4 回合召唤，2 个活跃到上限")
	var first_skeleton := str(_events(r, "summon")[0].summon_id)
	check(r.actors.has(first_skeleton) and bool(r.actors[first_skeleton].is_summon) and str(r.actors[first_skeleton].unit_id) == "enemy_skeleton_familiar", "M07 召唤物是独立可战斗棋子并标记来源")
	# 击杀一个仆从后，累计次数仍为 2，下一次技能可补到累计 3。
	var kill_res: Dictionary = r._deal_damage(ally, first_skeleton, 999, "physical", [], "test_kill", "test")
	check(int(kill_res.hp_damage) > 0 and not bool(r.actors[first_skeleton].alive), "M07 测试场景击杀一个骸骨仆从，空出活跃位")
	r.run(20)
	var summon_events := _events(r, "summon")
	check(summon_events.size() == 3, "M08 补召一次后累计 3 个，此后即使再运行到第 20 回合仍不超召")
	check(int(summon_events[2].round) == 7 and int(r.actors[necros[0]].summon_totals["necro_acolytes"]) == 3, "M08 第 7 回合补召第三只；max_active=2、max_total=3 真正生效")
	var necrosis_basic_after_cap := 0
	for ev in _events(r, "skill_used"):
		if str(ev.actor_id) == str(necros[0]) and str(ev.skill_id) == "basic_attack" and int(ev.round) >= 7:
			necrosis_basic_after_cap += 1
	check(necrosis_basic_after_cap > 0, "M08 召唤额度耗尽后术士改为普攻")

	# ===== 6 复生尸傀：一次 40% 自我复生、净化、二次死亡与重复死亡保护 =====
	r = Runtime.new(107)
	var bound: Array = r.add_enemy("enemy_gravebound", 1)
	ally = r.add_ally({"stats": {"hp": 500, "attack": 10, "speed": 1}})
	r.run(1)
	check(str(_events(r, "skill_used")[0].skill_id) == "skill_gravebound_grave_grip" and int(r.actors[bound[0]].hp) <= 24, "M09 复生尸傀主动使用墓土之握（130% 攻击=7 物理）")
	r = Runtime.new(108)
	bound = r.add_enemy("enemy_gravebound", 1)
	ally = r.add_ally(_dummy(1000, 10, 1))
	var poison_spec: Dictionary = EnemyCatalog.get_enemy("enemy_venom_spitter").skills[0].effects[0].status
	r._apply_status(str(bound[0]), poison_spec, ally, "test_poison")
	check((r.actors[bound[0]].statuses as Array).size() == 1 and int(r.actors[bound[0]].statuses[0].stacks) == 1, "M10 测试前置：尸傀身上有 1 层腐毒负面状态")
	var lethal1: Dictionary = r._deal_damage(ally, str(bound[0]), 999, "physical", [], "test_lethal_1", "test")
	check(bool(lethal1.revived) and bool(r.actors[bound[0]].alive) and int(r.actors[bound[0]].hp) == 13, "M10 首次致命伤害免死并恢复 floor(34×40%)=13 生命")
	check((r.actors[bound[0]].statuses as Array).is_empty() and (_events(r, "death") as Array).is_empty(), "M10 复生同时清除负面状态，未发出死亡事件")
	var revives := _events(r, "revive")
	check(revives.size() == 1 and int(revives[0].hp_after) == 13 and str(revives[0].source) == "passive:passive_gravebound_rebirth", "M10 复生事件记录来源与恢复后生命")
	var lethal2: Dictionary = r._deal_damage(ally, str(bound[0]), 999, "physical", [], "test_lethal_2", "test")
	check(not bool(lethal2.revived) and not bool(r.actors[bound[0]].alive) and int(r.actors[bound[0]].hp) == 0, "M11 同一场第二次致命伤害真实死亡，不再复生")
	check((_events(r, "revive") as Array).size() == 1 and (_events(r, "death") as Array).size() == 1, "M11 复生事件仍为 1，死亡事件恰为 1")
	var wasted: Dictionary = r._deal_damage(ally, str(bound[0]), 999, "physical", [], "test_dead_again", "test")
	check(int(wasted.hp_damage) == 0 and (_events(r, "death") as Array).size() == 1 and int(r.actors[bound[0]].death_emissions) == 1, "M12 对已死亡单位的后续伤害不再产生重复死亡事件")

	# ===== 7 毒囊蛛：中毒层数、逐层伤害、上限、持续时间结束 =====
	r = Runtime.new(109)
	var spiders: Array = r.add_enemy("enemy_venom_spitter", 1)
	var tank_enemy: Array = r.add_enemy("enemy_ironback", 1)
	ally = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
	r.run(12)
	var applied := _events(r, "status_applied")
	var refreshed := _events(r, "status_refresh")
	check(applied.size() == 1 and str(applied[0].status_id) == "status_venom_blight" and str(applied[0].kind) == "dot", "M13 毒囊蛛施加腐毒 DoT")
	check(refreshed.size() >= 4, "M13 再次喷吐刷新并叠加腐毒")
	var max_stack_event := 0
	for ev in applied + refreshed:
		max_stack_event = maxi(max_stack_event, int(ev.stacks))
	check(max_stack_event == 5, "M14 连续叠加最终达到 5 层上限")
	var poison_state: Dictionary = {}
	for st in r.actors[ally].statuses:
		if str(st.effect_id) == "status_venom_blight":
			poison_state = st
	check(not poison_state.is_empty() and int(poison_state.stacks) == 5 and int(poison_state.max_stacks) == 5, "M14 状态真实存在于受击棋子，stacks 与 max_stacks 均为 5")
	# 击杀毒囊蛛，保留另一只敌人让战斗继续，观察毒在 3 回合持续后到期。
	r._deal_damage(ally, str(spiders[0]), 9999, "physical", [], "test_kill_spider", "test")
	r.run(13)
	var ticks := _events(r, "status_tick")
	check(ticks.size() == 13, "M15 每个木桩回合开始结算一次毒，13 回合共 13 跳")
	var tick_damages: Array = []
	for ev in ticks:
		tick_damages.append(int(ev.damage))
		check(str(ev.damage_type) == "magic" and int(ev.stacks) >= 1 and int(ev.stacks) <= 5, "M15 每跳为魔法伤害且层数不超过 5")
	check(tick_damages.slice(0, 5) == [3, 3, 6, 6, 9], "M15 早期跳伤 3/3/6/6/9：层数真实放大每跳伤害且未超 15")
	check(tick_damages.max() == 15, "M15 5 层时每跳 3×5=15，未出现指数膨胀")
	var dot_hp_total := 0
	for ev in _events(r, "damage"):
		if str(ev.target) == ally and (ev.tags as Array).has("dot"):
			dot_hp_total += int(ev.hp_damage)
	var tick_total := 0
	for n in tick_damages:
		tick_total += int(n)
	check(dot_hp_total == tick_total, "M16 毒伤事件合计等于实际扣血合计")
	var still_poisoned := false
	for st in r.actors[ally].statuses:
		if str(st.effect_id) == "status_venom_blight":
			still_poisoned = true
	check(not still_poisoned and _events(r, "status_expired").size() >= 1 and int(r.actors[ally].hp) == 5000 - dot_hp_total - _non_dot_damage_to(r, ally), "M16 停止补毒后 3 回合结束腐毒到期移除")

	# ===== 8 爆裂菌人：AoE 打全部敌人 =====
	r = Runtime.new(110)
	var bombers: Array = r.add_enemy("enemy_bomber", 1)
	ally_a = r.add_ally({"stats": {"hp": 200, "attack": 0, "speed": 1}})
	ally_b = r.add_ally({"stats": {"hp": 200, "attack": 0, "speed": 1}})
	r.run(1)
	check(str(_events(r, "skill_used")[0].skill_id) == "skill_bomber_spore_burst", "M17 爆裂菌人第 1 回合使用孢子爆裂")
	var aoe_targets: Array = []
	for ev in _events(r, "damage"):
		if str(ev.source) == str(bombers[0]) and int(ev.final) == 4 and (ev.tags as Array).has("aoe"):
			aoe_targets.append(str(ev.target))
	check(aoe_targets.size() == 2 and aoe_targets.has(ally_a) and aoe_targets.has(ally_b), "M17 一次范围攻击实际命中两个不同敌人")
	check(int(r.actors[ally_a].hp) == 196 and int(r.actors[ally_b].hp) == 196, "M17 AoE 魔法伤害=floor(6×75%)=4，各自扣血")

	# ===== 9 哀嚎幽魂：恐惧控制、跳过行动、到期恢复 =====
	r = Runtime.new(111)
	var wraiths: Array = r.add_enemy("enemy_wraith", 1)
	ally_a = r.add_ally({"stats": {"hp": 200, "attack": 5, "speed": 1}})
	ally_b = r.add_ally({"stats": {"hp": 200, "attack": 20, "speed": 1}})
	r.run(1)
	check(str(_events(r, "skill_used")[0].skill_id) == "skill_wraith_terror_wail" and str(_events(r, "skill_used")[0].target_id) == ally_b, "M18 哀嚎锁定攻击最高的棋子")
	var stopped := _events(r, "action_skipped")
	check(stopped.size() == 1 and str(stopped[0].actor_id) == ally_b and str(stopped[0].reason) == "control", "M18 被恐惧的棋子跳过行动")
	var b_acted := false
	for ev in _events(r, "skill_used"):
		if str(ev.actor_id) == ally_b:
			b_acted = true
	check(not b_acted and int(r.actors[wraiths[0]].hp) == 24 - 5, "M18 幽魂未被高攻棋子击杀，只承受另一个友军 5 点伤害")
	check((r.actors[ally_b].statuses as Array).is_empty() and _events(r, "status_expired").size() == 1, "M18 恐惧持续 1 回合后自动移除")
	r.run(2)
	var b_acted_later := false
	for ev in _events(r, "skill_used"):
		if str(ev.actor_id) == ally_b:
			b_acted_later = true
	check(b_acted_later, "M19 控制结束后该棋子恢复行动")

	# ===== 10 岩甲蛮兵：重击最高攻击目标 =====
	r = Runtime.new(112)
	var brutes: Array = r.add_enemy("enemy_brute", 1)
	ally_a = r.add_ally({"stats": {"hp": 200, "attack": 4, "speed": 1}})
	ally_b = r.add_ally({"stats": {"hp": 200, "attack": 12, "speed": 1}})
	r.run(1)
	var brute_hit := false
	for ev in _events(r, "damage"):
		if str(ev.source) == str(brutes[0]) and str(ev.skill_id) == "skill_brute_bone_crusher":
			brute_hit = str(ev.target) == ally_b and int(ev.final) == 15 and str(ev.damage_type) == "physical"
	check(brute_hit and int(r.actors[ally_b].hp) == 185, "M20 碎骨重击 170%×9=15.3 取整 15，命中最高攻击目标")

	# ===== 11 黑铁盾卫：为生命比例最低友方加盾（包括自己） =====
	r = Runtime.new(113)
	var gob3: Array = r.add_enemy("enemy_goblin", 1)
	var guards: Array = r.add_enemy("enemy_shieldbearer", 1)
	r.add_ally(_dummy(500, 0, 1))
	r.actors[gob3[0]]["hp"] = 10
	r.run(1)
	var guard_cast := _events(r, "skill_used")
	check(str(guard_cast[1].skill_id) == "skill_shieldbearer_black_guard" and str(guard_cast[1].target_id) == str(gob3[0]), "M21 盾卫为生命比例最低的受伤同伴施加护盾")
	check(int(r.actors[gob3[0]].shield) == 4 and (_events(r, "shield_gained") as Array).size() == 1, "M21 护盾为被保护者最大生命 26×18%=4.68 向下取整 4")
	r = Runtime.new(114)
	guards = r.add_enemy("enemy_shieldbearer", 1)
	r.add_ally(_dummy(500, 0, 1))
	r.run(1)
	check(str(_events(r, "skill_used")[0].target_id) == str(guards[0]) and int(r.actors[guards[0]].shield) == 7, "M22 独自满血时盾卫以自己为目标，获得 floor(40×18%)=7 护盾")

	# ===== 12 影刃刺客：高速、优先最低当前生命、高倍率 =====
	r = Runtime.new(115)
	var assassins: Array = r.add_enemy("enemy_assassin", 1)
	ally_a = r.add_ally({"stats": {"hp": 100, "attack": 0, "speed": 1}})
	ally_b = r.add_ally({"stats": {"hp": 50, "attack": 0, "speed": 1}})
	r.run(1)
	check(str(_events(r, "skill_used")[0].skill_id) == "skill_assassin_execute" and str(_events(r, "skill_used")[0].target_id) == ally_b, "M23 刺客处决当前生命最低的棋子")
	var execute_ok := false
	for ev in _events(r, "damage"):
		if str(ev.source) == str(assassins[0]):
			execute_ok = str(ev.target) == ally_b and int(ev.final) == 16 and int(ev.hp_after) == 34
	check(execute_ok and int(r.actors[ally_a].hp) == 100, "M23 影袭处决 10×160%=16，50→34，另一目标未受伤")

	# ===== 通用：固定种子一致性、事件 JSON 可序列化、无效输入不崩溃 =====
	var ra: Variant = Runtime.new(777)
	ra.add_enemy("enemy_goblin", 2)
	ra.add_ally({"stats": {"hp": 1000, "attack": 15, "speed": 5}})
	var sum_a: Dictionary = ra.run(20)
	var rb: Variant = Runtime.new(777)
	rb.add_enemy("enemy_goblin", 2)
	rb.add_ally({"stats": {"hp": 1000, "attack": 15, "speed": 5}})
	var sum_b: Dictionary = rb.run(20)
	check(sum_a == sum_b and ra.events == rb.events, "M24 同种子同输入两次模拟结果与全部事件完全一致")
	var json_text := JSON.stringify(ra.snapshot())
	check(json_text.length() > 100 and JSON.parse_string(json_text) is Dictionary, "M24 快照/事件日志可 JSON 序列化")
	check(str(sum_a.result) == "ally_win" and int(sum_a.rounds) > 0, "M24 正常分出胜负：木桩击败两只哥布林")
	var bad: Variant = Runtime.new(1)
	check((bad.add_enemy("enemy_missing", 1) as Array).is_empty() and (bad.add_enemy("enemy_sapling__bad", 1) as Array).is_empty(), "M25 未知敌人/悖论复合输入安全返回空")
	var zero: Variant = Runtime.new(2)
	check(str(zero.run(5).result) == "draw" and not bool(zero.summary().timed_out), "M25 空场景立即结束为 draw，不崩溃不挂起且不误报超时")

	print("DSH3 MONSTERS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _non_dot_damage_to(r: Variant, target_id: String) -> int:
	var total := 0
	for ev in r.events_of_type("damage"):
		if str(ev.target) == target_id and not (ev.tags as Array).has("dot"):
			total += int(ev.hp_damage)
	return total
