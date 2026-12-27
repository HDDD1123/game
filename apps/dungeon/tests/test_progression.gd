extends SceneTree
## D 组：悖论碎片立即使用/保留带出、铁匠铺加工饰品、装备与卸下、保存读取后数量不变。
const Presets = preload("res://core/integration/presets.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const Progression = preload("res://core/integration/progression.gd")
const SaveStore = preload("res://core/persistence/save_store.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	# -------- 加工饰品 --------
	var state: Dictionary = Presets.normal_starter()
	state.warehouse.fragments["fragment_zeno"] = 1
	state.warehouse.resources["ore"] = 10
	var snapshot := JSON.stringify(state)
	var preview: Dictionary = Progression.can_craft(state, "recipe_zeno")
	check(bool(preview.get("ok", false)), "加工预览可加工")
	check(JSON.stringify(state) == snapshot, "预览/取消不扣任何资源")
	# 材料不足时不扣
	var poor: Dictionary = Presets.normal_starter()
	poor.warehouse.fragments["fragment_zeno"] = 1
	poor.warehouse.resources["ore"] = 4
	var poor_snap := JSON.stringify(poor)
	check(not bool(Progression.craft_accessory(poor, "recipe_zeno").get("ok", true)), "D06 加工资源不足被拒")
	check(JSON.stringify(poor) == poor_snap, "D06 加工失败不扣碎片/资源")
	# 正常加工
	var crafted: Dictionary = Progression.craft_accessory(state, "recipe_zeno")
	check(bool(crafted.get("ok", false)), "D05 加工饰品成功")
	check(int(state.warehouse.fragments.get("fragment_zeno", 0)) == 0, "D05 消耗碎片 1")
	check(int(state.warehouse.resources.get("ore", 0)) == 5, "D05 消耗矿石 5")
	check(int(state.warehouse.accessories.get("accessory_zeno", 0)) == 1, "D05 获得饰品 1")
	var again: Dictionary = Progression.craft_accessory(state, "recipe_zeno")
	check(not bool(again.get("ok", true)), "D10 无碎片时不能再次加工")
	check(int(state.warehouse.accessories.get("accessory_zeno", 0)) == 1, "D10 重复操作不复制饰品")
	# -------- 装备与卸下 --------
	var eq: Dictionary = Progression.equip_accessory(state, "talent_marshal", "accessory_zeno")
	check(bool(eq.get("ok", false)), "D07 装备饰品")
	check(int(state.warehouse.accessories.get("accessory_zeno", 0)) == 0, "D07 装备后从仓库移出")
	check((state.equipped.get("talent_marshal", []) as Array).has("accessory_zeno"), "D07 装备栏记录")
	check(Progression.accessory_effects(state, "talent_marshal").size() == 1, "D07 装备效果可读取")
	check(not bool(Progression.equip_accessory(state, "talent_marshal", "accessory_zeno").get("ok", true)), "D10 已装备的饰品不能再复制")
	check(int(state.warehouse.accessories.get("accessory_zeno", 0)) == 0, "D10 仓库数量不变")
	var un: Dictionary = Progression.unequip_accessory(state, "talent_marshal", "accessory_zeno")
	check(bool(un.get("ok", false)), "D08 卸下饰品")
	check(int(state.warehouse.accessories.get("accessory_zeno", 0)) == 1, "D08 卸下后回到仓库")
	check(not state.equipped.has("talent_marshal"), "D08 装备栏清空")
	# 再装备，保存读取后仍在
	Progression.equip_accessory(state, "talent_marshal", "accessory_zeno")
	var store = SaveStore.new()
	var path := "user://test_progression_save.json"
	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	check(store.save_game(state, path).ok, "D09 装备后保存成功")
	var loaded: Dictionary = store.load_game(path)
	check(loaded.ok, "D09 读取成功")
	check((loaded.state.equipped.get("talent_marshal", []) as Array).has("accessory_zeno"), "D09 读取后装备保留")
	check(int(loaded.state.warehouse.accessories.get("accessory_zeno", 0)) == 0, "D09 读取后不会复制出额外饰品")
	for suffix in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))

	# -------- 立即使用碎片（临时效果）-------
	var s2: Dictionary = Presets.normal_starter()
	var req: Dictionary = ExpeditionService.build_default_request(s2, {"control_mode": "manual", "expedition_id": "exp_frag_use"})
	ExpeditionService.start(s2, req)
	s2.expedition.pending_rewards.append({"reward_id": "rw_test_frag", "kind": "fragment", "target_id": "fragment_zeno", "amount": 1, "source": "stage"})
	var temp_before: int = s2.expedition.temporary_modifiers.size()
	var used: Dictionary = Progression.use_fragment_now(s2, "fragment_zeno")
	check(bool(used.get("ok", false)), "D02 立即使用碎片")
	check(s2.expedition.temporary_modifiers.size() == temp_before + 1, "D02 使用后获得本次远征临时效果")
	check(int(s2.expedition.consumed_items.get("fragment_zeno", 0)) == 1, "D02 已消耗记录")
	var still_there := false
	for rw in s2.expedition.pending_rewards:
		if str(rw.target_id) == "fragment_zeno":
			still_there = true
	check(not still_there, "D02 用掉的碎片从待领奖励移除，不会带出")
	check(not bool(Progression.use_fragment_now(s2, "fragment_zeno").get("ok", true)), "D10 同一碎片不能使用两次")
	ExpeditionService.retreat(s2)
	var set2: Dictionary = ExpeditionService.settle(s2)
	check(set2.ok, "使用碎片后结算成功")
	check(not (set2.result.earned_fragments as Dictionary).has("fragment_zeno"), "D02 已使用的碎片不随结算带出")
	check(int(s2.warehouse.fragments.get("fragment_zeno", 0)) == 0, "D02 仓库没有多出碎片")

	# -------- 保留碎片并带出 --------
	var s3: Dictionary = Presets.normal_starter()
	var req3: Dictionary = ExpeditionService.build_default_request(s3, {"control_mode": "manual", "expedition_id": "exp_frag_keep"})
	ExpeditionService.start(s3, req3)
	s3.expedition.pending_rewards.append({"reward_id": "rw_test_frag2", "kind": "fragment", "target_id": "fragment_zeno", "amount": 1, "source": "stage"})
	ExpeditionService.retreat(s3)
	var set3: Dictionary = ExpeditionService.settle(s3)
	check(set3.ok, "保留碎片后撤退结算成功")
	check(int(set3.result.earned_fragments.get("fragment_zeno", 0)) == 1, "D03/D04 保留的碎片按 70% 带出（1 件四舍五入保留）")
	check(int(s3.warehouse.fragments.get("fragment_zeno", 0)) == 1, "D04 结算后碎片入库")
	# 带出的碎片可加工
	s3.warehouse.resources["ore"] = 10
	check(bool(Progression.craft_accessory(s3, "recipe_zeno").get("ok", false)), "D05 带出的碎片可加工")
	check(int(s3.warehouse.accessories.get("accessory_zeno", 0)) == 1, "D05 加工后获得饰品")

	print("DUNGEON PROGRESSION: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
