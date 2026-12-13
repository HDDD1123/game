extends RefCounted
## 危机通告（任务4 T4-11）：把威胁状态翻译成"能不能打扰玩家、怎么提醒"。
##
## 四种状态必须区分：
##   warning    预警（还有几个月）
##   imminent   即将袭击（下一步就发生）
##   settled    已结算（守住了/清剿完成）
##   recaptured 夺回（失守后又拿回来）
##
## 硬约束：**永不抢焦点**（focus_steal 恒为 false）；静音与减少动画来自偏好；
## 信息不足时返回 unknown，不编造"预计损失"这类没给的数字。

const STATES := ["warning", "imminent", "settled", "recaptured"]

const TITLES := {
	"warning": "边境预警",
	"imminent": "袭击在即",
	"settled": "危机结算",
	"recaptured": "据点夺回",
	"unknown": "边境消息",
}

func describe(state: Dictionary, prefs: Dictionary = {}) -> Dictionary:
	var kind := str(state.get("state", ""))
	if not (kind in STATES):
		return {
			"ok": false,
			"state": "unknown",
			"title": TITLES["unknown"],
			"text": "收到一条边境消息，但没有足够信息判断是哪一类；手记只记下收到的时间。",
			"urgency": 0,
			"sound": false,
			"animate": false,
			"focus_steal": false,
			"dismissible": true,
		}

	var muted := bool(prefs.get("muted", false))
	var volume := float(prefs.get("sfx_volume", 0.8))
	var reduce_motion := bool(prefs.get("reduce_motion", false))
	var sound_allowed := (not muted) and volume > 0.0

	var text := ""
	var urgency := 0
	var sound := false
	match kind:
		"warning":
			var months := int(state.get("months_left", -1))
			urgency = 1
			sound = sound_allowed
			text = "边境传来预警：还有 %d 个月的处理时间，清剿、驻守或付物资都能改变结果。" % months \
				if months >= 0 else "边境传来预警，但没给剩余月份；先看一眼地图再决定。"
		"imminent":
			urgency = 3
			sound = sound_allowed
			text = "袭击即将发生：这一轮不打完，下一轮就会落在城防上。"
		"settled":
			urgency = 0
			sound = false
			var outcome := str(state.get("outcome", ""))
			text = "危机已结算（%s）。损失与收获都写进了册页，可以回看。" % outcome \
				if not outcome.is_empty() else "危机已结算，结果写进了册页。"
		"recaptured":
			urgency = 1
			sound = sound_allowed
			text = "失守的据点被夺回；重新驻守需要人手，产出不会立刻恢复。"

	var animate := (not reduce_motion) and urgency >= 2
	return {
		"ok": true,
		"state": kind,
		"title": TITLES[kind],
		"text": text,
		"urgency": urgency,
		"sound": sound,
		"animate": animate,
		"focus_steal": false,
		"dismissible": true,
		"snooze_months": 1 if kind == "warning" else 0,
	}
