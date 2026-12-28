extends SceneTree
## DSH1 批量模拟：1000 场，检查死循环、重复死亡、同种子一致性与契约合法性。
## godot --headless --path apps/dungeon --script res://tests/dsh1_combat_batch.gd

const Battle = preload("res://core/combat/battle_runner.gd")
const Contracts = preload("res://core/contracts/contracts.gd")

var checks: int = 0
var failures: int = 0


func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		printerr("FAIL: " + label)


func _lcg(state: int) -> int:
	return (state * 1103515245 + 12345) & 0x7fffffff


func _make_request(index: int, seed_value: int) -> Dictionary:
	var rng = RandomNumberGenerator.new()
	rng.seed = seed_value
	var friendly: Array = []
	var enemy: Array = []
	var profs := ["u_militia", "u_archer", "u_healer", "u_shield"]
	var count := 1 + (index % 4)
	for i in range(count):
		var n := 1 + rng.randi_range(0, 5)
		var ids: Array = []
		for k in range(n):
			ids.append("soldier_s_%04d_%d_%d" % [index, i, k])
		var range_val := 3 if (i % 4) == 1 else 1
		var skills: Array = []
		if (i % 4) == 2:
			skills.append({"skill_id": "skill_heal_%d" % i, "targeting": "lowest_hp_ally", "cooldown_ms": 1000,
				"effects": [{"type": "heal", "amount": 6}]})
		friendly.append({"unit_id": "u_f_%d_%d" % [index, i], "squad_id": "squad_f_%d_%d" % [index, i],
			"profession_id": profs[i % profs.size()], "count": n, "soldier_ids": ids,
			"stats": {"hp": 20 + rng.randi_range(0, 30), "attack": 2 + rng.randi_range(0, 8),
				"defense": rng.randi_range(0, 4), "speed": 1 + rng.randi_range(0, 4), "attack_range": range_val,
				"crit_chance": 0.1, "dodge_chance": 0.05},
			"skills": skills})
	var ecount := 1 + (index % 3)
	for i in range(ecount):
		var n2 := 1 + rng.randi_range(0, 4)
		enemy.append({"unit_id": "u_e_%d_%d" % [index, i], "count": n2,
			"stats": {"hp": 15 + rng.randi_range(0, 30), "attack": 2 + rng.randi_range(0, 7),
				"defense": rng.randi_range(0, 3), "speed": 1 + rng.randi_range(0, 3), "attack_range": 1}})
	return {"battle_id": "battle_batch_%04d" % index, "expedition_id": "exp_batch",
		"stage_id": "stage_batch", "friendly_units": friendly, "enemy_units": enemy,
		"formation": {"positions": {}}, "battlefield_config": {"width": 8, "height": 4, "max_time_ms": 30000},
		"active_modifiers": [], "random_seed": seed_value}


func _initialize() -> void:
	var state := 20261228
	var deterministic_checked := 0
	var wins := 0
	var loses := 0
	var draws := 0
	var timeouts := 0
	for index in range(1000):
		state = _lcg(state)
		var seed_value := state & 0x7fffffff
		var request := _make_request(index, seed_value)
		var start_ms := Time.get_ticks_msec()
		var result := Battle.simulate_battle(request)
		var elapsed_real := Time.get_ticks_msec() - start_ms
		if result.is_empty():
			failures += 1
			printerr("FAIL: batch %d empty result" % index)
			continue
		checks += 1
		var valid: Dictionary = Contracts.validate_battle_result(result)
		if not valid.ok:
			failures += 1
			printerr("FAIL: batch %d contract: %s" % [index, str(valid.errors)])
		if elapsed_real > 5000:
			failures += 1
			printerr("FAIL: batch %d too slow: %d ms" % [index, elapsed_real])
		var match_result := str(result.get("result", ""))
		if match_result == "win":
			wins += 1
		elif match_result == "lose":
			loses += 1
		elif match_result == "draw":
			draws += 1
		elif match_result == "timeout":
			timeouts += 1
		if int(result.get("duration", 0)) > 31:
			failures += 1
			printerr("FAIL: batch %d duration over max: %d" % [index, int(result.duration)])
		# 重复死亡：同一 uid 的 death 事件最多一次
		var death_seen := {}
		for ev in result.get("events", []):
			if str(ev.get("type", "")) == "death":
				var uid := int(ev.get("uid", 0))
				if death_seen.has(uid):
					failures += 1
					printerr("FAIL: batch %d duplicate death uid %d" % [index, uid])
				death_seen[uid] = true
		# 阵亡/负伤不重叠、不重复
		var seen := {}
		for sid in result.get("dead_soldier_ids", []):
			if seen.has(sid):
				failures += 1
				printerr("FAIL: batch %d duplicate dead id %s" % [index, str(sid)])
			seen[sid] = true
		for sid in result.get("injured_soldier_ids", []):
			if seen.has(sid):
				failures += 1
				printerr("FAIL: batch %d dead/injured overlap %s" % [index, str(sid)])
			seen[sid] = true
		# 第 0/250/500/750 场验证确定性
		if index % 250 == 0:
			var again := Battle.simulate_battle(request)
			deterministic_checked += 1
			if str(result) != str(again):
				failures += 1
				printerr("FAIL: batch %d not deterministic" % index)
	print("DSH1 COMBAT BATCH: %d checks, %d failures | win=%d lose=%d draw=%d timeout=%d deterministic=%d" % [
		checks, failures, wins, loses, draws, timeouts, deterministic_checked])
	quit(1 if failures > 0 else 0)
