---
title: 常见任务手册
tags: [tasks, build, package, test, debug, release]
updated: 2026-12-16T11:52:18Z
sources: [platforms/macos/src/ProjectsPanel.swift, platforms/macos/src/ProjectsCore.swift, docs/design/panels/projects-panel-design.md, tests/projects-panel/, platforms/macos/src/SkillsPanel.swift, platforms/macos/src/SkillsCore.swift, platforms/macos/src/SkillSources.swift, docs/design/panels/skills-manager-design.md, tests/skills-panel/, platforms/macos/src/DshWebCookieJanitor.swift, platforms/macos/src/ShellConfig.swift, tests/shell-config/, tests/dsh-auth-cookies/, docs/process/dsh-version-impact.md, tests/review-panel/, core/lib/review-log.js, core/tests/review-log.test.js, platforms/macos/src/ReviewPanel.swift, docs/design/panels/review-panel-design.md, README.md, platforms/macos/build-app.sh, platforms/macos/swift-sources.sh, platforms/macos/make-pkg.sh, tests/terminal-emulator/run.sh, tests/wiki-panel/run.sh, tests/skills/run.sh, tests/file-panel/run.sh, tests/terminal-panel/run.sh, platforms/macos/src/OpenWithApps.swift, platforms/macos/src/FilePanelTreeMenu.swift, docs/feedback/ux-feedback.md, docs/fixes/terminal-header-fix.md, docs/fixes/terminal-input-fix.md, docs/process/git-workflow.md, docs/process/release-process.md, docs/design/channels/channel-commands.md, docs/design/channels/channel-status.md, docs/design/channels/channel-storage.md, docs/design/channels/channel-project-switch.md, docs/design/channels/channel-dingtalk-stream.md, scripts/version.sh, scripts/git-remote.sh, scripts/release-fix.sh, scripts/local-release.sh, scripts/release-checksums.sh, scripts/github-publish.sh, scripts/local-ci.sh, core/bin/ohmy-core.js, Jenkinsfile, .github/workflows/, core/tests/, platforms/macos/src/PanelSurface.swift, docs/design/shell/ui-color-scheme.md, CONTRIBUTING.md, platforms/macos/runtime-locks/, platforms/macos/src/SnapshotModel.swift, platforms/macos/src/SnapshotWindow.swift, core/lib/snapshot.js, core/lib/snapshot-io.js, tests/snapshot-panel/, tests/snapshot-rollback/, tests/injected-scripts/, docs/design/shell/session-snapshot-rollback-design.md, platforms/macos/src/TasksRunner.swift, platforms/macos/src/TasksUI.swift, platforms/macos/src/TaskInlineForms.swift, platforms/macos/src/TasksAPI.swift, tests/tasks-panel/, docs/design/panels/task-todo-skill-design.md, docs/design/panels/multi-repo-workspace-design.md, docs/design/panels/task-completion-verification-design.md, docs/fixes/ci-macos-runner-retirement-fix.md, docs/fixes/ci-cold-build-cef-parallelism-fix.md, docs/design/panels/tasks-queue-session-loop-design.md, docs/design/shell/home-isolation-design.md, docs/fixes/tasks-notify-legacy-replay-fix.md, docs/fixes/workstreams-queue-scheduling-fix.md]
manual: false
---

# 常见任务手册

## 构建 App

```bash
./platforms/macos/build-app.sh --prefetch   # 首次或换版本时先预下载 Node + 预装 dsh 到 .cache/（可离线复用）
./platforms/macos/build-app.sh              # 全量构建 → dist/oh-my-dsh.app（复用 .cache 则无需网络）
```

- 产物：`dist/oh-my-dsh.app`（arm64、ad-hoc 签名、含内置运行时 + `runtime/core` 共享核心）；常见失败：网络不可达 → 有缓存 tarball 会自动推导版本继续；`swiftc` 报错 → 检查新增文件是否登记进编译清单（第 3 步）；
- **依赖闭包可复现（runtime-locks + `npm ci`）**：内置 dsh 的依赖树由提交的 lockfile 钉死——`platforms/macos/runtime-locks/<spec>/package-lock.json`（当前 `@deepseek-ai/dsh@0.2.0-rc.2` → `runtime-locks/dsh-0.2.0-rc.2/`，611 个包、278 个 `@deepseek-ai/dsh-*` 全自洽；0.1.7-rc.2 611 包、0.1.5-rc.3 584 包、0.1.2-rc.1 583 包保留供快照回退）；有 lock 走 `npm ci`，没配 lock 的 spec 退回 `npm install` 并打警告（dsh 用 caret 范围声明 cordis 工具链，不钉死可能装到从没启动过的组合）；lock 随 App 分发到 `Contents/Resources/runtime-locks/`，快照换树时按它的指纹校验；**启动冒烟 `smoke_runtime`**：装完 runtime 立刻用内置 node 起一次 `dsh web --no-open --port <n>`，40s 内必须打出 `dsh web: http` 且进程仍存活，否则**构建直接失败**（「构建成功但用户装起来是死的」比构建失败更贵）；跨架构 stage（arm64 主机上编 x86_64）自动跳过，临时跳过用 `DSH_SKIP_RUNTIME_SMOKE=1`；runtime 缓存键 = `Node 版本|spec|arch|lock 指纹（package-lock.json sha256 前 12 位）`，按架构分目录（`.cache/runtime/<arch>`）；**改了 lock 一定重建**——`./platforms/macos/build-app.sh --prefetch` 可先把 runtime 备进 `.cache/` 离线复用；
- 重新构建会清掉旧包（`rm -rf "$BUILD_DIR" "$APP"`），`platforms/macos/make-pkg.sh` 依赖已构建的 `.app`。

## 构建开发版（与正式版并存测试）

```bash
DSH_DEV_BUILD=1 ./platforms/macos/build-app.sh     # Info.plist 写 DSHDevBuild=1
./scripts/local-ci.sh dev                          # 等价 full，但 build 用 DSH_DEV_BUILD=1
```

- 开发版运行时（`isDevBuild`）：独立 `DSH_HOME=~/.oh-my-dsh-dev`（工作数据在 `~/.oh-my-dsh-dev/oh-my-dsh/`），CEF profile 统一 `<DSH_HOME>/oh-my-dsh/browser`（不再有 `browser-dev`），天然与正式版隔离、**跳过单实例退出**——可与已安装正式版并存；未来需隔离端口 / channel runner 等资源时，在 `main.swift` 的 `isDevBuild` 覆盖处快速追加；单实例约束：正式版启动时若已有同 bundle id 实例在跑 → 聚焦它并立即退出（防双实例争抢 CEF profile 致 Chromium 异常退出「Chromium didn't shut down correctly.」）。

## 打包安装包（.pkg / .dmg）

```bash
./platforms/macos/make-pkg.sh   # 需先 ./platforms/macos/build-app.sh
# 产物：dist/oh-my-dsh-<version>-<arch>.pkg 与 .dmg（版本从 Info.plist 读取）；安装：open "dist/oh-my-dsh-<version>-<arch>.pkg"（装到 /Applications，preinstall 自动删旧版）
```

## 运行与验证

```bash
open "dist/oh-my-dsh.app"
```

- 文件面板工作区页签记忆（`tests/file-panel/run.sh` 覆盖逻辑，界面手测）：打开若干文件时文件面板头部**始终**显示「文件」而非路径（路径在标题悬停 tooltip 与页签 tooltip 里）、终端面板头部**始终**显示「终端」而非会话标题/已结束状态、知识库面板头部**始终**显示「知识库」而非当前页面名（同样在 tooltip / 内容区 / 树里）→ dsh web 切到 B 工作区会话（页签栏清空、树根变 B）→ 切回 A（页签按原顺序重开且选中项还原）；A 中改文件不保存后切换 → 二选一提示（保存并切换 / 不保存；**没有「取消切换」**——dsh web 已切过去，面板必须跟随，否则两边不一致）：选保存则磁盘已更新、选不保存则磁盘未变，两种都照样切到 B；若文件保存失败、或提示被 ESC 关掉，该页签**保留在页签栏**且面板仍切到 B（不得静默丢弃、不得卡住）；有未保存修改时点**页签 ✕ / ⌘W** 或**面板右上角 ✕** → 三选一（保存并关闭 / 不保存 / 取消；取消 = 不关；保存失败则中止关闭并报错）；点 ✕（无未保存）→ 页签清空，此后切走再切回**不**自动重开；`~/Library/Logs/oh-my-dsh/app.log` 有 `preview workspace switch` / `preview restore` 日志；**页面刷新自愈（docs/feedback/ux-feedback.md #6）**：⌘R（或 WebView 右键「重新载入」）都应重新走 launch token 认证——正常情况下页面正常重载；把自拉起的 dsh web 进程手动 kill 后刷新，应自动重拉并恢复，日志有 `page load request (reason): port=… ourServerAlive=…` 与 `page recovery (…) re-authenticating via the launch token`；若出现 401 纯文本页即说明自愈没生效（不再应出现）；`~/Library/Logs/oh-my-dsh/app.log` 里 `logAuthCookieState` 会打印当前 authority 的 `dsh-auth-*` cookie 状态；
- **文件 / 终端面板（docs/feedback/ux-feedback.md #1 #2 #3 #4 #5 #7 #8 #9）**：目录树右键三组菜单（新建/重命名/删除/在 Finder 中显示，项目根不可改名删除）、重命名后被改名目录下的页签要跟随、删除走废纸篓且页签关闭；头部「打开项目 ▾ / 打开文件 ▾」点击即弹菜单、⌥ 点击走记住的方式、「打开文件」在未选中文件时置灰；图片预览居中留边距、⌘+/⌘−/⌘0/⌘滚轮/双击/捏合都能缩放且拖动面板宽度不跳变；大文件（3000+ 行）在外部持续写入时不卡顿、颜色渐进恢复；目录树拖宽 → 关闭面板 → 重开宽度保持（日志 `preview tree width remembered/corrected`）；终端滚动方向与其他面板一致、双击选词三击选行后可继续按词/行扩选、拖选完直接 ⌘V；切换 workspace 时终端页签跟随（shell 不退出，切回恢复选中，本工作区无终端时自动开一个）；验证点：窗口标题 `oh-my-dsh (DeepSeek Harness)`；活动栏图标互斥切换（**项目（首位）**/文件/终端/浏览器/知识库/任务/通道/审查/技能，共**九个**）；**⌥⌘P** / ⌥⌘F / ⌥⌘T / ⌥⌘B / ⌥⌘W / ⌥⌘J / ⌥⌘H / ⌥⌘R / ⌥⌘S 九面板快捷键（⌥⌘P 由文件面板让出，后者已是 ⌥⌘F）；About 面板显示 dsh/Node 版本与 registry；文件面板编辑文本后 ⌘S 保存、页签标题出现 `*` 未保存标记（见 [file-panel](modules/file-panel.md)）。

## 跑单元测试

```bash
node --test --test-timeout=60000 core/tests/*.test.js   # 共享核心单测（27 个 .test.js、**299 例**；2026-12-16 实测 299 通过 / 0 跳过；不带引号由 bash 展开 glob，Node 20 兼容；--test-timeout 让泄漏定时器的用例 60s 失败而非挂死整套）
tests/terminal-emulator/run.sh      # 模拟器测试（core/tests/ansi.test.js 的薄封装）
tests/wiki-panel/run.sh             # Repo Wiki 模型层
tests/browser-panel/run.sh          # 浏览器面板模型层（REST 路由 / 日志缓冲）
tests/channel-panel/run.sh          # 通道项目视图数据模型（ChannelStoreReader）
tests/dsh-rpc/run.sh                # 壳层原生 dsh RPC（0.1.2 信封/斜杠端点、launch token 换 cookie、回退记忆）
tests/review-panel/run.sh           # 审查面板（模型 64 项 + 控制器日志新鲜度 12 项 = 76 项）
tests/skills-panel/run.sh           # 技能面板（模型层 + 控制器冒烟 + 真实绘制回归，150 项）
tests/file-panel/run.sh             # 文件面板：页签记忆模型 28 项 + open-with / tree-menu / image-zoom / editor-load-policy 模型 + 真实 NSWindow 面板场景
tests/terminal-panel/run.sh         # 终端面板：头部固定标题 + 工作区页签隔离模型 + 选中即复制开关（不建 PTY）
tests/l10n/run.sh                   # L10n 键名 lint（L10n.tr 字面量必须在 L10n.table 中且中英成对）
tests/shell-config/run.sh           # ShellConfig 旧 UserDefaults 一次性迁移（13 项）
tests/dsh-auth-cookies/run.sh       # dsh 认证 cookie 清理纯逻辑（22 项）
tests/skills/run.sh                # 内置 skill 安装器（SkillInstaller：缺失即装/更新/跳过/迁移/字节一致）
tests/projects-panel/run.sh         # 项目面板：模型 45 项（projects 根 / 命名规则 / 列举 / 注册匹配）+ 控制器 49 项（无头，假 dsh 传输）
tests/tasks-panel/run.sh            # 任务面板逻辑层五段：模型 393 + 运行器 856 + 视图模型 504 + 视图 370 + 本地 API 132 = 2255 项
tests/injected-scripts/run.sh       # 注入 dsh web 的 JS 片段守卫（JS 引擎可解析 + `window.__dsh*` 桥名对得上 + 不许出现会被 Swift 字符串吃掉的转义）
tests/snapshot-rollback/run.sh      # 快照 / 回退无头套件：CLI 端到端（真实临时 $DSH_HOME：bootstrap → 升级 dsh → 回退 → 重启）+ tests/snapshot-panel/run.sh 窗口数据模型（SnapshotModel 解码 list/status/plan-rollback 的 JSON）
```

- 均无窗口依赖，可在纯命令行环境运行；失败即非零退出（`set -euo pipefail`）；`scripts/local-ci.sh` 按 ci.yml 三阶段跑同一组（core → swift 测试 + `swiftc` 编译检查 → arm64 构建，不打包）；**共 18 套无头套件**（`tests/*/run.sh` 现有 18 个，CI 登记其中 17 个 + `core/tests/ansi.test.js`；未登记的那个 `tests/terminal-emulator/run.sh` 只是 `core/tests/ansi.test.js` 的薄封装）；`scripts/local-ci.sh` 的 `stage_swift` 与 `.github/workflows/ci.yml` 是两份**必须一致**的清单——新增测试目录要同时登记进这两处，漏一处 CI 就少跑一套； `tests/wiki-panel/run.sh` 会先 `mkdir -p .build/module-cache` 再编译（干净环境/CI 无 `.build/` 时必需，见 `c2d626b`）。

## 加一个新右栏面板（参照 v1.7.0 Wiki 面板）

1. 新建 `platforms/macos/src/<Panel>.swift`，实现 `PanelController`（复用 `HoverButton`/`DynamicFillView`/`CustomIconButton`）；
2. `platforms/macos/src/main.swift`：`RightPanel` 枚举加 case；`buildSplitView` 里创建 controller（`onRequestHide` + `serverPortProvider`）；活动栏加 `ActivityBarButton`；`activePanelView`/`setRightPanel` 分发；「视图」菜单加切换项（如 `⌥⌘X`）；`rightPanelKind` 持久化映射；
3. 新增 `.swift` 文件**无需登记**（`platforms/macos/swift-sources.sh` 单一事实来源，glob 自动收录；版本走 git tag + `scripts/version.sh`，勿手改）；
4. `L10n.table` 加中英文案键；README 特性说明；
5. 配套无头单测（仿 `tests/wiki-panel/`：`stubs.swift` + `run.sh`），并把 `tests/<panel>/run.sh` **同时**登记进 `scripts/local-ci.sh` 的 `stage_swift` 与 `.github/workflows/ci.yml`（两处清单必须一致）；
6. QA 钩子：`DSH_<PANEL>_TEST=1` 启动即开（判断串在 `buildSplitView` 末尾，**后判断者赢**右栏插槽）；`AppDelegate.panelNamed(_:)` 加面板名映射（`DSH_PANEL_TEST` 全量扫描用）；`--ui-debug` 下 `setRightPanel` 落 `panel-<label>-debug.png`；面板全量核对（dsh 升级后必跑）：`DSH_PANEL_TEST="files,terminal,wiki,tasks,browser,channel,review,skills,<panel>" DSH_UI_DEBUG=1 open dist/oh-my-dsh.app` ——扫描从启动后 8s 开始、每 5s 切一个，逐个确认被切到并落 `panel-<name>-debug.png`；`panelNamed(_:)` 实测认**九个**（`files`/`terminal`/`wiki`/`tasks`/`browser`/`channel`/`review`/`skills`/`projects`，也认中文名），未知名字记 `panel sweep: unknown panel`；README 里的示例串目前是八个、未含 `projects`。

## 改面板配色 / 新增面板底色

- **只改一处**：`platforms/macos/src/PanelSurface.swift`（`PanelSurface` 面板底色 + `PanelControl` 控件两档）；取值、层级与「谁用哪个令牌」的映射见 `docs/design/shell/ui-color-scheme.md`；改完跑 `tests/skills-panel/run.sh`（离屏渲染回归钉住 6 个令牌取值与实际像素，并钉住 `FittingHeaderLabel` 的截断：文字不越出自身 frame）；
- 取色规则：面板根视图 / header / toolbar / status bar / 内容容器 → `DynamicFillView()`（默认 `.panel`）；`NSTextView`/`NSScrollView`/`PDFView` → `PanelSurface.dynamic`；**`NSTableView`/`NSOutlineView` 必须显式 `backgroundColor = PanelSurface.dynamic`**（默认 `controlBackgroundColor` 会盖住面板底色）；卡片 / 按钮 / 页签 → `PanelControl.fill(dark:highlighted:)`（CALayer 背景用 `.cgColor` 并在 `viewDidChangeEffectiveAppearance` 重设）；
- 新增档位优先从 dsh 的 `--dsw-static-neutral-bluish-*` 灰阶里挑，不要新写 `calibratedWhite`；语义色（accent / 绿 / 橙 / 红 / 消息气泡 / 链接）不参与灰阶替换。

## 改文案 / 语言

- 在 `main.swift` `L10n.table` 增改 `(zh, en)` 条目；菜单标题等直接调 `L10n.tr(...)`；语言规则：`DSH_LANG` > `appLanguage` > 系统语言；切换会重建菜单并重载 web 页面。

## 升级内置 dsh（运行期）

- 手动：设置菜单 →「检查并升级 dsh…」(⌘U)；自动：设置菜单 →「自动升级 dsh」（默认开，24h 节流）；只作用于内置运行时（路径含 `/Contents/Resources/runtime/`），不碰系统 dsh；
- 注意：升级会改写 App 包内文件导致 ad-hoc 签名失效（本地运行不受影响）；重新 `./platforms/macos/build-app.sh` 还原干净包；**升级前强制快照（v1.16.2）**：`performApply` 里 `snapshotBeforeUpgrade(...)` 跑在 `DSHUpdater.apply()` **之前**（升级会迁移会话日志格式、dsh 自己不可逆）；失败不阻塞升级，但日志写「这次升级不可回退」并在会话快照窗口提示（`snapshot.unavailable`）；升级成功后只记录新组合（`adoptComboAfterUpgrade`），不再重复打一份；快照与回退（v1.16.2，见 [session-snapshot](modules/session-snapshot.md)）：设置菜单「会话快照…」→「回退到此快照并退出…」（**先停 dsh web** 再跑 `snapshot rollback --server-stopped`，成功即退出 App）；等价 CLI `node core/bin/ohmy-core.js snapshot launch|tree|list|status|create|plan-rollback|rollback|finish-rollback|delete`；落盘在 `$DSH_HOME/oh-my-dsh/shell/`（`dsh-state.json` / `snapshots/<id>/` / `snapshots/trees/<dsh 版本>` / `rollback-journal.json`）；回归 `tests/snapshot-rollback/run.sh` + `tests/snapshot-panel/run.sh` + `core/tests/snapshot.test.js`（14 例）/ `snapshot-io.test.js`（7 例）。

## 重新生成/更新仓库知识库（Repo Wiki）

- 打开「知识库」面板（活动栏书图标 / ⌥⌘W）→ 右上「+」→ 生成（初始）或更新（增量）；
- 生成由 dsh 代理执行（`session.create` + `session.prompt` mode: queue），会话在 dsh web 左侧可见、可取消；生成期间阅读区上方**叠加半透明浮层**（居中「Generating…」+ 每秒耗时的底部状态条），页面与左侧树全程可见（代理每写出一页树即实时出现）；「取消」走 `session.cancel`；失败/取消后自动恢复原内容；生成状态按仓库关联，切换仓库不影响别处进行中的生成；
- 开关：设置菜单 →「自动更新知识库」「写入 AGENTS.md 注册块」「知识库根目录」（仓库内 .dsh/wiki 或 DSH_HOME 私有）。

## 审计会话变更（审查面板，只读）

- 打开：活动栏「审查」图标 / **⌥⌘R**（QA 钩子 `DSH_REVIEW_TEST=1` 启动即开，`DSH_REVIEW_TEST_PATH=<dir>` 固定审计的工作区）；
- 树为 **会话 → 对话(turn) → 文件 → 变更内容**，每层可展开/收起；**按需审计**——会话列表只读日志头，某会话首次展开才跑 `review audit`；结果**按日志身份（size + mtime）缓存**，面板在屏上时每 5 s `stat` 一次，日志增长即自动重读（新建会话里刚改的文件会自己出现，无需重开面板或点刷新）；工具栏「全部展开 / 全部收起 / 只看可疑命令（默认开）」；
- 每条改动标出**来源**：`已应用`（工具结果的 hunk）/ `参数还原`（如 `run_code` 嵌套调用）/ `全文写入`、`新建`；`shell 命令（无前后内容记录）` 与 `失败的调用（未改动）` 各自单列、不计入变更统计； 等价 CLI（与面板同一 core 实现）：`node core/bin/ohmy-core.js review sessions [--workspace <dir>]` / `review audit <sessionId>` / `review audit-file <path.jsonl[.zstd]>`；
- **只读**：不写盘、不调写接口、不改 dsh；回滚/接受拒绝**不在范围**（只读数据里没有可回滚的完整信息），设计与覆盖矩阵见 docs/design/panels/review-panel-design.md。

## 管理技能（技能面板，`⌥⌘S`）

- 打开：活动栏「技能」图标 / 视图菜单 / **⌥⌘S**（QA 钩子 `DSH_SKILLS_TEST=1` 启动即开；`DSH_SKILLS_TEST_ROOT=<dir>` 换用户根到 fixture；`DSH_SKILLS_NO_NUDGE=1` 关闭改完后的 web 缓存失效）；
- **已安装**：扫 dsh 四个技能根（`<工作区>/.dsh/skills` 100 / `<工作区>/.agents/skills` 200 / `$DSH_HOME/skills` 400 / `~/.agents/skills` 500），rank 小者同名优先、其余标「被遮蔽」，逐行标级别；**内置只读**（无开关、无移除）、共享级可改开关不可移除、用户级/项目级可改可删；
- **调用开关**：`用户可调用` → 写 `user-invocable`、`模型可调用` → 写 `disable-model-invocation`（关闭即写 `true`）；**切回默认值会删掉该键**（字节还原），只动这两行、其余原样；只写规范键（旧驼峰键会让 dsh 忽略整个技能）；
- **可安装**：选 registry → 有清单来源（GitHub 仓库 / well-known）直接列清单，只有搜索接口的（skills.sh）默认显示热门（按 installs 降序前 30）；**整卡点击 = 详情（系统浏览器）**，鼠标移入才显示「安装」按钮；「从地址安装…」支持 `owner/repo`、`owner/repo@skill`、GitHub/GitLab、well-known、本地路径；「手动导入…」选目录或单个 SKILL.md；
- 落点默认 **用户级** `$DSH_HOME/skills/<name>/`，可选 **项目级**（会写用户仓库，确认框提示）；改完无需手动刷新 dsh web：面板经 `nudgeDSHWebCaches()` 派发 offline→online 触发客户端重连，清掉技能目录缓存（1.5s 节流）；
- 开关不生效排查：确认改的是**非内置**技能、`SKILL.md` 里只有规范键；记录与安装来源见 `$DSH_HOME/oh-my-dsh/shell/skills.json`；dsh 侧契约（根 / 优先级 / 键名）见 `docs/process/dsh-version-impact.md` D2/D2b/D2c/D2d 与 `docs/design/panels/skills-manager-design.md`；

## 管理项目 / 工作区（项目面板，`⌥⌘P`）

- 打开：活动栏**首位**「项目」图标 / 视图菜单**首项** / **⌥⌘P**（QA 钩子 `DSH_PROJECTS_TEST=1` 启动即开；`DSH_PROJECTS_TEST_ROOT=<dir>` 把 projects 根指到 fixture——**仅 QA**，不写 `oh-my-dsh/shell/config.json`）；
- **根目录**：默认 `$DSH_HOME/oh-my-dsh/projects`（开发版 `~/.oh-my-dsh-dev/…`）；面板头部「更改…」与设置窗口「项目」区块改的是**同一个键** `oh-my-dsh/shell/config.json` 的 `projectsRoot`（`~` 会展开，非绝对路径拒绝保存；「恢复默认」= 删键）；**打开面板不写盘**，只有「新建工作区」才 `mkdir -p`（连带建根）；
- **新建工作区**：点「+」只输入目录名（如 `abc`）→ 建 `<root>/abc` → **创建即选中**（卡片立刻高亮，若在视野外自动滚进来；日志 `projects: selected the new workspace …`）→ 幂等注册成 dsh 工作区（`workspace/create`）→ 注册成功后 **dsh web 也切到该工作区**（点它侧栏行的 `+`，由 dsh 复用/新建会话并打开；日志 `projects: workspace registered — opening it in dsh web …`；**不需要刷新/重连**，新工作区的行约 0.17s 就由 dsh 的工作区流推到侧栏——2026-09-24 实测）。注册失败（dsh 未起 / 旧版本 / 注册表读不懂）**只标「未注册」、目录保留**，下次「新会话 / 在 dsh 中打开」会自动再注册；同名目录不是错误（提示「该工作区已存在」并继续注册），名字含 `/`·`:`、以 `.` 开头、空、超 64 字符都会在创建前被拦下；
- **卡片三行**：名称 + 徽标（`已注册 · N 个会话` / `未注册`）、绝对路径（tooltip = 全路径）、操作行；
- **操作行**：**文件 / 终端 / 知识库 / 任务 / 通道 / 审查** 六个快捷入口（点一下即把「当前工作区」切到它并打开对应面板——文件树根、终端 cwd、wiki 根、任务/通道/审查的工作区一起跟随）+「**新会话**」（点 dsh web 侧栏该工作区行的 `+`：dsh 复用该工作区已有的空会话、没有才新建，然后切过去）+ 在 Finder 中显示 / 复制路径；**点卡片名称 = 在 dsh 中打开**（复用该工作区**最近一条会话**，运行中优先，没有才新建）；
- **当前工作区只有一个真相**：卡片高亮来自 `ProjectDirectory.current`（在 dsh web 里切会话时面板跟随移动）；**新建/采纳工作区后立刻选中它**（卡片高亮 + 自动滚进视野，各面板重根到该目录），要切别的就点六个入口或「新会话」；
- 结果都在面板底部状态行（成功 5s 后自动清空、失败保留到下次操作，**不弹模态**）：`已创建工作区 abc` / `该工作区已存在` / `已创建目录，但尚未注册到 dsh（服务未就绪…）` / `创建失败：…` / `无法新建会话：…`；同时写 `~/Library/Logs/oh-my-dsh/app.log` 的 `projects:` 行；
- 「新会话」/「在 dsh 中打开」后 web 没切过去：**「新会话」已改为点 dsh web 侧栏该工作区行的 `+`**（桥 `__dshNewSession`，内部重试 12×150ms；dsh 自己复用空会话或新建并打开，**不重连、不堆空会话**），桥失败才兜底 `session/create` + 状态行 `projects.newSessionFallback`；「在 dsh 中打开」仍是点侧栏行 → 桥内部自带重试（标题 8×120ms；会话没标题时改按**工作区分组**点组内第一条，8×150ms）→ 仍需一次外部重试 → **放弃并在状态行说明**（`projects.openFailed` / `openFailedNoSession`）。**永远不会自动重载页面**（2026-09-23 起的 ed989ac：旧版在失败时重载页面，配合 didFinish 重放会形成每 ~10.2s 一轮的死循环刷新）；失败时 `app.log` 会打印原因 + 侧栏现场 `(sidebar: groups=N sessionRows=M workspaceRow=yes/no)`；
- 未注册的目录**不联动** dsh web：卡片「新会话」禁用、点卡片只在状态行提示 `projects.needsWorkspace`；六个本地面板入口仍可用；卡片上的「创建 dsh 工作区」会调 `workspace/create`（幂等），成功后徽标翻「已注册」并解锁 dsh 动作；
- 回归：`tests/projects-panel/run.sh`（模型 45 + 控制器 49 = **94 项**）、`tests/dsh-rpc/run.sh`（含 `DshWorkspaceOps` 的 register / createSession / newestSessionId **17 项**，其中 3 项是"blank 会话必须跳过"）、`tests/injected-scripts/run.sh`（注入桥：脚本可解析 + 桥名与壳层调用对得上）。

## 任务面板：队列工作流（手动任务 / 队列 / issue）

- 打开：活动栏「任务」图标 / 视图菜单 / **⌥⌘J**（QA 钩子 `DSH_TASKS_TEST=1` 启动即开；`DSH_UI_DEBUG=1` 落 `~/Library/Logs/oh-my-dsh/panel-tasks-debug.png`）；
- **两种来源与新建任务**：`Issue #N`（GitHub issue 拉取）与 `手动`（自己建的任务），卡片上的来源徽标区分（排在任务名后面），工具栏第二行有来源筛选（**全部 / 手动 / Issue**；顺序与判据只在 `TaskSourceFilter.allCases` 一处定义）；新建任务（页签行右侧 `＋`）只填**标题 + 描述**（描述就是发给代理的指令）→ 落到**未入队**区，再从卡片上「加入队列 ▾」选已有队列或「新建队列…」（队列名 / 分支 / 基于分支 / 队列完成后自动开 PR）；
- **队列 = 泳道**：同一队列的任务**共享一个分支、按 FIFO 顺序执行**（后一个看得到前一个的 commit），**全局严格串行**（一个工作树只能在一个分支上，队列之间也不并行）；队列头 = 名称 · `分支 → 基线` · `n/m` 进度 · 状态徽标（活跃 / 等待中 / 暂停 / 已完成）· 失败计数 · 三个操作（`开始` / `暂停` / `打开 PR`——**`打开 PR` 排在这行最右**，`⋯` 里是重命名 · 改分支 · 完成后自动开 PR 开关 · 删除）；**已完成的队列不再显示设置与删除**，自动队列默认折成**一行**，点开即展开；
- **失败即暂停队列**（队内共享分支，继续跑等于基于半成品）：卡片给「重试 / 跳过并继续」；**切到另一队列前要求无未提交的已跟踪改动，且只在真要切分支时检查**（未跟踪文件不算；已在目标分支 / 不切分支跳过；撞名交给 git 自己拒绝）；**可编辑性**：`TaskState.isEditable`（未入队 / 队列中 / 失败 / 已取消）之外（运行中、已完成、已关闭）不能改也不能删，手动任务的汇报写在卡片详情里；
- **issue 任务与「全部处理」**：点「处理」自动建一个**单任务队列**（分支 `fix/issue-N` / `feature/issue-N`；**非 git 目录不派生分支**）；「全部处理」给**每个待办**各建一个单任务队列（**手动任务同样如此**），按板面顺序串行依次跑，>1 条先弹确认框；**任务会话只 commit**——提示词里不再有 push / PR、运行器也不校验远端；队列最后一项完成且开着「自动开 PR」、工作区是 GitHub 仓库时，运行器新建一个「**开 PR：<队列名>**」会话（`TasksRunner.startQueuePR`）去读改动、自己写标题正文、push、开或复用 PR 并给出链接；开不出来**不算失败**（队列保持已完成，原因记在队列头「开 PR」的 tooltip，点一下可再试）；
- **重启恢复**：读 `<repo>/.dsh/tasks/` 四文件（`index.json` 提交 / `manual.json`、`queues.json`、`local.json` 本机，**已在 .gitignore**）；上次运行中的任务标「已中断」、活跃队列暂停，**不自动开跑**；
- 回归：`tests/tasks-panel/run.sh`（**2255 项**：模型 393 + 运行器 856 + 视图模型 504 + 视图 370 + 本地 API 132；运行器用假 git/假 dsh 驱动完整流水线，含**非 git 目录**：无分支队列照常跑完、有分支队列报 `errNotGit`）、`core/tests/tasks.test.js`（18 项）；细节见 [issue-runner-panel](modules/issue-runner-panel.md) 与 docs/design/panels/issue-runner-design.md；**多仓库工作区与任务完成校验（2026-10-02）**：`WorkspaceRepoSet` 探测根 + 直接子目录仓库、按仓库预检/切分支/交付降级（`QueueRepoRun`），任务完成改由本次 marker + `expectsCommit` 产物校验判定，未过则 `needsReview`（待确认、暂停队列、卡片「重试 / 标记完成」）、通知分开报「完成 / 待确认」、重试在同一 idle 会话续跑（设计 docs/design/panels/multi-repo-workspace-design.md、docs/design/panels/task-completion-verification-design.md）；**队列的会话闭环与可配置工作流（2026-09-30 ~ 10-01）**：队列新增 `.draft`（待启动）状态与 `POST /api/tasks/queue/create|start`；进入 `.done` 才把各任务汇报回传发起会话（`local.json` 的 `queueSessions`/`queueNotified`）；收尾**优先复用来源会话**（唯一完成标记，来源不可用回退新建、绝不取消）；「如何落地」是显式设置 `QueueIntegration`（pr / merge / push / 无），默认按工作区、队列级覆盖，动作交给收尾会话；面板右上「使用说明」抽屉由 `TasksHelpModel` 生成。
## 排查问题

1. 看日志：`~/Library/Logs/oh-my-dsh/app.log`（壳层）、`server.log`（服务输出）；设置菜单「打开日志文件夹」(⌘L) 直达；设置菜单「打开数据文件夹」(⌘D) 直达 `$DSH_HOME/oh-my-dsh/`（壳层工作数据 / 迁移回退说明 `ROLLBACK.md` / 数据主目录迁移说明 `HOME-MIGRATION.md`）；
2. 面板渲染异常（白屏/按钮不可见）：`DSH_UI_DEBUG=1` 启动，读层级 dump 与 `panel-<label>-debug.png` 截图；对照 `docs/fixes/terminal-header-fix.md` 的合成陷阱检查 `wantsLayer`/`masksToBounds`；
3. 终端输入异常（粘贴乱码/方向键失效）：`DSH_TERMINAL_DEBUG=1` 看字节级 I/O；对照 `docs/fixes/terminal-input-fix.md`（写入 API 用 `withUnsafeBytes`；DECCKM/括号粘贴模式跟踪；强制 UTF-8 locale）；
4. 服务起不来：日志 `err.noNode`/`err.noDSH` → 设 `DSH_NODE`/`DSH_CLI` 指向本机安装；超时 90s → 看 server.log 尾部；
5. 预览面板不响应文件点击：`DSH_PREVIEW_DEBUG=1` 看探针（`__dshPreviewInstalled` / `__dshPreviewHit` / 伪造 `host.openPath` 的返回）；
6. 端口被占：默认 3080，`DSH_NATIVE_PORT` 指定端口；壳层**从不复用**已有实例（复用分支已删除），3080 被占就自动换空闲端口，`app.log` 是 `using node=… port=<n>` + `dsh web is up on …/?token=…`；若出现 `warning: dsh web advertised no launch token`，说明原生 RPC 会 401（wiki 生成/任务面板会失败）——按 docs/process/dsh-version-impact.md §4.4 排查（历史根因：复用了别人的/上次残留的实例）；自己上次残留的实例由 `reapRecordedOrphan()`（`$DSH_HOME/oh-my-dsh/shell/dsh-web.json`）在启动时回收；
7. 工作区列表为空 / 面板项目目录回退 home：先看 `channel-runner-<id>.log` 或 `app.log` 有没有 `[workspace-store]` 诊断（`unexpected shape` / `is domain workspace vN, this build understands v2`）——私有存储被上游改了字段或升了版本；验证命令见 docs/process/dsh-version-impact.md §6.2，改两侧读取器（`core/lib/workspace-store.js` + `platforms/macos/src/DshWebRPC.swift`）并补用例；
8. **审查面板空/读不到变更**：先用 CLI 定位——`node core/bin/ohmy-core.js review sessions [--workspace <dir>]` 看会话是否被发现、`… review audit <sessionId>` 看条目与 `diagnostics`；面板必须经**内置** node 调 core（`CoreBridge.run(…, preferBundledNode: true)`，用户自装 Node 18/20 无 zstd 解不了压缩日志）；`DSH_REVIEW_TEST=1`（可加 `DSH_REVIEW_TEST_PATH=<dir>`）启动即开面板；面板是只读的——`bash` 直改（`sed -i`/`>`/`rm`）只有命令文本、标注「需人工核对」，日志未落盘的尾部不可见，这些都是设计边界而非故障；
9. **界面能渲染但插件全挂（Failed to load plugins）**：几乎必然是 **dsh 认证 cookie 累积**——dsh ≥ 0.1.2 的 cookie 名由 authority（`127.0.0.1:<port>`）派生、cookie 本身不区分端口，壳层每次自拉起新端口就多留一只（~226 B / 30 天 TTL），累积 `Cookie:` 头超过 node 默认 16 KiB header cap 后，client-modules 那条 ~2.1 KB 的 45 插件 combo bundle 请求被回 **431**（空 body）→ `<script src>` error → 插件全挂（外壳正常、bootstrap 仍 200）。判断：`app.log` 里 `dsh cookies: purged N stale of M (kept 127.0.0.1:<port>)` 的 N 很大即已命中；修法已内置（启动清非本次 authority 的 `dsh-auth-*`、退出清本次的 + `NODE_OPTIONS=--max-http-header-size=65536`），排查/回归见 `tests/dsh-auth-cookies/run.sh` 与 docs/process/dsh-version-impact.md §6.3（R6）；
10. **升级后某个设置「自己变回默认」**：壳层设置自 1.14 起存 `$DSH_HOME/oh-my-dsh/shell/config.json`（`ShellConfig`），旧 `UserDefaults` 键由启动时一次性迁移（只搬尚无取值的键 + `legacyUserDefaultsMigratedAt` 标记）。若用户显式设过的值失效，先看 `app.log` 的 `shellconfig: legacy UserDefaults merge (moved N: …)` 与 config.json 实际取值；回归 `tests/shell-config/run.sh`；
11. **刷新后 dsh web 打不开 / 显示 401 纯文本页**：壳层把刷新改成走 launch token（`server.entryURL`）并对主框架 401 自动重认证一次（见 [main](modules/main.md)）。先看 `app.log`：`page load request (…)` 的 `ourServerAlive/entryToken` 与 `logAuthCookieState` 的 cookie 状态、`page recovery (401|load failure)` 是否出现；若持续 401，说明 token 通道本身有问题（对照 §6 与 docs/process/dsh-version-impact.md §4.4）；自愈只做一次（`loadRecoveryAttempted`），不成功即落到带「重试」的错误态，不会打转；
12. **升级后 dsh 数据目录不对 / 想回官方 `~/.dsh`**：App 默认使用独立 `~/.oh-my-dsh`（开发版 `~/.oh-my-dsh-dev`）；看 `app.log` 的 `home isolation:` 行与 `$DSH_HOME/oh-my-dsh/home-migration.json`（无标记才会迁移；`no-oh-my-dsh` 表示旧目录只是官方 dsh 数据、不迁）；设置菜单「还原为官方数据目录…」（先停 dsh，已存在的官方目录改名备份后再迁回）或「启用独立数据目录…」切换；手动步骤见 `HOME-MIGRATION.md`；CLI `node core/bin/ohmy-core.js home status|migrate|restore`；显式 `DSH_HOME` 时菜单项置灰；
13. 面板点会话行不跳转 web / 切会话目录不跟随：`DSH_UI_DEBUG=1` 看 `dsh injected bridges: {tracker, opener, preview, rows}`（注入脚本是否装上）+ 页面 console 的 `[dsh-opener]` 日志，对照 docs/process/dsh-version-impact.md §6.1（R3：注入脚本依赖 dsh web 客户端内部实现，上游一改即静默失效）。

## 发布清单（简版；分支规范见 docs/process/git-workflow.md：feature/fix 回 main 一律走 PR，`main` 只合并、只打主版本 tag）

**主版本（vX.Y.0）**：
0. **更新发布文档**：`CHANGELOG.md`（必须用 `scripts/changelog.sh <上个tag>` 生成清单并 curate 进 `[Unreleased]`）+ **检查 `README.md`/`CONTRIBUTING.md` 覆盖本次发布内容**（新面板/特性/测试清单不遗漏）+ **主版本同步 `SECURITY.md` ## Supported Versions**（维护最近 2 个大版本：新版本进表、最老出表、EOL 边界上移；patch 版本支持表不变跳过）→ 同 commit（保证 tag 指向完整发布文档）；
1. 版本确认：main 上 HEAD 打 git tag vX.Y.0（`scripts/version.sh` 输出 VERSION/BUILD；`local-release.sh`/CI 均要求 HEAD 恰在 tag 上，版本单一来源 git tag）；
2. `./platforms/macos/build-app.sh` 全量构建 → `open dist/oh-my-dsh.app` 手工 QA（README 特性逐项过）；
3. `tests/*/run.sh` 全绿；
4. 打包 + 发布（二选一）：
   - 本机：`scripts/local-release.sh`（两架构）或 `scripts/local-release.sh pack`（只打包不发布）；自动读 version.sh、做 SHA-256SUMS、发布 GitHub Release；或 CI：push `v*` tag 触发 release.yml（见下）；
5. 提交时检查 `git status`：只含源码/文档/wiki 变更（.build/.cache/dist/pic 已忽略）；
6. 发布后**立即**把 `scripts/version.sh` 的 `FALLBACK_VERSION`/`FALLBACK_BUILD` 推进到下一个 minor（如发布 v1.19.0 → fallback `1.20.0`/76；当前线为 v1.19.0 发布后推进的 `1.20.0`/76），并更新 CHANGELOG 顶部 `[Unreleased]` 占位，单 commit（不 push main 之外的改写；`main` 禁 force-push）。

**发布已知坑（v1.12.0 实战校准、2026-09-27 复核，见 `docs/process/release-process.md`）**：CI 的 **CEF prepare 已恢复**——1.16 线四代 Release run 全部 success（2026-09-27 全程约 80 min，run `36328465029`）；**发布首选只打 tag 推 CI**，`local-release.sh` 退为兜底（CI 失败再用）；CI 的 `publish release` 会 `gh release delete --cleanup-tag` 后 `--target` 重建 tag（实测 tag 对象哈希一致）；上传约 1.1GB 资产慢网耗时 1–2h+，`github-publish.sh` 已幂等化（release 已存在则复用只补传缺失资产 + 逐资产进度输出），中断可直接重跑；**发布统一走 curl API、暂不使用 gh CLI**（gh 分支保留为自动检测兜底）；DMG 构建必须 `danger-full-access` 沙箱（hdiutil 需访问 /dev）。**CI 平台坑（2026-11-19）**：① runner 镜像退役表现为「run 结论 `cancelled`、无 step、annotation 说 configuration 不支持」——先看 job annotation 与 `runner_name` 是否为空，再迁 `runs-on`（现统一 `macos-15`，不用 `macos-latest`）；② 冷缓存 prepare 曾单步跑满 6h03m 被取消，根因是 `build-cef.sh` 无界并发 clang++，现按 `DSH_CEF_JOBS`/CPU 数限流、prepare 拆分三步并给 step/job 超时；两件事见 `docs/fixes/ci-macos-runner-retirement-fix.md` 与 `docs/fixes/ci-cold-build-cef-parallelism-fix.md`。

**已发布版本的 patch 修复（vX.Y.Z）**：用 `scripts/release-fix.sh <base-tag> <patch-version> [branch]`（如 `scripts/release-fix.sh v1.9.0 1.9.1`）——从 base tag 切 `release/1.9` 维护分支 → 提交修复 → 打 patch tag 推送（触发 release.yml 发布）→ 手动 cherry-pick 到 `fix/sync-1.9.1` 分支并 **PR 回 main**（不直接 push main）；push 远端名由 `scripts/git-remote.sh` 检测（github > origin > 首个 remote）。


## Channel 通道（微信远程驱动 dsh）

面板：活动栏「通道」→ 无全局配置时引导页（微信 ClawBot / 钉钉 / 飞书卡片）→ 点卡片进**扫码登录向导**：微信（面板内渲染二维码，扫码后 token 落 `~/.oh-my-dsh/oh-my-dsh/channels/<id>.json`，自动拉起 runner；绑定页展示已配置状态 + 显式「重新登录」）；钉钉（**device-code 扫码向导**：面板内渲染二维码 → 手机钉钉扫码自动创建应用 → poll 得 AppKey/AppSecret 写 store；已配置不重复扫码、重开恢复 /bind 口令）；有全局配置后进**项目视图**（Channel 标题行：图标 + 平台名 (channelId) + 会话数、NSSwitch 开关经 `setChannelEnabled` 写**全局** `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.workspaces.json`（project=workspace，「项目开关」真正门控路由；未启用时该行显示「未在项目启用」）；展开区经 ChannelStoreReader 读**全局 store** 展示会话 + 消息气泡，可点开/收起；顶部「全局配置」可切回，含 **unbind** 解绑）。App 启动自动拉起已启用 channel（微信 runWeixinChannel / 钉钉 runDingTalkChannel）的 runner，退出时关闭。

CLI（`core/bin/ohmy-core.js`，与面板共用 core 层）：

```bash
node core/bin/ohmy-core.js channel login --save ~/.oh-my-dsh/oh-my-dsh/channels/<id>.json   # 扫码登录拿 token
node core/bin/ohmy-core.js channel listen <token> --once                    # 长轮询收一条消息
node core/bin/ohmy-core.js channel reply <token> <to> <text>                # 回复（须带入站消息的 context_token）
node core/bin/ohmy-core.js channel run <channelId> <port> <refsJson> [--dsh-home <dir>] [--project-root <root>]  # 端到端循环（真实微信/钉钉 + 真实 dsh；--project-root 供「项目开关」门控；dingtalk 通道经 runDingTalkChannel 编排）
node core/bin/ohmy-core.js channel login-dingtalk   # 钉钉 device-code 扫码注册：init/begin 得二维码 → poll 得 AppKey/AppSecret
node core/bin/ohmy-core.js channel route <refsJson> <conversationId> <text> # 路由匹配（纯逻辑）
```

客户端内指令（微信里发）：全局 `/help` `/ping` `/status`；工作区指令 `/workspaces`(`/wks`)、`/sessions`(`/ses`)（无内容列出 / 有内容切换，等同 `#wN`/`#sN`）、`/new [内容]`（统一回 `创建新会话 #sN (sessionId)`，无内容建占位 `New Session`（dsh 标题由 dsh web 按首条消息自动命名）等首条消息激活、有内容 prompt=内容并回推答案）；纯代号 `#wN`/`#sN` 快捷切换当前工作区/会话；消息含 `#w1` 或 `#<workspace名>` 按 #tag 路由到对应项目（清单见 docs/design/channels/channel-commands.md，改动须同步维护该文档）。

验证：`node --test --test-timeout=60000 core/tests/*.test.js`，当前 **299 用例**（2026-12-16 实测 299 通过 / 0 跳过；2026-09-12 为 233 用例、230 通过 / 3 跳过——无 zstd 的 Node 20 下 review-log 的 zstd 用例自动 skip；2026-09-11 为 216；含 channel 相关 association/busy/重写后的 sessions/project-switch/dingtalk 等）；`tests/channel-panel/run.sh`（ChannelStoreReader）无头单测；真实微信端到端已跑通（扫码 → 收消息 → 回复确认收到）；钉钉 Stream 连接已跑通（SDK 语义：connected= socket 打开，4c7f44b）；重复回复回归见 docs/fixes/channel-issues.md（严格串行长轮询修复）。

> ✅ 消息/会话存储**已全局化**（2026-08-22 落地）：会话映射与消息归档到全局 `~/.oh-my-dsh/oh-my-dsh/channels/`（按 channelId/workspaceKey/sessionId 分桶，无会话入 system 桶），项目内仅剩引用配置 `.dsh/channels.json`；旧项目格式经 `channel migrate` CLI / 惰性迁移（见 [channel-panel](modules/channel-panel.md)）。**「项目开关」关联（PR #30，2026-08-23）**：通道↔项目启用关系存**全局** `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.workspaces.json`（project=workspace，出现即启用，见 [channel-panel](modules/channel-panel.md)「项目开关」与 docs/design/channels/channel-project-switch.md），项目内 refs 文件不再作为启用来源。仍待办：引用配置落位 `.dsh/channels/channels.json` 并提交。

## 配置 GitHub token（任务面板）

- 面板「配置 GitHub Token」→ 确认后**只写文件**：有当前仓库时写专属 `~/.oh-my-dsh/oh-my-dsh/tokens/<owner>-<repo>`（chmod 600），否则写通用 `~/.oh-my-dsh/oh-my-dsh/gh-token`；清空即删文件；也可手动写 `~/.oh-my-dsh/oh-my-dsh/gh-token`（通用，App 与外部工具/代理共用同一份）；解析优先级：文件专属 → 文件通用，**不再读写 macOS 钥匙串**（旧版留在钥匙串里的 token 需重填一次）；公开仓库无需 token。

CI 侧（`release.yml`）：push `v*` tag（主版本或 patch 均触发）自动在 macos-15 构建 arm64 / x86_64（-target 交叉编译）两份产物（.pkg/.dmg，不再出 universal），汇总后出 SHA-256SUMS 并以 **pre-release** 发布 GitHub Release（人工确认后改正式）；同一 tag 重复触发会取消旧 run（concurrency）；
- **prepare 前置 job**（`ab1f0b0`/38f4605 起）：release 三个 build job 经 `needs: prepare` 依赖前置 job——它预编译双架构 CEF + 预下载 node/prefetch runtime，统一缓存到 `.cache/`；build 矩阵（arm64/x86_64 均跑 macos-15，x86_64 交叉编译）restore-key 回退到 arm64/prepare 的 `.cache/` 复用，避免各 job 冷启动重下/重编 CEF（build-cef.sh 产物缓存 `.cache/cef-built-<arch>`）；x86_64 不再依赖已退役的 macos-13 / macos-14 runner；prepare 拆成 CEF arm64 / CEF x86_64 / prefetch 三个 step（各 `timeout-minutes: 30`，job 90）并在 prefetch 显式传 `DSH_NPM_REGISTRY` / `DSH_NODE_MIRROR`；swift / build 与 nightly smoke、release build 也加 job 超时（120 分钟）；
- **发布幂等**（`68fc925` 起）：Collect 步骤先 `rm -rf dist` 再拷贝产物（避免混入历史产物）；publish 先 `gh release delete <tag> --cleanup-tag`（失败忽略）再用 `gh release create --target $GITHUB_SHA` 重建 tag + Release + 资产，同 tag 重复发布不再 already_exists（此前尝试过 smoke job / softprops action / --clobber，均已回退或替换）；
- 另可用 **Jenkins**（`Jenkinsfile`）在 macOS agent 上打包 + 发布（gh CLI / curl API 兜底），见 [build-scripts](modules/build-scripts.md)。
