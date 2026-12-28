extends RefCounted
## 《桌面王国》地下城自走棋战斗内核（DSH1，阶段一，独立可测）。
## 不依赖任何 UI 节点；同请求 + 同 random_seed 结果完全一致。
## 输入/输出字段遵循 core/contracts/contracts.gd（schema_version = 1）。

const CombatHooks = preload("res://core/combat/combat_hooks.gd")

const TICK_MS := 100
const DEFAULT_MAX_MS := 120000
const MAX_TICKS := 6000
const MAX_UNITS := 64
const MAX_SUMMONS := 24
const DEFAULT_COOLDOWN_MS := 5000
const DEFAULT_DOT_INTERVAL_MS := 1000

var battle_id := ""
var width := 8
var height := 4
var max_ms := DEFAULT_MAX_MS
var elapsed_ms := 0
var finished := false
var result := ""
var paused := false
var speed := 1.0
var rng := RandomNumberGenerator.new()
var hooks = CombatHooks.new()
var units: Array = []
var events: Array = []
var log_lines: Array = []
var triggered_effects: Array = []
var active_modifiers: Array = []
var _next_uid := 1
var _tick_count := 0
var _accum_ms := 0.0
var _summoned := 0
var _event_seq := 0
var _soldier_seen := {}
var _started := false


# ---------------------------------------------------------------- public API

func setup(request: Dictionary) -> void:
	_reset()
	battle_id = str(request.get("battle_id", ""))
	rng.seed = int(request.get("random_seed", 0))
	var config: Dictionary = request.get("battlefield_config", {})
	width = maxi(1, int(config.get("width", 8)))
	height = maxi(1, int(config.get("height", 4)))
	max_ms = maxi(1000, int(config.get("max_time_ms", DEFAULT_MAX_MS)))
	active_modifiers = (request.get("active_modifiers", []) as Array).duplicate(true)
	_register_builtin_hooks()
	var formation: Dictionary = request.get("formation", {})
	var positions: Dictionary = formation.get("positions", {})
	var enemy_positions: Dictionary = formation.get("enemy_positions", {})
	var friendly: Array = request.get("friendly_units", [])
	for i in range(friendly.size()):
		var entry: Dictionary = friendly[i]
		var key := str(entry.get("squad_id", entry.get("unit_id", "")))
		var pos := int(positions.get(str(entry.get("unit_id", "")), positions.get(key, i)))
		var cell := _friendly_cell(pos, i)
		if cell.x < 0:
			continue
		_add_unit(entry, "friendly", cell)
	var enemies: Array = request.get("enemy_units", [])
	for i in range(enemies.size()):
		var entry2: Dictionary = enemies[i]
		var key2 := str(entry2.get("unit_id", ""))
		var epos := int(enemy_positions.get(key2, i))
		var cell2 := _enemy_cell(epos, i)
		if cell2.x < 0:
			continue
		_add_unit(entry2, "enemy", cell2)
	_started = true
	_emit("battle_start", {})


func run_to_end() -> String:
	var guard := 0
	while not finished and guard < MAX_TICKS:
		_tick()
		guard += 1
	if not finished:
		finished = true
		result = "timeout"
		_emit("battle_end", {"result": result})
	return result


func advance(real_delta_ms: float) -> void:
	## UI 播放用：按真实时间推进（受 paused/speed 影响），固定步长保证确定性。
	if paused or finished:
		return
	_accum_ms += maxf(0.0, real_delta_ms) * speed
	var guard := 0
	while _accum_ms >= TICK_MS and not finished and guard < MAX_TICKS:
		_accum_ms -= TICK_MS
		_tick()
		guard += 1


func set_paused(value: bool) -> void:
	paused = value


func set_speed(value: float) -> void:
	speed = clampf(value, 0.1, 16.0)


func drain_events() -> Array:
	var out := events.duplicate(true)
	events.clear()
	return out


func get_result() -> Dictionary:
	var friendly_alive := 0
	var enemy_alive := 0
	var surviving: Array = []
	var dead_ids: Array = []
	var injured_ids: Array = []
	var remaining: Dictionary = {}
	var dealt := 0.0
	var taken := 0.0
	for unit in units:
		var side := str(unit.side)
		if side == "friendly":
			if bool(unit.alive):
				friendly_alive += 1
			var target_key := str(unit.squad_id) if str(unit.squad_id) != "" else str(unit.unit_id)
			for pos in [str(unit.squad_id) if str(unit.squad_id) != "" else str(unit.unit_id), str(unit.unit_id)]:
				if not target_key in remaining:
					remaining[target_key] = int(round(float(unit.hp)))
			surviving.append({
				"unit_id": str(unit.unit_id), "squad_id": str(unit.squad_id),
				"alive_count": int(unit.alive_count), "injured_count": int(unit.injured_count),
				"dead_count": int(unit.dead_count),
				"remaining_health": int(round(float(unit.hp))),
			})
			for sid in unit.dead_ids:
				if not dead_ids.has(sid):
					dead_ids.append(sid)
			if bool(unit.alive):
				for sid in unit.injured_ids:
					if not dead_ids.has(sid) and not injured_ids.has(sid):
						injured_ids.append(sid)
			dealt += float(unit.damage_dealt)
			taken += float(unit.damage_taken)
		else:
			if bool(unit.alive):
				enemy_alive += 1
	if not finished:
		_begin_end()
	var defeated: Array = []
	for unit in units:
		if str(unit.side) == "enemy" and not bool(unit.alive):
			defeated.append({"unit_id": str(unit.unit_id), "count": int(unit.count)})
	var win := result == "win"
	var state_result := {
		"battle_id": battle_id, "result": result,
		"duration": int(elapsed_ms / 1000.0),
		"surviving_units": surviving,
		"dead_soldier_ids": dead_ids,
		"injured_soldier_ids": injured_ids,
		"talent_status": {},
		"remaining_health": remaining,
		"damage_statistics": {"dealt": int(round(dealt)), "taken": int(round(taken))},
		"defeated_enemies": defeated,
		"triggered_effects": triggered_effects.duplicate(true),
		"event_log": log_lines.duplicate(),
		"events": events.duplicate(true),
		"reward_facts": {
			"stage_cleared": win,
			"first_clear_candidate": win,
			"defeated_enemy_ids": _unique_defeated_ids(defeated),
		},
	}
	return state_result


func _unique_defeated_ids(defeated: Array) -> Array:
	var ids: Array = []
	for entry in defeated:
		var uid := str(entry.get("unit_id", ""))
		if not ids.has(uid):
			ids.append(uid)
	return ids


# ---------------------------------------------------------------- setup

func _reset() -> void:
	units.clear()
	events.clear()
	log_lines.clear()
	triggered_effects.clear()
	elapsed_ms = 0
	finished = false
	result = ""
	paused = false
	speed = 1.0
	_next_uid = 1
	_tick_count = 0
	_accum_ms = 0.0
	_summoned = 0
	_event_seq = 0
	_soldier_seen = {}
	_started = false


func _friendly_cell(pos: int, fallback: int) -> Vector2i:
	var p := pos if pos >= 0 else fallback
	var col := p % 3
	var row := int(p / 3.0) % height
	col = clampi(col, 0, width - 1)
	return _nearest_free(Vector2i(col, row))


func _enemy_cell(pos: int, fallback: int) -> Vector2i:
	var p := pos if pos >= 0 else fallback
	var col := width - 1 - (p % 3)
	var row := int(p / 3.0) % height
	col = clampi(col, 0, width - 1)
	return _nearest_free(Vector2i(col, row))


func _nearest_free(origin: Vector2i) -> Vector2i:
	if not _occupied(origin.x, origin.y):
		return origin
	for radius in range(1, width + height + 1):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if absi(dx) != radius and absi(dy) != radius:
					continue
				var c := origin.x + dx
				var r := origin.y + dy
				if c >= 0 and c < width and r >= 0 and r < height and not _occupied(c, r):
					return Vector2i(c, r)
	return Vector2i(-1, -1)


func _occupied(col: int, row: int) -> bool:
	for unit in units:
		if bool(unit.alive) and int(unit.col) == col and int(unit.row) == row:
			return true
	return false


func _add_unit(entry: Dictionary, side: String, cell: Vector2i) -> Dictionary:
	var stats: Dictionary = entry.get("stats", {})
	var count := int(entry.get("count", 1))
	if count <= 0 or units.size() >= MAX_UNITS:
		return {}
	var soldier_ids: Array = []
	for sid in entry.get("soldier_ids", []):
		var s := str(sid)
		if s != "" and not _soldier_seen.has(s):
			_soldier_seen[s] = true
			soldier_ids.append(s)
	var attack_speed := maxf(0.05, float(stats.get("attack_speed", 1.0)))
	var max_hp := maxf(1.0, float(stats.get("hp", stats.get("max_hp", 10))))
	var unit := {
		"uid": _next_uid, "side": side,
		"unit_id": str(entry.get("unit_id", "")),
		"squad_id": str(entry.get("squad_id", entry.get("unit_id", ""))),
		"profession_id": str(entry.get("profession_id", "")),
		"col": cell.x, "row": cell.y,
		"max_hp": max_hp, "hp": max_hp,
		"attack": float(stats.get("attack", 0.0)),
		"defense": float(stats.get("defense", 0.0)),
		"magic_attack": float(stats.get("magic_attack", stats.get("attack", 0.0))),
		"magic_resist": float(stats.get("magic_resist", stats.get("defense", 0.0))),
		"speed": float(stats.get("speed", 1.0)),
		"attack_range": maxi(1, int(stats.get("attack_range", 1))),
		"attack_interval_ms": 1000.0 / attack_speed,
		"attack_timer": 0.0,
		"crit_chance": clampf(float(stats.get("crit_chance", 0.0)), 0.0, 1.0),
		"dodge_chance": clampf(float(stats.get("dodge_chance", 0.0)), 0.0, 1.0),
		"crit_mult": float(stats.get("crit_mult", 1.5)),
		"move_acc": 0.0,
		"alive": true, "shield": 0.0,
		"statuses": [], "skills": (entry.get("skills", []) as Array).duplicate(true),
		"skill_ready": {}, "modifiers": (entry.get("modifiers", []) as Array).duplicate(true),
		"count": count, "initial_count": count,
		"alive_count": count, "injured_count": 0, "dead_count": 0, "injured": false,
		"soldier_ids": soldier_ids, "dead_ids": [], "injured_ids": [],
		"damage_dealt": 0.0, "damage_taken": 0.0,
		"target_uid": 0, "revive_used": false,
	}
	_next_uid += 1
	units.append(unit)
	return unit


# ---------------------------------------------------------------- tick loop

func _tick() -> void:
	if finished:
		return
	elapsed_ms += TICK_MS
	_tick_count += 1
	hooks.run(self, "on_tick", {"time": elapsed_ms})
	_periodic()
	_actions()
	_check_end()


func _periodic() -> void:
	for unit in units:
		if not bool(unit.alive):
			continue
		var statuses: Array = unit.statuses
		var i := statuses.size() - 1
		while i >= 0:
			var st: Dictionary = statuses[i]
			st["remaining_ms"] = int(st.get("remaining_ms", 0)) - TICK_MS
			if str(st.get("kind", "")) == "dot":
				st["dot_timer"] = int(st.get("dot_timer", 0)) + TICK_MS
				var interval := maxi(100, int(st.get("interval_ms", DEFAULT_DOT_INTERVAL_MS)))
				while int(st.get("dot_timer", 0)) >= interval and bool(unit.alive):
					st["dot_timer"] = int(st.get("dot_timer", 0)) - interval
					var source_uid := int(st.get("source_uid", 0))
					_deal_damage(_unit_by_uid(source_uid), unit, float(st.get("damage", 0.0)), bool(st.get("magic", false)), "dot")
			if int(st.get("remaining_ms", 0)) <= 0:
				statuses.remove_at(i)
			i -= 1
		_refresh_shield(unit)
		if float(unit.hp) <= 0.0 and bool(unit.alive):
			_kill(unit, null)


func _refresh_shield(unit: Dictionary) -> void:
	var total := 0.0
	for st in unit.statuses:
		if str(st.get("kind", "")) == "shield":
			total += float(st.get("amount", 0.0))
	unit.shield = total


func _actions() -> void:
	var sorted: Array = units.duplicate()
	sorted.sort_custom(func(a, b): return int(a.uid) < int(b.uid))
	for unit in sorted:
		if finished:
			break
		if not bool(unit.alive):
			continue
		if _is_stunned(unit):
			continue
		_cast_skills(unit)
		if finished or not bool(unit.alive):
			continue
		_attack_or_move(unit)


func _is_stunned(unit: Dictionary) -> bool:
	for st in unit.statuses:
		if str(st.get("kind", "")) == "control" and str(st.get("control", "stun")) == "stun":
			return true
	return false


func _cast_skills(unit: Dictionary) -> void:
	var skills: Array = unit.skills
	for skill in skills:
		if not skill is Dictionary:
			continue
		var sid := str(skill.get("skill_id", "skill_" + str(skill.hash())))
		var ready_at := int(unit.skill_ready.get(sid, 0))
		if elapsed_ms < ready_at:
			continue
		var targets := _resolve_targets(unit, str(skill.get("targeting", "enemy_nearest")))
		if targets.is_empty():
			continue
		var cooldown := maxi(0, int(skill.get("cooldown_ms", DEFAULT_COOLDOWN_MS)))
		unit.skill_ready[sid] = elapsed_ms + cooldown
		_emit("skill", {"uid": unit.uid, "unit_id": unit.unit_id, "skill_id": sid, "targets": _uids(targets)})
		triggered_effects.append({"skill_id": sid, "source": str(unit.unit_id), "time": elapsed_ms})
		_apply_effects(unit, targets, skill.get("effects", []), sid)


func _resolve_targets(unit: Dictionary, targeting: String) -> Array:
	match targeting:
		"self":
			return [unit]
		"all_enemies":
			return _all_alive(_other_side(str(unit.side)))
		"all_allies":
			return _all_alive(str(unit.side))
		"enemy_lowest_hp":
			var e: Variant = _lowest_hp(_all_alive(_other_side(str(unit.side))))
			return [e] if e != null else []
		"lowest_hp_ally":
			var a: Variant = _lowest_hp_ratio(_all_alive(str(unit.side)))
			return [a] if a != null else []
		"enemy_highest_threat":
			var e2: Variant = _highest_attack(_all_alive(_other_side(str(unit.side))))
			return [e2] if e2 != null else []
		"random_enemy":
			var enemies := _all_alive(_other_side(str(unit.side)))
			if enemies.is_empty():
				return []
			return [enemies[rng.randi_range(0, enemies.size() - 1)]]
		_:
			var nearest: Variant = _nearest_enemy(unit)
			return [nearest] if nearest != null else []


func _all_alive(side: String) -> Array:
	var out: Array = []
	for unit in units:
		if bool(unit.alive) and str(unit.side) == side:
			out.append(unit)
	return out


func _other_side(side: String) -> String:
	return "enemy" if side == "friendly" else "friendly"


func _lowest_hp(pool: Array) -> Variant:
	var best = null
	for unit in pool:
		if best == null or float(unit.hp) < float(best.hp):
			best = unit
	return best


func _lowest_hp_ratio(pool: Array) -> Variant:
	var best = null
	var best_ratio := INF
	for unit in pool:
		var ratio := float(unit.hp) / maxf(1.0, float(unit.max_hp))
		if ratio < best_ratio:
			best_ratio = ratio
			best = unit
	return best


func _highest_attack(pool: Array) -> Variant:
	var best = null
	for unit in pool:
		if best == null or _effective_stat(unit, "attack") > _effective_stat(best, "attack"):
			best = unit
	return best


func _uids(pool: Array) -> Array:
	var out: Array = []
	for unit in pool:
		out.append(int(unit.uid))
	return out


func _apply_effects(caster: Dictionary, targets: Array, effects: Array, skill_id: String) -> void:
	for effect in effects:
		if not effect is Dictionary:
			continue
		var kind := str(effect.get("type", ""))
		match kind:
			"damage":
				var magic := bool(effect.get("magic", false))
				var base := float(effect.get("amount", 0.0))
				var ratio := float(effect.get("ratio", 0.0))
				if ratio > 0.0:
					base += ratio * (_effective_stat(caster, "magic_attack") if magic else _effective_stat(caster, "attack"))
				var radius := int(effect.get("radius", 0))
				var hit_targets: Array = []
				if radius > 0:
					var center = targets[0]
					for unit2 in units:
						if bool(unit2.alive) and str(unit2.side) == _other_side(str(caster.side)) and _cheb(int(unit2.col), int(unit2.row), int(center.col), int(center.row)) <= radius and not hit_targets.has(unit2):
							hit_targets.append(unit2)
				else:
					hit_targets = targets
				for target in hit_targets:
					if bool(target.alive):
						_apply_skill_damage(caster, target, base, magic, last_opts(effect))
			"heal":
				for target in targets:
					if bool(target.alive):
						var amount := float(effect.get("amount", 0.0)) + float(effect.get("ratio", 0.0)) * float(target.max_hp)
						_heal(target, amount, caster)
			"shield":
				for target in targets:
					if bool(target.alive):
						_add_status(target, {"effect_id": "shield_" + skill_id, "kind": "shield", "remaining_ms": int(effect.get("duration_ms", 5000)), "amount": float(effect.get("amount", 0.0))}, caster)
			"dot":
				for target in targets:
					if bool(target.alive):
						_add_status(target, {"effect_id": "dot_" + skill_id, "kind": "dot", "remaining_ms": int(effect.get("duration_ms", 5000)), "damage": float(effect.get("damage", 0.0)), "interval_ms": int(effect.get("interval_ms", DEFAULT_DOT_INTERVAL_MS)), "dot_timer": 0, "magic": bool(effect.get("magic", false)), "source_uid": int(caster.uid)}, caster)
			"control":
				for target in targets:
					if bool(target.alive) and not bool(effect.get("cleanse", false)):
						_add_status(target, {"effect_id": "control_" + skill_id, "kind": "control", "control": str(effect.get("control", "stun")), "remaining_ms": int(effect.get("duration_ms", 1000))}, caster)
			"summon":
				_summon(caster, effect)
			"revive":
				_revive(caster, float(effect.get("ratio", 0.5)))
			"cleanse":
				for target in targets:
					if bool(target.alive):
						_cleanse(target)
			"status":
				for target in targets:
					if bool(target.alive):
						_add_status(target, {"effect_id": str(effect.get("id", "status_" + skill_id)), "kind": str(effect.get("kind", "buff")), "remaining_ms": int(effect.get("duration_ms", 5000)), "mods": (effect.get("mods", {}) as Dictionary).duplicate(true), "stacks": 1, "max_stacks": maxi(1, int(effect.get("max_stacks", 1)))}, caster)
			_:
				pass


func last_opts(effect: Dictionary) -> Dictionary:
	return {"magic": bool(effect.get("magic", false)), "ignore_defense": float(effect.get("ignore_defense", 0.0))}


func _apply_skill_damage(caster: Dictionary, target: Dictionary, base: float, magic: bool, opts: Dictionary) -> void:
	if base <= 0.0:
		return
	var def_value := _effective_stat(target, "magic_resist") if magic else _effective_stat(target, "defense")
	var ignore := clampf(float(opts.get("ignore_defense", 0.0)), 0.0, 1.0)
	var amount := maxf(0.0, base - def_value * 0.5 * (1.0 - ignore))
	_deal_damage(caster, target, amount, magic, "skill")


func _heal(target: Dictionary, amount: float, caster: Dictionary) -> void:
	if amount <= 0.0 or not bool(target.alive):
		return
	var before := float(target.hp)
	target.hp = minf(float(target.max_hp), before + amount)
	var healed := float(target.hp) - before
	if healed > 0.0 or amount > 0.0:
		_emit("heal", {"uid": target.uid, "source_uid": caster.uid, "amount": int(round(healed))})


func _add_status(target: Dictionary, status: Dictionary, caster: Dictionary) -> void:
	var statuses: Array = target.statuses
	var eid := str(status.get("effect_id", ""))
	for existing in statuses:
		if str(existing.get("effect_id", "")) == eid:
			existing["remaining_ms"] = maxi(int(existing.get("remaining_ms", 0)), int(status.get("remaining_ms", 0)))
			existing["stacks"] = mini(int(existing.get("max_stacks", 1)), int(existing.get("stacks", 1)) + 1)
			if str(status.get("kind", "")) == "shield":
				existing["amount"] = float(existing.get("amount", 0.0)) + float(status.get("amount", 0.0))
			_refresh_shield(target)
			_emit("status_refresh", {"uid": target.uid, "effect_id": eid})
			return
	status["stacks"] = int(status.get("stacks", 1))
	status["source_uid"] = int(caster.uid)
	statuses.append(status)
	_refresh_shield(target)
	_emit("status", {"uid": target.uid, "effect_id": eid, "kind": str(status.get("kind", ""))})


func _cleanse(target: Dictionary) -> void:
	var kept: Array = []
	for st in target.statuses:
		var kind := str(st.get("kind", ""))
		if kind == "buff" or kind == "shield":
			kept.append(st)
	target.statuses = kept
	_refresh_shield(target)
	_emit("cleanse", {"uid": target.uid})


func _summon(caster: Dictionary, effect: Dictionary) -> void:
	var count := maxi(1, int(effect.get("count", 1)))
	var template: Dictionary = effect.get("template", {})
	for i in range(count):
		if _summoned >= MAX_SUMMONS or units.size() >= MAX_UNITS:
			break
		var origin := Vector2i(int(caster.col), int(caster.row))
		var cell := _nearest_free(origin)
		if cell.x < 0:
			break
		var entry := {
			"unit_id": str(template.get("unit_id", "summon_%s_%d" % [str(caster.unit_id), _summoned + 1])),
			"squad_id": str(template.get("squad_id", "summon_%s_%d" % [str(caster.squad_id), _summoned + 1])),
			"profession_id": str(template.get("profession_id", "unit_summon")),
			"count": maxi(1, int(template.get("count", 1))),
			"stats": template.get("stats", template).duplicate(true) if template.get("stats", template) is Dictionary else {},
			"skills": template.get("skills", []),
		}
		var created := _add_unit(entry, str(caster.side), cell)
		if created.is_empty():
			break
		_summoned += 1
		_emit("summon", {"unit_uid": created.uid, "source_uid": caster.uid, "unit_id": created.unit_id})
		# 召唤物不是真实士兵，不占 soldier_ids


func _revive(caster: Dictionary, ratio: float) -> void:
	for unit in units:
		if str(unit.side) != str(caster.side) or bool(unit.alive) or bool(unit.revive_used):
			continue
		var keep := maxi(1, int(round(float(unit.count) * clampf(ratio, 0.0, 1.0))))
		unit.revive_used = true
		unit.alive = true
		unit.hp = maxf(1.0, float(unit.max_hp) * clampf(ratio, 0.05, 1.0))
		unit.dead_count = maxi(0, int(unit.count) - keep)
		unit.alive_count = keep
		unit.injured_count = 0
		unit.injured = false
		unit.injured_ids.clear()
		if not unit.dead_ids.is_empty():
			var revived: Array = unit.dead_ids.slice(0, keep)
			unit.dead_ids = unit.dead_ids.slice(keep)
			unit.soldier_ids = revived
		_emit("revive", {"uid": unit.uid, "source_uid": caster.uid, "alive_count": unit.alive_count})
		return


# ---------------------------------------------------------------- attack / move

func _attack_or_move(unit: Dictionary) -> void:
	var target = _nearest_enemy(unit)
	if target == null:
		return
	unit.target_uid = int(target.uid)
	var dist := _cheb(int(unit.col), int(unit.row), int(target.col), int(target.row))
	if dist <= int(unit.attack_range):
		unit.attack_timer = float(unit.attack_timer) - TICK_MS
		if float(unit.attack_timer) <= 0.0:
			_attack(unit, target)
			unit.attack_timer = float(unit.attack_interval_ms)
	else:
		unit.move_acc = float(unit.move_acc) + _effective_stat(unit, "speed") * TICK_MS / 1000.0
		var guard := 0
		while float(unit.move_acc) >= 1.0 and guard < 8:
			guard += 1
			var step: Variant = _next_step(unit, target)
			if step == null:
				unit.move_acc = 0.0
				break
			unit.move_acc = float(unit.move_acc) - 1.0
			unit.col = int(step.x)
			unit.row = int(step.y)
			_emit("move", {"uid": unit.uid, "col": unit.col, "row": unit.row})


func _nearest_enemy(unit: Dictionary) -> Variant:
	var best = null
	var best_dist := 9999
	for other in units:
		if not bool(other.alive) or str(other.side) == str(unit.side):
			continue
		var d := _cheb(int(unit.col), int(unit.row), int(other.col), int(other.row))
		if best == null or d < best_dist or (d == best_dist and int(other.uid) < int(best.uid)):
			best_dist = d
			best = other
	return best


func _next_step(unit: Dictionary, target: Dictionary) -> Variant:
	# BFS 到“能打到目标的任意空格”，返回第一步。
	var start := Vector2i(int(unit.col), int(unit.row))
	var goal_range := int(unit.attack_range)
	var queue: Array = [start]
	var came: Dictionary = {start: start}
	var head := 0
	while head < queue.size():
		var cur: Vector2i = queue[head]
		head += 1
		if _cheb(cur.x, cur.y, int(target.col), int(target.row)) <= goal_range:
			var node := cur
			while came[node] != start:
				node = came[node]
			return node
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dy == 0:
					continue
				var nxt := Vector2i(cur.x + dx, cur.y + dy)
				if nxt.x < 0 or nxt.x >= width or nxt.y < 0 or nxt.y >= height:
					continue
				if came.has(nxt):
					continue
				if _occupied(nxt.x, nxt.y) and nxt != start:
					continue
				came[nxt] = cur
				queue.append(nxt)
	return null


func _attack(unit: Dictionary, target: Dictionary) -> void:
	var atk_ctx := {"source": unit, "target": target, "crit": false, "cancel": false}
	hooks.run(self, "before_attack", atk_ctx)
	if bool(atk_ctx.get("cancel", false)):
		return
	if rng.randf() < _effective_stat(target, "dodge_chance"):
		_emit("dodge", {"uid": target.uid, "source_uid": unit.uid})
		return
	var amount := maxf(0.0, _effective_stat(unit, "attack") - _effective_stat(target, "defense") * 0.5)
	if amount <= 0.0:
		_emit("attack", {"uid": unit.uid, "target_uid": target.uid, "amount": 0})
		return
	var crit := rng.randf() < _effective_stat(unit, "crit_chance")
	if crit:
		amount *= float(unit.crit_mult)
	_emit("attack", {"uid": unit.uid, "target_uid": target.uid, "amount": int(round(amount)), "crit": crit})
	var dealt := _deal_damage(unit, target, amount, false, "attack")
	hooks.run(self, "after_attack", {"source": unit, "target": target, "amount": dealt, "crit": crit})


func _deal_damage(source: Variant, target: Dictionary, amount: float, magic: bool, cause: String) -> float:
	if amount <= 0.0 or not bool(target.alive) or finished:
		return 0.0
	var ctx := {"amount": amount, "magic": magic, "source": source, "target": target, "cause": cause}
	hooks.run(self, "before_damage", ctx)
	amount = float(ctx.get("amount", 0.0))
	if amount <= 0.0:
		return 0.0
	# 护盾吸收
	var shield_status: Variant = null
	for st in target.statuses:
		if str(st.get("kind", "")) == "shield":
			shield_status = st
			break
	if shield_status != null:
		var absorbed: float = minf(float(shield_status.get("amount", 0.0)), amount)
		shield_status["amount"] = float(shield_status.get("amount", 0.0)) - absorbed
		amount -= absorbed
		_refresh_shield(target)
		if amount <= 0.0:
			_emit("shield_absorb", {"uid": target.uid, "amount": int(round(absorbed))})
			return 0.0
	target.hp = float(target.hp) - amount
	target.damage_taken = float(target.damage_taken) + amount
	if source != null and source is Dictionary:
		source.damage_dealt = float(source.damage_dealt) + amount
	_emit("damage", {"uid": target.uid, "source_uid": int(source.uid) if source != null else 0,
		"amount": int(round(amount)), "magic": magic, "cause": cause,
		"hp": int(round(maxf(0.0, float(target.hp))))})
	ctx["amount"] = amount
	ctx["hp"] = float(target.hp)
	hooks.run(self, "after_damage", ctx)
	# 负伤阈值
	if bool(target.alive) and float(target.hp) > 0.0 and not bool(target.injured):
		if float(target.hp) / maxf(1.0, float(target.max_hp)) < 0.25:
			_mark_injured(target)
	if bool(target.alive) and float(target.hp) <= 0.0:
		_kill(target, source)
	return amount


func _mark_injured(unit: Dictionary) -> void:
	unit.injured = true
	var k := maxi(1, int(unit.count / 4.0)) if int(unit.count) > 1 else 0
	if k <= 0 or unit.soldier_ids.is_empty():
		unit.injured_count = k
		return
	var marked := 0
	for sid in unit.soldier_ids:
		if marked >= k:
			break
		if not unit.dead_ids.has(sid) and not unit.injured_ids.has(sid):
			unit.injured_ids.append(sid)
			marked += 1
	unit.injured_count = marked


func _kill(unit: Dictionary, source: Variant) -> void:
	if not bool(unit.alive):
		return
	var ctx := {"unit": unit, "source": source}
	hooks.run(self, "before_death", ctx)
	unit.alive = false
	unit.hp = 0.0
	unit.shield = 0.0
	# 仍然存活的负伤士兵随全队阵亡一起计入死亡，保证 dead/injured 不重叠
	if not unit.injured_ids.is_empty():
		for sid in unit.injured_ids:
			if not unit.dead_ids.has(sid):
				unit.dead_ids.append(sid)
		unit.injured_ids.clear()
	# 所有存活士兵（含负伤）全部阵亡
	for sid in unit.soldier_ids:
		if not unit.dead_ids.has(sid):
			unit.dead_ids.append(sid)
	unit.alive_count = 0
	unit.injured_count = 0
	unit.dead_count = int(unit.count)
	_emit("death", {"uid": unit.uid, "unit_id": unit.unit_id, "source_uid": int(source.uid) if source != null and source is Dictionary else 0})
	hooks.run(self, "after_death", ctx)


# ---------------------------------------------------------------- statuses / hooks

func _effective_stat(unit: Dictionary, stat: String) -> float:
	var base := 0.0
	match stat:
		"attack":
			base = float(unit.attack)
		"defense":
			base = float(unit.defense)
		"magic_attack":
			base = float(unit.magic_attack)
		"magic_resist":
			base = float(unit.magic_resist)
		"speed":
			base = float(unit.speed)
		"crit_chance":
			base = float(unit.crit_chance)
		"dodge_chance":
			base = float(unit.dodge_chance)
		_:
			base = float(unit.get(stat, 0.0))
	for st in unit.statuses:
		if str(st.get("kind", "")) == "buff" or str(st.get("kind", "")) == "debuff":
			var mods: Dictionary = st.get("mods", {})
			if mods.has(stat):
				base += float(mods[stat]) * int(st.get("stacks", 1))
	return maxf(0.0, base)


func _cheb(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(ax - bx), absi(ay - by))


func _unit_by_uid(uid: int) -> Variant:
	for unit in units:
		if int(unit.uid) == uid:
			return unit
	return null


func _emit(kind: String, data: Dictionary) -> void:
	_event_seq += 1
	var ev := {"seq": _event_seq, "t": elapsed_ms, "type": kind}
	for key in data:
		ev[key] = data[key]
	events.append(ev)
	log_lines.append(_format_event(ev))


func _format_event(ev: Dictionary) -> String:
	match str(ev.type):
		"battle_start":
			return "战斗开始。"
		"battle_end":
			return "战斗结束：%s。" % str(ev.get("result", ""))
		"attack":
			return "第 %d 秒：%s 攻击 %s（%d 点%s）。" % [int(ev.t / 1000.0), str(_label(ev.uid)), str(_label(ev.get("target_uid", 0))), int(ev.get("amount", 0)), "，暴击" if bool(ev.get("crit", false)) else ""]
		"damage":
			return "第 %d 秒：%s 受到 %d 点伤害。" % [int(ev.t / 1000.0), str(_label(ev.uid)), int(ev.get("amount", 0))]
		"heal":
			return "第 %d 秒：%s 恢复 %d 点生命。" % [int(ev.t / 1000.0), str(_label(ev.uid)), int(ev.get("amount", 0))]
		"death":
			return "第 %d 秒：%s 阵亡。" % [int(ev.t / 1000.0), str(_label(ev.uid))]
		"move":
			return "第 %d 秒：%s 移动到 (%d,%d)。" % [int(ev.t / 1000.0), str(_label(ev.uid)), int(ev.get("col", 0)), int(ev.get("row", 0))]
		"skill":
			return "第 %d 秒：%s 施放技能 %s。" % [int(ev.t / 1000.0), str(_label(ev.uid)), str(ev.get("skill_id", ""))]
		"status":
			return "第 %d 秒：%s 获得状态 %s。" % [int(ev.t / 1000.0), str(_label(ev.uid)), str(ev.get("effect_id", ""))]
		"summon":
			return "第 %d 秒：%s 召唤了一个单位。" % [int(ev.t / 1000.0), str(_label(ev.get("source_uid", 0)))]
		"revive":
			return "第 %d 秒：%s 被复活。" % [int(ev.t / 1000.0), str(_label(ev.uid))]
		"dodge":
			return "第 %d 秒：%s 闪避了攻击。" % [int(ev.t / 1000.0), str(_label(ev.uid))]
		_:
			return "第 %d 秒：%s。" % [int(ev.t / 1000.0), str(ev.type)]


func _label(uid: Variant) -> String:
	var unit = _unit_by_uid(int(uid))
	if unit == null:
		return str(uid)
	return str(unit.unit_id)


# ---------------------------------------------------------------- end conditions

func _check_end() -> void:
	if finished:
		return
	var friendly_alive := 0
	var enemy_alive := 0
	for unit in units:
		if bool(unit.alive):
			if str(unit.side) == "friendly":
				friendly_alive += 1
			else:
				enemy_alive += 1
	if friendly_alive == 0 and enemy_alive == 0:
		_begin_end("draw")
	elif enemy_alive == 0:
		_begin_end("win")
	elif friendly_alive == 0:
		_begin_end("lose")
	elif elapsed_ms >= max_ms:
		var any_damage := false
		for unit in units:
			if float(unit.damage_dealt) > 0.0 or float(unit.damage_taken) > 0.0:
				any_damage = true
				break
		_begin_end("draw" if not any_damage else "timeout")


func _begin_end(forced: String = "") -> void:
	if finished:
		return
	finished = true
	if forced != "":
		result = forced
	else:
		var friendly_alive := 0
		var enemy_alive := 0
		for unit in units:
			if bool(unit.alive):
				if str(unit.side) == "friendly":
					friendly_alive += 1
				else:
					enemy_alive += 1
		if enemy_alive == 0 and friendly_alive == 0:
			result = "draw"
		elif enemy_alive == 0:
			result = "win"
		elif friendly_alive == 0:
			result = "lose"
		else:
			result = "timeout"
	_emit("battle_end", {"result": result})


# ---------------------------------------------------------------- built-in paradox hooks

func _register_builtin_hooks() -> void:
	hooks.register("before_damage", _hook_damage_cap)
	hooks.register("before_damage", _hook_schrodinger)
	hooks.register("before_damage", _hook_observer)


func _modifier_value(unit: Variant, stat: String) -> float:
	if unit == null or not unit is Dictionary:
		return 0.0
	for mod in unit.get("modifiers", []):
		if mod is Dictionary and str(mod.get("stat", "")) == stat:
			return float(mod.get("value", 0.0))
	for mod in active_modifiers:
		if mod is Dictionary and str(mod.get("stat", "")) == stat:
			return float(mod.get("value", 0.0))
	return 0.0


func _hook_damage_cap(_engine, ctx: Dictionary) -> void:
	var target = ctx.get("target")
	var ratio := _modifier_value(target, "damage_cap_ratio")
	if ratio <= 0.0:
		return
	var min_cap := _modifier_value(target, "damage_cap_min")
	var cap := maxf(min_cap, float(target.hp) * ratio)
	ctx["amount"] = minf(float(ctx.get("amount", 0.0)), cap)


func _hook_schrodinger(_engine, ctx: Dictionary) -> void:
	var target = ctx.get("target")
	var source = ctx.get("source")
	if _modifier_value(target, "schrodinger") <= 0.0 and _modifier_value(source, "schrodinger") <= 0.0:
		return
	if rng.randf() < 0.5:
		ctx["amount"] = 1.0
	else:
		ctx["amount"] = float(ctx.get("amount", 0.0)) * 2.0


func _hook_observer(_engine, ctx: Dictionary) -> void:
	var target = ctx.get("target")
	var step := _modifier_value(target, "observer_reduction")
	if step <= 0.0:
		return
	var max_reduction := _modifier_value(target, "observer_reduction_max")
	if max_reduction <= 0.0:
		max_reduction = 0.6
	var lockers := 0
	for unit in units:
		if bool(unit.alive) and str(unit.side) != str(target.side) and int(unit.target_uid) == int(target.uid):
			lockers += 1
	var reduction := minf(max_reduction, float(lockers) * step)
	ctx["amount"] = float(ctx.get("amount", 0.0)) * (1.0 - reduction)
