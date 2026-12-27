extends SceneTree
## A 组：公共数据契约校验（合法请求、缺字段、未知/重复士兵、跨队重复、非法职业、非法阵型、负资源、超限、版本）。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const Presets = preload("res://core/integration/presets.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _soldier_map(rows: Array) -> Dictionary:
	var out: Dictionary = {}
	for s in rows:
		out[str(s.soldier_id)] = s
	return out

func _initialize() -> void:
	var request: Dictionary = Data.read_json("data/fixtures/expedition_request_sample.json").get("request", {})
	var roster: Dictionary = _soldier_map(Data.read_json("data/fixtures/soldiers_sample.json").get("soldiers", []))
	var professions: Array = Data.profession_ids()

	# ---- 样例数据全部通过合法校验 ----
	var v := Contracts.validate_expedition_request(request)
	check(v.ok, "A01 合法远征请求：" + Contracts.summary(v))
	var rv := Contracts.validate_request_against_roster(request, roster, professions)
	check(rv.ok, "A01 花名册交叉校验：" + Contracts.summary(rv))
	for s in roster.values():
		check(Contracts.validate_soldier(s).ok, "士兵样例合法 " + str(s.soldier_id))
	for t in Data.talent_defs().values():
		check(Contracts.validate_talent(t).ok, "人才样例合法 " + str(t.talent_id))
	for item in Data.items().values():
		check(Contracts.validate_item(item).ok, "物品样例合法 " + str(item.item_id))
	var br: Dictionary = Data.read_json("data/fixtures/battle_request_sample.json").get("request", {})
	check(Contracts.validate_battle_request(br).ok, "战斗请求样例合法：" + Contracts.summary(Contracts.validate_battle_request(br)))
	var bres: Dictionary = Data.read_json("data/fixtures/battle_result_sample.json").get("result", {})
	check(Contracts.validate_battle_result(bres).ok, "战斗结果样例合法：" + Contracts.summary(Contracts.validate_battle_result(bres)))
	for reward in Data.read_json("data/fixtures/reward_sample.json").get("rewards", []):
		check(Contracts.validate_reward(reward).ok, "奖励样例合法")
	for item in Data.items().values():
		for effect in item.get("effects", []):
			check(Contracts.validate_modifier(effect).ok, "物品效果字段合法 " + str(effect.get("modifier_id", "")))

	# ---- A02 缺少必要字段 ----
	var bad: Dictionary = request.duplicate(true)
	bad.erase("party")
	check(not Contracts.validate_expedition_request(bad).ok, "A02 缺 party 被拒")
	bad = request.duplicate(true)
	bad.erase("random_seed")
	check(not Contracts.validate_expedition_request(bad).ok, "A02 缺 random_seed 被拒")

	# ---- A03 不存在的单位ID ----
	bad = request.duplicate(true)
	bad.party[0].soldier_ids[0] = "soldier_missing_9999"
	var r := Contracts.validate_request_against_roster(bad, roster, professions)
	check(not r.ok and Contracts.summary(r).contains("不存在的士兵ID"), "A03 未知士兵ID被拒")

	# ---- A04 重复士兵ID（同一小队内） ----
	bad = request.duplicate(true)
	bad.party[0].soldier_ids[1] = bad.party[0].soldier_ids[0]
	check(not Contracts.validate_squad(bad.party[0]).ok, "A04 同一小队重复 soldier_id 被拒")

	# ---- A05 同一士兵属于多个小队 ----
	bad = request.duplicate(true)
	bad.party[1].soldier_ids.append(bad.party[0].soldier_ids[0])
	bad.party[1].initial_count = int(bad.party[1].initial_count) + 1
	bad.party[1].alive_count = int(bad.party[1].alive_count) + 1
	r = Contracts.validate_request_against_roster(bad, roster, professions)
	check(not r.ok and Contracts.summary(r).contains("多个小队"), "A05 跨小队重复士兵被拒")

	# ---- A06 非法职业 ----
	bad = request.duplicate(true)
	bad.party[0].profession_id = "unit_lich"
	r = Contracts.validate_request_against_roster(bad, roster, professions)
	check(not r.ok and Contracts.summary(r).contains("非法职业"), "A06 非法职业被拒")

	# ---- A07 非法阵型 ----
	bad = request.duplicate(true)
	bad.party[0].formation_position = 99
	check(not Contracts.validate_squad(bad.party[0]).ok, "A07 阵型位置越界被拒")
	bad = request.duplicate(true)
	bad.party[1].formation_position = bad.party[0].formation_position
	r = Contracts.validate_request_against_roster(bad, roster, professions)
	check(not r.ok and Contracts.summary(r).contains("阵型位置重复"), "A07 阵型位置重复被拒")

	# ---- A08 负数资源 ----
	bad = request.duplicate(true)
	bad.supplies = {"food": -1}
	check(not Contracts.validate_expedition_request(bad).ok, "A08 负资源被拒")

	# ---- A09 超出队伍人数上限 ----
	bad = request.duplicate(true)
	while bad.party.size() <= Contracts.MAX_SQUADS_PER_REQUEST:
		var extra: Dictionary = bad.party[0].duplicate(true)
		bad.party.append(extra)
	var v2 := Contracts.validate_expedition_request(bad)
	check(not v2.ok and Contracts.summary(v2).contains("上限"), "A09 超过小队上限被拒")

	# ---- A10 不兼容的数据版本 ----
	bad = request.duplicate(true)
	bad.schema_version = 999
	v2 = Contracts.validate_expedition_request(bad)
	check(not v2.ok and Contracts.summary(v2).contains("schema_version"), "A10 版本不兼容被拒")

	# ---- 其他不变量 ----
	var sq: Dictionary = request.party[0].duplicate(true)
	sq.alive_count = 1
	sq.dead_count = 1
	sq.initial_count = 6
	check(not Contracts.validate_squad(sq).ok, "小队不变量：initial = alive + dead")
	var sq2: Dictionary = request.party[0].duplicate(true)
	sq2.injured_count = 99
	check(not Contracts.validate_squad(sq2).ok, "小队不变量：负伤不超过存活")
	var dead_soldier: Dictionary = roster[roster.keys()[0]].duplicate(true)
	dead_soldier.is_alive = false
	dead_soldier.health_status = "healthy"
	check(not Contracts.validate_soldier(dead_soldier).ok, "士兵不变量：is_alive 与 health_status 一致")
	var overlap: Dictionary = bres.duplicate(true)
	overlap.injured_soldier_ids.append(overlap.dead_soldier_ids[0])
	check(not Contracts.validate_battle_result(overlap).ok, "战斗结果：士兵不能同时在 dead 与 injured")
	check(Contracts.SCHEMA_VERSION == 1, "契约版本号 = 1")

	# ---- C06/C07 儿童与老人不得参战（人口预设） ----
	var pop_state: Dictionary = Presets.build_state(Data.preset("preset_population"))
	var child_id := ""
	var elder_id := ""
	for sid in pop_state.soldiers:
		if str(pop_state.soldiers[sid].age_stage) == "child" and child_id.is_empty():
			child_id = str(sid)
		if str(pop_state.soldiers[sid].age_stage) == "elder" and elder_id.is_empty():
			elder_id = str(sid)
	check(not child_id.is_empty() and not elder_id.is_empty(), "人口预设含儿童与老人")
	for bad_id in [child_id, elder_id]:
		var probe: Dictionary = request.duplicate(true)
		probe.party = [{"squad_id": "squad_probe", "profession_id": str(pop_state.soldiers[bad_id].profession_id),
			"soldier_ids": [bad_id], "initial_count": 1, "alive_count": 1, "injured_count": 0, "dead_count": 0,
			"formation_position": 0, "base_stats": {}, "modifiers": [], "skill_ids": [], "equipment_ids": []}]
		var r2 := Contracts.validate_request_against_roster(probe, pop_state.soldiers, professions)
		check(not r2.ok and Contracts.summary(r2).contains("不得参战"), "未成年人/老年人不得参战被拒 " + bad_id)
	# 同一个预设用 build_default_request 只带走成年人
	var ExpeditionService = load("res://core/integration/expedition_service.gd")
	var adult_req: Dictionary = ExpeditionService.build_default_request(pop_state, {})
	var party_ids: Array = []
	for squad in adult_req.party:
		for sid in squad.soldier_ids:
			party_ids.append(sid)
	check(party_ids.size() == 6 and not party_ids.has(child_id) and not party_ids.has(elder_id), "默认编队不含儿童和老人")

	print("DUNGEON CONTRACTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
