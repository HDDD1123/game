# data/enemies（DSH3 正式数据）

- `enemies.json`：12 种普通怪物 + 2 种仅召唤用单位（不进入普通池）。
- `bosses.json`：3 个机制不同的首领及阶段。
- `growth.json`：按深度/普通/精英/首领的数值成长与封顶。
- `pools.json`：三个副本的普通怪池，用于确定性加权阵容生成。

数值全部是可调测试值。中文只用于显示，判断只用稳定 ID。归属 DSH3；DSH1/DSH4 通过 `core/enemies/enemy_catalog.gd` 读取。
