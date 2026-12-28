extends SceneTree
## DSH6 整合冒烟（2026-12-28）：DSH3 丰富敌人 → 我的 _battle_request → Dsh1Bridge（真实 DSH1 引擎 + 八悖论钩子）。
## 不属于 DSH3 的 6 套测试，只验证“整合层真的把它们串起来了”。
const Contracts = preload("res://core/contracts/contracts.gd")
const Presets = preload("res://core/integration/presets.gd")
const ExpeditionService = preload("res://core/integration/expedition_service.gd")
const Dsh1Bridge = preload("res://core/enemies/dsh1_bridge.gd")
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")
const RewardGenerator = preload("res://core/rewards/reward_generator.gd")
var checks: int = 0
var failures: int = 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("FAIL: " + label)

func _initialize() -> void:
	var state: Dictionary = Presets.normal_starter()
	var req: Dictionary = ExpeditionService.build_default_request(state, {"control_mode": "manual", "expedition_id": "exp_dsh3_flow"})
	check(ExpeditionService.start(state, req).ok, "正常开局开始远征")
	var exp: Dictionary = state.expedition
	var goblin: Dictionary = EnemyCatalog.to_battle_unit("enemy_goblin", 2, {"depth": 3})
	check(str(goblin.get("module", "")) == "DSH3", "DSH3 丰富敌人带 module=DSH3")
	check((goblin.get("skills", []) as Array).size() >= 1, "丰富敌人带 DSH3 技能")
	var stage := {"stage_id": "stage_dsh3_enriched_test", "name": "DSH3 丰富敌人测试", "kind": "normal", "enemy_units": [goblin]}
	var battle: Dictionary = ExpeditionService._battle_request(state, exp, stage)
	check(Contracts.validate_battle_request(battle).ok, "整合请求通过 BattleRequest 契约：" + Contracts.summary(Contracts.validate_battle_request(battle)))
	check(str((battle.enemy_units[0] as Dictionary).get("module", "")) == "DSH3", "丰富敌人原样进入 BattleRequest（交给桥适配）")
	var r1: Dictionary = Dsh1Bridge.simulate_battle(battle)
	var r2: Dictionary = Dsh1Bridge.simulate_battle(battle)
	check(not r1.is_empty(), "桥 + 真实 DSH1 引擎产出 BattleResult")
	check(Contracts.validate_battle_result(r1).ok, "桥结果通过 BattleResult 契约：" + Contracts.summary(Contracts.validate_battle_result(r1)))
	check(r1 == r2, "同请求同种子两次结果逐字段一致")
	var defeated: Array = (r1.get("reward_facts", {}) as Dictionary).get("defeated_enemy_ids", [])
	if str(r1.get("result", "")) == "win":
		check(defeated.has("enemy_goblin"), "胜利时 reward_facts 保留真实 enemy_goblin ID")

	# 带悖论的黑暗悖论体：经同一路径（桥自动转换 + 八悖论钩子）
	var r3: Dictionary = {}
	var built: Dictionary = EnemyCatalog.build_paradox_entity("enemy_goblin", ["paradox_schrodinger"], {"count": 1, "depth": 3})
	check(bool(built.get("ok", false)), "DSH3 构造悖论体成功")
	if bool(built.get("ok", false)):
		var unit: Dictionary = built.get("unit", {})
		var stage2 := {"stage_id": "stage_dsh3_paradox_test", "name": "悖论体测试", "kind": "elite", "enemy_units": [unit]}
		var battle2: Dictionary = ExpeditionService._battle_request(state, exp, stage2)
		check(Contracts.validate_battle_request(battle2).ok, "悖论体请求通过契约")
		r3 = Dsh1Bridge.simulate_battle(battle2)
		check(not r3.is_empty() and Contracts.validate_battle_result(r3).ok, "悖论体经桥打到 BattleResult 且过契约")
		var has_paradox_effect := false
		for ev in r3.get("events", []):
			if ev is Dictionary and str(ev.get("type", "")).contains("dsh3_paradox"):
				has_paradox_effect = true
		for fx in r3.get("triggered_effects", []):
			if str(fx).contains("dsh3_paradox"):
				has_paradox_effect = true
		check(has_paradox_effect, "真实 DSH1 引擎里 DSH3 悖论钩子有触发记录")

	# DSH6 接入：DSH3 悖论体 → 对应碎片（静态映射）
	var drops: Array = RewardGenerator.fragments_for_defeated(["enemy_goblin__paradox_schrodinger"])
	check(drops.size() == 1 and str(drops[0].get("target_id", "")) == "fragment_schrodinger" and Contracts.validate_reward(drops[0]).ok, "DSH3 悖论体→对应碎片映射产出合法 RewardData")
	check(RewardGenerator.fragments_for_defeated(["enemy_goblin"]).is_empty(), "普通敌人不走静态碎片映射")
	if str(r3.get("result", "")) == "win":
		var defeated_ids: Array = ((r3.get("reward_facts", {}) as Dictionary) if r3.get("reward_facts") is Dictionary else {}).get("defeated_enemy_ids", [])
		check(defeated_ids.has("enemy_goblin__paradox_schrodinger"), "真实结果 reward_facts 保留复合 enemy id（喂给碎片映射）")

	print("DUNGEON DSH3 FLOW: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)
