extends RefCounted
## 悖论碎片与饰品（DSH6）：立即使用碎片 / 带出 / 铁匠铺加工 / 装备与卸下。
## 物品数量始终只在一个地方：使用消耗 pending_rewards；加工消耗仓库碎片+资源；装备是仓库→装备栏的移动。
## 任何一步都先校验再一次性修改，不存在“取消扣资源”“重复获得”“装备复制”的中间状态。
const Contracts = preload("res://core/contracts/contracts.gd")
const Data = preload("res://core/integration/data_loader.gd")
const ACTIVE_STATUSES := ["in_progress", "in_battle", "paused", "awaiting_choice"]

## 立即使用一个仍在“远征待领奖励”里的悖论碎片：消耗该碎片，效果仅本次远征有效（不能带出）。
static func use_fragment_now(state: Dictionary, fragment_id: String) -> Dictionary:
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty() or not ACTIVE_STATUSES.has(str(exp.get("run_status", ""))):
		return {"ok": false, "message": "当前没有进行中的远征。"}
	var items: Dictionary = Data.items()
	if not items.has(fragment_id) or str(items[fragment_id].get("kind", "")) != "fragment":
		return {"ok": false, "message": "不是悖论碎片：" + fragment_id}
	var rewards: Array = exp.get("pending_rewards", [])
	var index := -1
	for i in range(rewards.size()):
		if str(rewards[i].get("kind", "")) == "fragment" and str(rewards[i].get("target_id", "")) == fragment_id and int(rewards[i].get("amount", 0)) > 0:
			index = i
			break
	if index < 0:
		return {"ok": false, "message": "待领奖励中没有该碎片（可能已经使用或已经带出）。"}
	rewards[index]["amount"] = int(rewards[index]["amount"]) - 1
	if int(rewards[index]["amount"]) <= 0:
		rewards.remove_at(index)
	exp["pending_rewards"] = rewards
	var defn: Dictionary = items[fragment_id]
	if not exp.get("temporary_modifiers") is Array:
		exp["temporary_modifiers"] = []
	for effect in (defn.get("effects", []) as Array):
		var mod: Dictionary = (effect as Dictionary).duplicate(true)
		mod["scope"] = "this_expedition"
		if not mod.has("source") or str(mod.get("source", "")).is_empty():
			mod["source"] = "paradox_fragment:" + fragment_id
		exp.temporary_modifiers.append(mod)
	if not exp.get("consumed_items") is Dictionary:
		exp["consumed_items"] = {}
	exp.consumed_items[fragment_id] = int(exp.consumed_items.get(fragment_id, 0)) + 1
	return {"ok": true, "message": "已使用 %s：仅本次远征有效，不会随结算带出。" % str(defn.get("name", fragment_id))}

## 只读预览：能否加工、需要什么。UI 在确认前调用它；取消不产生任何修改。
static func can_craft(state: Dictionary, recipe_id: String) -> Dictionary:
	var recipes: Dictionary = Data.recipes()
	if not recipes.has(recipe_id):
		return {"ok": false, "message": "未知配方。", "errors": ["未知配方"]}
	var recipe: Dictionary = recipes[recipe_id]
	var wh: Dictionary = state.get("warehouse", {})
	var errors: Array = []
	var fragment_id := str(recipe.get("fragment_id", ""))
	var have_fragment := int((wh.get("fragments", {}) as Dictionary).get(fragment_id, 0))
	if have_fragment < 1:
		errors.append("缺少碎片：%s" % fragment_id)
	for key in recipe.get("cost_resources", {}):
		var need := int(recipe.cost_resources[key])
		var have := int((wh.get("resources", {}) as Dictionary).get(key, 0))
		if have < need:
			errors.append("%s 不足：需要 %d，有 %d" % [str(key), need, have])
	return {"ok": errors.is_empty(), "errors": errors, "message": "；".join(errors) if not errors.is_empty() else "可以加工",
		"fragment_id": fragment_id, "cost_resources": recipe.get("cost_resources", {}), "output_item_id": str(recipe.get("output_item_id", ""))}

## 模拟铁匠铺加工：一次调用完成校验+扣碎片+扣资源+产出饰品；失败不修改任何状态。
static func craft_accessory(state: Dictionary, recipe_id: String) -> Dictionary:
	var preview := can_craft(state, recipe_id)
	if not bool(preview.get("ok", false)):
		return {"ok": false, "message": "加工失败：" + str(preview.get("message", ""))}
	var recipe: Dictionary = Data.recipes()[recipe_id]
	var wh: Dictionary = state.warehouse
	var fragment_id := str(recipe.get("fragment_id", ""))
	wh.fragments[fragment_id] = int(wh.fragments[fragment_id]) - 1
	for key in recipe.get("cost_resources", {}):
		wh.resources[key] = int(wh.resources[key]) - int(recipe.cost_resources[key])
	var output_id := str(recipe.get("output_item_id", ""))
	if not wh.get("accessories") is Dictionary:
		wh["accessories"] = {}
	wh.accessories[output_id] = int(wh.accessories.get(output_id, 0)) + 1
	return {"ok": true, "message": "加工完成：消耗 1 个 %s，获得 %s。" % [fragment_id, output_id]}

static func equip_accessory(state: Dictionary, target_id: String, accessory_id: String) -> Dictionary:
	var defn: Dictionary = Data.items().get(accessory_id, {})
	if str(defn.get("kind", "")) != "accessory":
		return {"ok": false, "message": "不是饰品：" + accessory_id}
	var wh: Dictionary = state.warehouse
	if int((wh.get("accessories", {}) as Dictionary).get(accessory_id, 0)) < 1:
		return {"ok": false, "message": "仓库里没有可装备的该饰品。"}
	if not state.get("equipped") is Dictionary:
		state["equipped"] = {}
	var list: Array = state.equipped.get(target_id, [])
	if list.has(accessory_id):
		return {"ok": false, "message": "该饰品已经装备在这个目标上。"}
	wh.accessories[accessory_id] = int(wh.accessories[accessory_id]) - 1
	list.append(accessory_id)
	state.equipped[target_id] = list
	return {"ok": true, "message": "已装备 %s → %s。" % [accessory_id, target_id]}

static func unequip_accessory(state: Dictionary, target_id: String, accessory_id: String) -> Dictionary:
	if not state.get("equipped") is Dictionary or not state.equipped.has(target_id):
		return {"ok": false, "message": "该目标没有装备。"}
	var list: Array = state.equipped[target_id]
	if not list.has(accessory_id):
		return {"ok": false, "message": "该目标没有装备这件饰品。"}
	list.erase(accessory_id)
	if list.is_empty():
		state.equipped.erase(target_id)
	else:
		state.equipped[target_id] = list
	var wh: Dictionary = state.warehouse
	wh.accessories[accessory_id] = int(wh.accessories.get(accessory_id, 0)) + 1
	return {"ok": true, "message": "已卸下 %s，放回仓库。" % accessory_id}

## 某目标当前装备的饰品效果列表（供战斗/展示读取；不复制物品）。
static func accessory_effects(state: Dictionary, target_id: String) -> Array:
	var out: Array = []
	var items: Dictionary = Data.items()
	for accessory_id in state.get("equipped", {}).get(target_id, []):
		for effect in items.get(accessory_id, {}).get("effects", []):
			out.append((effect as Dictionary).duplicate(true))
	return out
