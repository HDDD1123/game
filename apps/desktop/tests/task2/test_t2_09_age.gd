extends SceneTree
## T2-09：出生、年龄分档、成年/退休/自然死亡、人口对账。
## godot --headless --path apps/desktop --script res://tests/task2/test_t2_09_age.gd

const Kingdom = preload("res://core/kingdom.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _advance(g) -> void:
	var pend: Dictionary = g.snapshot().pending
	if not pend.is_empty():
		g.act("reject_refugees", {"event_id": pend.id})
	g.act("advance_month")

func _cohort_sum(g) -> int:
	var c: Dictionary = g.snapshot().cohorts
	return (c.children as Array).size() + (c.adults as Array).size() + (c.elders as Array).size()

func _initialize() -> void:
	var g = Kingdom.new()
	check(_cohort_sum(g) == int(g.snapshot().population), "新局队列与人口一致")
	check(int(g.view().population_cohorts.adults) == 8, "新局 8 名成年")
	check(int(g.view().population_cohorts.elders) == 2, "新局 2 名老年")

	# 成年 -> 退休
	var s: Dictionary = g.snapshot()
	s.content_mode = true
	s.cohorts.adults[7] = 719
	check(g.import_snapshot(s), "设置成年临界年龄")
	_advance(g)
	check(int(g.view().population_cohorts.elders) == 3, "719 月成年在下一月退休")

	# 老年自然死亡
	var s2: Dictionary = g.snapshot()
	s2.cohorts.elders[0] = 959
	check(g.import_snapshot(s2), "设置老年临界年龄")
	var before_pop: int = int(g.snapshot().population)
	_advance(g)
	check(int(g.snapshot().population) == before_pop - 1, "960 月老年自然死亡")
	check(int(g.snapshot().deaths.old_age) >= 1, "自然死亡计入 old_age")

	# 出生：受住房与粮食制约
	var b = Kingdom.new()
	var bs: Dictionary = b.snapshot()
	bs.content_mode = true
	bs.food = 500
	bs.housing = 40
	bs.months = 11
	bs.farm.month = 11
	check(b.import_snapshot(bs), "出生样例导入")
	var pop_before: int = int(b.snapshot().population)
	_advance(b)
	check(int(b.snapshot().population) == pop_before + 1, "住房与粮食充足时出生 1 人")
	check(int(b.view().population_cohorts.children) == 1, "新生儿进入幼年队列")

	# 粮食不足不出生
	var c = Kingdom.new()
	var cs: Dictionary = c.snapshot()
	cs.content_mode = true
	cs.food = 1
	cs.housing = 40
	cs.months = 11
	cs.farm.month = 11
	check(c.import_snapshot(cs), "缺粮样例导入")
	var pop_c: int = int(c.snapshot().population)
	_advance(c)
	check(int(c.snapshot().population) <= pop_c, "粮食不足不出生")

	# 幼年不参军
	var d = Kingdom.new()
	var ds: Dictionary = d.snapshot()
	ds.cohorts = {"children": [10, 20], "adults": [300, 300, 300, 300, 300, 300], "elders": [800, 800]}
	ds.population = 10
	check(d.import_snapshot(ds), "幼年样例导入")
	check(int(d.snapshot().population) == 10, "队列和仍为 10")
	var max_troops: int = 6
	check(not d.act("dispatch", {"site": "ruins", "mode": "explore", "troops": max_troops + 1}).ok, "第 7 人超出成年人数，不能出征")
	check(d.act("dispatch", {"site": "ruins", "mode": "explore", "troops": max_troops}).ok, "6 名成年人可出征（儿童 2、老人 2 留守）")

	# 对账：多个月后仍一致
	var e = Kingdom.new()
	for i in range(24):
		_advance(e)
	check(_cohort_sum(e) == int(e.snapshot().population), "24 月后队列与人口对账")

	# 旧档没有 cohorts 也能导入
	var f = Kingdom.new()
	var fs: Dictionary = f.snapshot()
	fs.erase("cohorts")
	check(f.import_snapshot(fs), "无 cohorts 的旧档可导入")
	check(int(f.view().population_cohorts.adults) == 10, "旧档补齐为成年队列")

	print("T2-09 AGE: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _cohort_sum_fixed(snap: Dictionary) -> int:
	return (snap.cohorts.children as Array).size() + (snap.cohorts.adults as Array).size() + (snap.cohorts.elders as Array).size()
