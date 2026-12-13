extends RefCounted
## 年代记 + 人才生平（任务4 T4-07/T4-08 的组件）。只读事实，按"年"和"人"两个维度重组。
##
## 接口：
##   render_chronicle(facts: Array, summary: Dictionary = {}) -> Dictionary
##     -> {ok, years:[{year,label,entries,counts,text}], talents:[{talent_id,timeline,status}],
##         transitions:{births,adulthoods,retirements,deaths}, total_entries, warnings}
##
## 原则：
##   * 只用人给的事实；没有记录的年份不编故事，只给中性说明；
##   * 人才生平按 talent_id 聚合，离任与死亡分开（死亡影响结局，离任只影响岗位）；
##   * 年龄转变（出生/成年/退休/死亡）按数量汇总，便于与人口统计对账；
##   * 不读存档、不写状态、不联网。

const YEAR_MONTHS := 12

const LABELS := {
	"expedition_departed": "派出远征", "expedition_returned": "远征归来", "expedition_failed": "远征失利",
	"casualty": "出现伤亡", "construction_completed": "建成建筑", "talent_recruited": "招募人才",
	"talent_died": "人才离世", "event_choice": "处理事件", "stronghold_gained": "取得据点",
	"stronghold_lost": "失去据点", "milestone_achieved": "达成里程碑", "harvest_summary": "收成记录",
	"starvation": "出现饥荒", "ending": "本局结束",
	"trade_completed": "完成交易", "border_cleared": "清剿边境", "crisis_defended": "守住危机",
	"crisis_assault": "遭到袭击", "threat_warning": "收到威胁预警", "generation_handover": "交接下一代",
	"talent_assigned": "委任人才", "talent_departed": "人才离任",
	"resident_born": "居民出生", "resident_adulthood": "居民成年", "resident_retired": "居民退休",
	"resident_died": "居民离世",
}

const TALENT_TYPES := ["talent_recruited", "talent_assigned", "talent_departed", "talent_died"]

func render_chronicle(facts: Array, summary: Dictionary = {}) -> Dictionary:
	var warnings: Array[String] = []
	var years: Dictionary = {}
	var talents: Dictionary = {}
	var transitions := {"births": 0, "adulthoods": 0, "retirements": 0, "deaths": 0}
	var order := 0

	for item: Variant in facts:
		order += 1
		if typeof(item) != TYPE_DICTIONARY:
			warnings.append("忽略一条非字典事实")
			continue
		var fact: Dictionary = item
		var type := str(fact.get("type", ""))
		if type.is_empty():
			warnings.append("忽略一条缺少 type 的事实")
			continue
		if not LABELS.has(type):
			warnings.append("未知事实类型：%s" % type)
		var month := int(fact.get("game_month", -1))
		var year := _year_of(month)
		if not years.has(year):
			years[year] = {"year": year, "entries": [], "counts": {}}
		var bucket: Dictionary = years[year]
		bucket["entries"].append({
			"order": order,
			"month": month,
			"type": type,
			"label": str(LABELS.get(type, type)),
			"detail": _detail(fact),
			"fact_id": str(fact.get("fact_id", "")),
		})
		# 带数量的类型（出生/成年/退休/死亡/伤亡）按人数累加，其余按条数累加。
		var weight := 1
		if type in ["resident_born", "resident_adulthood", "resident_retired", "resident_died", "casualty"]:
			weight = maxi(1, int(fact.get("count", fact.get("amount", 1))))
		bucket["counts"][type] = int(bucket["counts"].get(type, 0)) + weight

		match type:
			"resident_born":
				transitions["births"] += maxi(1, int(fact.get("count", 1)))
			"resident_adulthood":
				transitions["adulthoods"] += maxi(1, int(fact.get("count", 1)))
			"resident_retired":
				transitions["retirements"] += maxi(1, int(fact.get("count", 1)))
			"resident_died", "talent_died", "casualty":
				transitions["deaths"] += maxi(1, int(fact.get("count", fact.get("amount", 1))))

		if type in TALENT_TYPES:
			var talent_id := str(fact.get("talent_id", ""))
			if talent_id.is_empty():
				warnings.append("人才事实缺少 talent_id")
				continue
			if not talents.has(talent_id):
				talents[talent_id] = {"talent_id": talent_id, "timeline": [], "status": "unknown"}
			var record: Dictionary = talents[talent_id]
			record["timeline"].append({
				"month": month, "type": type, "label": str(LABELS.get(type, type)),
				"detail": _detail(fact), "fact_id": str(fact.get("fact_id", "")),
			})
			if type == "talent_died":
				record["status"] = "dead"
			elif type == "talent_departed":
				record["status"] = "departed"
			elif type == "talent_assigned":
				record["status"] = "assigned"
			elif record["status"] == "unknown":
				record["status"] = "recruited"

	var year_list: Array = []
	var year_keys: Array = years.keys()
	year_keys.sort()
	for key: Variant in year_keys:
		var bucket: Dictionary = years[key]
		bucket["label"] = "第 %d 年" % int(key)
		bucket["entries"].sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a["month"] == b["month"]:
				return int(a["order"]) < int(b["order"])
			return int(a["month"]) < int(b["month"]))
		bucket["text"] = _year_text(int(key), bucket)
		year_list.append(bucket)

	var talent_list: Array = []
	var talent_keys: Array = talents.keys()
	talent_keys.sort()
	for key: Variant in talent_keys:
		var record: Dictionary = talents[key]
		record["timeline"].sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a["month"]) < int(b["month"]))
		talent_list.append(record)

	return {
		"ok": true,
		"years": year_list,
		"talents": talent_list,
		"transitions": transitions,
		"total_entries": order,
		"source_months": int(summary.get("months_played", 0)),
		"warnings": warnings,
	}

func _year_of(month: int) -> int:
	if month < 0:
		return 0
	return int(floor(float(month) / YEAR_MONTHS)) + 1

func _detail(fact: Dictionary) -> String:
	var parts: Array[String] = []
	for key: String in ["site_id", "building_id", "talent_id", "assignment_id", "event_id",
			"choice_id", "destination_id", "cause", "reason", "amount", "count", "gave", "got"]:
		if fact.has(key):
			parts.append("%s=%s" % [key, str(fact[key])])
	return "，".join(parts)

## 年份摘要只统计出现过的类型，不补写没发生的事。
func _year_text(year: int, bucket: Dictionary) -> String:
	var counts: Dictionary = bucket["counts"]
	if counts.is_empty():
		return "第 %d 年没有可引用的事实；手记留白，不补写。" % year
	var keys: Array = counts.keys()
	keys.sort()
	var parts: Array[String] = []
	for key: Variant in keys:
		parts.append("%s×%d" % [str(LABELS.get(str(key), str(key))), int(counts[key])])
	return "第 %d 年：" % year + "，".join(parts) + "。"
