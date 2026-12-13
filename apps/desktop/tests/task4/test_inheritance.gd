extends SceneTree
## 任务4 T4-13/T4-14 组件测试：遗产预览/幂等领取/两段提交/世代书架。
## 运行：
##   godot --headless --path apps/desktop --script res://tests/task4/test_inheritance.gd

const LegacyService = preload("res://platform/inheritance/legacy_service.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var legacy = LegacyService.new()

	# 1) 预览：10% 向下取整 + 封顶 + 研究点上限
	var preview: Dictionary = legacy.preview({"food": 123, "wood": 456, "ore": 99}, 5)
	check(preview.ok, "预览成功")
	check(preview.carried.food == 12, "粮 123 的 10% 向下取整为 12")
	check(preview.carried.wood == 20, "木 456 的 10% 被封顶到 20")
	check(preview.carried.ore == 8, "矿 99 的 10% 被封顶到 8")
	check(preview.research_points == 2, "研究点最多 2")
	check(preview.capped_keys.has("wood") and preview.capped_keys.has("ore"), "封顶项被标出")

	var zero: Dictionary = legacy.preview({}, 0)
	check(zero.carried.food == 0 and zero.carried.wood == 0 and zero.carried.ore == 0, "空库存不带遗产")
	var negative: Dictionary = legacy.preview({"food": -50, "wood": 5, "ore": 0}, 0)
	check(negative.carried.food == 0 and negative.carried.wood == 0, "负数被当作 0，不出现负遗产")

	# 2) 收据：登记一次；重复登记被拒；账本不变
	var ledger: Dictionary = legacy.empty_ledger()
	check(not legacy.is_claimed(ledger, "run-1"), "新账本未领取")
	var first: Dictionary = legacy.claim(ledger, "run-1", "run-0")
	check(first.ok and first.receipt.run_id == "run-1", "第一次登记成功并给收据")
	ledger = first.ledger
	check(legacy.is_claimed(ledger, "run-1"), "账本记录已领取")

	var before: Dictionary = ledger.duplicate(true)
	var again: Dictionary = legacy.claim(ledger, "run-1")
	check(not again.ok and again.reason == "already-claimed", "重复登记被拒")
	check(again.ledger == before, "重复登记不改账本")

	var missing: Dictionary = legacy.claim(ledger, "")
	check(not missing.ok and missing.reason == "missing-run-id", "缺 run_id 被拒")

	# 3) 两段提交：写入失败 -> committed=false，收据仍可重试
	var payload: Dictionary = legacy.preview({"food": 100, "wood": 100, "ore": 100}, 1)
	var refused: Dictionary = legacy.commit(payload, "run-2", func(_body): return false)
	check(not refused.ok and refused.committed == false, "新局拒绝写入时不提交")
	var accepted: Dictionary = legacy.commit(payload, "run-2", func(body): return body.new_run == "run-2")
	check(accepted.ok and accepted.committed, "新局接受后提交成功")
	check(accepted.body.carried.food == 10 and accepted.body.research_points == 1, "提交内容与预览一致")
	var no_writer: Dictionary = legacy.commit(payload, "run-2", Callable())
	check(not no_writer.ok, "没有写入回调时不提交")

	# 4) 书架：当前/祖代/已领取分组；查看祖代不领取
	var shelf_ledger: Dictionary = legacy.empty_ledger()
	shelf_ledger = legacy.claim(shelf_ledger, "run-0", "").ledger
	shelf_ledger = legacy.claim(shelf_ledger, "run-1", "run-0").ledger
	var shelf: Dictionary = legacy.shelf(shelf_ledger, "run-1")
	check(shelf.current.run_id == "run-1", "当前局在 current")
	check(shelf.claimed.size() == 1 and shelf.claimed[0].run_id == "run-0", "已领取的祖代进 claimed")
	check(shelf.claimed[0].can_continue == false, "已领取的祖代不可再次继续领取")
	check(shelf.ancestors.is_empty(), "没有未领取的祖代时 ancestors 为空")
	check(shelf.note.find("不会触发领取") >= 0, "书架文案说明查看不等于领取")

	# 5) 未领取的祖代可以继续（can_continue=true）
	var pending_ledger: Dictionary = legacy.claim(legacy.empty_ledger(), "run-9", "").ledger
	var pending_shelf: Dictionary = legacy.shelf({"version": 1, "generations": [{"run_id": "run-9", "parent_run_id": "", "receipt_id": "r9"}], "claimed": []}, "run-10")
	check(pending_shelf.ancestors.size() == 1 and pending_shelf.ancestors[0].can_continue, "未领取祖代可继续")

	# 6) 同一局点两次（模拟"连续点击领取"）只产生一条收据
	var click_ledger: Dictionary = legacy.empty_ledger()
	var c1: Dictionary = legacy.claim(click_ledger, "run-x", "run-0")
	var c2: Dictionary = legacy.claim(c1.ledger, "run-x", "run-0")
	check(c1.ok and not c2.ok, "连续点击只成功一次")
	check((c1.ledger.generations as Array).size() == 1, "账本里只有一条收据")

	print("TASK4 INHERITANCE TESTS: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
