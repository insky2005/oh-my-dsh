# dsh 数据主目录隔离（`~/.oh-my-dsh`）与迁移 / 还原

> 状态：✅ 已实现 · 日期：2026-12-12 · 关联：docs/design/shell/storage-layout-refactor.md、docs/process/dsh-version-impact.md

## 1. 目标

oh-my-dsh 里启动的 dsh 使用**独立数据主目录**，不再与官方 `dsh` 默认的 `~/.dsh` 混用：

- 正式版：`~/.oh-my-dsh`（`DSH_HOME` 由壳层在启动早期注入）；
- 开发版：`~/.oh-my-dsh-dev`（旧开发版 `~/.dsh-dev` 首次启动自动迁入）；
- 用户显式设置 `DSH_HOME` 时**完全尊重**，不覆盖、不自动迁移；
- 在终端直接运行官方 `dsh` 仍使用 `~/.dsh`，数据不再互相影响。

壳层自己的数据仍按既有约定放在 `$DSH_HOME/oh-my-dsh/` 下（例如 `~/.oh-my-dsh/oh-my-dsh/shell/`），dsh 自有数据（`sessions/`、`storages/`、`settings.yaml`、`skills/`）位于 `$DSH_HOME` 根。

## 2. 首次启动迁移

在**进程入口**（`main.swift` 的 `HomeIsolationBootstrap.apply()`，早于 `NSApplication.shared` / `AppDelegate` / `ServerManager` / `ShellConfig` 的首次初始化）执行。此前放在 `applicationDidFinishLaunching` 会让 `AppDelegate` 的存储属性 `server = ServerManager()` 在初始化时经 `L10n` 提前读取 `ShellConfig`，把 `config.json` 写进错误的主目录（开发版误写 `~/.oh-my-dsh/oh-my-dsh/shell/config.json`）：

1. 解析目标：没有显式 `DSH_HOME` 且未选择「官方目录模式」时，目标为 `~/.oh-my-dsh`（开发版 `~/.oh-my-dsh-dev`）；
2. 源目录：正式版 `~/.dsh`，开发版 `~/.dsh-dev`；
3. **是否迁移由迁移标记决定**：目标下的 `$DSH_HOME/oh-my-dsh/home-migration.json` 存在即不再迁移（即使旧目录后来又被创建）；
4. 标记不存在时：
   - 源不存在 → 写入 `reason: "no-source"` 标记（全新安装此后也不会意外导入官方目录）；
   - 源存在但没有 `oh-my-dsh/` 目录（且没有旧版壳层根条目）→ 判定为**只用过官方 dsh**，写入 `reason: "no-oh-my-dsh"` 标记，旧目录原样保留、绝不迁移；
   - 源存在且含 `oh-my-dsh/`（或旧版 `shell/` 等壳层根条目表示用过 oh-my-dsh）、目标不存在 → 同卷 `rename` 整个目录（不复制、不产生双份数据）；
   - 源存在、目标也存在 → 只把源中目标缺失的顶层条目移过去，同名冲突保留在源（不覆盖目标），标记记录 `moved` / `conflicts`；
5. 真实移动后写 `$DSH_HOME/oh-my-dsh/HOME-MIGRATION.md`（双语还原说明），启动完成后弹一次非模态提示，可直达说明；
6. `rename` 失败则不写标记并退回旧目录继续使用，避免出现空的新 home；
7. 之后照常执行壳层数据收敛 `migrateLegacyLayout`（`$DSH_HOME` 根 → `$DSH_HOME/oh-my-dsh/`），旧版本遗留布局仍能归位。

迁移是幂等的：标记写入后再次启动不再移动任何数据；还原成功后标记会被清除，重新启用独立目录时重新做一次迁移决策。

## 3. 还原 / 重新启用

- **设置菜单 →「还原为官方数据目录…」**：确认后退出前停止自拉起的 dsh web，把当前独立目录整体迁回官方目录（正式 `~/.dsh` / 开发 `~/.dsh-dev`）。
  - 如果官方目录在隔离期间又被重新创建，先把它改名为 `<官方目录>.oh-my-dsh-backup-<时间戳>`（绝不覆盖），再迁回；`rename` 失败会把备份改回原名。
  - 成功后移除独立目录里的 `home-migration.json` 标记，并写入「使用官方目录」偏好（UserDefaults `ohMyDshUseOfficialHome`，开发版 `.dev` 后缀）后退出 App；后续启动直接使用官方目录，不会再次自动迁移。
- **设置菜单 →「启用独立数据目录…」**：清除偏好并退出；下次启动重新使用 `~/.oh-my-dsh`（若独立目录不存在，会把当前官方目录迁入）。
- 显式 `DSH_HOME` 场景下菜单项置灰。
- 不经过 App 的手动还原方式写在 `HOME-MIGRATION.md` 中（退出 App → 备份可能新生的官方目录 → `mv` 独立目录回官方目录）。

## 4. 事实来源与实现

| 层 | 位置 | 内容 |
|---|---|---|
| core | `core/lib/shell-paths.js` | `officialHome()` / `defaultAppHome()` / `dshHome()`（默认 `~/.oh-my-dsh`）、`migrateIsolatedHome()`、`restoreIsolatedHome()`、还原说明生成 |
| core CLI | `core/bin/ohmy-core.js` | `home migrate / restore / status`（支持 `--dev` 与显式 `--from/--to/--app-home/--official-home`） |
| Swift | `platforms/macos/src/ShellPaths.swift` | 与 core 同构的常量、迁移、还原与说明生成 |
| Swift | `platforms/macos/src/main.swift` | 进程入口 `HomeIsolationBootstrap.apply()`（早于 AppKit/ShellConfig）、迁移提示、设置菜单还原 / 重新启用 |

## 5. 验证

- `core/tests/shell-paths.test.js`：默认目录、迁移幂等与不覆盖、还原备份、还原直迁；
- `tests/shell-config/run.sh`、`tests/skills/run.sh` 等 Swift 单测；
- 全量 Swift 源码编译检查通过；真实使用时确认首次启动后 `~/.dsh` 不存在、`~/.oh-my-dsh` 包含原数据，且终端官方 `dsh` 仍写 `~/.dsh`。
