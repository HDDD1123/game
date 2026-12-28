extends SceneTree
## DSH3 首领机制测试：三位首领的阶段切换、实际技能/状态/召唤/条件再生/形态转换/吸取与上限。

const Runtime = preload("res://core/enemies/enemy_runtime.gd")
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func near(a: float, b: float, eps: float = 0.0001) -> bool:
	return absf(a - b) <= eps

func _casts(r: Variant, actor_id: String) -> Array:
	var out: Array = []
	for ev in r.events_of_type("skill_used"):
		if str(ev.actor_id) == actor_id:
			out.append(ev)
	return out

func _cast_at_round(r: Variant, actor_id: String, round_no: int) -> Dictionary:
	for ev in _casts(r, actor_id):
		if int(ev.round) == round_no:
			return ev
	return {}

func _has_status(actor: Dictionary, status_id: String) -> bool:
	for st in actor.statuses:
		if str(st.get("effect_id", "")) == status_id:
			return true
	return false

func _status(actor: Dictionary, status_id: String) -> Dictionary:
	for st in actor.statuses:
		if str(st.get("effect_id", "")) == status_id:
			return st
	return {}

func _initialize() -> void:
	EnemyCatalog.reload()

	# ================= 栎心·守林古木：控制 + 条件再生 + 两次阶段转换 =================
	var r: Variant = Runtime.new(201)
	var boss_ids: Array = r.add_enemy("enemy_boss_treant", 1)
	var boss_id: String = str(boss_ids[0])
	var ally: String = r.add_ally({"stats": {"hp": 8000, "attack": 0, "speed": 1}})
	r.run(1)
	check(int(r.actors[boss_id].phase_index) == 0 and _casts(r, boss_id).size() == 1, "B01 古木首领战开始处于第一阶段并行动")
	var first_cast: Dictionary = _casts(r, boss_id)[0]
	check(str(first_cast.skill_id) == "skill_treant_thorn_sweep", "B01 第一阶段使用荆棘扫击")
	var sweep_ok := false
	for ev in r.events_of_type("damage"):
		if str(ev.source) == boss_id and str(ev.skill_id) == "skill_treant_thorn_sweep":
			sweep_ok = str(ev.target) == ally and int(ev.final) == 9 and str(ev.damage_type) == "physical" and (ev.tags as Array).has("aoe")
	check(sweep_ok, "B01 荆棘扫击=12×75%=9 物理范围伤害")
	# 一击跨过 70% 阈值：进入疯长，召唤 2 只幼体并施加攻击 +15% 的永久阶段增益。
	r._deal_damage(ally, boss_id, 100, "physical", [], "test_push_overgrowth", "test")
	check(int(r.actors[boss_id].phase_index) == 1 and r.events_of_type("phase_change").size() == 1, "B02 生命 320→220（68.75%）进入第二阶段且只触发一次")
	check(str(r.events_of_type("phase_change")[0].phase_id) == "phase_treant_overgrowth" and str(r.events_of_type("phase_change")[0].phase_name) == "疯长", "B02 阶段事件带中文名与稳定 phase_id")
	var summons: Array = r.events_of_type("summon")
	check(summons.size() == 2 and str(summons[0].enemy_id) == "enemy_treant_sapling" and str(summons[1].enemy_id) == "enemy_treant_sapling", "B03 进入疯长实际召唤 2 只古木幼体")
	var sapling_ids := [str(summons[0].summon_id), str(summons[1].summon_id)]
	check(r.actors.has(sapling_ids[0]) and bool(r.actors[sapling_ids[0]].alive) and int(r.actors[sapling_ids[1]].hp) == 22, "B03 两只幼体是场上真实存活棋子（22 生命）")
	check(_has_status(r.actors[boss_id], "status_treant_awakened") and near(r.get_effective_stat(boss_id, "attack"), 13.8), "B03 古木苏醒使攻击 12→13.8（+15%）")
	check(near(float(r.actors[boss_id].active_rules.get("regeneration", {}).get("hp_ratio_per_turn", 0.0)), 0.04), "B03 第二阶段激活每回合 4% 再生规则")
	# 再次受伤不重复进入阶段/召唤。
	r._deal_damage(ally, boss_id, 10, "physical", [], "test_retrigger", "test")
	check(int(r.actors[boss_id].phase_index) == 1 and r.events_of_type("summon").size() == 2 and r.events_of_type("phase_change").size() == 1, "B04 已在第二阶段再次受伤不会重复触发阶段或重复召唤")
	# 第 2 回合：先条件再生 12，再 root_bind 控制攻击最高的木桩。
	r.run(2)
	var regen_heals: Array = []
	for ev in r.events_of_type("heal"):
		if str(ev.skill_id) == "boss_rule:regeneration":
			regen_heals.append(ev)
	check(regen_heals.size() == 1 and int(regen_heals[0].healed) == 12 and int(regen_heals[0].hp_before) == 210 and int(regen_heals[0].hp_after) == 222, "B05 幼体存活时回合开始恢复 floor(320×4%)=12：210→222")
	check(str(_cast_at_round(r, boss_id, 2).get("skill_id", "")) == "skill_treant_root_bind", "B06 冷却中的第二阶段改用盘根禁锢")
	var root_applied: Array = []
	for ev in r.events_of_type("status_applied"):
		if str(ev.status_id) == "status_treant_rooted" and str(ev.target) == ally:
			root_applied.append(ev)
	check(root_applied.size() == 1 and str(root_applied[0].kind) == "control" and int(root_applied[0].duration) == 1, "B06 盘根禁锢真实施加 1 回合控制状态")
	var skipped: Array = r.events_of_type("action_skipped")
	check(skipped.size() == 1 and str(skipped[0].actor_id) == ally and int(skipped[0].round) == 2, "B06 木桩在控制下跳过第 2 回合行动")
	var root_damage := false
	for ev in r.events_of_type("damage"):
		if str(ev.skill_id) == "skill_treant_root_bind":
			root_damage = int(ev.final) == 6 and str(ev.damage_type) == "magic"
	check(root_damage, "B06 盘根伤害 floor(13.8×50%)=6 魔法")
	# 击杀两只幼体后条件失效，再生停止。
	var killed_a: Dictionary = r._deal_damage(ally, sapling_ids[0], 999, "physical", [], "test_kill_sapling_a", "test")
	var killed_b: Dictionary = r._deal_damage(ally, sapling_ids[1], 999, "physical", [], "test_kill_sapling_b", "test")
	check(not bool(killed_a.revived) and not bool(killed_b.revived) and not bool(r.actors[sapling_ids[0]].alive) and not bool(r.actors[sapling_ids[1]].alive), "B07 两只古木幼体被击败且不会自行复活")
	r.actors[boss_id]["hp"] = 180
	r.run(3)
	var regen_still_one := true
	for ev in r.events_of_type("heal"):
		if str(ev.skill_id) == "boss_rule:regeneration" and int(ev.round) >= 3:
			regen_still_one = false
	check(regen_still_one and int(r.actors[boss_id].hp) == 180, "B07 幼体全灭后不再触发再生，生命保持 180")
	# 35% 阈值：焚林之怒，攻击再乘 1.35 并习得万棘怒涛。
	r.actors[boss_id]["hp"] = 113
	r._deal_damage(ally, boss_id, 2, "physical", [], "test_push_wrath", "test")
	check(int(r.actors[boss_id].phase_index) == 2 and r.events_of_type("phase_change").size() == 2, "B08 生命 113→111（34.69%）进入第三阶段")
	check(str(r.events_of_type("phase_change")[1].phase_id) == "phase_treant_wrath" and _has_status(r.actors[boss_id], "status_treant_wrath"), "B08 焚林之怒阶段增益已施加")
	check(near(r.get_effective_stat(boss_id, "attack"), 12.0 * 1.15 * 1.35), "B08 两次攻击强化叠乘：12×1.15×1.35=18.63（非无限叠加）")
	r.run(6)
	var storm_cast := _cast_at_round(r, boss_id, 5)
	check(str(storm_cast.get("skill_id", "")) == "skill_treant_thorn_storm", "B09 第三阶段按冷却循环实际习得并使用万棘怒涛（第 5 回合）")
	var storm_damage := false
	for ev in r.events_of_type("damage"):
		if str(ev.source) == boss_id and str(ev.skill_id) == "skill_treant_thorn_storm":
			storm_damage = int(ev.final) == 17 and str(ev.damage_type) == "magic" and (ev.tags as Array).has("aoe")
	check(storm_damage, "B09 万棘怒涛=floor(18.63×95%)=17 魔法范围伤害")
	check(r.events_of_type("summon").size() == 2 and r.events_of_type("phase_change").size() == 2, "B10 越过两个阈值后总召唤仍为 2、总阶段切换仍为 2，全程只进入一次")
	var treant_regen_total := 0
	for ev in r.events_of_type("heal"):
		if str(ev.skill_id) == "boss_rule:regeneration":
			treant_regen_total += 1
	check(treant_regen_total == 1, "B10 整场再生只在幼体存活时发生过 1 次")

	# ================= 铁颚·熔炉暴君：护甲→过载→熔毁，形态转换、AoE 灼烧、护盾 =================
	r = Runtime.new(202)
	boss_ids = r.add_enemy("enemy_boss_forgemaw", 1)
	boss_id = str(boss_ids[0])
	ally = r.add_ally({"stats": {"hp": 12000, "attack": 0, "speed": 1}})
	r.run(1)
	check(str(_cast_at_round(r, boss_id, 1).get("skill_id", "")) == "skill_forgemaw_cleave", "C01 第一阶段只有熔铁重劈")
	var cleave_ok := false
	for ev in r.events_of_type("damage"):
		if str(ev.skill_id) == "skill_forgemaw_cleave":
			cleave_ok = int(ev.final) == 22 and str(ev.damage_type) == "physical"
	check(cleave_ok, "C01 炉壳重劈=floor(15×150%)=22")
	r._deal_damage(ally, boss_id, 140, "physical", [], "test_overheat", "test")
	check(int(r.actors[boss_id].phase_index) == 1 and str(r.events_of_type("phase_change")[0].phase_id) == "phase_forgemaw_overheat", "C02 380→240（63.16%）进入炉心过载")
	check(_has_status(r.actors[boss_id], "status_forgemaw_overheat"), "C02 过载状态真实存在")
	check(near(r.get_effective_stat(boss_id, "attack"), 19.5) and near(r.get_effective_stat(boss_id, "defense"), 7.7) and near(r.get_effective_stat(boss_id, "magic_resist"), 3.2), "C02 过载重算有效属性：攻击15→19.5、防御11→7.7、魔抗4→3.2")
	r.run(2)
	check(str(_cast_at_round(r, boss_id, 2).get("skill_id", "")) == "skill_forgemaw_molten_eruption", "C03 过载后实际切换为熔岩喷涌")
	var eruption_ok := false
	for ev in r.events_of_type("damage"):
		if str(ev.skill_id) == "skill_forgemaw_molten_eruption":
			eruption_ok = str(ev.target) == ally and int(ev.final) == 12 and str(ev.damage_type) == "magic" and (ev.tags as Array).has("aoe") and (ev.tags as Array).has("fire")
	check(eruption_ok, "C03 熔岩喷涌=floor(19.5×65%)=12 魔法范围火焰伤害")
	var burn_initial := _status(r.actors[ally], "status_forgemaw_burn")
	var burn_applied_ok := false
	for ev in r.events_of_type("status_applied"):
		if str(ev.status_id) == "status_forgemaw_burn" and str(ev.target) == ally:
			burn_applied_ok = int(ev.duration) == 4 and int(ev.stacks) == 1
	check(not burn_initial.is_empty() and str(burn_initial.kind) == "dot" and int(burn_initial.duration) == 3 and burn_applied_ok, "C04 熔岩喷涌附带 1 层、初始 4 回合的炉渣灼烧（跳过一次后余 3 回合）")
	var burn_tick_ok := false
	for ev in r.events_of_type("status_tick"):
		if str(ev.status_id) == "status_forgemaw_burn" and int(ev.round) == 2:
			burn_tick_ok = str(ev.target) == ally and int(ev.damage) == 3 and str(ev.damage_type) == "magic"
	check(burn_tick_ok, "C04 灼烧立即在受击者回合开始跳 3 点魔法伤害")
	# 30% 阈值：熔毁，获得 25% 最大生命护盾，再强化攻击。
	r._deal_damage(ally, boss_id, 130, "physical", [], "test_meltdown", "test")
	check(int(r.actors[boss_id].hp) == 110 and int(r.actors[boss_id].shield) == 95 and int(r.actors[boss_id].phase_index) == 2, "C05 240→110（28.95%）进入熔毁，同时获得 floor(380×25%)=95 护盾")
	check(str(r.events_of_type("phase_change")[1].phase_id) == "phase_forgemaw_meltdown" and _has_status(r.actors[boss_id], "status_forgemaw_meltdown"), "C05 熔毁阶段事件与永久形态增益已施加")
	check(near(r.get_effective_stat(boss_id, "attack"), 15.0 * 1.3 * 1.35) and near(r.get_effective_stat(boss_id, "defense"), 7.7), "C05 熔毁后有效攻击 15×1.3×1.35=26.325；防御仍为过载后的 7.7")
	r.run(8)
	check(str(_cast_at_round(r, boss_id, 3).get("skill_id", "")) == "skill_forgemaw_meltdown_execute", "C06 熔毁后使用熔毁碾压")
	var execute_ok := false
	for ev in r.events_of_type("damage"):
		if str(ev.skill_id) == "skill_forgemaw_meltdown_execute":
			execute_ok = int(ev.final) == 35 and str(ev.damage_type) == "physical" and str(ev.target) == ally
	check(execute_ok, "C06 熔毁碾压=floor(26.325×135%)=35")
	check(str(_cast_at_round(r, boss_id, 5).get("skill_id", "")) == "skill_forgemaw_molten_eruption", "C07 熔毁后仍周期性喷发熔岩")
	var burn_stacks := 0
	for status_ev in r.events_of_type("status_applied") + r.events_of_type("status_refresh"):
		if str(status_ev.get("status_id", "")) == "status_forgemaw_burn":
			burn_stacks = maxi(burn_stacks, int(status_ev.stacks))
	check(burn_stacks == 3, "C07 多次熔岩喷涌将灼烧叠到 3 层上限")
	var max_burn_tick := 0
	for ev in r.events_of_type("status_tick"):
		if str(ev.status_id) == "status_forgemaw_burn":
			max_burn_tick = maxi(max_burn_tick, int(ev.damage))
	check(max_burn_tick == 9, "C07 3 层灼烧每回合实际造成 3×3=9 伤害")
	check(int(r.actors[boss_id].shield) == 95 and r.events_of_type("phase_change").size() == 2, "C08 阶段护盾只发一次且未被木桩攻击消耗，阶段切换共 2 次")
	# 护盾出伤实际吸收。
	r._deal_damage(ally, boss_id, 30, "physical", [], "test_shield_absorb", "test")
	check(int(r.actors[boss_id].shield) == 65 and int(r.actors[boss_id].hp) == 110, "C08 对熔毁暴君造成 30 伤害先扣护盾 95→65，生命不降")
	check(_has_status(r.actors[boss_id], "status_forgemaw_overheat") and _has_status(r.actors[boss_id], "status_forgemaw_meltdown"), "C08 两种永久形态增益不会随回合到期消失")

	# ================= 莫尔·墓冠之主：召唤上限、吸血、亡者回馈、范围枯萎、多阶段 =================
	r = Runtime.new(203)
	boss_ids = r.add_enemy("enemy_boss_necrolord", 1)
	boss_id = str(boss_ids[0])
	ally = r.add_ally({"stats": {"hp": 30000, "attack": 0, "speed": 1}})
	r.run(1)
	check(str(_cast_at_round(r, boss_id, 1).get("skill_id", "")) == "skill_necrolord_call_skeletons" and r.events_of_type("summon").size() == 1, "D01 墓冠之主首回合施放骸骨号令，召唤 1 个骸骨仆从")
	var skel1 := str(r.events_of_type("summon")[0].summon_id)
	check(r.actors.has(skel1) and str(r.actors[skel1].unit_id) == "enemy_skeleton_familiar", "D01 召唤物为独立骸骨仆从")
	# 第 2 回合：先受伤，再用汲魂伤害并回复实伤 50%。
	r.actors[boss_id]["hp"] = 200
	r.run(2)
	check(str(_cast_at_round(r, boss_id, 2).get("skill_id", "")) == "skill_necrolord_soul_drain", "D02 召唤冷却期间使用汲魂")
	var drain_ok := false
	for ev in r.events_of_type("damage"):
		if str(ev.skill_id) == "skill_necrolord_soul_drain":
			drain_ok = str(ev.target) == ally and int(ev.final) == 12 and str(ev.damage_type) == "magic"
	check(drain_ok, "D02 汲魂=floor(14×90%)=12 魔法伤害")
	var drain_heal: Array = []
	for ev in r.events_of_type("heal"):
		if str(ev.skill_id) == "skill_necrolord_soul_drain":
			drain_heal.append(ev)
	check(drain_heal.size() == 1 and int(drain_heal[0].healed) == 6 and int(r.actors[boss_id].hp) == 206, "D03 汲魂按实际生命伤害 12 的 50% 回复 6：200→206")
	# 60% 阈值：攻击 +20%，登记受限的亡者回馈规则。
	r._deal_damage(ally, boss_id, 30, "physical", [], "test_echo", "test")
	check(int(r.actors[boss_id].hp) == 176 and int(r.actors[boss_id].phase_index) == 1 and str(r.events_of_type("phase_change")[0].phase_id) == "phase_necrolord_echo", "D04 206→176（58.67%）进入亡者回响")
	check(_has_status(r.actors[boss_id], "status_necrolord_covenant") and near(r.get_effective_stat(boss_id, "attack"), 16.8), "D04 亡者回响使攻击 14→16.8（+20%）")
	check(near(float(r.actors[boss_id].active_rules.get("soul_harvest_ratio", 0.0)), 0.06) and str(r.actors[boss_id].active_rules.get("soul_harvest_tag", "")) == "skeleton", "D04 亡者回馈规则登记为 skeleton 死亡时 6% 最大生命")
	r._deal_damage(ally, skel1, 999, "physical", [], "test_kill_first_skeleton", "test")
	var harvests: Array = r.events_of_type("soul_harvest")
	var harvest_heals: Array = []
	for ev in r.events_of_type("heal"):
		if str(ev.skill_id) == "boss_rule:soul_harvest":
			harvest_heals.append(ev)
	check(harvests.size() == 1 and int(harvests[0].amount) == 18 and harvest_heals.size() == 1 and int(harvest_heals[0].healed) == 18 and int(r.actors[boss_id].hp) == 194, "D05 首个骸骨仆从阵亡为主恢复 floor(300×6%)=18：176→194")
	r.run(4)
	check(str(_cast_at_round(r, boss_id, 4).get("skill_id", "")) == "skill_necrolord_call_skeletons" and r.events_of_type("summon").size() == 2 and int(r.events_of_type("summon")[1].round) == 4, "D06 第 4 回合冷却转好，实际补召第二个骸骨仆从")
	var skel2 := str(r.events_of_type("summon")[1].summon_id)
	# 30% 阈值：攻击再 +30%，保留亡者回馈并习得枯萎范围诅咒。
	r._deal_damage(ally, boss_id, 105, "physical", [], "test_nightfall", "test")
	check(int(r.actors[boss_id].hp) == 89 and int(r.actors[boss_id].phase_index) == 2 and str(r.events_of_type("phase_change")[1].phase_id) == "phase_necrolord_nightfall", "D07 194→89（29.67%）进入永夜仪典")
	check(_has_status(r.actors[boss_id], "status_necrolord_covenant") and _has_status(r.actors[boss_id], "status_necrolord_nightfall"), "D07 同时保留亡者回响与永夜仪典两个阶段增益")
	check(near(r.get_effective_stat(boss_id, "attack"), 14.0 * 1.2 * 1.3), "D07 攻击叠乘为 14×1.2×1.3=21.84")
	check(near(float(r.actors[boss_id].active_rules.get("soul_harvest_ratio", 0.0)), 0.06), "D07 进入第三阶段不会丢失第二阶段登记的亡者回馈")
	r._deal_damage(ally, skel2, 999, "physical", [], "test_kill_second_skeleton", "test")
	check(r.events_of_type("soul_harvest").size() == 2 and int(r.actors[boss_id].hp) == 107, "D08 第三阶段仍有亡者回馈：第二个骸骨仆从阵亡回复 18，生命 89→107")
	r.run(25)
	check(str(_cast_at_round(r, boss_id, 5).get("skill_id", "")) == "skill_necrolord_grave_curse", "D09 第三阶段第 5 回合实际使用墓冠诅咒")
	var curse_damage_ok := false
	for ev in r.events_of_type("damage"):
		if str(ev.skill_id) == "skill_necrolord_grave_curse":
			curse_damage_ok = int(ev.final) == 12 and str(ev.damage_type) == "magic" and (ev.tags as Array).has("aoe")
	check(curse_damage_ok, "D09 墓冠诅咒=floor(21.84×55%)=12 魔法范围伤害")
	var wither_stacks := 0
	for status_ev in r.events_of_type("status_applied") + r.events_of_type("status_refresh"):
		if str(status_ev.get("status_id", "")) == "status_necrolord_wither":
			wither_stacks = maxi(wither_stacks, int(status_ev.stacks))
	check(wither_stacks == 3 and int(_status(r.actors[ally], "status_necrolord_wither").stacks) == 3, "D10 枯萎持续 4 回合、冷却 3 回合，实际叠加到 3 层上限")
	var max_wither_tick := 0
	for ev in r.events_of_type("status_tick"):
		if str(ev.status_id) == "status_necrolord_wither":
			max_wither_tick = maxi(max_wither_tick, int(ev.damage))
	check(max_wither_tick == 12, "D10 3 层枯萎每回合实际造成 4×3=12 魔法伤害")
	var summon_events: Array = r.events_of_type("summon")
	var summon_rounds: Array = []
	for ev in summon_events:
		summon_rounds.append(int(ev.round))
	check(summon_events.size() == 4 and summon_rounds == [1, 4, 7, 10], "D11 整场召唤节奏为第 1/4/7/10 回合，共 4 个，含已阵亡者仍计入累计上限")
	check(int(r.actors[boss_id].summon_totals.get("necrolord_skeletons", 0)) == 4, "D11 max_total=4 硬上限生效")
	var living_skeletons := 0
	for id in r.actor_order:
		var a: Dictionary = r.actors[id]
		if str(a.get("summoned_by", "")) == boss_id and bool(a["alive"]):
			living_skeletons += 1
	check(living_skeletons <= 3 and r.events_of_type("summon").size() == 4, "D11 运行到第 25 回合仍无第 5 次召唤，活跃也不超过 3")
	check(r.events_of_type("phase_change").size() == 2 and int(r.actors[boss_id].phase_index) == 2, "D12 墓冠之主两次阶段切换后保持稳定，不再重复触发")
	var max_drain_heal := 0
	for ev in r.events_of_type("heal"):
		if str(ev.skill_id) == "skill_necrolord_soul_drain":
			max_drain_heal = maxi(max_drain_heal, int(ev.healed))
	check(max_drain_heal > 0 and max_drain_heal <= 10, "D12 汲魂后续回血按伤害的 50% 结算且不超过单次伤害的一半（最大单次 9）")

	print("DSH3 BOSSES: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
