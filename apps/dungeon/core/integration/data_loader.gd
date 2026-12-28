extends RefCounted
## 数据读取入口（DSH6）。所有 data/*.json 都通过这里读，业务代码不直接拼路径。
## 约定：data/ 下的正式数据由各模块负责人维护；data/fixtures/ 下是本轮 DSH6 的临时样例/测试数据，
## 标记 provisional=true，待正式数据交付后替换（见 docs/05_文件归属与合并约定.md）。

const PROVISIONAL_UNITS := "data/fixtures/provisional_units.json"
## 2026-12-28 DSH2 Phase2 交付后：优先读正式数据 data/units、data/talents；缺失时回退 provisional 占位。
const UNITS := "data/units/professions.json"
const TALENTS := "data/talents/talents.json"
const PROVISIONAL_TALENTS := "data/fixtures/provisional_talents.json"
const PROVISIONAL_DUNGEON := "data/fixtures/provisional_dungeon.json"
const LOOT_TABLES := "data/rewards/loot_tables.json"
const SETTLEMENT_CONFIG := "data/rewards/settlement_config.json"
const ITEMS := "data/items/items.json"
const RECIPES := "data/items/recipes.json"
const PRESETS_DIR := "data/fixtures/presets/"
const NORMAL_STARTER := "data/fixtures/normal_starter.json"

static func read_json(rel: String) -> Dictionary:
	var path := "res://" + rel
	if not FileAccess.file_exists(path):
		push_warning("dungeon data missing: " + path)
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}

static func units() -> Dictionary:
	var out: Dictionary = {}
	var source := read_json(UNITS)
	if source.is_empty():
		source = read_json(PROVISIONAL_UNITS)
	for entry in source.get("professions", []):
		out[str(entry.get("profession_id", ""))] = entry
	return out

static func profession_ids() -> Array:
	return units().keys()

static func talent_defs() -> Dictionary:
	var out: Dictionary = {}
	var source := read_json(TALENTS)
	if source.is_empty():
		source = read_json(PROVISIONAL_TALENTS)
	for entry in source.get("talents", []):
		out[str(entry.get("talent_id", ""))] = entry
	return out

static func dungeon(dungeon_id: String = "") -> Dictionary:
	var raw := read_json(PROVISIONAL_DUNGEON)
	if dungeon_id.is_empty() or str(raw.get("dungeon_id", "")) == dungeon_id:
		return raw
	return {}

static func loot_tables() -> Dictionary:
	return read_json(LOOT_TABLES)

static func settlement_config() -> Dictionary:
	return read_json(SETTLEMENT_CONFIG)

static func items() -> Dictionary:
	var out: Dictionary = {}
	for entry in read_json(ITEMS).get("items", []):
		out[str(entry.get("item_id", ""))] = entry
	return out

static func fragment_drops() -> Dictionary:
	var raw := read_json("data/paradoxes/fragment_drops.json")
	return raw.get("drops", {}) if raw.get("drops", {}) is Dictionary else {}

static func recipes() -> Dictionary:
	var out: Dictionary = {}
	for entry in read_json(RECIPES).get("recipes", []):
		out[str(entry.get("recipe_id", ""))] = entry
	return out

static func preset_index() -> Array:
	return read_json(PRESETS_DIR + "index.json").get("presets", [])

static func preset(preset_id: String) -> Dictionary:
	return read_json(PRESETS_DIR + preset_id + ".json")

static func normal_starter() -> Dictionary:
	return read_json(NORMAL_STARTER)
