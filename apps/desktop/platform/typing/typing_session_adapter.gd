extends RefCounted
## 输入桥 → 会话控制器的适配器（任务4 T4-12 的组件部分，等 T2 的 SessionController 真实接线）。
##
## 规则（来自 2.1 任务书与四机接口约定）：
##   * 默认关闭；只有 set_intent(true) 才允许开启助手；
##   * 暂停 / 满田 / 读档 / 退出：立即 stop + drain 丢弃，积压不补发；
##   * 恢复时只有"用户意图仍开启"才建立新会话；
##   * 每次最多提交一次 assist_farm，count 来自 drain，不碰助耕倍率与时间；
##   * 助手故障（bridge.status().last_error 非空 / helper_running=false）不影响主玩法，只停自己。

var _bridge = null
var _session = null
var _intent := false
var _blocked_reason := ""
var _last_error := ""
var _helper_path := ""
var _crashed := false

func attach(bridge, session) -> void:
	_bridge = bridge
	_session = session
	_intent = false
	_blocked_reason = ""
	_last_error = ""

func set_intent(enabled: bool, helper_path: String = "") -> Dictionary:
	_intent = enabled
	if not helper_path.is_empty():
		_helper_path = helper_path
	if enabled:
		_crashed = false  # 用户重新开启 = 明确重试
	if not enabled:
		_shutdown("intent-off")
		return {"ok": true, "message": "已关闭后台输入，计数缓存清空。"}
	if _bridge == null:
		return {"ok": false, "message": "没有可用的输入桥。"}
	var result: Dictionary = _bridge.start(helper_path)
	if not result.get("ok", false):
		_last_error = str(result.get("message", "start-failed"))
		return result
	return {"ok": true, "message": "后台输入已开启（新建会话）。"}

## 由调用方在每月暂停、满田、读档、退出时调用；幂等。
func block(reason: String) -> void:
	_blocked_reason = reason
	_shutdown(reason)

func unblock() -> Dictionary:
	_blocked_reason = ""
	if not _intent:
		return {"ok": true, "message": "用户未开启后台输入，保持关闭。"}
	if _bridge == null:
		return {"ok": false, "message": "没有可用的输入桥。"}
	return {"ok": true, "message": "可继续；下一次 pump 会建立新会话。"}

func after_load() -> void:
	# 读档后旧会话的计数一律作废，不补发。
	_shutdown("load")

## 每个 tick 调用一次。can_grow=false 表示当前不允许提交（暂停/满田/事件）。
func pump(can_grow: bool) -> Dictionary:
	if not can_grow:
		_shutdown("cannot-grow")
		return {"ok": false, "submitted": 0, "message": "当前不允许提交，缓存已清空。"}
	if not _intent or _bridge == null or _session == null:
		return {"ok": false, "submitted": 0, "message": "未开启或未接线。"}
	if not str(_blocked_reason).is_empty():
		return {"ok": false, "submitted": 0, "message": "当前被阻塞：%s" % _blocked_reason}
	if _bridge.status().get("helper_running", false) == false:
		var bridge_error := str(_bridge.status().get("last_error", ""))
		if not bridge_error.is_empty() or _crashed:
			# 助手自己退出了：不自动重启掩盖故障，等用户重新开启（避免"崩了又自己起来"的假象）。
			_crashed = true
			_last_error = bridge_error if not bridge_error.is_empty() else "helper-exited"
			_bridge.drain_count()
			return {"ok": false, "submitted": 0, "message": "助手已退出，需重新开启；本次不提交。"}
		# 被我们主动停掉（暂停/读档）：只要用户意图还在，就建立**新会话**（不补发旧计数）。
		var restart: Dictionary = _bridge.start(_helper_path)
		if not restart.get("ok", false):
			_last_error = str(restart.get("message", "spawn-failed"))
			return {"ok": false, "submitted": 0, "message": "无法建立新会话：%s" % _last_error}
	var count: int = int(_bridge.drain_count())
	if count <= 0:
		return {"ok": true, "submitted": 0, "message": "没有新的计数。"}
	var reply: Dictionary = _session.command("assist_farm", {"source": "typing", "count": count})
	if not reply.get("ok", false):
		return {"ok": false, "submitted": 0, "message": "内核拒绝：%s" % reply.get("message", "")}
	return {"ok": true, "submitted": count, "message": "已提交 %d 次打字助耕。" % count}

func status() -> Dictionary:
	return {
		"intent": _intent,
		"blocked_reason": _blocked_reason,
		"last_error": _last_error,
		"bridge_attached": _bridge != null,
		"session_attached": _session != null,
	}

func _shutdown(reason: String) -> void:
	if _bridge == null:
		return
	_bridge.drain_count()  # 丢弃积压，不保留到恢复后
	_bridge.stop()
	if reason == "helper-not-running":
		_last_error = "helper-exited"
