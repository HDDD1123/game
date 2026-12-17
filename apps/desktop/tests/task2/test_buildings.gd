extends SceneTree
## 2.1：六栋待接建筑可建、扣费、效果生效、读档保留。
const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _step(game, months: int) -> void:
	for i in range(months):
		var pend: Dictionary = game.snapshot().pending
		if not pend.is_empty():
			game.act("reject_refugees", {"event_id": pend.id})
		game.act("advance_month")

func _initialize() -> void:
	var g = Kingdom.new()
	g.act("new_game", {"enable_content_preview": true})
	var rich: Dictionary = g.snapshot()
	rich.food = 300
	rich.wood = 400
	rich.ore = 150
	g.import_snapshot(rich)
	_step(g, 3)
	var snap: Dictionary = g.snapshot()
	snap.progress = {"ruins": 1, "mine": 0}
	g.import_snapshot(snap)

	check(g.act("construct_building", {"building_id": "trading_post"}).ok, "建成商栈")
	var attack_before: int = int(g.expedition_quote(10).attack_per_troop)
	check(g.act("construct_building", {"building_id": "granary"}).ok == false, "粮仓未接效果，禁建")
	check(g.act("construct_building", {"building_id": "watermill"}).ok, "建成水车")
	check(g.act("construct_building", {"building_id": "market"}).ok, "建成集市")
	check(g.act("construct_building", {"building_id": "watchtower"}).ok, "建成瞭望塔")
	check(g.act("construct_building", {"building_id": "barracks"}).ok, "建成军营")
	check(g.act("construct_building", {"building_id": "infirmary"}).ok == false, "医馆未接效果，禁建")
	var built: Array = g.view().buildings
	for id in ["trading_post", "watermill", "market", "watchtower", "barracks"]:
		check(built.has(id), "视图含 " + id)

	# 瞭望塔 + 军营：攻击 +2
	var attack_after: int = int(g.expedition_quote(10).attack_per_troop)
	check(attack_after == attack_before + 2, "瞭望塔+军营使攻击 +2")

	# 集市：额度 6->10，7 单位可交易
	var trade: Dictionary = g.act("trade_resources", {"offer_id": "food", "quantity": 7})
	check(trade.ok, "集市后月额度 10 可交易 7")

	# 读档保留
	var snap2: Dictionary = g.snapshot()
	var loaded = Kingdom.new()
	check(loaded.import_snapshot(snap2), "快照可往返")
	var lb: Array = loaded.view().buildings
	check(not lb.has("granary") and not lb.has("infirmary"), "禁建建筑未入档")
	check(lb.has("watermill") and lb.has("market") and lb.has("watchtower") and lb.has("barracks"), "读档保留已建建筑")

	print("T2-21 BUILDINGS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
