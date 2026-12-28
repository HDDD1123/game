extends SceneTree
## DSH3 悖论纯规则输入/输出测试：每条悖论都有边界、封顶、纯增益方向、同种子确定性与反递归断言。

const Rules = preload("res://core/enemies/paradox_engine.gd")
const Catalog = preload("res://core/enemies/paradox_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func near(a: float, b: float, eps: float = 0.000001) -> bool:
	return absf(a - b) <= eps

func _initialize() -> void:
	Catalog.reload()

	# ===== 1. 芝诺的乌龟 =====
	var z_half := Rules.zeno_cap(100, 60, "physical", [], {})
	check(bool(z_half.qualifies) and int(z_half.cap) == 50 and int(z_half.damage) == 50 and bool(z_half.capped), "Z01 100 血受到 60 物理 → 封顶 50")
	var z_magic := Rules.zeno_cap(100, 80, "magic", [], {})
	check(bool(z_magic.capped) and int(z_magic.damage) == 50, "Z02 魔法同样受当前生命一半上限约束")
	var z_low := Rules.zeno_cap(100, 20, "physical", [], {})
	check(not bool(z_low.capped) and int(z_low.damage) == 20 and int(z_low.cap) == 50, "Z03 原伤害低于上限时保持 20，不抬到上限")
	var z_min_low_damage := Rules.zeno_cap(10, 7, "physical", [], {})
	check(bool(z_min_low_damage.qualifies) and int(z_min_low_damage.cap) == 8 and int(z_min_low_damage.damage) == 7 and not bool(z_min_low_damage.capped), "Z04 最低上限 8 不会把 7 点低伤害抬高")
	var z_min_high_damage := Rules.zeno_cap(10, 20, "magic", [], {})
	check(int(z_min_high_damage.cap) == 8 and int(z_min_high_damage.damage) == 8 and bool(z_min_high_damage.capped), "Z05 当前生命 10 时一半为 5，但最低上限托底为 8")
	var z_lethal := Rules.zeno_cap(8, 999, "physical", [], {})
	check(int(z_lethal.cap) == 8 and int(z_lethal.damage) == 8, "Z06 当前生命 8 时上限 8，可以被打出致命伤害，不会锁血不死")
	var z_tiny := Rules.zeno_cap(5, 100, "physical", [], {})
	check(int(z_tiny.cap) == 8 and int(z_tiny.damage) == 8, "Z07 当前生命 5 时伤害至多 8，溢出伤害仍可击杀")
	var z_true := Rules.zeno_cap(100, 60, "true", [], {})
	check(not bool(z_true.qualifies) and int(z_true.damage) == 60 and not bool(z_true.capped), "Z08 真实伤害不属于物理/魔法，不受芝诺上限")
	var z_bypass := Rules.zeno_cap(100, 60, "physical", ["true_damage"], {})
	check(not bool(z_bypass.qualifies) and int(z_bypass.damage) == 60, "Z09 带 true_damage 标签的结算不被上限削减")
	var z_hp_loss := Rules.zeno_cap(100, 60, "magic", ["hp_loss"], {})
	check(not bool(z_hp_loss.qualifies) and int(z_hp_loss.damage) == 60, "Z10 直接损失生命/献祭类效果不误用芝诺")
	var z_zero := Rules.zeno_cap(100, 0, "physical", [], {})
	check(int(z_zero.damage) == 0 and not bool(z_zero.capped), "Z11 零伤害保持零")
	var z_neg := Rules.zeno_cap(100, -30, "physical", [], {})
	check(int(z_neg.damage) == 0, "Z12 负伤害被钳为 0，不变成治疗")
	var z_custom := Rules.zeno_cap(20, 20, "physical", [], {"ratio": 0.5, "min_cap": 12, "qualifying_damage_types": ["physical", "magic"], "bypass_tags": ["true_damage"]})
	check(int(z_custom.cap) == 12 and int(z_custom.damage) == 12, "Z13 可配置最低上限 12 生效")
	var z_custom_low := Rules.zeno_cap(20, 11, "physical", [], {"ratio": 0.5, "min_cap": 12, "qualifying_damage_types": ["physical", "magic"], "bypass_tags": ["true_damage"]})
	check(int(z_custom_low.damage) == 11 and not bool(z_custom_low.capped), "Z14 自定义最低上限仍不抬高低伤害")
	for hp in [1, 2, 3, 5, 8, 9, 10, 11, 15, 16, 17, 50, 99, 100, 101, 250]:
		for raw in [1, 2, 4, 7, 8, 9, 20, 49, 50, 51, 100, 999]:
			var r := Rules.zeno_cap(hp, raw, "magic", [], {})
			check(int(r.damage) <= raw, "Z15 芝诺永不放大伤害 hp=%d raw=%d" % [hp, raw])
			check(int(r.damage) <= int(r.cap), "Z15 芝诺结果不超过上限 hp=%d raw=%d" % [hp, raw])
			check(int(r.cap) >= 8 and int(r.cap) >= int(floor(float(hp) * 0.5)), "Z15 上限托底与当前生命一半同时成立")

	# ===== 2. 观察者效应 =====
	var expected_reduction := [0.0, 0.1, 0.2, 0.3, 0.4, 0.4, 0.4, 0.4]
	for n in range(expected_reduction.size()):
		var o := Rules.observer_reduction(n, {})
		check(near(float(o.reduction), float(expected_reduction[n])), "O01 锁定 %d 个时减伤 %.1f" % [n, expected_reduction[n]])
		if n >= 4:
			check(bool(o.capped), "O02 锁定 %d 个达到/超过减伤上限" % n)
	var o_neg := Rules.observer_reduction(-5, {})
	check(near(float(o_neg.reduction), 0.0) and int(o_neg.locked_count) == 0, "O03 负锁定数按 0 处理")
	check(Rules.observer_apply(100, 0, {}) == 100, "O04 无锁定时不减免")
	check(Rules.observer_apply(100, 1, {}) == 90, "O05 1 锁 100→90")
	check(Rules.observer_apply(100, 3, {}) == 70, "O06 3 锁 100→70")
	check(Rules.observer_apply(100, 4, {}) == 60, "O07 4 锁 100→60")
	check(Rules.observer_apply(100, 40, {}) == 60, "O08 40 锁仍封顶 40%，100→60")
	check(Rules.observer_apply(7, 2, {}) == 5, "O09 7 点伤害在 20% 减伤后向下取整为 5")
	check(Rules.observer_apply(1, 40, {}) == 1, "O10 正伤害至少保留 1，不会减成 0 形成无解")
	check(Rules.observer_apply(0, 4, {}) == 0, "O11 零伤害保持零")
	var o_custom := Rules.observer_reduction(3, {"per_lock": 0.25, "max_reduction": 0.5})
	check(near(float(o_custom.reduction), 0.5) and bool(o_custom.capped), "O12 自定义每锁 25%、上限 50%，3 锁封顶")
	check(Rules.observer_apply(80, 3, {"per_lock": 0.25, "max_reduction": 0.5}) == 40, "O13 自定义上限应用到伤害 80→40")
	for dmg in [1, 2, 3, 7, 10, 37, 100]:
		for locks in [0, 1, 2, 3, 4, 5, 10, 999]:
			var out_dmg := Rules.observer_apply(dmg, locks, {})
			check(out_dmg >= 1 and out_dmg <= dmg, "O14 观察者只减伤且保留正伤害 dmg=%d locks=%d" % [dmg, locks])

	# ===== 3. 薛定谔的猫：敌方 50/50，友方纯增益 =====
	var s_low := Rules.schrodinger_transform(20, 0.499999, "enemy_outgoing", {})
	check(int(s_low.damage) == 1 and str(s_low.outcome) == "low_one" and bool(s_low.triggered), "S01 敌方造成伤害 roll<0.5 → 1")
	var s_high := Rules.schrodinger_transform(20, 0.5, "enemy_outgoing", {})
	check(int(s_high.damage) == 40 and str(s_high.outcome) == "high_double" and bool(s_high.triggered), "S02 敌方造成伤害 roll>=0.5 → 双倍")
	var s_in_low := Rules.schrodinger_transform(13, 0.0, "enemy_incoming", {})
	check(int(s_in_low.damage) == 1 and str(s_in_low.outcome) == "low_one", "S03 敌方受到伤害 roll=0 → 1")
	var s_in_high := Rules.schrodinger_transform(13, 0.999999, "enemy_incoming", {})
	check(int(s_in_high.damage) == 26 and str(s_in_high.outcome) == "high_double", "S04 敌方受到伤害 roll≈1 → 双倍")
	var s_one_low := Rules.schrodinger_transform(1, 0.1, "enemy_outgoing", {})
	check(int(s_one_low.damage) == 1 and bool(s_one_low.triggered), "S05 原始 1 点遇低结果仍为 1")
	var s_one_high := Rules.schrodinger_transform(1, 0.9, "enemy_outgoing", {})
	check(int(s_one_high.damage) == 2, "S06 原始 1 点遇高结果变为 2")
	var s_zero := Rules.schrodinger_transform(0, 0.1, "enemy_incoming", {})
	check(int(s_zero.damage) == 0 and not bool(s_zero.triggered), "S07 零伤害不掷骰不变 1")
	var s_neg := Rules.schrodinger_transform(-5, 0.1, "enemy_incoming", {})
	check(int(s_neg.damage) == 0 and not bool(s_neg.triggered), "S08 负伤害不转换为治疗")
	var enemy_low_count := 0
	var enemy_high_count := 0
	for i in range(1000):
		var roll := float(i) / 1000.0
		var out := Rules.schrodinger_transform(10, roll, "enemy_incoming", {})
		if int(out.damage) == 1:
			enemy_low_count += 1
		elif int(out.damage) == 20:
			enemy_high_count += 1
	check(enemy_low_count == 500 and enemy_high_count == 500, "S09 敌方 1000 个均匀 roll：500 次 1、500 次双倍")
	# 友方造成伤害：只会双倍或保持，绝不减伤。
	var good_out_double := Rules.schrodinger_transform(20, 0.249999, "friendly_outgoing", {})
	check(int(good_out_double.damage) == 40 and str(good_out_double.outcome) == "boon_double", "S10 友方造成伤害 roll<0.25 → 双倍")
	var good_out_hold := Rules.schrodinger_transform(20, 0.25, "friendly_outgoing", {})
	check(int(good_out_hold.damage) == 20 and not bool(good_out_hold.triggered), "S11 友方未触发时保持原伤害")
	var good_out_never_reduced := true
	for i in range(1000):
		var go := Rules.schrodinger_transform(17, float(i) / 1000.0, "friendly_outgoing", {})
		if int(go.damage) < 17 or not ([17, 34] as Array).has(int(go.damage)):
			good_out_never_reduced = false
	check(good_out_never_reduced, "S12 友方造成伤害 1000 roll 只出现 17 或 34，从不变 1 或减半")
	# 友方受到伤害：只会变 1 或保持，绝不翻倍或加重。
	var good_in_one := Rules.schrodinger_transform(20, 0.249999, "friendly_incoming", {})
	check(int(good_in_one.damage) == 1 and str(good_in_one.outcome) == "boon_one", "S13 友方受伤 roll<0.25 → 只受 1")
	var good_in_hold := Rules.schrodinger_transform(20, 0.25, "friendly_incoming", {})
	check(int(good_in_hold.damage) == 20 and not bool(good_in_hold.triggered), "S14 友方未触发时保持原伤害")
	var good_in_one_count := 0
	var good_in_never_worse := true
	for i in range(1000):
		var gi := Rules.schrodinger_transform(37, float(i) / 1000.0, "friendly_incoming", {})
		if int(gi.damage) == 1:
			good_in_one_count += 1
		elif int(gi.damage) != 37:
			good_in_never_worse = false
		if int(gi.damage) > 37:
			good_in_never_worse = false
	check(good_in_one_count == 250 and good_in_never_worse, "S15 友方受伤 1000 roll 恰好 250 次变 1，其余保持，绝不翻倍")
	var custom_quantum := Rules.schrodinger_transform(10, 0.6, "friendly_outgoing", {"outgoing_high_chance": 0.75, "high_multiplier": 2, "low_damage": 1})
	check(int(custom_quantum.damage) == 20, "S16 友方双倍概率可由饰品数值覆盖为 75%")

	# ===== 4. 忒修斯之船 =====
	var owner := {"attack": 100, "defense": 40}
	var sources := [
		{"actor_id": "src_c", "base_stats": {"attack": 20, "defense": 10}},
		{"actor_id": "src_a", "base_stats": {"attack": 100, "defense": 80}},
		{"actor_id": "src_b", "base_stats": {"attack": 80, "defense": 20}}
	]
	var t_cfg := Catalog.enemy_rule("paradox_theseus")
	var t1 := Rules.theseus_plan(owner, sources, {"attack": 0, "defense": 0}, 0, t_cfg)
	check(bool(t1.triggered) and t1.chosen_ids == ["src_a", "src_b"], "T01 忒修斯选择贡献最高的两个来源")
	check(int(t1.added.attack) == 27 and int(t1.added.defense) == 12, "T02 攻防增量分别为 15+12 与 12+min(3,3)=15 封顶到 12")
	check(int(t1.new_bonus.attack) == 27 and int(t1.new_bonus.defense) == 12 and int(t1.cleanse_budget) == 1, "T03 新累计 27/12，净化预算 1")
	check(bool(t1.capped), "T03 首周期达到攻防硬上限时标记 capped=true")
	var t2 := Rules.theseus_plan(owner, sources, t1.new_bonus, 1, t_cfg)
	check(bool(t2.triggered) and int(t2.new_bonus.attack) <= 30 and int(t2.new_bonus.defense) == 12, "T04 第二轮攻击最多到 30，防御不破 12")
	var t3 := Rules.theseus_plan(owner, sources, t2.new_bonus, 2, t_cfg)
	check(bool(t3.capped), "T06 后续已满上限的周期仍标记 capped=true")
	check(bool(t3.triggered) and int(t3.new_bonus.attack) == 30 and int(t3.new_bonus.defense) == 12, "T05 达到硬上限后不溢出")
	check(int(t3.added.attack) == 0 and int(t3.added.defense) == 0, "T06 已封顶时新增为零")
	var t4 := Rules.theseus_plan(owner, sources, t3.new_bonus, 3, t_cfg)
	check(not bool(t4.triggered) and str(t4.reason) == "cycle_cap", "T07 第 4 次周期被整场最多 3 次上限拒绝")
	# 来源即使已带有膨胀的有效属性，也只读取 base_stats，不能递归复制。
	var bloated_sources := [{"actor_id": "src_a", "base_stats": {"attack": 100, "defense": 80}, "effective_attack": 999999, "theseus_bonus": {"attack": 900000}}]
	var t_nonrec := Rules.theseus_plan(owner, bloated_sources, {"attack": 0, "defense": 0}, 0, t_cfg)
	check(int(t_nonrec.added.attack) == 15 and int(t_nonrec.added.defense) == 12, "T08 只读取来源基础快照 100/80，不复制膨胀后的 999999")
	# 再多的来源也不会超过每项上限。
	var many_sources: Array = []
	for i in range(30):
		many_sources.append({"actor_id": "many_%02d" % i, "base_stats": {"attack": 10000, "defense": 10000}})
	var huge := Rules.theseus_plan(owner, many_sources, {"attack": 0, "defense": 0}, 0, t_cfg)
	check(int(huge.new_bonus.attack) == 30 and int(huge.new_bonus.defense) == 12, "T09 即使 30 个高属性来源，单次拼装也严格限制在 30/12")
	var t_custom_max := Catalog.enemy_rule("paradox_theseus").duplicate(true)
	t_custom_max["max_sources"] = 1
	var t_single := Rules.theseus_plan(owner, sources, {"attack": 0, "defense": 0}, 0, t_custom_max)
	check(t_single.chosen_ids == ["src_a"] and int(t_single.added.attack) == 15 and int(t_single.added.defense) == 12, "T10 友方修饰值 1 对应每周期只复制 1 个来源")
	var t_friendly_cfg := Catalog.friendly_rule("paradox_theseus")
	t_friendly_cfg["max_sources"] = 1
	var t_friend := Rules.theseus_plan(owner, [sources[1]], {"attack": 0, "defense": 0}, 0, t_friendly_cfg)
	check(bool(t_friend.triggered) and t_friend.chosen_ids == ["src_a"] and int(t_friend.added.attack) == 15 and int(t_friend.added.defense) == 12, "T11 友方纯强化只拼装友方基础攻防并净化，不取敌人数值")
	check(str(t_cfg.get("source_basis", "")) == "immutable_base_stats_snapshot" and not bool(t_cfg.get("may_copy_own_copies", true)), "T12 数据声明仅基础快照、禁止复制自己的复制体")

	# ===== 5. 祖父悖论 =====
	check(Rules.grandfather_restore_hp(100, 0.5) == 50, "G01 敌方祖父 100 血回到 50")
	check(Rules.grandfather_restore_hp(100, 0.25) == 25, "G02 友方祖父 100 血回到 25")
	check(Rules.grandfather_restore_hp(1, 0.25) == 1, "G03 极小生命最低恢复 1")
	check(Rules.grandfather_restore_hp(3, 0.25) == 1, "G04 3×25%=0.75 向下取整为 0 后托底 1")
	check(Rules.grandfather_restore_hp(3, 0.5) == 1, "G05 3×50%=1.5 向下取整 1")
	check(Rules.grandfather_restore_hp(10, 0.5) == 5 and Rules.grandfather_restore_hp(11, 0.5) == 5, "G06 向下取整")
	check(Rules.grandfather_restore_hp(0, 0.25) == 0, "G07 无最大生命不凭空复活")
	check(Catalog.enemy_rule("paradox_grandfather").get("max_rewinds") == 1 and Catalog.friendly_rule("paradox_grandfather").get("max_rewinds") == 1, "G08 敌我双方整场回档上限均为 1")

	# ===== 6. 堆垛悖论 =====
	var sor_cfg := Catalog.enemy_rule("paradox_sorites")
	check(int(Rules.sorites_next_stack(0, false, sor_cfg).stacks) == 0, "H01 未实际造成伤害不叠层")
	check(int(Rules.sorites_next_stack(0, true, sor_cfg).stacks) == 1 and not bool(Rules.sorites_next_stack(0, true, sor_cfg).trigger), "H02 第 1 次实际伤害 → 1 层不触发")
	check(int(Rules.sorites_next_stack(3, true, sor_cfg).stacks) == 4 and not bool(Rules.sorites_next_stack(3, true, sor_cfg).trigger), "H03 第 4 次 → 4 层不触发")
	var h_trigger := Rules.sorites_next_stack(4, true, sor_cfg)
	check(bool(h_trigger.trigger) and int(h_trigger.stacks) == 0 and int(h_trigger.stacks_before) == 4 and int(h_trigger.peak) == 5 and near(float(h_trigger.bonus_ratio), 0.35), "H04 第 5 粒落下（峰值 5）触发 35% 压垮并立刻清零")
	check(int(Rules.sorites_next_stack(0, true, sor_cfg).stacks) == 1, "H05 触发后新一轮从 1 重新累计")
	var trigger_count := 0
	var stacks := 0
	var max_seen := 0
	for i in range(50):
		var nxt := Rules.sorites_next_stack(stacks, true, sor_cfg)
		stacks = int(nxt.stacks)
		max_seen = maxi(max_seen, int(nxt.peak))
		if bool(nxt.trigger):
			trigger_count += 1
	check(trigger_count == 10 and stacks == 0 and max_seen == 5, "H06 连续 50 次进攻恰触发 10 次，封顶 5 层，结束时清零")
	var h_friend := Catalog.friendly_rule("paradox_sorites")
	h_friend["bonus_ratio"] = 0.25
	var h_f := Rules.sorites_next_stack(4, true, h_friend)
	check(bool(h_f.trigger) and near(float(h_f.bonus_ratio), 0.25), "H07 友方纯强化每 5 次追加 25% 攻击伤害")
	check(not bool(sor_cfg.get("count_bonus_as_action", true)) and bool(sor_cfg.get("only_damages_opponents", false)), "H08 追加伤害不回收叠层，只伤害敌方")
	check(not bool(Catalog.friendly_rule("paradox_sorites").get("self_harm", true)), "H09 友方版本明确不自伤")

	# ===== 7. 红皇后效应 =====
	var rq_cfg := Catalog.enemy_rule("paradox_red_queen")
	check(int(Rules.red_queen_next_stack(0, rq_cfg).stacks) == 1, "R01 第 1 回合开始 0→1 层")
	check(int(Rules.red_queen_next_stack(8, rq_cfg).stacks) == 9, "R02 第 9 回合 8→9 层")
	var rq_cap := Rules.red_queen_next_stack(9, rq_cfg)
	check(int(rq_cap.stacks) == 10 and int(rq_cap.gain) == 1 and bool(rq_cap.capped), "R03 9→10 层达到上限")
	var rq_after := Rules.red_queen_next_stack(10, rq_cfg)
	check(int(rq_after.stacks) == 10 and int(rq_after.gain) == 0, "R04 满层后再过回合仍为 10，不再增长")
	var rq_stacks := 0
	for i in range(100):
		rq_stacks = int(Rules.red_queen_next_stack(rq_stacks, rq_cfg).stacks)
	check(rq_stacks == 10, "R05 100 回合压力测试最高 10 层")
	check(near(float(rq_cfg.per_stack) * float(rq_cfg.max_stacks), 0.6), "R06 10 层×6% = 最高 60% 攻击加成")
	check(not bool(rq_cfg.get("permanent_growth_beyond_cap", true)) and bool(rq_cfg.get("reset_each_battle", false)), "R07 明确满层不再永久增长、每场重置")

	# ===== 8. 幸存者偏差 =====
	var sv_cfg := Catalog.enemy_rule("paradox_survivor_bias")
	var sv1 := Rules.survivor_next_stack(0, sv_cfg)
	check(int(sv1.stacks) == 1 and int(sv1.gain) == 1, "V01 同伴首次阵亡 0→1 层")
	var sv4 := Rules.survivor_next_stack(3, sv_cfg)
	check(int(sv4.stacks) == 4 and int(sv4.gain) == 1 and bool(sv4.capped), "V02 3→4 层达到上限")
	var sv5 := Rules.survivor_next_stack(4, sv_cfg)
	check(int(sv5.stacks) == 4 and int(sv5.gain) == 0 and bool(sv5.capped), "V03 再有同伴阵亡仍为 4 层")
	var sv_stacks := 0
	var sv_triggers := 0
	for i in range(100):
		var svn := Rules.survivor_next_stack(sv_stacks, sv_cfg)
		sv_stacks = int(svn.stacks)
		sv_triggers += int(svn.gain)
	check(sv_stacks == 4 and sv_triggers == 4, "V04 100 次死亡事件最多累计 4 层（复活后再次阵亡也封顶）")
	check(near(float(sv_cfg.per_stack) * float(sv_cfg.max_stacks), 0.32), "V05 4 层×8% = 最高 32% 攻击与防御")
	check(bool(sv_cfg.get("include_revived_deaths", false)) and bool(sv_cfg.get("exclude_self_death", false)), "V06 复活后再阵亡可再触发、自身阵亡不触发")
	check(not bool(sv_cfg.get("retroactive_for_previous_deaths", true)), "V07 不追溯附着前的死亡")

	# ===== 9. DSH6 ModifierData → 友方纯强化绑定 =====
	var expected_map := {
		"damage_cap_ratio": "paradox_zeno", "periodic_copy_power": "paradox_theseus",
		"schrodinger_boon": "paradox_schrodinger", "quantum_double_chance": "paradox_schrodinger",
		"observer_reduction": "paradox_observer", "observed_damage_reduction": "paradox_observer",
		"rewind_hp_ratio": "paradox_grandfather", "heap_threshold_bonus": "paradox_sorites",
		"red_queen_attack_per_stack": "paradox_red_queen", "survivor_bias_per_stack": "paradox_survivor_bias"
	}
	for stat in expected_map:
		var b := Rules.modifier_to_boon({"modifier_id": "mod_test", "source": "accessory", "scope": "this_battle", "stat": stat, "op": "add", "value": 0.42})
		check(str(b.get("paradox_id", "")) == str(expected_map[stat]) and near(float(b.get("value", 0.0)), 0.42) and str(b.get("stat", "")) == stat, "M01 修饰值映射到正确友方规则：" + stat)
	check(Rules.modifier_to_boon({"stat": "unknown_stat", "value": 1}).is_empty(), "M02 未知属性不误绑定")
	check(Rules.boons_from_modifiers([]).is_empty(), "M03 空修饰列表返回空")
	# 现有 DSH6 四个碎片 + 四个饰品实际都能被解析且值保持。
	var existing_items: Dictionary = {}
	for item in JSON.parse_string(FileAccess.get_file_as_string("res://data/items/items.json")).get("items", []):
		existing_items[str(item.item_id)] = item
	for iid in ["fragment_zeno", "accessory_zeno", "fragment_theseus", "accessory_theseus", "fragment_schrodinger", "accessory_schrodinger", "fragment_observer", "accessory_observer"]:
		var parsed := Rules.boons_from_modifiers(existing_items[iid].effects)
		check(parsed.size() == 1 and expected_map.has(str(parsed[0].stat)), "M04 现有 DSH6 物品可直接转友方强化：" + iid)
		check(near(float(parsed[0].value), float(existing_items[iid].effects[0].value)), "M04 数值与 DSH6 现有物品一致：" + iid)
	# 新四条提案同样可由同一接口转换。
	for item in Catalog.proposed_items():
		var bs := Rules.boons_from_modifiers(item.effects)
		check(bs.size() == 1 and expected_map.has(str(bs[0].stat)), "M05 DSH3 提案物品可绑定友方规则：" + str(item.item_id))
	var zeno_boons := Rules.boons_from_modifiers(Catalog.proposed_item("fragment_zeno").effects)
	check(zeno_boons.size() == 1 and int(zeno_boons[0].get("min_cap", 0)) == 8, "M06 Zeno 的 DSH1 伴随参数 damage_cap_min=8 合并到同一友方 boon")
	var observer_boons := Rules.boons_from_modifiers(Catalog.proposed_item("fragment_observer").effects)
	check(observer_boons.size() == 1 and is_equal_approx(float(observer_boons[0].get("max_reduction", 0.0)), 0.4), "M06 Observer 的 observer_reduction_max=.4 合并到同一友方 boon")

	print("DSH3 PARADOX RULES: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
