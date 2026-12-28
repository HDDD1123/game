# core/enemies（DSH3 已交付第一阶段 + DSH1 b042046 接口对齐）

- `enemy_catalog.gd`：加载 `data/enemies/`；校验、属性成长、敌人→BattleRequest 条目、黑暗悖论复合 ID、确定性怪物池阵容。
- `paradox_catalog.gd`：加载 `data/paradoxes/`；校验 ParadoxData、友方碎片/饰品提案、附着与兼容白名单。
- `paradox_engine.gd`：8 条悖论的纯确定性规则函数与 DSH6 ModifierData→友方强化映射；无 UI/时钟/全局随机。
- `enemy_runtime.gd`：**独立参考运行时（REFERENCE_ONLY）**，真实执行 DSH3 技能/阶段/悖论，用于第一阶段无界面验收；不是 DSH1 正式自走棋内核。
- `dsh1_adapter.gd`：把 DSH3 丰富敌人定义转换成真实 DSH1 b042046 可执行的 `stats/skills/effects/modifiers`；`to_dsh1_unit`、`convert_request`、`native_modifiers_for`。
- `dsh1_bridge.gd`：用真实 `core/combat/combat_engine.gd` 创建战斗并只经公开 `engine.hooks.register` 挂接八条悖论；不修改 DSH1 文件。桥的时间节拍/事件粒度近似与 DSH1 原生未支持项见文档。

接口与接入要求见 `docs/dsh3/`，测试入口 `tests/run_dsh3_tests.ps1`。
