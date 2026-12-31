extends SceneTree
## DSH4 地下城/奇遇数据目录自检（三个副本各 20 关、节点类型、哨站、无限模式、敌人/强化/奇遇引用）。
const Catalog = preload("res://core/dungeon/dungeon_catalog.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var result: Dictionary = Catalog.validate()
	check(bool(result.get("ok", false)), "数据自检通过：%s" % str(result.get("errors", [])))
	check(int(result.get("dungeons", 0)) == 3, "3 个副本")
	check(int(result.get("encounters", 0)) == 8, "8 个奇遇")
	var ids: Array = Catalog.all_ids()
	check(ids == ["dungeon_forest_ruins", "dungeon_abandoned_mine", "dungeon_necropolis"], "副本 ID 顺序与名称一致：%s" % str(ids))
	var select_list: Array = Catalog.list_for_select()
	check(select_list.size() == 3 and str(select_list[0].get("dungeon_id", "")) == "dungeon_forest_ruins", "选择列表可给 UI")
	check(int(select_list[0].get("stage_count", 0)) == 20, "选择列表含关数")

	for dungeon_id in ids:
		var stages: Array = Catalog.raw_stages(dungeon_id)
		check(stages.size() == 20, "%s 有 20 关" % dungeon_id)
		var kinds := {}
		var checkpoints: Array = []
		var stage_ids := {}
		for i in stages.size():
			var st: Dictionary = stages[i]
			kinds[str(st.get("kind", ""))] = true
			stage_ids[str(st.get("stage_id", ""))] = true
			if bool(st.get("checkpoint", false)):
				checkpoints.append(i + 1)
			# 背景循环：每 5 关换一次背景（第 1-5 关 bg1，6-10 bg2...）
			var d: Dictionary = Catalog.get_dungeon(dungeon_id)
			var bgs: Array = d.get("backgrounds", [])
			check(str(st.get("background", "")) == str(bgs[int(i / 5) % bgs.size()]), "%s/%s 背景循环正确" % [dungeon_id, str(st.get("stage_id", ""))])
		check(kinds.size() == 6, "%s 六种节点齐全" % dungeon_id)
		check(checkpoints == [5, 10, 15], "%s 哨站在 5/10/15 关" % dungeon_id)
		check(stage_ids.size() == 20, "%s 关卡 ID 唯一" % dungeon_id)
		# 第 20 关首领
		var boss_stage: Dictionary = Catalog.stage_for(dungeon_id, "dungeon", 20)
		check(str(boss_stage.get("kind", "")) == "boss", "%s 第 20 关是首领" % dungeon_id)
		check((boss_stage.get("enemy_units", []) as Array).size() >= 1, "%s 首领关有 enemy_units" % dungeon_id)
		var boss_id := str(((boss_stage.get("enemy_units", []) as Array)[0] as Dictionary).get("unit_id", ""))
		check(boss_id.begins_with("enemy_boss_"), "%s 首领是真实首领 ID：%s" % [dungeon_id, boss_id])
		# 普通关：enemy_units 有完整统计
		var normal: Dictionary = Catalog.stage_for(dungeon_id, "dungeon", 1)
		var units: Array = normal.get("enemy_units", [])
		check(units.size() >= 1 and (units[0] as Dictionary).get("stats") is Dictionary, "%s 第 1 关 enemy_units 有 stats" % dungeon_id)
		check((units[0] as Dictionary).has("unit_id") and int((units[0] as Dictionary).get("count", 0)) >= 1, "%s enemy_units 含 unit_id/count" % dungeon_id)
		# 越界
		check(Catalog.stage_for(dungeon_id, "dungeon", 21).is_empty(), "%s 副本模式 21 关为空" % dungeon_id)
	# 哨站 ID 来自实际 stage_id
	var st10: Dictionary = Catalog.raw_stages("dungeon_abandoned_mine")[9]
	var cp10 := Catalog.checkpoint_id(str(st10.stage_id))
	check(Catalog.checkpoint_start_stage("dungeon_abandoned_mine", cp10) == 11, "哨站 10 → 从第 11 关出发")
	check(Catalog.checkpoint_start_stage("dungeon_abandoned_mine", "checkpoint_stage_bogus") == 0, "无效哨站返回 0")
	check(Catalog.checkpoint_start_stage("dungeon_abandoned_mine", Catalog.checkpoint_id(str(Catalog.raw_stages("dungeon_abandoned_mine")[0].stage_id))) == 0, "非哨站关返回 0")

	# 无限模式
	for dungeon_id in ids:
		var inf1: Dictionary = Catalog.stage_for(dungeon_id, "infinite", 1)
		var inf2: Dictionary = Catalog.stage_for(dungeon_id, "infinite", 2)
		var inf101: Dictionary = Catalog.stage_for(dungeon_id, "infinite", 101)
		check(not inf1.is_empty() and str(inf1.stage_id).contains("_inf_"), "%s 无限模式 stage_id 使用 inf 前缀" % dungeon_id)
		check(str(inf1.stage_id) != str(inf2.stage_id), "%s 无限模式每层 ID 不同" % dungeon_id)
		check(not bool(inf101.get("checkpoint", false)), "%s 无限模式不产生哨站" % dungeon_id)
		check((inf101.get("first_clear_rewards", []) as Array).is_empty(), "%s 无限模式无首通奖励" % dungeon_id)
		check(int(inf101.get("depth", 0)) == 101, "%s 无限模式深度 101" % dungeon_id)
		var base1: Dictionary = Catalog.stage_for(dungeon_id, "dungeon", 1)
		var n1: Dictionary = (base1.get("enemy_units", []) as Array)[0]
		var n101: Dictionary = (inf101.get("enemy_units", []) as Array)[0]
		var hp1 := float((n1.get("stats", {}) as Dictionary).get("hp", 0))
		var hp101 := float((n101.get("stats", {}) as Dictionary).get("hp", 0))
		check(hp101 > hp1, "%s 无限深度 101 敌人比第 1 关强" % dungeon_id)
		# 循环：第 21 层模板对应第 1 关（同背景/同类）
		var inf21: Dictionary = Catalog.stage_for(dungeon_id, "infinite", 21)
		check(str(inf21.get("kind", "")) == str(base1.get("kind", "")), "%s 无限模式 21 层循环回第 1 关模板" % dungeon_id)
		check(str(inf21.get("background", "")) == str(base1.get("background", "")), "%s 无限模式背景循环" % dungeon_id)

	# 奇遇
	for enc in Catalog.all_encounters():
		check((enc.get("choices", []) as Array).size() >= 2, "奇遇 %s 至少 2 个选项" % str(enc.get("encounter_id", "")))
		for c in enc.get("choices", []):
			check(not str(c.get("label", "")).is_empty() and not str(c.get("result_text", "")).is_empty(), "奇遇选项有中文标签与反馈")
	# 强化
	check(Catalog.all_upgrades().size() >= 12, "强化定义至少 12 个（实际 %d）" % Catalog.all_upgrades().size())
	for up in Catalog.all_upgrades():
		var mod := {"modifier_id": str(up.get("modifier_id", "")), "source": str(up.get("source", "")),
			"stat": str(up.get("stat", "")), "description": str(up.get("description", "")),
			"scope": str(up.get("scope", "")), "op": str(up.get("op", "")), "value": up.get("value", 0)}
		var check_mod := preload("res://core/contracts/contracts.gd").validate_modifier(mod)
		check(bool(check_mod.get("ok", false)), "强化 %s 符合 ModifierData 契约：%s" % [str(up.get("modifier_id", "")), str(check_mod.get("errors", []))])

	# 剧情节点数据：event/reward/upgrade 各有正确字段
	for dungeon_id in ids:
		for st in Catalog.raw_stages(dungeon_id):
			match str(st.get("kind", "")):
				"event": check(not str(st.get("encounter_id", "")).is_empty() and not Catalog.encounter(str(st.encounter_id)).is_empty(), "%s/%s 奇遇引用有效" % [dungeon_id, str(st.stage_id)])
				"reward": check(st.get("stage_reward") is Dictionary, "%s/%s 奖励节点有 stage_reward" % [dungeon_id, str(st.stage_id)])
				"upgrade": check((st.get("upgrade_pool", []) as Array).size() >= 3, "%s/%s 强化池至少 3 个" % [dungeon_id, str(st.stage_id)])

	print("DSH4 DUNGEON CATALOG: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
