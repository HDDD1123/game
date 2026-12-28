extends SceneTree
## DSH2 Phase 1 数据自检：6 基础职业、6+ 军事人才、技能与 ModifierData。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_data.gd

const Party = preload("res://core/party/party_rules.gd")
const Talents = preload("res://core/party/talent_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var p := Party.new()
	var t := Talents.new()

	var data := p.validate_data()
	check(bool(data.ok), "兵种与人才数据校验通过: %s" % str(data.errors))
	check(int(data.professions) == 6, "6 种基础职业")
	check(int(data.talents) >= 6, "至少 6 名人才")
	check(p.profession("unit_militia").get("promotable_to", []).size() == 5, "民兵可转 5 种职业")
	check(p.profession("unit_shield").get("attack_range", 0) == 1, "盾兵近战射程 1")
	check(p.profession("unit_archer").get("attack_range", 0) == 3, "弓箭手射程 3")
	check(p.profession("unit_healer").get("role", "") == "support", "牧师为支援")
	check(not p.profession("unit_militia").get("promotable_to", []).is_empty(), "职业转职表存在")

	var talent_data := t.validate_data()
	check(bool(talent_data.ok), "人才能力数据校验通过: %s" % str(talent_data.errors))
	for tid in ["talent_marshal", "talent_ranger", "talent_guardian", "talent_summoner", "talent_banner", "talent_berserker"]:
		check(not p.talent(tid).is_empty(), "设计目标人才存在: " + tid)
		check(not t.ability(tid).is_empty(), "人才有 ability: " + tid)
	check(p.talent("talent_marshal").get("automation_capabilities", []).has("auto_expedition"), "元帅可自动远征")
	check(t.command_modifiers("talent_guardian").size() == 1, "重甲统领有 1 条指挥修正")
	check(t.command_modifiers("talent_berserker").size() == 2, "狂战领主有攻防两条修正")

	print("dsh2_data: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
