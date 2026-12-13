extends RefCounted
## 任务3 T3-01（2.1）：路线依赖图与可达性校验。
## 只读 res://data/content/routes.json + catalog.json，不修改 Kingdom、不写文件、不随机。
## 校验目标：两线各三段目标、首源可查、内容引用有效、阶段图无环、跨线依赖不构成循环。

const ROUTES_PATH := "res://data/content/routes.json"
const Catalog = preload("res://core/content/content_catalog.gd")

var _routes_cache: Dictionary = {}

func routes() -> Dictionary:
	if _routes_cache.is_empty():
		var file := FileAccess.open(ROUTES_PATH, FileAccess.READ)
		if file == null:
			return {}
		var parsed = JSON.parse_string(file.get_as_text())
		file.close()
		if typeof(parsed) != TYPE_DICTIONARY:
			return {}
		_routes_cache = parsed
	return _routes_cache.duplicate(true)

func catalog_index() -> Dictionary:
	var catalog := Catalog.new().catalog()
	var buildings := {}
	var skills := {}
	for building in catalog.get("buildings", []):
		buildings[String((building as Dictionary).get("id", ""))] = true
	for tree_id in catalog.get("skills", {}).get("trees", {}):
		for node in catalog.skills.trees[tree_id].get("nodes", []):
			skills[String((node as Dictionary).get("id", ""))] = true
	var talents := {}
	for talent in catalog.get("talents", []):
		talents[String((talent as Dictionary).get("id", ""))] = true
	return {"buildings": buildings, "skills": skills, "talents": talents}

## 返回 {ok, errors:[{code,path,detail}], stats, stage_order:[...]}
func validate() -> Dictionary:
	return validate_data(routes())

## 校验任意路线数据（测试注入坏 fixture 用）
func validate_data(data: Dictionary) -> Dictionary:
	var errors: Array = []
	if data.is_empty():
		return {"ok": false, "errors": [{"code": "E_ROUTES_UNREADABLE", "path": ROUTES_PATH, "detail": "路线文件缺失或不是 JSON 对象"}], "stats": {}, "stage_order": []}
	var index := catalog_index()
	var stage_ids := {}
	var stage_index := {}
	var route_ids := {}
	for route in data.get("routes", []):
		var route_id := String((route as Dictionary).get("id", ""))
		if route_id.is_empty():
			errors.append(_err("E_MISSING_FIELD", "routes[]", "路线缺少 id"))
			continue
		if route_ids.has(route_id):
			errors.append(_err("E_DUP_ID", "routes", "重复路线 id: %s" % route_id))
		route_ids[route_id] = true
		var stages = route.get("stages", [])
		if typeof(stages) != TYPE_ARRAY or (stages as Array).size() != 3:
			errors.append(_err("E_ROUTE_STAGES", "routes." + route_id, "每条路线必须恰好三段目标"))
			continue
		for position in (stages as Array).size():
			var stage = stages[position]
			var path := "routes.%s.stages[%d]" % [route_id, position]
			var stage_id := String((stage as Dictionary).get("id", ""))
			if stage_id.is_empty():
				errors.append(_err("E_MISSING_FIELD", path, "阶段缺少 id"))
				continue
			if stage_ids.has(stage_id):
				errors.append(_err("E_DUP_ID", path, "重复阶段 id: %s" % stage_id))
			stage_ids[stage_id] = true
			stage_index[stage_id] = {"route": route_id, "position": position, "stage": stage}
			_validate_stage(stage, path, index, errors)
	# 把跨线依赖也当作真实前置边，参与拓扑排序与成环检测
	var dep_map := {}
	for stage_id in stage_index:
		dep_map[stage_id] = []
		for prerequisite in (stage_index[stage_id].stage.get("requires_stages", []) as Array):
			dep_map[stage_id].append(String(prerequisite))
	for dep in data.get("cross_route_dependencies", []):
		var from_id0 := String((dep as Dictionary).get("from", ""))
		var to_id0 := String((dep as Dictionary).get("to", ""))
		if dep_map.has(to_id0) and not dep_map[to_id0].has(from_id0):
			dep_map[to_id0].append(from_id0)
	var stage_order := _topological_order(stage_index, dep_map, errors)
	for dep in data.get("cross_route_dependencies", []):
		var from_id := String((dep as Dictionary).get("from", ""))
		var to_id := String((dep as Dictionary).get("to", ""))
		if not stage_ids.has(from_id) or not stage_ids.has(to_id):
			errors.append(_err("E_UNKNOWN_REF", "cross_route_dependencies", "跨线依赖引用了未知阶段: %s -> %s" % [from_id, to_id]))
		elif not stage_index.has(from_id) or not stage_index.has(to_id):
			errors.append(_err("E_UNKNOWN_REF", "cross_route_dependencies", "跨线依赖阶段不在本表"))
		elif stage_index[from_id].route == stage_index[to_id].route:
			errors.append(_err("E_CROSS_ROUTE_SAME", "cross_route_dependencies", "跨线依赖不能在同一路线内: %s -> %s" % [from_id, to_id]))
	if not stage_order.ok:
		errors.append_array(stage_order.errors)
	# 首源必须可查：每条路线第一段必须声明至少一条首源
	for route in data.get("routes", []):
		var stages = (route as Dictionary).get("stages", [])
		if typeof(stages) == TYPE_ARRAY and not (stages as Array).is_empty():
			var first: Dictionary = stages[0]
			var sources = first.get("first_sources", {})
			if typeof(sources) != TYPE_DICTIONARY or (sources as Dictionary).is_empty():
				errors.append(_err("E_FIRST_SOURCE", "routes.%s" % str(route.get("id", "")), "第一段缺少 first_sources"))
	var stats := {
		"routes": route_ids.size(),
		"stages": stage_ids.size(),
		"cross_route_edges": (data.get("cross_route_dependencies", []) as Array).size(),
	}
	return {"ok": errors.is_empty(), "errors": errors, "stats": stats, "stage_order": stage_order.order}

func _validate_stage(stage: Dictionary, path: String, index: Dictionary, errors: Array) -> void:
	for field in ["name", "goal", "requires_stages", "requires_content", "first_sources"]:
		if not stage.has(field):
			errors.append(_err("E_MISSING_FIELD", path, "缺少字段: %s" % field))
	var content: Dictionary = stage.get("requires_content", {})
	if typeof(content) == TYPE_DICTIONARY:
		for building in content.get("buildings", []):
			if not index.buildings.has(String(building)):
				errors.append(_err("E_UNKNOWN_REF", path + ".buildings", "未知建筑: %s" % str(building)))
		for skill in content.get("skills", []):
			if not index.skills.has(String(skill)):
				errors.append(_err("E_UNKNOWN_REF", path + ".skills", "未知技能节点: %s" % str(skill)))
		for talent in content.get("talents", []):
			if not index.talents.has(String(talent)):
				errors.append(_err("E_UNKNOWN_REF", path + ".talents", "未知人才: %s" % str(talent)))

func _topological_order(stage_index: Dictionary, dep_map: Dictionary, errors: Array) -> Dictionary:
	var state := {}
	var order: Array = []
	var failed := false
	for stage_id in stage_index:
		_visit(stage_id, dep_map, state, order, errors)
		if not errors.is_empty():
			failed = true
			break
	return {"ok": not failed, "order": order, "errors": [] if not failed else []}

func _visit(stage_id: String, dep_map: Dictionary, state: Dictionary, order: Array, errors: Array) -> void:
	if not dep_map.has(stage_id):
		errors.append(_err("E_UNKNOWN_REF", "requires_stages", "未知阶段: %s" % stage_id))
		return
	match int(state.get(stage_id, 0)):
		1:
			errors.append(_err("E_CYCLE", "stages", "阶段依赖存在环: %s" % stage_id))
			return
		2:
			return
	state[stage_id] = 1
	for prerequisite in (dep_map.get(stage_id, []) as Array):
		_visit(String(prerequisite), dep_map, state, order, errors)
	state[stage_id] = 2
	order.append(stage_id)

func _err(code: String, path: String, detail: String) -> Dictionary:
	return {"code": code, "path": path, "detail": detail}
