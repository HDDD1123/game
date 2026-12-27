extends Control
## 地下城独立测试版 D0.9 —— 最小可运行 UI（DSH6 占位界面；DSH5 正式界面交付后替换）。
## 正常开局：normal_starter.json（无需注资）；测试预设走「调试预设」区，明确标记。
## 逻辑全部在 core/ 里，这里只调用 ExpeditionService / SaveStore / Presets。
const Presets = preload("res://core/integration/presets.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const SaveStore = preload("res://core/persistence/save_store.gd")
const Progression = preload("res://core/integration/progression.gd")
const Data = preload("res://core/integration/data_loader.gd")

var state: Dictionary = {}
var store = SaveStore.new()
var status_label: Label
var army_label: Label
var info_label: Label
var log_view: TextEdit
var buttons: Dictionary = {}
var preset_option: OptionButton
var log_lines: Array = []

func _ready() -> void:
	_build_ui()
	var loaded: Dictionary = store.load_game()
	if bool(loaded.get("ok", false)):
		state = loaded.state
		_log("已读取上次存档：" + str(loaded.message))
	else:
		state = Presets.normal_starter()
		_log("正常开局（无需注资）：10 名成年民兵、1 名人才、补给充足。" + str(loaded.get("message", "")))
	_refresh()

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color("eef1ea")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	margin.add_child(root)
	var title := Label.new()
	title.text = "桌面王国 · 地下城独立测试版 D0.9（Dungeon Prototype D0.9）"
	title.add_theme_font_size_override("font_size", 20)
	root.add_child(title)
	var note := Label.new()
	note.text = "战斗为临时模拟适配器（DSH6 占位，PROVISIONAL）；正式自走棋战斗内核由 DSH1 交付后替换。状态与结算按公共契约 v1。"
	note.add_theme_font_size_override("font_size", 12)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(note)
	status_label = _label(root)
	status_label.add_theme_font_size_override("font_size", 15)
	army_label = _label(root)
	info_label = _label(root)
	var row := HFlowContainer.new()
	root.add_child(row)
	buttons["start_manual"] = _button(row, "开始远征（手动）", func(): _start_expedition("manual"))
	buttons["start_auto"] = _button(row, "开始远征（自动）", func(): _start_expedition("auto"))
	buttons["next"] = _button(row, "进行下一关", _run_next)
	buttons["pause"] = _button(row, "暂停", _pause)
	buttons["resume"] = _button(row, "继续", _resume)
	buttons["retreat"] = _button(row, "撤退", _retreat)
	buttons["settle"] = _button(row, "结算", _settle)
	var row2 := HFlowContainer.new()
	root.add_child(row2)
	buttons["save"] = _button(row2, "保存", _save)
	buttons["load"] = _button(row2, "读取", _load)
	buttons["reset"] = _button(row2, "重置为正常开局", _reset_normal)
	var dbg_label := Label.new()
	dbg_label.text = "测试预设（调试用，非正常开局）："
	root.add_child(dbg_label)
	var row3 := HFlowContainer.new()
	root.add_child(row3)
	preset_option = OptionButton.new()
	for entry in Presets.list_basic():
		preset_option.add_item(str(entry.get("label", entry.get("preset_id", ""))))
		preset_option.set_item_metadata(preset_option.item_count - 1, str(entry.get("preset_id", "")))
	row3.add_child(preset_option)
	_button(row3, "加载预设（调试）", _load_preset)
	_button(row3, "加工饰品（第一张配方）", _craft)
	log_view = TextEdit.new()
	log_view.editable = false
	log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_view.custom_minimum_size = Vector2(0, 220)
	root.add_child(log_view)

func _label(parent: Control) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _log(text: String) -> void:
	log_lines.append(text)
	if log_lines.size() > 200:
		log_lines = log_lines.slice(log_lines.size() - 200)
	if log_view != null:
		log_view.text = "\n".join(log_lines)
		log_view.scroll_vertical = log_view.get_line_count()

func _refresh() -> void:
	if status_label == null:
		return
	var wh: Dictionary = state.get("warehouse", {})
	var res: Dictionary = wh.get("resources", {})
	var soldiers: Dictionary = state.get("soldiers", {})
	var alive := 0
	var adult_healthy := 0
	for sid in soldiers:
		if bool(soldiers[sid].get("is_alive", false)):
			alive += 1
			if str(soldiers[sid].get("age_stage", "")) == "adult" and str(soldiers[sid].get("health_status", "")) == "healthy":
				adult_healthy += 1
	status_label.text = "王国 %s · 第 %s 代 · 粮 %d 木 %d 矿 %d · 存活 %d（可出征成年人 %d）· 兵站经验 %d" % [str(state.get("kingdom_id", "")), str(state.get("generation_id", "")), int(res.get("food", 0)), int(res.get("wood", 0)), int(res.get("ore", 0)), alive, adult_healthy, int(state.get("barracks", {}).get("experience", 0))]
	var exp: Dictionary = state.get("expedition", {})
	if exp.is_empty():
		army_label.text = "远征：无。"
		info_label.text = "地下城进度：" + _progress_text()
	else:
		var party_desc: Array = []
		for squad in exp.get("current_party", []):
			party_desc.append("%s 存活%d/%d 伤%d 亡%d" % [str(squad.get("squad_id", "")), int(squad.get("alive_count", 0)), int(squad.get("initial_count", 0)), int(squad.get("injured_count", 0)), int(squad.get("dead_count", 0))])
		army_label.text = "远征 %s · %s · %s · 当前第 %d 关 / 最高 %d 关 · 状态 %s · 剩余补给 %s" % [str(exp.get("expedition_id", "")), str(exp.get("mode", "")), "自动" if str(exp.get("control_mode", "")) == "auto" else "手动", int(exp.get("current_stage", 1)), int(exp.get("highest_stage", 1)), str(exp.get("run_status", "")), str(exp.get("remaining_supplies", {}))]
		info_label.text = "小队：" + "；".join(party_desc) + "\n地下城进度：" + _progress_text()
	var status := str(exp.get("run_status", ""))
	var active: bool = ["in_progress", "paused", "in_battle", "awaiting_choice"].has(status)
	buttons["start_manual"].disabled = active
	buttons["start_auto"].disabled = active
	buttons["next"].disabled = status != "in_progress"
	buttons["pause"].disabled = status != "in_progress"
	buttons["resume"].disabled = status != "paused"
	buttons["retreat"].disabled = not ["in_progress", "paused"].has(status)
	buttons["settle"].disabled = not ["cleared", "ended", "retreated", "defeated", "wiped"].has(status)

func _progress_text() -> String:
	var parts: Array = []
	for dungeon_id in state.get("dungeon_progress", {}):
		var entry: Dictionary = state.dungeon_progress[dungeon_id]
		parts.append("%s 已通关 %d 关，哨站 %s" % [str(dungeon_id), int(entry.get("highest_cleared", 0)), str(entry.get("checkpoints", []))])
	return "；".join(parts) if not parts.is_empty() else "尚未通关。"

func _autosave() -> void:
	var saved: Dictionary = store.save_game(state)
	if not bool(saved.get("ok", false)):
		_log("自动保存失败：" + str(saved.get("message", "")))

func _start_expedition(control: String) -> void:
	var options := {"control_mode": control, "supplies": {"food": 12}, "random_seed": 20261227}
	var request: Dictionary = ExpeditionService.build_default_request(state, options)
	var result: Dictionary = ExpeditionService.start(state, request)
	_log(str(result.get("message", "")))
	if bool(result.get("ok", false)):
		_autosave()
	_refresh()

func _run_next() -> void:
	var result: Dictionary = ExpeditionService.run_stage(state)
	_log(str(result.get("message", "")))
	if result.has("result") and result.result is Dictionary:
		for line in result.result.get("event_log", []):
			_log("  " + str(line))
	_autosave()
	_refresh()

func _pause() -> void:
	_log(str(ExpeditionService.pause(state).get("message", "")))
	_autosave()
	_refresh()

func _resume() -> void:
	_log(str(ExpeditionService.resume(state).get("message", "")))
	_autosave()
	_refresh()

func _retreat() -> void:
	_log(str(ExpeditionService.retreat(state).get("message", "")))
	_autosave()
	_refresh()

func _settle() -> void:
	var result: Dictionary = ExpeditionService.settle(state)
	_log(str(result.get("message", "")))
	var full: Dictionary = result.get("result", {})
	if not full.is_empty():
		_log("结算：结果 %s，资源 %s，材料 %s，碎片 %s，士兵经验 %s，兵站经验 %d" % [str(full.get("result", "")), str(full.get("earned_resources", {})), str(full.get("earned_materials", {})), str(full.get("earned_fragments", {})), str(full.get("soldier_experience", {})), int(full.get("barracks_experience", 0))])
	_autosave()
	_refresh()

func _save() -> void:
	var saved: Dictionary = store.save_game(state)
	_log(str(saved.get("message", "")))

func _load() -> void:
	var loaded: Dictionary = store.load_game()
	if bool(loaded.get("ok", false)):
		state = loaded.state
		_log("已读取存档。" + (" 发现可用的 .bak 备份。" if bool(loaded.get("backup_available", false)) else ""))
	else:
		_log("读取失败：" + str(loaded.get("message", "")) + ("（有备份可用）" if bool(loaded.get("backup_available", false)) else ""))
	_refresh()

func _reset_normal() -> void:
	state = Presets.normal_starter()
	_log("已重置为正常开局（未写入磁盘，点保存才覆盖存档）。")
	_refresh()

func _load_preset() -> void:
	var i := preset_option.selected
	if i < 0:
		return
	var preset_id := str(preset_option.get_item_metadata(i))
	var preset: Dictionary = Data.preset(preset_id)
	if preset.is_empty():
		_log("预设数据缺失：" + preset_id)
		return
	state = Presets.build_state(preset)
	_log("已加载调试预设：" + str(preset.get("label", preset_id)) + "（调试用，非正常开局）")
	_refresh()

func _craft() -> void:
	var recipes: Dictionary = Data.recipes()
	var first := ""
	for rid in recipes:
		first = str(rid)
		break
	if first.is_empty():
		return
	var result: Dictionary = Progression.craft_accessory(state, first)
	_log(str(result.get("message", "")))
	_autosave()
	_refresh()
