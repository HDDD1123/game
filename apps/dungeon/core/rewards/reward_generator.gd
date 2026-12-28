extends RefCounted
## 奖励生成（DSH6）。
## 原则：奖励只在“一个关卡被击败”时按固定种子生成一次，生成结果立即写入远征状态的 pending_rewards；
## 之后打开界面、保存读取、重复结算都不会重新抽取（同种子同结果）。
## 手动/自动差异来自 request.control_mode（写入远征状态，不读取 UI 当前选择）。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")

static func _rng_for(parts: Array) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	var text_parts: Array = []
	for p in parts:
		text_parts.append(str(p))
	rng.seed = hash("|".join(text_parts))
	return rng

## context: {expedition_id, control_mode, mode, depth, first_clear, seed}
static func generate_stage_rewards(stage: Dictionary, context: Dictionary) -> Array:
	var rewards: Array = []
	var tables: Dictionary = Data.loot_tables()
	var cfg: Dictionary = Data.settlement_config()
	var stage_id := str(stage.get("stage_id", "stage_unknown"))
	var control := str(context.get("control_mode", "manual"))
	var mode := str(context.get("mode", "dungeon"))
	var depth := int(context.get("depth", 1))
	var rng := _rng_for(["reward", context.get("seed", 0), context.get("expedition_id", ""), stage_id, mode, depth])
	var scale := 1.0
	if mode == "infinite" and depth > 1:
		scale = 1.0 + float(cfg.get("infinite_depth_scale", 0.05)) * float(depth - 1)
	var seq := 0
	var table: Array = tables.get("tables", {}).get(str(stage.get("reward_table", "")), [])
	for entry in table:
		if rng.randf() > float(entry.get("chance", 1.0)):
			continue
		var low := int(entry.get("min", 0))
		var high := int(entry.get("max", low))
		var amount := rng.randi_range(low, high)
		if amount > 0:
			seq += 1
			rewards.append({"reward_id": "rw_%s_%03d_%s" % [stage_id, seq, str(entry.get("target_id", "x"))],
				"kind": str(entry.get("kind", "resource")), "target_id": str(entry.get("target_id", "")),
				"amount": int(round(float(amount) * scale)), "source": "stage", "stage_id": stage_id})
	# 悖论碎片：掉落率按手动/自动分开（来自关卡配置），池来自 loot_tables.fragment_pool
	var chance_map: Dictionary = stage.get("fragment_chance", {})
	var chance := float(chance_map.get(control, 0.0))
	var pool: Array = tables.get("fragment_pool", [])
	if chance > 0.0 and not pool.is_empty() and rng.randf() < chance:
		seq += 1
		var pick := str(pool[rng.randi_range(0, pool.size() - 1)])
		rewards.append({"reward_id": "rw_%s_%03d_%s" % [stage_id, seq, pick], "kind": "fragment",
			"target_id": pick, "amount": 1, "source": "stage", "stage_id": stage_id})
	# 首次通关奖励：自动远征默认不获得，也不消耗“首次通关”资格（见 auto_first_clear_enabled）。
	var first_clear := bool(context.get("first_clear", false))
	var first_clear_allowed: bool = first_clear and (control != "auto" or bool(cfg.get("auto_first_clear_enabled", false)))
	if first_clear_allowed:
		for bonus in stage.get("first_clear_rewards", []):
			seq += 1
			rewards.append({"reward_id": "rw_%s_fc_%03d_%s" % [stage_id, seq, str(bonus.get("target_id", "x"))],
				"kind": str(bonus.get("kind", "resource")), "target_id": str(bonus.get("target_id", "")),
				"amount": int(bonus.get("amount", 0)), "source": "first_clear", "stage_id": stage_id})
	return rewards

## 把 pending_rewards 列表按收获带回比例折算（结算用，不修改 state）。
## 返回 {resources: {id: total}, materials: {...}, fragments: {...}, equipment: [...], rewards: [...]}。
static func aggregate(rewards: Array, ratio: float) -> Dictionary:
	var out := {"resources": {}, "materials": {}, "fragments": {}, "equipment": [], "accessories": []}
	for reward in rewards:
		var kind := str(reward.get("kind", ""))
		var target := str(reward.get("target_id", ""))
		var amount := _apply_ratio(int(reward.get("amount", 0)), ratio)
		if amount <= 0:
			continue
		match kind:
			"resource":
				out.resources[target] = int(out.resources.get(target, 0)) + amount
			"material":
				out.materials[target] = int(out.materials.get(target, 0)) + amount
			"fragment":
				out.fragments[target] = int(out.fragments.get(target, 0)) + amount
			"equipment":
				for i in range(amount):
					out.equipment.append(target)
			"accessory":
				out.accessories[target] = int(out.accessories.get(target, 0)) + amount
	return out

## DSH3（2026-12-28）：击败黑暗悖论体 → 对应碎片（静态表 data/paradoxes/fragment_drops.json）。
## defeated_ids 来自 BattleResult.reward_facts.defeated_enemy_ids（可能是复合 unit_id，如 enemy_goblin__paradox_zeno）。
static func fragments_for_defeated(defeated_ids: Array) -> Array:
	var rewards: Array = []
	var drops: Dictionary = Data.fragment_drops()
	var seen := {}
	for raw_id in defeated_ids:
		var unit_id := str(raw_id)
		if not drops.has(unit_id) or seen.has(unit_id):
			continue
		seen[unit_id] = true
		for fragment_id in (drops[unit_id] as Array):
			rewards.append({"reward_id": "rw_paradox_%s" % str(fragment_id), "kind": "fragment",
				"target_id": str(fragment_id), "amount": 1, "source": "stage", "stage_id": unit_id})
	return rewards

static func _apply_ratio(amount: int, ratio: float) -> int:
	if amount <= 0 or ratio <= 0.0:
		return 0
	return int(floor(float(amount) * ratio + 0.5))
