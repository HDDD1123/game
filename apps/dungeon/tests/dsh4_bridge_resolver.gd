extends RefCounted
## DSH6 整合用 resolver：把 DSH4 ExplorationService 的 BattleRequest 交给 DSH3 Dsh1Bridge（真实 DSH1 引擎 + 八悖论钩子）。
const Dsh1Bridge = preload("res://core/enemies/dsh1_bridge.gd")

func resolve(request: Dictionary) -> Dictionary:
	var result: Dictionary = Dsh1Bridge.simulate_battle(request)
	return result
