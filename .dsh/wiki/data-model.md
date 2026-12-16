---
title: 数据模型
tags: [data-model, userdefaults, rpc, frontmatter, state]
updated: 2026-12-16T11:52:18Z
sources: [platforms/macos/src/SkillsCore.swift, platforms/macos/src/SkillSources.swift, platforms/macos/src/SkillInstaller.swift, docs/design/panels/skills-manager-design.md, tests/skills-panel/, core/lib/review-log.js, core/lib/settings.js, platforms/macos/src/ShellConfig.swift, platforms/macos/src/DshWebCookieJanitor.swift, tests/shell-config/, tests/dsh-auth-cookies/, platforms/macos/src/ReviewPanel.swift, platforms/macos/src/ReviewLogModel.swift, docs/design/panels/review-panel-design.md, platforms/macos/src/main.swift, platforms/macos/src/DshWebRPC.swift, platforms/macos/src/WikiPanel.swift, platforms/macos/src/TerminalPanel.swift, platforms/macos/src/TerminalWorkspaceTabs.swift, platforms/macos/src/FilePanel.swift, platforms/macos/src/OpenWithApps.swift, platforms/macos/src/EditorLoadPolicy.swift, platforms/macos/src/ImageZoom.swift, docs/feedback/ux-feedback.md, platforms/macos/src/IssueRunnerPanel.swift, platforms/macos/src/BrowserPanel.swift, platforms/macos/src/ChannelPanel.swift, platforms/macos/src/ChannelStoreReader.swift, core/lib/issues.js, core/lib/tasks.js, core/lib/channel.js, core/lib/channel-store.js, core/lib/channel-runner.js, core/lib/channel-sessions.js, core/lib/dingtalk-access.js, core/lib/dingtalk-device.js, core/lib/dsh-rpc.js, core/lib/workspace-store.js, docs/design/panels/repo-wiki-design.md, docs/design/panels/issue-runner-design.md, docs/design/channels/channel-design.md, docs/design/channels/channel-storage.md, docs/design/channels/channel-status.md, docs/design/channels/channel-association-model.md, docs/design/channels/channel-project-switch.md, docs/design/channels/channel-dingtalk-stream.md, docs/process/git-workflow.md, docs/process/dsh-version-impact.md, platforms/macos/src/ProjectsCore.swift, platforms/macos/src/ProjectsPanel.swift, docs/design/panels/projects-panel-design.md, tests/projects-panel/, tests/dsh-rpc/, core/lib/snapshot.js, core/lib/snapshot-io.js, core/bin/ohmy-core.js, platforms/macos/src/SnapshotModel.swift, platforms/macos/src/SnapshotWindow.swift, docs/design/shell/session-snapshot-rollback-design.md, tests/snapshot-panel/, tests/snapshot-rollback/, platforms/macos/runtime-locks/, platforms/macos/src/TasksStore.swift, platforms/macos/src/TasksCore.swift, platforms/macos/src/TasksAPI.swift, platforms/macos/src/ShellPaths.swift, core/lib/shell-paths.js, docs/design/shell/storage-layout-refactor.md, docs/design/panels/multi-repo-workspace-design.md, docs/design/panels/task-completion-verification-design.md, docs/design/panels/tasks-queue-session-loop-design.md, docs/design/shell/home-isolation-design.md, docs/fixes/tasks-notify-legacy-replay-fix.md, docs/fixes/workstreams-queue-scheduling-fix.md]
manual: false
---

# 数据模型

本仓库无数据库：壳层设置以 **`$DSH_HOME/oh-my-dsh/shell/config.json`**（JSON，`ShellConfig` / `core/lib/settings.js`）持久化（少量系统级项仍在 **UserDefaults**），进程间/代理间通信走 **HTTP RPC 信封**，磁盘上的"数据文件"是 wiki markdown 页（含 frontmatter）、任务关联索引（`.dsh/tasks/`）、技能记录（`$DSH_HOME/oh-my-dsh/shell/skills.json`）与日志。

## 壳层数据目录（`$DSH_HOME/oh-my-dsh/`，2026-09 存储重构）

壳层自己的工作数据统一收敛到 **`$DSH_HOME/oh-my-dsh/`**，与 dsh 自有的 `sessions/`、`storages/`、`settings.yaml`、`$DSH_HOME/skills/` 分开存放。路径解析的**单一事实来源**：Swift `platforms/macos/src/ShellPaths.swift`、core `core/lib/shell-paths.js`（`ohmy-core … --home <dir>` 走同一解析）；旧根路径位置的数据由启动与显式 `--home` CLI 做**一次性幂等迁移**（目标缺失且旧路径存在时搬迁，可安全重复运行）。

**dsh 数据主目录隔离（2026-12-12）**：App 启动的 dsh 默认 `DSH_HOME=~/.oh-my-dsh`（开发版 `~/.oh-my-dsh-dev`），官方终端 `dsh` 仍用 `~/.dsh`；首次启动由 `$DSH_HOME/oh-my-dsh/home-migration.json` 标记守门迁移一次（reason 如 `no-source` / `no-oh-my-dsh` / `moved` / `conflicts`），真实移动后写 `$DSH_HOME/oh-my-dsh/HOME-MIGRATION.md`；设置菜单「还原为官方数据目录…」/「启用独立数据目录…」写 UserDefaults `ohMyDshUseOfficialHome`（开发版 `.dev` 后缀）；显式 `DSH_HOME` 完全尊重。设计 `docs/design/shell/home-isolation-design.md`。

```
$DSH_HOME/oh-my-dsh/
  projects/           # 项目面板工作区根（默认值，可用 projectsRoot 覆盖，见下表）
  ROLLBACK.md         # 迁移时生成的双语回退说明（本次迁移条目 + mv 回根目录脚本）；无新迁移不重写、可删除
  shell/              # 壳层设置与状态：config.json / skills.json / dsh-web.json / dsh-state.json / rollback-journal.json / snapshots/
  browser/            # CEF/Chromium profile（正式版与开发版统一；不再有 browser-dev —— 开发版靠独立 DSH_HOME 隔离）
  repo-wiki/          # Wiki 面板「DSH_HOME 私有」根（wikiRootMode=dsh-home 时按 <hash12> 分目录）
  channel-runtime/    # channel runner 运行目录
  channels/           # 通道凭据/会话映射/消息分桶/state/workspaces/binding
  tokens/             # GitHub 按仓库作用域 token（<owner>-<repo>）
  gh-token            # GitHub 通用 token
  browser-api.port    # 浏览器面板 REST API 端口文件
  shell-api.port      # 任务面板 /api/tasks/* 端口文件（与上面同值）
```

- **开发版隔离**：`DSH_DEV_BUILD=1` 时 `DSH_HOME=~/.oh-my-dsh-dev`，工作数据因此落在 `~/.oh-my-dsh-dev/oh-my-dsh/…`，与正式版天然隔离；**不再**使用 `~/.dsh/browser-dev` 之类的独立 profile。
- **回退说明**：迁移完成时由 `ShellPaths.writeRollbackGuide`（core 同）在 `<root>/ROLLBACK.md` 写一份双语说明——本次实际迁移的 `旧 -> 新` 条目、生成时间 / App 版本，以及「退出 App 后把子目录 `mv` 回 `$DSH_HOME` 根目录」的 bash（目标已存在则跳过、不覆盖；开发版旧路径为 `browser-dev`）。迁移是同卷 `rename`、数据未复制；无新迁移且文件已存在时不重写（保留首次记录）。本次确有搬迁时，App 启动后弹一次非模态提示（`storage.migrated.*`）并可直接打开该文件；全新安装不提示。未引入软链垫片或 CLI 撤销命令。
- **快照排除**：`core/lib/snapshot.js` 的 `SNAPSHOT_EXCLUDES` 新增 `oh-my-dsh`（壳层工作数据不进会话回退快照）；旧条目 `shell` / `browser` / `browser-dev` / `channels` / `tokens` 保留以兼容迁移前的 home。
- **设计**：`docs/design/shell/storage-layout-refactor.md`。

## 壳层设置键（`$DSH_HOME/oh-my-dsh/shell/config.json`，`ShellConfig`）

语言无关的 JSON 键值（可由外部工具/代理直接读写：写入经 core CLI `ohmy-core settings set|unset|list` 合并 + 原子落盘，壳层侧 0.3s 防抖异步、退出前 `flushNow()`；读取直读 JSON）；开发版用 `~/.oh-my-dsh-dev/oh-my-dsh/shell/config.json`（独立 `DSH_HOME`）。

| 键 | 含义 | 出处 |
|---|---|---|
| `appLanguage` | 显式语言选择（"zh"/"en"；删除 = 跟随系统） | `L10n` |
| `appTheme` | 主题（"system"/"light"/"dark"，设置窗口切换） | `AppTheme` |
| `hasCompletedOnboarding` | 首次引导 onboarding 已完成（一次性） | `showOnboardingIfNeeded` |
| `AppleLanguages` | 覆写 WebView 的 `navigator.language`（"zh-CN"/"en-US"） | AppDelegate |
| `dshRegistry` | 运行期 npm registry（删除 = 默认国内源） | `RegistryConfig` |
| `autoUpgradeDsh` | 自动升级开关（默认开） | AppDelegate |
| `nextAutoUpgradeCheck` | 下次允许自动升级的时间戳（24h 节流；`DSH_AUTO_UPGRADE_NOW=1` 忽略节流，测试钩子） | `runAutoUpgradeIfNeeded` |
| `previewPanelState` | 右栏可见性（true = 打开） | `setRightPanel` |
| `rightPanelKind` | 右栏当前面板（"preview"/"terminal"/"wiki"/"tasks"/"browser"/"channel"/"review"/"skills"） | `setRightPanel` |
| `previewPanelWidth` | 用户拖拽的面板宽度 | `splitViewDidResizeSubviews` |
| `files.openProjectWith` | 文件面板「打开项目」的目标（`"panel"` / `"finder"` / bundle id / `"path:<应用路径>"`；缺省或记住的应用已卸载 → 改为弹菜单） | `FilePanelController.openWithKey` |
| `terminal.autoCopy` | 终端「选中文本即复制」开关（**默认开**；无选区时 ⌘C 仍发 SIGINT） | `TerminalView.autoCopyKey` |
| `browserLastURL` | 浏览器面板启动恢复的地址（默认 about:blank） | `BrowserPanelController` |
| `browserRenderMode` | 浏览器面板 CEF 渲染模式（**默认窗口化**：判定 `!= "osr"`，删除/缺省即窗口化；显式设 `osr` 才走离屏帧自绘，2026-09-13 起） | `startBrowserAPI`（`CEFShim.setWindowedMode`） |
| `legacyUserDefaultsMigratedAt` | 旧 UserDefaults 取值迁移标记（时间戳；写入即表示一次性合并已做，不再重复） | `ShellConfig.migrateLegacyUserDefaultsIfNeeded` |
| `wikiRootMode` | wiki 根模式（"in-repo" / "dsh-home"） | `WikiPaths` |
| `wikiAutoRegenerate` | wiki 自动更新开关（默认关） | `WikiPaths` |
| `wikiRegisterAgentsMd` | 写入 AGENTS.md 注册块开关（默认关） | `WikiPaths` |
| `projectsRoot` | 项目面板的 projects 根目录（**绝对路径**；键缺失/空串/相对路径 = 用默认 `$DSH_HOME/oh-my-dsh/projects`，不改写文件） | `ProjectsCore.configKey` |
| `tasksIntegrationByWorkspace` | 任务面板「工作流默认」，**按工作区**（工作区路径 → `QueueIntegration` raw；队列自身的 `integration` 仍覆盖它） | `IssueRunnerPanelController.integrationByWorkspaceKey` |
| `tasksAutoCloseOnPublishByWorkspace` | 任务面板「交付成功后自动关闭队列」，**按工作区**（工作区路径 → Bool，未设置默认关；旧全局键 `tasksAutoCloseOnPublish` 已弃用、不再读取） | `IssueRunnerPanelController.autoCloseByWorkspaceKey` |
| `tasksIntegrationByRepo` | 多仓库时「工作流默认」的**按仓库**覆盖（键 = 工作区路径 + `repoID`；非主仓库缺省 = 跟随主仓库） | `IssueRunnerPanelController.integrationByRepoKey` |
| `tasksAutoCloseOnPublishByRepo` | 多仓库时「交付后自动关闭」的**按仓库**覆盖（缺省跟随主仓库） | `IssueRunnerPanelController.autoCloseByRepoKey` |
| `tasksPrimaryRepoByWorkspace` | 多仓库工作区指定的主仓库 `repoID`（指定仓库已不存在则回退自动规则） | `IssueRunnerPanelController.primaryRepoByWorkspaceKey` |

> 凭据不走 UserDefaults：GitHub token 按仓库作用域存储，**只走文件**（2026-09-24 起：Keychain 读写代码已从 `platforms/macos/src/` 全部删除，`SecItem` / `kSecClass` 不再出现）——解析顺序为 文件专属 `~/.oh-my-dsh/oh-my-dsh/tokens/<owner>-<repo>` → 文件通用 `~/.oh-my-dsh/oh-my-dsh/gh-token`（外部工具 / 代理共用同一份）；无仓库时写通用文件，原子写 + `chmod 600`，清空即删文件；更老构建写进钥匙串的条目不再被读取，需重填一次。见 [issue-runner-panel](modules/issue-runner-panel.md)。

> 上表中仅 `AppleLanguages`（WebView 语言覆写，`UserDefaults.standard` 写入以影响系统组件）等系统级项仍走原生 UserDefaults；其余键均由 `ShellConfig` 落到 `$DSH_HOME/oh-my-dsh/shell/config.json`（开发版 `~/.oh-my-dsh-dev/oh-my-dsh/shell/config.json`），对外与 UserDefaults 同形（`object/string/bool/double/data(forKey:)`、`set`、`removeObject`），便于跨语言工具读写。

> **旧 UserDefaults 取值一次性迁移（2026-09-13，407ccb1）**：1.14 把这些键从 `UserDefaults` 搬进 `config.json` 时**没有搬运已有取值**——用户显式设过的值留在 plist 里再没人读，壳层静默回落到代码默认（这正是 v1.14.0「浏览器面板一片空白」的一半根因：`browserRenderMode=windowed` 丢失后回落到当时损坏的 OSR 路径）。现在 `ShellConfig.loadIfNeeded()`（持锁）内做一次合并：`legacyUserDefaultsKeys` 列出的 16 个壳层自有键（`appLanguage`/`appTheme`/`dshRegistry`/`browserRenderMode`/`browserLastURL`/`previewPanelState`/`previewPanelWidth`/`previewLastDirectory`/`rightPanelKind`/`hasCompletedOnboarding`/`autoUpgradeDsh`/`nextAutoUpgradeCheck`/`channel.global.list`/`wikiRootMode`/`wikiAutoRegenerate`/`wikiRegisterAgentsMd`）**只搬本文件尚无取值的键**（显式值永远优先），写完在文件里落 `legacyUserDefaultsMigratedAt` 标记保证只做一次；迁移直接原子写文件而不走 `flush()`（在锁内，避免自锁），并记日志 `shellconfig: legacy UserDefaults merge (moved N: …) -> <path>`。回归测试 `tests/shell-config/`（13 例）。

## 技能数据（skills.json + SKILL.md frontmatter）

- **壳层技能记录** `$DSH_HOME/oh-my-dsh/shell/skills.json`（版本化 JSON，原子写，`SkillStore`；与 `oh-my-dsh/shell/config.json` 同目录但**不走 `ShellConfig`**——值是结构化对象、成批变更，独立文件避免每个键一次 node 子进程；缺失/损坏按空配置处理不抛错）：
  `registries`（`[{id,label,enabled,searchURL?,catalog:{kind:none|wellKnown|githubRepo,url},popularQueries}]`，默认预置 skills.sh）、`invocation.<name>`（`baselineUserInvocable` / `baselineDisableModelInvocation` / `userInvocable` / `disableModelInvocation` / `updatedAt`）、`installed.<name>`（`source` / `sourceType` / `sourceUrl` / `ref` / `path` / `level` / `baseUserInvocable` / `baseDisableModelInvocation` / `contentHash` / `installedAt` / `updatedAt`）；
- **技能的持久态在 SKILL.md 本身**：调用开关只认 frontmatter 键 `user-invocable`（默认 true）与 `disable-model-invocation`（默认 false），面板改开关是**只增删改这两行**的文本编辑（切回基线值即删键、字节还原），不是 YAML 往返；旧驼峰键（`userInvocable` 等）会让 dsh **抛错并忽略整个技能**；
- **发现的四个根与优先级**（rank 小者同名优先）：`<工作区>/.dsh/skills`(100) > `<工作区>/.agents/skills`(200) > `$DSH_HOME/skills`(400，跳过 `.system`) > `$DSH_AGENTS_HOME`/`~/.agents/skills`(500)；见 [skills-panel](modules/skills-panel.md) 与 `docs/process/dsh-version-impact.md` D2/D2b/D2c/D2d。

## dsh 浏览器认证 cookie（WKWebsiteDataStore）

- **名字即身份**：dsh ≥ 0.1.2 的浏览器会话 cookie 名 = `"dsh-auth-" + base64url(sha256(authority))`，`authority` = 该实例的 `host:port`（壳层只加载 `http://127.0.0.1:<port>/`，因此 `authority(port:) == "127.0.0.1:<port>"`，换成 `localhost` 会得到另一族 cookie）；
- **cookie 本身不含端口**（RFC 6265 按 domain+path 匹配），WKWebView 的 cookie 存储又按 bundle id 持久化且 30 天 TTL ⇒ 每次自拉起新端口的 dsh web 就多一只 ~226 B 的新 cookie、**永不复用覆盖、只增不减**；累积到第 63 只（`Cookie:` 头 ~14.1 KB）时超出 node 默认 16 KiB header cap，2.1 KB 的插件 combo bundle 请求回 **431** → 界面 **Failed to load plugins**；
- 因此壳层把 cookie 存储当成**有生命周期的缓存**：启动加载入口 URL 前清掉非本次 authority 的 `dsh-auth-*`、退出清掉本次的（`DshWebCookieJanitor`，只碰该前缀，见 [main](modules/main.md)），并在 spawn 时给 `NODE_OPTIONS` 追加 `--max-http-header-size=65536` 作保险带。

## 领域模型（代码内）

- **`RightPanel` 枚举**（main.swift）：`none / projects / preview / terminal / wiki / tasks / browser / channel / review / skills`——右栏插槽互斥状态（`rightPanelKind` 持久化，含 `"review"` / `"skills"` / `"projects"`；项目面板是活动栏首位、⌥⌘P）；
- **`ProjectDirectory`**（main.swift）：壳层共享的"活动项目目录"（`static var current`），跟随 dsh web 当前会话（见 `sessionTrackerScript` 数据流），`resolveProjectDirectory` 优先返回它；写入收口在 `AppDelegate.adoptProjectDirectory(_:)`（`standardizingPath` + `fileExists` 守卫；变化时重根文件/终端/wiki/任务/通道/审查/项目七个面板），dshSession 跟随与项目面板快捷入口共用它；
- **`ProjectWorkspace`**（ProjectsCore.swift，纯模型）：`{name, path, modifiedAt?, registered, workspaceId?, sessionCount}`——一个 projects 根下的直属子目录 + 《dsh 注册表怎么说它》；`ProjectsCore.resolvedRoot` 的有效根来源为 `RootSource`（`environment`(QA `DSH_PROJECTS_TEST_ROOT`) > `config`(`projectsRoot`) > `fallback` > `invalidConfig`），`validateName` 拒绝空/含 `/` 或 `:`/控制字符/`.`/`..`/以 `.` 开头/>64 字符；
- **`DshWorkspaceOps`**（DshWebRPC.swift）：项目面板要的三条 dsh 操作——`register`（`workspace/create`，幂等，返回 `workspaceId`）、`createSession`（先 `workspaceId` 后退 `cwd`，**仅为兜底**）、`newestSessionId`（`session/list` 中 cwd 与目标 `canonical` 相等、**跳过 `blank == true`**、running 优先、再按 `updatedAt` 最大）；
- **`L10n.table`**：`[String: (zh: String, en: String)]` 文案表，`L10n.tr(key)` 按 `lang` 取文案并填充 `%@/%d`；
- **`WikiPage`**（WikiPanel.swift）：`path / title / tags / updated / sources / manual`，由 frontmatter 解析而来；
- **`WikiScanner.Index`**：`pages`、`backlinks`（页面绝对路径 → 引用它的页面列表）、`repoRoot`、`signature`（路径 → mtime，用于变更检测）；
- **`WikiMarkdownRenderer`**：软换行用 Unicode `U+2028` 行分隔符（紧排换行、不产生段落间距；`\n` 在 NSTextView 中会触发段落间距），列表项之间补 `\n`；
- **`TerminalWorkspaceTabs`**（TerminalWorkspaceTabs.swift，**纯内存、不落盘**）：终端页签的 workspace 归属模型——`workspaceByTab`（tabId → workspace key，key 复用 `WorkspaceTabMemory.key(for:)`）+ `globalTabs`（无法解析项目目录时 spawn 的兜底页签，处处可见）+ `forgottenTabs`（已关闭的 id 必须消失）+ `lastSelectedByWorkspace`（每个 workspace 上次选中的页签）；切换 workspace 只**隐藏**页签、不终止 shell，切回按记录恢复选中；见 [terminal-panel](modules/terminal-panel.md)；
- **文件面板内存态**（不落盘）：`WorkspaceTabMemory`（工作区 → 已关闭页签路径 + 选中项，换根时记忆/恢复）、`rememberedTreeWidth`（用户拖出来的目录树宽度，关闭面板再打开时恢复，区间 160–420pt 且给内容区留 ≥240pt）、图片预览的 `followsViewport`（用户捏合后不再自动 fit）；见 [file-panel](modules/file-panel.md)；
- **`OpenWithEntry`**（OpenWithApps.swift，纯模型）：`{id, title, bundleIdentifier?, l10nKey?, group(panel|finder|editor|terminal)}`——「用外部应用打开项目目录」的目录项；记忆值就是 `id`（bundle id 或 `path:<应用路径>`）；
- **`EditorLoadPolicy`**（EditorLoadPolicy.swift，纯常量与纯函数，非持久数据）：分块高亮 300 行 / 32 KB、安全阀 4 万行 / 4 MB、写文件稳定性窗口 0.6s；
- **`TerminalEmulator.Cell`**：`ch / fg / bg / bold / italic / underline / inverse / continuation`；`ParserState`（ground/escape/csi/osc/dcs 等）驱动 ANSI 解析；
- **`TerminalSession.State`**：`running / exited(code) / terminated`；
- **`WikiPanelController.generations`**（内存态，build 59→60）：`[canonicalRepo: Generation]`——生成状态按仓库根（`WikiRPC.canonical` 规范化路径）关联，多仓库可并发各一个生成；`syncGenerationUI()` 据此让 UI 只反映当前仓库；
- **`TreeNode`**（PreviewPanel.swift）：`name / path / isDir / children?`（懒加载）；FilePanel 内另有 file-private 同名 `TreeNode`/`DirRow`（[file-panel](modules/file-panel.md)）；
- **Channel 域模型**（core/lib/channel.js）：`ChannelEvent`（`{channelId, platform, conversationId, sender, text?, media?, ts}`）、`ChannelReply`（`{text?, media?}`）；五态状态机 `CHANNEL_STATES`（disconnected/connecting/connected/reconnecting/auth-expired）；路由优先级 `ROUTE_PRIORITY`（显式会话绑定 3 > 关键词 2 > 默认 1）；`normalizeEvent` / `createRouter` / `createChannelManager`；
- **`JobQueue`**（core/lib/jobqueue.js）：串行任务队列状态机 `createQueue()`——任务含 `source`（"remote" = 通道远程驱动，issue-runner 为另一来源）/`state`（pending/running/done/failed/cancelled）等字段，`enqueue`/`peek`/`markRunning`/`complete`/`fail`/`cancel`/`retry`/`snapshot`/`removeFinished` 操作（IssueRunner 面板用它串行执行「切分支→会话→推送→PR」流水线，见 [issue-runner-panel](modules/issue-runner-panel.md)）；
- **`TaskIndex`**（IssueRunnerPanel.swift，与 core/lib/tasks.js 结构一致）：`.dsh/tasks/` 关联索引读写——`loadIndex`/`mergeTask`/`findTask`/`rememberSession`/`sessionForIssue`；index.json 写 `{"version": 1, "tasks": [...]}`（任务条目可含 `title`，startTask 起写入），local.json 写 `{"sessions": {issue: {sessionId, updatedAt}}}`；
- **任务状态机（IssueRunnerTask.State）**：`pending / running / done / failed / cancelled`，与 JobQueue 的 state 字段一致；`IssueRunnerTask` 另含 `body`（issue 正文 markdown，cb13c97 起由 `parseIssues`/`fetchIssues` 取）；交互为**行内展开详情**（`expandedIssue` 手风琴，c852894 起替代 NSAlert 弹窗）——展开行 168pt 高、详情区可滚动（4576dd2），单元格按钮按状态给动作（pending→Process、running→Cancel Task、done→Open PR、failed/cancelled→Retry，均带 Close；done 且有 PR 额外「评论并关闭 Issue」）；工作区切换到**不同仓库**（owner/repo 变化）时 `applyRepo` 先清空任务列表——issue 号按仓库归属。

## dsh 会话日志（审查面板数据源，只读）

- **位置**：`$DSH_HOME/sessions/<workspace-slug>/<session-id>/session[.vN].jsonl`（压缩时 `.jsonl.zstd`），一行一事件；`.vN` 是 dsh 的 Session 格式世代（0.1.2 写 `session.jsonl`，0.1.5 写 `session.v3.jsonl`，0.1.7 起写 `session.v4.jsonl`），`core/lib/review-log.js` 的 `sessionLogCandidates()` 按规范名正则 `^session(?:\.v([1-9][0-9]*))?\.jsonl(\.zstd)?$` 枚举（`.v0` / 大写 / 临时后缀等非规范名一律忽略），按 **generation 降序、同代压缩优先** 排序取第一个（迁移会话因此读活日志而不是冻结归档）；
- **格式要点**：dsh 的 Zstandard 后端把日志写成**多个独立可解压帧的拼接**（每批落盘一帧），一次性解压只拿得到**第一帧**（实测真实日志仅返回 214 字节的会话头）；`core/lib/review-log.js` 的 `scanZstdFrames()` 只走帧头/块头逐帧解码。Apple 的 Compression 框架在这套 SDK 上**没有 zstd 算法**，Swift 侧无法自行解码——这是审计逻辑放在 core、且必须用**内置** Node（v24，含 `zlib.zstdDecompressSync`）的原因（`CoreBridge.run(…, preferBundledNode: true)`）；
- **审计读取的三类记录**：① `tool/result` → `data.meta.diffs`（已应用 hunk，**仅顶层** `write`/`edit`）；② 顶层 `tool/call` / 嵌套 `tool/code-dispatch-start` / `tool/ptc-dispatch-start` → `arguments`（参数还原，覆盖 `run_code` 嵌套调用与新建文件全文）；③ `tool/call name=bash` → 命令文本（无前后内容）。turn 归属来自 `turn/start` + `tool/call.turn`（嵌套派发**继承父调用**的 turn）；
- **缓存身份 `ReviewLogStamp`（Swift，`ReviewLogModel.swift`）**：`{size, mtimeMs}`，由 `ReviewLogStamp.read(path)` 从文件属性取；`auditNeedsRefresh(cached:onDisk:)` 只在两者相等时复用缓存，`onDisk == nil`（路径未知/文件消失）判为「无法判断」保留缓存。因为日志**只增不减**，同一份日志上的审计结果永远有效——这是「新建会话不再只显示会话、看不到文件」的关键（PR #49）；
- **输出契约**（`node core/bin/ohmy-core.js review sessions|audit|audit-file`）与每条 entry 的字段（`surface/status/category/path/hunks/added/removed/command/suspicion/note`）见 [review-panel](modules/review-panel.md) 与 docs/design/panels/review-panel-design.md §5；读取失败（帧解压失败 / 尾部未完成帧 / 无法解析的 JSONL 行）一律进 `diagnostics` 显式报出，不静默丢数据。

## 会话快照与回退（`$DSH_HOME/oh-my-dsh/shell/`，v1.16.2）

dsh 升级会把会话日志换成新世代且**上游没有降级通道**，故壳层在 App / 内置 dsh 版本组合变化前留一份可回退的数据快照。core 侧 `core/lib/snapshot.js`（纯决策/事务状态机，无 IO）+ `core/lib/snapshot-io.js`（落盘，全部经可注入的 `io`），壳层经 `CoreBridge` 调 CLI `ohmy-core snapshot launch|tree|create|plan-rollback|rollback|finish-rollback|delete`（`preferBundledNode: true`）。

```
$DSH_HOME/oh-my-dsh/shell/
  dsh-state.json                  # 唯一参与判断的状态文件
  rollback-journal.json           # 回退事务日志（完成后删除）
  snapshots/<id>/{meta.json,sessions/,storages/}   # id = <YYYYMMDD-HHMMSS>_app<A>_dsh<D>_<reason>
  snapshots/trees/<dshVersion>/   # 树池：runtime/dsh 整树按 dsh 版本去重
  snapshots/quarantine/<stamp>/{quarantine.json,sessions/}
```

- **进快照的内容只有 `sessions/` + `storages/`**（`SNAPSHOT_INCLUDES`）；`SNAPSHOT_EXCLUDES` 新增 `oh-my-dsh`（壳层全部工作数据：设置/快照/CEF profile/通道/token 等，回退不应带走）——旧条目 `shell` / `browser` / `browser-dev` / `channels` / `tokens` 保留以兼容迁移前的 home；另排除 `credentials` / `credentials.yaml` / `.credentials.yaml` / `profiles` / `settings.yaml`（密钥与账号）、`skills`、`attachments`、`scaffold-stages`；
- **落盘策略**：`cloneDir` 在 darwin 优先 APFS clonefile（`cp -cR`，实测 306 MB / 246 文件 0.124 s、几乎不占额外空间），其他平台递归 copy（Linux CI 走同一路径）；快照目录名带 `reason`（`bootstrap` / `combo-change` / `dsh-upgrade` / `pre-rollback`），`meta.json` 记 `fromCombo`/`forCombo`/`counts`/`logicalBytes`/`restoredFrom`，`dshTree` **只在 dsh 版本变化时非 null**；
- **状态 `dsh-state.json`**：`version` / `dataCombo{app,dsh}`（当前会话数据所属的组合）/ `lastLaunch{combo,at}` / `rollback{snapshot,at,pending}` / `upgradePinned{dsh,at,reason}`（回退后钉住自动升级）/ `history[]`（只追加）。判断规则只有一条（`decideLaunch`）：状态不存在 → `bootstrap` 快照；`currentCombo != dataCombo` → `combo-change` 快照；一致 → 不打。跑完把 `dataCombo`/`lastLaunch` 写回；
- **回退事务（原子性）**：脚本周转 `JOURNAL_STEPS = ['stop-server','snapshot-live','restore-data','quarantine','swap-tree','write-state']`，每步写 `rollback-journal.json`；目标快照里**不存在**的会话目录 rename 进 `quarantine/<stamp>/sessions/…` 并落 `quarantine.json` 清单（**不删除**）；目标快照里存在的老会话还原其文件并删除其新世代文件（防「世代分叉」）。回退必须 `--server-stopped`（活着的 dsh 会立刻把会话再迁移回去，所以回退后退出 App），完成后 `state.upgradePinned` + `rollback` + `history` 一起写、journal 清空；
- **裁剪保护**（`pruneSnapshots`，默认 `keep = 3`）：保护 ① `state.rollback.snapshot`（最近一次回退目标）② `forCombo == 当前运行组合` 的那一份 ③ 回退正在用的目标；树池只留「被保留快照引用到的版本 + 当前安装版本」，隔离区不限额、只增不删；
- **闭包校验**：抓树/换树都可用 `--expected-lock <package-lock.json>` 比对提交 lock 的指纹——不一致的树**拒绝入池 / 拒绝换入**（回报 `needsTreeInstall`），见 `platforms/macos/runtime-locks/<dsh-spec>/`（随 App 分发到 `Contents/Resources/runtime-locks/`）；
- `snapshot.lock`（快照/回退互斥锁）只出现在设计稿 §4，当前代码中未见实现——**待确认**。

## RPC 信封（与 dsh web 通信）

所有 `/api/*` 调用使用 `client-request` 信封（与 web 客户端同协议，见 main.swift `DSHSessionRPC`、WikiPanel.swift `WikiRPC`）：

```json
POST /api/session.list
{ "type": "client-request", "rpcId": "<uuid>", "method": "session.list", "payload": {} }
→ { "result": { "ok": true, "value": { "items": [ { "id": "...", "cwd": "...", "running": true, "updatedAt": 0, "blank": false } ] } } }
```

已用到的 method：`session.list`（cwd 解析、wiki 轮询 running）、`session.create`（payload 可含 `workspaceId` 或 `cwd` 创建会话）、`session.prompt`（payload: sessionId + mode "queue" + content）、`session.cancel`（payload.sessionId 取消生成会话，`WikiRPC.cancel`）、`workspace.list`（`WikiRPC.resolveWorkspaceId` 按规范化路径匹配工作区）、`workspace/create`（`DshWorkspaceOps.register` 把已存在的目录注册为 dsh 工作区，**幂等**（`{request:{path}}` → `{workspace:{workspaceId,…},created}`），端点常量 `DshWebRPC.workspaceCreate`）、`host.openPath`（被 JS 拦截，不走原生打开）。**`session/list` 的 `blank` 语义**：dsh web 只渲染「当前那一条」blank 会话，所以 `DshWorkspaceOps.newestSessionId`（「在 dsh 中打开」）跳过 blank，面板「新会话」改由注入桥 `window.__dshNewSession(工作区名)` 点 dsh 侧栏工作区行自带的 `+`（dsh 自己复用/新建 + open），壳层不自己建 blank 会话。曾用 `workspace.insertSessionBefore` 的 `WikiRPC.attachOrphans`（把未分组会话归入工作区）已移除（修复 15，build 61→62）：RPC 无 attach 接口，`insertSessionBefore` 只能移动**已入账**会话。

- **dsh ≥ 0.1.2 的两种接口面**（core/lib/dsh-rpc.js）：一元 RPC 仍是 `POST /api/<endpoint>` + 同一 client-request 信封，但**端点改斜杠**且参数包在 `payload.args.<request|_request>`（session/list 用 `_request`；session/create、session/rename、session/prompt、session/cancel、session/page 用 `request`），并且 `/api` 只认 **cookie**——`GET /?token=<launch token>` 换 `dsh-auth-*` Cookie（token 每次进程随机，壳层从 dsh web 自报的入口地址取、经 `channel run --dsh-token` 传给 runner）。0.1.2 **没有 workspace.list**（改读 `$DSH_HOME/storages/workspace.json`）、没有 session.history/search（末条回复走 session/page，`throughSeq` 取 session/list 的 `projections.asOfSeq`）。传输层按端点记忆接口面，先试斜杠端点、404 再回退点号方法，两种版本通吃。

- **持久化 workspace store 是 dsh 的私有域存储（2026-09-10 加护栏，R4）**：0.1.2 无 `workspace.list` 后，枚举工作区只能读 `$DSH_HOME/storages/workspace.json`——`unit: {name:"workspace", version:2}` + `global.workspaceIds`（顺序）+ `tables.workspaces`（`{path,title,sessionIds,createdAt,updatedAt}`），由 dsh 的 `defineDomain({name:'workspace',version:2})`（`@deepseek-ai/dsh-workspace/lib/invariant.js`）定义、带 zod 校验与 `pendingMutation` 中断恢复标记，**不是 API**，上游可随时改字段/搬文件/升版本。core（`core/lib/workspace-store.js`，导出 `SUPPORTED_DOMAIN`/`describeStore`）与 Swift（`DshWebRPC.swift` 的 `DshWorkspaceStore.readStore` → `StoreRead`）两侧读取器都校验域名与版本并给出原因：`ok` / `missing`（**安静**，0.1.1 本就正常没有该文件）/ `unreadable` / `unexpected`（无 `tables.workspaces` 或域名不符）/ `version`（版本不符，仍**尽力解析**）；非 ok 的原因经 `describeStore()`（core）/ `StoreRead.diagnostic`（Swift）报出——core 走频道 runner 日志（`channel-runner.js` 传 `log: m => console.log(m)`）、Swift 走 `AppLog`（`app.log`），形如 `[workspace-store] persisted workspace store … is domain workspace v3, this build understands v2 — read best-effort`。**只读不写**；`DshWorkspaceStore.canonical` 已改用 **`realpath(3)`**（而非 Foundation 的 `resolvingSymlinksInPath()`）——macOS 目录列举给出的 `/private/var/…` 与用户/dsh 存写的 `/var/…` 由此归一，路径不存在时回落 standardize 形式（否则项目面板会把已注册工作区标成「未注册」、`workspaceId(forPath:)` 也匹配不到）；`main.swift` 的 `persistedWorkspacePath` 已改为调用 `DshWorkspaceStore`（原先三份各自解析该私有格式的代码收口为 core + Swift 两份）。受影响的五个静默断裂点与升级验证命令见 docs/process/dsh-version-impact.md §6.2。

**会话跟随**：`rebuildWebView` 注入 `sessionTrackerScript`，监听 web 客户端一元 RPC 请求体中的 `payload.args.request.sessionId`（`session.*`），并 hook WebSocket `session/follow` 打开帧的 `payload.args.request.address`（dsh 0.1.7 起），id 变化时经 `dshSession` message handler 上报；壳层 `DSHSessionRPC.fetchSessionCwd(port:sessionId:)` 按 id 查 `session.list` 取 cwd 更新 `ProjectDirectory`，随后**无条件**触发 `tasksPanel.workspaceChanged()`（即使 fetch 失败 cwd 为 nil 也触发——面板解析器回退扫描 `workspace.list`）。

## Wiki 页面数据格式（frontmatter）

每页 YAML frontmatter（`docs/design/panels/repo-wiki-design.md` §4.3 规范 + `.dsh/skills/repo-knowledge/SKILL.md`）：

```yaml
---
title: <标题>
tags: [a, b]
updated: 2026-08-15T07:19:55Z   # ISO8601 UTC，代理最近触碰时间
sources:                        # 依据的相对路径，供陈旧检测
  - platforms/macos/src/main.swift
manual: false                   # true = 用户手改，代理永不覆盖
---
```

- 目录规范：`index.md / overview.md / architecture.md / modules/<name>.md / data-model.md / conventions.md / tasks.md`（+ `_meta/backlinks.json` 与 `_meta/lock`，设计稿；lock 未实现，v1.7.0 以面板内 generating 标志防重入）；
- 上限：初始生成 ≤ 20 页、单页 ≤ 200 行 / 20 KB、wiki 总量 ≤ 2 MB（超出标「已截断」）。

## 任务面板数据（`.dsh/tasks/` 四文件 + localhost API）

任务面板的任务、队列与会话全部落在仓库根 `.dsh/tasks/`（`TasksStore.swift`：读侧容错、**绝不删除或重写**文件；core 侧另有 `core/lib/tasks.js` 维护 v1 的 issue 关联索引）：

| 文件 | 作用域 | 内容 |
|---|---|---|
| `index.json` | **提交** | issue 任务 ↔ issue / 分支 / PR / 状态（v1 形状 `{"version": 1, "tasks": [...]}`） |
| `manual.json` | 本机（gitignore） | 手动任务：标题 / 描述 / 状态 / 队列 / 分支 / 错误 / 时间戳 |
| `queues.json` | 本机（gitignore） | 队列：名 / 分支 / 基线 / `taskIds`（FIFO）/ 状态 / `autoCreated` / `autoPR` / `prUrl` / `repos`（目标仓库 id）/ `repoRuns`（逐仓库交付结果）/ `integration` / `integrationNote` |
| `local.json` | 本机（gitignore） | `sessions`（task id → sessionId）、`reports`（task id → 代理最后一段汇报）、`taskMarkers`（task id → 完成 marker）、`activeQueueId` / `runningTaskId`、`queueSessions`（队列 id → 发起会话）/ `queueNotified`（队列收尾已发标记）/ `taskNotified`（逐任务终态通知已发标记）/ `notifyScheme`（通知方案版本；1.19.1 起为 2）/ `taskCommits`（task id → 按目标仓库分组、由 P4 基线推出的本棒提交） |

- **会话 id 与本机汇报只进 `local.json`**（都不是跨机器的事实，不进随仓库走的两个文件）；读侧兼容 v1 的纯数字 session 键（`"6"` 视为 `issue-6`），写侧一律 task id；
- `queue.taskIds` 是队列成员的唯一真相，任务上的 `queueId` 是冗余副本，载入时 `reindexQueueMembership()` 重新导出，两者不会漂移；
- **历史通知迁移（2026-11-20，1.19.1 hotfix）**：`local.json` 无 `notifyScheme` 时 `TaskBoard.seedLegacyNotificationMarks` 在 `TasksStore.load` 一次性为「有来源会话的队列里所有已终态任务」补写 `taskNotified` 标记（补标记、不发消息）；`notifyFinishedQueues` 跳过 `.closed` 队列——关闭队列不产生任何会话消息；记录 `docs/fixes/tasks-notify-legacy-replay-fix.md`；
- **任务完成校验字段（P1–P5）**：`TaskState.needsReview`（待确认）与 `TaskItem.completionMarker` / `markerVerified` / `expectsCommit`（运行期），marker 与 `taskMarkers` 只进 `local.json` / 内存，绝不进 `index.json` / `manual.json`；`taskCommits` 同样只写 `local.json`（`nil` = 没记录，`[]` = 记录了 0 个提交，重试清空、按最初基线重算）；设计 docs/design/panels/task-completion-verification-design.md；
- 任务面板的 localhost API 与浏览器面板**共用同一个服务**：端口写 `$DSH_HOME/oh-my-dsh/shell-api.port`（与 `$DSH_HOME/oh-my-dsh/browser-api.port` 同值），路由面 `GET /api/tasks/task/list`（旧 `/api/tasks/list` alias）、`POST /api/tasks/task/create`（旧 `/api/tasks/create` alias；上限 50 条，返回 `created` / `rejected`）与 `POST /api/tasks/queue/create|start|append|deliver`，见 [issue-runner-panel](modules/issue-runner-panel.md)。

## Channel 数据与文件布局（通道 / 消息平台）

通道凭据、通道级状态、会话/消息归档与项目引用（docs/design/channels/channel-design.md §4、docs/design/channels/channel-storage.md、docs/design/channels/channel-association-model.md）：

| 数据 | 路径 | 写入方 | 说明 |
|---|---|---|---|
| 凭据/账号 | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.json`（chmod 600） | `channel-store.js`（saveChannelAccount） | 文件优先读、Keychain 兜底（零弹窗）；含 botToken/accountId/userId/baseUrl |
| 通道级状态 | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.state.json` | `channel-runner.js` | lastWorkspace / 会话映射 / activeSession，重启可恢复；面板读它显示连接徽标（不轮询） |
| 会话映射（全局） | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.sessions.json` | `channel-sessions.js`（setSession） | **channel 作用域全局**（2026-08-22 起）；按 sessionId 保留全部会话，`/new` 重绑定 conversation 不删历史；记录含 conversationId/sessionId/projectRoot/workspaceKey/name/updatedAt |
| 会话消息归档（全局） | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.<workspaceKey>.<sessionId>.messages.json`（sessionId 缺省入 `system` 桶） | `channel-sessions.js`（appendMessage） | 分桶记录 `{channelId, conversationId, sessionId, dir: in\|out, text, ts, projectRoot}`，MAX_MESSAGES=1000 滚动；`<channelId>.workspaces.json` 登记 workspaceKey ↔ projectRoot（同名加 6 位路径哈希消歧）；**项目目录不再产生消息/会话文件** |
| 项目开关/启用关联 | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.workspaces.json` | ChannelPanel `setChannelEnabled` / channel-sessions `setWorkspaceEnabled` | **全局**（2026-08-23 随 PR #30 落地，docs/design/channels/channel-project-switch.md）：`{"<workspaceKey>":"<projectRoot>"}`（chmod 600，key 用 `ChannelStoreReader.workspaceKey(for:)` 派生）；某 projectRoot 出现 = 该工作区启用了该通道（「项目开关」ON）；旧 `<项目>/.dsh/channels.json` refs 不再作为启用来源（仅 ChannelPanel 一次性惰性迁移播种）；`registerProjectRoot` 只作消息桶 key 推导 |
| 钉钉管理员绑定 | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.binding.json`（chmod 600） | `dingtalk-access.js`（runChannel 的 owner-binding 安全门） | 存 /bind 绑定状态：未绑定管理员前**拒绝所有**消息，仅绑定管理员可驱动本机 dsh；见 docs/design/channels/channel-dingtalk-stream.md |
| 钉钉应用凭据 | `~/.oh-my-dsh/oh-my-dsh/channels/<channelId>.json`（chmod 600，含 AppKey/AppSecret） | `dingtalk-device.js`（device-code 扫码注册）/ 手动填写 | 与微信共用 channel-store.js 凭据文件；扫码创建应用走 `channel login-dingtalk`（init/begin → poll 得 AppKey/AppSecret） |

## Channel 关联模型（channel ↔ message ↔ session，2026-08-22 落地）

- **Channel(1) ──(N)── Conversation**：一个微信账号对应一个 channel（channelId 全局唯一），一个通道下多个会话/群；
- **(Channel, Conversation) ──(1)── Session**：会话映射绑定到唯一 dsh 会话（`runtime.setSession(conversationId, {sessionId, projectRoot})`），多轮对话复用；`/new`/`/switch` 重绑定；
- **Session ──(N)── Message**：会话内往返消息（dir: in/out）；
- **Session ──(1)── Workspace**：会话归属某工作区（workspaceId / cwd / workspaceKey）；
- **三粒度状态**：通道级当前工作区（lastWorkspace，channel 作用域）、每 conversation 会话绑定（(channelId,conversationId)→sessionId，路由权威）、通道级 active 会话（activeSessionId，服务 /status、/new 激活、#sN）；
- **路由语义（B）**：resolveRefBinding（conversation/keyword 显式绑定）优先，否则 workspace-tag（#tag>last>first）兜底；普通消息解析出 workspace 后以 **workspaceId** 创建/复用会话（C）。

## 日志与配置文件

- `~/Library/Logs/oh-my-dsh/app.log` — 壳层行为（`AppLog`，串行队列写盘，ISO8601 时间戳）；
- `~/Library/Logs/oh-my-dsh/server.log` — 自拉起的 `dsh web` 进程 stdout/stderr；
- `~/Library/Logs/oh-my-dsh/channel-runner-<channelId>.log` — channel runner（core/Node，`channel run`）的 stdout/stderr（含 `[weixin-clawbot]` getConfig/sendTyping、`[dingtalk]` 等日志；main.swift startChannelRunner 路由到文件而非丢弃）；
- `$HOME/.oh-my-dsh`（默认 `DSH_HOME`；官方 dsh 仍用 `~/.dsh`）— 传给 `dsh web`，首次使用自动初始化 web profile；其下另有 `~/.oh-my-dsh/oh-my-dsh/gh-token`（通用 token 文件）与 `~/.oh-my-dsh/oh-my-dsh/tokens/<owner>-<repo>`（按仓库作用域的 token 文件，chmod 600）——均**不**在仓库内，不入 git；
- 调试面板截图：`~/Library/Logs/oh-my-dsh/panel-<label>-debug.png`（`DSH_UI_DEBUG=1` 时产出）。
