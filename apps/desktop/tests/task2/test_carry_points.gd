extends SceneTree
## 12-18 回执：继承研究点三件套（继承总额 / 每树已分配 / 可用余额）。
## 覆盖 0/1/2 点、同树与跨树消费、每花 1 点保存重载、建筑升级新增点、旧父档不回退、旧档迁移。
const Kingdom = preload("res://core/kingdom.gd")
const SaveStore = preload("res://core/save_store.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _cleanup(paths: Array) -> void:
	for p in paths:
		for suffix in ["", ".bak", ".tmp"]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(str(p) + suffix))

func _first_string_ok(result: Dictionary, label: String) -> void:
	check(bool(result.get("ok", false)), label + "：" + str(result.get("message", "")))

func _make_parent(gen_path: String, saved_skills: Array = []) -> Kingdom:
	var g = Kingdom.new()
	g._generations.path = gen_path
	g.act("new_game", {"enable_content_preview": true})
	for entry in saved_skills:
		check(g.act("unlock_skill", {"tree": entry[0], "node": entry[1]}).ok, "父局解锁 " + str(entry[1]))
	var s: Dictionary = g.snapshot()
	s.food = 357
	s.wood = 87
	s.ore = 96
	s.summary_done = true
	check(g.import_snapshot(s), "父局达成路线")
	return g

func _confirm(g: Kingdom) -> bool:
	check(g.act("abdicate").ok, "隐退")
	return bool(g.act("confirm_inheritance").ok)

func _initialize() -> void:
	var gen_path := "user://test-carry-gen.json"
	var save_path := "user://test-carry-save.json"
	_cleanup([gen_path, save_path])
	var store = SaveStore.new()

	# 0 点：父局已花掉两个自有基础点
	var parent0 = _make_parent(gen_path, [["farm", "farm_tools"], ["housing", "housing_beams"]])
	check(int(parent0.view().preview.points) == 0, "0 点继承：父局无可用基础点")
	check(_confirm(parent0), "0 点：确认交接")
	check(int(parent0.snapshot().carry_total) == 0 and int(parent0.snapshot().carry_points) == 0, "0 点：二代 child carry_total/points = 0")
	check(parent0.act("unlock_skill", {"tree": "farm", "node": "farm_tools"}).ok, "0 点：二代仍可用自有农田点")
	check(store.save_game(parent0, save_path).ok, "0 点：花完自有后保存成功")

	# 1 点：父局已花一个基础点
	var parent1 = _make_parent(gen_path, [["farm", "farm_tools"]])
	check(int(parent1.view().preview.points) == 1, "1 点继承：父局剩 1 点")
	check(_confirm(parent1), "1 点：确认交接")
	var g1 = parent1
	check(int(g1.snapshot().carry_total) == 1 and int(g1.snapshot().carry_points) == 1, "1 点：二代 carry_total=1 / 余额=1")
	var child1_id := str(g1.view().game_id)
	check(store.save_game(g1, save_path).ok, "1 点：初始保存")
	g1.act("advance_month")
	var food1 := int(g1.snapshot().food)
	var month1 := int(g1.snapshot().months)
	check(g1.act("unlock_skill", {"tree": "farm", "node": "farm_tools"}).ok, "1 点：先用自有农田点解锁精细采收")
	check(int(g1.snapshot().carry_points) == 1, "1 点：自有先花，余额仍 1")
	check(store.save_game(g1, save_path).ok, "1 点：花自有后保存成功")
	var reload1 = Kingdom.new()
	reload1._generations.path = gen_path
	check(store.load_game(reload1, save_path).ok, "1 点：花自有点后重载")
	check(str(reload1.view().game_id) == child1_id and int(reload1.snapshot().months) == month1 and int(reload1.snapshot().food) == food1, "1 点：重载后局ID/月份/库存一致")
	check((reload1.view().skills.farm.nodes[0] as Dictionary).get("unlocked", false), "1 点：重载后精细采收保留")
	check(int(reload1.snapshot().carry_points) == 1, "1 点：重载后余额仍 1")

	# 第二个点花在本树（农田灌溉），此时余额变 0，仍必须能保存
	check(reload1.act("unlock_skill", {"tree": "farm", "node": "farm_irrigation"}).ok, "1 点：花继承点解锁灌溉水渠")
	check(int(reload1.snapshot().carry_points) == 0, "1 点：余额变 0")
	check(int((reload1.snapshot().carry_alloc as Dictionary).get("farm", 0)) == 1, "1 点：农田已分配 1 点")
	check(store.save_game(reload1, save_path).ok, "1 点：余额 0 时保存成功（原 bug 场景）")
	var reload1b = Kingdom.new()
	reload1b._generations.path = gen_path
	check(store.load_game(reload1b, save_path).ok, "1 点：余额 0 存档可重载")
	var farm_nodes: Array = reload1b.view().skills.farm.nodes
	check(bool(farm_nodes[0].unlocked) and bool(farm_nodes[1].unlocked), "1 点：重载后两个已解锁节点保留")
	check(int(reload1b.snapshot().carry_points) == 0 and int(reload1b.snapshot().carry_total) == 1, "1 点：重载后余额/总额保留")
	var pending1: Dictionary = reload1b.snapshot().pending
	if not pending1.is_empty():
		check(reload1b.act("reject_refugees", {"event_id": pending1.id}).ok, "1 点：重载后处理来访")
	check(reload1b.act("advance_month").ok, "1 点：重载后可继续过月")

	# 2 点：同树花两点后仍剩 1 点，第三项应可用；再用完第二点（跨树）保存
	var parent2 = _make_parent(gen_path)
	check(int(parent2.view().preview.points) == 2, "2 点继承：父局剩 2 点")
	var parent2_snapshot: Dictionary = parent2.snapshot()
	check(_confirm(parent2), "2 点：确认交接")
	var g2 = parent2
	check(int(g2.snapshot().carry_total) == 2 and int(g2.snapshot().carry_points) == 2, "2 点：二代 carry_total=2 / 余额=2")
	var extra: Dictionary = g2.snapshot()
	extra.wood = 200
	check(g2.import_snapshot(extra), "2 点：补木材（构造样例）")
	g2.act("advance_month")
	check(g2.act("unlock_skill", {"tree": "farm", "node": "farm_tools"}).ok, "2 点：解锁精细采收")
	check(g2.act("unlock_skill", {"tree": "farm", "node": "farm_irrigation"}).ok, "2 点：解锁灌溉水渠")
	check(int(g2.snapshot().carry_points) == 1, "2 点：第二次研究后余额应为 1")
	var rotation_node: Dictionary = (g2.view().skills.farm.nodes[2] as Dictionary)
	check(bool(rotation_node.get("available", false)), "2 点：余额 1 时轮作耕种可用（不重复扣减）")
	check(store.save_game(g2, save_path).ok, "2 点：余额 1 时保存成功")
	# 跨树：民居加固屋梁用自有，加建阁楼用继承点
	check(g2.act("unlock_skill", {"tree": "housing", "node": "housing_beams"}).ok, "2 点：民居加固屋梁（自有）")
	check(int(g2.snapshot().carry_points) == 1, "2 点：跨树前余额仍 1")
	check(g2.act("unlock_skill", {"tree": "housing", "node": "housing_lofts"}).ok, "2 点：加建阁楼（跨树用继承点）")
	check(int(g2.snapshot().carry_points) == 0, "2 点：跨树用完后余额 0")
	check(int((g2.snapshot().carry_alloc as Dictionary).get("housing", 0)) == 1, "2 点：民居已分配 1 点")
	check(store.save_game(g2, save_path).ok, "2 点：跨树用完后保存成功")
	var reload2 = Kingdom.new()
	reload2._generations.path = gen_path
	check(store.load_game(reload2, save_path).ok, "2 点：跨树用完后重载")
	var housing_nodes: Array = reload2.view().skills.housing.nodes
	check(bool(housing_nodes[0].unlocked) and bool(housing_nodes[1].unlocked), "2 点：重载后民居两个节点保留")
	check(int(reload2.snapshot().carry_points) == 0 and int(reload2.snapshot().carry_total) == 2, "2 点：重载后余额/总额保留")
	var saved_food := int(reload2.snapshot().food)
	var saved_months := int(reload2.snapshot().months)
	var saved_id := str(reload2.view().game_id)

	# 建筑升级后新增点可用，且不吞掉已分配的继承点
	check(reload2.act("improve_agriculture").ok, "2 点：升级农田")
	check(int(reload2.view().skills.farm.earned) == 2, "2 点：农田累计点变 2")
	check(int(reload2.view().skills.farm.available) == 1, "2 点：升级后新增 1 点可用")
	check(int(reload2.view().skills.farm.carry) == 1, "2 点：已分配继承点未被吞掉")
	check(reload2.act("unlock_skill", {"tree": "farm", "node": "farm_rotation"}).ok, "2 点：用升级新增点解锁轮作耕种")
	check(int(reload2.snapshot().carry_points) == 0, "2 点：升级新增点不消耗继承余额")
	check(store.save_game(reload2, save_path).ok, "2 点：升级后保存成功")
	var reload2b = Kingdom.new()
	reload2b._generations.path = gen_path
	check(store.load_game(reload2b, save_path).ok, "2 点：升级后重载")
	check(str(reload2b.view().game_id) == saved_id and int(reload2b.view().skills.farm.earned) == 2, "2 点：升级后重载保留")

	# 旧父档重复确认不回退已保存的二代进度
	var parent_again = Kingdom.new()
	parent_again._generations.path = gen_path
	parent_again.save_store = store
	parent_again.save_path = save_path
	var parent_snap: Dictionary = parent2_snapshot
	check(parent_again.import_snapshot(parent_snap), "旧父档样例导入")
	var reenter: Dictionary = parent_again.act("confirm_inheritance")
	check(reenter.ok, "旧父档再确认被受理")
	check(str(parent_again.view().game_id) == saved_id, "回旧父档只回到同一子局")
	check(int(parent_again.snapshot().months) == saved_months and int(parent_again.snapshot().food) == saved_food, "不回退已保存的二代库存/月份")

	# 旧档迁移：上一版（只有余额，无 total/alloc，且已花掉继承点）
	var legacy = Kingdom.new()
	legacy.act("new_game", {"enable_content_preview": true})
	var ls: Dictionary = legacy.snapshot()
	ls.carry_points = 0
	ls.erase("carry_total")
	ls.erase("carry_alloc")
	ls.skills.unlocked.farm = ["farm_tools", "farm_irrigation"]
	ls.skills.unlocked.housing = []
	ls.skills.unlocked.forge = []
	var migrated = Kingdom.new()
	check(migrated.import_snapshot(ls), "旧版余额 0+已花 1 点可迁移导入")
	check(int(migrated.snapshot().carry_total) == 1 and int(migrated.snapshot().carry_points) == 0 and int(migrated.snapshot().carry_alloc.farm) == 1, "旧档按已用节点重建总额/分配，不重领")
	check(store.save_game(migrated, save_path).ok, "迁移后可保存")
	var legacy2 = Kingdom.new()
	legacy2.act("new_game", {"enable_content_preview": true})
	var ls2: Dictionary = legacy2.snapshot()
	ls2.erase("carry_total")
	ls2.erase("carry_alloc")
	ls2.erase("carry_points")
	var migrated2 = Kingdom.new()
	check(migrated2.import_snapshot(ls2), "更早旧档（无继承字段）可迁移")
	check(int(migrated2.snapshot().carry_total) == 0 and int(migrated2.snapshot().carry_points) == 0, "无继承字段旧档不凭空加点")

	_cleanup([gen_path, save_path])
	print("T2-21 CARRY POINTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
