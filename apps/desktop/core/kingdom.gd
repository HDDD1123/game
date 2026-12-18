extends RefCounted
## 无场景、无计时器、无文件读写的经营内核（任务005：接入农田缓冲与建筑技能）。
## UI 只调用 act / snapshot / view，不直接修改 _state。
const B = preload("res://core/balance.gd")
const FarmBuffer = preload("res://core/farm_buffer.gd")
const BuildingSkills = preload("res://core/building_skills.gd")
const ContentRules = preload("res://core/content/content_rules.gd")
const Journey = preload("res://core/journey.gd")
const Generations = preload("res://core/generations.gd")
const Events = preload("res://core/events.gd")
const Threats = preload("res://core/threats.gd")

var _state: Dictionary
var _farm = FarmBuffer.new()
var _skills = BuildingSkills.new()
var _rules = ContentRules.new()
var _journey = Journey.new()
var _generations = Generations.new()
var _events = Events.new()
var _threats = Threats.new()
var _catalog_events: Array = []
var _cleared_this_month := {}
var save_store = null
var save_path := ""
static var _id_seq := 0
const MONTH_MS := 150000
var _clock := {"month_elapsed_ms": 0, "growth_remainder": 0}
var _auto_running := false
var _blocked := {}

func _init() -> void:
	_reset()

func _reset() -> void:
	_state = B.INITIAL.duplicate(true)
	_state.merge({"housing_level": 1, "pending": {}, "last_refugee_month": -1, "expedition": {},
		"ended": false, "records": [], "battle_log": [], "journal": [],
		"deaths": {"starvation": 0, "battle": 0}, "progress": {"ruins": 0, "mine": 0},
		"content_mode": false, "buildings": [], "talents": {}, "assignments": {},
		"trade_used_this_month": 0, "content_skills": {},
		"content_points": {"trading_post": 3, "outpost_camp": 3},
		"receipts": [], "policies": {"trade": "standard", "recruitment": "standard"},
		"equipment_bonus": 0, "scout_warning": false,
		"cohorts": {"children": [], "adults": [240, 300, 360, 420, 480, 540, 600, 714], "elders": [800, 850]},
		"outpost_garrison": 0, "summary": "", "summary_done": false,
		"generation": 1, "legacy_receipt": "", "legacy_preview": {},
		"retire_pending": false, "carry_points": 0, "carry_total": 0, "carry_alloc": {"farm": 0, "housing": 0, "forge": 0},
		"events_active": [], "event_meta": {},
		"threats": {"ruins": {"months": 0, "cooldown": 0, "warning": false}, "mine": {"months": 0, "cooldown": 0, "warning": false}},
		"demon_level": 0})
	_farm = FarmBuffer.new()
	_cleared_this_month = {}
	_farm.begin_month(int(_state.months))
	_skills = BuildingSkills.new()
	_journey = Journey.new()
	_id_seq += 1
	_state["game_id"] = "g-%d-%d" % [int(Time.get_unix_time_from_system()), _id_seq]
	_state["event_seed"] = _id_seq
	_clock = {"month_elapsed_ms": 0, "growth_remainder": 0}
	_auto_running = false
	_blocked = {}
	_event_catalog()

func snapshot() -> Dictionary:
	var result: Dictionary = _state.duplicate(true)
	result["farm"] = _farm.snapshot()
	result["skills"] = _skills.snapshot()
	result["clock"] = {"version": 1, "month_elapsed_ms": int(_clock.month_elapsed_ms),
		"growth_remainder": int(_clock.growth_remainder)}
	result["journey"] = _journey.snapshot()
	return result

func date_label(months: int = -1) -> String:
	var m: int = int(_state.months) if months < 0 else months
	return "第%d年%d月" % [int(m / 12.0) + 1, m % 12 + 1]

func refugee_at(months: int) -> Dictionary:
	if B.EARLY_REFUGEES.has(months):
		return {"id": "refugee-m%d" % months, "month": months, "visitors": B.EARLY_REFUGEES[months]}
	if months >= B.RECURRING_REFUGEE_START and (months - B.RECURRING_REFUGEE_START) % B.RECURRING_REFUGEE_INTERVAL == 0:
		return {"id": "refugee-m%d" % months, "month": months, "visitors": B.RECURRING_REFUGEE_SIZE}
	return {}

func _home() -> int:
	return int(_state.population) - int(_state.expedition.get("troops", 0))

func is_drought() -> bool:
	var m: int = int(_state.months) % 12
	return m >= B.DROUGHT_FROM and m < B.DROUGHT_UNTIL

func _batch_food() -> int:
	if _home() == 0:
		return 0
	var base_food: int = B.FOOD_BASE + (int(_state.agriculture) - 1) * B.FOOD_PER_FARM_LEVEL
	return _skills.farm_yield(base_food, B.DROUGHT_FACTOR if is_drought() else 1.0)

func _farm_cost() -> int:
	return B.FARM_COST_BASE * int(_state.agriculture)

func _forge_cost() -> Dictionary:
	var level: int = int(_state.forge) + 1
	return {"wood": B.FORGE_WOOD_BASE * level, "ore": B.FORGE_ORE_BASE * level}

func _earned_points(tree_id: String) -> int:
	match tree_id:
		"farm": return int(_state.agriculture)
		"housing": return int(_state.housing_level)
		"forge": return int(_state.forge)
	return 0

func emergency_points() -> Dictionary:
	return {"farm": _earned_points("farm"), "housing": _earned_points("housing"), "forge": _earned_points("forge")}

func _skills_view() -> Dictionary:
	var catalog: Dictionary = _skills.catalog()
	var unlocked: Dictionary = _skills.snapshot().unlocked
	var remaining: int = int(_state.get("carry_points", 0))
	var result: Dictionary = {}
	for tree_id in catalog:
		var earned: int = _earned_points(tree_id)
		# 继承点分两部分：已划给本树的额度 carry_alloc[tree]，与尚未分配的余额 carry_points。
		var alloc: int = int((_state.get("carry_alloc", {}) as Dictionary).get(tree_id, 0))
		var check_points: int = earned + alloc + remaining
		var spent: int = unlocked[tree_id].size()
		var nodes: Array = []
		for node in catalog[tree_id].nodes:
			var problem: String = _skills.unlock_problem(tree_id, node.id, check_points)
			var is_unlocked: bool = node.id in unlocked[tree_id]
			nodes.append({"id": node.id, "name": node.name, "description": node.description,
				"requires": node.requires, "cost": node.cost, "unlocked": is_unlocked,
				"available": (not is_unlocked) and problem.is_empty(), "problem": problem})
		result[tree_id] = {"name": catalog[tree_id].name, "earned": earned, "carry": alloc, "carry_remaining": remaining,
			"spent": spent, "available": maxi(0, check_points - spent), "nodes": nodes}
	return result

func view() -> Dictionary:
	var next_month: int = int(_state.months) + 1
	while refugee_at(next_month).is_empty():
		next_month += 1
	return {"date": date_label(), "ended": _state.ended, "home_population": _home(),
		"food_demand": _state.population, "effective_demand": _cook_demand(int(_state.population)), "population_cohorts": _cohort_view(), "scout_warning": bool(_state.get("scout_warning", false)), "batch_food": _batch_food(),
		"wood_production": _skills.wood_production(_home(), B.WOOD_PER_PERSON),
		"drought": is_drought(), "next_refugees": refugee_at(next_month),
		"farm_cost": _farm_cost(), "forge_cost": _forge_cost(),
		"housing_cost": B.HOUSING_COST, "sites": B.SITES.duplicate(true),
		"mine_unlocked": _state.progress.ruins == 3 and _state.forge >= 1,
		"housing_capacity": _skills.housing_capacity(int(_state.housing)),
		"housing_level": int(_state.housing_level),
		"food_shortfall": maxi(0, int(_state.population) - int(_state.food)),
		"drought_reduction_percent": roundi((1.0 - B.DROUGHT_FACTOR) * 100) - int(_skills.modifiers().drought_percentage_points),
		"farm": _farm.view(), "skills": _skills_view(),
		"settlement": settlement_preview(), "refugees": refugee_preview(),
		"clock": _clock_view(),
		"features": {"content_mode": bool(_state.content_mode)},
		"buildings": _state.buildings.duplicate(),
		"talents": _talents_view(),
		"policies": _state.policies.duplicate(true),
		"events": {"pending": _state.pending.duplicate(), "active": _state.events_active.duplicate(true),
			"meta": _state.event_meta.duplicate(true), "done": _state.receipts.duplicate()},
		"threats": _state.threats.duplicate(true),
		"demon_level": int(_state.demon_level),
		"content_skills": _content_skills_view(),
		"history": _state.records.duplicate(),
		"trade": {"used": int(_state.trade_used_this_month),
			"limit": 6 + (4 if (_state.buildings as Array).has("market") else 0),
			"fee_percent": maxi(0, 20 - (8 if (_state.buildings as Array).has("market") else 0))},
		"journey": _journey.view(),
		"summary": _state.summary,
		"summary_done": bool(_state.summary_done),
		"outpost_garrison": int(_state.outpost_garrison),
		"legacy_preview": _state.legacy_preview.duplicate(),
		"preview": preview_inheritance(),
		"retire_pending": bool(_state.retire_pending),
		"carry_points": int(_state.carry_points),
		"carry_total": int(_state.carry_total),
		"carry_alloc": (_state.get("carry_alloc", {}) as Dictionary).duplicate(),
		"generation": int(_state.generation),
		"game_id": _state.game_id,
		"legacy_receipt": _state.legacy_receipt}

func _ration_projection(population: int, food: int) -> Dictionary:
	var shortfall := maxi(0, population - food)
	return {"demand": population, "stock": food, "food_after": maxi(0, food - population),
		"shortfall": shortfall, "starvation_losses": mini(population, ceili(shortfall / 2.0))}

func settlement_preview() -> Dictionary:
	# 只预测当前可确定的口粮结算，不把待收、未来产粮或远征战利品当作粮仓。
	var preview := _ration_projection(int(_state.population), int(_state.food))
	preview["after_harvest"] = _ration_projection(int(_state.population), int(_state.food) + int(_farm.view().ready_food))
	preview["wood_gain"] = _skills.wood_production(_home(), B.WOOD_PER_PERSON)
	preview["battle_pending"] = not _state.expedition.is_empty()
	preview["can_advance"] = not _state.ended and _state.pending.is_empty()
	return preview

func refugee_preview() -> Dictionary:
	if _state.pending.is_empty():
		return {}
	var visitors := int(_state.pending.visitors)
	var population := int(_state.population) + visitors
	var capacity: int = _skills.housing_capacity(int(_state.housing))
	var wood_before: int = _skills.wood_production(_home(), B.WOOD_PER_PERSON)
	var wood_after: int = _skills.wood_production(_home() + visitors, B.WOOD_PER_PERSON)
	return {"event_id": _state.pending.id, "visitors": visitors, "population_after": population,
		"capacity": capacity, "beds_missing": maxi(0, population - capacity),
		"can_accept": not _state.ended and population <= capacity,
		"wood_before": wood_before, "wood_after": wood_after, "wood_gain": wood_after - wood_before,
		"rations": _ration_projection(population, int(_state.food)),
		"after_harvest": _ration_projection(population, int(_state.food) + int(_farm.view().ready_food))}

func expedition_quote(troops: int) -> Dictionary:
	var attack: int = _skills.expedition_attack(2 + int(_state.forge)) + int(_state.get("equipment_bonus", 0))
	if _state.buildings.has("watchtower"):
		attack += 1
	if _state.buildings.has("barracks"):
		attack += 1
	return {"food": maxi(0, troops), "wood": _skills.expedition_wood_cost(maxi(0, troops)),
		"attack_per_troop": attack, "power": maxi(0, troops) * attack}

func _record(message: String) -> void:
	_state.records.append(date_label() + "｜" + message)
	if _state.records.size() > B.MAX_RECORDS:
		_state.records.pop_front()

func _battle_record(message: String) -> void:
	_state.battle_log.append(message)
	if _state.battle_log.size() > B.MAX_BATTLE_RECORDS:
		_state.battle_log.pop_front()
	_record(message)

func _achievement(id: String) -> void:
	for entry in _state.journal:
		if entry.id == id:
			return
	_state.journal.append({"id": id, "month": _state.months, "text": B.ACHIEVEMENTS[id]})

func _reply(ok: bool, message: String = "") -> Dictionary:
	return {"ok": ok, "message": message, "state": snapshot(), "view": view()}

func act(command: String, args: Dictionary = {}) -> Dictionary:
	if command == "restart":
		var keep_mode := bool(_state.get("content_mode", false))
		_reset()
		_state.content_mode = keep_mode
		return _reply(true, "新王国已经开始，手动存档未删除。")
	if _state.ended and not (command in ["preview_inheritance", "confirm_inheritance", "continue_after_summary"]):
		return _reply(false, "王国已无居民，可以读取存档或重新开始。")
	match command:
		"build_housing":
			if _state.wood < B.HOUSING_COST:
				return _reply(false, "木材不足。")
			_state.wood -= B.HOUSING_COST
			_state.housing += B.HOUSING_GAIN
			_state.housing_level += 1
			_record("扩建住房，容量增加%d，民居升至%d级。" % [B.HOUSING_GAIN, _state.housing_level])
			_achievement("housing")
		"improve_agriculture":
			if _state.wood < _farm_cost():
				return _reply(false, "木材不足。")
			_state.wood -= _farm_cost()
			_state.agriculture += 1
			_record("农田升至%d级，下一次改善需要%d木材。" % [_state.agriculture, _farm_cost()])
			_achievement("agriculture")
		"upgrade_forge":
			var cost: Dictionary = _forge_cost()
			if _state.forge >= B.FORGE_MAX_LEVEL or _state.wood < cost.wood or _state.ore < cost.ore:
				return _reply(false, "铁匠铺已满级或资源不足。")
			_state.wood -= cost.wood
			_state.ore -= cost.ore
			_state.forge += 1
			_record("铁匠铺升至%d级，强化以后出发的队伍。" % _state.forge)
			_achievement("forge")
		"accept_refugees", "reject_refugees":
			var pending: Dictionary = _state.pending
			if pending.is_empty() or args.get("event_id", "") != pending.id:
				return _reply(false, "这批流民已处理，或事件编号不匹配。")
			if command == "accept_refugees":
				if _state.population + pending.visitors > _skills.housing_capacity(int(_state.housing)):
					return _reply(false, "住房不足，可以先扩建住房。")
				_add_people(pending.visitors)
				_record("接纳%d名流民。" % pending.visitors)
			else:
				_record("婉拒%d名流民。" % pending.visitors)
			_state.pending = {}
			_journey.record("visitor_handled")
		"harvest_farm":
			var collected: Dictionary = _farm.collect()
			if int(collected.food) <= 0:
				return _reply(false, "农田里没有成熟的粮食。")
			_state.food += int(collected.food)
			_journey.record("harvested")
			_record("收割%d批，粮仓+%d。" % [collected.batches, collected.food])
		"assist_farm":
			var source = args.get("source", "click")
			if not source is String or not (source in ["click", "typing"]):
				return _reply(false, "无效加速来源。")
			var count = args.get("count", 1)
			if not _integer(count, 1, 1000000):
				return _reply(false, "无效加速次数。")
			var blocked: bool = _state.ended or not _state.pending.is_empty() or _home() <= 0
			var assisted: Dictionary = _farm.apply_activity(source, int(count), _batch_food(), blocked)
			if not assisted.ok:
				return _reply(false, assisted.message)
			if int(assisted.applied_points) == 0:
				return _reply(false, "本月加速额度已用完，或农田已满。")
			return _reply(true, "助耕：生长进度推进。")
		"unlock_skill":
			var tree = args.get("tree")
			var node = args.get("node")
			if not tree is String or not node is String:
				return _reply(false, "参数无效。")
			var earned: int = _earned_points(tree)
			var alloc: int = int((_state.get("carry_alloc", {}) as Dictionary).get(tree, 0))
			var carry: int = int(_state.get("carry_points", 0))
			var spent: int = (_skills.snapshot().unlocked.get(tree, []) as Array).size()
			var allowed: int = earned + alloc
			var allocated_now := false
			var problem: String = _skills.unlock_problem(tree, node, allowed)
			if not problem.is_empty() and allowed - spent <= 0 and carry > 0:
				# 本树自有/已分配点已用完：从尚未分配的继承点余额划 1 点到本树，并记入本树额度。
				if _skills.unlock_problem(tree, node, allowed + 1).is_empty():
					alloc += 1
					carry -= 1
					allowed += 1
					allocated_now = true
					problem = ""
			if not problem.is_empty():
				return _reply(false, problem)
			var unlocked: Dictionary = _skills.unlock(tree, node, allowed)
			if not unlocked.ok:
				return _reply(false, unlocked.message)
			if allocated_now:
				if not _state.get("carry_alloc") is Dictionary:
					_state["carry_alloc"] = {"farm": 0, "housing": 0, "forge": 0}
				_state.carry_alloc[tree] = alloc
				_state.carry_points = carry
			_record("研究完成：" + str(unlocked.message))
		"dispatch":
			var problem: String = dispatch_problem(args)
			if not problem.is_empty():
				return _reply(false, problem)
			var troops: int = int(args.troops)
			var quote: Dictionary = expedition_quote(troops)
			_state.food -= quote.food
			_state.wood -= quote.wood
			_state.expedition = {"site": args.site, "mode": args.mode, "troops": troops,
				"initial_troops": troops, "attack": quote.attack_per_troop, "room": 0,
				"goal": 1 if args.mode == "clear" else 3, "loot": {"food": 0, "wood": 0, "ore": 0}}
			_state.battle_log = []
			_battle_record("%d人出征%s，出征不推进月份。" % [troops, B.SITES[args.site].name])
		"advance_month":
			if not _blocked.is_empty():
				return _reply(false, "当前时间已暂停。")
			if not _state.pending.is_empty():
				return _reply(false, "先处理来访事件，时间暂不推进。")
			if _major_event_active():
				return _reply(false, "先处理重大事件，时间暂不推进。")
			if bool(_state.get("retire_pending", false)):
				return _reply(false, "正在隐退交接；取消隐退或确认交接后再推进。")
			if _auto_running:
				return _reply(false, "自动时间运行中，请先暂停再手动推进。")
			_advance_manual()
		"set_auto_running":
			var enabled = args.get("enabled", false)
			if not enabled is bool:
				return _reply(false, "enabled 必须是布尔值。")
			return set_auto_running(enabled)
		"tick":
			var elapsed = args.get("elapsed_ms", 0)
			if not _integer(elapsed, 0, 1000):
				return _reply(false, "tick 只接受 0—1000 毫秒。")
			var tick_result: Dictionary = tick(int(elapsed))
			return _reply(bool(tick_result.ok), str(tick_result.message))
		"set_time_blocked":
			var reason = args.get("reason", "")
			var blocked = args.get("blocked", false)
			if not reason is String or not blocked is bool:
				return _reply(false, "参数无效。")
			return set_time_blocked(reason, bool(blocked))
		"prepare_equipment":
			var ore_cost: int = _equipment_ore_cost()
			if int(_state.ore) < ore_cost:
				return _reply(false, "矿石不足。")
			_state.ore -= ore_cost
			_state.equipment_bonus = int(_state.get("equipment_bonus", 0)) + 1
			_record("准备装备，出征战力 +1。")
		"auto_clear":
			var auto_site = args.get("site", "")
			if not auto_site is String or not auto_site in ["ruins", "mine"]:
				return _reply(false, "目的地图无效。")
			if int(_state.progress.get(auto_site, 0)) != 3:
				return _reply(false, "将军只重复已通关区域。")
			if not _talent_active("general"):
				return _reply(false, "需要已委任的将军。")
			if not _state.expedition.is_empty():
				return _reply(false, "已有队伍在外。")
			var auto_troops: int = _general_troops()
			var auto_problem: String = dispatch_problem({"site": auto_site, "mode": "clear", "troops": auto_troops})
			if not auto_problem.is_empty():
				return _reply(false, auto_problem)
			var auto_quote: Dictionary = expedition_quote(auto_troops)
			_state.food -= auto_quote.food
			_state.wood -= auto_quote.wood
			_state.expedition = {"site": auto_site, "mode": "clear", "troops": auto_troops,
				"initial_troops": auto_troops, "attack": auto_quote.attack_per_troop, "room": 0,
				"goal": 3, "loot": {"food": 0, "wood": 0, "ore": 0}}
			_state.battle_log = []
			_record("将军自动清剿已通关区域：" + auto_site)
		"construct_building":
			return _content_action("construct_building", args)
		"trade_resources":
			return _content_action("trade_resources", args)
		"recruit_talent":
			return _content_action("recruit_talent", args)
		"assign_talent":
			return _content_action("assign_talent", args)
		"withdraw_talent":
			return _withdraw_talent(args)
		"unlock_content_skill":
			return _content_action("unlock_content_skill", args)
		"set_policy":
			return _content_action("set_policy", args)
		"new_game":
			var preview = args.get("enable_content_preview", false)
			if not preview is bool:
				return _reply(false, "enable_content_preview 必须是布尔值。")
			_reset()
			_state.content_mode = bool(preview)
			return _reply(true, "新王国已开始。" + ("内容预览已开启。" if preview else "基础模式。"))
		"assign_garrison":
			var count = args.get("count", 1)
			if not _integer(count, 1, 99):
				return _reply(false, "驻军人数必须是 1-99 的整数。")
			if not _state.buildings.has("outpost_camp"):
				return _reply(false, "尚未建成前哨营地。")
			if int(count) > _max_deployable():
				return _reply(false, "可派驻的成年人不足（儿童与老人不可驻军，且城内至少留 1 名居民）。")
			_state.outpost_garrison += int(count)
			_record("前哨驻军增至%d人。" % int(_state.outpost_garrison))
		"withdraw_garrison":
			if int(_state.outpost_garrison) <= 0:
				return _reply(false, "前哨没有驻军。")
			_state.outpost_garrison = 0
			_record("前哨驻军已撤回。")
		"cancel_retire":
			if not bool(_state.retire_pending):
				return _reply(false, "当前没有待确认的隐退。")
			_state.retire_pending = false
			_record("已取消隐退，继续经营本代。")
			return _reply(true, "已取消隐退，继续经营本代。")
		"preview_inheritance":
			var preview := preview_inheritance()
			return _reply(true, "遗产预览（只读）：粮%d、木%d、矿%d、研究点%d。" % [int(preview.food), int(preview.wood), int(preview.ore), int(preview.points)])
		"abdicate":
			if _state.ended:
				return _reply(false, "本代已经结束。")
			if not bool(_state.summary_done):
				return _reply(false, "先完成一条路线（粮贸或边境），才能隐退交接。")
			_state.retire_pending = true
			_record("隐退预览已生成；确认后交给下一代，取消可继续经营。")
			return _reply(true, "隐退预览已生成；确认后交给下一代。")
		"confirm_inheritance":
			if not (bool(_state.summary_done) or bool(_state.ended)):
				return _reply(false, "完成一条路线或本代结束后，才能确认交接。")
			if not str(_state.legacy_receipt).is_empty():
				return _reply(false, "本局已交接，收据：%s。" % _state.legacy_receipt)
			var parent_id := str(_state.game_id)
			var gen_data: Dictionary = _generations.load_all()
			if bool(gen_data.get("corrupt", false)):
				return _reply(false, "世代档损坏，不能当作空档重新发放；请先备份/修复世代档。")
			var existing: Dictionary = _generations.find_parent(parent_id)
			if not existing.is_empty():
				# 旧父档重复确认：优先回到已玩子局的当前存档，其次回到子局初始状态；都不重复发资源。
				var child_id := str(existing.get("child_id", ""))
				if save_store != null and not child_id.is_empty():
					var probe = get_script().new()
					probe._generations.path = _generations.path
					var loaded_result: Dictionary = save_store.load_game(probe, save_path)
					if bool(loaded_result.get("ok", false)) and str(probe.view().game_id) == child_id:
						if import_snapshot(probe.snapshot()):
							return _reply(true, "已回到对应子局（继续当前进度，收据 %s）。" % str(existing.get("receipt", "")))
				var child_initial: Dictionary = existing.get("child_initial", {})
				if not child_initial.is_empty() and import_snapshot(child_initial):
					return _reply(true, "已回到对应子局初始状态（收据 %s）。" % str(existing.get("receipt", "")))
				return _reply(false, "子局记录损坏，无法恢复。")
			# 确认时重新计算，不信任旧的预览缓存。
			var preview := preview_inheritance()
			var receipt := "rcpt-%s-%d" % [parent_id, int(_state.months)]
			var parent_snapshot := snapshot()
			_reset()
			_state.content_mode = true
			_state.food = int(B.INITIAL.food) + int(preview.food)
			_state.wood = int(B.INITIAL.wood) + int(preview.wood)
			_state.ore = int(B.INITIAL.ore) + int(preview.ore)
			_state.carry_total = int(preview.points)
			_state.carry_points = int(preview.points)
			_state.carry_alloc = {"farm": 0, "housing": 0, "forge": 0}
			_state.generation = int(preview.get("next_generation", 2))
			_state.legacy_receipt = receipt
			_state.retire_pending = false
			_state.game_id = "c-%s-%d" % [parent_id.trim_prefix("g-"), int(_state.generation)]
			_record("第二代开始，初始库存加继承增量：粮%d、木%d、矿%d、可分配研究点%d。" % [int(_state.food), int(_state.wood), int(_state.ore), int(_state.carry_points)])
			var child_initial := snapshot()
			var probe_child = get_script().new()
			if not probe_child.import_snapshot(child_initial):
				import_snapshot(parent_snapshot)
				return _reply(false, "子局状态校验失败，已回滚父局。")
			var written: Dictionary = _generations.record_child(parent_id, str(_state.game_id), receipt, child_initial)
			if not bool(written.ok):
				import_snapshot(parent_snapshot)
				return _reply(false, "世代档写入失败，已回滚父局。")
			return _reply(true, "已进入第二代（收据 %s）。" % receipt)
		"continue_after_summary":
			_state.summary = ""
			return _reply(true, "继续经营本代。")
		"resolve_event":
			var event_id := str(args.get("event_id", ""))
			var choice_id := str(args.get("choice_id", ""))
			var found := {}
			for active in _state.events_active:
				if str(active.get("id", "")) == event_id:
					found = active
					break
			if found.is_empty():
				return _reply(false, "该事件不在待决队列。")
			if event_id.begins_with("threat_"):
				return _resolve_threat(found, choice_id)
			_event_catalog()
			var event: Dictionary = _events.by_id(event_id)
			if not (event.get("choices", []) as Array).has(choice_id):
				return _reply(false, "无效选择。")
			_apply_event_choice(event_id, choice_id)
			_state.events_active.erase(found)
			return _reply(true, "事件已处理。")
		_:
			return _reply(false, "未知操作。")
	return _reply(true)

func dispatch_problem(args: Dictionary) -> String:
	if _state.ended or not _state.pending.is_empty():
		return "王国已结束或有待处理事件。"
	if not _state.expedition.is_empty():
		return "已有一支队伍在外。"
	var site = args.get("site")
	if not site is String or not B.SITES.has(site):
		return "目的地无效。"
	if site == "mine" and not (_state.progress.ruins == 3 and _state.forge >= 1):
		return "需通关废墟并建成铁匠铺，才能进入矿井。"
	if args.get("mode") not in ["explore", "clear"]:
		return "任务类型无效。"
	if args.mode == "clear" and _state.progress[site] < 1:
		return "先探索通过入口，才能清理。"
	if not _integer(args.get("troops"), 2, _max_deployable()):
		return "至少出征2名成年人（儿童与老人不可出征，已扣除驻军与外派），并留1名居民在城内。"
	var quote: Dictionary = expedition_quote(int(args.troops))
	if _state.food < quote.food or _state.wood < quote.wood:
		return "出征粮食或木材不足。"
	return ""

func _return_expedition(reason: String) -> void:
	var e: Dictionary = _state.expedition
	if e.troops > 0:
		for key in ["food", "wood", "ore"]:
			_state[key] += e.loot[key]
		_battle_record("%s：%d人返回，带回粮%d、木%d、矿%d。" % [reason, e.troops, e.loot.food, e.loot.wood, e.loot.ore])
	else:
		_battle_record("%s：无人归来，携带的战利品遗失。" % reason)
	_state.expedition = {}

func _settle_battle() -> void:
	if _state.expedition.is_empty():
		return
	var e: Dictionary = _state.expedition
	var room: Dictionary = B.SITES[e.site].rooms[e.room]
	var power: int = int(e.troops * e.attack)
	var win: bool = power >= room.threat
	var loss: int = int(floor(float(room.threat) / ((e.attack + 2) * 3))) if win else maxi(1, int(ceil((room.threat - power) / 4.0)))
	loss = mini(loss, int(e.troops))
	e.troops -= loss
	_remove_people(loss)
	_state.deaths.battle += loss
	_clamp_garrison()
	_battle_record("%s：战力%d / 威胁%d，%s，阵亡%d人。" % [room.name, power, room.threat, "胜利" if win else "战败", loss])
	if not win or e.troops == 0:
		_return_expedition("远征结束")
		return
	for key in ["food", "wood", "ore"]:
		e.loot[key] += room.loot[key]
	_cleared_this_month[e.site] = true
	e.room += 1
	_state.progress[e.site] = maxi(int(_state.progress[e.site]), int(e.room))
	_achievement("first-victory")
	if e.room == 3:
		_achievement(e.site + "-clear")
		if e.site == "ruins":
			_journey.record("ruins_cleared")
	if e.room == e.goal:
		_return_expedition("任务完成")

# ---------------- 时间与连续生产（任务2） ----------------
func _clock_view() -> Dictionary:
	var reasons: Array = []
	if not _auto_running:
		reasons.append("manual")
	if _state.ended:
		reasons.append("ended")
	if not _state.pending.is_empty():
		reasons.append("event")
	for reason in _blocked:
		reasons.append("external:" + str(reason))
	var elapsed: int = int(_clock.month_elapsed_ms)
	var duration: int = MONTH_MS
	return {"running": _auto_running, "blocked": not _blocked.is_empty(),
		"pause_reasons": reasons, "month_elapsed_ms": elapsed, "month_duration_ms": duration,
		"remaining_ms": maxi(0, duration - elapsed),
		"month_progress": clampf(float(elapsed) / float(duration), 0.0, 1.0),
		"can_step": (not _auto_running) and (not _state.ended) and _state.pending.is_empty() and _blocked.is_empty() and not _major_event_active() and not bool(_state.get("retire_pending", false))}

func set_auto_running(enabled: bool) -> Dictionary:
	_auto_running = enabled
	return _reply(true, "自动时间已开启。" if enabled else "自动时间已暂停。")

func set_time_blocked(reason: String, blocked: bool) -> Dictionary:
	if reason.is_empty():
		return _reply(false, "阻塞原因不能为空。")
	if blocked:
		_blocked[reason] = true
	else:
		_blocked.erase(reason)
	return _reply(true)

# ---------------- 内容接线（任务2 T2-01/02/03/04/05/07/08） ----------------
func _plan_context() -> Dictionary:
	var skills_view: Dictionary = _skills_view()
	var points: Dictionary = {}
	var unlocked: Dictionary = {}
	for tree_id in skills_view:
		points[tree_id] = int(skills_view[tree_id].available)
		var ids: Array = []
		for node in skills_view[tree_id].nodes:
			if bool(node.unlocked):
				ids.append(node.id)
		unlocked[tree_id] = ids
	for tree_id in ["trading_post", "outpost_camp"]:
		points[tree_id] = int(_state.content_points.get(tree_id, 0))
		unlocked[tree_id] = (_state.content_skills.get(tree_id, []) as Array).duplicate()
	return {"resources": {"food": int(_state.food), "wood": int(_state.wood), "ore": int(_state.ore)},
		"buildings": _state.buildings.duplicate() + ["farm"], "month": int(_state.months),
		"progress": _state.progress.duplicate(), "talents": _state.talents.duplicate(true),
		"assignments": _state.assignments.duplicate(true), "points": points,
		"unlocked_skills": unlocked, "pending": _state.pending.duplicate(),
		"trade_used_this_month": int(_state.trade_used_this_month)}

func _content_action(kind: String, args: Dictionary) -> Dictionary:
	var action: Dictionary = {"kind": kind}
	for key in ["building_id", "offer_id", "quantity", "candidate_id", "talent_id",
			"assignment_id", "tree_id", "node_id", "policy_id", "attitude", "overrides"]:
		if args.has(key):
			action[key] = args[key]
	if kind == "recruit_talent" and not action.has("candidate_id"):
		action["candidate_id"] = str(action.get("talent_id", ""))
	if kind == "set_policy" and not action.has("attitude"):
		action["attitude"] = "standard"
	var plan: Dictionary = _rules.plan(_plan_context(), action)
	if not bool(plan.get("ok", false)):
		return _reply(false, str(plan.get("problem", "计划无效。")))
	if kind == "trade_resources":
		# 交易去重键带月份：同月重复同一笔拒绝，跨月可再做。
		var facts: Array = []
		for fact in plan.get("facts", []):
			facts.append(str(fact) + "@" + str(int(_state.months)))
		plan["facts"] = facts
	return _commit_plan(plan, action)

func _commit_plan(plan: Dictionary, action: Dictionary) -> Dictionary:
	var facts: Array = plan.get("facts", [])
	for fact in facts:
		if _state.receipts.has(str(fact)):
			return _reply(false, "该操作已经处理过（%s）。" % str(fact))
	var costs: Dictionary = plan.get("costs", {})
	for key in costs:
		if key == "points":
			continue
		if int(_state.get(key, 0)) < int(costs[key]):
			return _reply(false, "资源不足，操作未执行。")
	var negative_applied: Dictionary = {}
	for effect in plan.get("effects", []):
		var effect_type := str(effect.get("type", ""))
		var effect_args: Dictionary = effect.get("args", {})
		match effect_type:
			"resource_delta":
				var resource := str(effect_args.get("resource", ""))
				if resource in ["food", "wood", "ore"]:
					var delta := int(effect_args.get("amount", 0))
					_state[resource] = maxi(0, int(_state[resource]) + delta)
					if delta < 0:
						negative_applied[resource] = int(negative_applied.get(resource, 0)) - delta
			"building_built":
				var building_id := str(effect_args.get("building_id", ""))
				if not _state.buildings.has(building_id):
					_state.buildings.append(building_id)
			"talent_assign":
				_state.assignments[str(effect_args.get("talent_id", ""))] = str(effect_args.get("assignment_id", ""))
			"skill_unlock":
				var tree_id := str(effect_args.get("tree_id", ""))
				var node_id := str(effect_args.get("node_id", ""))
				if not _state.content_skills.has(tree_id):
					_state.content_skills[tree_id] = []
				if not (_state.content_skills[tree_id] as Array).has(node_id):
					_state.content_skills[tree_id].append(node_id)
			"event_flag":
				_apply_flag(effect_args)
	# 成本里尚未以负增量体现的部分（建造/技能/招募的计划只列成本，不重复写效果）
	for key in costs:
		if key == "points":
			continue
		var extra := int(costs[key]) - int(negative_applied.get(key, 0))
		if extra > 0:
			_state[key] = maxi(0, int(_state[key]) - extra)
	for fact in facts:
		_state.receipts.append(str(fact))
	if str(action.get("kind", "")) == "trade_resources":
		_state.trade_used_this_month += int(action.get("quantity", 0))
	if str(action.get("kind", "")) == "construct_building":
		var built_id := str(action.get("building_id", ""))
		if built_id == "trading_post":
			_journey.record("trading_post_built")
		if built_id == "outpost_camp":
			_journey.record("outpost_built")
		_record("建成 %s。" % built_id)
	elif str(action.get("kind", "")) == "trade_resources":
		_journey.record("positive_trade")
		_journey.record("trade_year_" + str(int(_state.months) / 12))
		_record("交易 %s x%d。" % [str(action.get("offer_id", "")), int(action.get("quantity", 0))])
	return _reply(true, "已执行。")

func _apply_flag(effect_args: Dictionary) -> void:
	var flag := str(effect_args.get("flag", ""))
	if flag.begins_with("talent_recruited_"):
		var talent_id := flag.trim_prefix("talent_recruited_")
		if not _state.talents.has(talent_id):
			_state.talents[talent_id] = {"id": talent_id, "name": _talent_display(talent_id),
				"age": 30, "personality": "standard", "dead": false, "source": "招募",
				"ability": str(TALENT_ABILITY.get(talent_id, "")), "cooldown": 0}
	elif effect_args.has("policy"):
		_state.policies["trade"] = str(effect_args.get("policy", "standard"))

func _talent_display(talent_id: String) -> String:
	var names := {"steward": "农务官", "general": "将军", "cook": "厨师", "smith": "铁匠", "scholar": "学者", "scout": "斥候"}
	return str(names.get(talent_id, talent_id))


const TALENT_ABILITY := {"steward": "auto_harvest", "general": "repeat_cleared",
	"cook": "ration_reduce", "smith": "equipment_save", "scholar": "research", "scout": "reveal_threat"}



func _default_cohorts(total: int) -> Dictionary:
	var adults: Array = []
	for i in range(total):
		adults.append(300 + i * 12)
	return {"children": [], "adults": adults, "elders": []}

func _cohort_total() -> int:
	var c: Dictionary = _state.get("cohorts", {})
	return (c.get("children", []) as Array).size() + (c.get("adults", []) as Array).size() + (c.get("elders", []) as Array).size()

func _children_count() -> int:
	return (_state.get("cohorts", {}).get("children", []) as Array).size()

## 只有成年人可出征/驻军；儿童与老人不可参军。老人仍耗粮、可承担轻职。
func _available_soldiers() -> int:
	return (_state.get("cohorts", {}).get("adults", []) as Array).size()

func _field_troops() -> int:
	return int(_state.expedition.get("troops", 0))

## 城内可调动的成年队伍：成年人 - 外派 - 驻军。
func _home_troops() -> int:
	return maxi(0, _available_soldiers() - int(_state.get("outpost_garrison", 0)) - _field_troops())

## 还能再外派/驻军多少人：只能从成年人中抽调，且城内至少留 1 名居民（任何年龄段）。
func _max_deployable() -> int:
	var adults_home: int = _available_soldiers() - int(_state.get("outpost_garrison", 0)) - _field_troops()
	var residents_left: int = int(_state.population) - _field_troops() - int(_state.get("outpost_garrison", 0)) - 1
	return maxi(0, mini(adults_home, residents_left))

func _clamp_garrison() -> void:
	var max_garrison: int = maxi(0, mini(_available_soldiers() - _field_troops(), int(_state.population) - _field_troops() - 1))
	if int(_state.get("outpost_garrison", 0)) > max_garrison:
		_state.outpost_garrison = max_garrison

func _mark_ended() -> void:
	if int(_state.population) <= 0:
		_state.ended = true
		_state.pending = {}
		_state.expedition = {}
		_state.outpost_garrison = 0
		_state.retire_pending = false

func _cohort_view() -> Dictionary:
	var c: Dictionary = _state.get("cohorts", {})
	return {"children": (c.get("children", []) as Array).size(),
		"adults": (c.get("adults", []) as Array).size(),
		"elders": (c.get("elders", []) as Array).size()}

func _sync_population() -> void:
	_state.population = _cohort_total()

func _ensure_cohorts() -> void:
	var c = _state.get("cohorts")
	var valid := c is Dictionary and c.get("children") is Array and c.get("adults") is Array and c.get("elders") is Array
	if valid:
		for key in ["children", "adults", "elders"]:
			for age in c[key]:
				if not _integer(age, 0, 1200):
					valid = false
					break
		if valid and _cohort_total() != int(_state.population):
			valid = false
	if not valid:
		_state.cohorts = _default_cohorts(int(_state.population))
	else:
		var coerced := {"children": [], "adults": [], "elders": []}
		for key in ["children", "adults", "elders"]:
			for age in _state.cohorts[key]:
				coerced[key].append(int(age))
		_state.cohorts = coerced
	_sync_population()

func _add_people(count: int) -> void:
	if not _state.has("cohorts"):
		_state.cohorts = _default_cohorts(int(_state.population))
	for i in range(count):
		_state.cohorts.adults.append(300)
	_sync_population()

func _remove_people(count: int) -> void:
	var left: int = count
	for key in ["elders", "children", "adults"]:
		var queue: Array = _state.cohorts.get(key, [])
		while left > 0 and not queue.is_empty():
			queue.pop_back()
			left -= 1
		if left <= 0:
			break
	_sync_population()

func _age_step() -> void:
	if not _state.has("cohorts"):
		_state.cohorts = _default_cohorts(int(_state.population))
	var children: Array = _state.cohorts.children
	var adults: Array = _state.cohorts.adults
	var elders: Array = _state.cohorts.elders
	# 幼年 -> 成年
	for i in range(children.size() - 1, -1, -1):
		children[i] = int(children[i]) + 1
		if int(children[i]) >= 192:
			adults.append(int(children[i]))
			children.remove_at(i)
	# 成年 -> 老年
	for i in range(adults.size() - 1, -1, -1):
		adults[i] = int(adults[i]) + 1
		if int(adults[i]) >= 720:
			elders.append(int(adults[i]))
			adults.remove_at(i)
	# 老年自然死亡（80 岁）
	for i in range(elders.size() - 1, -1, -1):
		elders[i] = int(elders[i]) + 1
		if int(elders[i]) >= 960:
			elders.remove_at(i)
			_state.deaths["old_age"] = int(_state.deaths.get("old_age", 0)) + 1
	# 出生：每年一次，受住房与粮食制约
	if bool(_state.get("content_mode", false)) and int(_state.months) % 12 == 0 and adults.size() >= 4:
		var capacity: int = _skills.housing_capacity(int(_state.housing))
		if int(_state.population) < capacity and int(_state.food) > int(_state.population) * 2:
			children.append(0)
	_sync_population()
	_clamp_garrison()

func _talent_active(talent_id: String) -> bool:
	if not _state.talents.has(talent_id):
		return false
	if bool(_state.talents[talent_id].get("dead", false)):
		return false
	return not str(_state.assignments.get(talent_id, "")).is_empty()

func _talent_month() -> void:
	if _talent_active("steward"):
		var got: Dictionary = _farm.collect_one()
		if int(got.food) > 0:
			_state.food += int(got.food)
	if _talent_active("scholar"):
		var record: Dictionary = _state.talents.scholar
		var cooldown := int(record.get("cooldown", 0))
		if cooldown <= 0:
			for tree_id in ["trading_post", "outpost_camp"]:
				_state.content_points[tree_id] = mini(6, int(_state.content_points.get(tree_id, 0)) + 1)
			_state.talents.scholar["cooldown"] = 6
		else:
			_state.talents.scholar["cooldown"] = cooldown - 1
	_state.scout_warning = _talent_active("scout")
	if _talent_active("general") and _state.expedition.is_empty():
		for site in ["ruins", "mine"]:
			if int(_state.progress.get(site, 0)) == 3:
				var troops := _general_troops()
				if troops > 0 and dispatch_problem({"site": site, "mode": "clear", "troops": troops}).is_empty():
					var quote: Dictionary = expedition_quote(troops)
					_state.expedition = {"site": site, "mode": "clear", "troops": troops,
						"initial_troops": troops, "attack": quote.attack_per_troop, "room": 0,
						"goal": 3, "loot": {"food": 0, "wood": 0, "ore": 0}}
					_state.battle_log = []
					break

func _general_troops() -> int:
	var personality := str(_state.talents.general.get("personality", "standard"))
	var pool := maxi(0, int(_state.population) - 1)
	match personality:
		"cautious":
			return mini(2, pool)
		"bold":
			return mini(4, pool)
		_:
			return mini(3, pool)

func _cook_demand(base: int) -> int:
	if _talent_active("cook"):
		return maxi(1, int(floor(base * 0.9)))
	return base

func _equipment_ore_cost() -> int:
	var cost := 3
	if _talent_active("smith"):
		cost -= 1
	return maxi(1, cost)
func _withdraw_talent(args: Dictionary) -> Dictionary:
	var talent_id := str(args.get("talent_id", ""))
	if not _state.talents.has(talent_id):
		return _reply(false, "该人才不在册。")
	if not _state.assignments.has(talent_id):
		return _reply(false, "该人才当前没有岗位。")
	_state.assignments.erase(talent_id)
	_record("撤回岗位：%s。" % talent_id)
	return _reply(true, "已撤回。")

func _talents_view() -> Dictionary:
	var result: Dictionary = {}
	for talent_id in _state.talents:
		var record: Dictionary = _state.talents[talent_id]
		result[talent_id] = {"id": talent_id, "name": record.get("name", talent_id),
			"age": int(record.get("age", 0)), "personality": record.get("personality", "standard"),
			"assignment": str(_state.assignments.get(talent_id, "")),
			"dead": bool(record.get("dead", false)), "source": str(record.get("source", "")),
			"ability": str(record.get("ability", "")), "cooldown": int(record.get("cooldown", 0))}
	return result

func _content_skills_view() -> Dictionary:
	var result: Dictionary = {}
	for tree_id in _state.content_skills:
		result[tree_id] = (_state.content_skills[tree_id] as Array).duplicate()
	return result

func _valid_content(s: Dictionary) -> bool:
	if not s.get("content_mode") is bool or not s.get("buildings") is Array:
		return false
	for building_id in s.buildings:
		if not building_id is String:
			return false
	if not s.get("talents") is Dictionary or not s.get("assignments") is Dictionary:
		return false
	if not _integer(s.get("trade_used_this_month"), 0, 9999):
		return false
	if not s.get("content_skills") is Dictionary or not s.get("content_points") is Dictionary:
		return false
	if not s.get("receipts") is Array or (s.receipts as Array).size() > 512:
		return false
	for fact in (s.receipts as Array):
		if not fact is String:
			return false
	if not s.get("policies") is Dictionary:
		return false
	for key in ["trade", "recruitment"]:
		if not (s.policies.get(key) in ["open", "standard", "conservative"]):
			return false
	for tree_id in s.content_skills:
		if not s.content_skills[tree_id] is Array:
			return false
		for node_id in s.content_skills[tree_id]:
			if not node_id is String:
				return false
	return true

func _apply_growth(elapsed_ms: int) -> void:
	if elapsed_ms <= 0:
		return
	var home: int = _home()
	var fv: Dictionary = _farm.view()
	if home <= 0 or bool(fv.get("full", false)):
		_clock.growth_remainder = 0
		return
	var work: int = _skills.natural_growth_points(FarmBuffer.FULL_BATCH)
	if _state.buildings.has("watermill"):
		work = int(round(float(work) * 1.08))
	var total: int = elapsed_ms * work + int(_clock.growth_remainder)
	var points: int = total / MONTH_MS
	_clock.growth_remainder = total % MONTH_MS
	if points > 0:
		_farm.grow_naturally(points, _batch_food(), false)

func tick(elapsed_ms: int) -> Dictionary:
	if elapsed_ms < 0 or elapsed_ms > 1000:
		return {"ok": false, "changed": false, "months_advanced": 0, "message": "tick 只接受 0—1000 毫秒。"}
	if elapsed_ms == 0:
		return {"ok": true, "changed": false, "months_advanced": 0, "message": ""}
	if _state.ended or not _state.pending.is_empty() or not _auto_running or not _blocked.is_empty() or _major_event_active() or bool(_state.get("retire_pending", false)):
		return {"ok": true, "changed": false, "months_advanced": 0, "message": "时间未推进（暂停、阻塞或自动关闭）。"}
	var remaining: int = elapsed_ms
	var months: int = 0
	var guard: int = 0
	while remaining > 0 and guard < 16:
		guard += 1
		var need: int = MONTH_MS - int(_clock.month_elapsed_ms)
		var step: int = mini(remaining, need)
		_apply_growth(step)
		_clock.month_elapsed_ms += step
		remaining -= step
		if int(_clock.month_elapsed_ms) >= MONTH_MS:
			_settle_month()
			months += 1
			if _state.ended or not _state.pending.is_empty():
				break
	return {"ok": true, "changed": true, "months_advanced": months, "message": "推进 %d 毫秒。" % elapsed_ms}

func _advance_manual() -> void:
	var need: int = MONTH_MS - int(_clock.month_elapsed_ms)
	_apply_growth(need)
	_clock.month_elapsed_ms = MONTH_MS
	_settle_month()

func _settle_month() -> void:
	var settled_month: int = int(_state.months) % 12 + 1
	var year_index: int = int(_state.months) / 12
	var starvation_before: int = int(_state.deaths.get("starvation", 0))
	_journey.set_counter("year", year_index)
	_cleared_this_month = {}
	var home: int = _home()
	var batch_food: int = _batch_food()
	var demand: int = _cook_demand(int(_state.population))
	var wood_gain: int = _skills.wood_production(home, B.WOOD_PER_PERSON)

	var available: int = int(_state.food)
	var rations := _ration_projection(demand, available)
	var shortfall: int = rations.shortfall
	_state.food = rations.food_after
	_state.wood += wood_gain
	var fv: Dictionary = _farm.view()
	_record("结算：粮仓%d，待收%d批/%d，每批%d，需求%d，缺口%d；木材+%d。" % [int(_state.food), fv.ready_batches, fv.ready_food, batch_food, demand, shortfall, wood_gain])

	if shortfall > 0:
		var loss: int = rations.starvation_losses
		var away_loss: int = maxi(0, loss - _home())
		_remove_people(loss)
		_state.deaths.starvation += loss
		_clamp_garrison()
		if not _state.expedition.is_empty():
			_state.expedition.troops -= away_loss
		_record("饥饿造成%d人死亡，其中远征队%d人。%s" % [loss, away_loss, ("粮食还在农田，请先收获。" if int(fv.ready_food) > 0 else "")])
		if not _state.expedition.is_empty() and _state.expedition.troops == 0:
			_return_expedition("饥饿覆灭")

	var starvation_delta: int = int(_state.deaths.get("starvation", 0)) - starvation_before
	if settled_month >= 7 and settled_month <= 9 and starvation_delta > 0:
		_journey.add_counter("drought_deaths_" + str(year_index), starvation_delta)

	_state.months += 1
	_farm.begin_month(int(_state.months))
	_talent_month()
	_age_step()
	_state.trade_used_this_month = 0
	_clock.month_elapsed_ms = 0
	_clock.growth_remainder = 0
	if _state.population > 0:
		_settle_battle()
	if int(_state.population) <= 0:
		_mark_ended()
		_record("王国已无居民。本轮结束，宰相记下了这段历史。")
		return
	if _state.buildings.has("outpost_camp") and int(_state.outpost_garrison) >= 2 and _home_troops() >= 0:
		_state.ore += 3
		_journey.add_counter("ore_streak", 1)
		_record("前哨驻军%d人，产矿+3（连续%d月）。" % [int(_state.outpost_garrison), _journey.counter("ore_streak")])
	elif _journey.counter("ore_streak") > 0:
		_journey.set_counter("ore_streak", 0)
		_record("前哨缺员，连续产矿归零。")
	if _state.population == 0:
		_mark_ended()
		_record("王国已无居民。本轮结束，宰相记下了这段历史。")
		return
	if int(_state.months) % 12 == B.DROUGHT_UNTIL:
		_achievement("drought-survived")
		_record("这一年的旱季结束，农业恢复。")
	var event: Dictionary = refugee_at(int(_state.months))
	if not event.is_empty() and _state.last_refugee_month < _state.months:
		_state.pending = event
		_state.last_refugee_month = _state.months
		_record("%d名流民来访，请决定是否接纳。" % event.visitors)
	if settled_month == 9:
		if _journey.has("trade_year_" + str(year_index)) and _journey.counter("drought_deaths_" + str(year_index)) == 0 and int(_state.population) > 0:
			_journey.record("drought_survived_" + str(year_index))
			_record("旱季安全度过（当年有交易、无饥饿死亡）。")
	if int(_state.progress.ruins) >= 3:
		_journey.record("ruins_cleared")
	if not bool(_state.summary_done):
		var summary := _journey.route_summary(year_index)
		if not summary.is_empty():
			_state.summary = summary
			_state.summary_done = true
			_record("阶段小结：%s。" % summary)
	_events_step()

func _integer(value: Variant, low: int = 0, high: int = 100000000) -> bool:
	if not (value is int or value is float):
		return false
	return is_finite(float(value)) and value >= low and value <= high and float(value) == floor(float(value))

func _string_list(value: Variant, limit: int) -> bool:
	if not value is Array or value.size() > limit:
		return false
	for item in value:
		if not item is String or item.length() > 2000:
			return false
	return true

func _event_catalog() -> Array:
	if _catalog_events.is_empty():
		var file := FileAccess.open("res://data/content/catalog.json", FileAccess.READ)
		if file != null:
			var parsed = JSON.parse_string(file.get_as_text())
			if parsed is Dictionary:
				_catalog_events = parsed.get("events", [])
	_events.events = _catalog_events
	return _catalog_events

func _major_event_active() -> bool:
	for active in _state.get("events_active", []):
		if bool(active.get("major", false)):
			return true
	return false

func _apply_event_choice(event_id: String, choice_id: String) -> Dictionary:
	var event: Dictionary = _events.by_id(event_id)
	var choices: Array = event.get("choices", [])
	var index := choices.find(choice_id)
	var facts: Array = event.get("facts", [])
	if index >= 0 and index < facts.size():
		_journey.record(str(facts[index]))
	var meta: Dictionary = _state.event_meta.get(event_id, {"count": 0, "cooldown_until": 0})
	meta["count"] = int(meta.get("count", 0)) + 1
	meta["cooldown_until"] = int(_state.months) + int(event.get("cooldown_months", 0))
	meta["last_month"] = int(_state.months)
	_state.event_meta[event_id] = meta
	_state.receipts.append("event_resolved:%s:%s@%d" % [event_id, choice_id, int(_state.months)])
	_record("事件「%s」选择：%s。" % [str(event.get("name", event_id)), choice_id])
	return event

func _events_step() -> void:
	_event_catalog()
	var remaining: Array = []
	for active in _state.events_active:
		if int(active.get("deadline_month", 0)) <= int(_state.months):
			var event: Dictionary = _events.by_id(str(active.get("id", "")))
			_apply_event_choice(str(active.get("id", "")), str(event.get("default_choice", "")))
		else:
			remaining.append(active)
	_state.events_active = remaining
	var drawn: Dictionary = _events.draw(_state)
	if not drawn.is_empty():
		_state.events_active.append({"id": str(drawn.id), "month": int(_state.months),
			"deadline_month": int(_state.months) + maxi(1, int(drawn.get("deadline_months", 1))),
			"major": _events.is_major(drawn)})
		_record("新事件：%s（%s）。" % [str(drawn.get("name", drawn.id)), "重大" if _events.is_major(drawn) else "普通"])
	var step_result: Dictionary = _threats.step(_state, _cleared_this_month)
	for site in step_result.warning:
		_journey.record("threat_warning_" + str(site))
		_record("%s 预警：尽快清剿或准备防守。" % ("林间废墟" if site == "ruins" else "荒废矿井"))
	for site in step_result.attack:
		_state.events_active.append({"id": "threat_" + str(site), "site": str(site), "month": int(_state.months),
			"deadline_month": int(_state.months) + 1, "major": true})
		_record("%s 袭击！请立刻清剿、守城或支付物资。" % ("林间废墟" if site == "ruins" else "荒废矿井"))

func _resolve_threat(active: Dictionary, choice_id: String) -> Dictionary:
	var site := str(active.get("site", ""))
	if not ["clear", "defend", "pay", "emergency"].has(choice_id):
		return _reply(false, "无效威胁响应。")
	if choice_id == "clear":
		if _home_troops() < 2:
			return _reply(false, "清剿需要城内至少 2 名可调动队伍（已扣除驻军与外派）。")
		if int(_state.food) < 6 or int(_state.wood) < 4:
			return _reply(false, "清剿需要 6 粮 4 木。")
		_state.food -= 6
		_state.wood -= 4
		_state.demon_level = maxi(0, int(_state.demon_level) - 1)
	elif choice_id == "defend":
		if not _state.buildings.has("outpost_camp") or int(_state.outpost_garrison) < 2:
			return _reply(false, "守城需要前哨与至少 2 名驻军。")
		_state.demon_level = maxi(0, int(_state.demon_level) - 1)
	elif choice_id == "pay":
		if int(_state.food) < 9 or int(_state.wood) < 6:
			return _reply(false, "避损需要 9 粮 6 木。")
		_state.food -= 9
		_state.wood -= 6
	else:
		var loss := mini(4, int(_state.population))
		if loss > 0:
			_remove_people(loss)
			_state.deaths["battle"] = int(_state.deaths.get("battle", 0)) + loss
		_state.demon_level = mini(3, int(_state.demon_level) + 1)
		_clamp_garrison()
		_record("紧急避险：损失 %d 人。" % loss)
		if int(_state.population) <= 0:
			_mark_ended()
			_threats.reset_site(_state, site)
			_state.events_active.erase(active)
			_state.receipts.append("threat_resolved:%s:%s@%d" % [site, choice_id, int(_state.months)])
			return _reply(false, "王国已无居民：人口归零，本轮结束。")
	_threats.reset_site(_state, site)
	_state.events_active.erase(active)
	_state.receipts.append("threat_resolved:%s:%s@%d" % [site, choice_id, int(_state.months)])
	_record("威胁「%s」响应：%s。" % [site, choice_id])
	return _reply(true, "威胁已处理。")

func preview_inheritance() -> Dictionary:
	var food := mini(30, int(floor(int(_state.food) * 0.1)))
	var wood := mini(20, int(floor(int(_state.wood) * 0.1)))
	var ore := mini(8, int(floor(int(_state.ore) * 0.1)))
	var skills := _skills_view()
	var owned_left := 0
	for tree_id in ["farm", "housing", "forge"]:
		var tree_view: Dictionary = skills.get(tree_id, {})
		owned_left += maxi(0, int(tree_view.get("earned", 0)) + int(tree_view.get("carry", 0)) - int(tree_view.get("spent", 0)))
	var points := mini(2, owned_left + int(_state.get("carry_points", 0)))
	return {"food": food, "wood": wood, "ore": ore, "points": points, "next_generation": int(_state.generation) + 1}

func _valid_base(s: Dictionary, skills) -> bool:
	if not s is Dictionary:
		return false
	for key in B.INITIAL:
		if not _integer(s.get(key)):
			return false
	if not _integer(s.get("housing_level"), 1, 100000):
		return false
	if s.population > skills.housing_capacity(int(s.housing)) or s.agriculture < 1 or s.forge > B.FORGE_MAX_LEVEL:
		return false
	if not _integer(s.get("last_refugee_month"), -1, int(s.months)) or not s.get("ended") is bool:
		return false
	if not s.get("pending") is Dictionary or not s.get("expedition") is Dictionary:
		return false
	if not _string_list(s.get("records"), B.MAX_RECORDS) or not _string_list(s.get("battle_log"), B.MAX_BATTLE_RECORDS):
		return false
	if not s.get("deaths") is Dictionary or not s.get("progress") is Dictionary:
		return false
	for key in ["starvation", "battle"]:
		if not _integer(s.deaths.get(key)):
			return false
	for key in ["ruins", "mine"]:
		if not _integer(s.progress.get(key), 0, 3):
			return false
	if s.ended != (s.population == 0) or (s.ended and (not s.pending.is_empty() or not s.expedition.is_empty())):
		return false
	if not s.pending.is_empty():
		var expected: Dictionary = refugee_at(int(s.months))
		if expected.is_empty() or s.pending.size() != 3 or s.last_refugee_month != s.months:
			return false
		if s.pending.get("id") != expected.id or not _integer(s.pending.get("month")) or not _integer(s.pending.get("visitors")):
			return false
		if s.pending.month != expected.month or s.pending.visitors != expected.visitors:
			return false
	if s.last_refugee_month >= 0 and refugee_at(int(s.last_refugee_month)).is_empty():
		return false
	if not s.get("journal") is Array or s.journal.size() > B.ACHIEVEMENTS.size():
		return false
	var ids: Array = []
	for entry in s.journal:
		if not entry is Dictionary or not entry.get("id") is String:
			return false
		if not B.ACHIEVEMENTS.has(entry.id) or entry.id in ids or not _integer(entry.get("month"), 0, int(s.months)):
			return false
		if entry.get("text") != B.ACHIEVEMENTS[entry.id]:
			return false
		ids.append(entry.id)
	if not s.expedition.is_empty():
		var e: Dictionary = s.expedition
		if not e.get("site") is String or not B.SITES.has(e.site) or e.get("mode") not in ["clear", "explore"]:
			return false
		if e.get("goal") != (1 if e.mode == "clear" else 3) or not _integer(e.get("room"), 0, int(e.goal) - 1):
			return false
		if not _integer(e.get("troops"), 1, int(s.population)) or not _integer(e.get("initial_troops"), int(e.troops)):
			return false
		if not _integer(e.get("attack"), 2, 2 + B.FORGE_MAX_LEVEL + 2):
			return false
		if not e.get("loot") is Dictionary:
			return false
		for key in ["food", "wood", "ore"]:
			if not _integer(e.loot.get(key)):
				return false
	if not _integer(s.get("outpost_garrison"), 0, 999) or not s.get("legacy_preview") is Dictionary:
		return false
	if not _integer(s.get("generation"), 1, 999) or not s.get("legacy_receipt") is String:
		return false
	if not s.get("game_id") is String or str(s.get("game_id")).is_empty():
		return false
	if not s.get("events_active") is Array or not s.get("event_meta") is Dictionary:
		return false
	if not s.get("threats") is Dictionary or not _integer(s.get("demon_level"), 0, 3):
		return false
	if not _integer(s.get("event_seed"), 0, 100000000):
		return false
	if not s.get("retire_pending") is bool:
		return false
	if not _integer(s.get("carry_total"), 0, 2) or not _integer(s.get("carry_points"), 0, 2):
		return false
	var carry_alloc = s.get("carry_alloc")
	if not carry_alloc is Dictionary:
		return false
	var carry_alloc_sum := 0
	for tree_key in ["farm", "housing", "forge"]:
		if not _integer(carry_alloc.get(tree_key), 0, 2):
			return false
		carry_alloc_sum += int(carry_alloc[tree_key])
	if carry_alloc_sum + int(s.get("carry_points")) != int(s.get("carry_total")):
		return false
	if not _valid_content(s):
		return false
	return true

func _migrate_state(s: Dictionary) -> void:
	if not s.has("content_mode"): s["content_mode"] = false
	if not s.has("buildings"): s["buildings"] = []
	if not s.has("talents"): s["talents"] = {}
	if not s.has("assignments"): s["assignments"] = {}
	if not s.has("trade_used_this_month"): s["trade_used_this_month"] = 0
	if not s.has("content_skills"): s["content_skills"] = {}
	if not s.has("content_points"): s["content_points"] = {"trading_post": 3, "outpost_camp": 3}
	if not s.has("receipts"): s["receipts"] = []
	if not s.has("policies"): s["policies"] = {"trade": "standard", "recruitment": "standard"}
	if not s.has("equipment_bonus"): s["equipment_bonus"] = 0
	if not s.has("scout_warning"): s["scout_warning"] = false
	if not s.has("outpost_garrison"): s["outpost_garrison"] = 0
	if not s.has("summary"): s["summary"] = ""
	if not s.has("summary_done"): s["summary_done"] = false
	if not s.has("generation"): s["generation"] = 1
	if not s.has("legacy_receipt"): s["legacy_receipt"] = ""
	if not s.has("legacy_preview"): s["legacy_preview"] = {}
	if not s.has("retire_pending"): s["retire_pending"] = false
	if not s.has("carry_points"): s["carry_points"] = 0
	if not s.has("carry_total"): s["carry_total"] = int(s["carry_points"])
	if not s.get("carry_alloc") is Dictionary: s["carry_alloc"] = {"farm": 0, "housing": 0, "forge": 0}
	if not s.has("events_active"): s["events_active"] = []
	if not s.has("event_meta"): s["event_meta"] = {}
	if not s.has("threats"): s["threats"] = {"ruins": {"months": 0, "cooldown": 0, "warning": false}, "mine": {"months": 0, "cooldown": 0, "warning": false}}
	if not s.has("demon_level"): s["demon_level"] = 0
	if not s.has("event_seed"):
		s["event_seed"] = 0
	if not s.has("game_id") or not s.get("game_id") is String or str(s.get("game_id")).is_empty():
		_id_seq += 1
		s["game_id"] = "g-migrated-%d" % _id_seq

func _normalize(value: Variant) -> Variant:
	if value is Dictionary:
		var result: Dictionary = {}
		for key in value:
			result[key] = _normalize(value[key])
		return result
	if value is Array:
		var result: Array = []
		for item in value:
			result.append(_normalize(item))
		return result
	if value is float:
		return int(value)
	return value

## 继承点三件套迁移：继承总额、每树已分配额度、可用余额。
## 旧档（无 carry_total/carry_alloc）按已解锁节点与自有额度重建每树已用，不重领、不凭空加点。
func _carry_info_for(value: Dictionary, earned: Dictionary) -> Dictionary:
	var raw_total = value.get("carry_total")
	var raw_remaining = value.get("carry_points")
	var raw_alloc = value.get("carry_alloc")
	var remaining_int: int = int(raw_remaining) if (raw_remaining is int or raw_remaining is float) else 0
	if (raw_total is int or raw_total is float) and raw_alloc is Dictionary:
		var alloc: Dictionary = {}
		for tree_key in ["farm", "housing", "forge"]:
			var item = raw_alloc.get(tree_key, 0)
			alloc[tree_key] = int(item) if (item is int or item is float) else -1
		return {"total": int(raw_total), "remaining": remaining_int, "alloc": alloc}
	var unlocked: Dictionary = (value.get("skills", {}) as Dictionary).get("unlocked", {})
	var rebuilt := {"farm": 0, "housing": 0, "forge": 0}
	var used := 0
	for tree_key in ["farm", "housing", "forge"]:
		var nodes = unlocked.get(tree_key, [])
		var spent_now: int = (nodes as Array).size() if nodes is Array else 0
		var tree_used: int = maxi(0, spent_now - int(earned.get(tree_key, 0)))
		rebuilt[tree_key] = tree_used
		used += tree_used
	var total: int = mini(2, remaining_int + used)
	return {"total": total, "remaining": maxi(0, total - used), "alloc": rebuilt}

func import_snapshot(value: Variant) -> bool:
	if not value is Dictionary:
		return false
	# 先校验类型再转换；损坏的 JSON 字段必须正常拒绝，不能触发脚本错误。
	for key in ["agriculture", "housing_level", "forge", "months"]:
		if not _integer(value.get(key)):
			return false
	var farm_snapshot = value.get("farm")
	var skills_snapshot = value.get("skills")
	if not farm_snapshot is Dictionary or not skills_snapshot is Dictionary:
		return false
	var earned: Dictionary = {"farm": int(value.get("agriculture", 0)),
		"housing": int(value.get("housing_level", 0)), "forge": int(value.get("forge", 0))}
	var temp_skills = BuildingSkills.new()
	var carry_info: Dictionary = _carry_info_for(value, earned)
	if not temp_skills.restore(skills_snapshot, earned, int(carry_info.total), carry_info.alloc):
		return false
	var temp_farm = FarmBuffer.new()
	if not temp_farm.restore(farm_snapshot) or farm_snapshot.month != value.months:
		return false
	var clock_value = value.get("clock")
	if not clock_value is Dictionary or not _valid_clock(clock_value):
		return false
	var base: Dictionary = value.duplicate(true)
	base.erase("farm")
	base.erase("skills")
	base.erase("clock")
	base.erase("journey")
	base["carry_total"] = int(carry_info.total)
	base["carry_points"] = int(carry_info.remaining)
	base["carry_alloc"] = (carry_info.alloc as Dictionary).duplicate()
	_migrate_state(base)
	if not _valid_base(base, temp_skills):
		return false
	# 已花掉的继承点必须落在该树已分配额度内（不重复扣减、不凭空加点）。
	var unlocked_now: Dictionary = temp_skills.snapshot().unlocked
	for tree_key in ["farm", "housing", "forge"]:
		var spent_now: int = (unlocked_now.get(tree_key, []) as Array).size()
		if maxi(0, spent_now - int(earned.get(tree_key, 0))) > int(carry_info.alloc.get(tree_key, 0)):
			return false
	_state = _normalize(base)
	var journey_value = value.get("journey")
	if journey_value is Dictionary:
		if not _journey.restore(journey_value):
			return false
	else:
		_journey = Journey.new()
	_ensure_cohorts()
	_skills = temp_skills
	_farm = temp_farm
	_clock = {"month_elapsed_ms": int(clock_value.month_elapsed_ms), "growth_remainder": int(clock_value.growth_remainder)}
	_auto_running = false
	_blocked = {}
	_event_catalog()
	return true

func _valid_clock(value: Dictionary) -> bool:
	if int(value.get("version", 0)) != 1:
		return false
	return _integer(value.get("month_elapsed_ms"), 0, MONTH_MS - 1) and _integer(value.get("growth_remainder"), 0, MONTH_MS - 1)

func import_v4(old: Variant) -> bool:
	if not old is Dictionary:
		return false
	var candidate: Dictionary = old.duplicate(true)
	candidate["clock"] = {"version": 1, "month_elapsed_ms": 0, "growth_remainder": 0}
	return import_snapshot(candidate)

func import_v3(old: Variant) -> bool:
	if not old is Dictionary or not _integer(old.get("housing")):
		return false
	var candidate: Dictionary = old.duplicate(true)
	candidate.erase("farm")
	candidate.erase("skills")
	candidate["housing_level"] = maxi(1, 1 + int(floor((float(candidate.get("housing", 0)) - 14.0) / 6.0)))
	_migrate_state(candidate)
	var temp_skills = BuildingSkills.new()
	if not _valid_base(candidate, temp_skills):
		return false
	_state = _normalize(candidate)
	_ensure_cohorts()
	_journey = Journey.new()
	_skills = temp_skills
	_farm = FarmBuffer.new()
	_farm.begin_month(int(_state.months))
	_clock = {"month_elapsed_ms": 0, "growth_remainder": 0}
	_auto_running = false
	_blocked = {}
	_event_catalog()
	return true


