extends SceneTree
## DSH2 Phase 1：战果结算（伤亡/经验/升级/小队计数同步）与异常防护。
## 运行：godot --headless --path apps/dungeon --script res://tests/dsh2_casualties.gd

const Party = preload("res://core/party/party_rules.gd")

var checks: int = 0
var failures: int = 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + label)

func _soldier(id: String, xp: int = 0, level: int = 1, life: int = 0) -> Dictionary:
	return {
		"soldier_id": id, "age": 300, "age_stage": "adult", "profession_id": "unit_militia",
		"level": level, "experience": xp, "lifetime_experience": life,
		"health_status": "healthy", "equipment_ids": [], "traits": [], "is_alive": true,
	}

func _setup() -> Dictionary:
	var p := Party.new()
	var soldiers := {}
	for id in ["soldier_a1", "soldier_a2", "soldier_a3", "soldier_a4"]:
		soldiers[id] = _soldier(id)
	var form := p.form_squad("sq_m1", "unit_militia", ["soldier_a1", "soldier_a2", "soldier_a3", "soldier_a4"], soldiers, 0)
	return {"party": p, "soldiers": soldiers, "squads": [form.squad]}

func _initialize() -> void:
	# 战果：1 死 1 伤 2 存活
	var ctx := _setup()
	var p: RefCounted = ctx.party
	var result := {"result": "win", "xp_per_soldier": 12, "dead_soldier_ids": ["soldier_a1"], "injured_soldier_ids": ["soldier_a2"]}
	var applied: Dictionary = p.apply_battle_result(ctx.soldiers, ctx.squads, result)
	check(bool(applied.ok), "战果应用成功: %s" % str(applied.errors))
	check(String(ctx.soldiers["soldier_a1"].health_status) == "dead" and not bool(ctx.soldiers["soldier_a1"].is_alive), "阵亡标记")
	check(String(ctx.soldiers["soldier_a2"].health_status) == "injured", "负伤标记")
	check(String(ctx.soldiers["soldier_a3"].health_status) == "healthy", "未受伤者保持健康")
	var squad: Dictionary = ctx.squads[0]
	check(int(squad.alive_count) == 3, "存活 3 人（负伤仍算存活）")
	check(int(squad.dead_count) == 1, "阵亡 1 人")
	check(int(squad.injured_count) == 1, "负伤 1 人")
	check(int(squad.initial_count) == 4, "初始人数不变")
	check(int(squad.alive_count) + int(squad.dead_count) == int(squad.initial_count), "守恒：存活+阵亡=初始")
	check(int(ctx.soldiers["soldier_a2"].experience) == 32, "存活与负伤者获得经验 12+20=32")
	check(int(ctx.soldiers["soldier_a1"].lifetime_experience) == 32, "阵亡也记录终身经验")

	# 升级：经验到达阈值
	var ctx2 := _setup()
	ctx2.soldiers["soldier_a1"].experience = 95
	var r2 := {"result": "win", "xp_per_soldier": 30, "dead_soldier_ids": [], "injured_soldier_ids": []}
	var applied2: Dictionary = p.apply_battle_result(ctx2.soldiers, ctx2.squads, r2)
	check(bool(applied2.ok), "第二次战果应用成功")
	check(int(ctx2.soldiers["soldier_a1"].level) == 2, "经验满 100 升到 2 级")
	check(int(ctx2.soldiers["soldier_a1"].experience) == 45, "升级后剩余经验 45（95+50-100）")

	# 异常：同一士兵既死又伤
	var ctx3 := _setup()
	var bad: Dictionary = p.apply_battle_result(ctx3.soldiers, ctx3.squads, {"result": "win", "dead_soldier_ids": ["soldier_a1"], "injured_soldier_ids": ["soldier_a1"]})
	check(not bool(bad.ok), "同一士兵既死又伤被拒")

	# 异常：死亡士兵不在本队
	var ctx4 := _setup()
	var stray: Dictionary = p.apply_battle_result(ctx4.soldiers, ctx4.squads, {"result": "win", "dead_soldier_ids": ["soldier_not_here"]})
	check(not bool(stray.ok), "不在本队的死亡 ID 被拒")

	# 失败也记录经验但不给胜场加成
	var ctx5 := _setup()
	var lose: Dictionary = p.apply_battle_result(ctx5.soldiers, ctx5.squads, {"result": "lose", "xp_per_soldier": 4, "dead_soldier_ids": [], "injured_soldier_ids": []})
	check(bool(lose.ok), "失败也能结算")
	check(int(ctx5.soldiers["soldier_a1"].experience) == 4, "失败只拿基础经验 4")

	print("dsh2_casualties: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
