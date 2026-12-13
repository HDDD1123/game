extends SceneTree
## T1-05（2.1）：研究入口按内容目录呈现五树 24 节点，旧 9 节点可解锁，新 15 节点为预览并禁用。
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var scene = load("res://ui/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame

	scene._open_skills()
	await process_frame
	check(scene.skill_rows.size() == 24, "五树共 24 行")
	check(scene.skill_headers.size() == 5, "五个树标题")
	for tree_id in ["farm", "housing", "forge", "trading_post", "outpost_camp"]:
		check(scene.skill_headers.has(tree_id), "标题存在: " + tree_id)

	# 旧节点：显示成本与前置，可解锁
	var tools: Dictionary = scene.skill_rows["farm_tools"]
	check(tools.button.disabled == false, "旧节点初始可解锁")
	check(str(tools.label.text).contains("成本 1 点"), "显示成本")
	check(str(tools.label.text).contains("前置: 无"), "显示前置")
	check(str(tools.label.text).contains("每批粮 +2"), "显示效果")

	# 新节点：预览禁用
	var granary: Dictionary = scene.skill_rows["farm_granary_plan"]
	check(granary.button.disabled, "新节点禁用")
	check(str(granary.label.text).contains("预览：等待内容命令"), "新节点标预览")
	var trade: Dictionary = scene.skill_rows["trade_haggle"]
	check(trade.button.disabled, "商栈节点禁用")
	check(scene.skill_headers["trading_post"].text.contains("预览内容"), "商栈树标预览")

	# 解锁旧节点后即时更新
	tools.button.pressed.emit()
	await process_frame
	check(str(scene.skill_rows["farm_tools"].label.text).contains("已解锁"), "解锁后显示已解锁")
	check(scene.skill_rows["farm_tools"].button.disabled, "解锁后按钮禁用")

	print("TASK1-21 RESEARCH TREE: %d checks, %d failures" % [checks, failures])
	scene.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
