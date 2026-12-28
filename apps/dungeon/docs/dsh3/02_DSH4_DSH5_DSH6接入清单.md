# DSH3 交付给 DSH4 / DSH5 / DSH6 的接入清单

> 依赖公共契约：DSH6 `schema_version = 1`，已对齐 2026-12-28 DSH1 b042046 接口包。DSH3 没有修改任何公共文件；以下区分“现在可直接调用”与“需 DSH6/DSH4/DSH5 在归属目录合入”。DSH1 真实适配/桥接细节见 `04_DSH1内核接口对齐与桥接说明.md`。

## 1. DSH4：副本/关卡/推进侧

### 1.1 可直接使用的敌人配置与样例

```gdscript
const EnemyCatalog = preload("res://core/enemies/enemy_catalog.gd")

# 普通战斗：按深度 3 生成 2 只哥布林 + 1 只弓手，直接放入 stage.enemy_units
var a := EnemyCatalog.to_battle_unit("enemy_goblin", 2, {"depth": 3})
var b := EnemyCatalog.to_battle_unit("enemy_archer", 1, {"depth": 3})

# 精英：普通怪 + elite 倍率
var elite := EnemyCatalog.to_battle_unit("enemy_brute", 1, {"depth": 5, "elite": true})

# 首领（三个副本各一个）
var forest_boss := EnemyCatalog.to_battle_unit("enemy_boss_treant", 1, {"depth": 5})
var mine_boss := EnemyCatalog.to_battle_unit("enemy_boss_forgemaw", 1, {"depth": 10})
var grave_boss := EnemyCatalog.to_battle_unit("enemy_boss_necrolord", 1, {"depth": 15})

# 黑暗悖论体：普通怪/首领 + 1 个悖论；首领可用白名单双悖论
var built := EnemyCatalog.build_paradox_entity("enemy_goblin", ["paradox_zeno"], {"count": 1, "depth": 3})
if built.ok:
    var zeno_goblin: Dictionary = built.unit # 放进 enemy_units；已通过 DSH6 BattleRequest 校验
var boss_combo := EnemyCatalog.build_paradox_entity("enemy_boss_treant", ["paradox_grandfather", "paradox_red_queen"], {"depth": 8})
```

- `to_battle_unit` 返回含中文显示资料、完整技能/阶段/行为偏好的 Dictionary；最小必需字段仍是 `unit_id,count,stats`，DSH6 公共校验只检查这层，额外字段可随存档/请求透传。
- 复合 `unit_id` 规范见 `01_DSH3接口与行为规范.md` §2。**不要手工拼字符串判断掉落**，用 `EnemyCatalog.fragment_ids_for_unit(unit_id)` 或 DSH6 合入 `data/paradoxes/fragment_drops.json`。
- 仅召唤用单位 `enemy_skeleton_familiar`、`enemy_treant_sapling` 不应直接配置为普通关卡敌人；它们由 DSH3 技能/阶段召唤。`to_battle_unit` 技术上能生成它们但 `rank=summon`、不进怪物池、不附着悖论、不单独映射碎片。
- 当前配置数值是可调测试值，正式数值仍需 DSH4 的关卡节奏与 DSH3 平衡阶段联调。DSH3 没改 DSH4 的 `data/dungeons/`、`data/encounters/`、`data/fixtures/`。

### 1.2 敌人 ID 与定位/机制速查

| 稳定 ID | 显示名 | 定位 | 主要机制（实际数据/运行时有测试） |
|---|---|---|---|
| `enemy_goblin` | 哥布林斥候 | 近战突击 | 优先最低当前生命，伏击 150% 物理，冷却3 |
| `enemy_archer` | 骸骨弓手 | 远程点射 | 优先最高攻击，贯骨箭 150% 物理，冷却3 |
| `enemy_ironback` | 铁背岩龟 | 高防御护盾 | 高防高生命，磐石甲壳获得最大生命22%护盾 |
| `enemy_cultist_healer` | 腐根祭司 | 治疗支援 | 为最低生命比例受伤友方恢复 `4+140%攻击`；无人受伤改普攻 |
| `enemy_necromancer` | 唤骨术士 | 召唤增援 | 每3回合可召 1 骸骨仆从，活跃≤2累计≤3 |
| `enemy_gravebound` | 复生尸傀 | 自我复生 | 首次致命 40% 生命复生并净化，整场1次 |
| `enemy_venom_spitter` | 毒囊蛛 | 中毒 DoT | 腐毒每回合每层3魔法伤害，持续3回合可刷新，最多5层 |
| `enemy_bomber` | 爆裂菌人 | 范围爆发 | 全体魔法伤害75%攻击 |
| `enemy_wraith` | 哀嚎幽魂 | 恐惧控制 | 对最高攻击施加1回合控制，使跳过下一次行动 |
| `enemy_brute` | 岩甲蛮兵 | 重装重击 | 碎骨重击170%物理打最高攻击 |
| `enemy_shieldbearer` | 黑铁盾卫 | 护盾保护 | 为最低生命比例友方（可自己）加其最大生命18%护盾 |
| `enemy_assassin` | 影刃刺客 | 高速斩杀 | 高攻高速低生存，影袭处决160%物理打最低当前生命 |
| `enemy_skeleton_familiar` | 骸骨仆从 | 仅召唤 | 术士/墓冠之主的近战仆从 |
| `enemy_treant_sapling` | 古木幼体 | 仅召唤 | 古木第二阶段召唤，其存活是古木再生条件 |

### 1.3 首领与建议归属（DSH4 配关卡）

| 稳定首领 ID | 显示名 | 建议副本 | 机制差异 |
|---|---|---|---|
| `enemy_boss_treant` | 栎心·守林古木 | 林间废墟 | 荆棘扫击物理范围、盘根禁锢控制；70% 生命疯长召 2 幼体并获得攻击+15%，有幼体存活才每回合再生4%；35% 生命焚林之怒攻击再+35%并习得万棘怒涛魔法范围 |
| `enemy_boss_forgemaw` | 铁颚·熔炉暴君 | 荒废矿井 | 炉壳重劈；65% 生命炉心过载攻击+30%但防御−30%/魔抗−20%，开始熔岩喷涌范围魔法+灼烧；30% 生命熔毁攻击再+35%、获得25%最大生命护盾、开始单体处决 |
| `enemy_boss_necrolord` | 莫尔·墓冠之主 | 亡灵墓园 | 周期召骸骨仆从（活跃≤3累计≤4），汲魂造成伤害并回复实伤50%；60% 生命亡者回响攻击+20%，每个骸骨仆从死亡回复首领6%最大生命；30% 生命永夜仪典攻击再+30%，开始墓冠诅咒范围伤害+可叠3层的枯萎 |

阈值在受伤后判定，每个阶段每场一次。具体百分比/冷却/状态见 `data/enemies/bosses.json`，都可集中调值。

### 1.4 怪物池与阵容生成

| 怪物池 ID | 对应副本 | 覆盖（可调） |
|---|---|---|
| `pool_forest_ruins` | 林间废墟 | 哥布林、弓手、毒囊蛛、菌人、祭司、岩龟、刺客 |
| `pool_abandoned_mine` | 荒废矿井 | 哥布林、岩龟、蛮兵、盾卫、菌人、弓手、刺客 |
| `pool_undead_graveyard` | 亡灵墓园 | 尸傀、唤骨术士、幽魂、弓手、祭司 |

```gdscript
var lineup := EnemyCatalog.generate_lineup("pool_undead_graveyard", 11, depth=5, rng_seed=7919)
if lineup.ok:
    # lineup.enemy_units 可直接进入 stage.enemy_units；spent<=budget，总数<=max_units
    # 需要精英时，可再按 DSH4 自己的关卡规则替换/添加 elite 或悖论附着；不要改 DSH3 数据。
```

`generate_lineup` 是完全确定性的；DSH4 若用自己 RNG 传入明确 seed 即可复现。预算不足返回空数组不超支。DSH4 仍可只采用 DSH3 的怪物池/条目，自行配置固定关卡；不强制使用生成器。

## 2. DSH5：界面/显示资料

- 所有显示名、定位中文标签、描述、技能名/描述、状态名/描述、首领阶段名/描述都已在 DSH3 JSON 中，是玩家可见中文；稳定 ID 只做内部键，不得直接显示。
- 可用字段：敌人 `name, role_label, description, tags, attack_type, stats, skills[].name/description, passives[].name/description, phases[].name/description`；复合体 `unit["name"]` 为“基础中文名·悖论中文名”，另有 `paradox_ids/paradox_names/fragment_ids`。`role`/`rank`/`targeting`/`effect.type` 为内部枚举，显示前应映射中文。
- 悖论显示资料在 `paradoxes.json` 每条：`name, rarity, tags, description(敌方), friendly_description(友方纯强化), display{badge, short_effect, enemy_color, friendly_color}`；碎片/饰品中文名在提案物品 `item_proposals.json`。例如 `paradox_zeno.display.badge="芝诺"`、`short_effect="每击至多损半"`。
- 若第一阶段界面要播放 DSH3 参考战斗，可读取 `EnemyRuntime.events`：`skill_used`（含普攻）、`damage`（含 physical/magic、amount final、盾吸收、hp变化、lethal、revived）、`heal`、`status_*`、`shield_gained`、`summon`、`death`、`revive`、`phase_change` 等；字段见接口文档 §7。**它只是 DSH3 参考运行时事件，不是 DSH1 正式事件；DSH5 正式战斗仍需接 DSH1。** `REFERENCE_ONLY=true` 需明确不向玩家展示内部英文 ID。
- DSH5 若要处理碎片/饰品入口，应由 DSH6 先合入新四条公共物品/配方并接真实 `Progression`；DSH3 不直接创建 UI 按钮/场景，也不宣称独立可玩界面已经交付。

## 3. DSH6：公共工程/数据/奖励/存档接入

### 3.1 稳定 ID 总表（不改名）

**悖论 / 碎片 / 饰品（8×3）**

| paradox_id | 中文名 | fragment_id | accessory_id | 饰品提案中文名 |
|---|---|---|---|---|
| `paradox_zeno` | 芝诺的乌龟 | `fragment_zeno`（现有） | `accessory_zeno`（现有） | 芝诺之壳 |
| `paradox_theseus` | 忒修斯之船 | `fragment_theseus`（现有） | `accessory_theseus`（现有） | 忒修斯之舵 |
| `paradox_schrodinger` | 薛定谔的猫 | `fragment_schrodinger`（现有） | `accessory_schrodinger`（现有） | 薛定谔的盒 |
| `paradox_observer` | 观察者效应 | `fragment_observer`（现有） | `accessory_observer`（现有） | 观察者之镜 |
| `paradox_grandfather` | 祖父悖论 | `fragment_grandfather`（新增提案） | `accessory_grandfather`（新增提案） | 回溯怀表 |
| `paradox_sorites` | 堆垛悖论 | `fragment_sorites`（新增提案） | `accessory_sorites`（新增提案） | 千粒之秤 |
| `paradox_red_queen` | 红皇后效应 | `fragment_red_queen`（新增提案） | `accessory_red_queen`（新增提案） | 竞逐之冠 |
| `paradox_survivor_bias` | 幸存者偏差 | `fragment_survivor_bias`（新增提案） | `accessory_survivor_bias`（新增提案） | 生还者之盾 |

敌人 ID 见 §1.2/1.3：12 普通 `enemy_*`、3 首领 `enemy_boss_*`、2 召唤 `enemy_skeleton_familiar`/`enemy_treant_sapling`；无改名。现有 DSH6 provisional `enemy_goblin/enemy_archer/enemy_boss_treant` 名称沿用为正式数据 ID。DSH3 正式数据位于归属目录 `data/enemies/`，没有替换/覆盖 DSH6 `data/fixtures/provisional_*`。

### 3.2 前四组：ID/数值不变，但需 DSH6 按 DSH1 b042046 同步 stat 名/伴随参数

DSH1 接口包明确其内置 stat 为 `damage_cap_ratio` / `damage_cap_min` / `schrodinger` / `observer_reduction` / `observer_reduction_max`，并提醒旧 DSH6 `items.json` 中 `quantum_double_chance`、`observed_damage_reduction` 等是第一天暂定名。DSH3 正式 `item_proposals.json` 现在按此统一；DSH6 参考基线 b042046 仍保留旧公共 items（DSH3 未改），所以**合入时请 DSH6 同步**：

- `fragment_zeno` / `accessory_zeno`：主效果仍 `modifier_id=mod_fragment_zeno/mod_accessory_zeno`、`damage_cap_ratio=0.5`、原 source/scope 不变；新增同来源伴随效果 `mod_damage_cap_min` → `damage_cap_min=8`（`mod_fragment_zeno_min_cap` / `mod_accessory_zeno_min_cap`）。DSH1 内置 hook 才能保留最低上限 8 而非默认1。
- `fragment_theseus` / `accessory_theseus`：与当前公共 items **完全不变**（`periodic_copy_power=1`；DSH3 扩展桥把它解释为每周期来源数，DSH1 原生不识别）。
- `fragment_schrodinger` / `accessory_schrodinger`：原 `quantum_double_chance=0.25` 改为 **`schrodinger_boon=0.25`**，modifier_id/source/scope/value 不变；描述更新为纯强化双方向。不能给友方使用 DSH1 敌方内置 `schrodinger`，否则会得到坏随机；桥负责把 `schrodinger_boon` 作为纯增益执行。
- `fragment_observer` / `accessory_observer`：原 `observed_damage_reduction=0.1` 改为 **`observer_reduction=0.1`** 并补伴随 **`observer_reduction_max=0.4`**；value/source/scope/modifier_id 主效果不变。这样 DSH1 内置观察者才会识别且封顶40%（不是默认60%）。
- DSH3 的参考运行时/纯函数继续兼容读取旧暂定名；DSH1 真实桥在合入前也能从旧公共 items 读出，但规范提案才是应写入公共数据的版本。无公共 schema/版本号变化；配方前4不变。

### 3.3 新增四条：请 DSH6 在归属公共目录合入

`data/paradoxes/item_proposals.json` 已给可直接复制的规范 `items`（含前四组同步后的版本 + 后四组新增）和 `recipes`（全8）。需 DSH6 做：

1. `data/items/items.json` 按 §3.2 更新前4组主/伴随效果，并追加后 4 碎片 + 后 4 饰品；`data/items/recipes.json` 追加 `recipe_grandfather/sorites/red_queen/survivor_bias`（每个 1 碎片 + `ore:5` → 对应饰品，可调）。
2. `data/rewards/loot_tables.json` 的 `fragment_pool` 扩为 `item_proposals.json.fragment_pool_proposal` 的 8 项（前四原顺序不变）。
3. `normal_starter.json`/存档结构不改；若用 `Progression.use_fragment_now/craft_accessory/equip_accessory`，现有逻辑直接读取公共 items/recipes 后的新条目；新增饰品效果在下次远征通过 `ParadoxEngine.boons_from_modifiers` 解释。DSH3 不直接写 `state`、仓库或奖励。
4. 如果 DSH6 当前 UI/占位数据只显示 4 种，需在 UI 属主更新后才会出现后四种；在合入前请如实标“碎片/饰品提案待 DSH6 接收”，不要宣称玩家已可获得。

新增物品效果均为 `op:"add"`、`source:"paradox_fragment"`/`"accessory"`、scope 分别 `this_expedition`/`this_battle`，item id 符合稳定 ID：

| item | stat | value | 名称 |
|---|---|---|---|
| `fragment_grandfather` / `accessory_grandfather` | `rewind_hp_ratio` | 0.25 | 祖父的碎片 / 回溯怀表 |
| `fragment_sorites` / `accessory_sorites` | `heap_threshold_bonus` | 0.25 | 堆垛的碎片 / 千粒之秤 |
| `fragment_red_queen` / `accessory_red_queen` | `red_queen_attack_per_stack` | 0.06 | 红皇后的碎片 / 竞逐之冠 |
| `fragment_survivor_bias` / `accessory_survivor_bias` | `survivor_bias_per_stack` | 0.08 | 幸存者的碎片 / 生还者之盾 |

DSH6 `Contracts.validate_item/validate_modifier` 对 16 个提案物品及其全部效果（含 Zeno/Observer 伴随参数）通过，无需改 schema。

### 3.4 敌人→碎片映射（已给静态表）

- 文件 `data/paradoxes/fragment_drops.json`（DSH3 归属目录）：`by_paradox` 8 条；`entries` 129 条 = 12 普通怪×8 + 3 首领×8 单悖论（120）+ 3 首领×3 兼容双悖论（9）；`drops{unit_id: [fragment_ids]}` 同内容。每条与 `EnemyCatalog.fragment_ids_for_unit` 复算一致并单测。
- 约定：未附着悖论的敌人无 DSH3 固定碎片映射，继续走 DSH6 原奖励概率/普通池；击败有 1 个悖论的黑暗悖论体→对应 1 个碎片；白名单双悖论首领→对应 2 个碎片（例如 `enemy_boss_treant__paradox_grandfather__paradox_red_queen` → `["fragment_grandfather","fragment_red_queen"]`）。DSH6 若当前奖励表只支持单碎片，可在整合层决定双掉落合并/二选一，但请以稳定 `fragment_ids` 事实为准，不要改复合 ID。
- `BattleResult.reward_facts.defeated_enemy_ids` 应保留实际 `unit_id`（可能是复合 ID）或由 DSH1 直接在 `BattleResult`/奖励事实里保留；DSH3 不发放奖励、不算经验/资源/人口。

### 3.5 给 DSH1/DSH6 的挂接建议

- **现在可用的真实 DSH1 适配**：`Dsh1Adapter.to_dsh1_unit(enemy_id,count,options)` 生成 DSH1 b042046 原生可执行敌人；`Dsh1Adapter.convert_request(request)` 可转换含 DSH3 丰富敌人的请求；直接 `Battle.simulate_battle(converted_request)` 即可在真实 DSH1 跑普通怪技能与原生内置 Zeno/Schrodinger/Observer。`Dsh1Adapter` 不修改 `core/combat/`。
- **八条悖论真实执行路径**：`Dsh1Bridge.simulate_battle(request)` 创建真实 `CombatEngine`，由 DSH3 扩展钩子执行全部8条（友方纯增益仅我方、敌方完全定义、确定性独立 RNG、祖父回档、堆垛触发、红皇后/幸存者真实改属性）。DSH6 要启用完整 DSH3 规则时，把 `Battle.simulate_battle(request)` 改为 `Dsh1Bridge.simulate_battle(request)` 即可；DSH1 原生调用仍是基础路径。**当前整合工程的 `expedition_service.gd` 没有修改去调用 Bridge；这需要 DSH6/负责人接收后决定替换点。**
- 输入要求：DSH1 b042046 不读取 DSH3 丰富字段 `skills[].cooldown/effects[].type:damage...`，所以 DSH4/DSH6 必须先用 Adapter 转换（或使用 `to_dsh1_unit` 直接生成 DSH1-ready 条目）。`Dsh1Bridge` 会自动转换带 `module:"DSH3"` 的丰富敌人。
- 技能执行边界：原生 DSH1 仅支持伤害/治疗/固定盾/DoT/眩晕/召唤/整队复活/状态，且没有阶段、条件再生、单技能召唤上限；Adapter 仅把第一阶段技能给原生 DSH1，无法执行的机制没有被假装完成。完整12怪+3首领+8悖论逐行动/逐阶段验收仍由 `enemy_runtime.gd` 5 套旧套件，真实 DSH1 原生技能子集+8悖论由新增 `dsh3_dsh1_integration.gd` 120项验收。详见文档04。

## 4. 交接时请 DSH6 重点检查

- [ ] 文件仅在 `core/enemies/`、`data/enemies/`、`data/paradoxes/`、`tests/dsh3_*`/`tests/run_dsh3_tests.ps1`、`docs/dsh3/`；未改 `core/contracts/`、`data/items/`、`data/rewards/`、`data/fixtures/`、`core/integration/` 等公共文件。
- [ ] 运行 `tests/run_dsh3_tests.ps1 -Godot <4.6.3 console exe>` 汇总应为 **6 套 / 2192 checks / 0 failures**；再跑基线 DSH6 6套219项 + DSH1 3套1038项=1257/0。
- [ ] 按 §3.2/3.3 同步前四组规范 stat/伴随参数并合入后四组公共物品/配方/池，或在交接记录标为待合入；公共 `data/items` 仍归 DSH6，DSH3 的 `item_proposals.json` 不会自动被 `Data.items()` 读取。
- [ ] DSH1/DSH6 决定正式接入点使用 `Dsh1Adapter` 原生子集与 `Dsh1Bridge` 八悖论钩子；DSH4 用 `to_battle_unit/build_paradox_entity/generate_lineup` + `Dsh1Adapter.to_dsh1_unit` 生成真实 DSH1-ready 敌人；DSH5 读取中文 display。
