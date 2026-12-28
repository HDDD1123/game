extends RefCounted
## 战斗入口（DSH1）：simulate_battle(request: Dictionary) -> Dictionary。
## 输入 BattleRequest / 输出 BattleResult，均为 JSON 可序列化 Dictionary。
## 同请求 + 同 random_seed 结果逐字段一致（不依赖时钟、UI、文件系统）。

const Contracts = preload("res://core/contracts/contracts.gd")
const CombatEngine = preload("res://core/combat/combat_engine.gd")


static func simulate_battle(request: Dictionary) -> Dictionary:
	var check: Dictionary = Contracts.validate_battle_request(request)
	if not bool(check.get("ok", false)):
		return {}
	var engine = CombatEngine.new()
	engine.setup(request)
	engine.run_to_end()
	return engine.get_result()


static func simulate_units(friendly_units: Array, enemy_units: Array, seed_value: int = 1,
		width: int = 8, height: int = 4, max_time_ms: int = 120000) -> Dictionary:
	## 便捷入口：只要两边单位数组即可模拟（用于测试/批量）。
	var request := {
		"battle_id": "battle_adhoc_%d" % int(abs(seed_value)),
		"expedition_id": "exp_adhoc",
		"stage_id": "stage_adhoc",
		"friendly_units": friendly_units,
		"enemy_units": enemy_units,
		"formation": {"positions": {}},
		"battlefield_config": {"width": width, "height": height, "max_time_ms": max_time_ms},
		"active_modifiers": [],
		"random_seed": int(seed_value),
	}
	return simulate_battle(request)


static func create_engine(request: Dictionary):
	## 供 UI/DSH5 使用：返回可逐步推进的引擎（支持暂停/加速/事件流）。
	var engine = CombatEngine.new()
	engine.setup(request)
	return engine
