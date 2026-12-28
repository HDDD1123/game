# DSH1 · 自走棋战斗内核（core/combat/）

阶段一独立交付。Godot 4.6.3 / GDScript，无 UI 依赖、无文件/时钟依赖，可无界面批量模拟。
对齐 `core/contracts/contracts.gd` 的 `BattleRequest` / `BattleResult`（schema_version = 1）。

## 文件

| 文件 | 说明 |
|---|---|
| `battle_runner.gd` | 对外入口 `simulate_battle(request) -> Dictionary`、`simulate_units(...)`、`create_engine(request)` |
| `combat_engine.gd` | 棋盘、占位、移动、寻敌、攻击、伤害、死亡、胜负、超时、状态、技能、召唤、复活 |
| `combat_hooks.gd` | 效果钩子注册表（悖论/饰品/肉鸽用） |

## 对外接口

```gdscript
const Battle = preload("res://core/combat/battle_runner.gd")
var result: Dictionary = Battle.simulate_battle(request)   # BattleRequest -> BattleResult
```

- 非法请求返回 `{}`（与 DSH6 的 `sim_battle.gd` 占位行为一致）。
- 同请求 + 同 `random_seed` 结果逐字段一致（不依赖时钟、随机设备、UI、字典遍历顺序）。
- 接到 DSH6 `core/integration/expedition_service.gd` 时，把 `SimBattle.simulate(battle)` 换成 `Battle.simulate_battle(battle)` 即可。

UI 播放（暂停/加速）：

```gdscript
var engine = Battle.create_engine(request)   # CombatEngine
engine.set_paused(false); engine.set_speed(4.0)
engine.advance(100.0)        # 每帧传入真实毫秒；内部 100ms 固定步长
var events: Array = engine.drain_events()
var result: Dictionary = engine.get_result() # 结束后取结果；未结束会按当前局面收尾
```

## 单位与属性

`BattleRequest.friendly_units / enemy_units` 每条：

```
unit_id / squad_id / profession_id / count / soldier_ids / stats / skills[] / modifiers[]
stats: hp(或 max_hp), attack, defense, speed, attack_range,
       可选 magic_attack, magic_resist, attack_speed(次/秒，默认1), crit_chance, dodge_chance, crit_mult, max_time_ms
```

- 棋盘默认 8×4（`battlefield_config.width/height`）；我方阵位 `formation.positions[unit_id|squad_id] = 0..8` 映射到左侧 3 列，敌方自动放右侧，占用冲突时取最近空格。
- 移动：每 100ms 累计 `speed` 格/秒，BFS 走到「射程内最近空格」。
- 伤害：物理 `max(0, 攻击 - 防御×0.5)`；魔法 `max(0, 魔法攻击 - 魔抗×0.5)`；技能伤害按 effect 计算。
- 暴击/闪避：`crit_chance`、`dodge_chance` 用固定种子 RNG 判定。
- 近战/远程：`attack_range` 按切比雪夫距离。
- 士兵：`soldier_ids` 仅在 `BattleResult.dead_soldier_ids / injured_soldier_ids` 汇报；不会重复计入阵亡与负伤；小队 HP 低于 25% 时标记部分负伤，全队阵亡时负伤者一并死亡。
- 胜负：一方全灭判胜/负；双方同灭或时间到且零伤害判 `draw`；超时为 `timeout`。`battlefield_config.max_time_ms` 默认 120000，另有 6000 tick 硬上限防死循环。

## 技能与效果

`skills[]` 每条：`{skill_id, cooldown_ms, targeting, effects[]}`，`targeting ∈ self / enemy_nearest(默认) / enemy_lowest_hp / enemy_highest_threat / all_enemies / all_allies / random_enemy / lowest_hp_ally`。

`effects[]` 的 `type`：

| type | 参数 |
|---|---|
| damage | amount、ratio(×攻击)、magic、radius、ignore_defense |
| heal | amount、ratio(×最大生命) |
| shield | amount、duration_ms |
| dot | damage、duration_ms、interval_ms、magic |
| control | control(stun)、duration_ms |
| summon | count、template{stats/skills/unit_id} |
| revive | ratio（复活一名同阵营已阵亡单位，每单位一次） |
| cleanse | 清除控制/持续伤害/减益，保留增益/护盾 |
| status | id、kind(buff/debuff)、duration_ms、mods{attack,defense,speed,...}、max_stacks |

## 效果钩子（悖论/饰品/自动探索）

```gdscript
engine.hooks.register("before_damage", func(engine, ctx): ...)
```

| 钩子 | ctx 字段 |
|---|---|
| before_attack / after_attack | source, target, amount, crit, cancel |
| before_damage / after_damage | source, target, amount, magic, cause, hp；before 可改 amount 或置 0 |
| before_death / after_death | unit, source |
| on_tick | time |

内置悖论钩子（读取单位 `modifiers[]` 或请求 `active_modifiers[]` 的 `stat`）：
- `damage_cap_ratio`：单次伤害上限 = max(`damage_cap_min` 默认 1, 当前生命 × value) —— 芝诺的乌龟
- `schrodinger`：受/造成伤害时 50% 变 1 或 ×2 —— 薛定谔的猫
- `observer_reduction`：按锁定它的敌人数递减伤害，上限 `observer_reduction_max` 默认 0.6 —— 观察者效应

## 测试

```
godot --headless --path apps/dungeon --script res://tests/dsh1_combat_test.gd
godot --headless --path apps/dungeon --script res://tests/dsh1_combat_batch.gd
```

- 单元：25 项（近战、远程、治疗、群攻、控制、护盾、持续伤害、召唤、复活、平局、超时、暴击、闪避、状态、伤害上限、暂停/步进一致）
- 批量：1000 场（死循环、重复死亡、dead/injured 不重叠、同种子一致性、结果契约校验）

## 未完成 / 已知限制（如实记录）

- 控制只实现了眩晕；沉默、定身、魅惑等未实现。
- 单位级 HP 代表整支小队，负伤阈值目前固定 25%、抽 25% 成员，尚未接 DSH2 的真实负伤规则。
- 复活只复活「整支已阵亡小队」的一次性比例复活，不是逐士兵复活；召唤物不进入 `soldier_ids`。
- 扫射/连锁/弹射、攻击前摇、施法读条、怒气等未实现。
- 没有接入 DSH6 的真实远征流程（需 DSH6 在 `expedition_service.gd` 替换 `sim_battle.gd` 调用）。
- 真实鼠标/Windows 实机画面未测（本模块无界面，UI 由 DSH5 负责）。
- 未对 2.1 桌面主工程做任何改动。
