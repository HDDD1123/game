extends Control
## 桌面王国 v0.4：底部街景 + 农田手动收获 + 建筑技能树。
## 规则全部在 core/；本脚本只负责窗口、面板与按钮接线。
const Kingdom = preload("res://core/kingdom.gd")
const SaveStore = preload("res://core/save_store.gd")

const WINDOW_CONFIG := "user://window-config.json"
const NORMAL_MIN := Vector2i(640, 420)
const NORMAL_DEFAULT := Vector2i(1000, 640)
const STREET_HEIGHT := 280

var session = preload("res://runtime/session_controller.gd").new()
var preferences = preload("res://platform/settings/settings_store.gd").new()
var catalog = preload("res://core/content/content_catalog.gd").new()
var history = preload("res://platform/narrative/history_renderer.gd").new()
var guide = preload("res://ui/onboarding/onboarding_model.gd").new()
var auto_button: Button
var events_button: Button
var journey_button: Button
var game = Kingdom.new()
var saves = SaveStore.new()
var _save_wired := false

func _wire_save_store() -> void:
	if _save_wired:
		return
	_save_wired = true
	game.save_store = saves
# 验证脚本可注入临时配置路径，不覆盖玩家的窗口偏好。
var window_config_path := WINDOW_CONFIG
var normal_size := NORMAL_DEFAULT
var panel_restore_rect := Rect2i()
var content_margin: MarginContainer

# 普通管理视图（004B 起保留）
var stats: Label
var economy: Label
var forecast_label: Label
var message: Label
var event_label: Label
var next_button: Button
var accept_button: Button
var reject_button: Button
var housing_button: Button
var farm_button: Button
var forge_button: Button
var dispatch_button: Button
var troops: SpinBox
var site: OptionButton
var mode: OptionButton
var expedition_label: Label
var details: RichTextLabel
var displayed_event_id: String = ""

# 街景
var normal_root: VBoxContainer
var street_root: VBoxContainer
var info_label: Label
var journey_label: Label
var info_secondary: Label
var street_notice: Label
var street_next_button: Button
var harvest_button: Button
var street_events: HFlowContainer
var street_event_label: Label
var street_accept_button: Button
var street_reject_button: Button
var street_housing_button: Button
var street_row: HBoxContainer
var slot_buttons: Array = []
var slots: Array = []
var detail_panel: PanelContainer
var detail_label: RichTextLabel
var detail_actions: HBoxContainer
var skill_panel: PanelContainer
var skill_content: VBoxContainer
var skill_headers: Dictionary = {}
var skill_rows: Dictionary = {}
var overlay_panel: PanelContainer
var overlay_title: Label
var overlay_content: VBoxContainer
var detail_harvest_button: Button
var detail_assist_button: Button
var detail_research_button: Button
var detail_upgrade_button: Button
var detail_build_button: Button
var detail_buy_button: Button
var detail_sell_button: Button
var detail_garrison_add_button: Button
var detail_garrison_remove_button: Button
var pin_check: CheckButton
var street_toggle_button: Button
var close_dialog: ConfirmationDialog
var street_mode := true
var selected_slot := ""
var _catalog: Dictionary = {}

func _ready() -> void:
	_wire_save_store()
	var palette := Theme.new()
	palette.default_font_size = 15
	palette.set_color("font_color", "Label", Color("263b31"))
	palette.set_color("default_color", "RichTextLabel", Color("263b31"))
	palette.set_color("font_color", "CheckButton", Color("263b31"))
	palette.set_color("font_hover_color", "CheckButton", Color("263b31"))
	theme = palette
	_apply_font_scale(preferences.load_preferences().preferences.font_scale)

	var win := get_window()
	win.title = "桌面王国 · 2.1 预览"
	win.min_size = NORMAL_MIN
	get_tree().auto_accept_quit = false
	win.close_requested.connect(_request_close)
	win.focus_entered.connect(_clamp_window)

	var margin := MarginContainer.new()
	content_margin = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	add_child(margin)

	normal_root = VBoxContainer.new()
	normal_root.add_theme_constant_override("separation", 6)
	margin.add_child(normal_root)

	street_root = VBoxContainer.new()
	street_root.add_theme_constant_override("separation", 2)
	margin.add_child(street_root)

	_load_slots()
	_build_normal()
	_build_street()
	_build_detail()
	_build_skill_panel()
	_build_close_dialog()
	_build_overlay()
	resized.connect(_layout_panels)
	resized.connect(func(): _refresh.call_deferred())
	add_child(session)
	session.attach_game(game)
	session.state_changed.connect(_refresh)
	_apply_window_config()
	# 整合修正：旧 window-config 可能越界，首帧后夹一次。
	call_deferred("_clamp_window")
	var startup = preload("res://platform/bootstrap/startup_service.gd").new()
	var resources: Dictionary = startup.check_resources()
	if not resources.ok:
		message.text = resources.message
	_apply_start_action()
	_refresh()

## 首屏传来的入口动作：新建（2.1/基础）或继续上次游戏。
func _apply_start_action() -> void:
	if not get_tree().has_meta("start_action"):
		return
	var action = get_tree().get_meta("start_action")
	get_tree().remove_meta("start_action")
	if not action is Dictionary:
		return
	var kind := str(action.get("action", ""))
	if kind == "new":
		var preview := bool(action.get("preview", false))
		game.act("new_game", {"enable_content_preview": preview})
		message.text = "新王国已开始。" + ("2.1 内容已启用。" if preview else "基础模式。")
	elif kind == "continue":
		var result: Dictionary = saves.load_game(game)
		_show_save_result(result)
		if not bool(result.get("ok", false)):
			message.text = "继续失败：" + str(result.get("message", "")) + "（原存档保持不变）"

# ---------- 普通管理视图 ----------
func _build_normal() -> void:
	var toolbar := HFlowContainer.new()
	normal_root.add_child(toolbar)
	_button(toolbar, "保存", func(): _show_save_result(saves.save_game(game)))
	_button(toolbar, "读取", func(): _show_save_result(saves.load_game(game)))
	_button(toolbar, "重新开始", func(): _act("restart"))
	auto_button = _button(toolbar, "自动走时", func(): _act("set_auto_running", {"enabled": not game.view().clock.running}))
	pin_check = CheckButton.new()
	pin_check.text = "窗口置顶"
	pin_check.toggled.connect(_on_pin_toggled)
	toolbar.add_child(pin_check)
	_button(toolbar, "收起街景", func(): _toggle_street())
	journey_button = _button(toolbar, "目标", func(): _open_overlay("目标与路线", _fill_journey))
	events_button = _button(toolbar, "事件", func(): _open_overlay("事件与威胁", _fill_events))
	journey_button.tooltip_text = "路线目标、驻军、阶段小结与二代交接。"
	events_button.tooltip_text = "随机事件与地下城威胁：重大事件需先在此处理，时间才会继续。"
	stats = _label(normal_root)
	economy = _label(normal_root)
	forecast_label = _label(normal_root)
	message = _label(normal_root)
	message.text = "手动推进月份；成熟粮食留在农田，打开农田后点「收取」。"
	event_label = _label(normal_root)
	var events := HBoxContainer.new()
	normal_root.add_child(events)
	accept_button = _button(events, "接纳流民", func(): _act("accept_refugees", {"event_id": displayed_event_id}))
	reject_button = _button(events, "拒绝流民", func(): _act("reject_refugees", {"event_id": displayed_event_id}))
	var buildings := HFlowContainer.new()
	normal_root.add_child(buildings)
	housing_button = _button(buildings, "扩建住房", func(): _act("build_housing"))
	farm_button = _button(buildings, "改善农业", func(): _act("improve_agriculture"))
	harvest_button = _button(buildings, "收取农田", func(): _act("harvest_farm"))
	forge_button = _button(buildings, "升级铁匠铺", func(): _act("upgrade_forge"))
	next_button = _button(buildings, "推进一个月", func(): _act("advance_month"))
	_button(buildings, "研究技能", func(): _open_skills())
	var army := HFlowContainer.new()
	normal_root.add_child(army)
	site = OptionButton.new()
	site.add_item("林间废墟")
	site.add_item("荒废矿井")
	site.item_selected.connect(func(_index: int): _refresh())
	army.add_child(site)
	mode = OptionButton.new()
	mode.add_item("深入探索")
	mode.add_item("清理入口")
	mode.item_selected.connect(func(_index: int): _refresh())
	army.add_child(mode)
	troops = SpinBox.new()
	troops.min_value = 2
	troops.max_value = 1000000
	troops.value = 6
	troops.prefix = "出征人数 "
	troops.value_changed.connect(func(_value: float): _refresh())
	army.add_child(troops)
	dispatch_button = _button(army, "出征", func(): _act("dispatch", _army_args()))
	expedition_label = _label(normal_root)
	details = RichTextLabel.new()
	details.bbcode_enabled = false
	details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	details.selection_enabled = true
	normal_root.add_child(details)

# ---------- 底部街景 ----------
func _load_slots() -> void:
	var text: String = ""
	var file := FileAccess.open("res://data/building_slots.json", FileAccess.READ)
	if file:
		text = file.get_as_text()
		file.close()
	var parsed = JSON.parse_string(text)
	if parsed is Dictionary:
		slots = parsed.get("slots", [])

func _build_street() -> void:
	info_label = _label(street_root)
	info_label.add_theme_font_size_override("font_size", 14)
	info_secondary = _label(street_root)
	info_secondary.add_theme_font_size_override("font_size", 12)
	journey_label = _label(street_root)
	journey_label.add_theme_font_size_override("font_size", 13)
	journey_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	street_row = HBoxContainer.new()
	street_row.add_theme_constant_override("separation", 8)
	street_root.add_child(street_row)
	var actions := HFlowContainer.new()
	street_root.add_child(actions)
	street_next_button = _button(actions, "推进一个月", func(): _act("advance_month"))
	_button(actions, "农田详情", func(): _open_detail("farm"))
	_button(actions, "研究", func(): _open_skills())
	_button(actions, "人才", func(): _open_overlay("人才图鉴", _fill_talents))
	_button(actions, "目标", func(): _open_overlay("目标与路线", _fill_journey))
	_button(actions, "事件", func(): _open_overlay("事件与威胁", _fill_events))
	_button(actions, "手记", func(): _open_overlay("宰相手记 · 向导", _fill_history))
	_button(actions, "设置", func(): _open_overlay("设置", _fill_settings))
	_button(actions, "保存", func(): _show_save_result(saves.save_game(game)))
	_button(actions, "读取", func(): _show_save_result(saves.load_game(game)))
	street_toggle_button = _button(actions, "展开管理", func(): _toggle_street())
	street_events = HFlowContainer.new()
	street_root.add_child(street_events)
	street_event_label = _label(street_events)
	street_event_label.custom_minimum_size.x = 160
	street_accept_button = _button(street_events, "接纳", func(): _act("accept_refugees", {"event_id": displayed_event_id}))
	street_reject_button = _button(street_events, "拒绝", func(): _act("reject_refugees", {"event_id": displayed_event_id}))
	street_housing_button = _button(street_events, "扩建住房", func(): _open_detail("housing"))
	street_notice = _label(street_root)
	# 缺粮/来访提示可能很长：任意位置断行并铺满可用宽度，避免窄窗（720/960）越界。
	street_notice.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	street_notice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	street_notice.clip_text = false
	for slot in slots:
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, 84)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.pressed.connect(_on_slot_pressed.bind(str(slot.id)))
		street_row.add_child(button)
		slot_buttons.append(button)

func _on_slot_pressed(slot_id: String) -> void:
	if slot_id in ["farm", "housing", "forge"]:
		_open_detail(slot_id)
		return
	if slot_id == "reserved_1":
		_open_detail("trading_post")
		return
	if slot_id == "reserved_2":
		_open_detail("outpost_camp")
		return
	message.text = "预留地块暂时不能建造。"
	_refresh()

# ---------- 建筑详情 ----------
func _build_detail() -> void:
	detail_panel = PanelContainer.new()
	detail_panel.visible = false
	add_child(detail_panel)
	var column := VBoxContainer.new()
	detail_panel.add_child(column)
	var bar := HBoxContainer.new()
	column.add_child(bar)
	_button(bar, "关闭", _close_panels)
	detail_label = RichTextLabel.new()
	detail_label.bbcode_enabled = false
	detail_label.custom_minimum_size = Vector2(0, 90)
	detail_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(detail_label)
	detail_actions = HBoxContainer.new()
	column.add_child(detail_actions)
	detail_upgrade_button = _button(detail_actions, "升级", _upgrade_selected_building)
	detail_research_button = _button(detail_actions, "研究", _open_skills)
	detail_harvest_button = _button(detail_actions, "收取", func(): _act("harvest_farm"))
	detail_assist_button = _button(detail_actions, "助耕", func(): _act("assist_farm", {"source": "click", "count": 1}))
	detail_build_button = _button(detail_actions, "建造", _build_selected_content)
	detail_buy_button = _button(detail_actions, "买 1 粮（4 木）", func(): _act("trade_resources", {"offer_id": "food", "quantity": 1}))
	detail_sell_button = _button(detail_actions, "卖 2 木（1 粮）", func(): _act("trade_resources", {"offer_id": "wood", "quantity": 2}))
	detail_garrison_add_button = _button(detail_actions, "派驻 1 人", func(): _act("assign_garrison", {"count": 1}))
	detail_garrison_remove_button = _button(detail_actions, "撤回驻军", func(): _act("withdraw_garrison"))

func _open_detail(slot_id: String) -> void:
	selected_slot = slot_id
	_show_panel(detail_panel)
	_render_detail()
	_layout_panels.call_deferred()

func _upgrade_selected_building() -> void:
	var commands := {"housing": "build_housing", "forge": "upgrade_forge", "farm": "improve_agriculture"}
	if commands.has(selected_slot):
		_act(commands[selected_slot])

func _build_selected_content() -> void:
	if selected_slot in ["trading_post", "outpost_camp"]:
		_act("construct_building", {"building_id": selected_slot})

func _render_detail(v: Dictionary = {}, s: Dictionary = {}) -> void:
	if v.is_empty(): v = game.view()
	if s.is_empty(): s = game.snapshot()
	detail_harvest_button.visible = selected_slot == "farm"
	detail_assist_button.visible = selected_slot == "farm"
	detail_upgrade_button.visible = selected_slot in ["housing", "forge", "farm"]
	detail_research_button.visible = selected_slot in ["housing", "forge", "farm"]
	for extra_button in [detail_build_button, detail_buy_button, detail_sell_button, detail_garrison_add_button, detail_garrison_remove_button]:
		extra_button.visible = false
	if selected_slot == "housing":
		detail_label.text = "民居 %d 级\n基础住房 %d，有效容量 %d\n技能点：累计 %d / 可用 %d" % [v.housing_level, s.housing, v.housing_capacity, v.skills.housing.earned, v.skills.housing.available]
		detail_upgrade_button.text = "扩建住房（%d木材，容量+6）" % v.housing_cost
		detail_upgrade_button.disabled = housing_button.disabled
	elif selected_slot == "forge":
		detail_label.text = "铁匠铺 %d/3 级\n升级消耗 %d木 + %d矿\n技能点：累计 %d / 可用 %d" % [s.forge, v.forge_cost.wood, v.forge_cost.ore, v.skills.forge.earned, v.skills.forge.available]
		detail_upgrade_button.text = "升级铁匠铺"
		detail_upgrade_button.disabled = forge_button.disabled
	elif selected_slot == "farm":
		detail_label.text = "农田 %d 级，每批%d粮\n待收%d/%d批，共%d粮；本月助耕剩余%d%%\n技能点：累计%d / 可用%d。成熟后手动收取；满3批暂停生长。" % [s.agriculture, v.batch_food, v.farm.ready_batches, v.farm.capacity, v.farm.ready_food, int(v.farm.activity_left * 100 / v.farm.full_batch), v.skills.farm.earned, v.skills.farm.available]
		detail_upgrade_button.text = "改善农业（%d木材）" % v.farm_cost
		detail_upgrade_button.disabled = farm_button.disabled
		detail_harvest_button.text = "收取 %d 粮" % v.farm.ready_food
		detail_harvest_button.disabled = harvest_button.disabled
		detail_assist_button.disabled = s.ended or not s.pending.is_empty() or v.home_population <= 0 or v.farm.full or v.farm.activity_left == 0
	elif selected_slot == "trading_post":
		var built: bool = (s.get("buildings", []) as Array).has("trading_post")
		if not built:
			var can_build: bool = int(s.months) >= 3 and int(s.wood) >= 30 and int(s.ore) >= 6 and not bool(s.ended)
			detail_label.text = "商栈（未建成）\n建造：30 木 6 矿；第 3 月起可建。\n当前：木 %d / 矿 %d / 月 %d" % [int(s.wood), int(s.ore), int(s.months)]
			detail_build_button.visible = true
			detail_build_button.text = "建造商栈（30 木 6 矿）"
			detail_build_button.disabled = not can_build
		else:
			var trade: Dictionary = v.get("trade", {})
			detail_label.text = "商栈已建成\n本月交易额度：%d / %d；费率 %d%%\n买入：1 粮 = 4 木；卖出：2 木 = 1 粮" % [int(trade.get("used", 0)), int(trade.get("limit", 6)), int(trade.get("fee_percent", 20))]
			detail_buy_button.visible = true
			detail_sell_button.visible = true
			detail_buy_button.disabled = bool(s.ended)
			detail_sell_button.disabled = bool(s.ended)
	elif selected_slot == "outpost_camp":
		var built_outpost: bool = (s.get("buildings", []) as Array).has("outpost_camp")
		if not built_outpost:
			var can_outpost: bool = int((s.get("progress", {}) as Dictionary).get("ruins", 0)) >= 3 and int(s.wood) >= 24 and int(s.ore) >= 10 and not bool(s.ended)
			detail_label.text = "前哨营地（未建成）\n建造：24 木 10 矿；需通关林间废墟三层。\n当前：废墟进度 %d/3，木 %d，矿 %d" % [int((s.get("progress", {}) as Dictionary).get("ruins", 0)), int(s.wood), int(s.ore)]
			detail_build_button.visible = true
			detail_build_button.text = "建造前哨营地（24 木 10 矿）"
			detail_build_button.disabled = not can_outpost
		else:
			detail_label.text = "前哨营地已建成\n驻军：%d 人（至少 2 人才产矿）\n连续产矿：%d/3" % [int(s.get("outpost_garrison", 0)), int(v.get("journey", {}).get("counters", {}).get("ore_streak", 0))]
			detail_garrison_add_button.visible = true
			detail_garrison_remove_button.visible = true
			detail_garrison_add_button.disabled = bool(s.ended)
			detail_garrison_remove_button.disabled = bool(s.ended) or int(s.get("outpost_garrison", 0)) <= 0

# ---------- 技能树 ----------
func _build_skill_panel() -> void:
	skill_panel = PanelContainer.new()
	skill_panel.visible = false
	add_child(skill_panel)
	var outer := VBoxContainer.new()
	skill_panel.add_child(outer)
	var bar := HBoxContainer.new()
	outer.add_child(bar)
	_button(bar, "关闭", _close_panels)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	skill_content = VBoxContainer.new()
	skill_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(skill_content)

func _open_skills() -> void:
	_show_panel(skill_panel)
	_render_skills()
	_layout_panels.call_deferred()

func _load_catalog() -> Dictionary:
	if not _catalog.is_empty():
		return _catalog
	var file := FileAccess.open("res://data/content/catalog.json", FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	_catalog = parsed if parsed is Dictionary else {}
	return _catalog

func _effect_text(effect: Dictionary) -> String:
	var kind := str(effect.get("type", ""))
	var amount := int(effect.get("amount", 0))
	match kind:
		"farm_yield_flat": return "每批粮 +%d" % amount
		"drought_percentage_points": return "旱季减产 -%d%%" % amount
		"natural_growth_percent": return "自然生长 +%d%%" % amount
		"housing_capacity", "housing_flat": return "住房 +%d" % amount
		"wood_percent": return "木材 +%d%%" % amount
		"attack_flat": return "战力 +%d" % amount
		"attack_modifier": return "战力加成 +%d%%" % amount
		"equipment_discount_percent": return "装备矿耗 -%d%%" % amount
		"monthly_yield": return "月产出 +%d" % amount
		"trade_limit": return "交易额度提升"
		"risk_modifier": return "风险修正"
		"growth_modifier": return "生长修正"
		_: return kind

func _cost_text(cost: Dictionary) -> String:
	var parts: Array = []
	if int(cost.get("points", 0)) > 0:
		parts.append("%d 点" % int(cost.points))
	for key in ["wood", "ore", "food"]:
		if int(cost.get(key, 0)) > 0:
			var unit: String = {"wood": "木", "ore": "矿", "food": "粮"}[key]
			parts.append("%d %s" % [int(cost[key]), unit])
	return "、".join(parts) if not parts.is_empty() else "免费"

func _render_skills(v: Dictionary = {}) -> void:
	if v.is_empty(): v = game.view()
	if skill_rows.is_empty():
		_create_skill_rows(v.skills)
	if skill_rows.is_empty():
		return
	var trees: Dictionary = _load_catalog().get("skills", {}).get("trees", {})
	for tree_id in ["farm", "housing", "forge", "trading_post", "outpost_camp"]:
		var tree: Dictionary = trees.get(tree_id, {})
		if tree.is_empty() or not skill_headers.has(tree_id):
			continue
		var view_tree: Dictionary = v.skills.get(tree_id, {})
		var header_text := "%s（累计 %d / 可用 %d）" % [tree.get("name", tree_id), int(view_tree.get("earned", 0)), int(view_tree.get("available", 0))]
		if int(v.get("carry_total", 0)) > 0 and tree_id in ["farm", "housing", "forge"]:
			header_text += "，继承点 %d（余额 %d）" % [int(v.get("carry_total", 0)), int(v.get("carry_points", 0))]
		if tree_id in ["trading_post", "outpost_camp"]:
			header_text = "%s（预览内容，等待核心接线）" % tree.get("name", tree_id)
		skill_headers[tree_id].text = header_text
		for node in tree.get("nodes", []):
			if not skill_rows.has(node.id):
				continue
			var controls: Dictionary = skill_rows[node.id]
			var view_node: Dictionary = {}
			for candidate in view_tree.get("nodes", []):
				if candidate.id == node.id:
					view_node = candidate
					break
			var requires: Array = node.get("requires", [])
			var prereq := "前置: 无" if requires.is_empty() else ("前置: " + "、".join(requires))
			var state := ""
			var enabled := false
			if bool(controls.legacy) and not view_node.is_empty():
				if bool(view_node.unlocked):
					state = "已解锁"
				elif bool(view_node.available):
					state = "可解锁"
				else:
					state = "未满足：" + str(view_node.get("problem", ""))
				enabled = bool(view_node.available) and not bool(v.ended)
			else:
				state = "预览：等待内容命令（T2-08）"
			controls.label.text = "  %s — %s；成本 %s；%s [%s]" % [node.get("name", node.id), _effect_text(node.get("effect", {})), _cost_text(node.get("cost", {})), prereq, state]
			controls.button.disabled = not enabled

func _create_skill_rows(_trees: Dictionary) -> void:
	# 按内容目录建 5 树 24 节点；旧 9 节点保持可解锁，新 15 节点显示为预览并禁用。
	var trees: Dictionary = _load_catalog().get("skills", {}).get("trees", {})
	if trees.is_empty():
		var note := Label.new()
		note.text = "内容目录未加载；当前只显示核心已有的三树。"
		skill_content.add_child(note)
		return
	for tree_id in ["farm", "housing", "forge", "trading_post", "outpost_camp"]:
		var tree: Dictionary = trees.get(tree_id, {})
		if tree.is_empty():
			continue
		var header := Label.new()
		header.add_theme_font_size_override("font_size", 16)
		skill_content.add_child(header)
		skill_headers[tree_id] = header
		for node in tree.get("nodes", []):
			var row := HBoxContainer.new()
			skill_content.add_child(row)
			var label := Label.new()
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(label)
			var unlock := Button.new()
			unlock.text = "解锁"
			unlock.set_meta("skill_id", node.id)
			unlock.set_meta("tree_id", tree_id)
			unlock.pressed.connect(func(): _act("unlock_skill", {"tree": tree_id, "node": node.id}))
			row.add_child(unlock)
			skill_rows[node.id] = {"label": label, "button": unlock, "tree": tree_id, "legacy": bool(node.get("legacy", false))}

# ---------- 公共 ----------
func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _label(parent: Control) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", Color("263b31"))
	parent.add_child(label)
	return label

func _army_args() -> Dictionary:
	return {"site": "ruins" if site.selected == 0 else "mine",
		"mode": "explore" if mode.selected == 0 else "clear", "troops": int(troops.value)}

func _act(command: String, args: Dictionary = {}) -> void:
	var result: Dictionary = game.act(command, args)
	message.text = result.message
	_refresh(result.state, result.view)

func _show_save_result(result: Dictionary) -> void:
	message.text = result.message
	_refresh()

func _settlement_text(preview: Dictionary) -> String:
	var text := "下次口粮结算：需%d粮，粮仓余%d；木材+%d。" % [preview.demand, preview.food_after, preview.wood_gain]
	if preview.shortfall > 0:
		text = "直接推进将因缺粮死亡%d人；先收粮后预计%d人。" % [preview.starvation_losses, preview.after_harvest.starvation_losses]
	if preview.battle_pending:
		text += "战斗伤亡与战利品另算。"
	return text

func _refugee_text(preview: Dictionary) -> String:
	var housing := "住房足够" if preview.beds_missing == 0 else "还缺%d床" % preview.beds_missing
	var text := "接纳后%d人：月口粮%d，木材%d（+%d）；%s。" % [preview.population_after, preview.rations.demand, preview.wood_after, preview.wood_gain, housing]
	if preview.rations.shortfall > 0:
		text += "口粮缺%d，先收粮后仍缺%d。" % [preview.rations.shortfall, preview.after_harvest.shortfall]
	return text

func _refresh(s: Dictionary = {}, v: Dictionary = {}) -> void:
	if details == null:
		return
	if s.is_empty(): s = game.snapshot()
	if v.is_empty(): v = game.view()
	forecast_label.text = _settlement_text(v.settlement) if not s.ended else "本轮已结束。"
	forecast_label.add_theme_color_override("font_color", Color("9e3228") if v.food_shortfall > 0 else Color("263b31"))
	stats.text = "%s   人口 %d/%d   粮仓 %d   待收 %d   木材 %d   矿石 %d" % [v.date, s.population, v.housing_capacity, s.food, v.farm.ready_food, s.wood, s.ore]
	economy.text = "城内%d人；每批产粮%d，需求%d，木材%d。农田%d级，铁匠铺%d级，民居%d级。%s减产%d%%。" % [v.home_population, v.batch_food, v.food_demand, v.wood_production, s.agriculture, s.forge, v.housing_level, "当前旱季" if v.drought else "每年7—9月旱季", v.drought_reduction_percent]
	displayed_event_id = s.pending.get("id", "")
	event_label.text = "%d名流民等待决定，时间暂停。%s" % [s.pending.visitors, _refugee_text(v.refugees)] if not s.pending.is_empty() else "下次来访：%s，%d人。" % [game.date_label(v.next_refugees.month), v.next_refugees.visitors]
	if s.ended:
		event_label.text = "王国已无居民，请读档或重新开始。"
	var active_events: Array = v.get("events", {}).get("active", [])
	var major_pending := 0
	for active in active_events:
		if bool(active.get("major", false)):
			major_pending += 1
	if not s.ended and not active_events.is_empty():
		event_label.text += " ｜ 有 %d 个待决事件%s，点「事件」处理。" % [active_events.size(), "（重大事件·时间暂停）" if major_pending > 0 else ""]
	event_label.add_theme_color_override("font_color", Color("9e3228") if major_pending > 0 or s.ended else Color("263b31"))
	if events_button != null:
		events_button.text = ("事件(%d)" % active_events.size()) if not active_events.is_empty() else "事件"
		events_button.add_theme_color_override("font_color", Color("9e3228") if major_pending > 0 else Color("263b31"))
	if journey_button != null:
		journey_button.text = "目标" + (" ★" if not str(v.get("summary", "")).is_empty() else "")
	accept_button.disabled = s.ended or s.pending.is_empty() or s.population + s.pending.get("visitors", 0) > v.housing_capacity
	reject_button.disabled = s.ended or s.pending.is_empty()
	auto_button.text = "暂停走时" if v.clock.running else "自动走时"
	auto_button.disabled = s.ended
	next_button.disabled = not v.clock.can_step
	street_next_button.disabled = next_button.disabled
	next_button.tooltip_text = forecast_label.text
	street_next_button.tooltip_text = forecast_label.text
	harvest_button.text = "收取农田 · %d粮" % v.farm.ready_food
	harvest_button.disabled = s.ended or v.farm.ready_food <= 0
	housing_button.text = "住房+6 · %d木材" % v.housing_cost
	housing_button.disabled = s.ended or s.wood < v.housing_cost
	farm_button.text = "改善农业 · %d木材" % v.farm_cost
	farm_button.disabled = s.ended or s.wood < v.farm_cost
	forge_button.text = "铁匠铺满级" if s.forge >= 3 else "铁匠铺 · %d木+%d矿" % [v.forge_cost.wood, v.forge_cost.ore]
	forge_button.disabled = s.ended or s.forge >= 3 or s.wood < v.forge_cost.wood or s.ore < v.forge_cost.ore
	var args: Dictionary = _army_args()
	var problem: String = game.dispatch_problem(args)
	dispatch_button.disabled = not problem.is_empty()
	var e: Dictionary = s.expedition
	if not e.is_empty():
		expedition_label.text = "%s：在外%d人，已完成%d/%d层，战利品归来入库。" % [v.sites[e.site].name, e.troops, e.room, e.goal]
	else:
		var quote: Dictionary = game.expedition_quote(args.troops)
		expedition_label.text = "出征耗%d粮+%d木；初始战力%d。%s" % [quote.food, quote.wood, quote.power, problem]
	var lines: PackedStringArray = ["宰相手记"]
	for entry in s.journal:
		lines.append(game.date_label(entry.month) + "｜" + entry.text)
	lines.append("\n远征战报")
	for entry in s.battle_log:
		lines.append(entry)
	lines.append("\n王国记录（最新在前）")
	var records: Array = s.records.duplicate()
	records.reverse()
	for entry in records:
		lines.append(entry)
	details.text = "\n".join(lines)
	_refresh_street(s, v)
	if detail_panel.visible:
		_render_detail(v, s)
	if skill_panel.visible:
		_render_skills(v)

func _slot_texture(slot: Dictionary, s: Dictionary, v: Dictionary) -> Texture2D:
	var sid: String = str(slot.id)
	var path: String = str(slot.get("texture", ""))
	if sid == "housing" and int(s.housing_level) >= 2:
		path = "res://assets/buildings/house_upgraded.png"
	elif sid == "forge" and int(s.forge) >= 1:
		path = "res://assets/buildings/forge_upgraded.png"
	elif sid == "farm" and int(s.agriculture) >= 2:
		path = "res://assets/buildings/farm_upgraded.png"
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var res = load(path)
	return res if res is Texture2D else null

func _refresh_street(s: Dictionary, v: Dictionary) -> void:
	street_events.visible = not s.pending.is_empty() and not s.ended
	street_accept_button.disabled = accept_button.disabled
	street_reject_button.disabled = reject_button.disabled
	if not s.pending.is_empty():
		street_event_label.text = "流民%d人等待决定" % s.pending.visitors
		street_events.tooltip_text = _refugee_text(v.refugees)
		street_accept_button.tooltip_text = street_events.tooltip_text
		street_housing_button.visible = v.refugees.beds_missing > 0
	street_notice.text = _refugee_text(v.refugees) if not v.refugees.is_empty() else _settlement_text(v.settlement)
	if not s.pending.is_empty():
		street_notice.text = "事件暂停中（处理后才继续）。" + street_notice.text
	if not message.text.is_empty():
		street_notice.text += " " + message.text
	if s.ended:
		street_notice.text = "王国已无居民，请展开管理后重开，或读取存档。 " + message.text
	elif v.food_shortfall > 0:
		street_notice.text = "口粮警报：粮仓还差%d粮，田里待收%d粮。%s" % [v.food_shortfall, v.farm.ready_food, street_notice.text]
	street_notice.add_theme_color_override("font_color", Color("9e3228") if s.ended or v.food_shortfall > 0 else Color("263b31"))
	var time_word: String = "已暂停" if (not s.pending.is_empty() or s.ended) else "手动推进"
	if v.clock.running and v.clock.pause_reasons.is_empty():
		time_word = "自动走时 · %d%%" % int(v.clock.month_progress * 100)
	info_label.text = "%s ｜ 人口 %d/%d ｜ 粮仓 %d ｜ 待收 %d ｜ %s" % [v.date, s.population, v.housing_capacity, s.food, v.farm.ready_food, time_word]
	if not s.expedition.is_empty():
		info_label.text += " ｜ ⚔ 远征在外"
	info_secondary.text = "木材 %d ｜ 矿石 %d ｜ 每批产粮 %d ｜ 需求 %d ｜ 木材/月 %d ｜ 下月口粮 %d" % [s.wood, s.ore, v.batch_food, v.food_demand, v.wood_production, int(s.population)]
	info_secondary.visible = get_viewport_rect().size.x >= 900
	journey_label.text = "目标：" + str(v.get("journey", {}).get("goal", ""))
	if not str(v.get("summary", "")).is_empty():
		journey_label.text = "★ 阶段小结：" + str(v.summary) + " ｜ 打开「目标」继续经营或隐退"
	var active_count: int = (v.get("events", {}).get("active", []) as Array).size()
	if active_count > 0:
		journey_label.text += " ｜ 待决事件 %d（点「事件」）" % active_count
	for i in range(slot_buttons.size()):
		var slot: Dictionary = slots[i]
		var button: Button = slot_buttons[i]
		var sid: String = str(slot.id)
		var slot_tex := _slot_texture(slot, s, v)
		button.icon = slot_tex
		if slot_tex:
			button.add_theme_constant_override("icon_max_width", 44)
		var narrow_slots: bool = get_viewport_rect().size.x < 900
		if sid == "farm":
			var fv: Dictionary = v.farm
			var pct := int(int(fv.progress) * 100 / int(fv.full_batch))
			button.text = ("农田\n管理" if narrow_slots else "农田 · 管理\n待收%d/%d批·%d粮\n生长 %d%%" % [fv.ready_batches, fv.capacity, fv.ready_food, pct])
			button.tooltip_text = "打开农田管理，可升级、研究、收取或助耕。"
		elif sid == "housing":
			button.text = ("民居\n%d级" % v.housing_level) if narrow_slots else ("民居\n%d级 容量%d" % [v.housing_level, v.housing_capacity])
		elif sid == "forge":
			button.text = ("铁匠\n%d/3" % s.forge) if narrow_slots else ("铁匠铺\n%d/3级" % s.forge)
		elif sid == "reserved_1":
			var has_post: bool = (s.get("buildings", []) as Array).has("trading_post")
			button.text = ("商栈\n已建" if has_post else "商栈\n未建")
			button.tooltip_text = "点击打开商栈：建造、报价与成交。"
		elif sid == "reserved_2":
			var has_camp: bool = (s.get("buildings", []) as Array).has("outpost_camp")
			button.text = ("前哨\n已建" if has_camp else "前哨\n未建")
			button.tooltip_text = "点击打开前哨：建造与派驻/撤回驻军。"
		else:
			button.text = "预留\n地块" if narrow_slots else "预留地块"

# ---------- 窗口（沿用 004B） ----------
func _on_pin_toggled(enabled: bool) -> void:
	get_window().always_on_top = enabled
	_save_window_config()

func _toggle_street() -> void:
	_close_panels()
	var win := get_window()
	if not street_mode:
		normal_size = win.size
	street_mode = not street_mode
	if street_mode:
		win.min_size = Vector2i(720, STREET_HEIGHT)
		_dock_street(win)
	else:
		var bottom := win.position.y + win.size.y
		win.min_size = NORMAL_MIN
		win.size = normal_size
		win.position.y = bottom - win.size.y
	_sync_views()
	_clamp_window()
	_save_window_config()
	_refresh()

func _sync_views() -> void:
	if content_margin:
		content_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if street_mode:
			content_margin.anchor_top = 1.0
			content_margin.offset_top = -STREET_HEIGHT
	if normal_root:
		normal_root.visible = not street_mode
	if street_root:
		street_root.visible = street_mode
	if street_toggle_button:
		street_toggle_button.text = "展开管理" if street_mode else "收起街景"
	_layout_panels.call_deferred()

func _show_panel(panel: PanelContainer) -> void:
	var win := get_window()
	if street_mode:
		if not panel_restore_rect.has_area():
			panel_restore_rect = Rect2i(win.position, win.size)
		var usable := _usable_rect()
		win.min_size = Vector2i(mini(720, usable.size.x), mini(STREET_HEIGHT + 200, usable.size.y))
		var height := STREET_HEIGHT + (480 if panel == skill_panel else 260)
		var desired := Rect2i(panel_restore_rect.position, Vector2i(maxi(720, win.size.x), height))
		desired.position.y = panel_restore_rect.end.y - height
		_set_window_rect(fit_window_rect(desired, _usable_rect()))
	detail_panel.visible = panel == detail_panel
	skill_panel.visible = panel == skill_panel
	overlay_panel.visible = panel == overlay_panel
	_layout_panels()

func _close_panels() -> void:
	detail_panel.hide()
	skill_panel.hide()
	overlay_panel.hide()
	if panel_restore_rect.has_area():
		var restore := panel_restore_rect
		panel_restore_rect = Rect2i()
		get_window().min_size = Vector2i(720, STREET_HEIGHT)
		_set_window_rect(fit_window_rect(restore, _usable_rect()))

func _layout_panels() -> void:
	if detail_panel == null or skill_panel == null or overlay_panel == null:
		return
	var available_height := maxf(100.0, size.y - (STREET_HEIGHT if street_mode else 0) - 20)
	for panel in [detail_panel, skill_panel, overlay_panel]:
		if not panel.visible:
			continue
		var height := minf(460.0 if panel == skill_panel else 240.0, available_height)
		panel.size = Vector2(minf(720.0, size.x - 20), height)
		panel.position = Vector2((size.x - panel.size.x) / 2, 10 if street_mode else (size.y - panel.size.y) / 2)

func _request_close() -> void:
	if close_dialog:
		session.set_block("exit", true)
		close_dialog.popup_centered()

func _on_close_save() -> void:
	var result: Dictionary = saves.save_game(game)
	if result.get("ok", false):
		_save_window_config()
		get_tree().quit()
	else:
		message.text = "保存失败：" + str(result.get("message", "未知原因")) + "，窗口保持打开。"
		_refresh()

func _on_close_custom(action: String) -> void:
	if action == "direct_exit":
		_save_window_config()
		get_tree().quit()

func _clamp_window() -> void:
	var win := get_window()
	var usable := _usable_rect()
	win.min_size = Vector2i(mini(win.min_size.x, usable.size.x), mini(win.min_size.y, usable.size.y))
	_set_window_rect(fit_window_rect(Rect2i(win.position, win.size), usable))

func _usable_rect() -> Rect2i:
	if DisplayServer.get_name() != "headless":
		var usable := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		if usable.has_area():
			return usable
	# 无窗口测试的确定性画布，不代表真实显示器验收。
	return Rect2i(0, 0, 1920, 1080)

static func fit_window_rect(rect: Rect2i, usable: Rect2i) -> Rect2i:
	var fitted_size := Vector2i(clampi(rect.size.x, 1, usable.size.x), clampi(rect.size.y, 1, usable.size.y))
	var position := Vector2i(clampi(rect.position.x, usable.position.x, usable.end.x - fitted_size.x),
		clampi(rect.position.y, usable.position.y, usable.end.y - fitted_size.y))
	return Rect2i(position, fitted_size)

func _set_window_rect(rect: Rect2i) -> void:
	get_window().size = rect.size
	get_window().position = rect.position

func _save_window_config() -> void:
	var win := get_window()
	var rect := panel_restore_rect if panel_restore_rect.has_area() else Rect2i(win.position, win.size)
	if not street_mode:
		normal_size = win.size
	var data := {"position": [rect.position.x, rect.position.y], "size": [rect.size.x, rect.size.y],
		"street_mode": street_mode, "always_on_top": win.always_on_top,
		"normal_size": [normal_size.x, normal_size.y]}
	var f := FileAccess.open(window_config_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))
		f.close()

func _load_window_config() -> Dictionary:
	if not FileAccess.file_exists(window_config_path):
		return {}
	var f := FileAccess.open(window_config_path, FileAccess.READ)
	if not f:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}

func _to_vec2i(value) -> Vector2i:
	if value is Array and value.size() == 2:
		for component in value:
			if not (component is int or component is float):
				return Vector2i.ZERO
			if not is_finite(float(component)) or absf(float(component)) > 100000 or float(component) != floorf(float(component)):
				return Vector2i.ZERO
		return Vector2i(int(value[0]), int(value[1]))
	return Vector2i.ZERO

func _apply_window_config() -> void:
	var cfg := _load_window_config()
	var win := get_window()
	var fresh := not cfg.has("street_mode")
	street_mode = cfg.get("street_mode", true) != false
	var remembered_normal := _to_vec2i(cfg.get("normal_size"))
	if remembered_normal.x >= NORMAL_MIN.x and remembered_normal.y >= NORMAL_MIN.y:
		normal_size = remembered_normal
	win.min_size = Vector2i(720, STREET_HEIGHT) if street_mode else NORMAL_MIN
	if fresh:
		_dock_street(win)
	else:
		if cfg.has("size"):
			var s := _to_vec2i(cfg["size"])
			if s.x >= 600 and s.y >= 160:
				win.size = s
		if cfg.has("position"):
			var p := _to_vec2i(cfg["position"])
			win.position = p
	var top: bool = cfg.get("always_on_top", false) == true
	win.always_on_top = top
	pin_check.set_pressed_no_signal(top)
	_sync_views()
	_clamp_window()

func _dock_street(win: Window) -> void:
	var h := STREET_HEIGHT
	var w := 960
	var pos := Vector2i(0, 0)
	if DisplayServer.get_name() != "headless":
		var usable := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
		if usable.size.x > 0:
			w = usable.size.x - 24
			pos = Vector2i(usable.position.x + 12, usable.position.y + usable.size.y - h - 8)
	win.size = Vector2i(w, h)
	win.position = pos

# ---------- 通用浮层：人才 / 手记 / 设置 ----------
func _build_overlay() -> void:
	overlay_panel = PanelContainer.new()
	overlay_panel.visible = false
	overlay_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	add_child(overlay_panel)
	var col := VBoxContainer.new()
	overlay_panel.add_child(col)
	var bar := HBoxContainer.new()
	col.add_child(bar)
	_button(bar, "关闭", _close_panels)
	overlay_title = Label.new()
	overlay_title.add_theme_font_size_override("font_size", 16)
	bar.add_child(overlay_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	overlay_content = VBoxContainer.new()
	overlay_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(overlay_content)

func _open_overlay(title: String, build: Callable) -> void:
	overlay_title.text = title
	for child in overlay_content.get_children():
		child.queue_free()
	build.call(overlay_content)
	_show_panel(overlay_panel)

func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 13)
	return label

func _fill_talents(parent: VBoxContainer) -> void:
	var v: Dictionary = game.view()
	var talents_view: Dictionary = v.get("talents", {})
	parent.add_child(_hint("六系人才：招募、委任、撤职。每次操作后显示核心返回的结果。"))
	for talent in catalog.catalog().get("talents", []):
		var tid := str(talent.get("id", ""))
		var implemented := bool(talent.get("implemented", false))
		var row := HBoxContainer.new()
		parent.add_child(row)
		var label := Label.new()
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var record: Dictionary = talents_view.get(tid, {})
		var recruited := not record.is_empty()
		var assignment := str(record.get("assignment", ""))
		var cost_parts: Array = []
		var cost: Dictionary = talent.get("cost", {})
		for key in cost:
			cost_parts.append("%s %d" % [{"food": "粮", "wood": "木", "ore": "矿"}.get(key, key), int(cost[key])])
		label.text = "%s（%s）\n来源：%s；年龄 %s；性格 %s；岗位 %s\n能力：%s\n招募成本：%s" % [
			talent.get("name", tid), tid,
			str(record.get("source", "尚未招募")),
			str(record.get("age", "—")), str(record.get("personality", "—")),
			assignment if not assignment.is_empty() else "未委任",
			"、".join(talent.get("assignments", [])),
			"、".join(cost_parts) if not cost_parts.is_empty() else "免费"]
		row.add_child(label)
		if not recruited:
			if implemented:
				var recruit := Button.new()
				recruit.text = "招募"
				recruit.pressed.connect(Callable(self, "_talent_action").bind("recruit", tid, ""))
				row.add_child(recruit)
			else:
				var disabled := Button.new()
				disabled.text = "未实现"
				disabled.disabled = true
				row.add_child(disabled)
		else:
			for assignment_id in talent.get("assignments", []):
				var assign_button := Button.new()
				assign_button.text = "委任：" + str(assignment_id)
				assign_button.disabled = str(assignment_id) == assignment
				assign_button.pressed.connect(Callable(self, "_talent_action").bind("assign", tid, str(assignment_id)))
				row.add_child(assign_button)
			if not assignment.is_empty():
				var withdraw_button := Button.new()
				withdraw_button.text = "撤职"
				withdraw_button.pressed.connect(Callable(self, "_talent_action").bind("withdraw", tid, ""))
				row.add_child(withdraw_button)

func _talent_action(kind: String, talent_id: String, assignment_id: String) -> void:
	var result: Dictionary
	if kind == "recruit":
		result = game.act("recruit_talent", {"candidate_id": talent_id})
	elif kind == "assign":
		result = game.act("assign_talent", {"talent_id": talent_id, "assignment_id": assignment_id})
	else:
		result = game.act("withdraw_talent", {"talent_id": talent_id})
	message.text = str(result.get("message", ""))
	_refresh()
	_open_overlay("人才图鉴", _fill_talents)

func _fill_events(parent: VBoxContainer) -> void:
	var v: Dictionary = game.view()
	var active: Array = v.get("events", {}).get("active", [])
	var threats: Dictionary = v.get("threats", {})
	parent.add_child(_hint("地下城：废墟 %d 月 / 矿井 %d 月；魔王等级 %d" % [
		int(threats.get("ruins", {}).get("months", 0)), int(threats.get("mine", {}).get("months", 0)),
		int(v.get("demon_level", 0))]))
	if active.is_empty():
		parent.add_child(_hint("当前没有待决事件。"))
	for item in active:
		var event_id := str(item.get("id", ""))
		if event_id.begins_with("threat_"):
			parent.add_child(_hint("袭击：%s（重大·暂停）" % ("林间废墟" if event_id == "threat_ruins" else "荒废矿井")))
			for response in ["clear", "defend", "pay", "emergency"]:
				_button(parent, _threat_label(response), Callable(self, "_event_choice").bind(event_id, str(response)))
			continue
		var ev: Dictionary = {}
		for candidate in game._event_catalog():
			if str(candidate.get("id", "")) == event_id:
				ev = candidate
				break
		parent.add_child(_hint("事件：%s（%s）" % [str(ev.get("name", event_id)), "重大·暂停" if bool(item.get("major", false)) else "普通"]))
		for choice in ev.get("choices", []):
			_button(parent, "选择：" + str(choice), Callable(self, "_event_choice").bind(event_id, str(choice)))

func _threat_label(response: String) -> String:
	return {"clear": "清剿（6 粮 4 木）", "defend": "守城（需前哨驻军 2）", "pay": "付物资避损（9 粮 6 木）", "emergency": "紧急避险（封顶损失）"}.get(response, response)

func _event_choice(event_id: String, choice: String) -> void:
	game.act("resolve_event", {"event_id": event_id, "choice_id": choice})
	_open_overlay("事件与威胁", _fill_events)

func _fill_journey(parent: VBoxContainer) -> void:
	var v: Dictionary = game.view()
	var journey: Dictionary = v.get("journey", {})
	parent.add_child(_hint("目标：" + str(journey.get("goal", ""))))
	var bonus_labels := {"market": "集市(额度+4,费率-8%)", "watermill": "水车(生长+8%)", "watchtower": "瞭望塔(攻击+1)", "barracks": "军营(攻击+1，训练未接)"}
	var bonuses: Array = []
	for bid in ["market", "watermill", "watchtower", "barracks"]:
		if (v.get("buildings", []) as Array).has(bid):
			bonuses.append(bonus_labels[bid])
	if not bonuses.is_empty():
		parent.add_child(_hint("已建效果：" + "、".join(bonuses)))
	parent.add_child(_hint("粮仓 / 医馆效果未接，暂禁建（列入未完成）。"))
	if bool(v.get("retire_pending", false)):
		parent.add_child(_hint("已进入隐退交接预览（时间暂停）。确认后进入下一代；取消可继续经营。"))
		_button(parent, "取消隐退", func():
			_act("cancel_retire")
			_open_overlay("目标与路线", _fill_journey))
	if not str(v.get("summary", "")).is_empty():
		parent.add_child(_hint("★ 阶段小结：" + str(v.summary)))
	if bool(v.get("summary_done", false)) and not bool(v.get("ended", false)):
		_button(parent, "隐退并交接", func():
			_act("abdicate")
			_open_overlay("目标与路线", _fill_journey))
	if not str(v.get("summary", "")).is_empty():
		_button(parent, "继续经营", func():
			_act("continue_after_summary")
			_open_overlay("目标与路线", _fill_journey))
	parent.add_child(_hint("前哨驻军：%d/2（>=2 才产矿）｜连续产矿 %d/3" % [
		int(v.get("outpost_garrison", 0)), int(journey.get("counters", {}).get("ore_streak", 0))]))
	if (v.get("buildings", []) as Array).has("outpost_camp"):
		_button(parent, "派驻 1 人", func():
			_act("assign_garrison", {"count": 1})
			_open_overlay("目标与路线", _fill_journey))
		_button(parent, "撤回驻军", func():
			_act("withdraw_garrison")
			_open_overlay("目标与路线", _fill_journey))
	parent.add_child(_hint("遗产：只计已入库粮/木/矿各 10%%，封顶 30/20/8；基础研究点最多 2。"))
	_button(parent, "预览遗产", func():
		_act("preview_inheritance")
		_open_overlay("目标与路线", _fill_journey))
	var preview: Dictionary = v.get("preview", {})
	if not preview.is_empty():
		parent.add_child(_hint("可带走：粮 %d、木 %d、矿 %d、研究点 %d（二代落地 30/20/0 + 增量）" % [
			int(preview.food), int(preview.wood), int(preview.ore), int(preview.points)]))
		if bool(v.get("summary_done", false)) or bool(v.get("ended", false)):
			_button(parent, "确认交接", func():
				_act("confirm_inheritance")
				_open_overlay("目标与路线", _fill_journey))
		else:
			parent.add_child(_hint("完成一条路线后才能确认交接。"))

func _fill_history(parent: VBoxContainer) -> void:
	var s: Dictionary = game.snapshot()
	var counters := {"population": s.population, "months_played": s.months}
	var facts := []
	var descriptions := {}
	for entry in s.journal:
		facts.append({"type": "milestone_achieved", "fact_id": entry.id, "game_month": entry.month})
		descriptions[entry.id] = entry.text
	var step: Dictionary = guide.next_step(facts, counters).step
	if not step.is_empty():
		parent.add_child(_hint(str(step.title) + " · " + str(step.text)))
		_button(parent, "读过此条", func():
			guide.mark_seen(step.id)
			_open_overlay("宰相手记 · 向导", _fill_history))
	else:
		parent.add_child(_hint("当前指引已读完。"))
	_button(parent, "重看指引", func():
		guide.reset()
		_open_overlay("宰相手记 · 向导", _fill_history))
	var book: Dictionary = history.render_history(facts, {"counters": counters})
	for entry in book.entries:
		parent.add_child(_hint("%s · %s" % [game.date_label(entry.month), descriptions[entry.fact_id]]))
	if s.ended:
		parent.add_child(_hint(book.ending.title))
		for paragraph in book.ending.paragraphs:
			parent.add_child(_hint(paragraph))

func _fill_settings(parent: VBoxContainer) -> void:
	parent.add_child(_hint("字号："))
	var size_pick := OptionButton.new()
	for item in ["100%", "115%", "130%"]:
		size_pick.add_item(item)
	var scales := [1.0, 1.15, 1.3]
	for i in scales.size():
		if int(round(15 * scales[i])) == theme.default_font_size:
			size_pick.select(i)
	size_pick.item_selected.connect(func(index: int):
		_apply_font_scale(scales[index])
		var saved: Dictionary = preferences.set_value("font_scale", scales[index])
		if not saved.ok:
			parent.add_child(_hint(saved.message)))
	parent.add_child(size_pick)

func _apply_font_scale(value: float) -> void:
	if theme:
		theme.default_font_size = int(round(15 * value))

func _build_close_dialog() -> void:
	close_dialog = ConfirmationDialog.new()
	close_dialog.title = "关闭桌面王国"
	close_dialog.dialog_text = "要保存当前进度再退出吗？"
	close_dialog.get_ok_button().text = "保存并退出"
	close_dialog.get_cancel_button().text = "取消"
	close_dialog.add_button("直接退出", true, "direct_exit")
	close_dialog.visibility_changed.connect(func():
		if not close_dialog.visible:
			session.set_block("exit", false))
	close_dialog.confirmed.connect(_on_close_save)
	close_dialog.custom_action.connect(_on_close_custom)
	add_child(close_dialog)
