extends RefCounted
## 任务3 T3-10（2.1）：人口平衡（混龄、出生、成长、退休、自然死亡）。
## 纯计算：读目录 demography 配置 + 上下文，不修改 Kingdom、不写文件、不随机。
## 人口按年龄队列表示：{"children": n, "adults": n, "elders": n}，总人口 = 三者之和。
## 死亡与出生用确定性折算 + 余数累加器，保证同输入同输出（可重放）。

const Catalog = preload("res://core/content/content_catalog.gd")

var _catalog: RefCounted = null

func _data() -> Dictionary:
	if _catalog == null:
		_catalog = Catalog.new()
	return _catalog.catalog()

func config() -> Dictionary:
	var demo = _data().get("demography", null)
	return demo if typeof(demo) == TYPE_DICTIONARY else {}

func brackets() -> Dictionary:
	return config().get("brackets", {"child": [0, 15], "adult": [16, 59], "elder": [60, 120]})

## 初始混龄：按比例拆分总数，保证首局能看到成年与退休。
func initial_cohorts(total: int) -> Dictionary:
	var children := int(floor(total * 0.3))
	var elders := int(floor(total * 0.1))
	var adults := total - children - elders
	if adults < 1:
		adults = 1
		children = maxi(0, children - 1)
	return {"children": children, "adults": adults, "elders": elders, "total": children + adults + elders}

func total(cohorts: Dictionary) -> int:
	return int(cohorts.get("children", 0)) + int(cohorts.get("adults", 0)) + int(cohorts.get("elders", 0))

## 出生判定：住房有空间 + 人均粮食达阈 + 间隔满足。
func birth_check(context: Dictionary) -> Dictionary:
	var cfg: Dictionary = config().get("birth", {})
	var cohorts: Dictionary = context.get("cohorts", {})
	var housing_capacity := int(context.get("housing_capacity", 0))
	var free := housing_capacity - total(cohorts)
	var food := int(context.get("food", 0))
	var people := maxi(1, total(cohorts))
	var per_capita := float(food) / float(people)
	var months_since := int(context.get("months_since_birth", 0))
	var reasons: Array = []
	if free < int(cfg.get("min_free_housing", 1)):
		reasons.append("住房已满")
	if per_capita < float(cfg.get("food_per_capita_threshold", 2)):
		reasons.append("人均粮不足 %.1f" % per_capita)
	if months_since < int(cfg.get("interval_months", 6)):
		reasons.append("距上次出生不足 %d 月" % int(cfg.get("interval_months", 6)))
	var births := 0
	if reasons.is_empty():
		births = clampi(mini(int(cfg.get("max_per_tick", 2)), free), 0, 99)
	return {"births": births, "blocked_by": reasons, "per_capita_food": per_capita, "free_housing": free}

## 月度推进：先出生、再成长、退休、死亡；返回新队列与事实。
func advance_month(context: Dictionary) -> Dictionary:
	var cfg := config()
	var cohorts: Dictionary = {
		"children": int((context.get("cohorts", {}) as Dictionary).get("children", 0)),
		"adults": int((context.get("cohorts", {}) as Dictionary).get("adults", 0)),
		"elders": int((context.get("cohorts", {}) as Dictionary).get("elders", 0)),
	}
	var facts: Array = []
	var birth := birth_check(context)
	if int(birth.births) > 0:
		cohorts.children = int(cohorts.children) + int(birth.births)
		facts.append("births:%d" % int(birth.births))
	# 成年：按固定速率把儿童转为成人（每 12 个月转 1/16 的儿童，向下取整并累加余数）
	var grown := _take(cohorts.children, int(context.get("months", 0)) % 12 == 0, 0.15)
	if grown > 0:
		cohorts.children = int(cohorts.children) - grown
		cohorts.adults = int(cohorts.adults) + grown
		facts.append("aged_up:%d" % grown)
	# 退休：成人按老年年龄阈值转出（用固定 1/20 折算，配合 mortality 形成稳定结构）
	var retired := _take(cohorts.adults, int(context.get("months", 0)) % 12 == 0, 0.1)
	if retired > 0:
		cohorts.adults = int(cohorts.adults) - retired
		cohorts["elders"] = int(cohorts.get("elders", 0)) + retired
		facts.append("retired:%d" % retired)
	# 自然死亡：老年按月死亡率，成人按低死亡率（确定性折算 + 余数）
	var elder_deaths := _take(int(cohorts.get("elders", 0)), true, float(cfg.get("mortality_per_100_elder_months", 3)) / 100.0)
	if elder_deaths > 0:
		cohorts["elders"] = int(cohorts.get("elders", 0)) - elder_deaths
		facts.append("elder_deaths:%d" % elder_deaths)
	var adult_deaths := _take(int(cohorts.adults), true, float(cfg.get("adult_mortality_per_1000_months", 2)) / 1000.0)
	if adult_deaths > 0:
		cohorts.adults = int(cohorts.adults) - adult_deaths
		facts.append("adult_deaths:%d" % adult_deaths)
	return {"cohorts": cohorts, "total": total(cohorts), "facts": facts, "birth_blocked_by": birth.blocked_by}

## 确定性抽取：rate × 基数，向下取整；基数足够大时至少抽 1（避免小population永远不死）。
func _take(base: int, allowed: bool, rate: float) -> int:
	if not allowed or base <= 0 or rate <= 0.0:
		return 0
	var value := int(floor(float(base) * rate))
	if value == 0 and base >= 20 and rate >= 0.05:
		value = 1
	return mini(value, base)

## 两种反例诊断：有房缺粮 / 有粮缺房。
func diagnose(context: Dictionary) -> Dictionary:
	var cohorts: Dictionary = context.get("cohorts", {})
	var people := maxi(1, total(cohorts))
	var housing := int(context.get("housing_capacity", 0))
	var food := int(context.get("food", 0))
	var per_capita := float(food) / float(people)
	var codes: Array = []
	if housing >= people + 2 and per_capita < 2.0:
		codes.append("E_HOUSING_OK_FOOD_SHORT")
	if housing < people + 1 and per_capita >= 2.0:
		codes.append("E_FOOD_OK_HOUSING_FULL")
	return {"codes": codes, "per_capita_food": per_capita, "free_housing": housing - people,
		"advice": _advice(codes)}

func _advice(codes: Array) -> String:
	if codes.has("E_HOUSING_OK_FOOD_SHORT"):
		return "有房缺粮：先保粮（收粮/交易），别急着扩屋。"
	if codes.has("E_FOOD_OK_HOUSING_FULL"):
		return "有粮缺房：扩建住房或推迟接纳流民，否则出生被卡住。"
	return "人口与资源基本匹配。"
