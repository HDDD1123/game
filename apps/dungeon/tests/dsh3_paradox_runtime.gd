extends SceneTree
## DSH3 悖论在事件运行时中的实际行为：敌方完整版、友方纯强化、确定性随机、周期/上限、复活/叠加/组合。
## 友方数据直接读取 DSH6 现有 data/items/items.json（前四条）与 DSH3 提案（后四条）。

const Runtime = preload("res://core/enemies/enemy_runtime.gd")
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func near(a: float, b: float, eps: float = 0.0001) -> bool:
	return absf(a - b) <= eps

func _read_json(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func _public_item(item_id: String) -> Dictionary:
	for item in _read_json("res://data/items/items.json").get("items", []):
		if str(item.get("item_id", "")) == item_id:
			return item
	return {}

func _proposal(item_id: String) -> Dictionary:
	return ParadoxCatalog.proposed_item(item_id)

func _damage_from(r: Variant, source_id: String) -> Array:
	var out: Array = []
	for ev in r.events_of_type("damage"):
		if str(ev.source) == source_id:
			out.append(ev)
	return out

func _triggers(r: Variant, paradox_id: String, side: String = "") -> Array:
	var out: Array = []
	for ev in r.events_of_type("paradox_triggered"):
		if str(ev.get("paradox_id", "")) == paradox_id and (side.is_empty() or str(ev.get("side", "")) == side):
			out.append(ev)
	return out

func _initialize() -> void:
	EnemyCatalog.reload()
	ParadoxCatalog.reload()

	# ============ 1. 芝诺的乌龟：实际伤害实例被减半，低伤害不抬高，仍有击杀路径 ============
	var r: Variant = Runtime.new(301)
	var z_ids: Array = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_zeno"]})
	var z_enemy: String = str(z_ids[0])
	var ally: String = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
	check(str(r.actors[z_enemy].unit_id) == "enemy_ironback__paradox_zeno" and r.actors[z_enemy].paradox_ids == ["paradox_zeno"], "PZ01 普通怪+悖论成功构造黑暗悖论体并进入运行时")
	var d1: Dictionary = r._deal_damage(ally, z_enemy, 60, "physical", [], "test_zeno_1", "test")
	check(int(d1.event.final) == 46 and int(d1.event.hp_damage) == 46 and int(r.actors[z_enemy].hp) == 46, "PZ02 岩龟 92 血受到 60 物理→上限一半 46，实际扣 46")
	var z_step: Array = d1.event.paradox_steps
	check(z_step.size() == 1 and str(z_step[0].paradox_id) == "paradox_zeno" and str(z_step[0].side) == "enemy" and int(z_step[0].cap) == 46, "PZ02 伤害事件记录芝诺触发、上限与敌方侧")
	check(_triggers(r, "paradox_zeno", "enemy").size() == 1, "PZ02 paradox_triggered 事件同步发出")
	var d2: Dictionary = r._deal_damage(ally, z_enemy, 10, "physical", [], "test_zeno_2", "test")
	check(int(d2.event.final) == 10 and int(r.actors[z_enemy].hp) == 36 and (d2.event.paradox_steps as Array).is_empty(), "PZ03 当前 46 血上限 23，但原本 10 点伤害保持 10，不被抬高也不误报触发")
	var d3: Dictionary = r._deal_damage(ally, z_enemy, 999, "magic", [], "test_zeno_3", "test")
	check(int(d3.event.final) == 18 and int(r.actors[z_enemy].hp) == 18 and bool(r.actors[z_enemy].alive), "PZ04 36 血受到 999 魔法→18，不会一击秒杀")
	var d4: Dictionary = r._deal_damage(ally, z_enemy, 999, "magic", [], "test_zeno_4", "test")
	check(int(d4.event.final) == 9 and int(r.actors[z_enemy].hp) == 9, "PZ05 18 血→上限 9，剩 9 血")
	var d5: Dictionary = r._deal_damage(ally, z_enemy, 999, "magic", [], "test_zeno_5", "test")
	check(int(d5.event.final) == 8 and int(r.actors[z_enemy].hp) == 1, "PZ06 9 血时一半 4.5 低于固定最低上限 8，伤害 8，剩 1 血")
	var d6: Dictionary = r._deal_damage(ally, z_enemy, 1, "physical", [], "test_zeno_6", "test")
	check(int(d6.event.final) == 1 and not bool(r.actors[z_enemy].alive) and bool(d6.event.lethal), "PZ07 1 血时受到 1 点物理伤害正常死亡：最低上限只限高不锁血")
	r = Runtime.new(302)
	var z_true_ids: Array = r.add_enemy("enemy_goblin", 1, {"paradox_ids": ["paradox_zeno"]})
	ally = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
	var d_true: Dictionary = r._deal_damage(ally, str(z_true_ids[0]), 999, "true", [], "test_true", "test")
	check(int(d_true.event.final) == 999 and not bool(r.actors[str(z_true_ids[0])].alive) and _triggers(r, "paradox_zeno").is_empty(), "PZ08 真实伤害不受芝诺限制（区别于物理/魔法）")
	# 友方纯强化：使用 DSH6 现有 accessory_zeno 的 ModifierData。
	var zeno_item := _public_item("accessory_zeno")
	r = Runtime.new(303)
	var src_enemy: Array = r.add_enemy("enemy_goblin", 1)
	var zeno_ally: String = r.add_ally({"stats": {"hp": 100, "attack": 0, "speed": 1}, "active_modifiers": zeno_item.effects})
	var fd1: Dictionary = r._deal_damage(str(src_enemy[0]), zeno_ally, 60, "physical", [], "test_friendly_zeno", "test")
	check(zeno_item.effects[0].stat == "damage_cap_ratio" and int(fd1.event.final) == 50 and int(r.actors[zeno_ally].hp) == 50, "PZ09 友方芝诺（现有 DSH6 饰品 .5）同样把 60 伤害封到 50")
	var fd2: Dictionary = r._deal_damage(str(src_enemy[0]), zeno_ally, 7, "physical", [], "test_friendly_zeno_low", "test")
	check(int(fd2.event.final) == 7 and int(r.actors[zeno_ally].hp) == 43, "PZ10 友方低伤害 7 保持 7，不被提高到上限")
	check(_triggers(r, "paradox_zeno", "friendly").size() == 1, "PZ10 友方触发日志 side=friendly")

	# ============ 2. 观察者效应：只数真实存活锁定者（去重），AoE 不算锁定，友方同样获益 ============
	var o_boss_ids: Array = []
	var o_target: String = ""
	for lockers_total in [0, 1, 3, 5]:
		r = Runtime.new(310 + lockers_total)
		o_boss_ids = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_observer"]})
		o_target = str(o_boss_ids[0])
		var attackers: Array = []
		if lockers_total == 0:
			ally = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
			# 直接结算时没有任何棋子宣布锁定。
			var zero_hit: Dictionary = r._deal_damage(ally, o_target, 20, "physical", [], "test_obs0", "test")
			check(int(zero_hit.event.final) == 20 and _triggers(r, "paradox_observer").is_empty(), "PO01 0 个锁定时不触发减伤，20 伤害原样")
		else:
			for i in range(lockers_total):
				attackers.append(r.add_ally({"stats": {"hp": 5000, "attack": 20, "speed": 1}}))
			r.run(1)
			var hits_from_allies := _damage_from(r, str(attackers[0]))
			var expected_final := 20
			if lockers_total == 1:
				expected_final = 18
			elif lockers_total == 3:
				expected_final = 14
			elif lockers_total == 5:
				expected_final = 12
			var hit_check: Array = []
			for ev in r.events_of_type("damage"):
				if (attackers as Array).has(str(ev.source)) and str(ev.target) == o_target:
					hit_check.append(ev)
			check(hit_check.size() == lockers_total, "PO02 %d 个棋子普攻均真实命中" % lockers_total)
			var all_expected := true
			for ev in hit_check:
				if int(ev.final) != expected_final:
					all_expected = false
			check(all_expected, "PO02 %d 个锁定者时每次 20 伤害实际变为 %d" % [lockers_total, expected_final])
			var obs_trig := _triggers(r, "paradox_observer", "enemy")
			if lockers_total >= 1:
				check(obs_trig.size() >= 1 and int(obs_trig[0].locked_count) == lockers_total, "PO03 触发日志记录实际锁定数 %d" % lockers_total)
				if lockers_total == 5:
					check(near(float(obs_trig[0].reduction), 0.4) and bool(r.actors[o_target].locked_by.has(str(attackers[4]))), "PO03 5 锁减伤封顶 40%，锁集合含第 5 个真实棋子")
			if lockers_total == 5:
				check(int(r.actors[o_target].hp) == 52 and int(r.actors[o_target].shield) == 0, "PO04 5 锁时 5×12=60 全额命中：先由 20 护盾吸收，再扣 40 生命，92→52")
				# 已死亡/不再存活的锁定者不计入。
				r.actors[attackers[0]]["alive"] = false
				var after_dead_locker: Dictionary = r._deal_damage(ally, o_target, 20, "physical", [], "test_obs_dead_locker", "test")
				check(int(after_dead_locker.event.final) == 12, "PO05 名单中一个锁定者死亡后，实际存活锁定者 4 个仍封顶 40%，20→12")
	# AoE 不构成锁定。
	r = Runtime.new(320)
	o_boss_ids = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_observer"]})
	o_target = str(o_boss_ids[0])
	var aoe_ally: String = r.add_ally({
		"stats": {"hp": 5000, "attack": 20, "speed": 10},
		"skills": [{"skill_id": "skill_ally_test_aoe", "name": "测试范围训练", "cooldown": 9, "targeting": "all_enemies", "effects": [{"type": "damage", "target": "all_enemies", "damage_type": "physical", "scaling_stat": "attack", "ratio": 1.0, "flat": 0}], "description": "测试"}]
	})
	r.run(1)
	var aoe_ev: Array = _damage_from(r, aoe_ally)
	check(aoe_ev.size() == 1 and int(aoe_ev[0].final) == 20 and _triggers(r, "paradox_observer").is_empty(), "PO06 只使用全体范围技能的棋子不锁定也不触发观察者，20 伤害不减免")
	check((r.actors[o_target].locked_by as Array).is_empty(), "PO06 岩龟的锁定集合为空")
	# 友方纯强化：使用现有 DSH6 accessory_observer（每锁 .1）。
	var observer_item := _public_item("accessory_observer")
	r = Runtime.new(321)
	var gob_attackers: Array = r.add_enemy("enemy_goblin", 3)
	var obs_ally: String = r.add_ally({"stats": {"hp": 100, "attack": 0, "speed": 1}, "active_modifiers": observer_item.effects})
	r.run(1)
	var friendly_goblin_hits: Array = []
	for ev in r.events_of_type("damage"):
		if (gob_attackers as Array).has(str(ev.source)) and str(ev.target) == obs_ally:
			friendly_goblin_hits.append(ev)
	check(friendly_goblin_hits.size() == 3 and int(friendly_goblin_hits[0].final) == 6, "PO07 友方观察者被 3 个哥布林普攻锁定时，每个 9 点伏击伤害 9×70%=6.3 向下取整 6")
	check(int(r.actors[obs_ally].hp) == 100 - 18, "PO07 三次 9→6 实际只损失 18 生命")
	var f_obs := _triggers(r, "paradox_observer", "friendly")
	check(f_obs.size() == 3 and int(f_obs[0].locked_count) == 3, "PO07 友方日志记录 3 个锁定者、纯减伤")

	# ============ 3. 薛定谔的猫：敌方 1/双倍，友方只双倍或只受 1，同种子复现 ============
	var enemy_quantum_seqs: Array = []
	for seed_value in [401, 401, 402]:
		r = Runtime.new(seed_value)
		var q_ids: Array = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_schrodinger"]})
		var q_enemy: String = str(q_ids[0])
		ally = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
		r.actors[q_enemy]["max_hp"] = 1000000
		r.actors[q_enemy]["hp"] = 1000000
		var seq: Array = []
		for i in range(48):
			var hit: Dictionary = r._deal_damage(ally, q_enemy, 10, "magic", [], "test_quantum_in", "test")
			seq.append(int(hit.event.final))
		check((seq as Array).count(1) > 0 and (seq as Array).count(20) > 0 and (seq as Array).count(1) + (seq as Array).count(20) == seq.size(), "PS01 敌方受击 48 次只出现 1 或双倍 20，两种量子态均实际出现")
		enemy_quantum_seqs.append(seq)
	check(enemy_quantum_seqs[0] == enemy_quantum_seqs[1], "PS02 同种子两次 48 连掷序列完全相同")
	check(enemy_quantum_seqs[0] != enemy_quantum_seqs[2], "PS03 不同种子随机序列不同")
	# 敌方造成伤害方向。
	r = Runtime.new(410)
	var q_att_ids: Array = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_schrodinger"]})
	ally = r.add_ally({"stats": {"hp": 1000000, "attack": 0, "speed": 1}})
	var outgoing_seq: Array = []
	for i in range(48):
		var hit_out: Dictionary = r._deal_damage(str(q_att_ids[0]), ally, 10, "physical", [], "test_quantum_out", "test")
		outgoing_seq.append(int(hit_out.event.final))
	check((outgoing_seq as Array).count(1) > 0 and (outgoing_seq as Array).count(20) > 0 and (outgoing_seq as Array).count(1) + (outgoing_seq as Array).count(20) == 48, "PS04 敌方造成伤害 48 次同样各概率出现 1 与双倍，没有第三种结果")
	r = Runtime.new(411)
	q_att_ids = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_schrodinger"]})
	ally = r.add_ally({"stats": {"hp": 1000000, "attack": 0, "speed": 1}})
	var steps_ok := true
	for i in range(20):
		var each: Dictionary = r._deal_damage(str(q_att_ids[0]), ally, 13, "physical", [], "test_once", "test")
		if (each.event.paradox_steps as Array).size() != 1:
			steps_ok = false
	check(steps_ok, "PS05 每个伤害事件造成方向恰好触发一次，不会对转化结果递归再掷骰")
	# 友方纯强化——造成伤害用现有 DSH6 物品（.25）：只会 20 或 40。
	var sch_item := _public_item("accessory_schrodinger")
	r = Runtime.new(420)
	var dummy_enemies: Array = r.add_enemy("enemy_ironback", 1, {"depth": 1000})
	var q_ally: String = r.add_ally({"stats": {"hp": 1000000, "attack": 0, "speed": 1}, "active_modifiers": sch_item.effects})
	r.actors[str(dummy_enemies[0])]["max_hp"] = 1000000
	r.actors[str(dummy_enemies[0])]["hp"] = 1000000
	var friendly_out_seq: Array = []
	for i in range(64):
		var fo: Dictionary = r._deal_damage(q_ally, str(dummy_enemies[0]), 20, "physical", [], "test_friendly_quantum_out", "test")
		friendly_out_seq.append(int(fo.event.final))
	check((friendly_out_seq as Array).count(40) > 0 and (friendly_out_seq as Array).count(20) > 0 and (friendly_out_seq as Array).count(40) + (friendly_out_seq as Array).count(20) == 64, "PS06 友方造成伤害 64 次只出现 20 或翻倍 40，概率事件真实生效且绝不变成 1")
	check(friendly_out_seq.min() >= 20, "PS06 友方输出随机结果永不低于原始伤害")
	# 友方纯强化——受到伤害：只会 1 或 20，绝不 40。
	r = Runtime.new(421)
	var q_fsource: Array = r.add_enemy("enemy_goblin", 1)
	q_ally = r.add_ally({"stats": {"hp": 1000000, "attack": 0, "speed": 1}, "active_modifiers": sch_item.effects})
	var friendly_in_seq: Array = []
	for i in range(64):
		var fi: Dictionary = r._deal_damage(str(q_fsource[0]), q_ally, 20, "physical", [], "test_friendly_quantum_in", "test")
		friendly_in_seq.append(int(fi.event.final))
	check((friendly_in_seq as Array).count(1) > 0 and (friendly_in_seq as Array).count(20) > 0 and (friendly_in_seq as Array).count(1) + (friendly_in_seq as Array).count(20) == 64, "PS07 友方受到伤害 64 次只出现 1 或保持 20，概率事件真实生效")
	check(friendly_in_seq.max() <= 20, "PS07 友方受击随机结果永不高于原始伤害")
	check(_triggers(r, "paradox_schrodinger", "friendly").size() == (friendly_in_seq as Array).count(1), "PS07 友方受击触发次数等于实际变 1 的次数（坏结果才算触发）")

	# ============ 4. 忒修斯之船：周期、基础快照、硬上限、只净化1个负面、不复制召唤物/自己 ============
	r = Runtime.new(501)
	var th_ids: Array = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_theseus"]})
	var th_enemy: String = str(th_ids[0])
	var src_a: String = r.add_ally({"stats": {"hp": 5000, "attack": 100, "defense": 80, "speed": 1}})
	var src_b: String = r.add_ally({"stats": {"hp": 5000, "attack": 80, "defense": 20, "speed": 1}})
	r.actors[th_enemy]["max_hp"] = 100000
	r.actors[th_enemy]["hp"] = 100000
	var debuff_spec := {"effect_id": "status_test_debuff_a", "name": "测试负面甲", "kind": "debuff", "duration": 99, "stacks": 1, "max_stacks": 1, "modifiers": [], "description": "测试", "source": "test"}
	r._apply_status(th_enemy, debuff_spec, src_a, "test_seed_debuff")
	r.run(12)
	var th_triggers := _triggers(r, "paradox_theseus", "enemy")
	var trigger_rounds: Array = []
	for ev in th_triggers:
		trigger_rounds.append(int(ev.round))
	check(th_triggers.size() == 3 and trigger_rounds == [3, 6, 9], "PT01 每 3 次自身行动触发，且整场上限 3 次（第 3/6/9 回合），第 12 回合不再触发")
	check(r.actors[th_enemy].theseus_bonus == {"attack": 1, "defense": 3} and int(r.actors[th_enemy].theseus_cycles) == 3, "PT02 攻防累计严格封顶为 owner 基础 4/12 的 30%→向下取整 1/3，之后周期不溢出")
	check(near(r.get_effective_stat(th_enemy, "attack"), 5.0) and near(r.get_effective_stat(th_enemy, "defense"), 15.0), "PT02 有效属性由 4/12 提升到 5/15，且仅由基础快照计算")
	check((th_triggers[0].chosen_ids as Array).has(src_a) and (th_triggers[0].chosen_ids as Array).has(src_b) and (th_triggers[0].chosen_ids as Array).size() == 2, "PT03 敌方版本每周期最多拼装两个在场真实棋子")
	check((th_triggers[0].added as Dictionary).attack == 1 and int((th_triggers[0].added as Dictionary).defense) == 3, "PT03 首周期新增攻击 1、防御 3")
	check(int((th_triggers[1].added as Dictionary).attack) == 0 and int((th_triggers[1].added as Dictionary).defense) == 0 and int((th_triggers[2].added as Dictionary).attack) == 0, "PT04 封顶后的后续周期新增为 0，只消耗周期次数")
	check((th_triggers[0].cleansed as Array).has("status_test_debuff_a") and not bool(r.actors[th_enemy].statuses.any(func(s): return str(s.effect_id) == "status_test_debuff_a")), "PT05 首个周期清除自身 1 个负面状态")
	check(bool(th_triggers[0].bonus_cap_reached) and not bool(th_triggers[0].recursive_source_used), "PT05 首周期即达攻防硬上限，事件明确标记已达上限且未使用递归来源")
	check(_triggers(r, "paradox_theseus", "enemy").size() == 3 and r.events_of_type("summon").is_empty(), "PT06 整场 12 回合无任何复制体或召唤产生，非递归不扩编")
	# 友方纯强化：现有 DSH6 periodic_copy_power=1，只复制友方 A2，忽略高属性敌方首领，最多1个来源。
	r = Runtime.new(502);
	var huge_enemy: Array = r.add_enemy("enemy_boss_forgemaw", 1, {"depth": 1000000000})
	var friend_a: String = r.add_ally({"stats": {"hp": 1000000000, "attack": 20, "defense": 5, "speed": 10}, "active_modifiers": _public_item("accessory_theseus").effects})
	var friend_b: String = r.add_ally({"stats": {"hp": 1000000000, "attack": 100, "defense": 80, "speed": 1}})
	r.actors[friend_a]["max_hp"] = 1000000000
	r.actors[friend_a]["hp"] = 1000000000
	r.actors[friend_b]["max_hp"] = 1000000000
	r.actors[friend_b]["hp"] = 1000000000
	# 给持有者两个负面状态，周期只净化其中 1 个；增益只来自友方，不吸取敌方首领的巨额攻击/防御。
	r._apply_status(friend_a, debuff_spec, str(huge_enemy[0]), "test_seed_debuff")
	var debuff_spec_b: Dictionary = debuff_spec.duplicate(true)
	debuff_spec_b["effect_id"] = "status_test_debuff_b"
	debuff_spec_b["name"] = "测试负面乙"
	r._apply_status(friend_a, debuff_spec_b, str(huge_enemy[0]), "test_seed_debuff_b")
	r.run(12)
	var f_th := _triggers(r, "paradox_theseus", "friendly")
	check(f_th.size() == 3 and int(f_th[0].round) == 3 and int(f_th[2].round) == 9, "PT07 友方版本同样每 3 次行动，整场最多 3 次")
	check(f_th[0].chosen_ids == [friend_b] and not (f_th[0].chosen_ids as Array).has(str(huge_enemy[0])), "PT08 友方版本只选择友方来源 [友方B]，绝不复制高属性敌方首领")
	check(int(f_th[0].added.attack) == 6 and int(f_th[0].added.defense) == 1 and r.actors[friend_a].theseus_bonus == {"attack": 6, "defense": 1}, "PT09 从友方B基础 100/80 复制，封顶到持有者基础 20/5 的 30%→6/1；饰品修饰值 1 表示每周期 1 个来源")
	check(near(r.get_effective_stat(friend_a, "attack"), 26.0) and near(r.get_effective_stat(friend_a, "defense"), 6.0), "PT09 友方持有者有效攻防 20/5→26/6，纯增益")
	check((f_th[0].cleansed as Array) == ["status_test_debuff_a"] and (f_th[1].cleansed as Array) == ["status_test_debuff_b"] and (f_th[2].cleansed as Array).is_empty(), "PT10 友方每周期只净化自身 1 个负面：首周期甲、次周期乙、第三周期已无可净化")
	check((r.actors[friend_a].statuses as Array).is_empty() and _triggers(r, "paradox_theseus", "enemy").is_empty(), "PT10 友方负面最终各净化一次，未产生任何敌方强化")
	check(f_th[1].chosen_ids.is_empty() and int(f_th[1].added.attack) == 0 and int(f_th[1].added.defense) == 0, "PT11 第二周期新增加成已为 0，封顶后仍不越界")

	# ============ 5. 祖父悖论：敌方/friendly 各一次回档，二次致命正常死亡 ============
	r = Runtime.new(601)
	var g_ids: Array = r.add_enemy("enemy_goblin", 1, {"paradox_ids": ["paradox_grandfather"]})
	var g_enemy: String = str(g_ids[0])
	ally = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
	r._apply_status(g_enemy, debuff_spec, ally, "test_seed_debuff")
	var g_hit1: Dictionary = r._deal_damage(ally, g_enemy, 999, "physical", [], "test_grandfather_1", "test")
	check(bool(g_hit1.revived) and bool(r.actors[g_enemy].alive) and int(r.actors[g_enemy].hp) == 13, "PG01 敌方哥布林 26 血首次致命→回档到 floor(26×50%)=13，活着")
	check((r.actors[g_enemy].statuses as Array).is_empty() and r.events_of_type("death").is_empty(), "PG01 回档同时清除负面状态，不发死亡事件")
	check(_triggers(r, "paradox_grandfather", "enemy").size() == 1 and r.events_of_type("revive").size() == 1 and int(r.events_of_type("revive")[0].revive_index) == 1, "PG02 回档事件/复活事件各 1 条")
	var g_hit2: Dictionary = r._deal_damage(ally, g_enemy, 999, "physical", [], "test_grandfather_2", "test")
	check(not bool(g_hit2.revived) and not bool(r.actors[g_enemy].alive) and int(r.actors[g_enemy].hp) == 0, "PG03 第二次致命正常死亡，不触发第二次回档")
	check(r.events_of_type("revive").size() == 1 and r.events_of_type("death").size() == 1 and _triggers(r, "paradox_grandfather").size() == 1, "PG03 回档仍只 1 次、死亡事件恰 1 条")
	r._deal_damage(ally, g_enemy, 999, "physical", [], "test_grandfather_after_dead", "test")
	check(r.events_of_type("death").size() == 1, "PG04 对已死单位继续攻击不产生重复死亡")
	# 原生复生 + 祖父回档：两次来源总共两次，仍然有限且每次都只消耗一个来源。
	r = Runtime.new(602)
	var multi_ids: Array = r.add_enemy("enemy_gravebound", 1, {"paradox_ids": ["paradox_grandfather"]})
	ally = r.add_ally({"stats": {"hp": 5000, "attack": 0, "speed": 1}})
	var mg1: Dictionary = r._deal_damage(ally, str(multi_ids[0]), 999, "physical", [], "test_multi_revive_1", "test")
	check(bool(mg1.revived) and int(r.actors[str(multi_ids[0])].hp) == 13, "PG05 尸傀原生复生先消耗：34×40%→13")
	var mg2: Dictionary = r._deal_damage(ally, str(multi_ids[0]), 999, "physical", [], "test_multi_revive_2", "test")
	check(bool(mg2.revived) and int(r.actors[str(multi_ids[0])].hp) == 17 and str(r.events_of_type("revive")[1].source) == "paradox_grandfather", "PG06 第二次致命由祖父回档：floor(34×50%)=17")
	var mg3: Dictionary = r._deal_damage(ally, str(multi_ids[0]), 999, "physical", [], "test_multi_revive_3", "test")
	check(not bool(mg3.revived) and not bool(r.actors[str(multi_ids[0])].alive) and r.events_of_type("revive").size() == 2 and r.events_of_type("death").size() == 1, "PG07 第三次致命真实死亡；多来源总复活次数仍有限为 2")
	# 友方纯强化：使用 DSH3 提案 active_modifiers，值 .25。
	r = Runtime.new(603)
	var g_source: Array = r.add_enemy("enemy_goblin", 1)
	var g_ally: String = r.add_ally({"stats": {"hp": 100, "attack": 10, "speed": 1}, "active_modifiers": _proposal("accessory_grandfather").effects})
	r._apply_status(g_ally, debuff_spec, str(g_source[0]), "test_seed_friendly_debuff")
	var gf1: Dictionary = r._deal_damage(str(g_source[0]), g_ally, 999, "physical", [], "test_friendly_grandfather_1", "test")
	check(bool(gf1.revived) and bool(r.actors[g_ally].alive) and int(r.actors[g_ally].hp) == 25 and (r.actors[g_ally].statuses as Array).is_empty(), "PG08 友方回档到 25% 最大生命并净化，仅我方受益")
	var gf2: Dictionary = r._deal_damage(str(g_source[0]), g_ally, 999, "physical", [], "test_friendly_grandfather_2", "test")
	check(not bool(gf2.revived) and not bool(r.actors[g_ally].alive) and _triggers(r, "paradox_grandfather", "friendly").size() == 1 and _triggers(r, "paradox_grandfather", "enemy").is_empty(), "PG09 友方同样仅回档 1 次，第二次死亡；未触发任何敌方回档")

	# ============ 6. 堆垛悖论：每 5 次实际输出触发一次，清零，不递归，不伤己 ============
	r = Runtime.new(701)
	var s_ids: Array = r.add_enemy("enemy_goblin", 1, {"paradox_ids": ["paradox_sorites"]})
	var s_enemy: String = str(s_ids[0])
	ally = r.add_ally({"stats": {"hp": 20000, "attack": 0, "speed": 1}})
	r.run(10)
	var s_trig := _triggers(r, "paradox_sorites", "enemy")
	var s_rounds: Array = []
	for ev in s_trig:
		s_rounds.append(int(ev.round))
	check(s_trig.size() == 2 and s_rounds == [5, 10], "PH01 哥布林每回合主动输出，第 5/10 次行动各触发一次，共 2 次")
	check(int(s_trig[0].stacks_before) == 4 and int(s_trig[0].stacks_after) == 0 and int(s_trig[0].threshold) == 5 and near(float(s_trig[0].bonus_ratio), 0.35), "PH01 第 5 粒触发时峰值前为 4 层→清零 0，敌方倍率 35%")
	check(int(r.actors[s_enemy].sorites_stacks) == 0 and int(r.actors[s_enemy].actions_taken) == 10, "PH02 10 次行动后层数归零，动作计数 10；追加伤害没有被算作新动作")
	var s_bonus_events: Array = []
	for ev in r.events_of_type("damage"):
		if str(ev.source) == s_enemy and (ev.tags as Array).has("sorites_heap"):
			s_bonus_events.append(ev)
	check(s_bonus_events.size() == 2 and int(s_bonus_events[0].final) == 2 and int(s_bonus_events[1].final) == 2 and str(s_bonus_events[0].damage_type) == "magic", "PH02 两次压垮额外造成 floor(6×35%)=2 点魔法全体伤害，不随时间指数膨胀")
	check(str(s_bonus_events[0].target) == ally, "PH02 敌方堆垛只打击敌对目标")
	# 友方纯强化：DSH3 提案，每 5 次 25% 追加群体魔法伤害，只伤敌人。
	r = Runtime.new(702)
	var s_enemy_ids: Array = r.add_enemy("enemy_ironback", 1, {"depth": 100})
	ally = r.add_ally({"stats": {"hp": 20000, "attack": 10, "speed": 10}, "active_modifiers": _proposal("accessory_sorites").effects})
	r.run(12)
	var fs_trig := _triggers(r, "paradox_sorites", "friendly")
	var fs_rounds: Array = []
	for ev in fs_trig:
		fs_rounds.append(int(ev.round))
	check(fs_trig.size() == 2 and fs_rounds == [5, 10], "PH03 友方每 5 次实际造成伤害的进攻在第 5/10 回合触发，共 2 次")
	check(near(float(fs_trig[0].bonus_ratio), 0.25), "PH03 友方修饰值 25% 被真实读取")
	var fs_bonus: Array = []
	for ev in r.events_of_type("damage"):
		if str(ev.source) == ally and (ev.tags as Array).has("sorites_heap"):
			fs_bonus.append(ev)
	check(fs_bonus.size() == 2 and int(fs_bonus[0].final) == 2 and str(fs_bonus[0].target) == str(s_enemy_ids[0]), "PH04 友方追加伤害 floor(10×25%)=2 只命中敌人")
	check(not bool(r.actors[ally].statuses.any(func(s): return str(s.effect_id) == "status_terror_stun")) and int(r.actors[ally].actions_taken) == 12, "PH04 友方版本不会自伤、自控或额外消耗行动次数")
	r = Runtime.new(703)
	r.add_enemy("enemy_ironback", 1)
	ally = r.add_ally({"stats": {"hp": 2000, "attack": 0, "speed": 10}, "active_modifiers": _proposal("fragment_sorites").effects})
	r.run(12)
	check(_triggers(r, "paradox_sorites").is_empty() and int(r.actors[ally].actions_taken) == 12, "PH05 攻击为 0 未实际造成正伤害时，连续 12 次行动也不叠层/不触发")

	# ============ 7. 红皇后效应：回合增长有上限，敌我都真实增攻 ============
	r = Runtime.new(801)
	var rq_ids: Array = r.add_enemy("enemy_goblin", 1, {"paradox_ids": ["paradox_red_queen"]})
	ally = r.add_ally({"stats": {"hp": 50000, "attack": 0, "speed": 1}})
	r.run(18)
	var rq_trig := _triggers(r, "paradox_red_queen", "enemy")
	check(rq_trig.size() == 10 and int(rq_trig[0].round) == 1 and int(rq_trig[9].round) == 10 and int(r.actors[str(rq_ids[0])].red_queen_stacks) == 10, "PR01 每回合开始 +1 层，仅前 10 回合触发增长；第 18 回合仍为 10 层")
	check(near(r.get_effective_stat(str(rq_ids[0]), "attack"), 6.0 * 1.6), "PR02 敌方哥布林有效攻击 6→9.6（10×6%=60% 封顶）")
	r.run(30)
	check(int(r.actors[str(rq_ids[0])].red_queen_stacks) == 10 and _triggers(r, "paradox_red_queen", "enemy").size() == 10 and near(r.get_effective_stat(str(rq_ids[0]), "attack"), 9.6), "PR03 继续运行到 30 回合层数/攻击/触发次数均不再增长")
	# 友方纯强化：新提案 active_modifiers 6%，同伴由第1回合起每次普攻伤害递增到封顶。
	r = Runtime.new(802)
	var tank_enemy_ids: Array = r.add_enemy("enemy_ironback", 1, {"depth": 100})
	ally = r.add_ally({"stats": {"hp": 1, "attack": 20, "speed": 10}, "active_modifiers": _proposal("accessory_red_queen").effects})
	r.actors[ally]["max_hp"] = 100000
	r.actors[ally]["hp"] = 100000
	r.run(12)
	var frq := _triggers(r, "paradox_red_queen", "friendly")
	check(frq.size() == 10 and int(r.actors[ally].red_queen_stacks) == 10 and near(r.get_effective_stat(ally, "attack"), 32.0), "PR04 友方同样每回合增长至 10 层，攻击 20→32（+60%），只强化持有者")
	var ally_hits: Array = []
	for ev in r.events_of_type("damage"):
		if str(ev.source) == ally and str(ev.skill_id) == "basic_attack":
			ally_hits.append(int(ev.final))
	check(ally_hits == [21, 22, 23, 24, 26, 27, 28, 29, 30, 32, 32, 32], "PR05 12 次实际普攻伤害随层数真实递增并在第 10 回合起封顶 32（不无限增长）")
	check(_triggers(r, "paradox_red_queen", "enemy").is_empty(), "PR05 友方增攻不会给敌人层数")

	# ============ 8. 幸存者偏差：同伴真实死亡才触发、硬上限 4、友方只在我方存活时正面增益 ============
	r = Runtime.new(901)
	var sv_owner_ids: Array = r.add_enemy("enemy_goblin", 1, {"paradox_ids": ["paradox_survivor_bias"]})
	var sv_owner: String = str(sv_owner_ids[0])
	var grave_fodder: Array = r.add_enemy("enemy_gravebound", 1)
	var gob_fodders: Array = r.add_enemy("enemy_goblin", 4)
	ally = r.add_ally({"stats": {"hp": 50000, "attack": 0, "speed": 1}})
	r._deal_damage(ally, str(grave_fodder[0]), 999, "physical", [], "test_fodder_revive", "test")
	check(int(r.actors[sv_owner].survivor_stacks) == 0 and _triggers(r, "paradox_survivor_bias").is_empty(), "PV01 同伴触发原生复生而未真正阵亡时不加层")
	r._deal_damage(ally, str(grave_fodder[0]), 999, "physical", [], "test_fodder_die", "test")
	check(int(r.actors[sv_owner].survivor_stacks) == 1 and near(r.get_effective_stat(sv_owner, "attack"), 6.48) and near(r.get_effective_stat(sv_owner, "defense"), 1.08), "PV01 同伴真正阵亡→持有者 1 层，有效攻防 6→6.48、1→1.08")
	for i in range(4):
		r._deal_damage(ally, str(gob_fodders[i]), 999, "physical", [], "test_more_fodder", "test")
	check(int(r.actors[sv_owner].survivor_stacks) == 4 and near(r.get_effective_stat(sv_owner, "attack"), 6.0 * 1.32) and near(r.get_effective_stat(sv_owner, "defense"), 1.0 * 1.32), "PV02 更多同伴阵亡最终封顶 4 层，有效攻击 6→7.92、防御 1→1.32")
	var sv_gain_events := _triggers(r, "paradox_survivor_bias", "enemy")
	check(sv_gain_events.size() == 4 and int(sv_gain_events[3].stacks_after) == 4, "PV02 有效加层事件仅 4 条，达到上限后的第 5 次死亡不再增加")
	# 友方纯强化：提案 active_modifiers .08，每个敌方阵亡让存活持有者增益，上限 4。
	r = Runtime.new(902)
	var five_enemies: Array = r.add_enemy("enemy_goblin", 6)
	ally = r.add_ally({"stats": {"hp": 1000, "attack": 10, "defense": 5, "speed": 1}, "active_modifiers": _proposal("accessory_survivor_bias").effects})
	r._deal_damage(ally, str(five_enemies[0]), 999, "physical", [], "test_friendly_survivor", "test")
	check(int(r.actors[ally].survivor_stacks) == 1 and near(r.get_effective_stat(ally, "attack"), 10.8) and near(r.get_effective_stat(ally, "defense"), 5.4), "PV03 敌方阵亡→友方持有者 1 层，攻击 10→10.8、防御 5→5.4")
	for i in range(1, 6):
		r._deal_damage(ally, str(five_enemies[i]), 999, "physical", [], "test_friendly_survivor_more", "test")
	check(int(r.actors[ally].survivor_stacks) == 4 and near(r.get_effective_stat(ally, "attack"), 13.2) and near(r.get_effective_stat(ally, "defense"), 6.6) and _triggers(r, "paradox_survivor_bias", "friendly").size() == 4, "PV04 6 个敌方死亡后仍上限 4 层，攻击 10→13.2、防御 5→6.6，纯增益不伤害我方")
	check(r.events_of_type("death").size() >= 6 and bool(r.actors[ally].alive), "PV04 友方存活并实际承受了多次敌方死亡触发")

	# ============ 9. 允许的首领双悖论组合：两台独立引擎、仍有限终止 ============
	r = Runtime.new(1001)
	var combo_boss_ids: Array = r.add_enemy("enemy_boss_treant", 1, {"paradox_ids": ["paradox_grandfather", "paradox_red_queen"]})
	var combo_boss: String = str(combo_boss_ids[0])
	ally = r.add_ally({"stats": {"hp": 500000, "attack": 0, "speed": 1}})
	r.run(15)
	check(str(r.actors[combo_boss].unit_id) == "enemy_boss_treant__paradox_grandfather__paradox_red_queen" and int(r.actors[combo_boss].red_queen_stacks) == 10, "PC01 祖父+红皇后白名单组合可运行，红皇后 15 回合封顶 10 层")
	check(near(r.get_effective_stat(combo_boss, "attack"), 12.0 * 1.6) and int(r.actors[combo_boss].phase_index) == 0, "PC01 未受伤时攻击 12→19.2，首领仍在第一阶段")
	var combo_hit1: Dictionary = r._deal_damage(ally, combo_boss, 99999, "magic", [], "test_combo_lethal_1", "test")
	check(bool(combo_hit1.revived) and bool(r.actors[combo_boss].alive) and int(r.actors[combo_boss].hp) == 160, "PC02 首领祖父回档一次：320×50%=160，并在受伤后按阈值进入疯长")
	check(int(r.actors[combo_boss].phase_index) == 1 and r.events_of_type("summon").size() == 2, "PC02 回档后仍正常走首领阶段逻辑，第二阶段只进一次并召 2 幼体")
	var combo_hit2: Dictionary = r._deal_damage(ally, combo_boss, 99999, "magic", [], "test_combo_lethal_2", "test")
	check(not bool(combo_hit2.revived) and not bool(r.actors[combo_boss].alive) and r.events_of_type("revive").size() == 1 and r.events_of_type("death").size() == 1, "PC03 该组合第二次致命正常死亡，总复活仍只有 1 次（不会循环）")
	# 另一允许组合“红皇后 + 堆垛”：两个增长引擎都硬封顶，30 回合后仍有限。
	r = Runtime.new(1002)
	var combo2_ids: Array = r.add_enemy("enemy_boss_forgemaw", 1, {"paradox_ids": ["paradox_sorites", "paradox_red_queen"]})
	var combo2_boss: String = str(combo2_ids[0])
	ally = r.add_ally({"stats": {"hp": 500000, "attack": 0, "speed": 1}})
	r.run(30)
	var combo2_sorites := _triggers(r, "paradox_sorites", "enemy")
	var combo2_rounds: Array = []
	var combo2_bonus_damage: Array = []
	for ev in combo2_sorites:
		combo2_rounds.append(int(ev.round))
	for ev in r.events_of_type("damage"):
		if str(ev.source) == combo2_boss and (ev.tags as Array).has("sorites_heap"):
			combo2_bonus_damage.append(int(ev.final))
	check(str(r.actors[combo2_boss].unit_id) == "enemy_boss_forgemaw__paradox_red_queen__paradox_sorites", "PC04 红皇后+堆垛白名单组合可构造完整黑暗悖论体")
	check(int(r.actors[combo2_boss].red_queen_stacks) == 10 and near(r.get_effective_stat(combo2_boss, "attack"), 24.0), "PC04 红皇后使攻击 15→24（+60%）后封顶，30 回合不再增长")
	check(combo2_rounds == [5, 10, 15, 20, 25, 30] and combo2_bonus_damage == [6, 8, 8, 8, 8, 8], "PC05 堆垛每 5 次行动触发，追加伤害随有效攻击从 6 升到 8 后随红皇后一起封顶，不会无限放大")
	check(int(r.actors[combo2_boss].sorites_stacks) == 0 and int(r.actors[combo2_boss].actions_taken) == 30 and r.events_of_type("summon").is_empty() and r.events_of_type("revive").is_empty(), "PC05 触发后层数清零，30 次行动后无额外召唤/复活或复制体，组合可有限终止")

	print("DSH3 PARADOX RUNTIME: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
