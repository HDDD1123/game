extends RefCounted
## 纯逻辑的桌面可用性策略（任务4 T4-16）。只回答"应该怎样"，**不**设置窗口、
## 不调用 DisplayServer、不写配置、不改 project.godot。
##
## 边界：窗口位置/尺寸/置顶/穿透的唯一写入者仍是任务1的主UI（DSH1）。本文件只给
## 推荐矩形、判定和退出路径，DSH1 拿到返回值后自行调用 get_window()/DisplayServer。
## 与 `window_metrics.gd` 的分工：那里是纯几何夹取，这里回答"桌面场景用哪种布局、
## 会不会压到任务栏、多屏下够不够得着、穿透/置顶后怎么退出"。
##
## 全部函数为 static，可在无窗口的 headless 测试里直接调用；测试只覆盖纯逻辑，
## 不代表真实多显示器、真实 DPI 切换或真实鼠标验收。

const WindowMetrics = preload("res://platform/desktop/window_metrics.gd")

const MODES := ["normal", "street", "detail", "onboarding"]

const NORMAL_PREFERRED := Vector2i(1280, 800)
const DETAIL_PREFERRED := Vector2i(1000, 820)
const ONBOARDING_PREFERRED := Vector2i(900, 640)
const STREET_HEIGHT := 280
const STREET_SIDE_MARGIN := 12
const STREET_BOTTOM_GAP := 8

const DPI_MIN := 0.75
const DPI_MAX := 2.0
const DPI_DEFAULT := 1.0

const EXIT_SHORTCUT := "F10"
const TRAY_SHORTCUT := "托盘菜单"
const GLOBAL_SHORTCUT := "Ctrl+Alt+F10"

## 四种模式的工作区矩形。rect 一定位于 usable 内；`always_on_top` 只是建议，
## 玩家在图钉上的选择优先；`click_through` 永远不默认开启（穿透必须由玩家显式选择）。
## 真正调用 `window.position/size/always_on_top` 的是 DSH1，本函数不碰窗口。
static func recommend_layout(usable: Rect2i, mode: String) -> Dictionary:
	if usable.size.x <= 0 or usable.size.y <= 0:
		return {
			"rect": Rect2i(usable.position, Vector2i.ZERO),
			"docked_street": false,
			"always_on_top": false,
			"click_through": false,
		}
	var resolved := mode if MODES.has(mode) else "normal"
	var rect: Rect2i
	match resolved:
		"street":
			rect = _street_rect(usable)
		"detail":
			rect = WindowMetrics.recommended_rect(usable, DETAIL_PREFERRED, "center")
		"onboarding":
			rect = WindowMetrics.recommended_rect(usable, ONBOARDING_PREFERRED, "center")
		_:
			rect = WindowMetrics.recommended_rect(usable, NORMAL_PREFERRED, "center")
	return {
		"rect": rect,
		# 街景贴底时建议置顶，方便玩家边看桌面边经营；可用图钉/F10 取消（见 restore_route）。
		"docked_street": resolved == "street",
		"always_on_top": resolved == "street",
		"click_through": false,
	}

## 贴底街景矩形：左右留 12px、离工作区底边留 8px，再交给 window_metrics 夹取。
static func _street_rect(usable: Rect2i) -> Rect2i:
	var height := mini(STREET_HEIGHT, maxi(1, usable.size.y))
	var width := maxi(1, usable.size.x - STREET_SIDE_MARGIN * 2)
	var gap := mini(STREET_BOTTOM_GAP, maxi(0, usable.size.y - height))
	var position := Vector2i(
		usable.position.x + mini(STREET_SIDE_MARGIN, maxi(0, usable.size.x - width)),
		usable.position.y + usable.size.y - height - gap
	)
	return WindowMetrics.clamp_to_usable(
		Rect2i(position, Vector2i(width, height)),
		usable,
		Vector2i(WindowMetrics.MIN_WIDTH, STREET_HEIGHT)
	)

## 矩形是否安全地留在工作区内、不会被底部任务栏遮住。
## 约定：usable 是**已扣除任务栏**的工作区（Godot 的 screen_get_usable_rect 正是这种语义）；
## edge_height 是任务栏高度，用来描出工作区下方那条任务栏带，便于调用方自检。
## 工作区为空、矩形为空、矩形越出工作区任一边或压进任务栏带，都返回 false。
## 这是纯几何判定，不读取系统任务栏设置。
static func taskbar_safe(rect: Rect2i, usable: Rect2i, edge_height: int) -> bool:
	if usable.size.x <= 0 or usable.size.y <= 0:
		return false
	if rect.size.x <= 0 or rect.size.y <= 0:
		return false
	var inside := rect.position.x >= usable.position.x \
		and rect.position.y >= usable.position.y \
		and rect.end.x <= usable.end.x \
		and rect.end.y <= usable.end.y
	if edge_height > 0:
		# 工作区已扣除任务栏时这条带在 usable 之外；越过工作区底边、压进带里的
		# 矩形会在这里直接判为可能被任务栏挡住。贴住 usable 底边但不越界则不算。
		var band := Rect2i(usable.position.x, usable.position.y + usable.size.y, usable.size.x, edge_height)
		if rect.intersects(band):
			return false
	return inside

## 多屏可达性：窗口只要和工作区有正面积交集，玩家就能把它拖回来。
## 完全在工作区外（负坐标副屏、右侧副屏、显示器拔出后的旧坐标）返回 false。
## 注意：这里只做几何可达判断，不改变窗口位置，也不读取屏幕数量。
static func is_reachable(rect: Rect2i, usable: Rect2i) -> bool:
	if rect.size.x <= 0 or rect.size.y <= 0:
		return false
	if usable.size.x <= 0 or usable.size.y <= 0:
		return false
	return rect.intersects(usable)

## 穿透/置顶后的退出路径。本函数不注册快捷键、不操作窗口，只回答"有没有路、按什么"。
## DSH1 必须在开启穿透前先绑定这里的 shortcut；返回 can_close_through=false 时**禁止**
## 开启穿透或跳过任务栏，否则玩家没有鼠标/键盘入口，只能结束进程。
## state 可含：click_through、always_on_top、focusable、skip_taskbar、tray_available、
## global_hotkey；缺失或类型不对的键按安全默认处理（不崩）。
static func restore_route(state: Dictionary) -> Dictionary:
	var click_through := _state_bool(state, "click_through", false)
	var always_on_top := _state_bool(state, "always_on_top", false)
	if not click_through:
		if always_on_top:
			return {
				"can_close_through": true,
				"shortcut": EXIT_SHORTCUT,
				"note": "置顶不拦截鼠标：图钉按钮、F10 或关闭按钮都能取消置顶；主UI负责绑定 F10。",
			}
		return {
			"can_close_through": true,
			"shortcut": "Esc",
			"note": "普通窗口无需特殊退出路径；Esc、关闭按钮由主UI处理。",
		}
	# 穿透状态：鼠标点不到窗口，必须保留键盘/托盘/全局快捷键中的至少一条路。
	var focusable := _state_bool(state, "focusable", true)
	var skip_taskbar := _state_bool(state, "skip_taskbar", false)
	var tray_available := _state_bool(state, "tray_available", false)
	var global_hotkey := _state_bool(state, "global_hotkey", false)
	var routes: Array[String] = []
	if focusable and not skip_taskbar:
		routes.append(EXIT_SHORTCUT)
	if tray_available:
		routes.append(TRAY_SHORTCUT)
	if global_hotkey:
		routes.append(GLOBAL_SHORTCUT)
	var can_close := not routes.is_empty()
	var note := "没有可用退出路径（不可聚焦、跳过任务栏且无托盘/全局快捷键）：禁止开启穿透，否则只能结束进程。"
	if can_close:
		note = "穿透中鼠标事件直达桌面：先经任务栏/Alt+Tab 让窗口获得焦点再按 F10（或使用托盘菜单/全局快捷键）关闭穿透；主UI必须在开启前绑定这些入口。"
	return {
		"can_close_through": can_close,
		"shortcut": " / ".join(routes),
		"note": note,
	}

static func _state_bool(state: Dictionary, key: String, default_value: bool) -> bool:
	var value: Variant = state.get(key, default_value)
	if typeof(value) == TYPE_BOOL:
		return bool(value)
	return default_value

## 纯换算：把系统/显示器上报的缩放收敛到可支持区间，NaN/0/负数回退 100%。
## 不调用 DisplayServer；DSH1 自己读屏幕缩放后把原始值传进来。
static func dpi_scale_for(scale: float) -> float:
	if is_nan(scale) or is_inf(scale) or scale <= 0.0:
		return DPI_DEFAULT
	return clampf(scale, DPI_MIN, DPI_MAX)

## 按 DPI 换算的最小窗口尺寸（逻辑像素乘以缩放后的保守下限）。
## 基线与 window_metrics.gd 的 MIN_WIDTH/MIN_HEIGHT 保持一致；真实尺寸仍由 DSH1 设置。
static func min_size_for_dpi(scale: float) -> Vector2i:
	var applied := dpi_scale_for(scale)
	return Vector2i(
		maxi(1, roundi(WindowMetrics.MIN_WIDTH * applied)),
		maxi(1, roundi(WindowMetrics.MIN_HEIGHT * applied))
	)
