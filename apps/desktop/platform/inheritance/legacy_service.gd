extends RefCounted
## 遗产与世代收据（任务4 T4-13 的组件部分，等 T2-16/17 的真世代接口）。
##
## 本轮实现的契约（与 2.1 试验规则一致）：
##   * 已入库净额：粮/木/矿各取 10%，向下取整，封顶 30/20/8；
##   * 研究点最多携带 2 点（可重分配由 T2 决定，这里只做上限）；
##   * 领取必须幂等：同一 run_id 无论点几次、退出重进、恢复旧局，只发一次；
##   * 领取是"两段式"：先写收据（claim），再提交到新局（commit）；任一步失败都不算领取成功。
##
## 不做的事：不创建新局、不写存档文件、不判断"这一局是否已结束"——这些属于 T2。

const PERCENT := 0.1
const CAPS := {"food": 30, "wood": 20, "ore": 8}
const MAX_RESEARCH_POINTS := 2
const LEDGER_VERSION := 1

## 预览：只算数，不写任何状态。
func preview(stock: Dictionary, research_points: int = 0) -> Dictionary:
	var carried := {}
	for key: String in CAPS.keys():
		var raw: Variant = stock.get(key, 0)
		var value := 0
		if typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT:
			value = int(floor(maxf(float(raw), 0.0) * PERCENT))
		carried[key] = mini(value, int(CAPS[key]))
	var points := clampi(research_points, 0, MAX_RESEARCH_POINTS)
	return {
		"ok": true,
		"carried": carried,
		"research_points": points,
		"capped_keys": _capped_keys(stock, carried),
		"message": "遗产按已入库净额的 10% 计算（粮≤30、木≤20、矿≤8），研究点最多 2 点。",
	}

func _capped_keys(stock: Dictionary, carried: Dictionary) -> Array[String]:
	var capped: Array[String] = []
	for key: String in CAPS.keys():
		var raw: Variant = stock.get(key, 0)
		if typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT:
			if int(floor(maxf(float(raw), 0.0) * PERCENT)) > int(CAPS[key]):
				capped.append(key)
	return capped

## 收据账本：{"version":1,"generations":[{"run_id","parent_run_id","receipt_id"}],"claimed":[run_id...]}
func empty_ledger() -> Dictionary:
	return {"version": LEDGER_VERSION, "generations": [], "claimed": []}

func is_claimed(ledger: Dictionary, run_id: String) -> bool:
	var claimed: Variant = ledger.get("claimed", [])
	return typeof(claimed) == TYPE_ARRAY and claimed.has(run_id)

## 第一步：登记收据。已领过就返回 ok=false + already-claimed，不改账本。
func claim(ledger: Dictionary, run_id: String, parent_run_id: String = "") -> Dictionary:
	if run_id.is_empty():
		return {"ok": false, "reason": "missing-run-id", "message": "缺少 run_id，不能登记遗产。", "ledger": ledger}
	if is_claimed(ledger, run_id):
		return {"ok": false, "reason": "already-claimed", "message": "这一局的遗产已经领取过，不会重复发放。", "ledger": ledger}
	var next: Dictionary = ledger.duplicate(true)
	next["claimed"] = (next.get("claimed", []) as Array) + [run_id]
	var receipt := {
		"run_id": run_id,
		"parent_run_id": parent_run_id,
		"receipt_id": "receipt-%s-%d" % [run_id, (next.get("generations", []) as Array).size() + 1],
	}
	next["generations"] = (next.get("generations", []) as Array) + [receipt]
	return {"ok": true, "reason": "claimed", "message": "已登记遗产收据。", "ledger": next, "receipt": receipt}

## 第二步：把遗产写进新局。调用方传入真正的写入回调；失败时账本不保留收据。
func commit(payload: Dictionary, new_run: String, writer: Callable) -> Dictionary:
	if not payload.get("ok", false):
		return {"ok": false, "message": "没有可提交的遗产。", "committed": false}
	if new_run.is_empty():
		return {"ok": false, "message": "缺少新局 ID，未提交。", "committed": false}
	var body := {"new_run": new_run, "carried": payload["carried"], "research_points": payload["research_points"]}
	if not writer.is_valid():
		return {"ok": false, "message": "没有提供写入回调，未提交。", "committed": false}
	var accepted: Variant = writer.call(body)
	if accepted is bool and accepted == false:
		return {"ok": false, "message": "新局拒绝写入，收据作废（可重试）。", "committed": false}
	return {"ok": true, "message": "遗产已提交到新局。", "committed": true, "body": body}

## 书架视图（T4-14 的数据部分）：分出祖代/当前/已领取/可继续。
func shelf(ledger: Dictionary, current_run: String = "") -> Dictionary:
	var generations: Array = ledger.get("generations", []) if typeof(ledger.get("generations")) == TYPE_ARRAY else []
	var claimed: Array = ledger.get("claimed", []) if typeof(ledger.get("claimed")) == TYPE_ARRAY else []
	var ancestors: Array = []
	var entry_for_current: Dictionary = {}
	var claimed_rows: Array = []
	for item: Variant in generations:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var row: Dictionary = item
		var run_id := str(row.get("run_id", ""))
		var row_view := {
			"run_id": run_id,
			"parent_run_id": str(row.get("parent_run_id", "")),
			"claimed": claimed.has(run_id),
			"can_continue": not claimed.has(run_id),
			"receipt_id": str(row.get("receipt_id", "")),
		}
		if run_id == current_run:
			entry_for_current = row_view
		elif row_view["claimed"]:
			claimed_rows.append(row_view)
		else:
			ancestors.append(row_view)
	return {
		"ancestors": ancestors,
		"current": entry_for_current,
		"claimed": claimed_rows,
		"note": "查看祖代不会触发领取；只有当前局结束后才能在书架里领取。",
	}
