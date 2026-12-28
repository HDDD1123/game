extends SceneTree
## DSH2 Phase 1：士兵名单、编队、拆合、验证、装备、转职、退役、阵容保存。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_party.gd

const Party = preload("res://core/party/party_rules.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _soldier(id: String, profession: String, age: int = 300, health: String = "healthy", stage: String = "adult") -> Dictionary:
	return {
		"soldier_id": id, "age": age, "age_stage": stage, "profession_id": profession,
		"level": 1, "experience": 0, "lifetime_experience": 0,
		"health_status": health, "equipment_ids": [], "traits": [], "is_alive": health != "dead",
	}

func _soldiers() -> Dictionary:
	var p := Party.new()
	var list := [
		_soldier("soldier_a1", "unit_militia"), _soldier("soldier_a2", "unit_militia"),
		_soldier("soldier_a3", "unit_militia"), _soldier("soldier_a4", "unit_militia"),
		_soldier("soldier_s1", "unit_shield"), _soldier("soldier_s2", "unit_shield"),
		_soldier("soldier_r1", "unit_archer"), _soldier("soldier_r2", "unit_archer"),
		_soldier("soldier_h1", "unit_healer"), _soldier("soldier_w1", "unit_swordsman"),
		_soldier("soldier_child", "unit_militia", 120, "healthy", "child"),
		_soldier("soldier_elder", "unit_militia", 800, "healthy", "elder"),
		_soldier("soldier_injured", "unit_militia", 300, "injured"),
		_soldier("soldier_dead", "unit_militia", 300, "dead"),
	]
	var indexed := p.index_soldiers(list)
	check(bool(indexed.ok), "士兵名单索引成功")
	return indexed.soldiers

func _initialize() -> void:
	var p := Party.new()
	var soldiers: Dictionary = _soldiers()

	# 编队成功
	var form := p.form_squad("sq_m1", "unit_militia", ["soldier_a1", "soldier_a2", "soldier_a3", "soldier_a4"], soldiers, 0)
	check(bool(form.ok), "民兵小队编队成功")
	check(int(form.squad.initial_count) == 4 and int(form.squad.alive_count) == 4, "人数 4 守恒")
	check(int(form.squad.base_stats.max_hp) == 30 and int(form.squad.base_stats.attack_range) == 1, "基础属性来自职业")
	check(Contracts.validate_squad(form.squad).ok, "SquadData 通过公共契约")

	# 非法阵容
	var child := p.form_squad("sq_c", "unit_militia", ["soldier_a1", "soldier_child"], soldiers)
	check(not bool(child.ok), "儿童不能编队")
	var elder := p.form_squad("sq_e", "unit_militia", ["soldier_a1", "soldier_elder"], soldiers)
	check(not bool(elder.ok), "老年人不能编队")
	var injured := p.form_squad("sq_i", "unit_militia", ["soldier_a1", "soldier_injured"], soldiers)
	check(not bool(injured.ok), "负伤士兵不能编队")
	var dead := p.form_squad("sq_d", "unit_militia", ["soldier_a1", "soldier_dead"], soldiers)
	check(not bool(dead.ok), "阵亡士兵不能编队")
	var mismatch := p.form_squad("sq_x", "unit_shield", ["soldier_a1", "soldier_s1"], soldiers)
	check(not bool(mismatch.ok), "职业不一致被拒")
	var dup := p.form_squad("sq_dup", "unit_militia", ["soldier_a1", "soldier_a1"], soldiers)
	check(not bool(dup.ok), "同一士兵重复编队被拒")
	var unknown := p.form_squad("sq_u", "unit_militia", ["soldier_a1", "no_such"], soldiers)
	check(not bool(unknown.ok), "不存在的士兵被拒")

	# 整队校验：同一士兵不能进两个小队
	var form2 := p.form_squad("sq_m2", "unit_militia", ["soldier_a3", "soldier_a4"], soldiers, 1)
	# 真正构造两小队共享士兵
	var shared_sq := (form.squad as Dictionary).duplicate(true)
	shared_sq.squad_id = "sq_dup2"
	shared_sq.formation_position = 2
	var party_check := p.validate_party([form.squad, shared_sq], soldiers)
	check(not bool(party_check.ok), "同一士兵不能同时属于两个小队")
	check(str(party_check.errors).contains("同一士兵"), "给出重复分配原因")

	# 正常多小队
	var shield := p.form_squad("sq_sh", "unit_shield", ["soldier_s1", "soldier_s2"], soldiers, 1)
	var archer := p.form_squad("sq_ar", "unit_archer", ["soldier_r1", "soldier_r2"], soldiers, 2)
	var healer := p.form_squad("sq_he", "unit_healer", ["soldier_h1"], soldiers, 3)
	var ok_party := p.validate_party([form.squad, shield.squad, archer.squad, healer.squad], soldiers)
	check(bool(ok_party.ok), "合法 4 小队阵容通过: %s" % str(ok_party.errors))

	# 阵位重复
	var dup_pos := p.form_squad("sq_pos", "unit_swordsman", ["soldier_w1"], soldiers, 0)
	check(not bool(p.validate_party([form.squad, dup_pos.squad], soldiers).ok), "阵位重复被拒")

	# 拆队
	var split := p.split_squad(form.squad, 2, "sq_m1b", 4)
	check(bool(split.ok), "拆队成功")
	var s1: Dictionary = split.squads[0]
	var s2: Dictionary = split.squads[1]
	check(int(s1.initial_count) + int(s2.initial_count) == 4, "拆队人数守恒")
	check(s1.soldier_ids.size() == 2 and s2.soldier_ids.size() == 2, "两队各 2 人")
	check(not bool(p.split_squad(form.squad, 0, "sq_bad", 5).ok), "拆 0 人被拒")

	# 合并
	var merged := p.merge_squads(s1, s2, "sq_m1_merged")
	check(bool(merged.ok) and int(merged.squad.initial_count) == 4, "合并后恢复 4 人")
	check(not bool(p.merge_squads(s1, archer.squad, "sq_bad2").ok), "不同职业不能合并")

	# 战力预估
	var power_a := p.power_estimate(form.squad)
	var power_b := p.power_estimate(form.squad, "talent_marshal")
	check(power_a > 0, "战力预估为正")
	check(power_b > power_a, "带元帅修正战力更高")

	# 装备与饰品
	var items := p.items()
	check(not items.is_empty(), "物品目录可读")
	var equipment_ids: Array = []
	var accessory_ids: Array = []
	for iid in items:
		match String((items[iid] as Dictionary).get("kind", "")):
			"equipment": equipment_ids.append(iid)
			"accessory": accessory_ids.append(iid)
	var test_items: Dictionary = items.duplicate(true)
	for k in 3:
		var fake_id := "equipment_test_%d" % k
		test_items[fake_id] = {"item_id": fake_id, "name": "测试装备", "kind": "equipment"}
		equipment_ids.append(fake_id)
	check(equipment_ids.size() >= 2, "有至少 2 件可测装备（目录不足时用测试装备补）")
	check(accessory_ids.size() >= 1, "目录里至少 1 件饰品")
	var one_eq := p.validate_equipment(soldiers["soldier_a1"], [equipment_ids[0]], test_items)
	check(bool(one_eq.ok), "1 件装备合法")
	var one_acc := p.validate_equipment(soldiers["soldier_a1"], [accessory_ids[0]], items)
	check(bool(one_acc.ok), "1 件饰品合法")
	var too_many := p.validate_equipment(soldiers["soldier_a1"], equipment_ids, test_items)
	check(not bool(too_many.ok), "超过 2 件装备被拒")
	var fragment := ""
	for iid in items:
		if String((items[iid] as Dictionary).get("kind", "")) == "fragment":
			fragment = iid
	check(not fragment.is_empty(), "目录里有碎片")
	check(not bool(p.validate_equipment(soldiers["soldier_a1"], [fragment], items).ok), "碎片不能装备")

	# 转职不可逆
	var soldier: Dictionary = soldiers["soldier_a1"]
	var promoted := p.promote(soldier, "unit_shield")
	check(bool(promoted.ok) and String(promoted.soldier.profession_id) == "unit_shield", "民兵可转盾兵")
	var again := p.promote(promoted.soldier, "unit_archer")
	check(not bool(again.ok), "转职后不可再转")
	var non_militia := p.promote(soldiers["soldier_s1"], "unit_archer")
	check(not bool(non_militia.ok), "非民兵不能转职")

	# 退役经验转化
	var elder_s: Dictionary = soldiers["soldier_elder"]
	elder_s["lifetime_experience"] = 100
	var retired := p.retirement_experience(elder_s, 0.5)
	check(bool(retired.ok) and int(retired.barracks_experience) == 50, "退役经验 100→兵站 50")
	check(not bool(p.retirement_experience(soldiers["soldier_a1"]).ok), "成年人不能退役")

	# 阵容保存与重载
	var saved := p.save_party([form.squad, shield.squad, archer.squad])
	var loaded := p.load_party(saved, soldiers)
	check(bool(loaded.ok), "阵容保存后可重载: %s" % str(loaded.errors))
	check((loaded.squads as Array).size() == 3, "重载后 3 个小队")
	check(int((loaded.squads[0] as Dictionary).initial_count) == 4, "重载后人数一致")

	print("dsh2_party: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
