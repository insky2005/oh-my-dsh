---
title: 模块：构建与打包脚本
tags: [module, build, packaging, icon, release, ci]
updated: 2026-12-16T11:52:18Z
sources: [tests/skills-panel/, platforms/macos/src/SkillsPanel.swift, platforms/macos/src/SkillsCore.swift, platforms/macos/src/SkillSources.swift, platforms/macos/src/DshWebCookieJanitor.swift, platforms/macos/src/ShellConfig.swift, tests/shell-config/, tests/dsh-auth-cookies/, tests/review-panel/, core/lib/review-log.js, platforms/macos/build-app.sh, platforms/macos/swift-sources.sh, platforms/macos/make-pkg.sh, platforms/macos/src/MakeIcon.swift, platforms/macos/build-cef.sh, scripts/version.sh, scripts/local-release.sh, scripts/release-checksums.sh, scripts/github-publish.sh, scripts/local-ci.sh, Jenkinsfile, .github/workflows/release.yml, .github/workflows/ci.yml, platforms/macos/src/FilePanel.swift, platforms/macos/src/CodeEditorView.swift, platforms/macos/src/ChannelPanel.swift, platforms/macos/src/SkillInstaller.swift, platforms/macos/src/vendor/Highlightr/, tests/file-panel/, platforms/macos/runtime-locks/, docs/process/dsh-version-impact.md, tests/projects-panel/, tests/injected-scripts/, tests/snapshot-panel/, tests/snapshot-rollback/, CHANGELOG.md, docs/process/release-process.md, docs/research/productization.md, .github/workflows/nightly.yml, docs/fixes/ci-macos-runner-retirement-fix.md, docs/fixes/ci-cold-build-cef-parallelism-fix.md]
manual: false
---

# 模块：构建与打包脚本

## platforms/macos/swift-sources.sh（编译清单单一事实来源）

定义 `swift_sources <src_dir>`（打印每个源文件一行）：glob 收录 `src/*.swift` + `vendor/Highlightr/*.swift`，**排除独立工具 `MakeIcon.swift`**（顶层代码、非 app target）。被 `build-app.sh` / `scripts/local-ci.sh` / `.github/workflows/ci.yml` 三方共用——新增 app Swift 文件**自动收录、无需登记**，三处清单永不漂移（根治「新增文件遗漏 local-ci」）。`scripts/local-ci.sh` 另有 `dev` 模式（`DSH_DEV_BUILD=1` 打开发版），swift 阶段依次跑 `tests/terminal-panel`→`wiki-panel`→`browser-panel`→**`shell-config`**→`skills`→**`skills-panel`**→`channel-panel`→`review-panel`→**`file-panel`**→**`projects-panel`**→**`injected-scripts`**→**`l10n`**→`dsh-rpc`→**`dsh-auth-cookies`**→**`snapshot-rollback`**→**`snapshot-panel`** 各 `run.sh`（另有 `tests/terminal-emulator/run.sh` 作 `core/tests/ansi.test.js` 的薄封装），再做全源码 `swiftc` 编译检查。

## platforms/macos/build-app.sh（一键构建，约 560 行）

`set -euo pipefail`，用法：`./build-app.sh [--prefetch]`（自 platforms/macos/ 执行）。版本单一来源：VERSION/BUILD 来自 `scripts/version.sh`（git tag / CI 运行号驱动）；`DSH_ARCH=arm64|x86_64|universal` 交叉构建（swiftc `-target` + universal lipo）；国内镜像默认值（`NPM_REGISTRY`/`NODE_MIRROR`，可用 `DSH_*` 环境变量覆盖）；共享核心 `core/` 一并嵌入 `Contents/Resources/runtime/core`。

- `resolve_node_version`：`DSH_NODE_VERSION` 未设时查镜像 `index.json` 用 python3 选最新 LTS；网络不可用则从 `.cache/node` 缓存 tarball 推导；
- `download_node`：下载 darwin-arm64 tarball（镜像失败换官方），用 `SHASUMS256.txt` + `shasum -a 256 -c` 校验；
- `install_dsh`：`DSH_PACKAGE_SPEC`（默认 `@deepseek-ai/dsh@0.2.0-rc.2`，壳层与该版本同步适配）经 `locks_dir_for_spec()` 映射到 `runtime-locks/dsh-<版本>/`；**有 lock 时 `cp package.json + package-lock.json` 到目标目录后用 `npm ci` 复现依赖闭包**（老路是 `npm init -y` + `npm install <spec>`——只钉 dsh 版本会被 caret 范围漂移坑：hmr 1.0.19 会让 0.1.2 起不来，见 `docs/process/dsh-version-impact.md` E7 / R8），**无 lock 的 spec 走老路并大声警告**（caret 范围可能拉到起不来的插件）；两条路都是主 registry 失败自动重试官方源；
- `build_runtime`：`(Node版本|spec|arch|lock指纹)` 写入 `.runtime-info`，相同组合直接复用 `.cache/runtime/<arch>`（**lock 指纹进缓存键，改锁即重建**，指纹 = `package-lock.json` 的 sha256 前 12 位，无 lock 记 `none`）；
- **启动冒烟 `smoke_runtime()`**：装完用刚装好的树起一次 `dsh web --no-open --port <40200+>`（独立 `.build/smoke-home`），**40 s 内必须打出 `dsh web: http` 且进程存活**，否则打印日志并**构建失败**（「构建成功」≠「产物能用」）；跨架构 stage（arm64 主机上编 x86_64）无本机 node、闭包与架构无关故自动跳过；`DSH_SKIP_RUNTIME_SMOKE=1` 可临时跳过；
- **`--prefetch`**：只建 runtime 到 `.cache/runtime`，不产出 App（供离线全量构建）；
- **6 步构建**：① 准备目录（`rm -rf .build dist/oh-my-dsh.app`）② `MakeIcon.swift` 编译渲染 iconset → `iconutil -c icns` → 拷入 Resources ③ `swiftc -O -swift-version 5 -framework AppKit/WebKit/PDFKit` 编译源清单经 `swift_sources`（`platforms/macos/swift-sources.sh` **单一事实来源**：glob 自动收录 `src/*.swift` + `vendor/Highlightr/*`，排除独立工具 `MakeIcon.swift`），`build-app.sh` / `scripts/local-ci.sh` / `ci.yml` 三方共用、**新增文件无需登记**（根治此前 `feature/channel` 追加 `ChannelPanel.swift` 后曾漏登 local-ci 导致编译检查失败、3e69783 修复的问题）④ `build_runtime` + `ditto` 嵌入 `Contents/Resources/runtime/`（并把 `runtime-locks/` 一并 `ditto` 到 `Contents/Resources/runtime-locks/`，随 App 分发） ④.5 **Highlightr 资源嵌入**：`cp` 4 个 highlight.js 资源文件（`highlight.min.js`/`pojoaque.min.css`/`xcode.min.css`/`atom-one-dark.min.css`）到 `$APP/Contents/Resources/` **根**（Highlightr 用 `Bundle.main` 无子目录加载，见 [file-panel](file-panel.md)；缺失给 WARNING 不影响构建）⑤ 写 `Info.plist`（`LSMinimumSystemVersion` 13.0、`CFBundleLocalizations` zh/en、ATS 允许 127.0.0.1/localhost 明文、`NSHighResolutionCapable`）⑥ `codesign --force --deep --sign -`（ad-hoc）。

## platforms/macos/runtime-locks/（运行时依赖闭包锁）

- 每个受支持的 dsh spec 一份 `<spec>/{package.json,package-lock.json}`，目录名由 `locks_dir_for_spec()` 从 spec 推出（剥掉 `@scope/`、`@` 换 `-`：`@deepseek-ai/dsh@0.1.7-rc.2` → `dsh-0.1.7-rc.2/`）；0.1.7-rc.2 那份 611 个包（`lockfileVersion: 3`、273 个 `@deepseek-ai/dsh-*` 全自洽），0.1.5-rc.3 那份 584 包、0.1.2-rc.1 那份 583 包保留供快照回退；
- **随 App 分发**：构建第 ④ 步把整个目录 `ditto` 到 `Contents/Resources/runtime-locks/`——会话快照回退需要补装某个 dsh 版本时，`DSHUpdater.installVersion`（`main.swift`）按 `committedRuntimeLockPath(dshVersion:)` 找到该版本的 `package-lock.json` 并**改用 `npm ci`**（无 lock 才退回 `npm install @deepseek-ai/dsh@<v>`），同时作为「这棵树闭包是否正确」的比对基准（见 [session-snapshot](session-snapshot.md) 的 `--expected-lock` 守卫）；
- **加新 dsh 版本 = 加一个 spec 目录**：直接从能启动的树导出 lock 提交，否则该 spec 的构建会打 `WARNING: no committed lock for <spec>` 并退回不可复现的 `npm install`。

## platforms/macos/make-pkg.sh（安装包 + 镜像，85 行）

- 前置：`dist/oh-my-dsh.app` 必须已由 platforms/macos/build-app.sh 产出；
- 版本/ID 从 App 的 Info.plist 读取（`PlistBuddy`），产物 `dist/oh-my-dsh-<version>-<arch>.pkg` / `.dmg`（`ARCH="${DSH_ARCH:-$(uname -m)}"`，aarch64→arm64、amd64→x86_64 映射，即可交叉产出）；
- preinstall 脚本：先 `rm -rf /Applications/oh-my-dsh.app`（重装不留旧文件）→ `pkgbuild --component` 装到 `/Applications`（工具链接受 `--sign -` 则 ad-hoc 签名，否则不签名）；
- DMG：`ditto` 拷贝 App + `ln -s /Applications`，`hdiutil create -format UDZO`（拖拽安装）。

## MakeIcon.swift（图标生成器，104 行）

- 用法：`MakeIcon <output.iconset-dir>`；`render(px:)` 程序化绘制：圆角矩形渐变背景 + 高光 + 圆环 + 字母「D」，输出 16…1024px 全部 @1x/@2x 尺寸（iconset 命名约定）；
- 构建脚本随后 `iconutil -c icns` 生成 `AppIcon.icns`；不提交二进制图标文件。

## 构建变量速查

| 变量 | 默认 | 作用 |
|---|---|---|
| `DSH_NODE_VERSION` | 自动检测最新 LTS | 指定 Node 版本（如 v22.23.2） |
| `DSH_PACKAGE_SPEC` | `@deepseek-ai/dsh@0.2.0-rc.2` | 内置 dsh 的包说明，同时决定用哪份 `runtime-locks/<spec>/`（可覆盖为 `@latest` 等；无对应 lock 则退回 `npm install`） |
| `DSH_NODE_MIRROR` | `https://npmmirror.com/mirrors/node` | Node 下载镜像 |
| `DSH_NPM_REGISTRY` | `https://registry.npmmirror.com` | npm registry（构建期装 dsh） |
| `DSH_SKIP_RUNTIME_SMOKE` | `0` | =1 跳过 runtime 装完后的启动冒烟（仅离线调试用；跳过即失去「产物能起」这一验收） |
| `DSH_DEV_BUILD` | `0` | =1 打开发版：Info.plist 写 `DSHDevBuild=1` + 独立 bundle id `com.ohmydsh.app.dev`（独立 UserDefaults 域）；运行时 `isDevBuild`（`applyDevIsolation`）：强制自拉起独立 dsh 实例、独立 `DSH_HOME` 默认 `~/.oh-my-dsh-dev`、CEF profile 统一 `<DSH_HOME>/oh-my-dsh/browser`（开发版即 `~/.oh-my-dsh-dev/oh-my-dsh/browser`；不再有 `browser-dev`）、CDP 9333→9433 / Browser API 3081→4081 错开、跳过单实例退出 |

缓存位置：`.cache/`（node tarball、npm-cache、已构建 runtime），持久且不随 `.build/` 清除；**runtime 缓存按架构分目录（`.cache/runtime/<arch>`）**——双架构 release 的 arm64/x86_64 各自 node+dsh 树互不覆盖、缓存跨轮生效；构建中间产物在 `.build/`（含 `module-cache`，swiftc 沙箱规避用）。

## platforms/macos/build-cef.sh（CEF 构建管线）

- 版本固定 + sha1 校验（arm64/x86_64 从 cef-builds.spotifycdn.com/index.json 核对）+ `.cache` 缓存；wrapper/shim/helper 编译；五 helper（base/Alerts/GPU/Plugin/Renderer）组装与由内向外签名；`build-app.sh`/CI 接入；
- **wrapper 编译限流并发（2026-11-19）**：并发上限 `${DSH_CEF_JOBS:-hw.ncpu}`（数字校验、最少 1，FIFO 等待，任一失败即 kill 其余）；此前对每个 `.cc/.mm` 直接 `clang++ &`（~300 个并发进程），在 GitHub 3 核 / 7GB runner 上内存打爆、prepare 跑满 6h03m 被平台取消（本地 10 核 4 并发 57s 编完）；
- **编译产物缓存 `.cache/cef-built-<arch>/`**：按（CEF 版本 + 脚本/源码 hash）判定命中，命中则直接复用已编译二进制，双架构 release 不必各自重编（CEF 编译从数分钟降到约 18s）；
- 缓存 key 用稳定绝对路径（修复 local-ci 重复编译 CEF 的问题）。

## scripts/version.sh（版本单一来源）

- 输出两行 `VERSION`/`BUILD`：VERSION 仅当 HEAD 恰在 `vX.Y.Z` tag 上取该 tag，否则回退 `FALLBACK_VERSION`（当前 **1.20.0**，即 v1.19.0 发布后推进的开发线）；BUILD 取 CI 运行号（`GITHUB_RUN_NUMBER`/`CI_PIPELINE_IID`/`BUILD_NUMBER`），否则回退 **76**；
- `build-app.sh`/`local-release.sh`/`github-publish.sh`/`release-checksums.sh` 统一读它，**版本不再由调用方传参**。

## scripts/local-release.sh（本机 Release，与 release.yml 对齐）

- 三阶段：prepare（逐架构 `build-app.sh --prefetch` 命中 `.cache/`）→ build（逐架构 `build-app.sh` + `make-pkg.sh`）→ release（`release-checksums.sh` + `github-publish.sh`），不依赖 GitHub Actions；**2026-09-27 起退为兜底**：打 tag 推 CI 由 release.yml 构建发布已是首选（v1.16.0/1/2/3 四代 run 均 success），CI 失败时才回退到本脚本；
- 用法：`scripts/local-release.sh`（两架构发布）/ `scripts/local-release.sh <arch...>` / `scripts/local-release.sh pack [arch...]`（只打包不发布 GitHub）；
- **版本不传参**（统一读 version.sh）；发布模式要求 HEAD 恰在 `vX.Y.Z` tag 上，否则阻断（防止把 fallback 版本发布到错误 commit）；pack 模式可用开发线版本临时打包；
- 环境变量：`GH_TOKEN`（或已登录 gh CLI）、`GITHUB_REPOSITORY`（默认 insky2005/oh-my-dsh）、`IS_PRERELEASE`（默认 1=预发布）、`DSH_NPM_REGISTRY`。

## scripts/release-checksums.sh + scripts/github-publish.sh（发布）

- `release-checksums.sh [version]`：对 `dist/oh-my-dsh-<version>-<arch>.{pkg,dmg}`（arm64/x86_64，不再出 universal）写 `dist/SHA-256SUMS` 并打印 release notes（安装引导）；版本可不传（自动读 version.sh）；
- `github-publish.sh [version]`：创建/更新 GitHub Release 并上传产物；**发布统一走 curl API 路径**（暂不使用 gh CLI，gh 分支保留为自动检测兜底）；发布前校验 HEAD 恰在 vVERSION tag 上；**幂等化**（v1.12.0 起）：release 已存在（上次中断残留）则复用只 PATCH title/notes + **只补传缺失资产**（已上传的按名字跳过）+ 逐资产进度输出（`du -sh`），中断可安全重跑无需手动删半成品 release。

## CI 与测试参数（ci.yml / nightly.yml / local-ci.sh）

- **runner 统一 `macos-15`（2026-11-19）**：GitHub 于 2026-11-02 退役 `macos-14` 镜像后，`runs-on: macos-14` 的 job 在取机器阶段即被拒（annotation `The configuration 'macos-14-arm64-us-default' is not supported`，无 step、无 runner，结论显示 `cancelled`），CI / Nightly 全红；`ci.yml`（prepare / swift / build）、`nightly.yml`（smoke）、`release.yml`（prepare / build 的 arm64 + x86_64）统一改 `macos-15`，**不用 `macos-latest`**（避免漂到 `macos-26`）；构建脚本无需改动（`-target <arch>-apple-macos13` 显式交叉编译）；
- **prepare 拆分 + 超时（2026-11-19）**：`ci.yml` / `release.yml` 的 prepare job `timeout-minutes: 90`，拆成 CEF arm64 / CEF x86_64 / prefetch 三个 step（各 30 分钟）便于按 step 定位；prefetch 显式传 `DSH_NPM_REGISTRY=https://registry.npmjs.org` / `DSH_NODE_MIRROR=https://nodejs.org/dist`（美国 runner 冷缓存此前会拿 npmmirror 装整棵依赖树）；swift / build 与 nightly smoke 也加 job 超时（120 分钟）；
- **core 单测统一带超时**：`node --test --test-timeout=60000 core/tests/*.test.js`（ebac11a，2026-09-12）——`node --test` 无默认用例超时，某用例泄漏 runner/定时器会把整套**挂死**；四处同参数：`.github/workflows/ci.yml`、`.github/workflows/nightly.yml`、`scripts/local-ci.sh`、`core/package.json` 的 `test` 脚本；glob **不带引号**（bash 展开，兼容 Node 20）；
- `ci.yml` 的 swift job 依次跑终端模拟器 / terminal-panel（头部） / wiki-panel / browser-panel / **shell-config（`ShellConfig` 旧 UserDefaults 迁移）** / skills / **skills-panel（技能面板：模型 + 控制器 + 绘制回归）** / channel-panel / **dsh-rpc** / **dsh-auth-cookies（dsh 认证 cookie 清理）** / **review-panel** / **file-panel** / **projects-panel** / **injected-scripts** / **snapshot-rollback** / **snapshot-panel** 单测 + **L10n 键名 lint**（`tests/l10n/`） + 全源码 `swiftc` 编译检查（源清单经 `swift-sources.sh`），再构建 arm64 CEF 产物与 App；新增套件必须同时接进 `scripts/local-ci.sh` 与 `ci.yml`（8374736 / 407ccb1 的落地方式）；
- 平台无关逻辑的单测放 core（如审计折叠 `core/lib/review-log.js` → `core/tests/review-log.test.js`，24 用例，无 zstd 的 Node 上 4 项自动 skip），面板展示模型放 `tests/<panel>/run.sh`。

## Jenkinsfile（Jenkins 打包 + 发布）

- macOS（Apple Silicon）agent 上 `build-app.sh` + `make-pkg.sh` 打包；参数化 `DSH_ARCH`（arm64/x86_64/universal）、`PUBLISH_RELEASE`、`IS_PRERELEASE`、`DSH_CEF_VERSION`；发布优先 gh CLI、无 gh 用 curl API；
- 依赖同一 agent workspace 的 `.cache/` 跨构建保留（CEF + node/runtime 缓存复用）；token 用 Jenkins Credentials（ID = github-release-token）。
