extends RefCounted
## 纯逻辑的视觉/听觉反馈策略（任务4 T4-17）。只回答"该不该响、要不要动画、字号多大、
## 要不要回退文字"，**不**播放音频、不加载字体、不创建控件、不读写偏好文件。
##
## 输入是"偏好 + 运行时资源状态"的字典：
##   * 标准偏好键来自 `settings_store.gd`：master_volume/sfx_volume/music_volume/
##     font_scale/reduce_motion；
##   * 资源可用性由调用方在运行时附加：font_available/audio_available，
##     或等价的 missing_font/missing_audio。
## 真正的播放、Tween、字体回退和偏好保存仍由 DSH1 主UI 负责，本文件不碰这些资源。
## 偏好值缺失、类型损坏或越界时回退默认/夹取，不抛异常、不崩溃。

const FONT_MIN := 0.8
const FONT_MAX := 1.6

const DEFAULT_PREFS := {
	"master_volume": 0.8,
	"music_volume": 0.7,
	"sfx_volume": 0.8,
	"font_scale": 1.0,
	"reduce_motion": false,
	"muted": false,
	"font_available": true,
	"audio_available": true,
}

## 事件 -> 反馈通道。未知事件走 DEFAULT_PROFILE，按轻提示处理，不当作错误。
const EVENT_PROFILES := {
	"click": {"channel": "sfx", "animate": true},
	"button": {"channel": "sfx", "animate": true},
	"tap": {"channel": "sfx", "animate": true},
	"toggle": {"channel": "sfx", "animate": true},
	"hover": {"channel": "none", "animate": true},
	"focus": {"channel": "none", "animate": true},
	"success": {"channel": "sfx", "animate": true},
	"harvest": {"channel": "sfx", "animate": true},
	"build": {"channel": "sfx", "animate": true},
	"level_up": {"channel": "sfx", "animate": true},
	"warning": {"channel": "sfx", "animate": true},
	"error": {"channel": "sfx", "animate": true},
	"blocked": {"channel": "sfx", "animate": true},
	"save_failed": {"channel": "sfx", "animate": true},
	"onboarding": {"channel": "sfx", "animate": true},
	"hint": {"channel": "sfx", "animate": true},
	"tutorial": {"channel": "sfx", "animate": true},
	"music": {"channel": "music", "animate": false},
	"ambient": {"channel": "music", "animate": false},
	"silent": {"channel": "none", "animate": false},
	"none": {"channel": "none", "animate": false},
	"no_feedback": {"channel": "none", "animate": false},
}
const DEFAULT_PROFILE := {"channel": "sfx", "animate": true}

## 解析一次反馈请求。返回 {play_sound, animate, glyph_scale, fallback_text, note}。
## 规则：
##   * reduce_motion=true -> animate=false（不影响音量和字号）；
##   * master/通道音量为 0 或 muted=true -> play_sound=false；
##   * glyph_scale 来自 font_scale，夹在 0.8–1.6；
##   * 字体/音频资源缺失 -> fallback_text=true / play_sound=false，不崩溃。
static func resolve(prefs: Dictionary, event: String) -> Dictionary:
	var notes: Array[String] = []
	var values := _sanitise(prefs, notes)

	var font_ok: bool = bool(values["font_available"])
	if _is_true(prefs.get("missing_font")):
		font_ok = false
	if not font_ok:
		notes.append("字体/文本资源缺失：改用系统字体并以文字标签回退。")

	var audio_ok: bool = bool(values["audio_available"])
	if _is_true(prefs.get("missing_audio")):
		audio_ok = false
	if not audio_ok:
		notes.append("音频资源缺失：跳过提示音，只保留视觉反馈。")

	var key := event.strip_edges().to_lower()
	var known := EVENT_PROFILES.has(key)
	var profile: Dictionary = EVENT_PROFILES[key] if known else DEFAULT_PROFILE
	if key.is_empty():
		notes.append("事件名为空：按默认轻提示处理。")
	elif not known:
		notes.append("未知事件 %s：按默认轻提示处理。" % key)

	var channel := str(profile["channel"])
	var volume := 0.0
	if channel == "sfx":
		volume = float(values["master_volume"]) * float(values["sfx_volume"])
	elif channel == "music":
		volume = float(values["master_volume"]) * float(values["music_volume"])

	var muted: bool = bool(values["muted"])
	var play_sound := channel != "none" and audio_ok and not muted and volume > 0.0
	if channel == "none":
		notes.append("该事件不配提示音。")
	elif muted:
		notes.append("已静音：不播放提示音。")
	elif volume <= 0.0:
		notes.append("音量为 0：不播放提示音。")

	var reduce_motion: bool = bool(values["reduce_motion"])
	var wants_animate: bool = bool(profile["animate"])
	var animate := wants_animate and not reduce_motion
	if wants_animate and reduce_motion:
		notes.append("减少动画已开启：跳过动画反馈。")

	var glyph_scale := float(values["font_scale"])
	var fallback_text := not font_ok
	if notes.is_empty():
		notes.append("按偏好使用默认轻反馈。")

	return {
		"play_sound": play_sound,
		"animate": animate,
		"glyph_scale": glyph_scale,
		"fallback_text": fallback_text,
		"note": "；".join(notes),
	}

## 把任意输入收敛成完整、类型正确、范围合法的偏好字典。未知键忽略；
## 类型不对的键回退默认；数值越界夹取。所有处理只写 note，不抛异常。
static func _sanitise(prefs: Dictionary, notes: Array[String]) -> Dictionary:
	var result: Dictionary = DEFAULT_PREFS.duplicate(true)
	var invalid := 0
	var font_clamped := false
	var volume_clamped := false
	for key: String in DEFAULT_PREFS.keys():
		if not prefs.has(key):
			continue
		var value: Variant = prefs[key]
		var default_value: Variant = DEFAULT_PREFS[key]
		if typeof(default_value) == TYPE_BOOL:
			if typeof(value) == TYPE_BOOL:
				result[key] = value
			else:
				invalid += 1
			continue
		if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
			invalid += 1
			continue
		var number := float(value)
		if is_nan(number) or is_inf(number):
			invalid += 1
			continue
		if key == "font_scale":
			var bounded_font := clampf(number, FONT_MIN, FONT_MAX)
			if not is_equal_approx(bounded_font, number):
				font_clamped = true
			result[key] = bounded_font
		else:
			var bounded_volume := clampf(number, 0.0, 1.0)
			if not is_equal_approx(bounded_volume, number):
				volume_clamped = true
			result[key] = bounded_volume
	if font_clamped:
		notes.append("字号缩放超出 0.8–1.6，已夹取。")
	if volume_clamped:
		notes.append("音量超出 0–1，已夹取。")
	if invalid > 0:
		notes.append("偏好中有 %d 个值类型无效，已回退默认。" % invalid)
	return result

static func _is_true(value: Variant) -> bool:
	return typeof(value) == TYPE_BOOL and bool(value)
