extends SceneTree
## 任务4 T4-17 视觉/听觉反馈策略测试。
## 只验证纯逻辑：不播放音频、不加载字体、不创建控件、不写偏好文件。
## 真实音频设备、真实中文渲染与多 DPI 控件外观不在本测试范围，不能由本测试宣称通过。
## 运行（4.6.3）：
##   godot --headless --path apps/desktop --script res://tests/task4/test_feedback_policy.gd

const FeedbackPolicy = preload("res://platform/feedback/feedback_policy.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	_test_defaults()
	_test_reduce_motion()
	_test_volume_and_mute()
	_test_font_scale()
	_test_missing_resources()
	_test_corrupt_preferences()
	_test_event_routing()
	print("TASK4 FEEDBACK POLICY TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _test_defaults() -> void:
	var result: Dictionary = FeedbackPolicy.resolve({}, "success")
	check(result["play_sound"] == true, "feedback: default plays sound")
	check(result["animate"] == true, "feedback: default animates")
	check(is_equal_approx(float(result["glyph_scale"]), 1.0), "feedback: default glyph scale 1.0")
	check(result["fallback_text"] == false, "feedback: default has no text fallback")
	check(not String(result["note"]).is_empty(), "feedback: default note present")

	var partial: Dictionary = FeedbackPolicy.resolve({"sfx_volume": 0.5}, "click")
	check(partial["play_sound"] == true, "feedback: partial prefs keep other defaults")
	check(partial["animate"] == true, "feedback: partial prefs keep animation default")

func _test_reduce_motion() -> void:
	for event: String in ["success", "click", "warning", "onboarding"]:
		var result: Dictionary = FeedbackPolicy.resolve({"reduce_motion": true}, event)
		check(result["animate"] == false, "feedback: reduce_motion disables animation (%s)" % event)
	var scaled: Dictionary = FeedbackPolicy.resolve({"reduce_motion": true, "font_scale": 1.3}, "success")
	check(is_equal_approx(float(scaled["glyph_scale"]), 1.3), "feedback: reduce_motion keeps glyph scale")
	check(scaled["play_sound"] == true, "feedback: reduce_motion keeps sound")
	check(String(scaled["note"]).find("减少动画") >= 0, "feedback: reduce_motion note explains skipped animation")
	var still: Dictionary = FeedbackPolicy.resolve({"reduce_motion": false}, "success")
	check(still["animate"] == true, "feedback: animation stays when reduce_motion off")

func _test_volume_and_mute() -> void:
	check(
		FeedbackPolicy.resolve({"master_volume": 0.0}, "success")["play_sound"] == false,
		"feedback: master volume 0 mutes sound"
	)
	check(
		FeedbackPolicy.resolve({"sfx_volume": 0.0}, "success")["play_sound"] == false,
		"feedback: sfx volume 0 mutes sound"
	)
	check(
		FeedbackPolicy.resolve({"muted": true}, "success")["play_sound"] == false,
		"feedback: muted flag disables sound"
	)
	check(
		FeedbackPolicy.resolve({"music_volume": 0.0}, "music")["play_sound"] == false,
		"feedback: music volume 0 mutes music"
	)
	check(
		FeedbackPolicy.resolve({"master_volume": 0.0}, "music")["play_sound"] == false,
		"feedback: master volume 0 mutes music too"
	)
	check(
		FeedbackPolicy.resolve({"sfx_volume": 0.0}, "music")["play_sound"] == true,
		"feedback: music channel ignores sfx volume"
	)
	var muted: Dictionary = FeedbackPolicy.resolve({"muted": true}, "success")
	check(String(muted["note"]).find("静音") >= 0, "feedback: mute note explains silence")
	var zero: Dictionary = FeedbackPolicy.resolve({"master_volume": 0.0}, "success")
	check(String(zero["note"]).find("音量为 0") >= 0, "feedback: zero volume note explains silence")

func _test_font_scale() -> void:
	var low: Dictionary = FeedbackPolicy.resolve({"font_scale": 0.8}, "success")
	check(is_equal_approx(float(low["glyph_scale"]), 0.8), "feedback: font_scale low boundary 0.8")
	var high: Dictionary = FeedbackPolicy.resolve({"font_scale": 1.6}, "success")
	check(is_equal_approx(float(high["glyph_scale"]), 1.6), "feedback: font_scale high boundary 1.6")
	var below: Dictionary = FeedbackPolicy.resolve({"font_scale": 0.1}, "success")
	check(is_equal_approx(float(below["glyph_scale"]), 0.8), "feedback: font_scale below range clamps to 0.8")
	var above: Dictionary = FeedbackPolicy.resolve({"font_scale": 9.0}, "success")
	check(is_equal_approx(float(above["glyph_scale"]), 1.6), "feedback: font_scale above range clamps to 1.6")
	var invalid: Dictionary = FeedbackPolicy.resolve({"font_scale": "big"}, "success")
	check(is_equal_approx(float(invalid["glyph_scale"]), 1.0), "feedback: bad font_scale type falls back to 1.0")
	var nan: Dictionary = FeedbackPolicy.resolve({"font_scale": NAN}, "success")
	check(is_equal_approx(float(nan["glyph_scale"]), 1.0), "feedback: NaN font_scale falls back to 1.0")

func _test_missing_resources() -> void:
	var no_font: Dictionary = FeedbackPolicy.resolve({"font_available": false}, "success")
	check(no_font["fallback_text"] == true, "feedback: missing font falls back to text")
	check(String(no_font["note"]).find("字体") >= 0, "feedback: missing font note explains fallback")
	var missing_font: Dictionary = FeedbackPolicy.resolve({"missing_font": true}, "success")
	check(missing_font["fallback_text"] == true, "feedback: missing_font alias also falls back")
	var no_audio: Dictionary = FeedbackPolicy.resolve({"audio_available": false}, "success")
	check(no_audio["play_sound"] == false, "feedback: missing audio skips sound")
	check(no_audio["fallback_text"] == false, "feedback: missing audio does not force text fallback")
	check(String(no_audio["note"]).find("音频") >= 0, "feedback: missing audio note explains skip")
	var missing_audio: Dictionary = FeedbackPolicy.resolve({"missing_audio": true}, "success")
	check(missing_audio["play_sound"] == false, "feedback: missing_audio alias skips sound")
	var both: Dictionary = FeedbackPolicy.resolve({"font_available": false, "audio_available": false}, "success")
	check(both["play_sound"] == false and both["fallback_text"] == true, "feedback: both resources missing degrades safely")

func _test_corrupt_preferences() -> void:
	var corrupt := {
		"master_volume": null,
		"sfx_volume": "loud",
		"music_volume": [],
		"font_scale": "big",
		"reduce_motion": 1,
		"muted": "true",
		"font_available": "no",
		"audio_available": 3.5,
	}
	var result: Dictionary = FeedbackPolicy.resolve(corrupt, "success")
	check(result["play_sound"] == true, "feedback: corrupt prefs fall back to default sound")
	check(result["animate"] == true, "feedback: corrupt prefs fall back to animation default")
	check(is_equal_approx(float(result["glyph_scale"]), 1.0), "feedback: corrupt prefs fall back to default glyph scale")
	check(result["fallback_text"] == false, "feedback: corrupt prefs fall back to default font availability")
	check(String(result["note"]).find("无效") >= 0, "feedback: corrupt prefs note reports fallback")

	var out_of_range: Dictionary = FeedbackPolicy.resolve({"sfx_volume": -5.0, "font_scale": 99.0}, "click")
	check(out_of_range["play_sound"] == false, "feedback: negative volume clamps to 0")
	check(is_equal_approx(float(out_of_range["glyph_scale"]), 1.6), "feedback: oversized font clamps to 1.6")
	check(String(out_of_range["note"]).find("夹取") >= 0, "feedback: out-of-range note reports clamping")

func _test_event_routing() -> void:
	var silent: Dictionary = FeedbackPolicy.resolve({}, "silent")
	check(silent["play_sound"] == false, "feedback: silent event has no sound")
	check(silent["animate"] == false, "feedback: silent event has no animation")
	var hover: Dictionary = FeedbackPolicy.resolve({}, "hover")
	check(hover["play_sound"] == false, "feedback: hover stays silent")
	check(hover["animate"] == true, "feedback: hover still animates")
	var music: Dictionary = FeedbackPolicy.resolve({}, "music")
	check(music["play_sound"] == true and music["animate"] == false, "feedback: music event routes to music channel")
	var unknown: Dictionary = FeedbackPolicy.resolve({}, "mystery")
	check(unknown["play_sound"] == true, "feedback: unknown event uses default profile")
	check(unknown["fallback_text"] == false, "feedback: unknown event does not force text fallback")
	check(String(unknown["note"]).find("未知") >= 0, "feedback: unknown event note explains default")
	var blank: Dictionary = FeedbackPolicy.resolve({}, "")
	check(blank["play_sound"] == true, "feedback: empty event uses default profile")
	check(String(blank["note"]).find("事件名为空") >= 0, "feedback: empty event note explains default")
	check(FeedbackPolicy.resolve({}, "SUCCESS")["play_sound"] == true, "feedback: event names are case-insensitive")
