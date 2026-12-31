extends SceneTree
## DSH4 威胁/入侵预留入口测试：地点映射、清剿/击败首领记录、入侵请求、入侵结果结算。
## 说明：真实威胁时钟/预警由 DSH2/DSH6 负责；这里只验证 DSH4 提供的入口与数据结构。
const Presets = preload("res://core/integration/presets.gd")
const Contracts = preload("res://core/contracts/contracts.gd")
const Exploration = preload("res://core/dungeon/exploration_service.gd")
const Catalog = preload("res://core/dungeon/dungeon_catalog.gd")
const Resolver = preload("res://tests/dsh4_scripted_resolver.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")

var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	check(Exploration.threat_site_for("dungeon_forest_ruins") == "ruins", "林间废墟 → ruins")
	check(Exploration.threat_site_for("dungeon_abandoned_mine") == "mine", "荒废矿井 → mine")
	check(Exploration.threat_site_for("dungeon_necropolis") == "necropolis", "亡灵墓园 → necropolis")
	check(Exploration.threat_site_for("dungeon_unknown") == "", "未知副本无地点映射")

	# 精英胜利与首领胜利后 threat_changes 留痕（只作记录，不推进真实威胁时钟）
	for dungeon_id in Catalog.all_ids():
		var s: Dictionary = Presets.normal_starter()
		var rq := ExpeditionService.build_default_request(s, {"dungeon_id": dungeon_id, "supplies": {"food": 40},
			"expedition_id": "exp_threat_" + str(dungeon_id).trim_prefix("dungeon_")})
		check(bool(Exploration.start(s, rq).get("ok", false)), "%s 开始" % dungeon_id)
		var r := Resolver.new()
		# 推进到第 3 关精英胜利
		var guard := 0
		while guard < 30 and str(s.expedition.run_status) == "in_progress" and int(s.expedition.current_stage) < 4:
			guard += 1
			Exploration.advance(s, {}, r)
			if str(s.expedition.run_status) == "awaiting_choice":
				break
		check(str(s.expedition.get("threat_changes", {}).get("last_kind", "")) == "pushed", "%s 精英胜利记录 pushed" % dungeon_id)
		check(str(s.expedition.get("threat_changes", {}).get("last_site_id", "")) == Exploration.threat_site_for(dungeon_id), "%s threat_changes 地点正确" % dungeon_id)

	# 入侵请求
	for pair in [["ruins", "dungeon_forest_ruins"], ["mine", "dungeon_abandoned_mine"], ["necropolis", "dungeon_necropolis"]]:
		var site: String = pair[0]
		var s2: Dictionary = Presets.normal_starter()
		for level in [1, 2, 3]:
			var req: Dictionary = Exploration.build_invasion_request(s2, site, level)
			check(bool(req.get("ok", false)) and str(req.get("request_kind", "")) == "invasion", "%s 威胁等级 %d 入侵请求" % [site, level])
			check(str(req.get("dungeon_id", "")) == pair[1] and int(req.get("threat_level", 0)) == level, "%s 入侵请求副本/等级" % site)
			check((req.get("enemy_units", []) as Array).size() >= 1, "%s 入侵请求带敌人" % site)
		var req4: Dictionary = Exploration.build_invasion_request(s2, site, 9)
		check(int(req4.get("threat_level", 0)) == 3, "%s 威胁等级夹取到 3" % site)
	var bad_req: Dictionary = Exploration.build_invasion_request(Presets.normal_starter(), "no_site", 1)
	check(not bool(bad_req.get("ok", false)), "未知威胁地点被拒")

	# 入侵结算（预留）
	var win_res: Dictionary = Exploration.invasion_settlement("ruins", {"result": "win"})
	check(bool(win_res.get("ok", false)) and int(win_res.get("threat_delta", 0)) == -1, "击退入侵威胁 -1")
	var lose_res: Dictionary = Exploration.invasion_settlement("ruins", {"result": "lose"})
	check(bool(lose_res.get("ok", false)) and int(lose_res.get("threat_delta", 0)) == 1, "入侵失败威胁 +1")

	# 无限模式撤退也允许（结束时）
	var s_inf: Dictionary = Presets.normal_starter()
	var inf_req := ExpeditionService.build_default_request(s_inf, {"dungeon_id": "dungeon_forest_ruins", "mode": "infinite",
		"supplies": {"food": 20}, "expedition_id": "exp_inf_retreat"})
	check(bool(Exploration.start(s_inf, inf_req).get("ok", false)), "无限模式开始")
	check(bool(Exploration.retreat(s_inf).get("ok", false)) and str(s_inf.expedition.run_status) == "ended", "无限模式撤退 → ended")

	print("DSH4 THREAT HOOKS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
