extends SceneTree
## DSH3 数据/接口/归属测试：12 普通怪、3 首领、8 悖论、碎片映射、成长、怪物池、阵容生成、DSH6 对齐。

const Contracts = preload("res://core/contracts/contracts.gd")
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _read_json(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func _minimal_battle(enemy_unit: Dictionary) -> Dictionary:
	return {
		"battle_id": "battle_dsh3_test", "expedition_id": "exp_dsh3_test", "stage_id": "stage_dsh3_test",
		"friendly_units": [{"unit_id": "unit_militia", "count": 1, "stats": {"hp": 30, "attack": 5, "defense": 2, "speed": 4, "attack_range": 1}}],
		"enemy_units": [enemy_unit], "formation": {}, "battlefield_config": {}, "active_modifiers": [], "random_seed": 42
	}

func _initialize() -> void:
	EnemyCatalog.reload()
	ParadoxCatalog.reload()
	var validation := EnemyCatalog.validate_all()
	check(bool(validation.ok), "D01 全部 DSH3 数据交叉校验：" + "；".join(validation.errors))
	check(EnemyCatalog.normal_ids().size() == 12, "D02 普通怪物恰为 12 种")
	check(EnemyCatalog.boss_ids().size() == 3, "D02 首领 3 个")
	check(EnemyCatalog.summon_ids().size() == 2, "D02 召唤专用单位 2 个")
	check(ParadoxCatalog.all_ids().size() == 8, "D02 悖论 8 种")
	check(ParadoxCatalog.proposed_items().size() == 16, "D02 提案物品 8 碎片 + 8 饰品")
	check(ParadoxCatalog.proposed_recipes().size() == 8, "D02 提案配方 8 条")
	var expected_core := ["paradox_zeno", "paradox_theseus", "paradox_schrodinger", "paradox_observer"]
	var expected_ext := ["paradox_grandfather", "paradox_sorites", "paradox_red_queen", "paradox_survivor_bias"]
	for pid in expected_core + expected_ext:
		check(ParadoxCatalog.has_paradox(pid), "D03 稳定悖论 ID 存在：" + pid)

	# 职业/定位覆盖：每种定位至少由一个真实数据条目承担。
	var roles := {}
	for eid in EnemyCatalog.normal_ids():
		var d := EnemyCatalog.get_enemy(eid)
		roles[str(d.get("role", ""))] = true
		check(str(d.get("enemy_id", "")) == eid and str(d.get("rank", "")) == "normal", "D04 普通怪 ID/等级：" + eid)
		check(not str(d.get("name", "")).is_empty() and not str(d.get("description", "")).is_empty(), "D04 显示名与说明非空：" + eid)
		check((d.get("phases", []) as Array).is_empty() and not bool(d.get("summon_only", false)), "D04 普通怪不带首领阶段/不标记召唤专用：" + eid)
	for role in ["melee", "ranged", "tank", "healer", "summoner", "reviver", "poisoner", "aoe", "controller", "bruiser", "protector", "assassin"]:
		check(roles.has(role), "D04 覆盖定位：" + role)
	for eid in EnemyCatalog.summon_ids():
		check(bool(EnemyCatalog.get_enemy(eid).get("summon_only", false)), "D04 召唤专用标记：" + eid)
	for eid in EnemyCatalog.boss_ids():
		var bd := EnemyCatalog.get_enemy(eid)
		check(str(bd.get("rank", "")) == "boss" and eid.begins_with("enemy_boss_"), "D04 首领 ID 前缀：" + eid)
		check((bd.get("phases", []) as Array).size() >= 3, "D04 首领至少 3 个阶段：" + eid)
		var thresholds: Array = []
		for phase in bd.get("phases", []):
			thresholds.append(float(phase.get("enter_at_hp_ratio", -1)))
		check(thresholds[0] == 1.0 and thresholds[1] < thresholds[0] and thresholds[2] < thresholds[1], "D04 阶段阈值严格递减：" + eid)

	# 公共契约：ParadoxData、ItemData、ModifierData、SkillData、StatusEffectData。
	for p in ParadoxCatalog.all_paradoxes():
		var pid := str(p.get("paradox_id", ""))
		var pc := Contracts.validate_paradox(p)
		check(bool(pc.ok), "D05 ParadoxData 通过公共契约 " + pid + "：" + Contracts.summary(pc))
		check(not str(p.get("enemy_rule", {}).get("effect_id", "")).is_empty(), "D05 敌方 effect_id 存在：" + pid)
		check(not str(p.get("friendly_rule", {}).get("effect_id", "")).is_empty(), "D05 友方 effect_id 存在：" + pid)
		check((p.get("effect_ids", []) as Array).has(p.get("enemy_rule", {}).get("effect_id", "")), "D05 敌方 effect_id 列入 effect_ids：" + pid)
		check((p.get("effect_ids", []) as Array).has(p.get("friendly_rule", {}).get("effect_id", "")), "D05 友方 effect_id 列入 effect_ids：" + pid)
		check(str(p.get("fragment_id", "")).begins_with("fragment_"), "D05 碎片 ID 前缀：" + pid)
		check(str(p.get("accessory_id", "")).begins_with("accessory_"), "D05 饰品 ID 前缀：" + pid)
	for item in ParadoxCatalog.proposed_items():
		check(bool(Contracts.validate_item(item).ok), "D06 提案物品合法：" + str(item.get("item_id", "")))
		for mod in item.get("effects", []):
			check(bool(Contracts.validate_modifier(mod).ok), "D06 提案效果合法：" + str(mod.get("modifier_id", "")))
	for e in EnemyCatalog.all_enemies():
		for sk in e.get("skills", []):
			check(bool(Contracts.validate_skill(sk).ok), "D06 SkillData 合法：" + str(sk.get("skill_id", "")))
			for eff in sk.get("effects", []):
				if str(eff.get("type", "")) == "apply_status":
					var st: Dictionary = eff.get("status", {})
					check(bool(Contracts.validate_status_effect(st).ok), "D06 StatusEffectData 合法：" + str(st.get("effect_id", "")))
					for mod in st.get("modifiers", []):
						check(bool(Contracts.validate_modifier(mod).ok), "D06 状态 ModifierData 合法：" + str(mod.get("modifier_id", "")))

	# DSH6 现有公共物品/配方只读对照：前四组保持 ID、数值、来源一致，后四组只是 DSH3 归属目录内的提案。
	var public_items: Dictionary = {}
	for item in _read_json("res://data/items/items.json").get("items", []):
		public_items[str(item.get("item_id", ""))] = item
	var public_recipes: Dictionary = {}
	for recipe in _read_json("res://data/items/recipes.json").get("recipes", []):
		public_recipes[str(recipe.get("recipe_id", ""))] = recipe
	for item in ParadoxCatalog.proposed_items():
		var iid := str(item.get("item_id", ""))
		var prefix_ok: bool = iid.begins_with("fragment_") or iid.begins_with("accessory_")
		check(prefix_ok, "D07 物品 ID 风格：" + iid)
		if public_items.has(iid):
			var pub: Dictionary = public_items[iid]
			check(str(pub.get("kind", "")) == str(item.get("kind", "")) and str(pub.get("name", "")) == str(item.get("name", "")), "D07 与现有 DSH6 物品 ID/类型/显示名一致：" + iid)
			var pub_primary: Dictionary = (pub.get("effects", []) as Array)[0]
			var new_primary: Dictionary = (item.get("effects", []) as Array)[0]
			# DSH1 b042046 接口包要求 DSH6 按 DSH3 正式提案同步：Theseus 不变；Zeno 补 damage_cap_min=8；
			# Schrodinger 改 stat=schrodinger_boon；Observer 改 stat=observer_reduction 并补 observer_reduction_max=.4。
			check(str(pub_primary.get("modifier_id", "")) == str(new_primary.get("modifier_id", "")) and str(pub_primary.get("source", "")) == str(new_primary.get("source", "")) and str(pub_primary.get("scope", "")) == str(new_primary.get("scope", "")) and is_equal_approx(float(pub_primary.get("value", -1.0)), float(new_primary.get("value", -2.0))), "D07 现有 DSH6 物品的 modifier_id/source/scope/数值与正式提案主效果保持：" + iid)
			if iid.contains("theseus"):
				check(pub_primary == new_primary and item.effects.size() == 1, "D07 Theseus 现有 items 与正式提案完全一致：" + iid)
			elif iid.contains("zeno"):
				check(str(pub_primary.get("stat", "")) == "damage_cap_ratio" and str(new_primary.get("stat", "")) == "damage_cap_ratio" and item.effects.size() == 2 and str(item.effects[1].stat) == "damage_cap_min" and int(item.effects[1].value) == 8, "D07 Zeno 保持 damage_cap_ratio=.5 并由正式提案补 DSH1 伴随参数 damage_cap_min=8：" + iid)
			elif iid.contains("schrodinger"):
				check(str(pub_primary.get("stat", "")) == "schrodinger_boon" and str(new_primary.get("stat", "")) == "schrodinger_boon" and item.effects.size() == 1, "D07 Schrodinger 已同步为 schrodinger_boon=.25：" + iid)
			elif iid.contains("observer"):
				check(str(pub_primary.get("stat", "")) == "observer_reduction" and str(new_primary.get("stat", "")) == "observer_reduction" and item.effects.size() == 2 and str(item.effects[1].stat) == "observer_reduction_max" and is_equal_approx(float(item.effects[1].value), 0.4), "D07 Observer 已同步为 observer_reduction=.1 + observer_reduction_max=.4：" + iid)
		else:
			check(iid.contains("grandfather") or iid.contains("sorites") or iid.contains("red_queen") or iid.contains("survivor_bias"), "D07 待 DSH6 合入的新增物品：" + iid)
	for recipe in ParadoxCatalog.proposed_recipes():
		var rid := str(recipe.get("recipe_id", ""))
		if public_recipes.has(rid):
			check(public_recipes[rid] == recipe, "D07 与现有 DSH6 配方完全一致：" + rid)
	var pool_prop := ParadoxCatalog.proposed_fragment_pool()
	check(pool_prop.size() == 8 and pool_prop == _read_json("res://data/rewards/loot_tables.json").get("fragment_pool", []), "D07 碎片池与正式提案 8 项一致")

	# 悖论附着、组合白名单、核心组合互斥。
	var all_pids := ParadoxCatalog.all_ids()
	for pid in all_pids:
		check(bool(ParadoxCatalog.validate_attachment("normal", [pid]).ok), "D08 普通怪可附着 1 个悖论：" + pid)
		check(bool(ParadoxCatalog.validate_attachment("boss", [pid]).ok), "D08 首领可附着单悖论：" + pid)
		check(not bool(ParadoxCatalog.validate_attachment("summon", [pid]).ok), "D08 召唤物不可附着：" + pid)
		check(not bool(ParadoxCatalog.validate_attachment("normal", [pid, pid]).ok), "D08 不可重复附着同一悖论：" + pid)
		check(not bool(ParadoxCatalog.validate_attachment("normal", [pid, "paradox_missing"]).ok), "D08 未知悖论拒绝")
	var allowed_pair_count := 0
	for i in range(all_pids.size()):
		for j in range(i + 1, all_pids.size()):
			var a := str(all_pids[i])
			var b := str(all_pids[j])
			var allowed := ParadoxCatalog.is_pair_allowed(a, b)
			if allowed:
				allowed_pair_count += 1
			check(bool(ParadoxCatalog.validate_attachment("boss", [a, b]).ok) == allowed, "D08 首领双悖论严格按白名单：" + a + "+" + b)
			check(not bool(ParadoxCatalog.validate_attachment("normal", [a, b]).ok), "D08 普通怪禁止双悖论：" + a + "+" + b)
	check(allowed_pair_count == 3, "D08 兼容白名单恰为 3 对")
	for i in range(expected_core.size()):
		for j in range(i + 1, expected_core.size()):
			check(not bool(ParadoxCatalog.validate_attachment("boss", [expected_core[i], expected_core[j]]).ok), "D08 四个核心悖论互不组合：" + expected_core[i] + "+" + expected_core[j])
	check(not bool(ParadoxCatalog.validate_attachment("boss", ["paradox_zeno", "paradox_observer"]).ok), "D08 明确禁止的芝诺+观察者被拒")
	check(not bool(ParadoxCatalog.validate_attachment("boss", ["paradox_theseus", "paradox_survivor_bias"]).ok), "D08 明确禁止的忒修斯+幸存者偏差被拒")
	check(not bool(ParadoxCatalog.validate_attachment("boss", ["paradox_zeno", "paradox_sorites"]).ok), "D08 非白名单组合即使可数值计算也拒绝")
	check(not bool(ParadoxCatalog.validate_attachment("boss", ["paradox_grandfather", "paradox_theseus", "paradox_sorites"]).ok), "D08 首领最多 2 个悖论")

	# 黑暗悖论体适配器 + DSH6 BattleRequest 契约 + 碎片映射。
	var build_single := EnemyCatalog.build_paradox_entity("enemy_goblin", ["paradox_zeno"], {"count": 1, "depth": 3})
	check(bool(build_single.ok), "D09 构造芝诺哥布林成功")
	check(str(build_single.unit.get("unit_id", "")) == "enemy_goblin__paradox_zeno", "D09 复合稳定 ID")
	check(str(build_single.unit.get("base_enemy_id", "")) == "enemy_goblin" and build_single.unit.get("paradox_ids", []) == ["paradox_zeno"], "D09 保留基础敌人与悖论 ID")
	check(build_single.unit.get("fragment_ids", []) == ["fragment_zeno"] and str(build_single.unit.get("fragment_id", "")) == "fragment_zeno", "D09 单悖论掉落碎片映射")
	check(not bool(build_single.unit.get("paradox_entity", false)) == false, "D09 paradox_entity 标记为真")
	var built_request := _minimal_battle(build_single.unit)
	check(bool(Contracts.validate_battle_request(built_request).ok), "D09 悖论体条目可通过 DSH6 BattleRequest 校验")
	check(Contracts.is_stable_id(build_single.unit.get("unit_id", "")), "D09 复合 ID 符合稳定 ID 正则")
	var pair1 := EnemyCatalog.build_paradox_entity("enemy_boss_treant", ["paradox_red_queen", "paradox_grandfather"], {})
	var pair2 := EnemyCatalog.build_paradox_entity("enemy_boss_treant", ["paradox_grandfather", "paradox_red_queen"], {})
	check(bool(pair1.ok) and bool(pair2.ok), "D09 首领允许的白名单组合可构造")
	check(str(pair1.unit.get("unit_id", "")) == str(pair2.unit.get("unit_id", "")), "D09 双悖论 ID 与输入顺序无关")
	check(pair1.unit.get("fragment_ids", []) == ["fragment_grandfather", "fragment_red_queen"], "D09 双悖论首领映射两个对应碎片")
	check(str(pair1.unit.get("fragment_id", "")) == "", "D09 多碎片时平铺 fragment_id 留空")
	check(not bool(EnemyCatalog.build_paradox_entity("enemy_goblin", ["paradox_zeno", "paradox_observer"], {}).ok), "D09 非法组合不可构造")
	check(not bool(EnemyCatalog.build_paradox_entity("enemy_treant_sapling", ["paradox_zeno"], {}).ok), "D09 召唤物不可构造悖论体")
	check(EnemyCatalog.parse_entity_unit_id("enemy_goblin__paradox_zeno").valid, "D09 可解析复合 ID")
	check(EnemyCatalog.fragment_ids_for_unit("enemy_goblin").is_empty(), "D09 普通怪不映射碎片")
	check(EnemyCatalog.fragment_id_for_enemy("enemy_goblin__paradox_zeno") == "fragment_zeno", "D09 敌人→碎片映射函数")
	for base in EnemyCatalog.normal_ids() + EnemyCatalog.boss_ids():
		for pid in all_pids:
			var built := EnemyCatalog.build_paradox_entity(str(base), [pid], {})
			check(bool(built.ok), "D09 全量构造 %s + %s" % [str(base), str(pid)])
			if built.ok:
				var expected_fragment := str(ParadoxCatalog.get_paradox(str(pid)).get("fragment_id", ""))
				check(EnemyCatalog.fragment_ids_for_unit(str(built.unit.get("unit_id", ""))) == [expected_fragment], "D09 全量碎片映射 %s + %s" % [str(base), str(pid)])
				check(bool(Contracts.validate_battle_request(_minimal_battle(built.unit)).ok), "D09 DSH6 请求合法 %s + %s" % [str(base), str(pid)])
	# 给 DSH6 的静态映射表与运行时生成规则逐条一致。
	var drops_doc := _read_json("res://data/paradoxes/fragment_drops.json")
	var drop_entries: Array = drops_doc.get("entries", [])
	var drops_map: Dictionary = drops_doc.get("drops", {})
	check(int(drops_doc.get("entry_count", -1)) == 129 and drop_entries.size() == 129 and drops_map.size() == 129, "D09 静态碎片映射表 129 条 = 15 敌人×8 单悖论 + 3 首领×3 白名单双悖论")
	check((drops_doc.get("by_paradox", {}) as Dictionary).size() == 8, "D09 静态映射含 8 个 paradox_id→fragment_id")
	var drops_all_ok := true
	for row in drop_entries:
		var uid := str(row.get("unit_id", ""))
		if EnemyCatalog.fragment_ids_for_unit(uid) != row.get("fragment_ids", []) or drops_map.get(uid, []) != row.get("fragment_ids", []):
			drops_all_ok = false
		if (row.get("paradox_ids", []) as Array).size() == 2 and not ParadoxCatalog.is_pair_allowed(str(row.paradox_ids[0]), str(row.paradox_ids[1])):
			drops_all_ok = false
	check(drops_all_ok, "D09 静态映射每条均可由 EnemyCatalog 复算且双悖论仅白名单")
	var mapped_singles := 0
	var mapped_pairs := 0
	for row in drop_entries:
		if (row.get("paradox_ids", []) as Array).size() == 1:
			mapped_singles += 1
		elif (row.get("paradox_ids", []) as Array).size() == 2:
			mapped_pairs += 1
	check(mapped_singles == 120 and mapped_pairs == 9, "D09 映射覆盖所有 12 普通怪与 3 首领单附着，以及 3 首领的 3 个兼容配对")

	# 属性成长。
	var goblin_base: Dictionary = EnemyCatalog.get_enemy("enemy_goblin").get("stats", {})
	var depth1 := EnemyCatalog.to_battle_unit("enemy_goblin", 2, {"depth": 1})
	check(int(depth1.stats.hp) == int(goblin_base.hp) and int(depth1.stats.attack) == int(goblin_base.attack), "D10 深度 1 为基础值")
	check(str(depth1.unit_id) == "enemy_goblin" and int(depth1.count) == 2 and depth1.paradox_ids.is_empty(), "D10 普通敌人适配条目")
	var depth11 := EnemyCatalog.to_battle_unit("enemy_goblin", 2, {"depth": 21})
	check(int(depth11.stats.hp) > int(depth1.stats.hp) and int(depth11.stats.attack) > int(depth1.stats.attack) and int(depth11.stats.defense) > int(depth1.stats.defense), "D10 深度提高 HP/攻击/防御")
	check(int(depth11.stats.speed) == int(goblin_base.speed) and int(depth11.stats.attack_range) == int(goblin_base.attack_range), "D10 速度/射程不被深度成长改写")
	var elite1 := EnemyCatalog.to_battle_unit("enemy_goblin", 1, {"depth": 1, "elite": true})
	check(int(elite1.stats.hp) == int(floor(float(goblin_base.hp) * 1.5 + 0.5)), "D10 精英倍率作用于生命")
	check(str(elite1.rank) == "elite" and str(elite1.base_rank) == "normal", "D10 精英条目标记")
	var boss1 := EnemyCatalog.to_battle_unit("enemy_boss_treant", 1, {"depth": 1})
	var boss11 := EnemyCatalog.to_battle_unit("enemy_boss_treant", 1, {"depth": 11})
	check(int(boss11.stats.hp) > int(boss1.stats.hp) and str(boss11.rank) == "boss", "D10 首领使用自己的成长率")
	var deep := EnemyCatalog.to_battle_unit("enemy_goblin", 1, {"depth": 1000000000, "elite": true})
	check(int(deep.stats.hp) > 0 and int(deep.stats.hp) == int(floor(float(goblin_base.hp) * 25.0 * 1.5 + 0.5)), "D10 极深深度成长封顶且有限")
	check(not bool(EnemyCatalog.to_battle_unit("enemy_missing", 1).size() > 0), "D10 未知敌人返回空")
	check(EnemyCatalog.to_battle_unit("enemy_boss_treant", 1, {"elite": true}).get("base_rank", "") == "boss", "D10 首领不会被误标为普通精英")

	# 怪物池与确定性阵容生成。
	var all_pools := EnemyCatalog.pools()
	check(all_pools.size() == 3, "D11 三个副本怪物池")
	var cover := {}
	for pool_id in all_pools:
		var pool: Dictionary = all_pools[pool_id]
		for entry in pool.get("entries", []):
			cover[str(entry.get("enemy_id", ""))] = true
			check(EnemyCatalog.get_enemy(str(entry.get("enemy_id", ""))).get("rank", "") == "normal", "D11 池内只能普通怪：" + str(pool_id))
		var previous_signature := ""
		var changed := false
		for s in range(1, 9):
			var lineup := EnemyCatalog.generate_lineup(str(pool_id), 11, 5, s * 7919)
			check(bool(lineup.ok), "D11 阵容生成成功 %s seed=%d" % [str(pool_id), s])
			check(int(lineup.spent) <= 11 and int(lineup.remaining) == 11 - int(lineup.spent), "D11 预算不超支 %s seed=%d" % [str(pool_id), s])
			check(int(lineup.total_units) <= int(pool.max_units) and int(lineup.total_units) > 0, "D11 数量受 max_units 限制且非空 %s seed=%d" % [str(pool_id), s])
			check((lineup.selected_ids as Array).size() == int(lineup.total_units), "D11 selected_ids 数量一致")
			var count_sum := 0
			for eu in lineup.enemy_units:
				count_sum += int(eu.count)
				check(bool(Contracts.validate_battle_request(_minimal_battle(eu)).ok), "D11 生成单位通过 BattleRequest")
				var cap_for_eu := -1
				for raw_entry2 in pool.entries:
					if str(raw_entry2.enemy_id) == str(eu.base_enemy_id):
						cap_for_eu = int(raw_entry2.max_count)
				check(cap_for_eu > 0 and int(eu.count) <= cap_for_eu, "D11 生成条数受 max_count 限制")
			check(count_sum == int(lineup.total_units), "D11 聚合条目人数守恒")
			var again := EnemyCatalog.generate_lineup(str(pool_id), 11, 5, s * 7919)
			check(again == lineup, "D11 同池同预算同深度同种子结果一致")
			var sig := ",".join(lineup.selected_ids)
			if not previous_signature.is_empty() and sig != previous_signature:
				changed = true
			previous_signature = sig
		check(changed, "D11 不同种子能产生不同阵容：" + str(pool_id))
		var low_depth := EnemyCatalog.generate_lineup(str(pool_id), 30, 1, 17)
		for eu in low_depth.enemy_units:
			var entry_match: Dictionary = {}
			for raw_entry in pool.entries:
				if str(raw_entry.enemy_id) == str(eu.base_enemy_id):
					entry_match = raw_entry
			check(int(entry_match.get("min_depth", 1)) <= 1, "D11 深度 1 不生成未解锁怪物：" + str(eu.base_enemy_id))
	var forest: Dictionary = all_pools["pool_forest_ruins"]
	for entry in forest.entries:
		cover[str(entry.enemy_id)] = true
	for eid in EnemyCatalog.normal_ids():
		check(cover.has(eid), "D11 12 种普通怪均进入至少一个怪物池：" + eid)
	var excluded_line := EnemyCatalog.generate_lineup("pool_abandoned_mine", 20, 5, 123, {"excluded_ids": ["enemy_brute"], "max_units": 2})
	check(bool(excluded_line.ok) and not (excluded_line.selected_ids as Array).has("enemy_brute") and int(excluded_line.total_units) <= 2, "D11 排除列表与 max_units 生效")
	check(not bool(EnemyCatalog.generate_lineup("pool_missing", 10, 1, 1).ok), "D11 未知怪物池拒绝")
	check(int(EnemyCatalog.generate_lineup("pool_forest_ruins", 1, 1, 1).total_units) == 0, "D11 预算不足时不会超支或随便送出昂贵单位")

	# 输入输出不可变：调用者修改返回副本不影响缓存。
	var got := EnemyCatalog.get_enemy("enemy_goblin")
	got["name"] = "被调用者篡改"
	check(str(EnemyCatalog.get_enemy("enemy_goblin").name) != "被调用者篡改", "D12 get_enemy 返回深拷贝")
	var par := ParadoxCatalog.get_paradox("paradox_zeno")
	par["name"] = "篡改"
	check(str(ParadoxCatalog.get_paradox("paradox_zeno").name) == "芝诺的乌龟", "D12 get_paradox 返回深拷贝")

	print("DSH3 DATA: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
