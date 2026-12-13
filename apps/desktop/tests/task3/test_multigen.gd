extends SceneTree
## 任务3 T3-21（2.1）：多代模拟（两代各 240 月，共 480 月）。
## 只用公开 act/snapshot/view（经 simulator），不改 Kingdom、不注资。
## 运行：godot --headless --path apps/desktop --script res://tests/task3/test_multigen.gd

const Simulator = preload("res://tools/balance_lab/simulator.gd")
const Inherit = preload("res://core/content/inheritance_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var sim := Simulator.new()
	var h := Inherit.new()
	var gen1 := sim.run("steady_farm", "quarterly", 240, "gen1")
	check(int(gen1.months_run) == 240, "一代跑满 240 月")
	var final1: Dictionary = gen1.checkpoint.final
	var legacy := h.legacy_from({"food": int(final1.food), "wood": int(final1.wood), "ore": int(final1.ore)})
	check(int(legacy.food) <= 30 and int(legacy.wood) <= 20 and int(legacy.ore) <= 8, "遗产受 30/20/8 封顶")
	check(int(legacy.food) + int(legacy.wood) + int(legacy.ore) >= 0, "遗产非负")

	var gen2 := sim.run("steady_farm", "quarterly", 240, "gen2")
	check(int(gen2.months_run) == 240, "二代跑满 240 月")
	check(int(gen1.months_run) + int(gen2.months_run) == 480, "合计覆盖 480 游戏月")

	# 代际优势：二代开局可多出遗产资源（此处以静态核算表达，不改核心状态）
	var start_bonus := {"food": int(legacy.food), "wood": int(legacy.wood), "ore": int(legacy.ore)}
	check(int(start_bonus.food) >= 0, "二代开局粮食加成非负")

	# 收据幂等：同一父子局不能领两次
	var first := h.claim("gen1", "gen2", [], legacy)
	var again := h.claim("gen1", "gen2", [String(first.receipt)], legacy)
	check(first.ok and not again.ok, "二代收据只能领一次")

	# 记录落盘（experiments/task3）
	var out_dir := ProjectSettings.globalize_path("res://experiments/task3")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var record := {
		"generated": Time.get_datetime_string_from_system(),
		"fingerprint": sim.fingerprint(),
		"gen1": {"months": int(gen1.months_run), "checkpoint": gen1.checkpoint},
		"legacy": legacy,
		"gen2": {"months": int(gen2.months_run), "checkpoint": gen2.checkpoint, "start_bonus": start_bonus},
		"total_months": int(gen1.months_run) + int(gen2.months_run),
	}
	var file := FileAccess.open(out_dir + "/multigen.json", FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(record, "  "))
		file.close()
	check(FileAccess.file_exists(out_dir + "/multigen.json"), "多代记录已写入")

	print("T3-21 multigen: %d checks, %d failures (fingerprint %s)" % [checks, failures, sim.fingerprint().substr(0, 16)])
	quit(1 if failures > 0 else 0)
