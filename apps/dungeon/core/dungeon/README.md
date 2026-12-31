# core/dungeon

DSH4 负责：副本、无限模式、关卡、哨站、远征推进、探索流程与基础入侵入口。**Phase 1 已交付**（测试值数据 + 模拟战斗结果驱动）。

## 文件

| 文件 | 用途 |
|---|---|
| `dungeon_catalog.gd` | 读 `data/dungeons/` 与 `data/encounters/`；`validate()` 自检；`stage_for(dungeon_id, mode, stage_number)` 返回当前关（含 `enemy_units`，通过 DSH3 `enemy_catalog.gd` 构建并在无限模式按 depth 缩放）；`list_for_select()`、`available` 用到的哨站解析 |
| `exploration_service.gd` | 探索流程状态机：`start / restart / pause / resume / retreat / advance / choose / battle_request / view / save_snapshot / restore_snapshot`；`threat_site_for / build_invasion_request / invasion_settlement` 预留入侵入口 |
| `data/dungeons/*.json` | 3 个副本 × 20 关（`dungeon_forest_ruins`、`dungeon_abandoned_mine`、`dungeon_necropolis`）、`index.json`、`upgrades.json`（13 个本次远征临时强化，Phase 1 测试值） |
| `data/encounters/encounters.json` | 8 个奇遇（选项 / 代价 / 资源与碎片 / 临时强化 / 中文反馈） |
| `tests/test_dsh4_*.gd`, `tests/dsh4_*.gd` | 179 + 145 + 48 = 372 checks（模拟战斗为 `tests/dsh4_mock_battle.gd`，明确 `SIMULATION=true`） |

## 与 DSH6 公共接口的对接

- 状态放在 `state["expedition"]`（字段对齐 `core/contracts/contracts.gd::validate_expedition_state`），进度写 `state["dungeon_progress"][dungeon_id]`（与 DSH6 `Settlement` 同结构，额外含 `first_clear_claimed`、`infinite_best`）。
- 开始/重新挑战后可直接调用 DSH6 `core/rewards/settlement.gd::build_result(state)` + `apply_result(state, result)`（测试已联调：通关/撤退/重复结算幂等）。
- 战斗请求 `battle_request(state)`：若 DSH2 `core/party/party_rules.gd` 可用且 `state.soldiers` 非空，生成完整 `BattleRequest`（`friendly_units` 带 `soldier_ids`）；否则生成最小请求。DSH1 `CombatEngine` 可通过 `core/enemies/dsh1_bridge.gd::simulate_battle(request)` 作为 resolver 接入；Phase 1 测试用 `tests/dsh4_scripted_resolver.gd`。
- 节点类型：`normal / elite / boss / event / reward / upgrade`；`advance()` 一次推进一个节点（战斗附带 `BattleResult` 或 `resolver`；奇遇/强化进入 `awaiting_choice` 后用 `choose()`；奖励/补给节点自动入 `pending_rewards`）。
- 玩法规则：每关进入扣除 `stage.supply_cost`（不足 → 立刻 `defeated` 并记 `supply_shortage`）；只有战斗胜利才产出关卡奖励与首通奖励（`RewardGenerator`）；首通仅手动（配置 `auto_first_clear_enabled` 为真时自动也算）；哨站只在手动（或配置允许）时解锁，每副本第 5/10/15 关是哨站关；重新挑战只能从入口或已解锁哨站出发；**阵亡不复生、消耗补给不退回、临时强化不继承**。
- 无限模式：由 `stage_for(dungeon_id, "infinite", n)` 按 20 层模板循环生成（`stage_<suffix>_inf_%03d`），敌人按 DSH3 `enemy_catalog.gd` 的 depth 缩放；不产生哨站/首通奖励，不会自动 `cleared`，只能 `retreat()` → `run_status="ended"`；记录 `infinite_best_depth` 与 `dungeon_progress[].infinite_best`。
- 威胁/入侵：只提供 `threat_site_for`、`threat_changes` 记号（精英胜利 `pushed`、首领胜利 `cleared`）与 `build_invasion_request(site_id, threat_level)` / `invasion_settlement` 占位；**不实现真实威胁时钟**（由 DSH2/DSH6 负责），Phase 1 未改 `core/integration/expedition_service.gd`。

## 已知边界（Phase 1）

- 所有数值为可配置测试值（`status: "phase1_test_values"`）；奖励表暂复用 DSH6 现有 `tbl_forest_*` 三张表，等 DSH6 补矿井/墓园专用表后替换。
- 战斗为模拟（`tests/dsh4_mock_battle.gd`）与脚本化解析器；真实 DSH1/DSH2/DSH3 全链路、真实 UI、真人时长未验证。
- 强化只写入 `temporary_modifiers`（ModifierData 格式），战斗引擎是否消费这些 modifier 取决于 DSH1 的 modifier 支持（Phase 2 对齐）。
- DSH6 需要把 `Data.dungeon()` / `expedition_service.gd` 的关卡来源切换到 `DungeonCatalog` 才能让主工程真正使用 3 个 20 关副本（本交付未改公共文件）。
