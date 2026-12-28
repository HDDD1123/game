extends RefCounted
## DSH3 × DSH1 真实内核桥（基于接口包 b042046）。
## 创建真实 core/combat/combat_engine.gd 实例并通过公开 engine.hooks.register 挂接 8 条悖论；
## 不修改 DSH1 文件，不替代 DSH1 进行移动/寻敌/攻防/暴击闪避/技能时间轴。
## 重要边界：DSH1 b042046 没有 after_action/after_skill 钩子，DSH3“回合/每3次行动”的周期效果在本桥中映射为
## 每 1000ms/3000ms 的战斗时间节拍；Sorites 的“每次实际输出的自身行动”在真实内核中以每次非DoT伤害事件的 after_damage 计。
## 完整逐行动语义仍以 enemy_runtime.gd 参考运行时为准；本桥是可实际运行的 DSH1 集成路径，不把时间近似冒充逐行动实证。

const CombatEngine = preload("res://core/combat/combat_engine.gd")
const EnemyAdapter = preload("res://core/enemies/dsh1_adapter.gd")
const ParadoxEngine = preload("res://core/enemies/paradox_engine.gd")
const ParadoxCatalog = preload("res://core/enemies/paradox_catalog.gd")

const ROUND_TICK_MS := 1000
const THESEUS_TICK_MS := 3000
const BRIDGE_VERSION := "DSH3-DSH1-b042046-v2"

var engine
var battle_seed: int = 1
var state: Dictionary = {"units": {}, "rngs": {}}

static func _stable_seed(text: String) -> int:
	var h: int = 5381
	for b in text.to_utf8_buffer():
		h = ((h * 33) ^ int(b)) & 0x7fffffff
	return h

static func _extract_owned(modifiers: Array) -> Dictionary:
	var kept: Array = []
	var owned: Array = []
	for m in modifiers:
		if m is Dictionary and ParadoxEngine.DSH3_OWNED_MODIFIER_STATS.has(str(m.get("stat", ""))):
			owned.append(m)
		else:
			kept.append(m)
	return {"kept": kept, "boons": ParadoxEngine.boons_from_modifiers(owned)}

## 生成真实 DSH1 可消费的请求：DSH3 敌方数据转为 DSH1 schema；友方 DSH3 stat 从原生 active_modifiers/unit.modifiers 抽出，
## 放进桥的元数据，防止 DSH1 内置 active_modifiers 回退把玩家饰品误加给敌人或对玩家施用敌方坏随机。
static func prepare_request(request: Dictionary) -> Dictionary:
	var out: Dictionary = request.duplicate(true)
	var active_result := _extract_owned(out.get("active_modifiers", []))
	out["active_modifiers"] = active_result["kept"]
	var global_boons: Array = active_result["boons"]
	var friendly_out: Array = []
	for raw_f in out.get("friendly_units", []):
		if not raw_f is Dictionary:
			friendly_out.append(raw_f)
			continue
		var f: Dictionary = (raw_f as Dictionary).duplicate(true)
		var own_result := _extract_owned(f.get("modifiers", []))
		f["modifiers"] = own_result["kept"]
		var boons: Array = (own_result["boons"] as Array).duplicate(true)
		boons.append_array(global_boons)
		f["_dsh3_boons"] = boons
		friendly_out.append(f)
	out["friendly_units"] = friendly_out
	var enemy_out: Array = []
	for raw_e in out.get("enemy_units", []):
		if not raw_e is Dictionary:
			enemy_out.append(raw_e)
			continue
		var e: Dictionary = raw_e as Dictionary
		if str(e.get("module", "")) == "DSH3" and e.get("stats") is Dictionary and (e.get("skills") is Array):
			var converted := EnemyAdapter.convert_rich_unit(e, {"include_native_modifiers": false})
			enemy_out.append(converted)
		elif e.has("_dsh3_meta"):
			var already: Dictionary = converted_safe(e)
			enemy_out.append(already)
		else:
			enemy_out.append(e.duplicate(true))
	out["enemy_units"] = enemy_out
	out["_dsh3_global_boons"] = global_boons
	return out

static func converted_safe(entry: Dictionary) -> Dictionary:
	var c: Dictionary = entry.duplicate(true)
	var kept: Array = []
	for m in c.get("modifiers", []):
		if m is Dictionary and ParadoxEngine.DSH3_OWNED_MODIFIER_STATS.has(str(m.get("stat", ""))):
			continue
		kept.append(m)
	c["modifiers"] = kept
	return c

## 用真实 DSH1 CombatEngine 模拟；返回 DSH1 原生 BattleResult（不添加任何假奖励/假人口）。
static func simulate_battle(request: Dictionary) -> Dictionary:
	var normalized := prepare_request(request)
	var eng = CombatEngine.new()
	eng.setup(normalized)
	var bridge = (load("res://core/enemies/dsh1_bridge.gd") as Script).new()
	bridge._attach(eng, normalized)
	eng.run_to_end()
	return eng.get_result()

func _attach(eng, normalized: Dictionary) -> void:
	engine = eng
	battle_seed = int(normalized.get("random_seed", 0))
	state = {"units": {}, "rngs": {}}
	var queues: Dictionary = {"friendly": [], "enemy": []}
	for f in normalized.get("friendly_units", []):
		if not f is Dictionary or int(f.get("count", 1)) <= 0:
			continue
		queues["friendly"].append({"unit_id": str(f.get("unit_id", "")), "paradox_ids": [], "boons": (f.get("_dsh3_boons", []) as Array).duplicate(true), "passives": [], "phases": [], "rank": "friendly"})
	for e in normalized.get("enemy_units", []):
		if not e is Dictionary or int(e.get("count", 1)) <= 0:
			continue
		var meta: Dictionary = e.get("_dsh3_meta", {}) if e.get("_dsh3_meta") is Dictionary else {}
		queues["enemy"].append({"unit_id": str(e.get("unit_id", "")), "paradox_ids": (meta.get("paradox_ids", []) as Array).duplicate(), "boons": [], "passives": (meta.get("passives", []) as Array).duplicate(true), "phases": (meta.get("phases", []) as Array).duplicate(true), "rank": str(meta.get("rank", "normal"))})
	var cursor: Dictionary = {"friendly": 0, "enemy": 0}
	for unit in engine.units:
		var side := str(unit.get("side", ""))
		var idx := int(cursor.get(side, 0))
		if idx >= (queues.get(side, []) as Array).size():
			continue
		var meta2: Dictionary = queues[side][idx]
		cursor[side] = idx + 1
		var uid := int(unit.uid)
		state.units[uid] = {
			"unit": unit, "paradox_ids": meta2["paradox_ids"], "boons": meta2["boons"],
			"passives": meta2["passives"], "phases": meta2["phases"], "rank": meta2["rank"],
			"orig_attack": float(unit.attack), "orig_defense": float(unit.defense), "orig_magic_attack": float(unit.magic_attack),
			"theseus_bonus": {"attack": 0.0, "defense": 0.0}, "theseus_cycles": 0, "theseus_next_ms": THESEUS_TICK_MS,
			"red_stacks": 0, "red_next_ms": ROUND_TICK_MS, "sorites_stacks": 0, "survivor_stacks": 0,
			"revive_uses": {}, "is_summon": false
		}
	engine.hooks.register("before_damage", Callable(self, "_before_damage"))
	engine.hooks.register("after_damage", Callable(self, "_after_damage"))
	engine.hooks.register("after_death", Callable(self, "_after_death"))
	engine.hooks.register("on_tick", Callable(self, "_on_tick"))

func _st(uid: int) -> Dictionary:
	return (state["units"] as Dictionary).get(uid, {})

func _has_paradox(st: Dictionary, pid: String) -> bool:
	return (st.get("paradox_ids", []) as Array).has(pid)

func _boon(st: Dictionary, pid: String) -> Dictionary:
	for b in st.get("boons", []):
		if b is Dictionary and str(b.get("paradox_id", "")) == pid:
			return b
	return {}

func _rng_roll(uid: int, pid: String) -> float:
	var keys: Dictionary = state["rngs"]
	var key := str(uid) + "|" + pid
	if not keys.has(key):
		var rng := RandomNumberGenerator.new()
		rng.seed = _stable_seed("dsh1_bridge|" + str(battle_seed) + "|" + key)
		keys[key] = rng
	return (keys[key] as RandomNumberGenerator).randf()

func _emit_paradox(uid: int, pid: String, effect: String, extra: Dictionary = {}) -> void:
	var ev: Dictionary = {"uid": uid, "paradox_id": pid, "effect": effect, "bridge": BRIDGE_VERSION}
	for key in extra:
		ev[key] = extra[key]
	engine._emit("dsh3_paradox", ev)
	var summary: Dictionary = {"type": "dsh3_paradox", "uid": uid, "source": str(engine._unit_by_uid(uid).get("unit_id", "")) if engine._unit_by_uid(uid) != null else str(uid), "paradox_id": pid, "effect": effect, "time": int(engine.elapsed_ms)}
	for key in extra:
		summary[key] = extra[key]
	engine.triggered_effects.append(summary)

func _live_lockers(target: Dictionary) -> int:
	var count := 0
	for other in engine.units:
		if bool(other.alive) and str(other.side) != str(target.side) and int(other.target_uid) == int(target.uid):
			count += 1
	return count

func _before_damage(_eng, ctx: Dictionary) -> void:
	var target: Variant = ctx.get("target")
	if not target is Dictionary or not bool(target.get("alive", false)):
		return
	var stage := maxi(0, int(round(float(ctx.get("amount", 0.0)))))
	if stage <= 0:
		return
	var original_stage := stage
	var source: Variant = ctx.get("source")
	var target_uid := int(target.uid)
	var target_state := _st(target_uid)
	var magic := bool(ctx.get("magic", false))
	var damage_type := "magic" if magic else "physical"
	# 1) 攻击方：薛定谔“造成伤害”方向。
	if source is Dictionary and source.get("alive", false):
		var source_uid := int(source.uid)
		var source_state := _st(source_uid)
		if not source_state.is_empty():
			if _has_paradox(source_state, "paradox_schrodinger"):
				var roll := _rng_roll(source_uid, "paradox_schrodinger")
				var res := ParadoxEngine.schrodinger_transform(stage, roll, "enemy_outgoing", ParadoxCatalog.enemy_rule("paradox_schrodinger"))
				if bool(res.triggered):
					stage = int(res.damage)
					_emit_paradox(source_uid, "paradox_schrodinger", "schrodinger_outgoing", {"original_damage": original_stage, "final_damage": stage, "outcome": res.outcome})
			else:
				var boon_s := _boon(source_state, "paradox_schrodinger")
				if not boon_s.is_empty():
					var cfg_o := ParadoxCatalog.friendly_rule("paradox_schrodinger")
					cfg_o["outgoing_high_chance"] = clampf(float(boon_s.get("value", 0.25)), 0.0, 1.0)
					var res_o := ParadoxEngine.schrodinger_transform(stage, _rng_roll(source_uid, "paradox_schrodinger"), "friendly_outgoing", cfg_o)
					if bool(res_o.triggered):
						stage = int(res_o.damage)
						_emit_paradox(source_uid, "paradox_schrodinger", "friendly_outgoing", {"original_damage": original_stage, "final_damage": stage, "outcome": res_o.outcome})
	# 2-4) 受击方：观察者 → 薛定谔受到方向 → 芝诺。
	if not target_state.is_empty():
		var locks := _live_lockers(target)
		if _has_paradox(target_state, "paradox_observer"):
			var cfg_obs := ParadoxCatalog.enemy_rule("paradox_observer")
			var reduced := ParadoxEngine.observer_apply(stage, locks, cfg_obs)
			if reduced != stage:
				_emit_paradox(target_uid, "paradox_observer", "observer_reduction", {"locked_count": locks, "original_damage": stage, "final_damage": reduced, "reduction": float(ParadoxEngine.observer_reduction(locks, cfg_obs).reduction)})
				stage = reduced
		else:
			var boon_obs := _boon(target_state, "paradox_observer")
			if not boon_obs.is_empty():
				var cfg_fo := ParadoxCatalog.friendly_rule("paradox_observer")
				cfg_fo["per_lock"] = float(boon_obs.get("value", 0.1))
				cfg_fo["max_reduction"] = float(boon_obs.get("max_reduction", 0.4))
				var reduced_f := ParadoxEngine.observer_apply(stage, locks, cfg_fo)
				if reduced_f != stage:
					_emit_paradox(target_uid, "paradox_observer", "friendly_observer_reduction", {"locked_count": locks, "original_damage": stage, "final_damage": reduced_f, "reduction": float(ParadoxEngine.observer_reduction(locks, cfg_fo).reduction)})
					stage = reduced_f
		if _has_paradox(target_state, "paradox_schrodinger"):
			var res_in := ParadoxEngine.schrodinger_transform(stage, _rng_roll(target_uid, "paradox_schrodinger"), "enemy_incoming", ParadoxCatalog.enemy_rule("paradox_schrodinger"))
			if bool(res_in.triggered):
				var before_in := stage
				stage = int(res_in.damage)
				_emit_paradox(target_uid, "paradox_schrodinger", "schrodinger_incoming", {"original_damage": before_in, "final_damage": stage, "outcome": res_in.outcome})
		else:
			var boon_in := _boon(target_state, "paradox_schrodinger")
			if not boon_in.is_empty():
				var cfg_fi := ParadoxCatalog.friendly_rule("paradox_schrodinger")
				cfg_fi["incoming_low_chance"] = clampf(float(boon_in.get("value", 0.25)), 0.0, 1.0)
				var res_fi := ParadoxEngine.schrodinger_transform(stage, _rng_roll(target_uid, "paradox_schrodinger"), "friendly_incoming", cfg_fi)
				if bool(res_fi.triggered):
					var before_fi := stage
					stage = int(res_fi.damage)
					_emit_paradox(target_uid, "paradox_schrodinger", "friendly_incoming", {"original_damage": before_fi, "final_damage": stage, "outcome": res_fi.outcome})
		if _has_paradox(target_state, "paradox_zeno"):
			var capped := ParadoxEngine.zeno_cap(int(round(float(target.hp))), stage, damage_type, [], ParadoxCatalog.enemy_rule("paradox_zeno"))
			if bool(capped.qualifies) and bool(capped.capped):
				_emit_paradox(target_uid, "paradox_zeno", "zeno_cap", {"original_damage": stage, "final_damage": int(capped.damage), "cap": int(capped.cap)})
				stage = int(capped.damage)
		else:
			var boon_z := _boon(target_state, "paradox_zeno")
			if not boon_z.is_empty():
				var cfg_fz := ParadoxCatalog.friendly_rule("paradox_zeno")
				cfg_fz["ratio"] = float(boon_z.get("value", 0.5))
				cfg_fz["min_cap"] = int(boon_z.get("min_cap", 8))
				var capped_f := ParadoxEngine.zeno_cap(int(round(float(target.hp))), stage, damage_type, [], cfg_fz)
				if bool(capped_f.qualifies) and bool(capped_f.capped):
					_emit_paradox(target_uid, "paradox_zeno", "friendly_zeno_cap", {"original_damage": stage, "final_damage": int(capped_f.damage), "cap": int(capped_f.cap)})
					stage = int(capped_f.damage)
		# 祖父/原生复生在真实 DSH1 before_damage 中拒绝这次致命伤害并回档（保持 alive，不触发死亡事件）。
		var hp_damage := maxi(0, stage - int(round(float(target.get("shield", 0.0)))))
		if hp_damage > 0 and float(target.hp) - float(hp_damage) <= 0.0 and bool(target.alive):
			var restored := _try_rewind(target, target_state, source, hp_damage)
			if restored > 0:
				ctx["amount"] = 0.0
				return
	ctx["amount"] = float(stage)

func _cleanse_statuses(target: Dictionary, kinds: Array, count: int = 999) -> Array:
	var removed: Array = []
	var kept: Array = []
	for status in target.statuses:
		if removed.size() < count and kinds.has(str(status.get("kind", ""))):
			removed.append(str(status.get("effect_id", "")))
		else:
			kept.append(status)
	target.statuses = kept
	engine._refresh_shield(target)
	return removed

func _try_rewind(target: Dictionary, st: Dictionary, source: Variant, _incoming_hp_damage: int) -> int:
	var source_uid := int(source.uid) if source is Dictionary else 0
	var source_key := ""
	var ratio := 0.0
	var kinds: Array = ["debuff", "control", "dot"]
	var reset_shield := true
	# 原生复生被动。
	for passive in st.get("passives", []):
		if not passive is Dictionary or str(passive.get("trigger", "")) != "on_fatal":
			continue
		for eff in passive.get("effects", []):
			if not eff is Dictionary or str(eff.get("type", "")) != "revive":
				continue
			var key_p := "passive:" + str(passive.get("passive_id", ""))
			var used := int(st.revive_uses.get(key_p, 0))
			if used < int(eff.get("max_revives", 1)):
				st.revive_uses[key_p] = used + 1
				source_key = key_p
				ratio = float(eff.get("hp_ratio", 0.4))
				if not bool(eff.get("cleanse", false)):
					kinds = []
				break
		if not source_key.is_empty():
			break
	# 祖父悖论敌方/友方纯强化。
	if source_key.is_empty() and _has_paradox(st, "paradox_grandfather"):
		var cfg := ParadoxCatalog.enemy_rule("paradox_grandfather")
		if int(st.revive_uses.get("paradox_grandfather", 0)) < int(cfg.get("max_rewinds", 1)):
			st.revive_uses["paradox_grandfather"] = int(st.revive_uses.get("paradox_grandfather", 0)) + 1
			source_key = "paradox_grandfather"
			ratio = float(cfg.get("revive_hp_ratio", 0.5))
			kinds = cfg.get("cleanse_kinds", kinds)
	else:
		if source_key.is_empty():
			var boon := _boon(st, "paradox_grandfather")
			if not boon.is_empty() and int(st.revive_uses.get("paradox_grandfather", 0)) < 1:
				st.revive_uses["paradox_grandfather"] = 1
				source_key = "paradox_grandfather"
				ratio = clampf(float(boon.get("value", 0.25)), 0.0, 1.0)
				reset_shield = true
	if source_key.is_empty():
		return 0
	var restored := ParadoxEngine.grandfather_restore_hp(int(round(float(target.max_hp))), ratio, 1)
	target.hp = float(restored)
	target.alive = true
	target.injured = false
	target.injured_ids = []
	target.injured_count = 0
	if reset_shield:
		_cleanse_statuses(target, ["shield"], 999)
	if not kinds.is_empty():
		_cleanse_statuses(target, kinds, 999)
	if source_key == "paradox_grandfather":
		_emit_paradox(int(target.uid), "paradox_grandfather", "timeline_rewind", {"hp_restored": restored, "ratio": ratio, "source": source_key})
	engine._emit("revive", {"uid": int(target.uid), "source_uid": source_uid, "alive_count": int(target.alive_count), "hp_after": restored, "dsh3_source": source_key})
	engine.triggered_effects.append({"type": "revive", "source": str(target.unit_id), "effect": source_key, "time": int(engine.elapsed_ms)})
	return restored

func _after_damage(_eng, ctx: Dictionary) -> void:
	var cause := str(ctx.get("cause", ""))
	if cause == "dot" or cause.begins_with("dsh3_paradox"):
		return
	if float(ctx.get("amount", 0.0)) <= 0.0:
		return
	var source: Variant = ctx.get("source")
	if not source is Dictionary or not bool(source.get("alive", false)):
		return
	var uid := int(source.uid)
	var st := _st(uid)
	if st.is_empty():
		return
	var side := ""
	var cfg: Dictionary = {}
	if _has_paradox(st, "paradox_sorites"):
		side = "enemy"
		cfg = ParadoxCatalog.enemy_rule("paradox_sorites")
	else:
		var boon := _boon(st, "paradox_sorites")
		if boon.is_empty():
			return
		side = "friendly"
		cfg = ParadoxCatalog.friendly_rule("paradox_sorites")
		cfg["bonus_ratio"] = float(boon.get("value", 0.25))
	if not cfg.has("bonus_ratio"):
		cfg["bonus_ratio"] = 0.25
	var nxt := ParadoxEngine.sorites_next_stack(int(st.sorites_stacks), true, cfg)
	st.sorites_stacks = int(nxt.stacks)
	_emit_paradox(uid, "paradox_sorites", "sorites_gain" if not bool(nxt.trigger) else "sorites_heap", {"side": side, "source": "after_damage_event", "stacks_before": int(nxt.stacks_before), "stacks_after": int(nxt.stacks), "peak": int(nxt.peak)})
	if not bool(nxt.trigger):
		return
	var amount := int(floor(engine._effective_stat(source, "attack") * float(cfg.bonus_ratio) + float(cfg.get("bonus_flat", 0)) + 0.000001))
	if amount <= 0:
		return
	var opponents: Array = []
	for other in engine.units:
		if bool(other.alive) and str(other.side) != str(source.side):
			opponents.append(other)
	for other in opponents:
		if bool(other.alive) and bool(source.alive) and not bool(engine.finished):
			engine._deal_damage(source, other, float(amount), true, "dsh3_paradox_sorites")

func _after_death(_eng, ctx: Dictionary) -> void:
	var dead: Variant = ctx.get("unit")
	if not dead is Dictionary:
		return
	for uid in (state["units"] as Dictionary).keys():
		var st: Dictionary = state.units[uid]
		var holder: Dictionary = st.unit
		if not bool(holder.alive) or int(uid) == int(dead.uid):
			continue
		var side := ""
		var cfg: Dictionary = {}
		if _has_paradox(st, "paradox_survivor_bias") and str(holder.side) == str(dead.side):
			side = "enemy"
			cfg = ParadoxCatalog.enemy_rule("paradox_survivor_bias")
		else:
			var boon := _boon(st, "paradox_survivor_bias")
			if not boon.is_empty() and str(holder.side) == "friendly" and str(dead.side) == "enemy":
				side = "friendly"
				cfg = ParadoxCatalog.friendly_rule("paradox_survivor_bias")
			else:
				continue
		var nxt := ParadoxEngine.survivor_next_stack(int(st.survivor_stacks), cfg)
		st.survivor_stacks = int(nxt.stacks)
		if int(nxt["gain"]) > 0:
			_recompute(st)
			_emit_paradox(int(uid), "paradox_survivor_bias", "survivor_bias_gain", {"side": side, "source_death_uid": int(dead.uid), "stacks_before": int(nxt.stacks_before), "stacks_after": int(nxt.stacks)})

func _red_per(st: Dictionary) -> float:
	if _has_paradox(st, "paradox_red_queen"):
		return float(ParadoxCatalog.enemy_rule("paradox_red_queen").get("per_stack", 0.06))
	var boon := _boon(st, "paradox_red_queen")
	return float(boon.get("value", 0.06)) if not boon.is_empty() else 0.0

func _survivor_per(st: Dictionary) -> float:
	if _has_paradox(st, "paradox_survivor_bias"):
		return float(ParadoxCatalog.enemy_rule("paradox_survivor_bias").get("per_stack", 0.08))
	var boon := _boon(st, "paradox_survivor_bias")
	return float(boon.get("value", 0.08)) if not boon.is_empty() else 0.0

func _recompute(st: Dictionary) -> void:
	var unit: Dictionary = st.unit
	var percent := float(st.red_stacks) * _red_per(st) + float(st.survivor_stacks) * _survivor_per(st)
	var bonus: Dictionary = st.theseus_bonus
	unit.attack = maxf(0.0, (float(st.orig_attack) + float(bonus.get("attack", 0.0))) * (1.0 + percent))
	unit.magic_attack = maxf(0.0, (float(st.orig_magic_attack) + float(bonus.get("attack", 0.0))) * (1.0 + percent))
	unit.defense = maxf(0.0, (float(st.orig_defense) + float(bonus.get("defense", 0.0))) * (1.0 + percent))

func _on_tick(_eng, ctx: Dictionary) -> void:
	var now := int(ctx.get("time", 0))
	for uid in (state["units"] as Dictionary).keys():
		var st: Dictionary = state.units[uid]
		var unit: Dictionary = st.unit
		if not bool(unit.alive):
			continue
		var red_cfg: Dictionary = {}
		var red_side := ""
		if _has_paradox(st, "paradox_red_queen"):
			red_cfg = ParadoxCatalog.enemy_rule("paradox_red_queen")
			red_side = "enemy"
		elif not _boon(st, "paradox_red_queen").is_empty():
			red_cfg = ParadoxCatalog.friendly_rule("paradox_red_queen")
			red_side = "friendly"
		if not red_cfg.is_empty():
			while now >= int(st.red_next_ms) and int(st.red_stacks) < int(red_cfg.get("max_stacks", 10)):
				var nxt := ParadoxEngine.red_queen_next_stack(int(st.red_stacks), red_cfg)
				st.red_stacks = int(nxt.stacks)
				st.red_next_ms = int(st.red_next_ms) + ROUND_TICK_MS
				if int(nxt["gain"]) > 0:
					_recompute(st)
					_emit_paradox(int(uid), "paradox_red_queen", "red_queen_escalation", {"side": red_side, "time_based": true, "stacks_before": int(nxt.stacks_before), "stacks_after": int(st.red_stacks), "max_stacks": int(nxt.max_stacks)})
		var has_th := _has_paradox(st, "paradox_theseus") or not _boon(st, "paradox_theseus").is_empty()
		if has_th and now >= int(st.theseus_next_ms) and int(st.theseus_cycles) < 3:
			_run_theseus(st, int(uid))
			st.theseus_next_ms = int(st.theseus_next_ms) + THESEUS_TICK_MS

func _run_theseus(st: Dictionary, uid: int) -> void:
	var unit: Dictionary = st.unit
	var side := ""
	var cfg: Dictionary = {}
	if _has_paradox(st, "paradox_theseus"):
		side = "enemy"
		cfg = ParadoxCatalog.enemy_rule("paradox_theseus")
	else:
		side = "friendly"
		cfg = ParadoxCatalog.friendly_rule("paradox_theseus")
		var boon := _boon(st, "paradox_theseus")
		cfg["max_sources"] = maxi(1, int(round(float(boon.get("value", 1)))))
	var sources: Array = []
	for other_uid in (state["units"] as Dictionary).keys():
		if int(other_uid) == uid:
			continue
		var other: Dictionary = state.units[other_uid]
		if not bool(other.unit.alive) or bool(other.get("is_summon", false)):
			continue
		if str(cfg.get("source_filter", "all_field")) == "allied_only" and str(other.unit.side) != str(unit.side):
			continue
		sources.append({"actor_id": str(int(other_uid)), "base_stats": {"attack": float(other.orig_attack), "defense": float(other.orig_defense)}})
	var owner_base := {"attack": float(st.orig_attack), "defense": float(st.orig_defense)}
	var plan := ParadoxEngine.theseus_plan(owner_base, sources, st.theseus_bonus, int(st.theseus_cycles), cfg)
	if not bool(plan.get("triggered", false)):
		return
	st.theseus_bonus = (plan["new_bonus"] as Dictionary).duplicate(true)
	st.theseus_cycles = int(plan["cycles_used_after"])
	_recompute(st)
	var cleansed: Array = []
	if int(plan.get("cleanse_budget", 0)) > 0:
		var kinds: Array = cfg.get("cleanse_kinds", [])
		for i in range(unit.statuses.size()):
			if kinds.has(str(unit.statuses[i].get("kind", ""))):
				cleansed.append(str(unit.statuses[i].get("effect_id", "")))
				unit.statuses.remove_at(i)
				engine._refresh_shield(unit)
				engine._emit("cleanse", {"uid": uid, "dsh3_paradox": "paradox_theseus"})
				break
	_emit_paradox(uid, "paradox_theseus", "theseus_ship", {"side": side, "time_based": true, "cycle_index": int(plan.cycle_index), "chosen_ids": plan.chosen_ids, "added": plan.added, "new_bonus": plan.new_bonus, "cleansed": cleansed})

func _get_state_snapshot() -> Dictionary:
	return state
