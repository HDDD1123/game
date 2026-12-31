# data/encounters

DSH4 负责：奇遇正式数据（Phase 1 测试值 8 个，`encounters.json`）。

每个奇遇：`encounter_id / name / tone / text / choices[]`；每个选项 `choice_id / label / effects[] / result_text`。
效果类型（`exploration_service.gd::choose` 处理）：
- `{"kind":"resource","target_id":"food|wood|ore","amount":正数}` → 进入本次远征 `pending_rewards`（结算时由 DSH6 按带回比例入账）。
- `{"kind":"cost","target_id":"food|wood|ore","amount":正数}` → 从 `remaining_supplies` 扣除；不足则选项 `can_choose=false` 且 `choose()` 拒绝。
- `{"kind":"fragment","target_id":"fragment_xxx","amount":1}` → 进入 `pending_rewards`（`fragment_*` 来自 `data/items/items.json` / `loot_tables.fragment_pool`）。
- `{"kind":"temporary_modifier","target_id":"rogue_xxx"}` → 追加到 `temporary_modifiers`（定义在 `data/dungeons/upgrades.json`，`ModifierData` 形状：`modifier_id/source/stat/description/scope/op/value`），远征结束清除。

| 奇遇 | 出现副本 | 选项概要 |
|---|---|---|
| `enc_old_granary` 旧粮窖 | 林间废墟、亡灵墓园 | 粮 +8 / 临时强化 + 矿 +3 |
| `enc_wandering_merchant` 行脚商人 | 林间废墟 | 粮 +5 / 木 +4 |
| `enc_ancient_altar` 古祭坛 | 林间废墟 | 临时祝福 / 矿 +5 |
| `enc_collapsed_tunnel` 塌方矿道 | 荒废矿井 | 临时加速 / 矿 +6 |
| `enc_trapped_miners` 被困矿工 | 荒废矿井 | 粮 -3 → 临时护盾 / 矿 +5 |
| `enc_lost_blueprint` 遗失的图纸 | 荒废矿井 | 临时附燃 / 木 +4 |
| `enc_ghost_scribe` 亡灵史官 | 亡灵墓园 | 碎片 / 矿 +4 |
| `enc_inheritance_letter` 王陵遗书 | 亡灵墓园 | 临时吸血 / 粮 +4 |

`dungeon_catalog.gd::validate()` 会核对 8 个奇遇、至少 2 个选项、效果类型与目标 ID、以及副本中对奇遇/强化/奖励节点的引用。
