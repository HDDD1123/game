extends RefCounted
## DSH3 悖论资料与归属规则加载器。只读 res://data/paradoxes 下的 DSH3 正式数据。

const Contracts = preload("res://core/contracts/contracts.gd")
const PARADOXES_PATH := "res://data/paradoxes/paradoxes.json"
const ATTACHMENT_PATH := "res://data/paradoxes/attachment_rules.json"
const PROPOSALS_PATH := "res://data/paradoxes/item_proposals.json"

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
	var raw := _read_json(PARADOXES_PATH)
	var by_id: Dictionary = {}
	var order: Array = []
	for p in raw.get("paradoxes", []):
		if p is Dictionary and p.get("paradox_id") is String:
			var pid := str(p["paradox_id"])
			by_id[pid] = p
			order.append(pid)
	var proposals := _read_json(PROPOSALS_PATH)
	var items_by_id: Dictionary = {}
	for item in proposals.get("items", []):
		if item is Dictionary and item.get("item_id") is String:
			items_by_id[str(item["item_id"])] = item
	var recipes_by_id: Dictionary = {}
	for recipe in proposals.get("recipes", []):
		if recipe is Dictionary and recipe.get("recipe_id") is String:
			recipes_by_id[str(recipe["recipe_id"])] = recipe
	_cache = {
		"by_id": by_id, "order": order,
		"attachment": _read_json(ATTACHMENT_PATH),
		"proposals": proposals, "items_by_id": items_by_id, "recipes_by_id": recipes_by_id
	}

static func all_ids() -> Array:
	_ensure_loaded()
	return (_cache["order"] as Array).duplicate()

static func all_paradoxes() -> Array:
	_ensure_loaded()
	var out: Array = []
	for pid in _cache["order"]:
		out.append((_cache["by_id"][pid] as Dictionary).duplicate(true))
	return out

static func get_paradox(paradox_id: String) -> Dictionary:
	_ensure_loaded()
	var p: Variant = (_cache["by_id"] as Dictionary).get(paradox_id, null)
	return (p as Dictionary).duplicate(true) if p is Dictionary else {}

static func has_paradox(paradox_id: String) -> bool:
	_ensure_loaded()
	return (_cache["by_id"] as Dictionary).has(paradox_id)

static func enemy_rule(paradox_id: String) -> Dictionary:
	return get_paradox(paradox_id).get("enemy_rule", {})

static func friendly_rule(paradox_id: String) -> Dictionary:
	return get_paradox(paradox_id).get("friendly_rule", {})

static func attachment_rules() -> Dictionary:
	_ensure_loaded()
	return (_cache["attachment"] as Dictionary).duplicate(true)

static func proposed_items() -> Array:
	_ensure_loaded()
	return ((_cache["proposals"] as Dictionary).get("items", []) as Array).duplicate(true)

static func proposed_recipes() -> Array:
	_ensure_loaded()
	return ((_cache["proposals"] as Dictionary).get("recipes", []) as Array).duplicate(true)

static func proposed_fragment_pool() -> Array:
	_ensure_loaded()
	return ((_cache["proposals"] as Dictionary).get("fragment_pool_proposal", []) as Array).duplicate()

static func proposed_item(item_id: String) -> Dictionary:
	_ensure_loaded()
	var item: Variant = (_cache["items_by_id"] as Dictionary).get(item_id, null)
	return (item as Dictionary).duplicate(true) if item is Dictionary else {}

static func _normalized_pair(a: String, b: String) -> Array:
	var pair := [a, b]
	pair.sort()
	return pair

static func is_pair_allowed(a: String, b: String) -> bool:
	var rules := attachment_rules()
	var wanted := _normalized_pair(a, b)
	for pair in rules.get("allowed_boss_pairs", []):
		if pair is Array and pair.size() == 2:
			var p := _normalized_pair(str(pair[0]), str(pair[1]))
			if p == wanted:
				return true
	return false

static func is_pair_forbidden(a: String, b: String) -> bool:
	var rules := attachment_rules()
	var wanted := _normalized_pair(a, b)
	for pair in rules.get("always_forbidden_pairs", []):
		if pair is Array and pair.size() == 2:
			var p := _normalized_pair(str(pair[0]), str(pair[1]))
			if p == wanted:
				return true
	return false

## 只校验等级与悖论组合；敌人是否存在、是否为召唤物由 EnemyCatalog.validate_attachment 交叉检查。
static func validate_attachment(rank: String, paradox_ids: Array) -> Dictionary:
	var errors: Array = []
	var rules := attachment_rules()
	var limits: Dictionary = rules.get("max_paradoxes_by_rank", {})
	_ensure_loaded()
	if not limits.has(rank):
		errors.append("未知的敌人等级：" + rank)
		return {"ok": false, "errors": errors}
	var max_allowed := int(limits[rank])
	if paradox_ids.size() > max_allowed:
		errors.append("%s 最多附着 %d 个悖论，收到 %d 个" % [rank, max_allowed, paradox_ids.size()])
	var seen := {}
	for pid in paradox_ids:
		var s := str(pid)
		if not has_paradox(s):
			errors.append("未知悖论：" + s)
		if seen.has(s):
			errors.append("同一单位不能重复附着同一悖论：" + s)
		seen[s] = true
	if paradox_ids.size() == 2 and errors.is_empty():
		var a := str(paradox_ids[0])
		var b := str(paradox_ids[1])
		if not is_pair_allowed(a, b):
			var reason := "该组合被明确禁止" if is_pair_forbidden(a, b) else "该组合不在首领兼容白名单中"
			errors.append("悖论组合不兼容：%s + %s（%s）" % [a, b, reason])
	return {"ok": errors.is_empty(), "errors": errors, "rank": rank, "max_paradoxes": max_allowed}

static func validate_paradox_definition(p: Dictionary) -> Dictionary:
	var errors: Array = []
	var base := Contracts.validate_paradox(p)
	if not base.ok:
		errors.append_array(base.errors)
	for key in ["enemy_rule", "friendly_rule", "limits", "display"]:
		if not p.get(key) is Dictionary:
			errors.append(key + " 必须是 Dictionary")
	if p.get("fragment_id") is String:
		if not Contracts.is_stable_id(p.get("fragment_id")):
			errors.append("fragment_id 必须是稳定ID")
	else:
		errors.append("缺少 fragment_id")
	if p.get("accessory_id") is String:
		if not Contracts.is_stable_id(p.get("accessory_id")):
			errors.append("accessory_id 必须是稳定ID")
	else:
		errors.append("缺少 accessory_id")
	for key in ["name", "description", "friendly_description"]:
		if not p.get(key) is String or str(p.get(key, "")).is_empty():
			errors.append(key + " 必须是非空 String")
	if p.get("effect_ids") is Array and (p["effect_ids"] as Array).size() < 2:
		errors.append("effect_ids 至少包含敌方效果与友方效果")
	for key in ["enemy_rule", "friendly_rule"]:
		if p.get(key) is Dictionary:
			for id_key in ["effect_id", "type"]:
				if not p[key].get(id_key) is String or str(p[key].get(id_key, "")).is_empty():
					errors.append("%s.%s 必须是非空 String" % [key, id_key])
			if p[key].get("effect_id") is String and not (p.get("effect_ids", []) as Array).has(p[key]["effect_id"]):
				errors.append(key + ".effect_id 必须列入 effect_ids")
	return {"ok": errors.is_empty(), "errors": errors}

static func validate_all() -> Dictionary:
	_ensure_loaded()
	var errors: Array = []
	var ids := all_ids()
	if ids.size() < 8:
		errors.append("悖论数量不足 8：%d" % ids.size())
	for pid_variant in ids:
		var pid := str(pid_variant)
		var p: Dictionary = _cache["by_id"][pid]
		if str(p.get("paradox_id", "")) != pid:
			errors.append("paradox_id 不一致：" + pid)
		var check := validate_paradox_definition(p)
		if not check.ok:
			for e in check.errors:
				errors.append("%s: %s" % [pid, str(e)])
		var binding: Dictionary = p.get("item_binding", {})
		for kind in ["fragment", "accessory"]:
			var item_id := str(p.get(kind + "_id", ""))
			var item := proposed_item(item_id)
			if item.is_empty():
				errors.append("%s 缺少提案物品 %s" % [pid, item_id])
				continue
			if str(item.get("kind", "")) != kind:
				errors.append("%s 的物品类型应为 %s" % [item_id, kind])
			var mods: Array = item.get("effects", [])
			# DSH1 v2 对齐：一个物品可有一条主效果 + 若干同来源伴随参数（damage_cap_min、observer_reduction_max）。
			var expected_companions: Array = binding.get("companions", [])
			if mods.size() != 1 + expected_companions.size():
				errors.append("%s 必须恰有 1 条主效果 + %d 条伴随效果" % [item_id, expected_companions.size()])
				continue
			for mod_variant in mods:
				var mc := Contracts.validate_modifier(mod_variant)
				if not mc.ok:
					for e in mc.errors:
						errors.append("%s: %s" % [item_id, str(e)])
			var primary: Dictionary = {}
			for mod_variant in mods:
				if mod_variant is Dictionary and str(mod_variant.get("stat", "")) == str(binding.get("friendly_stat", "")):
					primary = mod_variant
					break
			if primary.is_empty():
				errors.append("%s 缺少 item_binding 指定的主效果" % item_id)
				continue
			var expected_value := float(binding.get(kind + "_value", 0.0))
			if not is_equal_approx(float(primary.get("value", 0.0)), expected_value):
				errors.append("%s 的主效果 value 与 item_binding 不一致" % item_id)
			var expected_op := str(binding.get(kind + "_op", "add"))
			if str(primary.get("op", "add")) != expected_op:
				errors.append("%s 的主效果 op 与 item_binding 不一致" % item_id)
			for companion in expected_companions:
				var comp_stat := str(companion.get("stat", ""))
				var comp_value := float(companion.get("value", 0.0))
				var found := false
				for mod_variant in mods:
					if mod_variant is Dictionary and str(mod_variant.get("stat", "")) == comp_stat and is_equal_approx(float(mod_variant.get("value", 0.0)), comp_value):
						found = true
						break
				if not found:
					errors.append("%s 缺少伴随效果 %s=%s" % [item_id, comp_stat, str(comp_value)])
			var ic := Contracts.validate_item(item)
			if not ic.ok:
				for e in ic.errors:
					errors.append("%s: %s" % [item_id, str(e)])
	for item in proposed_items():
		var ic_item := Contracts.validate_item(item)
		if not ic_item.ok:
			for e in ic_item.errors:
				errors.append("提案物品: " + str(e))
	# 新四条的稳定 ID 不能被误当成 DSH6 已预留的四条。
	for pid in ["paradox_grandfather", "paradox_sorites", "paradox_red_queen", "paradox_survivor_bias"]:
		if not has_paradox(pid):
			errors.append("缺少扩展悖论 " + pid)
	return {"ok": errors.is_empty(), "errors": errors, "paradox_count": ids.size(), "proposed_item_count": proposed_items().size()}
