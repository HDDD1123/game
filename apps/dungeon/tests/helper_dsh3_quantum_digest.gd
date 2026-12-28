extends SceneTree
## 非汇总辅助探针：每个新进程运行同一组 80 次“敌方薛定谔受击”输入并打印序列。
## 供交付报告做跨进程复现对照；不计入 run_dsh3_tests.ps1 的 5 个自动套件。
const Runtime = preload("res://core/enemies/enemy_runtime.gd")

func _initialize() -> void:
	var r: Variant = Runtime.new(20261228)
	var enemies: Array = r.add_enemy("enemy_ironback", 1, {"paradox_ids": ["paradox_schrodinger"]})
	var ally: String = r.add_ally({"stats": {"hp": 10000, "attack": 0, "speed": 1}})
	var target: String = str(enemies[0])
	r.actors[target]["max_hp"] = 100000000
	r.actors[target]["hp"] = 100000000
	var sequence: Array = []
	for i in range(80):
		var res: Dictionary = r._deal_damage(ally, target, 10, "magic", [], "probe_quantum", "probe")
		sequence.append(str(int(res.event.final)))
	print("DSH3_QUANTUM_SEQUENCE=" + ",".join(sequence))
	quit(0)
