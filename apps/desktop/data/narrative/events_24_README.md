# 试玩版 2.1 · 24 条随机事件数据

本目录新增两份内容：`events_24.json`（24 条事件数据）与
`../../tests/task4/validate_events.py`（纯标准库静态校验器）。
数据只描述“事件是什么、可选什么、选后改什么、会写哪类史书事实”，
不包含运行时逻辑，也不读写存档。

- 6 组：贸易、边境、民生、人才、灾害、传承，各 4 条；
- 24 个唯一事件 ID、49 个选择结果（总表要求至少 48 个）；
- 每个事件都有条件、权重、冷却、期限、超时默认选择、史书事实声明；
- 正文 63–75 个汉字，标题最长 6 个汉字。

## 文件结构

顶层：

```json
{"schema_version": 1, "document": "events_24", "groups": {...}, "events": [...]}
```

事件字段：

| 字段 | 约定 |
|---|---|
| `id` | `ev2_<group>_<name>`，六组前缀与 `group` 一致，全局唯一 |
| `group` | `trade` / `border` / `livelihood` / `talent` / `disaster` / `legacy` |
| `title` | 原创标题，≤14 个汉字 |
| `text` | 原创叙述，60–140 个汉字，写清发生了什么与两难，不写“你将获得” |
| `conditions` | 触发条件列表；支持 `counter`、`fact`、`fact_absent` 三种最小声明 |
| `weight` | 抽取权重，1–10 |
| `cooldown_months` | 冷却月数，≥0 |
| `deadline_months` | 决策期限，≥1 |
| `default_choice` | 超时后自动执行的 choice id，必须存在于本事件 |
| `choices` | 至少 2 个选择 |
| `tags` | 字符串标签，可为空 |
| `source` | `original` / `inspired:unciv` / `inspired:wesnoth` |
| `notes` | 可选；仅非原创条目说明“只借鉴机制” |

选择字段：

| 字段 | 约定 |
|---|---|
| `id` | 事件内唯一、稳定的 snake_case ID |
| `label` | ≤10 个汉字 |
| `preview` | 一句玩家能读懂的“代价 → 收益”，数字写成 `粮 -2`、`木 +4` |
| `costs` | 付出的资源，键只能是 `food/wood/stone/ore/population/morale/research_points`，正整数 |
| `effects` | 收益，与 costs 分离；资源键写正整数，非资源键写稳定 ID（如 `route_unlock: "amber_road"`） |
| `facts` | 选择后写入史书的事实类型，必须存在于 `facts_schema.json` |
| `feedback` | 选择后的中文反馈；出现的数字必须与 effects/costs 一致 |

数值方向约定：**所有惩罚写进 `costs`，所有收益写进 `effects`**。
例如“士气 -1、粮 +3”实现为 `costs: {"morale": 1}`、`effects: {"food": 3}`。
`preview`/`feedback` 用中文资源名加符号写数字，校验器据此逐项对账。
不带数字的文案合法；写了数字却找不到对应整数项即失败。

`default_choice` 统一选该事件的低成本或维持现状选项，作为玩家超时未处理时的
默认后果，例如“抽税放行”“转卖打捞权”“准他归乡”；它仍是正常 choice，
不是额外奖励，也不会绕过 costs/effects。

## 分组与来源统计

| 分组 | 事件数 | 非 original 数 | 主题 |
|---|---:|---:|---|
| trade 贸易 | 4 | 1 | 商路、集市、过境货物 |
| border 边境 | 4 | 2 | 前哨、废墟、矿道清剿 |
| livelihood 民生 | 4 | 2 | 村社、口粮、日常人情 |
| talent 人才 | 4 | 1 | 招揽、留任、技艺传承 |
| disaster 灾害 | 4 | 1 | 疫病、塌方、火险 |
| legacy 传承 | 4 | 2 | 旧账、手书、下一代教育 |

来源合计：`original` 15 条、`inspired:unciv` 7 条、`inspired:wesnoth` 2 条。
六组都至少有一条非 original，满足来源表统计要求。

参考出处（仅用于说明机制来源）：

- Unciv 遗迹：<https://github.com/yairm210/Unciv/blob/master/android/assets/jsons/Civ%20V%20-%20Vanilla/Ruins.json>
- Wesnoth 东征支路：<https://github.com/wesnoth/wesnoth/blob/1.18/data/campaigns/Eastern_Invasion/scenarios/02_The_Escape_Tunnel.cfg>

**原创声明**：只借鉴“遗迹补给 / 幸存者加入 / 训练提升 / 营地情报 /
支路额外战利品伴随风险”这些机制骨架。24 条事件的标题、正文、选项标签、
反馈、ID 与全部数值均为本项目重新撰写，没有复制参考作品的文字、专有名词
或整套数值；参考作品名称只出现在本 README 的来源说明里，不进入游戏文案。

## 来源表

| 事件 ID | 标题 | 分组 | source | 借鉴的机制 | 本项目原创内容 |
|---|---|---|---|---|---|
| `ev2_trade_salt_caravan` | 盐车困雨 | trade | `original` | 无 | 盐商困雨、换木修车与抽税放行 |
| `ev2_trade_amber_broker` | 琥珀掮客 | trade | `original` | 无 | 掮客卖路、验货与买图 |
| `ev2_trade_flood_cache` | 沉船余粮 | trade | `inspired:unciv` | 遗迹补给 | 春汛沉船、封蜡粮袋、搭架打捞与转卖打捞权 |
| `ev2_trade_scale_dispute` | 集市争秤 | trade | `original` | 无 | 粮商油贩争秤、立公秤与罚没短秤 |
| `ev2_border_watchfire` | 烽火误报 | border | `original` | 无 | 野火误举烽火、立信号规约与罚守夜人 |
| `ev2_border_camp_intel` | 营地暗号 | border | `inspired:unciv` | 营地情报 | 灶灰未冷的旧营、刻符木桩与塌方窄道 |
| `ev2_border_side_lode` | 支路矿囊 | border | `inspired:wesnoth` | 支路探索、额外战利品与风险 | 窄支路矿囊、朽撑木、快取/加固/封路三选一 |
| `ev2_border_rotate_guard` | 换防夜话 | border | `original` | 无 | 三月未换防、家书与轮换/留驻 |
| `ev2_livelihood_refugee_kin` | 村口投亲 | livelihood | `inspired:unciv` | 幸存者加入聚落 | 投亲流民、祠堂议事、入籍口粮与劝往他乡 |
| `ev2_livelihood_well_collapse` | 老井塌壁 | livelihood | `original` | 无 | 井壁塌方、砌石修井与另掘浅井 |
| `ev2_livelihood_harvest_feast` | 秋社分肉 | livelihood | `original` | 无 | 秋收社宴、杀猪动粮与省粮取消 |
| `ev2_livelihood_orphan_apprentice` | 孤童投匠 | livelihood | `inspired:unciv` | 幸存者获得一技之长 | 背破风箱的孤童、收作学徒与送交善堂 |
| `ev2_talent_drillmaster` | 老教头演武 | talent | `inspired:unciv` | 训练提升战力 | 退役教头、结阵操练与一宿阵图 |
| `ev2_talent_scribe_flight` | 抄书人夜逃 | talent | `original` | 无 | 半卷历表被带走、渡口追稿与重抄 |
| `ev2_talent_herbalist` | 采药人自荐 | talent | `original` | 无 | 半篓草药、咳症、留作医手与买药不留人 |
| `ev2_talent_scout_marriage` | 斥候的婚约 | talent | `original` | 无 | 老斥候辞呈、安家粮留任与准他归乡 |
| `ev2_disaster_granary_rats` | 仓鼠成灾 | disaster | `original` | 无 | 鼠洞啮袋、养猫护仓与翻仓熏洞 |
| `ev2_disaster_slope_slide` | 雨后塌坡 | disaster | `original` | 无 | 北坡碎石压渠、清渠抢险与改道绕坡 |
| `ev2_disaster_smoke_shortcut` | 焦林近路 | disaster | `inspired:wesnoth` | 支路近道换收益并承担风险 | 火后焦林、运粮队近路与绕谷道 |
| `ev2_disaster_well_fever` | 井畔热病 | disaster | `original` | 无 | 井边热病、搭棚隔离与照常上工 |
| `ev2_legacy_old_ledger` | 梁上旧账 | legacy | `inspired:unciv` | 旧名册/营地情报 | 梁上借粮旧账、依账追粮与当众焚账 |
| `ev2_legacy_founder_letter` | 墙缝手书 | legacy | `original` | 无 | 先王减税手书、刻碑立誓与收进书阁 |
| `ev2_legacy_heir_tutor` | 继承人的师傅 | legacy | `inspired:unciv` | 训练培养后代 | 侧院名师、看账看人与老臣亲授 |
| `ev2_legacy_scroll_vault` | 地窖藏简 | legacy | `original` | 无 | 暗室竹简受潮、搬简晒书与原样封存 |

## 静态校验

在仓库根目录运行（使用运行环境提供的 Python 3，仅标准库）：

```
python apps/desktop/tests/task4/validate_events.py --root .
```

退出码 0 表示全部通过；1 表示存在 `FAIL:` 行或文件不可读。校验内容：

1. JSON 可解析、`schema_version=1`、`document=events_24`；
2. 24 条事件、ID 唯一且与 group 前缀一致、六组各 4 条；
3. 每个事件 ≥2 个 choice、`default_choice` 存在、`deadline_months≥1`、`weight` 1–10、`cooldown_months≥0`；
4. **文字承诺 = 真实效果**：从 `preview`/`feedback` 抽取 `+N`/`-N` 与 `N 粮/木/矿/人口` 类数字，
   要求带资源名的正数命中同资源 `effects`、负数命中同资源 `costs`，裸符号数字命中对应一侧；
   写了数字但没有对应整数项即失败；
5. `costs` 的键只能是七种资源，数值为正整数；`effects` 的资源键同样受限，
   非资源键必须是稳定 ID（键与值都符合 snake_case），惩罚不得写进 `effects`；
6. `facts` 的每个类型都存在于 `facts_schema.json`；
7. 六组各 4 条，且每组至少 1 条 `source != original`；
8. 事件 JSON 的字符串与字段名不得出现盘符路径、UNC 路径、网络地址，以及模型
   提示词、密钥字段等运行时/本机痕迹。README（本文件）不参与该文本扫描，因此
   可以保留来源 URL。

校验器只做静态检查：它不判断数值平衡、不评估文案质量、不模拟抽取概率，
也不验证引擎是否会按 `conditions`、冷却与期限执行。

## 已知边界与未做

- **没有接引擎**：未接入事件运行器，未实现抽取、去重、冷却、期限倒计时与
  超时默认选择的真实结算；`default_choice` 目前只是数据声明。
- **没有验证真实结算**：`costs`/`effects` 是否被核心按资源类型正确应用、
  `population` 是否走人口守恒、`research_points` 是否进入研究账户，均未在
  Godot 内验证。
- `facts` 只声明**事实类型**，不带 `fact_id`、`game_month` 等负载；真实写入时
  需由运行时按 `facts_schema.json` 补齐字段，并与计数在同一事务内更新。
- `conditions` 是声明式最小条件（计数比较或事实至少 N 条），运行时的“满足
  才入池”逻辑尚未实现，也尚未与任务2的存档计数对接。
- 权重 3–8、冷却 3–12 月、期限 1–3 月只是可调起点，未做真人时长与概率实测。
- 未验证六组事件在两线流程中的分布是否均匀，也未做“同一局不重复刷同一条”的
  运行时长测。
