extends RefCounted
## DSH4 Phase 1 测试用脚本化战斗解析器（模拟，不是 DSH1 内核）。
## 按调用顺序决定胜负与伤亡；未指定则默认胜利、无伤亡。
const Mock = preload("res://tests/dsh4_mock_battle.gd")

var outcomes: Array = []            # 队列："win"/"lose"；为空则默认 win
var dead_by_call: Dictionary = {}   # 调用序号（1 起）-> 阵亡士兵 ID 数组
var injured_by_call: Dictionary = {}
var calls: int = 0
var requests: Array = []

func resolve(request: Dictionary) -> Dictionary:
	calls += 1
	requests.append(request)
	var won := true
	if not outcomes.is_empty():
		won = str(outcomes.pop_front()) == "win"
	var dead: Array = dead_by_call.get(calls, []) if dead_by_call.has(calls) else []
	var injured: Array = injured_by_call.get(calls, []) if injured_by_call.has(calls) else []
	return Mock.make_result(request, won, dead, injured)
