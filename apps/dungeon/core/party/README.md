# DSH2 小队、兵种与军事人才（Phase 1 交付）

schema_version = 1 ｜ Godot 4.6.3 / GDScript ｜ 独立目录，不引用 `apps/desktop/`

## 文件清单（相对 apps/dungeon/）

| 文件 | 说明 |
|---|---|
| `core/party/party_rules.gd` | 士兵名单、编队、拆队/合并、阵容校验、战力预估、战果结算、转职、退役、装备槽、阵容保存 |
| `core/party/talent_rules.gd` | 人才指挥修正、战斗事件触发状态机（次数上限）、数据自检 |
| `data/units/professions.json` | 6 基础职业：unit_militia / unit_shield / unit_swordsman / unit_archer / unit_spearman / unit_healer |
| `data/units/skills.json` | 6 个兵种技能（触发时机 + 效果数据） |
| `data/talents/talents.json` | 7 名人才：talent_marshal / ranger / guardian / summoner / banner / scholar / berserker；含 ability 与 command_modifiers |
| `tests/dsh2_data.gd` | 数据自检（24 checks） |
| `tests/dsh2_party.gd` | 编队/校验/拆合/装备/转职/退役/保存（40 checks） |
| `tests/dsh2_talent_events.gd` | 人才能力触发与修正注入（19 checks） |
| `tests/dsh2_casualties.gd` | 战果结算与异常防护（18 checks） |
| `tests/dsh2_battle_request.gd` | 生成合法 BattleRequest（9 checks） |
| `tests/dsh2_skills_roster.gd` | 兵种技能触发/冷却、装备修正、名册生成、自动编队（23 checks） |
| `core/party/skill_rules.gd` | 6 个兵种技能的触发/冷却状态机 |
| `core/party/samples/` | 友军单位、人才、技能、战果、装备样例（给 DSH1/4/5/6） |

## 接口（供 DSH6 接入）

```gdscript
const Party = preload("res://core/party/party_rules.gd")
var p = Party.new()

p.professions() / p.profession("unit_archer") / p.skill("skill_heal_light") / p.talents() / p.talent("talent_marshal") / p.items()
p.validate_data()                                   # 数据自检 {ok, errors, professions, talents}
p.index_soldiers(Array) -> {ok, errors, soldiers}   # 按 soldier_id 建索引，逐条过公共契约
p.form_squad(squad_id, profession_id, soldier_ids, soldiers_index, formation_position=0) -> {ok, errors, squad}
p.validate_party(party_array, soldiers_index) -> {ok, errors}
p.power_estimate(squad, talent_id="") -> int
p.split_squad(squad, keep_count, new_squad_id, new_position) -> {ok, errors, squads[2]}
p.merge_squads(first, second, merged_id) -> {ok, errors, squad}
p.apply_battle_result(soldiers_index, squads, battle_result) -> {ok, errors, soldiers, squads}
p.promote(soldier, new_profession_id) -> {ok, errors, soldier, fact}   # 仅民兵可转、不可逆
p.retirement_experience(elder_soldier, ratio=0.5) -> {ok, errors, barracks_experience, soldier, fact}
p.validate_equipment(soldier, item_ids, items_index) -> {ok, errors, equipment_ids, accessory_ids}
p.save_party(squads) / p.load_party(saved, soldiers_index)
p.generate_roster(seed, count=10) -> Array        # 确定性模拟名册
p.equipment_modifiers(item_ids, items_index) -> {ok, errors, modifiers}
p.power_estimate_with_modifiers(squad, modifiers) -> int
p.auto_form_party(soldiers_index, talent_id="") -> {ok, squads}

const Skills = preload("res://core/party/skill_rules.gd")
var sk = Skills.new()
sk.create_state("skill_shield_wall") / sk.handle_event(state, {type:"battle_start"|"attack"|"damaged"|"turn_start"}) -> {ok, triggered, effects, state}

const Talents = preload("res://core/party/talent_rules.gd")
var t = Talents.new()
t.validate_data() -> {ok, errors, talents}
t.command_modifiers("talent_marshal") -> Array[ModifierData]
t.apply_command_modifiers(squads, "talent_marshal") -> {ok, squads, added}
t.create_state("talent_marshal") / t.handle_event(state, {type, hp_ratio?}) -> {ok, triggered, effects, state}
```

- 小队对象就是 `SquadData`（字段见 docs/02），可直接放进 `BattleRequest.party` / `friendly_units[].unit_id = squad_id`，`count = alive_count`，`soldier_ids` 保留真实人口。
- 稳定 ID 沿用 `unit_*` 与 `talent_*`；`talent_scholar`（学士）是接口包临时 ID，保留不动，另加 `talent_berserker`（狂战领主）补足设计目标第 6 名。
- 数据集中在 `data/units/*.json`、`data/talents/*.json`，业务文件不写死数值。
- 年龄：只允许 `age_stage == "adult"` 且健康状态 healthy 的士兵编队（公共契约规则一致）。

## 未完成 / 待接入（Phase 2 及以后）

1. 真实战斗内核（DSH1）接入：`friendly_units` / `active_modifiers` 已按契约生成；真实战斗事件流还没接。
2. 人才等级成长、装备/饰品数值加成生效（目前只做槽位校验，物品 modifier 由 DSH6/DSH1 统一执行）。
3. 兵站研究、经验转化落库（退役只返回换算值，由 DSH6 写 `barracks.experience`）。
4. 自动远征编队偏好（仅 `talent_marshal` 标了 `auto_expedition`）。
5. 真实 UI（DSH5）未接。

## 自测

```powershell
$godot = "D:\tools\godot\Godot_v4.6.3-stable_win64_console.exe"
& $godot --headless --path apps/dungeon --script res://tests/dsh2_data.gd            # 24 checks, 0 failures
& $godot --headless --path apps/dungeon --script res://tests/dsh2_party.gd           # 40 checks, 0 failures
& $godot --headless --path apps/dungeon --script res://tests/dsh2_talent_events.gd   # 19 checks, 0 failures
& $godot --headless --path apps/dungeon --script res://tests/dsh2_casualties.gd      # 18 checks, 0 failures
& $godot --headless --path apps/dungeon --script res://tests/dsh2_battle_request.gd  #  9 checks, 0 failures
```
& $godot --headless --path apps/dungeon --script res://tests/dsh2_skills_roster.gd    # 23 checks, 0 failures
合计 **6 组 133 checks / 0 failures**；DSH6 原有 6 组 223 项回归也全过。


---

## Phase 2 接入 DSH1 战斗内核（2026-12-28 追加）

按 DSH1 接口包（`core/combat/README.md`、`docs/02`）对齐：

- 数据 `data/units/skills.json` 与 `data/talents/talents.json` 的每条主动技能新增 `combat` 块：
  `{cooldown_ms, targeting, effects}`（targeting / effects 类型均按 DSH1 约定）。被动技能（passive_*）不参与。
- `skill_rules.combat_skill(id)` / `validate_combat_skills()`：13 条主动技能全部带合法 combat 块。
- `talent_rules.active_combat_skills(talent_id)`：人才主动技能转成 DSH1 skills[]。
- `party_rules.friendly_units(party, soldiers, talent_id)`：`stats.hp = round(单兵 max_hp × 存活人数 × 等级成长)`、
  `attack = round(单兵 attack × 等级成长)`，人才指挥修正（this_expedition 的 add/mul）烘焙进 stats，
  首个阵位小队追加人才主动技能。
- `party_rules.build_battle_request(party, soldiers, talent_id, enemy_units, meta)`：完整 BattleRequest。
- 测试 `tests/dsh2_combat_integration.gd`（20 checks）：真实 Battle.simulate_battle 跑通、同种子可复现、
  BattleResult 过契约、dead/injured 都是本队且不重叠、DSH1 结果能被 `apply_battle_result` 回写。

限制：DSH1 目前只把 modifiers 用于悖论 stat（damage_cap_ratio 等），所以人才指挥修正是**在生成 BattleRequest 时烘焙进 stats** 的，不是交给引擎动态叠加。

DSH2 测试：7 组 153 checks / 0 failures；DSH6 回归 6 组 219 项 + DSH1 3 组 1038 项全过。
