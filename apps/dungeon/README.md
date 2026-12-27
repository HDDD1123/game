# 桌面王国 · 地下城独立测试版（Dungeon Prototype D0.9）

DSH6 公共工程：数据契约、奖励、远征结算、存档、最小可运行 UI、测试。
独立工程（Godot 4.6.3 标准版 / GDScript）——与 `apps/desktop`（2.1）互不引用。

## 快速开始
```powershell
$godot = "..\..\godot-tools\godot\Godot_v4.6.3-stable_win64_console.exe"   # 按实际路径
$env:APPDATA = "<workspace>\gd_appdata_ws"   # 仅本机自动化测试：隔离 user:// 到工作区
& $godot --headless --path apps/dungeon --script res://tests/test_contracts.gd
pwsh -File apps/dungeon/tools/run_tests.ps1   # 跑全部测试并汇总
& $godot --path apps/dungeon                  # 打开最小 UI（正常开局）
```

## 目录
- `core/contracts/contracts.gd` — 公共契约 v1（字段校验、枚举）
- `core/integration/` — `expedition_service.gd`（远征流程）、`presets.gd`（正常开局/预设）、`sim_battle.gd`（临时模拟战斗）、`progression.gd`（碎片/饰品）、`data_loader.gd`
- `core/rewards/` — `reward_generator.gd`、`settlement.gd`
- `core/persistence/save_store.gd`
- `data/items`、`data/rewards`、`data/fixtures`（临时样例/预设，provisional）
- `ui/` 最小占位界面（DSH5 正式 UI 交付后替换）
- `docs/01..06` 接口/字段/约定/流程/归属/运行说明
- `tests/` 无界面测试；`tools/run_tests.ps1` 测试入口

## 当前状态（2026-12-27 第一天）
- 已可独立运行：正常开局 → 手动/自动远征 → 逐关（临时模拟战斗）→ 通关/撤退/战败 → 结算；存档/读档/损坏保护。
- 其他五名成员的正式模块尚未交接；`provisional_*` 与 `sim_battle.gd` 是明确标记的临时占位。
- 未做：真人鼠标整局、2 小时稳定性、Windows 导出净目录验证（待做）；肉鸽强化/自动探索联合部分只做了数据结构与持久化接口。
