extends SceneTree
## 任务4 T4-16 桌面可用性策略测试。
## 只验证纯逻辑/纯几何：不创建窗口、不移动真实窗口、不调用 DisplayServer。
## 真实多显示器、真实 DPI 切换、真实任务栏与鼠标交互不在本测试范围，不能由本测试宣称通过。
## 运行（4.6.3）：
##   godot --headless --path apps/desktop --script res://tests/task4/test_desktop_policy.gd

const DesktopPolicy = preload("res://platform/desktop/desktop_policy.gd")
const WindowMetrics = preload("res://platform/desktop/window_metrics.gd")

const USABLE := Rect2i(0, 0, 1920, 1032)  # 1920x1080 屏减去底部 48px 任务栏
const TASKBAR_HEIGHT := 48
const MODES := ["normal", "street", "detail", "onboarding"]

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	_test_modes()
	_test_taskbar()
	_test_multiscreen()
	_test_restore_route()
	_test_dpi()
	print("TASK4 DESKTOP POLICY TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _test_modes() -> void:
	for mode: String in MODES:
		var layout: Dictionary = DesktopPolicy.recommend_layout(USABLE, mode)
		check(
			layout.has("rect") and layout.has("docked_street")
			and layout.has("always_on_top") and layout.has("click_through"),
			"modes: %s returns contract keys" % mode
		)
		var rect: Rect2i = layout["rect"]
		check(rect.size.x > 0 and rect.size.y > 0, "modes: %s rect has positive size" % mode)
		check(WindowMetrics.is_inside(rect, USABLE), "modes: %s rect inside usable" % mode)
		check(layout["click_through"] == false, "modes: %s does not default to click-through" % mode)

	var normal: Dictionary = DesktopPolicy.recommend_layout(USABLE, "normal")
	var street: Dictionary = DesktopPolicy.recommend_layout(USABLE, "street")
	var detail: Dictionary = DesktopPolicy.recommend_layout(USABLE, "detail")
	var onboarding: Dictionary = DesktopPolicy.recommend_layout(USABLE, "onboarding")
	var normal_rect: Rect2i = normal["rect"]
	var street_rect: Rect2i = street["rect"]
	var detail_rect: Rect2i = detail["rect"]
	var onboarding_rect: Rect2i = onboarding["rect"]

	check(normal["docked_street"] == false, "modes: normal not docked")
	check(street["docked_street"] == true, "modes: street docked")
	check(detail["docked_street"] == false, "modes: detail not docked")
	check(onboarding["docked_street"] == false, "modes: onboarding not docked")
	check(street["always_on_top"] == true, "modes: street recommends always-on-top")
	check(
		normal["always_on_top"] == false and detail["always_on_top"] == false
		and onboarding["always_on_top"] == false,
		"modes: non-street modes are not always-on-top"
	)
	check(normal_rect.size == DesktopPolicy.NORMAL_PREFERRED, "modes: normal keeps preferred size")
	check(detail_rect.size == DesktopPolicy.DETAIL_PREFERRED, "modes: detail keeps preferred size")
	check(onboarding_rect.size == DesktopPolicy.ONBOARDING_PREFERRED, "modes: onboarding keeps preferred size")
	check(street_rect.size.x == USABLE.size.x - DesktopPolicy.STREET_SIDE_MARGIN * 2, "modes: street keeps side margins")
	check(street_rect.end.y == USABLE.end.y - DesktopPolicy.STREET_BOTTOM_GAP, "modes: street keeps bottom gap")

	var fallback: Dictionary = DesktopPolicy.recommend_layout(USABLE, "not-a-mode")
	check(fallback["rect"] == normal_rect, "modes: unknown mode falls back to normal")
	check(fallback["docked_street"] == false, "modes: unknown mode is not docked")

	var empty: Dictionary = DesktopPolicy.recommend_layout(Rect2i(0, 0, 0, 0), "normal")
	check(empty["rect"].size == Vector2i.ZERO, "modes: empty usable returns empty rect without crash")

func _test_taskbar() -> void:
	var band := Rect2i(USABLE.position.x, USABLE.position.y + USABLE.size.y, USABLE.size.x, TASKBAR_HEIGHT)
	for mode: String in MODES:
		var rect: Rect2i = DesktopPolicy.recommend_layout(USABLE, mode)["rect"]
		check(
			DesktopPolicy.taskbar_safe(rect, USABLE, TASKBAR_HEIGHT),
			"taskbar: %s recommendation safe above 48px taskbar" % mode
		)
		check(not rect.intersects(band), "taskbar: %s recommendation does not overlap taskbar band" % mode)

	var covered := Rect2i(100, 1000, 600, 80)  # 底边 1080，压进 48px 任务栏
	check(not DesktopPolicy.taskbar_safe(covered, USABLE, TASKBAR_HEIGHT), "taskbar: rect under 48px taskbar rejected")
	check(
		not DesktopPolicy.taskbar_safe(Rect2i(-10, 100, 800, 600), USABLE, TASKBAR_HEIGHT),
		"taskbar: rect left of work area rejected"
	)
	check(
		not DesktopPolicy.taskbar_safe(Rect2i(1800, 100, 300, 300), USABLE, TASKBAR_HEIGHT),
		"taskbar: rect right of work area rejected"
	)
	check(not DesktopPolicy.taskbar_safe(Rect2i(0, 0, 0, 0), USABLE, TASKBAR_HEIGHT), "taskbar: zero-size rect rejected")

	var flush := Rect2i(0, USABLE.size.y - 280, 800, 280)  # 贴工作区底边，但不进任务栏
	check(DesktopPolicy.taskbar_safe(flush, USABLE, TASKBAR_HEIGHT), "taskbar: rect flush with usable bottom is safe")
	check(DesktopPolicy.taskbar_safe(Rect2i(0, 0, 800, 600), USABLE, 0), "taskbar: no taskbar edge means safe")
	check(
		not DesktopPolicy.taskbar_safe(Rect2i(0, 0, 800, 600), Rect2i(0, 0, 0, 0), TASKBAR_HEIGHT),
		"taskbar: empty usable rejected"
	)

func _test_multiscreen() -> void:
	var left_screen := Rect2i(-1920, 0, 1920, 1032)
	var right_screen := Rect2i(1920, 0, 1920, 1032)

	check(
		DesktopPolicy.is_reachable(Rect2i(-1800, 100, 900, 600), left_screen),
		"multiscreen: negative-coordinate rect on left screen reachable"
	)
	check(
		DesktopPolicy.is_reachable(Rect2i(-1920, 0, 1920, 1032), left_screen),
		"multiscreen: rect fully on left screen reachable"
	)
	check(
		not DesktopPolicy.is_reachable(Rect2i(-3000, 100, 900, 600), left_screen),
		"multiscreen: rect off the left edge unreachable"
	)
	check(
		not DesktopPolicy.is_reachable(Rect2i(100, 100, 900, 600), left_screen),
		"multiscreen: rect on primary while work area is left screen unreachable"
	)
	check(
		DesktopPolicy.is_reachable(Rect2i(-200, 100, 900, 600), left_screen),
		"multiscreen: rect straddling screen edge partly visible is reachable"
	)
	check(
		DesktopPolicy.is_reachable(Rect2i(2000, 100, 900, 600), right_screen),
		"multiscreen: right-screen rect reachable"
	)
	check(
		not DesktopPolicy.is_reachable(Rect2i(100, 100, 900, 600), right_screen),
		"multiscreen: primary rect while work area is right screen unreachable"
	)
	check(not DesktopPolicy.is_reachable(Rect2i(0, 0, 0, 0), USABLE), "multiscreen: zero-size rect unreachable")
	check(
		not DesktopPolicy.is_reachable(Rect2i(0, 1032, 800, 600), USABLE),
		"multiscreen: rect entirely below work area unreachable"
	)
	check(
		DesktopPolicy.is_reachable(Rect2i(0, 1031, 800, 600), USABLE),
		"multiscreen: one visible pixel counts as reachable"
	)

func _test_restore_route() -> void:
	var plain: Dictionary = DesktopPolicy.restore_route({})
	check(plain["can_close_through"] == true, "restore: plain window closeable")
	check(not String(plain["shortcut"]).is_empty(), "restore: plain window shortcut present")
	check(not String(plain["note"]).is_empty(), "restore: plain window note present")

	var states: Array = [
		{"click_through": true},
		{"always_on_top": true},
		{"click_through": true, "always_on_top": true},
		{"click_through": true, "tray_available": true},
		{"click_through": true, "global_hotkey": true, "focusable": false},
	]
	for index in range(states.size()):
		var route: Dictionary = DesktopPolicy.restore_route(states[index])
		check(route["can_close_through"] == true, "restore: state %d has exit path" % index)
		check(not String(route["shortcut"]).is_empty(), "restore: state %d has shortcut" % index)
		check(not String(route["note"]).is_empty(), "restore: state %d has note" % index)

	var through: Dictionary = DesktopPolicy.restore_route({"click_through": true})
	check(String(through["shortcut"]).find("F10") >= 0, "restore: click-through exposes F10")
	check(String(through["note"]).find("穿透") >= 0, "restore: click-through note explains passthrough")

	var tray_only: Dictionary = DesktopPolicy.restore_route(
		{"click_through": true, "focusable": false, "tray_available": true}
	)
	check(
		tray_only["can_close_through"] == true and String(tray_only["shortcut"]).find("托盘") >= 0,
		"restore: tray fallback works without focus"
	)

	# 故意构造无焦点、跳过任务栏、无托盘/全局快捷键：策略必须拒绝假装有路，UI 不得开启穿透。
	var locked: Dictionary = DesktopPolicy.restore_route(
		{"click_through": true, "focusable": false, "skip_taskbar": true,
		"tray_available": false, "global_hotkey": false}
	)
	check(locked["can_close_through"] == false, "restore: no-focus/no-tray passthrough reports no route")
	check(String(locked["shortcut"]).is_empty(), "restore: no route has empty shortcut")
	check(String(locked["note"]).find("禁止开启穿透") >= 0, "restore: locked note forbids enabling passthrough")

	var malformed: Dictionary = DesktopPolicy.restore_route({"click_through": "yes", "always_on_top": 1})
	check(malformed["can_close_through"] == true, "restore: malformed state treated as plain window")
	check(not String(malformed["shortcut"]).is_empty(), "restore: malformed state still yields shortcut")

func _test_dpi() -> void:
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(1.0), 1.0), "dpi: 100% unchanged")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(1.25), 1.25), "dpi: 125% unchanged")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(1.5), 1.5), "dpi: 150% unchanged")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(2.0), 2.0), "dpi: 200% unchanged")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(0.5), DesktopPolicy.DPI_MIN), "dpi: below minimum clamped")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(3.0), DesktopPolicy.DPI_MAX), "dpi: above maximum clamped")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(0.0), 1.0), "dpi: zero falls back to 100%")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(-2.0), 1.0), "dpi: negative falls back to 100%")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(NAN), 1.0), "dpi: NaN falls back to 100%")
	check(is_equal_approx(DesktopPolicy.dpi_scale_for(INF), 1.0), "dpi: INF falls back to 100%")

	check(DesktopPolicy.min_size_for_dpi(1.0) == Vector2i(720, 360), "dpi: min size at 100%")
	check(DesktopPolicy.min_size_for_dpi(1.5) == Vector2i(1080, 540), "dpi: min size at 150%")
	check(DesktopPolicy.min_size_for_dpi(2.0) == Vector2i(1440, 720), "dpi: min size at 200%")
	check(DesktopPolicy.min_size_for_dpi(0.0) == Vector2i(720, 360), "dpi: invalid scale keeps baseline min size")
	check(
		DesktopPolicy.min_size_for_dpi(1.6).x > DesktopPolicy.min_size_for_dpi(0.8).x,
		"dpi: min size grows with scale"
	)
