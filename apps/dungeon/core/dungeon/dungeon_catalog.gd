extends RefCounted
## DSH4 地下城/关卡正式数据目录（Phase 1 测试值）。
## 数据来源：data/dungeons/index.json + data/dungeons/<dungeon_id>.json + data/encounters/encounters.json。
## 只读；不依赖 UI/时钟；输出均可 JSON 序列化。

const INDEX_PATH := "res://data/dungeons/index.json"
const DIR_PATH := "res://data/dungeons/"
const ENCOUNTERS_PATH := "res://data/encounters/encounters.json"
const UPGRADES_PATH := "res://data/dungeons/upgrades.json"
const LOOT_TABLES_PATH := "res://data/rewards/loot_tables.json"
const ENEMIES_PATH := "res://data/enemies/enemies.json"
const BOSSES_PATH := "res://data/enemies/bosses.json"
const STAGE_KINDS := ["normal", "elite", "boss", "event", "reward", "upgrade"]
const COMBAT_KINDS := ["normal", "elite", "boss"]
const CHECKPOINT_PREFIX := "checkpoint_"

static var _cache: Dictionary = {}

static func reload() -> void:
	_cache.clear()

static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

static func _ensure_loaded() -> void:
	if not _cache.is_empty():
		return
	var index := _read_json(INDEX_PATH)
	var dungeons: Dictionary = {}
	var order: Array = []
	for entry in index.get("dungeons", []):
		if not entry is Dictionary:
			continue
		var id := str(entry.get("dungeon_id", ""))
		if id.is_empty():
			continue
		var raw := _read_json(DIR_PATH + id + ".json")
		if raw.is_empty():
			continue
		dungeons[id] = raw
		order.append(id)
	var encounters: Dictionary = {}
	for enc in _read_json(ENCOUNTERS_PATH).get("encounters", []):
		if enc is Dictionary and not str(enc.get("encounter_id", "")).is_empty():
			encounters[str(enc["encounter_id"])] = enc
	var upgrades: Dictionary = {}
	for up in _read_json(UPGRADES_PATH).get("upgrades", []):
		if up is Dictionary and not str(up.get("modifier_id", "")).is_empty():
			upgrades[str(up["modifier_id"])] = up
	_cache = {
		"index": index, "dungeons": dungeons, "order": order,
		"encounters": encounters, "upgrades": upgrades,
		"loot_tables": _read_json(LOOT_TABLES_PATH),
		"enemy_ids": _known_enemy_ids(),
	}

static func _known_enemy_ids() -> Array:
	var ids: Array = []
	for path in [ENEMIES_PATH, BOSSES_PATH]:
		for e in _read_json(path).get("enemies", []):
			if e is Dictionary and not str(e.get("enemy_id", "")).is_empty():
				ids.append(str(e["enemy_id"]))
	return ids

static func all_ids() -> Array:
	_ensure_loaded()
	return (_cache["order"] as Array).duplicate()

static func all_dungeons() -> Array:
	_ensure_loaded()
	var out: Array = []
	for id in _cache["order"]:
		out.append((_cache["dungeons"][id] as Dictionary).duplicate(true))
	return out

static func get_dungeon(dungeon_id: String) -> Dictionary:
	_ensure_loaded()
	var d: Variant = (_cache["dungeons"] as Dictionary).get(dungeon_id, null)
	return (d as Dictionary).duplicate(true) if d is Dictionary else {}

static func has_dungeon(dungeon_id: String) -> bool:
	_ensure_loaded()
	return (_cache["dungeons"] as Dictionary).has(dungeon_id)

## 供 DSH5 选择界面使用的摘要列表。
static func list_for_select() -> Array:
	_ensure_loaded()
	var out: Array = []
	for id in _cache["order"]:
		var d: Dictionary = _cache["dungeons"][id]
		out.append({
			"dungeon_id": str(id),
			"name": str(d.get("name", id)),
			"description": str(d.get("description", "")),
			"stage_count": int(d.get("stage_count", (d.get("stages", []) as Array).size())),
			"backgrounds": (d.get("backgrounds", []) as Array).duplicate(),
			"modes": ["dungeon", "infinite"],
		})
	return out

static func stage_count(dungeon_id: String) -> int:
	_ensure_loaded()
	var d: Dictionary = (_cache["dungeons"] as Dictionary).get(dungeon_id, {})
	return (d.get("stages", []) as Array).size()

static func raw_stages(dungeon_id: String) -> Array:
	_ensure_loaded()
	var d: Dictionary = (_cache["dungeons"] as Dictionary).get(dungeon_id, {})
	return (d.get("stages", []) as Array).duplicate(true)

static func encounter(encounter_id: String) -> Dictionary:
	_ensure_loaded()
	var e: Variant = (_cache["encounters"] as Dictionary).get(encounter_id, null)
	return (e as Dictionary).duplicate(true) if e is Dictionary else {}

static func all_encounters() -> Array:
	_ensure_loaded()
	var out: Array = []
	for id in (_cache["encounters"] as Dictionary).keys():
		out.append((_cache["encounters"][id] as Dictionary).duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("encounter_id", "")) < str(b.get("encounter_id", "")))
	return out

static func upgrade(modifier_id: String) -> Dictionary:
	_ensure_loaded()
	var u: Variant = (_cache["upgrades"] as Dictionary).get(modifier_id, null)
	return (u as Dictionary).duplicate(true) if u is Dictionary else {}

static func all_upgrades() -> Array:
	_ensure_loaded()
	var out: Array = []
	for id in (_cache["upgrades"] as Dictionary).keys():
		out.append((_cache["upgrades"][id] as Dictionary).duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("modifier_id", "")) < str(b.get("modifier_id", "")))
	return out

static func checkpoint_id(stage_id: String) -> String:
	return CHECKPOINT_PREFIX + stage_id

## 把敌人蓝图转成 DSH1/DSH2 战斗请求可用的 enemy_units（DSH3 EnemyCatalog 提供完整行为数据）。
static func build_enemy_units(enemies: Array, depth: int, elite_stage: bool) -> Array:
	var out: Array = []
	var catalog_ok: bool = ResourceLoader.exists("res://core/enemies/enemy_catalog.gd")
	var enemy_catalog = load("res://core/enemies/enemy_catalog.gd") if catalog_ok else null
	for raw in enemies:
		if not raw is Dictionary:
			continue
		var eid := str(raw.get("enemy_id", ""))
		var count := maxi(1, int(raw.get("count", 1)))
		var elite := bool(raw.get("elite", false)) or elite_stage
		var paradox_ids: Array = raw.get("paradox_ids", []) if raw.get("paradox_ids") is Array else []
		if enemy_catalog != null and enemy_catalog.has_enemy(eid):
			var unit: Dictionary = {}
			if not paradox_ids.is_empty():
				var built: Dictionary = enemy_catalog.build_paradox_entity(eid, paradox_ids, {"count": count, "depth": depth, "elite": elite})
				unit = built.get("unit", {}) if built.get("ok", false) else {}
			if unit.is_empty():
				unit = enemy_catalog.to_battle_unit(eid, count, {"depth": depth, "elite": elite})
			if not unit.is_empty():
				out.append(unit)
				continue
		# 没有 DSH3 目录时的最小占位（仅保证 Phase 1 流程可测）
		out.append({"unit_id": eid, "count": count, "rank": "elite" if elite else "normal",
			"stats": {"hp": 20 + depth * 4, "attack": 4 + depth, "defense": 1}})
	return out

## 取某一关。mode = dungeon（1..20）或 infinite（循环阶段模板，stage_id 使用 inf 前缀）。
static func stage_for(dungeon_id: String, mode: String, stage_number: int) -> Dictionary:
	_ensure_loaded()
	var d: Dictionary = (_cache["dungeons"] as Dictionary).get(dungeon_id, {})
	if d.is_empty() or stage_number < 1:
		return {}
	var base_stages: Array = d.get("stages", [])
	if base_stages.is_empty():
		return {}
	var infinite := mode == "infinite"
	if not infinite and stage_number > base_stages.size():
		return {}
	var index := (stage_number - 1) % base_stages.size()
	var stage: Dictionary = (base_stages[index] as Dictionary).duplicate(true)
	if infinite:
		var inf: Dictionary = d.get("infinite", {})
		var prefix := str(inf.get("stage_id_prefix", "stage_%s_inf_" % str(dungeon_id).trim_prefix("dungeon_")))
		stage["stage_id"] = "%s%03d" % [prefix, stage_number]
		stage["name"] = "%s · 无限深度 %d" % [str(d.get("name", dungeon_id)), stage_number]
		stage["checkpoint"] = false
		stage["first_clear_rewards"] = []
	stage["depth"] = stage_number
	stage["mode"] = mode
	stage["dungeon_id"] = dungeon_id
	if COMBAT_KINDS.has(str(stage.get("kind", ""))):
		stage["enemy_units"] = build_enemy_units(stage.get("enemies", []), stage_number, str(stage.get("kind", "")) == "elite")
	return stage

## 把 checkpoint_stage_forest_05 解析成"从这里重新出发的关卡号"（哨站关的下一关）；无效返回 0。
static func checkpoint_start_stage(dungeon_id: String, checkpoint_id: String) -> int:
	if not checkpoint_id.begins_with(CHECKPOINT_PREFIX):
		return 0
	var stage_id := checkpoint_id.substr(CHECKPOINT_PREFIX.length())
	var stages := raw_stages(dungeon_id)
	for i in stages.size():
		var st: Dictionary = stages[i]
		if str(st.get("stage_id", "")) == stage_id:
			if not bool(st.get("checkpoint", false)):
				return 0
			return i + 2  # 下一关；最后一关的哨站会返回 21（调用方按 end 处理）
	return 0

static func checkpoint_stage_id(checkpoint_id: String) -> String:
	return checkpoint_id.substr(CHECKPOINT_PREFIX.length()) if checkpoint_id.begins_with(CHECKPOINT_PREFIX) else ""

static func is_combat_stage(stage: Dictionary) -> bool:
	return COMBAT_KINDS.has(str(stage.get("kind", "")))

static func format_stage_kind(kind: String) -> String:
	match kind:
		"normal": return "普通战斗"
		"elite": return "精英战斗"
		"boss": return "首领战"
		"event": return "奇遇"
		"reward": return "补给点"
		"upgrade": return "强化节点"
		_: return "未知节点"

## 数据自检：DSH6 整合/UI 启动时可调用。
static func validate() -> Dictionary:
	_ensure_loaded()
	var errors: Array[String] = []
	var index: Dictionary = _cache["index"]
	if str(index.get("schema_version", "")) != "1" and not index.has("schema_version"):
		errors.append("index: 缺少 schema_version")
	if (index.get("dungeons", []) as Array).size() != 3:
		errors.append("index: 需要 3 个副本，实际 %d" % (index.get("dungeons", []) as Array).size())
	var known_enemies: Array = _cache["enemy_ids"]
	var known_tables: Dictionary = (_cache["loot_tables"] as Dictionary).get("tables", {})
	var known_encounters: Dictionary = _cache["encounters"]
	var all_ids_seen := {}
	for id in _cache["order"]:
		var d: Dictionary = _cache["dungeons"][id]
		if str(d.get("dungeon_id", "")) != str(id):
			errors.append("%s: dungeon_id 与文件名不一致" % id)
		if all_ids_seen.has(id):
			errors.append("%s: dungeon_id 重复" % id)
		all_ids_seen[id] = true
		var stages: Array = d.get("stages", [])
		if stages.size() != 20:
			errors.append("%s: 需要 20 关，实际 %d" % [id, stages.size()])
		var kinds_seen := {}
		var checkpoint_stages: Array = []
		for i in stages.size():
			var st: Dictionary = stages[i]
			var sid := str(st.get("stage_id", ""))
			if not sid.begins_with("stage_"):
				errors.append("%s: stage_id 前缀非法 %s" % [id, sid])
			if str(st.get("kind", "")) not in STAGE_KINDS:
				errors.append("%s/%s: 未知 kind %s" % [id, sid, str(st.get("kind", ""))])
			kinds_seen[str(st.get("kind", ""))] = true
			if int(st.get("depth", 0)) != i + 1:
				errors.append("%s/%s: depth 应为 %d" % [id, sid, i + 1])
			if not st.has("background"):
				errors.append("%s/%s: 缺少 background" % [id, sid])
			if bool(st.get("checkpoint", false)):
				checkpoint_stages.append(i + 1)
			if COMBAT_KINDS.has(str(st.get("kind", ""))):
				for e in st.get("enemies", []):
					var eid := str(e.get("enemy_id", ""))
					if not known_enemies.has(eid):
						errors.append("%s/%s: 未知敌人 %s" % [id, sid, eid])
				var tbl := str(st.get("reward_table", ""))
				if not known_tables.has(tbl):
					errors.append("%s/%s: 未知 reward_table %s" % [id, sid, tbl])
			elif str(st.get("kind", "")) == "event":
				var enc := str(st.get("encounter_id", ""))
				if not known_encounters.has(enc):
					errors.append("%s/%s: 未知 encounter_id %s" % [id, sid, enc])
			elif str(st.get("kind", "")) == "reward":
				if not st.get("stage_reward") is Dictionary:
					errors.append("%s/%s: reward 节点缺少 stage_reward" % [id, sid])
			elif str(st.get("kind", "")) == "upgrade":
				if not st.get("upgrade_pool") is Array or (st.get("upgrade_pool") as Array).is_empty():
					errors.append("%s/%s: upgrade 节点缺少 upgrade_pool" % [id, sid])
				else:
					var known_upgrades: Dictionary = _cache["upgrades"]
					for uid in st.get("upgrade_pool", []):
						if not known_upgrades.has(str(uid)):
							errors.append("%s/%s: 未知强化 %s" % [id, sid, str(uid)])
		if checkpoint_stages != [5, 10, 15]:
			errors.append("%s: 哨站关应为 5/10/15，实际 %s" % [id, str(checkpoint_stages)])
		for need in ["normal", "elite", "boss", "event", "reward", "upgrade"]:
			if not kinds_seen.has(need):
				errors.append("%s: 缺少节点类型 %s" % [id, need])
		if str((stages[stages.size() - 1] as Dictionary).get("kind", "")) != "boss":
			errors.append("%s: 最后一关必须是首领战" % id)
		var inf: Dictionary = d.get("infinite", {})
		if not bool(inf.get("enabled", false)):
			errors.append("%s: 无限模式未启用" % id)
	# 奇遇
	var encs: Array = all_encounters()
	if encs.size() != 8:
		errors.append("encounters: 需要 8 个奇遇，实际 %d" % encs.size())
	for enc in encs:
		var eid := str(enc.get("encounter_id", ""))
		var choices: Array = enc.get("choices", [])
		if choices.size() < 2:
			errors.append("encounter %s: 至少 2 个选项" % eid)
		for c in choices:
			for eff in c.get("effects", []):
				var ek := str(eff.get("kind", ""))
				if ek == "resource":
					if not ["food", "wood", "ore"].has(str(eff.get("target_id", ""))):
						errors.append("encounter %s: 未知资源 %s" % [eid, str(eff.get("target_id", ""))])
					if int(eff.get("amount", 0)) <= 0:
						errors.append("encounter %s: 资源效果数量必须 > 0" % eid)
				elif ek == "cost":
					if int(eff.get("amount", 0)) <= 0:
						errors.append("encounter %s: 代价数量必须 > 0" % eid)
				elif ek == "fragment":
					pass
				elif ek == "temporary_modifier":
					if not (_cache["upgrades"] as Dictionary).has(str(eff.get("target_id", ""))):
						errors.append("encounter %s: 未知临时强化 %s" % [eid, str(eff.get("target_id", ""))])
				else:
					errors.append("encounter %s: 未知效果类型 %s" % [eid, ek])
	return {"ok": errors.is_empty(), "errors": errors, "dungeons": _cache["order"].size(), "encounters": encs.size()}
