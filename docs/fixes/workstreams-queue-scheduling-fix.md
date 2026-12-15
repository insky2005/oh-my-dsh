# 事项面板：多队列并行 / 阶段收尾误暂停 / 状态不刷新 / 阶段确认后误判完成 / 任务完成不回会话

> 日期：2026-12-10 · 状态：已修复（开发线 1.20.0） · 现象版本：v1.19.x（事项面板）
> 关联：`docs/research/ai-native-workflow-architecture.md` §3.4（并行三条件）、`docs/design/panels/workstream-panel-design.md`

## 现象（用户实测）

1. 多个**无依赖**事项下的任务队列不能同步执行；
2. 队列 A 的任务 2 运行中启动队列 B，任务 2 结束后去跑 B；**B 全部跑完也不回队列 A 的剩余任务**；
3. 队列里的任务都完成了，状态不刷新；中间某条任务完成，刷新也不及时；
4. 某阶段完成后要手动确认（人工门）；确认后整个事项变成「完成」——因为下一阶段还没有任务，
   于是要重新点「拆分任务」；
5. 任务完成后不反馈到会话，全部任务完成也不反馈。

## 根因

### 2. 阶段级收尾暂停了「别人的队列」（最严重，日志已实证）

`WorkstreamsRunner.endStageRunIfNeeded()` 原来暂停 `board.activeQueue()`——那是**全局最后
指向的 active 队列**，不是这次阶段启动的队列。B 的规划阶段跑完后 B 已变 `.done`，
`activeQueue()` 回落到「第一条 active 队列」= A，于是**把 A 暂停**；`nextStartable` 只认
`.active` 队列，且没有任何自动恢复 → A 的剩余任务永远停住。

2026-12-09 的 `app.log` 原文（用户可以复现的那次）：

```
14:52:29 workstreams: starting WS-000002 queue wq-10e2c918 (stage planning)
14:58:09 workstreams: stage planning of WS-000002 finished (3 task(s))
14:58:09 planning stage run finished; queue wq-92da2959 paused   ← 被暂停的是 WS-000001 的队列
15:01:05 workstreams: starting WS-000001 queue wq-92da2959        ← 3 分钟后人工重启
```

同一个「全局量」问题还有：`stageFilter` 是 runner 级全局，阶段级启动会连带压住**别的队列**
其它阶段的任务；`activeQueueID` 最后启动者覆盖，只是调度偏好，却被当成唯一焦点。

### 1. 单相位机 + 单 active 队列 = 没有跨队列调度

`nextStartable()` 在任意任务 running 时直接返回 nil，runner 只有一个 `Phase`。架构文档
`ai-native-workflow-architecture.md` §3.4 的「并行条件 B：runner 能同时推进 N 个队列」本来就
标为缺失。这是架构缺口，不是配置。

### 3. 刷新检测只在 tick 内部比前后

`WorkstreamsPanel.stepRunner()` 原来写 `before = signature(); step(); if changed { reload }`。
所有状态迁移都发生在 `env.perform` 的**主线程异步回调**里（`applyStart / applyFinish`），
落在两次 tick 之间；下一拍拿到的 `before` 已是新状态 → 永远判「没变」→ 不重绘。
任务面板（`IssueRunnerPanel`）用的是**持久签名**（每拍和上次渲染比），事项面板抄漏了这层。
另外签名只含 `id/state/sessionId`，漏了 `error / report / startedAt / finishedAt`。

### 4. 事项状态由「最强阶段」汇总，部分确认被算成完成

`WSRunState.workstream` 取各阶段 `severity` 最大值，`done`(1) 压过 `notStarted`(0)。
确认规划后卡片在「设计」、设计还没有任务：其它三阶段都是 `.notStarted`，最大值是
`.done` → 事项读成**完成**，卡片默认折叠，人自然找不到「拆分任务」。
注释本身写的是「确认过的阶段不应让事项完成」，与实现相反。

### 5. 汇总只覆盖「阶段批量」，且没有主场会话就不发

原实现在**一个阶段全部结束**时才汇总一次；单条任务完成没有反馈。而且「主场会话」只认
`local.json` 的 `workstreamSessions`，从面板启动的事项没有绑定 → 日志里
`summary for WS-000001 not sent — no home session`，什么都不会发。

## 修复

| # | 修改 | 位置 |
|---|---|---|
| 1 | 队列内串行、**跨队列并行**：`startableTaskIDs` 每条 active 队列各给一条候选；runner 用 `actives/starting/finishing` 多任务相位机同时推进多条队列 | `WorkstreamsQueues.swift`、`WorkstreamsRunner.swift` |
| 2 | 阶段级启动记住 `stageRunQueueID`，收尾只暂停**那条队列**；阶段过滤只作用于该队列，别的队列照常跑；阶段任务还在跑时不做收尾 | `WorkstreamsRunner.swift` |
| 3 | 持久 `lastBoardSignature`（每拍与上次渲染比），签名补 `error / report / startedAt / finishedAt`；`render()` 写入签名 | `WorkstreamsPanel.swift` |
| 4 | 汇总规则改为：**四阶段全 done 或验收已确认**才算完成；部分确认 = 进行中 | `WorkstreamsRunState.swift` |
| 5 | 汇总粒度改为**每条任务完成即回报**；该事项全部任务结束再发一条「事项完成」（去重、重跑会再发）；主页会话优先绑定、否则回落到人正在看的会话；面板「启动事项」时把当前会话记成主场会话 | `WorkstreamsSummary.swift`、`WorkstreamsRunner.swift`、`WorkstreamsPanel.swift`、`main.swift` |
| 6 | 事项主卡常显**「下一步：…」具体引导**：首个未处理阶段 + 运行态 → 拆分 / 确认 / 处理失败任务 / 启动事项 / 交付；阶段确认与启动后状态栏回显同一句 | `WorkstreamsUI.swift`、`WorkstreamsPanel.swift`、`main.swift`（L10n） |
| 7 | 「拆分任务」不再莫名新建会话：① `WSStore.save` 合并磁盘上的 `workstreamSessions`（需求池 / 拆分 / 启动的盘外绑定不被 runner 整份落盘冲掉）；② 目标会话顺序改为「绑定 → 当前会话（同工作区）→ 新建」 | `WorkstreamsQueues.swift`、`main.swift` |
| 8 | 设计 / 验收提示词补上「回写卡片证据段」（`/api/workstreams/plan` + `## 设计` / `## 验收`，设计段引用真实 `docs/design/**` 路径与已确认 Q；拆分提示词同步提醒），修复「任务全 done 但仍阻塞」的落地缺口 | `WorkstreamsPrompts.swift` |

「阶段完成 → 人工确认」**仍然是人工门**（R10），没有改：确认后事项读成「进行中」、目标阶段
是「未开始」，卡片仍然展开，「拆分任务」指向首个未处理阶段。绑定主场会话后，确认还会把下一
阶段交接提示词发回会话。

## 验证

- `tests/workstreams-panel/run.sh`：model 110 / API 299 / UI **207** / runner **208** /
  prompt **192** / delivery 148 / stage-gate 88，全绿。
- 新增 UI 用例：`next step guidance: the card names the exact stage + action`（拆分 / 运行中 /
  待确认 / 阻塞 / 已完成 五档都有具体下一步）。
- 新增 storage 用例：`an out-of-band binding survives the runner's local.json save`。
- 新增 runner 用例：`concurrent queues: independent workstreams run at the same time`、
  `stage-level end pauses only its own queue; other queues keep running`、
  `home summary: every finished task reports, all done reports once`。
- 新增 UI 用例：部分确认（只确认规划）仍是 `.inProgress`，不会读成完成。
- `swiftc -typecheck` 全量源码通过（含 `main.swift` 的新闭包）。
- 手工核对：`app.log` 中 2026-12-09 的「暂停错队列」路径按新逻辑只会暂停 `wq-10e2c918`。
