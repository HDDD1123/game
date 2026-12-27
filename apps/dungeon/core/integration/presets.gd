extends RefCounted
## 模拟王国 / 测试预设（DSH6 的 data/fixtures）。
## 测试预设只供测试与调试；正式独立测试版从 normal_starter（无需注资）开局。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")

static func list_basic() -> Array:
	return Data.preset_index()

static func normal_starter() -> Dictionary:
	var state := Data.normal_starter().duplicate(true)
	if not state.has("counters"):
		state["counters"] = {"expedition_seq": 0}
	if not state.has("equipped"):
		state["equipped"] = {}
	return state

static func build_state(preset: Dictionary) -> Dictionary:
	var state := {
		"schema_version": Contracts.SAVE_SCHEMA_VERSION,
		"save_kind": "preset:" + str(preset.get("preset_id", "")),
		"kingdom_id": "kingdom_preset_001",
		"generation_id": "generation_001",
		"warehouse": {"resources": (preset.get("warehouse_resources", {}) as Dictionary).duplicate(true),
			"materials": {}, "fragments": {}, "equipment": {}, "accessories": {}},
		"soldiers": {}, "talents": {},
		"barracks": {"experience": int(preset.get("barracks_experience", 0))},
		"dungeon_progress": {}, "permanent": {"rewards": []}, "equipped": {},
		"expedition": {}, "settlements": {}, "history": [],
		"counters": {"expedition_seq": 0}
	}
	var seq := 0
	for spec in preset.get("soldier_specs", []):
		for i in range(int(spec.get("count", 0))):
			seq += 1
			var age := 300
			var kind := str(spec.get("age_kind", "adult"))
			if kind == "child":
				age = 120 + (seq % 6) * 8
			elif kind == "elder":
				age = 760 + (seq % 5) * 12
			else:
				age = 240 + (seq % 30) * 8
			var sid := "%s_%04d" % [str(preset.get("preset_id", "preset")), seq]
			state.soldiers[sid] = {"soldier_id": sid, "age": age, "age_stage": Contracts.age_stage_for(age),
				"profession_id": str(spec.get("profession_id", "unit_militia")), "level": int(spec.get("level", 1)),
				"experience": 0, "lifetime_experience": 0, "health_status": "healthy",
				"equipment_ids": [], "traits": [], "is_alive": true}
	var talent_defs: Dictionary = Data.talent_defs()
	for tid in preset.get("talents", []):
		if talent_defs.has(tid):
			state.talents[tid] = (talent_defs[tid] as Dictionary).duplicate(true)
	return state
