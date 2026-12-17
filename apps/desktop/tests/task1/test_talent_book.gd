extends SceneTree
## T1-07（2.1 回执修复）：六系人才簿真实招募/委任/撤职，不再使用样例。
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _find_button(scene, text_part: String) -> Button:
	for node in scene.overlay_content.find_children("*", "Button", true, false):
		if str(node.text).contains(text_part):
			return node
	return null

func _find_label(scene, text_part: String) -> Label:
	for node in scene.overlay_content.find_children("*", "Label", true, false):
		if str(node.text).contains(text_part):
			return node
	return null

func _initialize() -> void:
	var scene = load("res://ui/main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	scene.game.act("new_game", {"enable_content_preview": true})
	var rich: Dictionary = scene.game.snapshot()
	rich.food = 200
	rich.wood = 100
	rich.ore = 50
	scene.game.import_snapshot(rich)
	scene._refresh()

	scene._open_overlay("人才", scene._fill_talents)
	await process_frame
	check(_find_label(scene, "尚未招募") != null, "未招募时显示尚未招募")
	check(_find_button(scene, "招募") != null, "有招募按钮")
	check(_find_button(scene, "等待核心接入") == null, "不再出现等待核心接入")

	# 六系均可招募
	for tid in ["steward", "general", "cook", "smith", "scholar", "scout"]:
		var recruit := _find_button(scene, "招募")
		check(recruit != null, "有招募按钮 " + tid)
		if recruit == null:
			break
		recruit.pressed.emit()
		await process_frame
		check(scene.game.view().talents.has(tid), "招募 " + tid)
	check(_find_button(scene, "招募") == null, "六系招募后无剩余招募按钮")

	# 委任：厨师 -> kitchen
	var assign_button := _find_button(scene, "委任：kitchen")
	check(assign_button != null, "厨师有委任按钮")
	if assign_button != null:
		assign_button.pressed.emit()
		await process_frame
	check(str(scene.game.view().talents.cook.get("assignment", "")) == "kitchen", "厨师委任生效")
	# 撤职
	var withdraw := _find_button(scene, "撤职")
	check(withdraw != null, "有撤职按钮")
	if withdraw != null:
		withdraw.pressed.emit()
		await process_frame
	check(str(scene.game.view().talents.cook.get("assignment", "")) == "", "撤职生效")

	# 招募失败会显示核心原因（重复招募）
	var fail_result: Dictionary = scene.game.act("recruit_talent", {"candidate_id": "steward"})
	check(fail_result.ok == false and not str(fail_result.message).is_empty(), "重复招募被拒并给出原因")

	print("TASK1-21 TALENT BOOK: %d checks, %d failures" % [checks, failures])
	scene.queue_free()
	await process_frame
	quit(1 if failures > 0 else 0)
