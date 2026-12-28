# data/paradoxes（DSH3 正式数据与交接提案）

- `paradoxes.json`：8 条悖论的敌方规则、友方纯强化规则、上限与显示资料。
- `attachment_rules.json`：附着数量与兼容白名单；名单外组合拒绝。
- `fragment_drops.json`：129 条稳定复合敌人 ID→碎片列表映射（交给 DSH6）。
- `item_proposals.json`：8 碎片 + 8 饰品 + 8 配方正式提案。**位于 DSH3 归属目录，不直接改 DSH6 的 data/items**；按 DSH1 b042046 接口包统一：Theseus 保持现有、Zeno 增加 `damage_cap_min=8`、Schrodinger 用 `schrodinger_boon`、Observer 用 `observer_reduction + observer_reduction_max=.4`，后四组为扩展。DSH6 尚未同步公共 items，旧名兼容读取见桥/纯函数。
