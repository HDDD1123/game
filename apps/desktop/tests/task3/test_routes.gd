extends SceneTree
## 任务3 T3-01（2.1）：路线依赖图测试。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_routes.gd

const RouteGraph = preload("res://core/content/route_graph.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _codes(result: Dictionary) -> Array:
	var codes := []
	for error in result.get("errors", []):
		codes.append(String((error as Dictionary).get("code", "")))
	return codes

func _initialize() -> void:
	var graph := RouteGraph.new()
	var valid := graph.validate()
	check(valid.ok, "默认路线图校验通过: %s" % str(_codes(valid)))
	check(valid.stats.routes == 2, "两条路线")
	check(valid.stats.stages == 6, "两线各三段，共 6 段")
	check(valid.stats.cross_route_edges == 1, "一条跨线依赖（废墟→商栈）")
	check(valid.stage_order.size() == 6, "拓扑序覆盖全部阶段")

	# 顺序约束：B1 必须先于 A1（矿石来源），A1 先于 A2，B2 先于 B3
	var index_of := func(id: String) -> int:
		return valid.stage_order.find(id)
	check(index_of.call("B1_clear_ruins") < index_of.call("A1_trade_post"), "B1 在 A1 之前")
	check(index_of.call("A1_trade_post") < index_of.call("A2_drought_buffer"), "A1 在 A2 之前")
	check(index_of.call("A2_drought_buffer") < index_of.call("A3_caravan"), "A2 在 A3 之前")
	check(index_of.call("B1_clear_ruins") < index_of.call("B2_outpost"), "B1 在 B2 之前")
	check(index_of.call("B2_outpost") < index_of.call("B3_three_months"), "B2 在 B3 之前")

	var data := graph.routes()
	check(not data.is_empty(), "路线文件可读")

	# 坏 fixture 1：阶段成环
	var cyclic: Dictionary = data.duplicate(true)
	cyclic.routes[0].stages[0].requires_stages = ["A3_caravan"]
	check(_codes(graph.validate_data(cyclic)).has("E_CYCLE"), "阶段环被拒绝")

	# 坏 fixture 2：引用不存在的建筑
	var bad_ref: Dictionary = data.duplicate(true)
	bad_ref.routes[0].stages[0].requires_content.buildings = ["not_a_building"]
	check(_codes(graph.validate_data(bad_ref)).has("E_UNKNOWN_REF"), "未知建筑被拒绝")

	# 坏 fixture 3：未知技能节点
	var bad_skill: Dictionary = data.duplicate(true)
	bad_skill.routes[0].stages[2].requires_content.skills = ["no_such_skill"]
	check(_codes(graph.validate_data(bad_skill)).has("E_UNKNOWN_REF"), "未知技能被拒绝")

	# 坏 fixture 4：第一段缺首源
	var no_source: Dictionary = data.duplicate(true)
	no_source.routes[1].stages[0].first_sources = {}
	check(_codes(graph.validate_data(no_source)).has("E_FIRST_SOURCE"), "缺少首源被拒绝")

	# 坏 fixture 5：每线必须三段
	var two_stage: Dictionary = data.duplicate(true)
	two_stage.routes[0].stages.pop_back()
	check(_codes(graph.validate_data(two_stage)).has("E_ROUTE_STAGES"), "段数不足被拒绝")

	# 坏 fixture 6：跨线依赖写进同一条路线
	var same_route: Dictionary = data.duplicate(true)
	same_route.cross_route_dependencies[0].from = "A1_trade_post"
	check(_codes(graph.validate_data(same_route)).has("E_CROSS_ROUTE_SAME"), "同线依赖不算跨线")

	print("T3-01 routes: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
