extends SceneTree
## DSH1 与 DSH6 公共样例对接测试（samples/battle_request_sample.json）。
## godot --headless --path apps/dungeon --script res://tests/dsh1_sample_test.gd

const Battle = preload("res://core/combat/battle_runner.gd")
const Contracts = preload("res://core/contracts/contracts.gd")
const SAMPLE_PATH := "res://tests/data/battle_request_sample.json"

var checks: int = 0
var failures: int = 0


func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		printerr("FAIL: " + label)


func _initialize() -> void:
	var text := FileAccess.get_file_as_string(SAMPLE_PATH)
	check(text != "", "读到公共样例")
	var parsed = JSON.parse_string(text)
	check(parsed is Dictionary, "样例是 JSON 对象")
	if not parsed is Dictionary:
		print("DSH1 SAMPLE: %d checks, %d failures" % [checks, failures])
		quit(1)
		return
	var request: Dictionary = parsed.get("request", {})
	var req_check: Dictionary = Contracts.validate_battle_request(request)
	check(req_check.ok, "公共样例满足 BattleRequest 契约")
	var result: Dictionary = Battle.simulate_battle(request)
	check(not result.is_empty(), "公共样例可模拟")
	if not result.is_empty():
		var res_check: Dictionary = Contracts.validate_battle_result(result)
		check(res_check.ok, "公共样例结果满足 BattleResult 契约")
		check(str(result.battle_id) == str(request.battle_id), "结果回显 battle_id")
		check(str(result.result) in ["win", "lose", "draw", "timeout"], "结果值合法")
		check(str(result.result) == "win", "样例中我方应以明显优势获胜")
		var dead: Array = result.dead_soldier_ids
		var injured: Array = result.injured_soldier_ids
		var overlap := false
		for sid in dead:
			if injured.has(sid):
				overlap = true
		check(not overlap, "样例中阵亡与负伤不重叠")
		check(dead.size() + injured.size() <= 10, "样例中伤亡不超过参战士兵数")
		check(result.get("events", []).size() > 0, "样例产生了事件流")
		# 同种子一致
		var again: Dictionary = Battle.simulate_battle(request)
		check(str(again) == str(result), "样例同种子结果一致")
		# 更换种子应仍合法（不要求不同结果）
		var req2: Dictionary = request.duplicate(true)
		req2.random_seed = 1
		var res2: Dictionary = Battle.simulate_battle(req2)
		check(not res2.is_empty() and Contracts.validate_battle_result(res2).ok, "更换种子仍合法")
	print("DSH1 SAMPLE: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
