# 任务4（DSH4）· 2.1 返工交付说明

日期：2026-12-07。基线：`integration/playtest-2.1` HEAD `24327f59`（任务文档 `79f7c65` / `dbb8f73`）。
引擎：Godot **4.6.3.stable.official.7d41c59c4**（本机已装，windows_* 导出模板已装）。
分支：`dsh/task4-windows-v21`（**无 git，未真实创建**；用内容清单 + ZIP 交付）。

## 0. 本轮先修的三个包装问题（任务书 §四D）

| 问题 | 修法 | 实测结果 |
|---|---|---|
| 标题写「2.0.1」 | `project.godot`：`config/name="桌面王国 2.1 预览"`、`config/version="2.1-preview"`；`main.gd` 标题固定为「桌面王国 · 2.1 预览」 | 探针读到标题 `桌面王国 · 2.1 预览` |
| 说明没写清基线 | `build_release.py` 的启动说明首行加：「本包基于 2.0.1 代码 + 2.1 组件构建；2.1 玩法待合入」 | 包内 `启动说明.txt` 首段即此句 |
| 旧 window-config 把窗口推到屏外 | `main.gd` 在 `_apply_window_config()` 后加 `call_deferred("_clamp_window")`（原有 clamp 保留） | 写入 `position=[6000,6000]` 后启动，实际窗口被夹到 **(761,338) 782×534**，在屏内 |

包：`releases/playtest-2.1/KingdomDesktop-2.1-preview-Windows-x64.zip`
SHA-256 `8e2b8bd556ae70f5c7a87b300a64e60de5abf845d518a7ae547adc1eac04df76`
（旧 `KingdomDesktop-2.1-Windows-x64.zip` 已删除，避免混用 2.0.1 与 2.1 包名。）

## 1. 实机取证（新做的，全部有日志/截图）

### T4-01 首次界面时间（两层口径分开）

| 口径 | 数值 | 方法 |
|---|---|---|
| 进程启动 → 第一个**可见窗口** | **0.961 s**（冷启动 0.766 s、10 次热启动中位 0.558 s，见 task4-21/evidence/launch-timing.log） | `launch_timing.py` + `EnumWindows` |
| 窗口出现 → 第一帧**画出界面** | **+0.074 s**（非背景像素占比 83.3%） | `window_probe.py --first-paint` + `PrintWindow` 抓图 |
| 合计（启动 → 画面可见） | **≈1.04 s** | 上两项相加 |

仍不是「可操作」：本会话无法注入输入，不能证明"点得动"。截图：`evidence/first-frame-21.png`。

### T4-20 桌面性能（45 s × 两种状态）

| 状态 | CPU 中位 | CPU 峰值 | 工作集 | 私有字节 | 样本 |
|---|---|---|---|---|---|
| 前台可见未交互 | **6.25%** | 16.14% | 204.9–205.9 MB | ~280 MB | 15 |
| 最小化（替代失焦口径） | **3.65%** | 5.21% | 205.2–206.2 MB | ~280 MB | 15 |

说明：**最小化 ≠ 真实失焦**（无法把焦点切到别的应用），事件暂停态也没采；详见未测项。原始数据 `evidence/perf-45s-foreground.json`、`perf-45s-minimized.json`。

### T4-21 Windows 矩阵（能做的一部分）

| 项 | 结果 |
|---|---|
| 系统 DPI | 本机 **120（125%）**，导出包按此渲染 |
| 720 宽 | 请求 720×620 → 实际 **720×620**，客户区 705×582，非背景像素 93.7%（`evidence/probe-720x620.png`） |
| 960 宽 | 请求 960×620 → 实际 **960×620**，客户区 945×582，非背景像素 93.6%（`evidence/probe-960x620.png`） |
| 100% / 双屏 | **未测**：本会话只有一块屏，改不了系统缩放 |
| 真鼠标走关键动作 | **未做**：低完整性会话 `SendInput` 被 UIPI 拒绝（见未测项） |

### T4-22 连续运行（15 分钟已完成；2 小时未完成）

`long_run.py` 实跑 **15 分钟 / 8 个样本**：进程全程存活、窗口最小化、`wall_clock_jump_seconds` 全为 0，
CPU 2.58–3.45%，工作集 205.6 MB 基本不涨（峰值 206.3 MB），无崩溃。原始数据 `evidence/long-run-15min.json`。
**两小时未完成**：这一轮只跑到 15 分钟；且这是"进程连续运行"，不是"真人挂机 2 小时"，睡眠/唤醒与真实失焦无法主动触发。

### T4-06 可诊断包

`docs/交付/任务4-21/diagnostics/` 下有两份基线清单（路径 + 逐文件 SHA-256）：

- `baseline-dsh1.json`：`dsh1-street-v05` `0d516b70`，63 个文件；
- `baseline-integration-head.json`：`integration/playtest-2.1` `24327f59`，171 个文件。

**DSH2/DSH3 的分支在 GitHub 上不存在**（`dsh/task2-clock-v05`、`dsh/task3-balance-v05` 均 404），所以没有它们的基线清单——不是我没做，是拿不到。
独立存档运行方法：把 `APPDATA` 指到一个空目录即可（`launch_timing.py --appdata` 就是这个做法），不会碰到玩家存档。

## 2. 组件（依赖未到，按 fixture 交）

| 包 | 组件 | 测试 | 真实接入条件 |
|---|---|---|---|
| T4-13 继承交接 | `platform/inheritance/legacy_service.gd`：10% 向下取整、封顶 30/20/8、研究点≤2、幂等收据、两段提交（写收据→新局确认） | `test_inheritance.gd` 26 checks | T2-16/17 的世代接口与世代档；本组件只算数与管收据 |
| T4-14 世代书架 | 同上 `shelf()`：祖代/当前/已领取/可继续分组；查看祖代不触发领取 | 同上 | T2 的世代档读取；UI 由 DSH1 装配 |
| T4-09 事件运行时 | `platform/events/event_runner.gd`：条件/冷却/确定性抽取/期限/default_choice/读档不重抽 | `test_event_runner.gd` 22 checks | T2-12 的月界与事实写入；本组件只出计划 |
| T4-12 输入桥接线 | `platform/typing/typing_session_adapter.gd`：默认关、显式开、暂停/满田/读档丢弃积压、崩溃不自动重启、只提交一次 | `test_typing_adapter.gd` 21 checks | T2 SessionController 的真实 `command()`；本组件已按该签名调用 |

原则：组件不会假装"已接真实事实"；fixture 输入在测试里命名清楚（`fx…` / `run-x`）。

## 3. 测试总览（本机真跑）

```
python apps/desktop/tests/task4/run_task4_checks.py --godot <godot.exe>
  20 条全 PASS：任务4 11 条 + 回归 9 条
  合计 760 checks / 0 failures
```

任务4 新增：inheritance 26、event-runner 22、typing-adapter 21；原有 8 条仍全绿（48/120/16/35/22/20/96/56）。
数据侧：`validate_narrative.py` OK=43、`validate_events.py` OK=33、交付工具 13 tests OK。

## 4. 24 包状态（按"实现+验证"计）

**完成 4 包 = 24 点**：T4-02 启动行为、T4-04 设置持久化、T4-05 可重复构建、T4-15 故障恢复入口。

**部分 15 包**（本轮都有进展，逐条见 delivery.json）：
T4-01（首帧 1.04s，仍非"可操作"）、T4-03、T4-06（基线清单，缺 DSH2/3）、T4-07、T4-08、T4-09（运行时组件）、T4-10、T4-11、T4-12（适配器）、T4-13（组件）、T4-14（组件）、T4-16、T4-17、T4-20（两状态）、T4-21（窗口尺寸/DPI，缺鼠标）。

**部分/进行中 3 包**：T4-22（2 小时运行已启动）、T4-23（备份/损坏/取消已测，导出 ZIP+迁移组合未跑）、T4-24（包/哈希/说明/反馈表已更新，缺真人）。

**阻塞 2 包**：T4-19（需两名真人）。T4-13/14 从"阻塞"降为"部分"（组件已交，等 T2 接口）。

## 5. 与任务书的偏差

1. **无 git**：不能 `git switch -c`、不能逐包提交、不能给 `source_commit`/bundle；用 `content-manifest.json` + ZIP。
2. **DSH2/DSH3 未上线**：2.1 的世代/威胁/人才事实没有来源，只能 fixture；两条路线玩法无法在包内验证。
3. **不能注入输入**：真鼠标动作、真实失焦、睡眠唤醒都做不了；性能只覆盖"前台可见"和"最小化"。
4. **只有一块屏、系统 125%**：100% 与双屏未测。

## 6. 给 DSH1 的接线

启动服务、设置存储、备份恢复、年代记/史书、向导模型、事件运行器、输入适配器、桌面策略、反馈策略都只提供"函数 + 数据"，不设窗口、不画界面；接线点见 README 上一版 §5 与各文件头注释。
