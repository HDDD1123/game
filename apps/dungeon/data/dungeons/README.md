# data/dungeons

DSH4 负责：地下城/关卡正式数据（Phase 1 可调测试值）。

| 文件 | 内容 |
|---|---|
| `index.json` | 3 个副本的摘要（选择界面用） |
| `dungeon_forest_ruins.json` | 林间废墟：20 关 |
| `dungeon_abandoned_mine.json` | 荒废矿井：20 关 |
| `dungeon_necropolis.json` | 亡灵墓园：20 关 |
| `upgrades.json` | 13 个本次远征临时强化（`ModifierData` 形状） |

## 关卡节点序列（每个副本相同结构）

`normal, normal, elite, event, elite(哨站), normal, normal, reward, elite, elite(哨站), normal, normal, event, upgrade, elite(哨站), normal, event, reward, elite, boss`

- 哨站关：第 5 / 10 / 15 关（清完后解锁 `checkpoint_stage_<suffix>_05|10|15`，从下一关重新出发）。
- 节点类型：`normal / elite / boss`（战斗）、`event`（奇遇，引用 `data/encounters/encounters.json`）、`reward`（补给点，`stage_reward` 直接入待结算奖励）、`upgrade`（强化三选一，`upgrade_pool` 至少 3 个，来自 `upgrades.json`）。
- 背景循环：`backgrounds[(关卡序号-1) // 5 % 4]`，每 5 关换一次，可在 `dungeon_catalog.gd::validate()` 里核对。
- 敌人：`enemies` 是蓝图（`enemy_id` + `count` + 可选 `elite` / `paradox_ids`）；`stage_for()` 用 DSH3 `core/enemies/enemy_catalog.gd::to_battle_unit()`（或 `build_paradox_entity()`）生成带完整行为和 stats 的 `enemy_units`。第 9 / 19 关的精英附带 1 个悖论（各副本不同）。
- `reward_table` 暂复用 DSH6 现有三张资源表 `tbl_forest_normal/elite/boss`（`data/rewards/loot_tables.json` 由 DSH6 拥有）；DSH6 增加专用表后把字段替换成 `tbl_mine_*` / `tbl_necropolis_*` 即可。
- `fragment_chance`：手动 0.10/0.22/0.45（普通/精英/首领），自动 0.03/0.06/0.12。
- `supply_cost`：普通/精英/奇遇/奖励/强化节点 1 粮，首领 2 粮。
- 首通奖励 `first_clear_rewards`：普通 2 矿、精英 4 矿、首领 8 矿（只给手动或配置允许的自动）。

## 无限模式

每个副本 JSON 的 `infinite` 段：`stage_id_prefix = stage_<suffix>_inf_`，20 层模板循环（第 21 层回到第 1 关模板），不产生哨站/首通奖励，敌人成长委托 DSH3 `enemy_catalog.gd` 的 `depth` 缩放（`to_battle_unit(..., {"depth": n})`，封顶在 `data/enemies/growth.json`）。不自动通关，只能主动撤退 → `ended`。

## 形成方式

Phase 1 数据由本地生成脚本（不随仓库交付）生成后写入本目录；所有数值标注 `status: "phase1_test_values"`，待负责人/实测后调整。未改动 `data/fixtures/provisional_dungeon.json`（DSH6 占位）。
