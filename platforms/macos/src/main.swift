//
//  oh-my-dsh — Native macOS Shell for DeepSeek Harness
//
//  A pure wrapper around the `dsh web` browser UI. It does NOT modify any
//  DeepSeek Harness source code: it locates the installed `dsh` CLI, starts
//  the web server when needed, and renders the UI inside a native WKWebView
//  window. If a `dsh web` server is already running on the default port it is
//  reused instead of spawning a second one.
//
//  Build: see build-app.sh in the repository root.
//

import AppKit
import WebKit
import Foundation

// MARK: - Logging

final class AppLog {
    static let shared = AppLog()
    private let handle: FileHandle?
    private let queue = DispatchQueue(label: "dsh.app.log")

    private init() {
        let dir = NSHomeDirectory() + "/Library/Logs/oh-my-dsh"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/app.log"
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
        handle?.seekToEndOfFile()
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        timestamp = fmt
    }

    private let timestamp: ISO8601DateFormatter

    func log(_ msg: String) {
        queue.async { [handle] in
            let line = "\(self.timestamp.string(from: Date())) \(msg)\n"
            if let data = line.data(using: .utf8) { handle?.write(data) }
        }
    }
}

// MARK: - Localization (zh / en; follows the system by default)

enum L10n {
    /// The real system language, captured once at launch (memory-cached, so
    /// switching back to "System" is instant and always lands on the actual
    /// system language — never a hard-coded fallback).
    private static var capturedSystem: String?

    /// True when the user picked "Follow System" (or never chose) — i.e. no
    /// explicit shell-language choice exists.
    static var hasExplicitChoice: Bool {
        if let env = ProcessInfo.processInfo.environment["DSH_LANG"], !env.isEmpty { return true }
        if let saved = ShellConfig.shared.string(forKey: "appLanguage"), !saved.isEmpty { return true }
        return false
    }

    /// "zh" or "en". Priority: DSH_LANG env > UserDefaults "appLanguage" >
    /// captured system language.
    static var lang: String {
        let env = ProcessInfo.processInfo.environment["DSH_LANG"] ?? ""
        if !env.isEmpty { return env.hasPrefix("zh") ? "zh" : "en" }
        if let saved = ShellConfig.shared.string(forKey: "appLanguage") {
            if saved.hasPrefix("zh") { return "zh" }
            if saved.hasPrefix("en") { return "en" }
        }
        return capturedSystem ?? "en"
    }

    /// Set an explicit choice; pass nil to follow the system again. The
    /// captured system language stays cached, so "follow system" is instant.
    static func set(_ l: String?) {
        if let l = l {
            ShellConfig.shared.set(l.hasPrefix("en") ? "en" : "zh", forKey: "appLanguage")
        } else {
            ShellConfig.shared.removeObject(forKey: "appLanguage")
        }
    }
    static var isZh: Bool { lang == "zh" }

    /// Snapshot the real system language at launch. Must run before we
    /// override AppleLanguages (that override would otherwise mask the system
    /// value). Temporarily peels our own app-domain AppleLanguages override so
    /// `Locale.preferredLanguages` reports the true system language.
    static func captureSystemLang() {
        guard capturedSystem == nil else { return }
        let saved = UserDefaults.standard.array(forKey: "AppleLanguages")
        if saved != nil { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        let first = Locale.preferredLanguages.first ?? ""
        if saved != nil { UserDefaults.standard.set(saved!, forKey: "AppleLanguages") }
        capturedSystem = first.lowercased().hasPrefix("zh") ? "zh" : "en"
    }

    private static let table: [String: (zh: String, en: String)] = [
        // menu
        "menu.about": ("关于", "About"),
        "menu.hide": ("隐藏", "Hide"),
        "menu.quit": ("退出", "Quit"),
        "menu.settings": ("设置", "Settings"),
        "menu.dshSettings": ("dsh 设置", "dsh Settings"),
        "menu.file": ("文件", "File"),
        "menu.save": ("保存", "Save"),
        "menu.edit": ("编辑", "Edit"),
        "menu.view": ("视图", "View"),
        "menu.appearance": ("外观", "Appearance"),
        "menu.toggleFiles": ("显示/隐藏 文件面板", "Toggle Files Panel"),
        "menu.toggleProjects": ("显示/隐藏 项目面板", "Toggle Projects Panel"),
        "menu.toggleRequirements": ("显示/隐藏 需求池面板", "Toggle Requirements Panel"),
        "menu.toggleWorkstreams": ("显示/隐藏 事项面板", "Toggle Workstreams Panel"),
        // activity bar
        "bar.projects": ("项目", "Projects"),
        "bar.requirements": ("需求池", "Requirements"),
        "bar.workstreams": ("事项", "Workstreams"),
        "bar.preview": ("文件", "Files"),
        "bar.terminal": ("终端", "Terminal"),
        "edit.undo": ("撤销", "Undo"),
        "edit.redo": ("重做", "Redo"),
        "edit.cut": ("剪切", "Cut"),
        "edit.copy": ("复制", "Copy"),
        "edit.paste": ("粘贴", "Paste"),
        "edit.selectAll": ("全选", "Select All"),
        "menu.language": ("语言", "Language"),
        "menu.followSystem": ("系统", "System"),
        "menu.checkUpgrade": ("检查并升级 dsh…", "Check & Upgrade dsh…"),
        "menu.autoUpgrade": ("自动升级 dsh", "Auto-upgrade dsh"),
        "menu.setRegistry": ("设置 dsh registry…", "Set dsh Registry…"),
        "menu.resetRegistry": ("恢复默认 registry", "Reset Registry"),
        "menu.openLogs": ("打开日志文件夹", "Open Logs Folder"),
        "menu.openDataFolder": ("打开数据文件夹", "Open Data Folder"),
        // status
        "status.starting": ("正在启动 oh-my-dsh 服务…", "Starting oh-my-dsh service…"),
        "status.startFailed": ("无法启动 oh-my-dsh\n\n%@", "Failed to start oh-my-dsh\n\n%@"),
        "snapshot.unavailable": ("会话快照不可用（内置运行时缺失）", "Session snapshots unavailable (bundled runtime missing)"),
        // shell data layout migration (shown once, only when something moved)
        "storage.migrated.title": ("壳层数据目录已更新", "Shell data folder updated"),
        "storage.migrated.info": ("oh-my-dsh 已把壳层工作数据从 $DSH_HOME 根目录迁移到 $DSH_HOME/oh-my-dsh/（本次 %d 项）。数据未复制也未丢失；如需回退到旧版本，请看回退说明：%@", "oh-my-dsh moved its shell work data from the $DSH_HOME root into $DSH_HOME/oh-my-dsh/ (%d entries). Nothing was copied or lost; to roll back to an older version see: %@"),
        "storage.migrated.guide": ("查看回退说明", "Open Rollback Guide"),
        // isolated dsh home (~/.dsh -> ~/.oh-my-dsh) migration / restore
        "home.migrated.title": ("数据目录已隔离", "Data Directory Isolated"),
        "home.migrated.info": ("oh-my-dsh 已将 dsh 数据目录从 %@ 迁移到 %@。在终端直接运行的官方 dsh 仍使用旧目录。可在「设置 → 还原为官方数据目录…」中一键还原，或查看说明：%@", "oh-my-dsh moved the dsh data home from %@ to %@. The official dsh run from a terminal keeps using the old folder. Use Settings → Restore Official Data Directory… to restore, or see: %@"),
        "home.migrated.guide": ("查看还原说明", "Open Restore Guide"),
        "menu.restoreHome": ("还原为官方数据目录…", "Restore Official Data Directory…"),
        "menu.enableIsolatedHome": ("启用独立数据目录…", "Use Isolated Data Directory…"),
        "home.explicit.tooltip": ("已由 DSH_HOME 环境变量指定数据目录", "Data directory is pinned by the DSH_HOME environment variable"),
        "home.restore.title": ("还原数据目录", "Restore Data Directory"),
        "home.restore.confirm": ("将退出 oh-my-dsh，并把当前独立目录 %@ 迁回官方目录 %@。若官方目录已存在，会先改名备份（不覆盖）。继续？", "oh-my-dsh will quit and move the isolated directory %@ back to the official directory %@. If the official directory already exists it is renamed to a backup first (never overwritten). Continue?"),
        "home.restore.done": ("已还原到官方数据目录：%@。oh-my-dsh 下次启动将直接使用该目录。", "Restored the official data directory: %@. oh-my-dsh will use it directly on the next launch."),
        "home.restore.doneBackup": ("已还原到官方数据目录：%@。原官方目录已备份到：%@", "Restored the official data directory: %@. The previous official directory was backed up to: %@"),
        "home.restore.failed": ("还原失败（%@）。独立目录仍在 %@，官方目录 %@ 未改动；请查看日志后重试。", "Restore failed (%@). The isolated directory is still at %@ and the official directory %@ is unchanged; check the logs and retry."),
        "home.enable.title": ("启用独立数据目录", "Use Isolated Data Directory"),
        "home.enable.confirm": ("将退出 oh-my-dsh，并在下次启动时使用独立目录 %@（当前官方目录 %@ 若存在且独立目录不存在，会被迁移过去）。继续？", "oh-my-dsh will quit and use the isolated directory %@ on the next launch (if it does not exist yet, the current official directory %@ is migrated there). Continue?"),
        "home.enable.done": ("已切换为独立数据目录，下次启动生效：%@", "Switched to the isolated data directory; it takes effect on the next launch: %@"),
        "snapshot.unfinished": ("上次回退未完成（停在「%@」）", "An earlier rollback is unfinished (stuck at \"%@\")"),
        "snapshot.title": ("会话快照", "Session Snapshots"),
        "snapshot.menu": ("会话快照…", "Session Snapshots…"),
        "snapshot.col.time": ("时间", "Time"),
        "snapshot.col.reason": ("原因", "Reason"),
        "snapshot.col.from": ("当时版本 App / dsh", "App / dsh then"),
        "snapshot.col.sessions": ("会话", "Sessions"),
        "snapshot.col.size": ("大小", "Size"),
        "snapshot.col.tree": ("内置 dsh 回退", "Built-in dsh"),
        "snapshot.action.rollback": ("回退到此快照并退出…", "Roll Back and Quit…"),
        "snapshot.action.reveal": ("在 Finder 中显示", "Reveal in Finder"),
        "snapshot.action.delete": ("删除", "Delete"),
        "snapshot.action.refresh": ("刷新", "Refresh"),
        "snapshot.reason.bootstrap": ("基线（功能启用）", "Baseline (feature started)"),
        "snapshot.reason.combo-change": ("版本变化前", "Before a version change"),
        "snapshot.reason.dsh-upgrade": ("升级 dsh 前", "Before a dsh upgrade"),
        "snapshot.reason.pre-rollback": ("回退前的现场（可撤销）", "Pre-rollback state (undo)"),
        "snapshot.reason.broken": ("无法读取", "Unreadable"),
        "snapshot.tree.dataOnly": ("仅数据（不需要）", "Data only"),
        "snapshot.tree.available": ("可换回 %@", "Restore %@"),
        "snapshot.tree.missing": ("缺 %@（需联网安装）", "%@ missing (install needed)"),
        "snapshot.status.data": ("当前会话数据属于 oh-my-dsh %@ / dsh %@", "Session data belongs to oh-my-dsh %@ / dsh %@"),
        "snapshot.status.pinned": ("已固定 dsh %@（回退中）", "dsh %@ pinned (rolled back)"),
        "snapshot.status.pool": ("树池：%@", "Tree pool: %@"),
        "snapshot.delete.title": ("删除这份快照？", "Delete this snapshot?"),
        "snapshot.delete.info": ("%@\n\n删除后无法再用它回退。", "%@\n\nIt can no longer be used for a rollback."),
        "snapshot.confirm.title": ("回退到此快照并退出？", "Roll back to this snapshot and quit?"),
        "snapshot.confirm.restore": ("• 恢复 %d 条会话（并移除其新世代日志）", "• Restore %d sessions (dropping their newer-generation logs)"),
        "snapshot.confirm.quarantine": ("• 把 %d 条快照之后新建的会话移入隔离区（不删除）", "• Move %d sessions created later into quarantine (not deleted)"),
        "snapshot.confirm.tree": ("• 内置 dsh 换回 %@", "• Built-in dsh goes back to %@"),
        "snapshot.confirm.treeNone": ("• 内置 dsh 保持当前版本（只回退数据）", "• Built-in dsh stays as is (data-only rollback)"),
        "snapshot.confirm.quit": ("回退成功后应用会立即退出。", "The app quits right after a successful rollback."),
        "snapshot.rollback.done": ("已回退到 %@，应用即将退出。", "Rolled back to %@; the app will now quit."),
        "snapshot.rollback.failed": ("回退失败：%@", "Rollback failed: %@"),
        "snapshot.rollback.needsTree": ("数据已回退，但内置 dsh %@ 缺少可换回的副本：请联网后重试，或改为重装旧版 App。", "Data rolled back, but no pooled copy of dsh %@ is available: retry online, or reinstall the older app instead."),
        "status.checking": ("正在检查 dsh 更新…", "Checking for dsh updates…"),
        "status.upgrading": ("正在升级 dsh（%@ → %@）…", "Upgrading dsh (%@ → %@)…"),
        "status.downloading": ("正在下载 dsh %@…", "Downloading dsh %@…"),
        "status.applying": ("正在安装 dsh %@…", "Installing dsh %@…"),
        "status.pageLoadFailed": ("页面加载失败：%@", "Page load failed: %@"),
        "status.reconnecting": ("页面加载失败，正在重新认证并重试…", "Page load failed; re-authenticating and retrying…"),
        "menu.reloadPage": ("重新加载页面", "Reload Page"),
        // buttons
        "btn.retry": ("重试", "Retry"),
        "btn.ok": ("好", "OK"),
        "btn.save": ("保存", "Save"),
        "btn.cancel": ("取消", "Cancel"),
        "btn.download": ("下载", "Download"),
        "btn.installNow": ("立即升级", "Install & Restart"),
        "btn.later": ("稍后", "Later"),
        "btn.yes": ("是", "Yes"),
        "btn.no": ("否", "No"),
        "btn.delete": ("删除", "Delete"),
        // preview panel
        "preview.openInDefaultApp": ("在默认应用中打开", "Open in Default App"),
        "preview.openInDefaultAppHint": ("用系统默认应用打开当前文件", "Open the current file with its default app"),
        "preview.revealInFinder": ("在 Finder 中显示", "Show in Finder"),
        "preview.revealInFinderHint": ("在 Finder 中显示当前文件", "Reveal the current file in Finder"),
        "preview.closePanel": ("关闭", "Close"),
        "preview.closeTab": ("关闭页签", "Close Tab"),
        "preview.empty": ("点击对话中的文件链接，在此预览文件或文件夹", "Click a file link in the conversation to preview it here"),
        "preview.missing": ("文件不存在或无法访问：\n%@", "File not found or inaccessible:\n%@"),
        "preview.unreadable": ("无法读取文件：%@", "Cannot read file: %@"),
        "preview.tooLarge": ("文件过大，仅预览前 %d MiB，完整内容请用默认应用打开", "File too large; previewing the first %d MiB. Open with the default app for the full content."),
        "preview.name": ("名称", "Name"),
        "preview.size": ("大小", "Size"),
        "preview.modified": ("修改时间", "Modified"),
        "preview.kind": ("类型", "Kind"),
        "preview.kindUnknown": ("未知类型", "Unknown Type"),
        "preview.created": ("创建时间", "Created"),
        "preview.path": ("路径", "Path"),
        "preview.parent": ("上一级", "Parent"),
        "preview.binary": ("二进制文件，无法预览文本内容", "Binary file — text preview unavailable"),
        "preview.openProject": ("项目目录", "Project Folder"),
        "preview.openProjectHint": ("在面板中打开当前项目目录", "Open the current project folder in the panel"),
        // Files 面板：项目目录「用外部应用打开」（docs/feedback/ux-feedback.md #2）。
        "files.openWithHint": ("打开项目目录：点击选择方式（⌥点击用上次的方式）", "Open the project directory: click to choose how (⌥-click repeats the last choice)"),
        "files.openProjectButton": ("打开项目", "Open Project"),
        "files.fileMenuButton": ("打开文件", "Open File"),
        "files.fileMenuHint": ("当前文件操作：点击选择（⌥点击直接用默认应用打开）", "Current file actions: click to choose (⌥-click opens with the default app)"),
        "files.revealInFinder": ("在 Finder 中显示", "Show in Finder"),
        "files.copyPath": ("复制路径", "Copy Path"),
        "files.openWithMenu": ("用以下方式打开项目目录", "Open Project Directory With"),
        "files.openInPanel": ("在文件面板中打开", "Open in Files Panel"),
        "files.openInFinder": ("在 Finder 中打开", "Open in Finder"),
        "files.openWithOther": ("选择其它应用…", "Choose Another App…"),
        "files.openWithOtherMessage": ("选择用于打开项目目录的应用", "Choose the app to open the project directory with"),
        "files.openWithFailed": ("打开失败：%@", "Open failed: %@"),
        // Files 面板：目录树新建文件 / 文件夹 + 右键菜单（docs/feedback/ux-feedback.md #1）。
        "files.newFile": ("新建文件", "New File"),
        "files.newFolder": ("新建文件夹", "New Folder"),
        "files.newItemLocation": ("位置：%@", "Location: %@"),
        "files.newFilePlaceholder": ("文件名（含扩展名）", "File name (with extension)"),
        "files.newFolderPlaceholder": ("文件夹名", "Folder name"),
        "files.create": ("创建", "Create"),
        "files.invalidName": ("名称不能为空，也不能包含 “/”", "The name must not be empty or contain “/”"),
        "files.alreadyExists": ("同名文件或文件夹已存在：%@", "A file or folder with that name already exists: %@"),
        "files.createFailed": ("创建失败：%@", "Create failed: %@"),
        "files.revealInTree": ("在 Finder 中显示", "Show in Finder"),
        // Files 面板：目录树重命名 / 删除（#1 后续）。
        "files.rename": ("重命名", "Rename"),
        "files.renameAction": ("重命名", "Rename"),
        "files.renameFailed": ("重命名失败：%@", "Rename failed: %@"),
        "files.delete": ("删除", "Delete"),
        "files.deleteAction": ("移到废纸篓", "Move to Trash"),
        "files.deleteFileMessage": ("将「%@」移到废纸篓？", "Move “%@” to the Trash?"),
        "files.deleteFolderMessage": ("将文件夹「%@」及其内容移到废纸篓？", "Move the folder “%@” and its contents to the Trash?"),
        "files.deleteFailed": ("删除失败：%@", "Delete failed: %@"),
        // Files 面板：目录树右键「添加到对话」（把文件/文件夹作为 @ 引用插入 dsh web 输入框）。
        "files.addToConversation": ("添加到对话", "Add to Conversation"),
        "files.addToConversationNoSession": ("请先在对话中打开一个会话，再添加文件引用",
                                             "Open a session in the conversation, then add a file reference"),
        "files.addToConversationFailed": ("添加引用失败：%@", "Could not add the reference: %@"),
        "preview.pickFolderMessage": ("无法自动定位项目目录，请选择要浏览的文件夹", "Could not locate the project folder automatically — choose a folder to browse"),
        "preview.pickFolderOpen": ("打开", "Open"),
        "preview.saveHint": ("保存当前文件", "Save the current file"),
        "preview.imageZoomHint": ("⌘+ / ⌘− 缩放，⌘0 或双击适应窗口，拖拽平移", "⌘+/⌘− to zoom, ⌘0 or double-click to fit, drag to pan"),
        "preview.saveFailed": ("保存失败：%@", "Save failed: %@"),
        "preview.unsavedTitle": ("有未保存的修改", "Unsaved Changes"),
        "preview.switchUnsavedMessage": ("切换工作区会关闭以下文件，其中有未保存的修改：\n%@", "Switching workspace closes these files; some have unsaved changes:\n%@"),
        "preview.closeUnsavedMessage": ("关闭会丢失以下文件的未保存修改：\n%@", "Closing will discard unsaved changes in:\n%@"),
        "preview.switchSave": ("保存并切换", "Save and Switch"),
        "preview.closeSave": ("保存并关闭", "Save and Close"),
        "preview.discard": ("不保存", "Don't Save"),
        // terminal panel
        "menu.toggleTerminal": ("显示/隐藏 终端面板", "Toggle Terminal Panel"),
        "terminal.title": ("终端", "Terminal"),
        "terminal.new": ("新建终端", "New Terminal"),
        "terminal.newHint": ("新建一个终端会话", "Start a new terminal session"),
        "terminal.closeTab": ("关闭终端", "Close Terminal"),
        "terminal.empty": ("点击 + 新建一个终端", "Click + to start a new terminal"),
        "terminal.sessionEnded": ("会话已结束（exit %d）", "Session ended (exit %d)"),
        "terminal.restart": ("重启", "Restart"),
        // wiki panel (Repo Wiki)
        "menu.toggleWiki": ("显示/隐藏 知识库面板", "Toggle Wiki Panel"),
        "bar.wiki": ("知识库", "Wiki"),        "wiki.title": ("知识库", "Wiki"),
        "wiki.generateHint": ("生成或更新知识库", "Generate or update the wiki"),
        "wiki.empty": ("仓库尚无知识库\n点击右上角 + 生成", "No wiki yet\nClick + to generate"),
        "wiki.generating": ("正在生成知识库…", "Generating wiki…"),
        "wiki.generatingElapsed": ("生成中… %d 秒", "Generating… %ds"),
        "wiki.generatingOther": ("正在为「%@」生成知识库…", "Generating wiki for %@…"),
        "wiki.failed": ("生成失败（详见日志）", "Generation failed (see log)"),
        "wiki.needServer": ("服务未就绪", "Service not ready"),
        "wiki.info": ("%d 页 · 过期 %d · 手动 %d", "%d pages · %d stale · %d manual"),
        "wiki.searchPlaceholder": ("搜索页面标题…", "Search page titles…"),
        "wiki.backlinks": ("反向链接", "Backlinks"),
        "wiki.settingsAuto": ("自动更新知识库", "Auto-update Wiki"),
        // 终端：选中即复制（docs/feedback/ux-feedback.md #4）。
        "settings.terminalAutoCopy": ("终端：选中文本即复制", "Terminal: copy on select"),
        "wiki.settingsRegister": ("写入 AGENTS.md 注册块", "Register in AGENTS.md"),
        "wiki.settingsRoot": ("知识库根目录", "Wiki Root"),
        "wiki.settingsRootInRepo": ("仓库内 .dsh/wiki", "In-repo .dsh/wiki"),
        "wiki.settingsRootHome": ("DSH_HOME 私有", "DSH_HOME private"),
        // wiki auto-update prompts
        "wiki.autoPromptTitle": ("开启自动更新知识库？", "Enable auto-updating the wiki?"),
        "wiki.autoPromptInfo": ("代码变更后（≥3 页可能过期且 index 超过 1 小时）会自动增量更新知识库，每小时最多一次，消耗少量 token。也可随时在「设置」菜单中调整。",
                                "After code changes (≥3 possibly stale pages and an index older than 1h) the wiki updates itself incrementally, at most hourly, at a small token cost. Adjust anytime in the Settings menu."),
        "wiki.autoPromptEnable": ("开启", "Enable"),
        "wiki.autoPromptLater": ("暂不", "Not now"),
        "wiki.updatePromptTitle": ("更新知识库？", "Update the wiki?"),
        "wiki.updatePromptInfo": ("检测到 %d 个页面可能过期。是否现在增量更新知识库？",
                                  "Detected %d possibly stale pages. Update the wiki now?"),
        "wiki.updateNow": ("更新", "Update"),
        "wiki.updateLater": ("稍后", "Later"),
        // alerts
        "alert.cannotUpgrade": ("无法升级", "Cannot Upgrade"),
        "alert.noRuntime": ("未找到内置 dsh 运行时（runtime/dsh + runtime/npm）。",
                            "Bundled dsh runtime not found (runtime/dsh + runtime/npm)."),
        "alert.dshUpgrade": ("dsh 升级", "dsh Upgrade"),
        "alert.upgradeFailed": ("升级失败", "Upgrade Failed"),
        "alert.upToDate": ("dsh 已是最新版本：%@", "dsh is up to date: %@"),
        "alert.upgraded": ("dsh 已升级：%@ → %@", "dsh upgraded: %@ → %@"),
        // stepwise / staged upgrade prompts
        "alert.upgradeAvailable": ("发现 dsh 新版本：%@（下一步）", "dsh update available: %@ (next step)"),
        "alert.upgradeAvailableInfo": ("当前版本：%@\n可升级到：%@\n\n下载后仍会二次确认，才真正替换运行版本。",
                                       "Current: %@\nNext step: %@\n\nAfter downloading you confirm again before it replaces the running dsh."),
        "alert.downloadDone": ("dsh %@ 已下载完成", "dsh %@ is ready"),
        "alert.downloadDoneInfo": ("已下载到本地缓存，尚未改动运行中的 dsh。\n是否立即升级并重启服务？",
                                   "Downloaded to the local cache; the running dsh is unchanged.\nInstall and restart now?"),
        "alert.downloadFailed": ("下载失败", "Download Failed"),
        "alert.downloadCancelled": ("已取消下载", "Download Cancelled"),
        "alert.upgradeInProgress": ("已有升级流程正在进行，请稍候", "An upgrade is already in progress — please wait"),
        "alert.rolledBack": ("升级失败，已自动回滚到 %@。\n\n%@", "Upgrade failed; rolled back to %@.\n\n%@"),
        "err.prefetchFailed": ("下载 dsh 失败（%@）", "Failed to download dsh (%@)"),
        "alert.noVersionInfo": ("无法获取 dsh 版本信息（registry：%@）",
                                "Cannot fetch dsh version info (registry: %@)"),
        "alert.setRegistryTitle": ("设置 dsh registry", "Set dsh Registry"),
        "alert.setRegistryInfo": ("用于检查与升级 dsh 的 npm registry。\n当前：%@",
                                  "npm registry used to check & upgrade dsh.\nCurrent: %@"),
        // about
        "about.version": ("版本 %@（%@）", "Version %@ (%@)"),
        "about.credits": ("原生壳封装 dsh web，不改动任何 DeepSeek Harness 源码。\n\n"
                          + "dsh 版本：%@（%@）\nNode: %@ (%@)\ndsh registry：%@",
                          "A native shell around dsh web; no DeepSeek Harness source is modified.\n\n"
                          + "dsh: %@ (%@)\nNode: %@ (%@)\ndsh registry: %@"),
        // settings window
        "settings.openMenu": ("设置…", "Settings…"),
        "settings.title": ("设置", "Settings"),
        "settings.language": ("语言", "Language"),
        "settings.followSystem": ("跟随系统", "Follow System"),
        "settings.registry": ("Registry", "Registry"),
        "settings.registryHint": ("当前生效：%@", "Effective: %@"),
        "settings.registryEnvOverride": ("检测到 DSH_REGISTRY 环境变量，当前生效：%@（此处保存的值仍会被保留）",
                                         "DSH_REGISTRY env detected — effective: %@ (a saved value below is kept)"),
        "settings.upgrade": ("升级", "Upgrade"),
        "settings.dshVersion": ("dsh 版本：%@", "dsh version: %@"),
        "settings.appearance": ("主题", "Appearance"),
        "settings.appearanceLight": ("浅色", "Light"),
        "settings.appearanceDark": ("深色", "Dark"),
        "settings.appearanceSystem": ("系统", "System"),
        "settings.shortcuts": ("快捷键", "Shortcuts"),
        // first-run onboarding
        "onboarding.title": ("欢迎使用 oh-my-dsh", "Welcome to oh-my-dsh"),
        "onboarding.points": ("• 内置 Node 与 dsh 运行时，开箱即用，无需安装\n"
                              + "• 首次启动自动复用或拉起 dsh web（127.0.0.1:3080）\n"
                              + "• 右侧活动栏：预览 / 终端 / 知识库面板\n"
                              + "• 设置菜单可切换语言、registry、升级策略与主题",
                              "• Bundled Node + dsh runtime — nothing to install\n"
                              + "• On launch, reuses or starts dsh web (127.0.0.1:3080)\n"
                              + "• Right activity bar: Preview / Terminal / Wiki panels\n"
                              + "• Settings menu switches language, registry, upgrade policy and theme"),
        "onboarding.getStarted": ("开始使用", "Get Started"),
        "onboarding.learnMore": ("了解更多", "Learn More"),
        // runtime facts (About)
        "fact.bundled": ("内置（Contents/Resources/runtime）", "bundled (Contents/Resources/runtime)"),
        "fact.system": ("系统安装", "system"),
        "fact.unknown": ("未知", "unknown"),
        // server errors (shown in the status overlay / error alert)
        "err.noNode": ("找不到 node（可设置 DSH_NODE 环境变量指向 node 可执行文件）",
                       "Node not found (set DSH_NODE to the node executable)"),
        "err.noDSH": ("找不到 dsh CLI（可设置 DSH_CLI 环境变量指向 @deepseek-ai/dsh 的 lib/bin.js）",
                      "dsh CLI not found (set DSH_CLI to @deepseek-ai/dsh's lib/bin.js)"),
        "err.spawnFailed": ("启动 dsh web 失败：%@", "Failed to start dsh web: %@"),
        "err.exited": ("dsh web 进程意外退出。日志末尾：\n%@", "dsh web exited unexpectedly. Log tail:\n%@"),
        "err.timeout": ("等待 dsh web 启动超时（90 秒）。日志：%@",
                        "Timed out waiting for dsh web (90s). Log: %@"),
        "err.upgradeFailed": ("dsh 升级失败（exit %d）：\n%@", "dsh upgrade failed (exit %d):\n%@"),
        "err.noVersionAfterUpgrade": ("升级后无法读取 dsh 版本", "Cannot read dsh version after upgrade"),
        // IssueRunner task panel
        "bar.tasks": ("任务", "Tasks"),
        "menu.toggleTasks": ("显示/隐藏 任务面板", "Toggle Tasks Panel"),
        // browser panel
        "menu.toggleBrowser": ("显示/隐藏 浏览器面板", "Toggle Browser Panel"),
        "bar.channel": ("通道", "Channel"),
        "menu.toggleChannel": ("显示/隐藏 通道面板", "Toggle Channel Panel"),
        // review panel — read-only change audit (name fixed: 审查 / Review)
        "bar.review": ("审查", "Review"),
        "menu.toggleReview": ("显示/隐藏 审查面板", "Toggle Review Panel"),
        "menu.toggleSkills": ("显示/隐藏 技能面板", "Toggle Skills Panel"),
        "bar.skills": ("技能", "Skills"),
        // skills panel
        "skills.title": ("技能", "Skills"),
        "skills.hide": ("隐藏面板", "Hide Panel"),
        "skills.refresh": ("刷新", "Refresh"),
        "skills.tab.installed": ("已安装", "Installed"),
        "skills.tab.available": ("可安装", "Available"),
        "skills.searchInstalled": ("搜索已安装技能", "Search installed skills"),
        "skills.search": ("搜索技能（至少 2 个字符）", "Search skills (min 2 chars)"),
        "skills.searchAction": ("搜索", "Search"),
        "skills.catalogAction": ("清单", "Catalog"),
        "skills.loading": ("加载中…", "Loading…"),
        "skills.catalogLoaded": ("清单已加载", "Catalog loaded"),
        "skills.searchDone": ("搜索完成", "Search complete"),
        "skills.found": ("已发现 %d 个技能", "Found %d skills"),
        "skills.install": ("安装", "Install"),
        "skills.installing": ("安装中…", "Installing…"),
        "skills.installedOk": ("安装完成", "Installed"),
        "skills.remove": ("移除", "Remove"),
        "skills.removeConfirm": ("确认移除该技能？目录会被删除。", "Remove this skill? Its directory is deleted."),
        "skills.removedOk": ("已移除", "Removed"),
        "skills.overwrite": ("覆盖", "Overwrite"),
        "skills.overwriteConfirm": ("目标已存在，是否覆盖？", "Target exists — overwrite?"),
        "skills.detail": ("详情", "Details"),
        "skills.reveal": ("在 Finder 中显示", "Reveal in Finder"),
        "skills.copyPath": ("复制路径", "Copy Path"),
        "skills.ok": ("好", "OK"),
        "skills.cancel": ("取消", "Cancel"),
        "skills.saved": ("已保存", "Saved"),
        "skills.fromAddress": ("从地址安装…", "Install from Address…"),
        "skills.addressHint": ("支持 owner/repo、owner/repo@skill、GitHub/GitLab 地址、well-known 地址与本地路径", "owner/repo, owner/repo@skill, GitHub/GitLab URLs, well-known URLs and local paths"),
        "skills.warnPermissions": ("技能以完整代理权限运行，安装前请审阅其内容。", "Skills run with full agent permissions — review them before installing."),
        "skills.import": ("手动导入…", "Import…"),
        "skills.importHint": ("选择一个技能目录（含 SKILL.md）或单个 SKILL.md 文件", "Pick a skill folder (with SKILL.md) or a single SKILL.md"),
        "skills.manageRegistry": ("管理 registry…", "Manage Registries…"),
        "skills.addRegistry": ("添加", "Add"),
        "skills.popular": ("热门 · 按安装量", "Popular · by installs"),
        "skills.cardHint": ("点击卡片查看详情（系统浏览器）· 鼠标移入显示安装按钮", "Click the card for details (system browser) · hover to install"),
        "skills.registry.popularQueries": ("默认热门查询", "Popular queries"),
        "skills.noCatalogHint": ("该 registry 未配置清单来源：请按关键字搜索，或添加一个可列出清单的 registry（owner/repo 或 well-known 地址）。", "This registry has no catalog source: search by keyword, or add one (owner/repo or well-known URL)."),
        "skills.empty.installed": ("未找到技能", "No skills found"),
        "skills.empty.results": ("暂无结果", "No results"),
        "skills.target.user": ("用户级", "User"),
        "skills.target.project": ("项目级", "Project"),
        "skills.toggle.userInvocable": ("用户可调用", "User-invocable"),
        "skills.toggle.modelInvocable": ("模型可调用", "Model-invocable"),
        "skills.toggle.hintKey": ("写入 SKILL.md 的 user-invocable / disable-model-invocation", "Writes user-invocable / disable-model-invocation into SKILL.md"),
        "skills.badge.builtin": ("内置", "Built-in"),
        "skills.badge.user": ("用户级", "User"),
        "skills.badge.shared": ("共享级", "Shared"),
        "skills.badge.project": ("项目级", "Project"),
        "skills.badge.shadowed": ("被遮蔽", "Shadowed"),
        "skills.filter.all": ("全部", "All"),
        "skills.builtinLocked": ("内置技能由 App 维护，不可修改", "Built-in skill, maintained by the app — read-only"),
        "skills.sharedManaged": ("共享级技能由外部工具管理，不在此移除", "Shared-level skill, owned by external tools — not removed here"),
        "skills.detail.name": ("名称", "Name"),
        "skills.detail.level": ("级别", "Level"),
        "skills.detail.root": ("根目录", "Root"),
        "skills.detail.path": ("文件", "File"),
        "skills.detail.files": ("文件数", "Files"),
        "skills.detail.source": ("来源", "Source"),
        "skills.detail.installedAt": ("安装时间", "Installed"),
        "skills.registry.title": ("registry 管理", "Registries"),
        "skills.registry.back": ("返回", "Back"),
        "skills.registry.enabled": ("启用", "Enabled"),
        "skills.registry.empty": ("暂无 registry", "No registries yet"),
        "skills.registry.added": ("registry 已添加", "Registry added"),
        "skills.registry.name": ("名称", "Name"),
        "skills.registry.address": ("地址（owner/repo 或 URL）", "Address (owner/repo or URL)"),
        "skills.registry.delete": ("删除", "Delete"),
        "skills.registry.note": ("owner/repo 或 GitHub 地址 → 列出该仓库的技能清单；well-known 地址 → 读取 /.well-known/skills/index.json；其他 URL → 视为 skills.sh 兼容的搜索接口。", "owner/repo or a GitHub URL lists that repo's skills; a well-known URL reads /.well-known/skills/index.json; any other URL is treated as a skills.sh-compatible search endpoint."),
        "skills.registry.catalogNone": ("仅搜索", "Search only"),
        "skills.registry.catalogWellKnown": ("well-known 清单", "well-known catalog"),
        "skills.registry.catalogGitHub": ("GitHub 仓库清单", "GitHub repo catalog"),
        "skills.root.userDsh": ("用户级（$DSH_HOME/skills）", "User ($DSH_HOME/skills)"),
        "skills.root.userAgents": ("共享级（~/.agents/skills）", "Shared (~/.agents/skills)"),
        "skills.root.projectDsh": ("项目级（.dsh/skills）", "Project (.dsh/skills)"),
        "skills.root.projectAgents": ("项目级（.agents/skills）", "Project (.agents/skills)"),
        "skills.err.unsupportedAddress": ("无法识别的地址", "Unrecognized address"),
        "skills.err.unsupportedTarget": ("该级别不支持安装或写入", "This level cannot be installed into"),
        "skills.err.insecureURL": ("仅支持 https 地址", "Only https URLs are allowed"),
        "skills.err.noSkillsFound": ("未找到有效技能（需要含 name 与 description 的 SKILL.md）", "No valid skill found (needs a SKILL.md with name and description)"),
        "skills.err.invalidName": ("技能名不合规（仅小写字母、数字与连字符）", "Invalid skill name (lowercase letters, digits and hyphens only)"),
        "skills.err.missingFrontmatter": ("SKILL.md 缺少合法 frontmatter", "SKILL.md has no valid frontmatter"),
        "skills.err.targetExists": ("目标已存在", "Target already exists"),
        "skills.err.builtinProtected": ("不能覆盖内置技能（请改名或换目标级别）", "A built-in skill cannot be overwritten (rename it or change the target level)"),
        "skills.err.builtinReadOnly": ("内置技能不可修改", "Built-in skills are read-only"),
        "skills.err.sharedNotRemovable": ("共享级技能请用外部工具管理", "Manage shared-level skills with their own tool"),
        "skills.err.gitUnavailable": ("git 不可用", "git is unavailable"),
        "skills.err.unsafePath": ("不安全的文件路径", "Unsafe file path"),
        "skills.err.queryTooShort": ("请输入至少 2 个字符", "Type at least 2 characters"),
        "skills.err.noCatalog": ("该 registry 未配置清单来源", "This registry has no catalog source"),
        "skills.err.network": ("网络请求失败", "Network request failed"),
        "skills.err.io": ("文件操作失败", "File operation failed"),
        "review.title": ("审查", "Review"),
        "review.refresh": ("重新读取", "Reload"),
        "review.expandAll": ("全部展开", "Expand All"),
        "review.collapseAll": ("全部收起", "Collapse All"),
        "review.suspectOnly": ("只看可疑命令", "Suspect only"),
        "review.loading": ("读取会话日志…", "Reading session logs…"),
        "review.reading": ("读取中…", "reading…"),
        "review.empty": ("该会话没有记录到文件变更", "No file changes recorded in this session"),
        "review.noSessions": ("当前工作区没有会话日志", "No session logs for this workspace"),
        "review.noWorkspace": ("未定位到工作区", "No workspace resolved"),
        "review.loadFailed": ("读取失败（详见应用日志）", "Read failed (see the app log)"),
        "review.summarySessions": ("会话", "sessions"),
        "review.summaryTurns": ("对话", "turns"),
        "review.filesShort": ("文件", "files"),
        "review.turn": ("对话", "Turn"),
        "review.turnUnknown": ("未标注轮次", "Unnumbered"),
        "review.subagent": ("子代理", "subagent"),
        "review.untitled": ("新会话", "New Session"),
        "review.activeElsewhere": ("跟随的会话不在本工作区", "followed session is in another workspace"),
        "review.nested": ("嵌套", "nested"),
        "review.nestedCall": ("嵌套调用", "nested call"),
        "review.suspect": ("可能写文件", "may write"),
        "review.suspectShort": ("shell 可疑", "suspect shell"),
        "review.shell": ("shell", "shell"),
        "review.other": ("其它", "other"),
        "review.error": ("失败", "failed"),
        "review.cat.diff": ("已应用", "applied"),
        "review.cat.args": ("参数还原", "from args"),
        "review.cat.content": ("全文写入", "full content"),
        "review.cat.create": ("新建", "created"),
        "review.failedHeader": ("失败的调用（未改动）", "Failed calls (not applied)"),
        "review.bashHeader": ("shell 命令（无前后内容记录）", "Shell commands (no before/after record)"),
        "review.unstructuredNote": ("shell 直改不经结构化记录，需人工核对", "shell writes bypass structured records — verify manually"),
        "review.moreLines": ("…还有 %d 行", "…%d more lines"),
        "channel.title": ("通道", "Channel"),
        "channel.add": ("新增通道", "Add Channel"),
        "channel.refresh": ("刷新", "Refresh"),
        "channel.global": ("全局通道", "Global Channels"),
        "channel.refs": ("本项目引用", "Project Refs"),
        "channel.workspace": ("工作区:", "Workspace:"),
        "channel.noWorkspace": ("当前工作区未知（未绑定项目）", "Current workspace unknown"),
        "channel.addTitle": ("新增通道", "Add Channel"),
        "channel.addInfo": ("命名并选择平台。连接参数（登录态/凭据）在接入时配置。", "Name the channel and pick a platform. Connection parameters (login/credentials) are configured on connect."),
        "channel.namePlaceholder": ("通道名称", "Channel name"),
        "channel.login": ("扫码登录", "Scan to Login"),
        "channel.loggingIn": ("正在登录通道：", "Logging in channel: "),
        "channel.loginDone": ("登录成功（token 已保存）", "Logged in (token saved)"),
        "channel.loginFailed": ("登录失败或已取消", "Login failed or cancelled"),
        "channel.noLoginRunner": ("无法启动登录（核心不可用）", "Cannot start login (core unavailable)"),
        "channel.onboardingTitle": ("接入一个通道", "Connect a Channel"),
        "channel.onboardingHint": ("选择一个平台开始配置。未配置时，来自客户端的消息无法路由。", "Pick a platform to start. Until configured, incoming messages cannot be routed."),
        "channel.card.weixin": ("微信 ClawBot", "WeChat ClawBot"),
        "channel.card.weixinDesc": ("通过微信个人号收发消息（官方 iLink 协议）", "Send & receive via WeChat (official iLink)"),
        "channel.card.dingtalk": ("钉钉", "DingTalk"),
        "channel.card.dingtalkDesc": ("钉钉机器人 Stream 连接（扫码创建应用）", "DingTalk bot via Stream (QR app registration)"),
        "channel.card.feishu": ("飞书", "Feishu"),
        "channel.card.feishuDesc": ("飞书机器人事件订阅（待实现）", "Feishu bot events (planned)"),
        "channel.card.open": ("开始配置", "Configure"),
        "channel.wizard.promptTitle": ("打开微信，准备扫码", "Open WeChat, ready to scan"),
        "channel.wizard.promptInfo": ("下一步将打开登录二维码。请用手机微信扫码并确认，以绑定此通道。", "Next opens the login QR. Scan it with WeChat to bind this channel."),
        "channel.wizard.continue": ("继续", "Continue"),
        "channel.wizard.scanning": ("等待扫码…（二维码已在新标签页打开）", "Waiting for scan… (QR opened in a new tab)"),
        "channel.wizard.done": ("绑定成功 ✅", "Bound successfully ✅"),
        "channel.wizard.promptTitle.dingtalk": ("打开钉钉，准备扫码", "Open DingTalk, ready to scan"),
        "channel.wizard.promptInfo.dingtalk": ("下一步将打开登录二维码。请用手机钉钉扫码，以创建钉钉应用并绑定此通道。", "Next opens the login QR. Scan it with DingTalk to create the app and bind this channel."),
        "channel.state.unconfigured": ("未配置", "Not configured"),
        "channel.state.connected": ("已连接", "Connected"),
        "channel.state.connecting": ("连接中", "Connecting"),
        "channel.state.reconnecting": ("重连中", "Reconnecting"),
        "channel.state.authExpired": ("鉴权失效，请重新登录", "Auth expired, re-login required"),
        "channel.state.disconnected": ("未连接", "Disconnected"),
        "channel.unbind": ("解绑", "Unbind"),
        "channel.unbind.confirmTitle": ("解绑该通道？", "Unbind this channel?"),
        "channel.unbind.confirmBody": ("将清空该通道的连接配置与本地数据，且停止其运行中的监听进程。", "This will clear the channel's connection config and local data, and stop its running listener."),
        "channel.bind.bound": ("已绑定管理员", "Owner bound"),
        "channel.bind.hint": ("绑定口令：%@（请在钉钉发送 /bind %@）", "Bind code: %@ (send /bind %@ in DingTalk)"),
        "channel.wizard.openLink": ("在浏览器中打开（无需扫码）", "Open in browser (no scan needed)"),
        "channel.wizard.robotNameHint": ("扫码或打开链接，创建 DeepSeek Harness 钉钉机器人", "Scan the QR or open the link to create the DeepSeek Harness DingTalk robot"),
        "channel.wizard.bindCode": ("请在钉钉发送 /bind %@ 完成管理员绑定", "Send /bind %@ in DingTalk to bind the owner"),
        "channel.wizard.bindCodePending": ("绑定口令稍后显示在通道卡片", "The bind code will appear on the channel card"),
        "channel.wizard.bindCodePrompt": ("在钉钉私聊发送此口令，完成管理员绑定", "Send this in a DingTalk direct message to bind the owner"),
        "channel.wizard.copyBind": ("复制", "Copy"),
        "channel.wizard.recoverInfo": ("该通道应用已创建，请在钉钉发送下方口令完成管理员绑定", "This channel's app is created; send the code below in DingTalk to bind the owner"),
        "channel.wizard.relogin": ("重新登录", "Re-login"),
        "channel.wizard.weixinConfigured": ("该通道已配置，可重新扫码登录以刷新凭据。", "This channel is configured; re-scan to refresh credentials."),
        "channel.wizard.back": ("返回", "Back"),
        "channel.globalConfig": ("全局配置", "Global Config"),
        "channel.projectAvailable": ("当前项目可用通道", "Available Channels"),
        "channel.noAvailable": ("暂无可用通道（先完成全局配置）", "No available channels (configure globally first)"),
        "channel.enabled": ("已开启", "On"),
        "channel.disabled": ("已关闭", "Off"),
        "channel.sessions": ("会话", "Sessions"),
        "channel.noSessions": ("暂无会话", "No sessions yet"),
        "channel.noMessages": ("暂无消息", "No messages yet"),
        "channel.notEnabledInProject": ("当前项目已禁用", "Disabled in this project"),
        "channel.done": ("完成", "Done"),
        "bar.browser": ("浏览器", "Browser"),
        "browser.title": ("浏览器", "Browser"),
        "browser.openInSystem": ("在系统浏览器中打开", "Open in System Browser"),
        "browser.devTools": ("在浏览器中打开 DevTools", "Open DevTools in Browser"),
        "browser.copyURL": ("复制 URL", "Copy URL"),
                "browser.back": ("后退", "Back"),
        "browser.forward": ("前进", "Forward"),
        "browser.reload": ("刷新", "Reload"),
        "browser.addressPlaceholder": ("输入网址…", "Enter URL…"),
        "browser.go": ("前往", "Go"),
        "browser.newTabHint": ("新建标签页", "New Tab"),
        "browser.closeTab": ("关闭标签页", "Close Tab"),
        "browser.empty": ("点击 + 新建标签页", "Click + to start a new tab"),
                                        "tasks.title": ("任务", "Tasks"),
        "tasks.configHint": ("配置 GitHub Token", "Configure GitHub Token"),
        "tasks.refreshHint": ("刷新 Issues", "Refresh Issues"),
        "tasks.runAllHint": ("全部处理：把还在等着的任务排队跑起来（串行）", "Process all: queue up everything that is waiting and start it (one at a time)"),
        "tasks.runAllNone": ("没有待处理的任务", "Nothing is waiting"),
        "tasks.runAllInfo": ("%d 个任务各自一个队列与一条分支，串行执行（同一时刻只有一个在跑）。", "%d task(s) — each in its own queue and branch, run one after another (one at a time)."),
        "tasks.runAllInfoNoGit": ("%d 个任务各自一个队列，串行执行（同一时刻只有一个在跑）；当前目录不是 git 仓库：不切分支、也不开 PR。", "%d task(s) — each in its own queue, run one after another (one at a time). This directory is not a git repository: no branch switching and no PRs."),
        "tasks.runAllInfoWithPR": ("队列跑完时会从它自己的分支开一个 PR。", "Each queue opens a PR from its own branch when it finishes."),
        "tasks.runAllInfoNoPR": ("当前工作区不是 GitHub 仓库：只切分支，不开 PR。", "Not a GitHub repo: branches only, no PRs."),
        "tasks.runAllTitle": ("把 %d 个待处理任务都跑起来？", "Start all %d waiting tasks?"),
        "tasks.runAllConfirm": ("全部处理", "Process All"),
        "tasks.runAllStarted": ("已排队 %d 个任务（各自一个队列与分支，串行执行）", "Queued %d task(s) — each in its own queue and branch, run one after another"),
        "tasks.noRepo": ("当前工作区不是 GitHub 仓库", "Current workspace is not a GitHub repo"),
        "tasks.loading": ("加载 Issues…", "Loading issues…"),
        "tasks.loadFailed": ("加载 Issues 失败（网络/限流/Token？）", "Failed to load issues (network/rate-limit/token?)"),
        "tasks.running": ("正在处理 #%d…", "Processing #%d…"),
        "tasks.errBranch": ("切换/创建分支失败（分支已存在或被占用？）", "Failed to create/checkout branch (exists or busy?)"),
        "tasks.errSession": ("创建 dsh 会话失败", "Failed to create dsh session"),
        "tasks.errPrompt": ("向会话发送任务失败", "Failed to prompt the session"),
        "tasks.errTimeout": ("任务超时（30 分钟）", "Task timed out (30 minutes)"),
        "tasks.errUnknown": ("未知原因", "unknown reason"),
        "tasks.errNoPush": ("代理没有把分支 push 到远端，这个队列开不出 PR（重试一次，或把队列的「自动开 PR」关掉）", "The agent did not push the branch, so this queue cannot open its PR (retry, or turn the queue's auto-PR off)"),
        "tasks.errSessionGone": ("任务的会话已经不在 dsh 里了（被删掉，或 dsh 重启过）——没人知道它做到哪一步", "The task's session is gone from dsh (deleted, or dsh was restarted) — nobody can say how far the work got"),
        "tasks.errPR": ("上一次开 PR 没有成功（会话结束了却没给出 PR 链接）——点这里再开一次；详情看那个会话与日志", "The last PR attempt produced nothing (the session ended without a PR URL) — click to try again; see that session and the log"),
        "tasks.errName": ("任务标题不能为空", "A task title is required"),
        "tasks.errInterrupted": ("上次运行被中断（会话已随 App 退出结束）", "Interrupted: the session ended with the app"),
        "tasks.errUnverified": ("会话结束了，但最后的汇报没有本次完成标记——无法确认任务真的做完（可能是断网或被打断）。请核对改动后再继续", "The session ended without this run's completion marker, so the task cannot be confirmed complete (it may have been interrupted). Review the changes before continuing"),
        "tasks.errNoCommit": ("会话结束了，但这条任务被判定为「应产出提交」，而分支上没有新提交、工作区也没有改动——agent 很可能什么都没干就结束了。请核对后再决定「重试」或「标记完成」", "The session ended, but this task was expected to produce a commit and the branch has no new commit and the worktree has no changes — the agent may have done nothing at all. Review the work, then retry or mark it complete"),
        "tasks.errNotGit": ("当前工作区不是 git 仓库：切不到队列的分支（点卡片上的「不切分支并重试」，或清空该队列的分支即可运行）", "This workspace is not a git repository, so the queue's branch cannot be checked out — use “Retry without a branch” on the card, or clear the queue's branch"),
        "tasks.errDirtyTree": ("工作区有未提交改动，已停止切换分支（请先 commit 或 stash）", "The worktree has uncommitted changes; branch switching stopped (commit or stash first)"),
        "tasks.errRepoDirty": ("多仓库预检未通过：仓库 %@ 有未提交改动（尚未切换任何仓库，请先 commit 或 stash）", "Multi-repo pre-flight failed: repo %@ has uncommitted changes (nothing was switched yet — commit or stash first)"),
        "tasks.errRepoNoBase": ("多仓库预检未通过：仓库 %@ 的基线分支解析不出来（本地与远端追踪都没有，请先 fetch 或确认分支名）", "Multi-repo pre-flight failed: repo %@ has no resolvable base branch (neither local nor remote-tracking — fetch, or check the branch name)"),
        "tasks.errRepoBranch": ("多仓库切分支失败：%@；已切换的仓库不会回滚", "Multi-repo branch entry failed: %@; repositories already switched are not rolled back"),
        "tasks.errPull": ("拉取基线分支失败（网络不通或分支已分叉？）", "Failed to pull the base branch (no network, or the branch diverged?)"),
        "tasks.errPullNoUpstream": ("基线分支拉不下来（常见于本地分支没有 upstream，或远端没有同名分支）：%@。这是环境问题、可自愈：执行 git fetch，并以 <remote>/<base> 作为比较基线后重试即可", "Could not fast-forward the base branch (usually the local branch has no upstream, or the remote has no such branch): %@. This is environmental and self-healing: run git fetch, use <remote>/<base> as the comparison baseline, then retry"),
        "tasks.errGitStatus": ("读取工作区状态失败（git status 出错）：%@。修好仓库后重试；此前这种失败会被误报成「工作区有未提交改动」", "Failed to read the worktree status (git status errored): %@. Fix the repository and retry; this used to be misreported as uncommitted changes"),
        "tasks.configTitle": ("GitHub Token", "GitHub Token"),
        "tasks.configInfo": ("GitHub token（只写文件：~/.dsh/oh-my-dsh/tokens/<owner>-<repo>；chmod 600，App 与外部工具共用）。没有 GitHub 远端的仓库不显示此配置，也不会写通用文件。解析顺序：文件专属 → 文件通用；不再读取 macOS 钥匙串。仅用于拉取 issues、创建 PR、评论关闭 issue；公开仓库可留空。", "GitHub token (written to a FILE only: ~/.dsh/oh-my-dsh/tokens/<owner>-<repo>; chmod 600, shared with external tools). Repositories without a GitHub remote do not show this setting and never write the generic file. Resolution: per-repo file → generic file; the macOS Keychain is no longer read. Used only to fetch issues, create PRs, comment & close issues; public repos may leave empty."),
        "tasks.tokenPlaceholder": ("ghp_xxx（可选）", "ghp_xxx (optional)"),
        "tasks.detailPR": ("PR：%@", "PR: %@"),
        "tasks.state.pending": ("待处理", "Pending"),
        "tasks.state.queued": ("队列中", "Queued"),
        "tasks.state.running": ("处理中", "Running"),
        "tasks.state.done": ("已完成", "Done"),
        "tasks.state.failed": ("失败", "Failed"),
        "tasks.state.needsReview": ("待确认", "Needs review"),
        "tasks.state.cancelled": ("已取消", "Cancelled"),
        "tasks.state.closed": ("已关闭", "Closed"),
        "tasks.detailProcess": ("处理", "Process"),
        "tasks.queue.add": ("加入队列", "Add to Queue"),
        "tasks.queue.addHint": ("加入队列：点开选一个已有队列，或新建队列（新建在最上面）", "Add to Queue: pick an existing queue, or create one (New Queue is first)"),
        "tasks.queue.remove": ("移出队列", "Leave Queue"),
        "tasks.detailRetry": ("重试", "Retry"),
        "tasks.detailConfirmDone": ("标记完成", "Mark done"),
        "tasks.detailSkip": ("跳过并继续", "Skip & Continue"),
        "tasks.detailOpenSession": ("打开会话", "Open session"),
        "tasks.detailReview": ("审查改动", "Review changes"),
        "tasks.openingSession": ("正在打开会话…", "Opening the session…"),
        "tasks.card.runningFor": ("已运行 %@（上限 %d 分钟，到点会取消会话）", "Running for %@ (limit %d min — the session is cancelled at the deadline)"),
        "tasks.queue.state.waiting": ("等待中", "Waiting"),
        "tasks.cancelDeferred": ("任务正在启动，已记住取消：会话一建好就取消", "The task is still starting — the cancel is queued and applied as soon as its session exists"),
        "tasks.cancelFinishing": ("任务已经在交付（推送 / 开 PR），没有可取消的东西了", "The task is already being delivered (push / PR) — there is nothing left to cancel"),
        "tasks.detailRetryNoBranch": ("不切分支并重试", "Retry without a branch"),
        "tasks.detailCancelTask": ("取消任务", "Cancel Task"),
        "tasks.detailCommentClose": ("评论并关闭 Issue", "Comment & Close Issue"),
        "tasks.detailOpenIssue": ("打开 Issue", "Open Issue"),
        "tasks.filter.all": ("全部", "All"),
        "tasks.filter.issues": ("Issue", "Issues"),
        "tasks.filter.manual": ("手动", "Manual"),
        "tasks.source.github": ("Issue #%d", "Issue #%d"),
        "tasks.source.manual": ("手动", "Manual"),
        "tasks.card.queuedAt": ("队列中 #%d", "Queued #%d"),
        "tasks.card.edit": ("编辑", "Edit"),
        "tasks.card.deleteRefused": ("任务已经开始运行，没有删除", "The task started running, so it was not deleted"),
        "tasks.card.delete": ("删除", "Delete"),
        "tasks.detailQueue": ("队列：%@", "Queue: %@"),
        "tasks.detailSession": ("会话：%@", "Session: %@"),
        "tasks.stat.queues": ("队列", "Queues"),
        "tasks.stat.queued": ("排队", "Queued"),
        "tasks.stat.running": ("运行", "Running"),
        "tasks.stat.failed": ("失败", "Failed"),
        "tasks.section.queues": ("队列 (%d)", "Queues (%d)"),
        "tasks.section.unqueued": ("未入队 (%d)", "Not queued (%d)"),
        "tasks.empty": ("还没有任务：点下面的「新建任务」写一个，或刷新拉取 GitHub issues。", "No tasks yet: use New Task below, or refresh to fetch GitHub issues."),
        "tasks.emptyManualOnly": ("还没有任务：点下面的「新建任务」写一个。当前工作区不是 GitHub 仓库，issues 不可用，但手动任务与队列照常可用。", "No tasks yet: use New Task below. This workspace is not a GitHub repo, so issues are unavailable — manual tasks and queues still work."),
        "tasks.noRepoShort": ("非 GitHub 仓库", "not a GitHub repo"),
        "tasks.noGitShort": ("非 Git 仓库", "not a git repository"),
        "tasks.githubUnavailable": ("当前工作区不是 GitHub 仓库：GitHub Token 与 issues 都不可用（手动任务与队列照常可用）", "Not a GitHub repo: no GitHub token and no issues (manual tasks and queues still work)"),
        "tasks.emptyFiltered": ("当前筛选下没有任务。", "No tasks match the current filter."),
        // 使用说明：空板时直接铺在内容区，有内容时收进右上角的帮助按钮。
        "tasks.help.hint": ("使用说明", "How it works"),
        "tasks.help.title": ("使用说明", "How it works"),
        "tasks.help.intro": ("任务面板把工作拆成任务，按队列串行执行。", "The tasks panel turns work into tasks; a queue runs them in order."),
        "tasks.help.create.heading": ("新建任务", "Create tasks"),
        "tasks.help.create.body": ("点 + 建任务，填标题与描述即可；GitHub 仓库点 刷新 可拉取 issue 直接派给 agent。", "Click + and give it a title and description; on a GitHub repo, Refresh pulls issues you can hand to the agent."),
        "tasks.help.queue.heading": ("队列", "Queues"),
        "tasks.help.queue.body": ("任务加入队列后按顺序执行；队列完成后可再追加任务（回到待启动）；「处理」会给每个待办各建一个队列依次跑。", "Tasks in a queue run in order; append more after it finishes (it returns to draft); Process builds one queue per pending task and runs them in turn."),
        "tasks.help.workflow.heading": ("Git 工作流", "Git workflow"),
        "tasks.help.workflow.body": ("齿轮里按工作区设默认（无 / 直接推送 / 合并到基线 / Pull Request，跑不了的会灰掉），队列可单独覆盖；它决定「交付」把代码送出去的方式，非 git 项目选「无」。", "Set a per-workspace default in the gear (None / Push directly / Merge into base / Pull request — the ones that cannot run are greyed out); a queue can override it. It decides what Deliver does — pick None for a non-git project."),
        "tasks.help.session.heading": ("会话回传", "Report back"),
        "tasks.help.session.body": ("由会话建的队列（名字后带 ↺）完成时，会把每条任务的汇报回传那个会话，你在同一会话里验收、再追加。", "A queue created from a session (marked ↺) reports every task's result back there, so you review and append in the same conversation."),
        "tasks.queue.new": ("新建队列…", "New Queue…"),
        "tasks.queue.newButton": ("新建队列", "New Queue"),
        "tasks.queue.newTitle": ("新建队列", "New Queue"),
        "tasks.queue.newInfo": ("任务加入该队列后按顺序执行；同一队列的任务共享一个分支。", "The task joins this queue and runs in order; every task in a queue shares one branch."),
        "tasks.queue.create": ("创建并入队", "Create & Join"),
        "tasks.queue.createOnly": ("创建队列", "Create Queue"),
        "tasks.queue.name": ("队列名", "Queue name"),
        "tasks.queue.branch": ("分支", "Branch"),
        "tasks.queue.branchPlaceholderCreate": ("留空 = 按队列名自动生成", "Empty = derive it from the queue name"),
        "tasks.queue.branchAuto": ("自动生成（如 feature/queue-1a2b）", "derived from the name (e.g. feature/queue-1a2b)"),
        "tasks.queue.branchPlaceholderEdit": ("不切分支（在当前分支上跑）", "Stay on the current branch"),
        "tasks.queue.skipBranch": ("不切分支：在当前分支 / 目录上跑", "Don't switch branches"),
        "tasks.queue.notGitRepo": ("当前目录不是 git 仓库：队列不会切分支（任务照常运行）", "Not a git repository: this queue will not switch branches (tasks still run)"),
        "tasks.queue.branchSkipped": ("队列不会切分支：任务在当前分支 / 目录上运行", "The queue will not switch branches — tasks run where they are now"),
        "tasks.queue.base": ("基于分支", "Base branch"),
        "tasks.queue.repos": ("仓库", "Repositories"),
        "tasks.queue.reposHint": ("队列只在这些仓库里执行；默认主仓库。", "The queue runs in these repositories; the primary is the default."),
        "tasks.queue.reposLocked": ("本工作区只有一个仓库，已固定。", "This workspace has a single repository — locked."),
        "tasks.queue.createPR": ("完成后自动交付（按 Git 工作流）", "Deliver automatically when the queue finishes (per Git workflow)"),
        "tasks.queue.autoPR": ("完成后自动创建 PR", "Open a PR when finished"),
        "tasks.queue.autoPROn": ("完成后自动开 PR：已开启（点一下关闭）", "Open a PR when the queue finishes: ON (click to turn off)"),
        "tasks.queue.autoPROff": ("完成后自动开 PR：已关闭（点一下开启）", "Open a PR when the queue finishes: OFF (click to turn on)"),
        "tasks.queue.start": ("开始", "Start"),
        "tasks.queue.reportsToSession": ("完成后回传发起会话", "Reports back to the session that created it"),
        "tasks.queue.continue": ("继续：跳过失败的任务，跑下一个", "Continue: skip the failed task and run the next one"),
        "tasks.otherFinished": ("%@ 的任务「%@」已完成", "%@ finished “%@”"),
        "tasks.otherFailed": ("%@ 的任务「%@」失败了", "%@ failed “%@”"),
        "tasks.otherWorkspaces": ("其他工作区有 %d 个任务在跑", "%d task(s) running in other workspaces"),
        "tasks.otherWorkspacesHint": ("其他工作区正在跑任务（点这里切过去）", "Tasks are running in other workspaces (click to switch)"),
        // Agent 经本地 API（技能 task-todo）批量建的任务：面板报一句，用户知道
        // 这些卡片从哪来的。
        "tasks.apiCreated": ("已由 Agent 创建 %d 个任务（待处理、未入队）", "Created %d task(s) from the agent (pending, not queued)"),
        "tasks.apiQueueCreated": ("已由 Agent 创建队列「%@」（%d 个任务，待启动）", "Created queue %@ from the agent (%d task(s), draft)"),
        "tasks.apiQueueAppended": ("已由 Agent 向队列「%1$@」追加 %2$d 个任务（待启动）", "Appended %2$d task(s) to queue %1$@ from the agent (draft)"),
        "tasks.recovered": ("上次运行被中断：%d 个任务已标为失败、%d 个队列已暂停（不会自动重跑）", "Interrupted last run: %d task(s) marked failed, %d queue(s) paused (nothing restarts by itself)"),
        "tasks.gitAppeared": ("这个目录现在是 git 仓库 —— 已重新识别工作区：新队列可以使用分支", "This directory is a git repository now — workspace re-detected: new queues can use a branch"),
        "tasks.remoteAppeared": ("这个工作区现在有 GitHub 远端 —— 已重新识别：PR 相关功能已启用", "This workspace has a GitHub remote now — re-detected: the PR features are available"),
        "tasks.reposChanged": ("这个工作区的仓库集合变了 —— 已重新识别工作区", "The workspace's repository set changed — workspace re-detected"),
        "tasks.repoCount": ("%d 个仓库", "%d repositories"),
        "tasks.repoPrimarySuffix": ("（主仓库）", " (primary)"),
        // 多仓库交付卡片：逐仓库结果（动作 / 状态 / 仓库名）。
        "tasks.repoRun.root": ("（工作区根）", "(workspace root)"),
        "tasks.repoRun.action.pr": ("开 PR", "Open PR"),
        "tasks.repoRun.action.push": ("直接推送", "Push"),
        "tasks.repoRun.action.merge": ("本地合并", "Local merge"),
        "tasks.repoRun.action.none": ("不交付", "No delivery"),
        "tasks.repoRun.status.pending": ("待交付", "Pending"),
        "tasks.repoRun.status.running": ("交付中", "Delivering"),
        "tasks.repoRun.status.done": ("已交付", "Delivered"),
        "tasks.repoRun.status.failed": ("失败", "Failed"),
        "tasks.repoRun.status.skipped": ("已跳过", "Skipped"),
        // 失败仓库单独重试（P4）。
        "tasks.repoRun.retry": ("重试", "Retry"),
        "tasks.repoRun.retryHint": ("重试该仓库的交付：%@", "Retry delivery for %@"),
        "tasks.repoRun.retrying": ("正在重试交付 %@…", "Retrying delivery for %@…"),
        "tasks.repoRun.retryFailed": ("无法重试：队列不可交付，或已有交付会话在跑", "Cannot retry: the queue is not deliverable, or a delivery session is already running"),
        // issue 仓库归属（design §9）：默认跟随主仓库，切换后即显式指定；主仓库不是
        // GitHub 仓库时显式提示，不静默回退（Q12）。
        "tasks.issueRepo.label": ("Issue：%@", "Issue: %@"),
        "tasks.issueRepo.choose": ("选择 Issue 仓库", "Choose issue repository"),
        "tasks.issueRepo.notGitHub": ("当前 issue 归属仓库不是 GitHub 仓库，请在这里选择仓库", "The current issue repository is not a GitHub repository — choose one here"),
        "tasks.issueRepo.locked": ("本工作区只有一个仓库", "Single repository in this workspace"),
        "tasks.queue.pause": ("暂停", "Pause"),
        "tasks.queue.openPR": ("交付：推送分支并开 / 更新 PR", "Deliver: push the branch and open/update the PR"),
        // 工作流（Git workflow：pr / merge / push）—— 用户可见名称集中在 tasks.integration.*，
        // 改名只动这里；枚举 rawValue 与代码标识仍是 integration（API 词汇）。
        "tasks.integration.label": ("Git 工作流", "Git workflow"),
        "tasks.integration.defaultLabel": ("默认 Git 工作流", "Default Git workflow"),
        // 队列设置里的「跟随工作区设置（当前默认）」—— 括号里是面板设置给本工作区的默认值。
        "tasks.integration.follow": ("跟随工作区设置（%@）", "Follow the workspace setting (%@)"),
        "tasks.integration.pr": ("Pull Request", "Pull request"),
        "tasks.integration.merge": ("合并到基线", "Merge into base"),
        "tasks.integration.push": ("直接推送", "Push directly"),
        // 「无」：不是 git 仓库的项目（或不想让它碰远端）选这个，交付什么都不做。
        "tasks.integration.none": ("无", "None"),
        "tasks.integration.recommend": ("本工作区推荐：%@", "Recommended here: %@"),
        "tasks.integration.recommendedSuffix": ("（推荐）", " (recommended)"),
        // 工作区跑不了的工作流在单选组里灰掉，tooltip 说明原因（不让用户选一个注定失败的项）。
        "tasks.integration.unavailablePr": ("当前工作区没有 GitHub 远端，不能开 PR", "No GitHub remote here, so a PR cannot be opened"),
        "tasks.integration.unavailableMerge": ("当前工作区不是 git 仓库，不能合并", "Not a git repository here, so nothing can be merged"),
        "tasks.integration.unavailablePush": ("当前工作区没有可推送的远端", "No remote to push to here"),
        "tasks.queue.mergePush": ("交付：合并到基线（有远端则一并推送）", "Deliver: merge into the base branch (and push when there is a remote)"),
        "tasks.queue.pushOnly": ("交付：直接推送", "Deliver: push directly"),
        "tasks.settings.title": ("面板设置", "Panel Settings"),
        // 两段对应下面的工作流 / Token 区块（自动关闭的说明在开关自己的 tooltip）；\n 让标签按段落断行。
        "tasks.settings.info": ("Git 工作流，决定队列交付时用哪种 Git 方式把代码送进远端（不是 git 仓库可选「无」）。\nGitHub Token，让面板能拉取 issues、创建 PR、评论关闭 issue。\n以上设置都只对当前工作区生效（GitHub Token 按仓库）。", "The Git workflow decides how a finished queue delivers its code to the remote (pick None for a non-git project).\nA GitHub token lets the panel fetch issues, open PRs, and comment on & close them.\nAll of these apply to THIS workspace only (the GitHub token is per-repo)."),
        "tasks.settings.hint": ("面板设置（仅当前工作区）：Git 工作流、交付后自动关闭与 GitHub Token", "Panel settings (THIS workspace only): Git workflow, auto-close after delivery and GitHub token"),
        "tasks.settings.saved": ("设置已保存", "Settings saved"),
        // 交付成功后自动关闭：开启后，队列的交付会话成功交付（PR / 合并 / 推送）时，
        // 队列自动进入「已关闭」（仍保留任务 / 分支 / PR 记录）。
        "tasks.settings.autoClose": ("交付成功后自动关闭队列", "Auto-close the queue after delivery"),
        "tasks.settings.autoCloseHint": ("开启后，队列的交付会话成功交付（PR / 合并 / 推送）时，队列自动进入「已关闭」：不再接收任务，也不能启动或交付，但保留任务、分支与 PR 记录。按工作区保存：只影响当前工作区，与其他工作区互不影响。", "When on, a queue closes itself once its delivery session delivers successfully (PR / merge / push): it accepts no more tasks and cannot be started or delivered, but keeps its tasks, branch and PR record. Saved per workspace: it affects THIS workspace only and never leaks into another."),
        // 多仓库工作区：设置抽屉顶部的仓库选择 + 主仓库继承（设计 §8.1）。
        "tasks.settings.repos": ("仓库", "Repositories"),
        "tasks.settings.reposInfo": ("本工作区有 %d 个仓库。", "This workspace has %d repositories."),
        "tasks.settings.primaryRepoInfo": ("本工作区有 %d 个仓库。主仓库是本工作区的默认目标：新建队列默认选它、issue 默认归它；它的「工作流 / 交付后自动关闭」也是其他仓库的默认值。", "This workspace has %d repositories. The primary is the workspace's default target: new queues pick it, issues belong to it, and its workflow / auto-close settings are the default for the other repositories."),
        "tasks.settings.followerRepoInfo": ("本工作区有 %d 个仓库。非主仓库默认跟随主仓库配置；取消「跟随主仓库配置」后，可以为它单独设置「工作流 / 交付后自动关闭」；点「设为主仓库」可把它变成默认目标。", "This workspace has %d repositories. Other repositories follow the primary by default; clear \"Follow the primary repository's settings\" to give this one its own workflow / auto-close settings. Click \"Set as primary\" to make it the workspace default."),
        "tasks.settings.followPrimary": ("跟随主仓库配置", "Follow the primary repository's settings"),
        "tasks.settings.setPrimary": ("设为主仓库", "Set as primary"),
        // issue 归属仓库（设计 §9）：工作区级，默认跟随主仓库。
        "tasks.settings.issueRepo": ("issue 归属仓库", "Issue repository"),
        "tasks.settings.issueRepoFollow": ("跟随主仓库", "Follow the primary"),
        "tasks.settings.issueRepoInfo": ("issue 列表、刷新与「全部处理」都以这个仓库为准；默认跟随主仓库。", "Issue listing, refresh and \"Process all\" use this repository; by default it follows the primary."),
        "tasks.queue.close": ("关闭队列", "Close Queue"),
        "tasks.closeQueueTitle": ("关闭队列「%@」？", "Close queue %@?"),
        "tasks.closeQueueInfo": ("关闭后仍保留任务、分支与 PR 记录，但不再接收任务，也不能启动或交付。", "Closing keeps the task, branch and PR record, but the queue accepts no more tasks and cannot be started or delivered."),
        "tasks.queue.closeRefused": ("队列里有任务在运行：先取消它，再关闭队列", "A task in this queue is running — cancel it first, then close the queue"),
        // PR 会话（§V2-6）：任务只 commit，push 与开 PR 由队列结束后单独一个会话负责
        // 交付会话的名字：三种工作流统一叫「交付：<队列名>」——具体动作由按钮 tooltip 与状态行说。
        "tasks.queue.finalizeSessionName": ("交付：%@", "Deliver: %@"),
        "tasks.prOpening": ("正在交付（队列「%@」）：交付会话推送分支、总结改动并创建 PR…", "Delivering %@ — the delivery session pushes the branch, summarizes the changes and creates the PR…"),
        "tasks.errPRStart": ("交付失败：这个队列没有分支、当前工作区没有可用的远端，或已经有一个交付会话在跑（详见日志）", "Cannot deliver: the queue has no branch, this workspace has no usable remote, or a delivery session is already running (see the log)"),
        "tasks.errPRBusy": ("已经有一个交付会话在跑：等它结束，或先去那个会话把它处理完，再交付", "A delivery session is already running — wait for it to finish, or handle it in that session, then deliver again"),
        "tasks.errPRNoBranch": ("这个队列不切分支：没有可以开 PR 的分支（在队列设置里给它一条分支）", "This queue does not switch branches, so there is no branch to open a PR from (give it one in the queue settings)"),
        "tasks.errPRNoRemote": ("当前工作区没有可推送的远端（GitHub 远端才能开 PR）", "This workspace has no remote to push to (a GitHub remote is required to open a PR)"),
        "tasks.errPRSession": ("没能启动交付会话（dsh 建会话/发提示词失败）——可以点这里再试一次", "Could not start the delivery session (session creation or prompt failed) — click here to retry"),
        "tasks.detailReport": ("汇报", "Report"),
        // 卡片上的行标（无障碍描述；图标本身是静默的第三档灰）
        "tasks.glyph.task": ("任务", "Task"),
        "tasks.glyph.queue": ("队列", "Queue"),
        "tasks.queue.settings": ("队列设置：重命名 / 分支 / 基于分支 / Git 工作流 / 自动交付", "Queue settings: name, branch, base branch, Git workflow, auto-deliver"),
        "tasks.queue.editTitle": ("队列设置", "Queue Settings"),
        "tasks.queue.editInfo": ("队列名、分支、基于分支、Git 工作流与自动交付；队内任务按顺序共用这一条分支。", "Name, branch, base branch, Git workflow and auto-deliver; every task in the queue shares this one branch."),
        "tasks.queue.nameHint": ("例如：深色模式改造", "e.g. Dark mode rework"),
        "tasks.queue.branchWillUse": ("将使用分支：%@", "Branch: %@"),
        "tasks.queue.prUnavailable": ("当前工作区不是 GitHub 仓库：队列只切分支 + 推送，不创建 PR", "Not a GitHub repo: the queue only switches branch and pushes — there is no PR to open"),
        "tasks.queue.advanced": ("高级设置", "Advanced"),
        "tasks.queue.created": ("已创建队列「%@」", "Created queue %@"),
        "tasks.queue.updated": ("已更新队列「%@」", "Updated queue %@"),
        "tasks.queue.branchDropped": ("队列「%@」已改为不切分支，正在重试", "Queue %@ no longer switches branches — retrying"),
        "tasks.queue.deleteRefused": ("队列里有任务在运行：先取消它，再删队列", "A task in this queue is running — cancel it first, then delete the queue"),
        "tasks.queue.updateFailed": ("队列已经不存在，改动没有保存", "The queue no longer exists, so the change was not saved"),
        "tasks.queue.delete": ("删除队列", "Delete Queue"),
        "tasks.queue.state.active": ("活跃", "Active"),
        "tasks.queue.state.draft": ("待启动", "Draft"),
        "tasks.queue.state.paused": ("已暂停", "Paused"),
        "tasks.queue.state.finished": ("已完成", "Finished"),
        "tasks.queue.state.closed": ("已关闭", "Closed"),
        "tasks.queue.noBranch": ("不切分支", "No branch"),
        "tasks.queue.failedCount": ("%d 个失败", "%d failed"),
        "tasks.queue.needsReviewCount": ("%d 个待确认", "%d need review"),
        // 队列被某个任务挡下（失败 / 待确认 / 取消）：原因写在队列头上，三种来源
        // 各有自己的说法；后面还有几个在等由 queue.pauseRemaining 单独报数。
        "tasks.queue.pausedFailed": ("有任务失败，整队已停：后面的任务不会启动。可「重试」这条任务，或「跳过并继续」跑下一个", "A task failed, so the whole queue has stopped — later tasks will not start. Retry it, or skip and continue with the next one"),
        "tasks.queue.pausedNeedsReview": ("有任务待确认，整队已停：请「重试」，或确认做完了就「标记完成」后再继续", "A task needs review, so the whole queue has stopped — retry it, or mark it done if you can confirm the work is complete"),
        "tasks.queue.pausedCancelled": ("有任务被取消，整队已停：后面的任务不会启动。可「重试」这条任务，或「跳过并继续」跑下一个", "A task was cancelled, so the whole queue has stopped — later tasks will not start. Retry it, or skip and continue with the next one"),
        "tasks.queue.pauseRemaining": ("后面还有 %d 个任务等待", "%d more task(s) waiting"),
        "tasks.queue.pauseRemainingNone": ("后面没有排队的任务", "No more tasks waiting"),
        // PR 的标题与正文不再由壳层套模板：开 PR 的会话读完真实 diff 之后自己写
        // （§V2-6），所以这两条旧文案随 REST createPR 一起删掉。
        // 交付会话运行时的状态行，按工作流分（不再一律说「开 PR」）。
        "tasks.queue.merging": ("正在合并到基线（队列「%@」）：由交付会话在本地合并，有远端则一并推送…", "Merging into the base for %@ — the delivery session merges locally and pushes when there is a remote…"),
        "tasks.queue.pushing": ("正在推送（队列「%@」）：由交付会话直接推送…", "Pushing %@ — the delivery session pushes the branch directly…"),
        // 队列卡上的交付结果默认只显示第一行，可展开看全文。
        "tasks.queue.note.expand": ("展开", "More"),
        "tasks.queue.note.collapse": ("收起", "Less"),
        "tasks.new.title": ("新建任务", "New Task"),
        "tasks.new.editTitle": ("编辑任务", "Edit Task"),
        "tasks.new.info": ("第一行是任务标题，其余行是任务描述（单行 = 两者）；⌘↩ 创建。", "First line: the title. The rest: the description (one line = both). ⌘↩ creates."),
        "tasks.new.editInfo": ("第一行是标题，其余行是描述；保存后立即写回任务列表（⌘↩ 保存，Esc 取消）。", "First line is the title, the rest is the description; saving writes it straight back to the list (⌘↩ saves, Esc cancels)."),
        "tasks.new.done": ("完成", "Done"),
        "tasks.new.content": ("任务内容", "Task"),
        "tasks.new.contentHint": ("第一行是任务标题，其余行是任务描述", "First line: the task title — the rest: its description"),
        "tasks.new.create": ("创建", "Create"),
        "tasks.new.save": ("保存", "Save"),
        "tasks.new.created": ("已创建任务「%@」（未入队）", "Created task %@ (not queued)"),
        "tasks.new.editRefused": ("任务已经开始运行，改动没有保存（会话里已经是旧内容）", "The task already started running, so the edit was not saved (its session holds the old text)"),
        "tasks.new.updated": ("已更新任务「%@」", "Updated task %@"),
        "tasks.new.hint": ("新建任务", "New Task"),
        "tasks.errQueueName": ("队列名不能为空", "A queue name is required"),
        "tasks.errNoWorkspace": ("还没确定工作区，无法创建任务（切换到某个会话/工作区后再试）", "No workspace resolved yet, so a task cannot be created — switch to a session/workspace and try again"),
        "tasks.deleteTaskTitle": ("删除任务「%@」？", "Delete task %@?"),
        "tasks.deleteTaskInfo": ("任务记录会从本机移除；会话与分支保留，不会被删除。", "The task record is removed from this machine; its session and branch are kept."),
        "tasks.deleteQueueTitle": ("删除队列「%@」？", "Delete queue %@?"),
        "tasks.deleteQueueInfo": ("队列内 %d 个任务会回到「未入队」；已完成任务的记录保留。", "Its %d task(s) return to the not-queued area; finished records are kept."),
        "tasks.commentCloseTitle": ("评论并关闭 Issue #%d", "Comment & Close Issue #%d"),
        "tasks.commentCloseInfo": ("将发布一条评论并关闭该 issue（需 GitHub token）。可编辑下方评论内容：", "Posts a comment and closes the issue (needs a GitHub token). You can edit the comment below:"),
        "tasks.commentCloseFailed": ("评论/关闭失败（检查 token 与网络）", "Comment/close failed (check token & network)"),
        "tasks.commentTemplate": ("已由 oh-my-dsh 任务面板处理完成，对应 PR：#%@", "Processed by the oh-my-dsh task panel; PR: %@"),
        "tasks.commentTemplateNoPR": ("已由 oh-my-dsh 任务面板处理完成。", "Processed by the oh-my-dsh task panel."),
        "tasks.commentEmpty": ("评论是空的，没有提交（对话框在评论为空时不会执行）", "The comment is empty, so nothing was submitted (an empty comment is never posted)"),
        // Projects panel (a workspace = a directory under the projects root)
        "projects.title": ("项目", "Projects"),
        "projects.rootLabel": ("根目录：%@", "Root: %@"),
        "projects.changeRoot": ("更改…", "Change…"),
        "projects.changeRootTooltip": ("选择项目存放的根目录", "Choose the projects root folder"),

        "projects.newWorkspaceLocation": ("将创建于 %@", "Will be created at %@"),
        "projects.namePlaceholder": ("工作区名（作为目录名）", "Workspace name (used as the folder name)"),
        "projects.invalidName": ("工作区名不能为空，不能含 “/” 或 “:”，不能以 “.” 开头，且不超过 64 个字符", "Invalid name: must not be empty, contain “/” or “:”, start with “.”, or exceed 64 characters"),
        "projects.nameExists": ("该工作区已存在", "That workspace already exists"),
        "projects.createFailed": ("创建失败：%@", "Could not create it: %@"),
        "projects.created": ("已创建工作区 %@", "Created workspace %@"),
        "projects.registerPending": ("已创建目录，但尚未注册到 dsh（服务未就绪，稍后会自动重试）", "Folder created; not registered with dsh yet (server not ready — it will retry)"),
        "projects.empty": ("还没有工作区。点「+」新建一个。", "No workspaces yet — create one with “+”."),
        "projects.rootMissing": ("根目录不存在：%@", "Root folder does not exist: %@"),
        "projects.sessions": ("%d 个会话", "%d sessions"),
        "projects.registered": ("已注册", "Registered"),
        "projects.unregistered": ("未注册", "Not registered"),
        "projects.openInDsh": ("在 dsh 中打开", "Open in dsh"),
        "projects.register": ("添加工作区", "Add workspace"),
        "projects.registerDone": ("已在 dsh 中创建该工作区：%@", "Created the dsh workspace: %@"),
        "projects.registerFailed": ("创建 dsh 工作区失败：%@", "Could not create the dsh workspace: %@"),
        "projects.needsWorkspace": ("该目录还不是 dsh 工作区：先点「创建 dsh 工作区」", "This folder is not a dsh workspace yet — use “Create dsh workspace” first"),
        "projects.newSession": ("新会话", "New Session"),
        "projects.newSessionFailed": ("无法新建会话：%@", "Could not create a session: %@"),
        "projects.newSessionFallback": ("会话已创建，但没能在 dsh web 侧栏定位它：请在侧栏「%@」工作区行点「+」打开", "The session was created, but dsh web's sidebar has no row for it: click “+” on the “%@” workspace row to open it"),
        "projects.openFailed": ("未能在 dsh web 侧栏定位该会话（%@…）：请在侧栏点开对应工作区手动选择", "Could not find that session in dsh web's sidebar (%@…): open the workspace in the sidebar and pick it there"),
        "projects.openFailedNoSession": ("dsh web 还没有列出这条会话（%@…）：稍候片刻再点，或直接在侧栏选择", "dsh web does not list that session yet (%@…): retry in a moment, or pick it in the sidebar"),
        "projects.openFailedBridge": ("打开会话失败（%@…）：dsh web 页面报错，详见应用日志", "Could not open that session (%@…): the dsh web page threw — see the app log"),
        "projects.settingsSection": ("项目", "Projects"),
        "projects.settingsRootHint": ("默认：%@（留空即用默认）", "Default: %@ (leave empty to use it)"),
        "projects.settingsPick": ("选择…", "Choose…"),
        "projects.settingsReset": ("恢复默认", "Reset to Default"),
        "projects.settingsInvalidPath": ("请输入绝对路径（可用 “~”）", "Enter an absolute path (a leading “~” is allowed)"),
        // requirements pool panel
        "requirements.title": ("需求池", "Requirements"),
        "requirements.new": ("新建需求", "New Requirement"),
        "requirements.formTitle": ("新建需求", "New Requirement"),
        "requirements.editTitle": ("编辑需求", "Edit Requirement"),
        "requirements.editInfo": ("改标题与诉求；状态、拆解映射与子事项不受影响。", "Change the title and statement; the state, breakdown and workstreams are untouched."),
        "requirements.save": ("保存", "Save"),
        "requirements.createAndRefine": ("创建并细化", "Create & Refine"),
        "requirements.edit": ("编辑", "Edit"),
        "requirements.updated": ("已保存 %@", "Saved %@"),
        "requirements.create": ("创建", "Create"),
        "requirements.newInfo": ("首行是标题，其余行是诉求（也可让 agent 用 requirement-pool 技能落卡）。", "The first line is the title; later lines are the statement (the agent can also use the requirement-pool skill)."),
        "requirements.newContent": ("标题与诉求", "Title and statement"),
        "requirements.newContentHint": ("首行作为标题，其余行是诉求", "First line is the title; the rest is the statement"),
        "requirements.newProblem": ("请填写标题（首行）", "Enter a title (the first line)"),
        "requirements.help.hint": ("使用说明", "Help"),
        "requirements.help.title": ("需求池使用说明", "Requirements Pool Help"),
        "requirements.help.intro": ("在面板或对话里都能完成下列操作。", "Both actions work from the panel or a conversation."),
        "requirements.help.create.heading": ("创建需求", "Create a requirement"),
        "requirements.help.create.panel": ("在面板：点工具栏右侧的「＋」，在抽屉的首行写标题、其余行写诉求，按 ⌘↩ 或点「创建」。", "In the panel: click + on the right of the toolbar, write the title on the first line and the statement on the rest, then press Command-Return or click Create."),
        "requirements.help.create.chat": ("在对话：输入「把这个想法落成需求」，或运行 /requirement-pool。", "In a conversation: type “capture this idea as a requirement”, or run /requirement-pool."),
        "requirements.help.refine.heading": ("细化需求", "Refine a requirement"),
        "requirements.help.refine.panel": ("在面板：点卡片「细化」——已有细化会话就回到它，没有就新起一条，让 agent 澄清目标、边界、验收标准。", "In the panel: click Refine on a card — it resumes the requirement's existing session, or starts a new one, so the agent can clarify goals, boundaries and acceptance criteria."),
        "requirements.help.refine.chat": ("在对话：直接和 agent 讨论这条需求即可；改卡走 POST /api/requirements/update。", "In a conversation: just discuss the requirement with the agent; card edits go through POST /api/requirements/update."),
        "requirements.help.breakdown.heading": ("拆解事项", "Break down a requirement"),
        "requirements.help.breakdown.panel": ("在面板：点卡片「拆解」，提示词会发送到创建该需求的会话（没有则当前对话）；方案回来后点「确认拆解」或「驳回」。", "In the panel: click Break down and the prompt is sent to the session that created the requirement (or the current one); when a proposal appears, click Confirm or Reject."),
        "requirements.help.breakdown.chat": ("在对话：运行 /requirement-pool 拆解 <REQ-id>。", "In a conversation: run /requirement-pool breakdown <REQ-id>."),
        "requirements.empty": ("还没有需求。点「＋」把一条想法记进来。", "No requirements yet. Click + to capture an idea."),
        "requirements.expand": ("展开", "Expand"),
        "requirements.collapse": ("收起", "Collapse"),
        "requirements.kind": ("需求", "Requirement"),
        "requirements.children": ("%d 个事项", "%d workstreams"),
        "requirements.childrenSection": ("已拆解事项", "Workstreams"),
        "requirements.proposalSection": ("待确认拆解", "Proposed breakdown"),
        "requirements.proposalMeta": ("待确认拆解 %d 项", "%d proposed"),
        "requirements.pending": ("待确认 %d 项", "%d pending"),
        "requirements.depends": ("依赖 %d", "%d deps"),
        "requirements.dependsOn": ("依赖：%@", "Depends: %@"),
        "requirements.detail.stage": ("阶段", "Stage"),
        "requirements.detail.outcome": ("结果", "Outcome"),
        "requirements.detail.path": ("路径", "Path"),
        "requirements.detail.boundary": ("边界", "Boundary"),
        "requirements.detail.depends": ("依赖", "Depends on"),
        "requirements.stage.planning": ("规划", "Planning"),
        "requirements.stage.design": ("设计", "Design"),
        "requirements.stage.task": ("任务", "Tasks"),
        "requirements.stage.acceptance": ("验收", "Acceptance"),
        "requirements.stage.delivery": ("交付", "Delivery"),
        "requirements.missingCard": ("WS 卡缺失", "WS card missing"),
        "requirements.notInPlan": ("REQ 表未记录", "Not in REQ table"),
        "requirements.glyph": ("需求", "Requirement"),
        "requirements.glyph.workstream": ("事项", "Workstream"),
        "requirements.glyph.proposal": ("待确认拆解", "Proposed breakdown"),
        "requirements.glyph.proposalItem": ("提案事项", "Proposed workstream"),
        "requirements.state.candidate": ("候选", "Candidate"),
        "requirements.state.evaluating": ("评估中", "Evaluating"),
        "requirements.state.evaluated": ("已评估", "Evaluated"),
        "requirements.state.suspended": ("挂起", "Suspended"),
        "requirements.state.discarded": ("丢弃", "Discarded"),
        "requirements.state.split": ("已拆分", "Split"),
        "requirements.state.closed": ("已关闭", "Closed"),
        "requirements.set.state": ("状态", "State"),
        "requirements.derivedState": ("派生状态", "Derived state"),
        "requirements.breakdown": ("拆解", "Break down"),
        "requirements.refine": ("细化", "Refine"),
        "requirements.breakdownPromptCopied": ("已复制拆解提示词；在会话里运行 /requirement-pool 拆解 %@", "Breakdown prompt copied; run /requirement-pool breakdown %@ in a session"),
        "requirements.breakdownSent": ("已把拆解提示词发送到对话", "Breakdown prompt sent to the conversation"),
        "requirements.breakdownNoSession": ("当前没有打开的对话，已复制提示词", "No conversation is open; the prompt was copied"),
        "requirements.breakdownSendFailed": ("发送失败，已复制提示词", "Could not send; the prompt was copied"),
        "requirements.confirm": ("确认拆解", "Confirm"),
        "requirements.reject": ("驳回", "Reject"),
        "requirements.confirmed": ("已生成 %d 个事项", "Created %d workstreams"),
        "requirements.rejected": ("已驳回拆解提案", "Proposal dismissed"),
        "requirements.reject.title": ("驳回拆解", "Reject breakdown"),
        "requirements.reject.info": ("写清驳回原因——会带进对话提示词，让拆分方案按原因修改。", "Say why — the reason goes into the conversation prompt so the breakdown can be revised."),
        "requirements.reject.content": ("驳回原因", "Reason"),
        "requirements.reject.placeholder": ("例如：粒度太粗 / 与现有事项重复 / 漏了迁移步骤", "e.g. too coarse / duplicates existing workstreams / misses a migration step"),
        "requirements.reject.submit": ("驳回并说明", "Reject with reason"),
        "requirements.reject.problem": ("请填写驳回原因", "Enter a reason"),
        "requirements.refineStarted": ("已创建 %@，并在新会话里开始细化", "Created %@ and started a refinement session"),
        "requirements.refineStartedExisting": ("已为 %@ 发起细化会话", "Started a refinement session for %@"),
        "requirements.refineContinued": ("已在现有会话里继续细化 %@", "Continued refining %@ in its existing session"),
        "requirements.refineFailed": ("已创建需求；细化会话未启动，可在会话里手动继续", "Requirement created; the refinement session could not start — continue in a chat"),
        "requirements.notify.confirmed": ("%@「%@」@.dsh/requirements/%@.md，需求拆解已确认。\n已生成 %@，请到事项面板继续处理。%@\n\n注意：\n- 回复『收到』。\n- 列出事项清单。", "%@「%@」@.dsh/requirements/%@.md — breakdown confirmed.\nWorkstreams created: %@ — continue in the Workstreams panel.%@\n\nNotes:\n- Reply \"received\".\n- List the workstreams."),
        "requirements.notify.confirmedFocus": ("（可用 ⌥⌘K 打开事项面板）", "(Press ⌥⌘K to open the Workstreams panel)"),

        "requirements.created": ("已创建 %@", "Created %@"),
        "requirements.stateChanged": ("%@ → %@", "%@ → %@"),
        "requirements.error.notFound": ("找不到该需求", "Requirement not found"),
        "requirements.error.noProposal": ("没有待确认的拆解提案", "No proposal to confirm"),
        "requirements.error.breakdownLocked": ("需求已拆解事项，不能再编辑；请另起需求", "Already broken down into workstreams; open a new requirement instead"),
        "requirements.error.invalidTransition": ("「%@」不能切换到「%@」", "Cannot switch from %@ to %@"),
        "requirements.error.unknownState": ("无效的状态", "Invalid state"),
        "requirements.error.generic": ("操作失败：%@", "Failed: %@"),
        "requirements.needsWorkspace": ("请先选择一个工作区", "Select a workspace first"),
        "requirements.openWorkstream": ("打开卡文件", "Open card file"),
        "requirements.openWorkstreamFocus": ("在事项面板中打开", "Open in workstreams panel"),
        // workstreams panel (slot #11)
        "workstreams.title": ("事项", "Workstreams"),
        "workstreams.count": ("%d 个事项", "%d workstreams"),
        "workstreams.filter.all": ("全部", "All"),
        "workstreams.stage.planning": ("规划", "Planning"),
        "workstreams.stage.design": ("设计", "Design"),
        "workstreams.stage.task": ("执行", "Execution"),
        "workstreams.stage.acceptance": ("验收", "Acceptance"),
        "workstreams.stage.current": ("当前", "Current"),
        "workstreams.stage.noQueue": ("暂无队列", "No queue yet"),
        // Derived run state (design A13 / D18): task states -> stage run state ->
        // workstream run state. The authoritative stage still only moves at the
        // human confirmation gate (R10).
        "workstreams.run.notStarted": ("未开始", "Not started"),
        "workstreams.run.inProgress": ("进行中", "In progress"),
        "workstreams.run.awaitingConfirmation": ("待确认", "Needs review"),
        "workstreams.run.done": ("完成", "Done"),
        "workstreams.run.blocked": ("阻塞", "Blocked"),
        "workstreams.next.label": ("下一步：", "Next: "),
        "workstreams.next.split": ("「%@」阶段还没有任务 —— 点「拆分任务」，或到会话里让我拆。", "No \"%@\" tasks yet — click \"Split tasks\", or ask me in the session."),
        "workstreams.next.confirm": ("「%@」阶段的证据齐了 —— 到阶段卡点「确认并推进」。", "The \"%@\" stage looks done — confirm it on the stage card."),
        "workstreams.next.blocked": ("「%@」阶段有失败 / 待确认任务 —— 先到任务卡重试或标记完成。", "The \"%@\" stage has a failed / needs-review task — retry or mark it done first."),
        "workstreams.next.running": ("「%@」阶段队列还没跑完 —— 需要时点「启动事项」继续。", "The \"%@\" stage queue has not finished — click \"Start workstream\" to continue."),
        "workstreams.next.done": ("事项已完成 —— 验收确认后可点「交付」。", "Workstream complete — use \"Deliver\" after acceptance."),
        "workstreams.meta.requirement": ("需求", "Requirement"),
        "workstreams.meta.queues": ("队列", "Queues"),
        "workstreams.meta.regression": ("回归门", "Regression"),
        "workstreams.meta.updated": ("更新", "Updated"),
        "workstreams.evidence.covered": ("覆盖路径", "Covered paths"),
        "workstreams.evidence.base": ("基线", "Base"),
        "workstreams.evidence.head": ("终点", "Head"),
        "workstreams.empty": ("还没有事项。等需求拆解落地后，WS 卡会出现在这里。", "No workstreams yet. Once a requirement is broken down, its WS cards appear here."),
        "workstreams.empty.filter": ("当前阶段没有事项。", "No workstreams in this stage."),
        "workstreams.needsWorkspace": ("请先选择一个工作区", "Select a workspace first"),
        "workstreams.glyph": ("事项", "Workstream"),
        "workstreams.glyph.stage": ("阶段", "Stage"),
        "workstreams.glyph.task": ("任务", "Task"),
        "workstreams.openCard": ("打开事项卡", "Open workstream card"),
        // 事项 ↔ 会话绑定（design §6）：「拆分任务」按钮（目标 = 首个未处理阶段）+ 三种落点提示。
        "workstreams.split": ("拆分任务", "Split tasks"),
        "workstreams.split.started": ("已为 %@ 发起拆分任务", "Started splitting %@ into tasks"),
        "workstreams.split.continued": ("已在现有会话里继续拆分 %@", "Continued splitting %@ in its existing session"),
        "workstreams.split.fallback": ("已在当前会话里继续拆分 %@", "Continued splitting %@ in the current session"),
        "workstreams.split.failed": ("无法启动事项拆分会话", "Could not start the workstream split session"),
        "workstreams.split.allDone": ("%@ 没有待拆分的阶段", "%@ has no unprocessed stage to split"),
        "workstreams.expand": ("展开", "Expand"),
        "workstreams.collapse": ("收起", "Collapse"),
        "workstreams.errInterrupted": ("任务因应用重启而中断，可重试", "Task interrupted by an app restart; retry it"),
        "workstreams.errSessionGone": ("会话已从 dsh 消失，无法确认结果", "The session is gone from dsh; the outcome is unknown"),
        "workstreams.errSession": ("无法创建会话", "Could not create a session"),
        "workstreams.errPrompt": ("无法发送提示词", "Could not send the prompt"),
        "workstreams.errTimeout": ("任务超时已被取消", "The task timed out and was cancelled"),
        "workstreams.errUnverified": ("会话结束但未回显完成标记，待确认", "The session ended without the completion marker; needs review"),
        // Stage gate: per-stage machine evidence (the human gate is the button).
        "workstreams.evidence.planning.target": ("规划目标（WHAT）", "Planning goal (WHAT)"),
        "workstreams.evidence.planning.boundary": ("规划边界", "Planning boundaries"),
        "workstreams.evidence.planning.acceptance": ("验收标准（AC）", "Acceptance criteria (AC)"),
        "workstreams.evidence.planning.trim": ("阶段裁剪声明", "Stage-trim declaration"),
        "workstreams.evidence.design.section": ("设计段", "Design section"),
        "workstreams.evidence.design.doc": ("设计文档", "Design document"),
        "workstreams.evidence.design.questions": ("Q 已关闭", "Q closed"),
        "workstreams.evidence.task.queue": ("阶段队列", "Stage queue"),
        "workstreams.evidence.task.done": ("队列已完成", "Queue finished"),
        "workstreams.evidence.task.marker": ("任务完成证据（marker / 产物）", "Task evidence (marker / product)"),
        "workstreams.evidence.acceptance.section": ("验收记录", "Acceptance record"),
        "workstreams.evidence.acceptance.covered": ("覆盖锚（covered）", "Covered anchor"),
        "workstreams.gate.confirm": ("确认并推进到下一阶段", "Confirm and advance"),
        "workstreams.gate.reject": ("退回本阶段返工", "Send back for rework"),
        "workstreams.gate.rejectTitle": ("退回本阶段返工", "Send back for rework"),
        "workstreams.gate.rejectMessage": ("退回会留痕并回到本阶段；请写明原因。", "Sending back is recorded and returns to this stage; state a reason."),
        "workstreams.gate.rejectPlaceholder": ("例如：规划缺少边界", "e.g. the plan lacks boundaries"),
        "workstreams.gate.confirmed": ("已确认，推进到下一阶段", "Confirmed; advanced to the next stage"),
        "workstreams.gate.rejected": ("已退回本阶段并留痕", "Sent back and recorded"),
        "workstreams.gate.rejectNeedsReason": ("退回必须填写原因", "A reason is required to send the stage back"),
        "workstreams.gate.evidenceMissing": ("证据不足，不能推进", "Evidence is missing; cannot advance"),
        "workstreams.gate.failed": ("阶段操作失败", "The stage action failed"),
        "workstreams.start.item": ("启动事项", "Start workstream"),
        "workstreams.start.started": ("已启动事项队列", "The workstream queue started"),
        "workstreams.start.noQueue": ("该事项还没有队列；请先创建阶段任务", "This workstream has no queue yet; create a stage task first"),
        "workstreams.task.new": ("创建任务", "Create task"),
        "workstreams.task.create.title": ("新建阶段任务", "New stage task"),
        "workstreams.task.create.message": ("首行 = 标题，其余行 = 内容；内容附在阶段交接提示词之后。任务进入等待态，不自动启动。⌘↩ 提交，Esc 取消。", "First line = title, the rest = content (appended after the stage handoff prompt). The task waits and does not auto-start. ⌘↩ to submit, Esc to cancel."),
        "workstreams.task.create.stage": ("阶段", "Stage"),
        "workstreams.task.create.content": ("任务内容", "Task content"),
        "workstreams.task.create.placeholder": ("首行标题，其余为内容", "First line title, the rest content"),
        "workstreams.task.create.submit": ("创建任务", "Create task"),
        "workstreams.task.create.empty": ("任务标题不能为空", "The task title must not be empty"),
        "workstreams.task.create.failed": ("创建任务失败", "Could not create the task"),
        "workstreams.task.created": ("已创建 %d 条任务", "Created %d task(s)"),
        "workstreams.task.session": ("会话", "Session"),
        "workstreams.task.state.pending": ("待排", "Pending"),
        "workstreams.task.state.queued": ("排队中", "Queued"),
        "workstreams.task.state.running": ("运行中", "Running"),
        "workstreams.task.state.done": ("已完成", "Done"),
        "workstreams.task.state.failed": ("失败", "Failed"),
        "workstreams.task.state.needsReview": ("待确认", "Needs review"),
        "workstreams.task.state.cancelled": ("已取消", "Cancelled"),
        "workstreams.recovered": ("已恢复：%d 条中断任务，%d 条队列暂停", "Recovered: %d interrupted task(s), %d paused queue(s)"),
        // Delivery operation (design A10 / A17): it runs in the home session and
        // the agent writes the facts through the API; explicit refusal reasons.
        "workstreams.deliver.action": ("交付", "Deliver"),
        "workstreams.deliver.started": ("已把交付提示词发进主场会话（%@）", "Delivery prompt sent to the home session (%@)"),
        "workstreams.deliver.done": ("交付完成：已记录 PR 事实（%@）", "Delivery complete: PR facts recorded (%@)"),
        "workstreams.deliver.blocked": ("交付准入失败", "Delivery is blocked"),
        "workstreams.deliver.start-failed": ("交付提示词发送失败", "Could not send the delivery prompt"),
        "workstreams.deliver.not-accepted": ("事项尚未通过验收确认，不能交付（先完成验收 sign-off）", "The workstream is not accepted yet; confirm acceptance before delivering"),
        "workstreams.deliver.no-home-session": ("事项还没有主场会话，先拆分任务再交付", "The workstream has no home session yet; split tasks first"),
        "workstreams.deliver.report-failed": ("事项 %@ 交付未完成：主场会话结束但没有记录交付事实（PR / URL）", "Delivery for %@ did not finish: the home session ended without recording the delivery facts (PR / URL)"),
        "workstreams.deliver.delivery-timeout": ("事项 %@ 交付超时：主场会话没有记录交付事实（PR / URL）", "Delivery for %@ timed out: the home session recorded no delivery facts (PR / URL)"),
        "workstreams.deliver.not-git-repo": ("工作区不是 git 仓库", "The workspace is not a git repository"),
        "workstreams.deliver.no-branch": ("没有可交付的分支", "There is no branch to deliver"),
        "workstreams.deliver.no-remote": ("仓库没有远端，无法推送 / 开 PR", "The repository has no remote to push / open a PR"),
        "workstreams.deliver.no-github-remote": ("远端不是 GitHub 仓库，无法开 PR", "The remote is not a GitHub repository; cannot open a PR"),
        "workstreams.deliver.no-token": ("没有 GitHub token（$DSH_HOME/oh-my-dsh/tokens/<owner>-<repo> 或 $DSH_HOME/oh-my-dsh/gh-token）", "No GitHub token ($DSH_HOME/oh-my-dsh/tokens/<owner>-<repo> or $DSH_HOME/oh-my-dsh/gh-token)"),
    ]

    /// Localize a key, optionally filling %@ / %d placeholders.
    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let entry = table[key] ?? (key, key)
        let t = isZh ? entry.zh : entry.en
        return String(format: t, arguments: args)
    }
}

// MARK: - HTTP / version / registry helpers

enum HTTP {
    static func get(_ urlString: String, timeout: TimeInterval = 10) -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        let task = URLSession.shared.dataTask(with: request) { data, _, _ in
            result = data
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        task.cancel()
        return result
    }
}

enum VersionKit {
    /// -1 if a < b, 0 if equal, 1 if a > b. Handles "x.y.z" and "x.y.z-rc.N".
    static func compare(_ a: String, _ b: String) -> Int {
        func numeric(_ s: String) -> [Int] {
            let core = s.split(separator: "-").first.map(String.init) ?? s
            return core.split(separator: ".").compactMap { Int($0) }
        }
        let pa = numeric(a), pb = numeric(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        let preA = a.contains("-"), preB = b.contains("-")
        if preA != preB { return preA ? -1 : 1 }
        if preA {
            let ra = a.split(separator: "-")[1], rb = b.split(separator: "-")[1]
            let na = Int(ra) ?? 0, nb = Int(rb) ?? 0
            if na != nb { return na < nb ? -1 : 1 }
            if ra != rb { return ra < rb ? -1 : 1 }
        }
        return 0
    }
}

/// npm registry used to check & upgrade the bundled dsh.
/// Priority: DSH_REGISTRY env > saved UserDefaults "dshRegistry" > China mirror.
enum RegistryConfig {
    static var current: String {
        let env = ProcessInfo.processInfo.environment["DSH_REGISTRY"] ?? ""
        if !env.isEmpty { return normalize(env) }
        if let saved = ShellConfig.shared.string(forKey: "dshRegistry"), !saved.isEmpty {
            return normalize(saved)
        }
        return "https://registry.npmmirror.com"
    }
    static func set(_ url: String) { ShellConfig.shared.set(url, forKey: "dshRegistry") }
    static func reset() { ShellConfig.shared.removeObject(forKey: "dshRegistry") }
    private static func normalize(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix("/") { t.removeLast() }
        return t
    }
}

/// App-wide appearance (theme). Follows the system by default; persisted in
/// UserDefaults "appTheme" ("system" | "light" | "dark"). Applied at launch
/// and immediately when changed (NSApp.appearance drives every window and the
/// WKWebView re-renders with the new appearance automatically).
enum AppTheme {
    static var current: String {
        ShellConfig.shared.string(forKey: "appTheme") ?? "system"
    }
    static func set(_ mode: String) {
        ShellConfig.shared.set(mode, forKey: "appTheme")
        apply()
    }
    static func apply() {
        switch current {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        AppLog.shared.log("appearance applied: \(current)")
    }
}

/// Cooperative cancellation token for a running staged download. A caller
/// keeps a reference and asks to stop; the running npm process is terminated.
final class UpgradeCancelToken {
    private let lock = NSLock()
    private var _cancelled = false
    var cancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }
    func requestStop() {
        lock.lock(); _cancelled = true; lock.unlock()
    }
}

/// Upgrades the bundled dsh tree with the bundled node + npm.
///
/// dsh upgrades are STEPWISE (one release candidate — stable or rc — at a
/// time) and STAGED so the heavy download never touches the live tree:
///   - prefetch() warms the shared npm cache with the pinned version in a
///     throwaway staging dir (the "download" phase; cancellable, cheap to drop);
///   - apply() installs the pinned version in place from the warm cache,
///     backing up the live tree first and restoring it automatically on failure.
final class DSHUpdater {
    let nodePath: String
    let dshDir: String
    let npmCli: String

    init?(nodePath: String, dshBin: String) {
        // Upgrades only apply to the bundled, self-contained runtime —
        // never touch a system-installed dsh.
        guard let range = dshBin.range(of: "/Contents/Resources/runtime/") else { return nil }
        self.nodePath = nodePath
        let runtime = String(dshBin[..<range.lowerBound]) + "/Contents/Resources/runtime"
        self.dshDir = runtime + "/dsh"
        self.npmCli = runtime + "/npm/bin/npm-cli.js"
        guard FileManager.default.isExecutableFile(atPath: nodePath),
              FileManager.default.fileExists(atPath: npmCli) else { return nil }
    }

    // MARK: versions

    var currentVersion: String? {
        let pkg = dshDir + "/node_modules/@deepseek-ai/dsh/package.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: pkg)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = json["version"] as? String else { return nil }
        return v
    }

    private func registryJSON(registry: String) -> [String: Any]? {
        guard let data = HTTP.get(registry + "/@deepseek-ai/dsh", timeout: 15),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json
    }

    func latestVersion(registry: String) -> String? {
        guard let json = registryJSON(registry: registry),
              let tags = json["dist-tags"] as? [String: Any],
              let latest = tags["latest"] as? String else { return nil }
        return latest
    }

    /// Every published version string (unsorted). Stepwise target selection
    /// (stable/rc candidates, never jumping to latest) runs in the shared core.
    func publishedVersions(registry: String) -> [String] {
        guard let json = registryJSON(registry: registry),
              let versions = json["versions"] as? [String: Any] else { return [] }
        return Array(versions.keys)
    }

    // MARK: npm process plumbing

    private var sharedCacheDir: String {
        NSHomeDirectory() + "/Library/Caches/oh-my-dsh/npm-cache"
    }
    private var stagingDir: String {
        NSHomeDirectory() + "/Library/Caches/oh-my-dsh/staging"
    }
    private var backupsRoot: String {
        NSHomeDirectory() + "/Library/Caches/oh-my-dsh/upgrade-backups"
    }

    /// npm env: pass OS env through, but prepend the bundled node's dir to PATH
    /// (npm lifecycle scripts look up `node` on PATH) and route the npm cache
    /// to the shared cache dir so prefetch and apply share warmed downloads.
    private func npmEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let nodeBinDir = (nodePath as NSString).deletingLastPathComponent
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = nodeBinDir + ":" + existing
        } else {
            env["PATH"] = nodeBinDir
        }
        env["npm_config_cache"] = sharedCacheDir
        env["npm_config_update_notifier"] = "false"
        return env
    }

    /// Runs `node <npmCli> <args…>` in `cwd`, streaming merged output. Returns
    /// the exit code (-1 on spawn failure). Terminates the process as soon as
    /// `cancel` is requested, so a download can be interrupted.
    @discardableResult
    private func runNpm(_ args: [String], cwd: String, cancel: UpgradeCancelToken? = nil,
                        onOutput: ((String) -> Void)? = nil) -> Int {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = args
        proc.environment = npmEnv()
        proc.currentDirectoryURL = URL(fileURLWithPath: cwd)

        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = out

        let finished = DispatchGroup()
        finished.enter()
        out.fileHandleForReading.readabilityHandler = { fh in
            let data = fh.availableData
            if data.isEmpty {
                fh.readabilityHandler = nil
                finished.leave()
            } else if cancel?.cancelled == true {
                fh.readabilityHandler = nil
                finished.leave()
            } else if let s = String(data: data, encoding: .utf8), !s.isEmpty {
                onOutput?(s)
            }
        }

        // Cancellation watcher: terminate the process shortly after requested.
        DispatchQueue.global().async {
            while proc.isRunning {
                if cancel?.cancelled == true { proc.terminate(); break }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }

        do { try proc.run() } catch {
            out.fileHandleForReading.readabilityHandler = nil
            return -1
        }
        proc.waitUntilExit()
        finished.wait()
        return Int(proc.terminationStatus)
    }

    // MARK: staged download (prefetch) & in-place apply

    /// Download phase: warm the shared npm cache with the pinned `version` by
    /// installing it into a throwaway staging dir. The live dsh tree is never
    /// touched, so this is cancellable and safe to abandon (only the cache
    /// matters; the staging dir is removed when done).
    @discardableResult
    func prefetch(registry: String, version: String, cancel: UpgradeCancelToken? = nil,
                  onOutput: ((String) -> Void)? = nil) throws -> Bool {
        let fm = FileManager.default
        let staging = stagingDir
        _ = try? fm.removeItem(atPath: staging)
        do { try fm.createDirectory(atPath: staging, withIntermediateDirectories: true) } catch {
            throw NSError(domain: "DSHUpgrade", code: 3, userInfo: [
                NSLocalizedDescriptionKey: L10n.tr("err.prefetchFailed", error.localizedDescription)])
        }
        defer { _ = try? fm.removeItem(atPath: staging) }
        var log = ""
        let args = [npmCli, "install", "--loglevel=error", "--no-audit", "--no-fund",
                    "--registry", registry, "@deepseek-ai/dsh@" + version]
        let code = runNpm(args, cwd: staging, cancel: cancel, onOutput: { log.append($0) })
        if cancel?.cancelled == true { return false }
        guard code == 0 else {
            throw NSError(domain: "DSHUpgrade", code: 3, userInfo: [
                NSLocalizedDescriptionKey: L10n.tr("err.prefetchFailed", String(log.suffix(500)))])
        }
        return true
    }

    private func pruneBackups(keeping: Int) {
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(atPath: backupsRoot)) ?? [])
            .filter { var d: ObjCBool = false
                fm.fileExists(atPath: backupsRoot + "/" + $0, isDirectory: &d)
                return d.boolValue }
            .sorted { $0 < $1 }
        if dirs.count > keeping {
            for name in dirs[0 ..< (dirs.count - keeping)] {
                try? fm.removeItem(atPath: backupsRoot + "/" + name)
            }
        }
    }

    /// Snapshot the whole live dsh tree before an in-place install so a failed
    /// upgrade can roll back. Keeps only the most recent backup.
    private func backup() -> String? {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: backupsRoot, withIntermediateDirectories: true)
        pruneBackups(keeping: 1)
        let name = (currentVersion ?? "current") + "-" + String(Int(Date().timeIntervalSince1970))
        let dest = backupsRoot + "/" + name
        do { try fm.copyItem(atPath: dshDir, toPath: dest) } catch { return nil }
        return dest
    }

    /// Restore a backup over the (possibly partially written) live tree.
    private func restore(fromBackup backupPath: String) -> Bool {
        let fm = FileManager.default
        let displaced = dshDir + ".upgrade-old"
        _ = try? fm.removeItem(atPath: displaced)
        do { try fm.moveItem(atPath: dshDir, toPath: displaced) } catch { return false }
        do {
            try fm.moveItem(atPath: backupPath, toPath: dshDir)
            _ = try? fm.removeItem(atPath: displaced)
            return true
        } catch {
            _ = try? fm.moveItem(atPath: displaced, toPath: dshDir)
            return false
        }
    }

    /// Apply phase: back up the live tree, install the pinned `version` in
    /// place from the (pre-warmed) cache, verify the installed version, and
    /// roll back to the backup on any failure. Returns the installed version.
    @discardableResult
    func apply(registry: String, version: String) throws -> String {
        let backupPath = backup()
        var log = ""
        let args = [npmCli, "install", "--loglevel=error", "--no-audit", "--no-fund",
                    "--prefer-offline", "--registry", registry, "@deepseek-ai/dsh@" + version]
        let code = runNpm(args, cwd: dshDir, onOutput: { log.append($0) })
        if code != 0 {
            if let b = backupPath { _ = restore(fromBackup: b) }
            throw NSError(domain: "DSHUpgrade", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.tr("err.upgradeFailed", code, String(log.suffix(1500)))])
        }
        guard let v = currentVersion, VersionKit.compare(v, version) == 0 else {
            if let b = backupPath { _ = restore(fromBackup: b) }
            throw NSError(domain: "DSHUpgrade", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.noVersionAfterUpgrade")])
        }
        if let b = backupPath { _ = try? FileManager.default.removeItem(atPath: b) }
        return v
    }

    /// Install one dsh version into an arbitrary directory (the snapshot tree
    /// pool). Used when a rollback needs a version the pool never captured — the
    /// user jumped straight from an app that predates this feature — so the
    /// built-in dsh can still be swapped back instead of falling back to
    /// "data only + reinstall the old app".
    /// @returns the installed version, or nil on failure.
    func installVersion(_ version: String, into dest: String, registry: String, lockPath: String? = nil) -> String? {
        let fm = FileManager.default
        _ = try? fm.createDirectory(atPath: dest, withIntermediateDirectories: true)
        var args: [String]
        if let lock = lockPath, fm.fileExists(atPath: lock) {
            // Reproducible closure: dsh declares its cordis tooling with caret
            // ranges, so a plain install may pull a plugin release the old dsh
            // cannot even boot with (see docs/process/dsh-version-impact.md R8).
            let dir = (lock as NSString).deletingLastPathComponent
            try? fm.removeItem(atPath: dest + "/package.json")
            try? fm.removeItem(atPath: dest + "/package-lock.json")
            try? fm.copyItem(atPath: dir + "/package.json", toPath: dest + "/package.json")
            try? fm.copyItem(atPath: lock, toPath: dest + "/package-lock.json")
            AppLog.shared.log("snapshot tree install: using committed lock for dsh " + version)
            args = [npmCli, "ci", "--loglevel=error", "--no-audit", "--no-fund", "--registry", registry]
        } else {
            let manifest = dest + "/package.json"
            if !fm.fileExists(atPath: manifest) {
                try? "{\"name\":\"ohmy-dsh-snapshot-tree\",\"private\":true}\n"
                    .write(toFile: manifest, atomically: true, encoding: .utf8)
            }
            args = [npmCli, "install", "--loglevel=error", "--no-audit", "--no-fund",
                    "--registry", registry, "@deepseek-ai/dsh@" + version]
        }
        var log = ""
        let code = runNpm(args, cwd: dest, onOutput: { log.append($0) })
        guard code == 0 else {
            AppLog.shared.log("snapshot tree install failed (dsh " + version + ", exit " + String(code) + "): " + String(log.suffix(400)))
            return nil
        }
        let installed = dest + "/node_modules/@deepseek-ai/dsh/package.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: installed)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = json["version"] as? String else { return nil }
        AppLog.shared.log("snapshot tree install: dsh " + v + " -> " + dest)
        return v
    }
}

/// Bridge to the shared core (`core/bin/ohmy-core.js`, embedded in the app
/// runtime at Contents/Resources/runtime/core). The macOS shell calls core
/// for logic that must stay identical across platforms (version compare,
/// upgrade checks, port probing, session RPC) instead of reimplementing it
/// in Swift. Keeps DSH_NODE / DSH_CLI overrides (resolveNode already honors
/// them); falls back silently when core is unavailable.
enum CoreBridge {
    /// Path to the bundled core CLI, or nil.
    static var coreCLIPath: String? {
        guard let res = Bundle.main.resourceURL else { return nil }
        let p = res.appendingPathComponent("runtime/core/bin/ohmy-core.js").path
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }

    /// Run `<node> <core-cli> args…`, returning trimmed stdout or nil.
    /// `preferBundledNode` picks the embedded runtime first: the session-log
    /// audit needs Zstandard decoding, which only Node >= 22.15 provides — a
    /// user-installed Node 18/20 would otherwise fail the Review panel.
    static func run(_ args: [String], timeout: TimeInterval = 15, preferBundledNode: Bool = false) -> String? {
        guard let cli = coreCLIPath else { return nil }
        let manager = ServerManager()
        guard let node = (preferBundledNode ? manager.bundledNode() : nil) ?? manager.resolveNode() else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: node)
        proc.arguments = [cli] + args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do { try proc.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Version compare via core: 1 if a > b, 0 equal, -1 a < b (or nil).
    static func compareVersions(_ a: String, _ b: String) -> Int? {
        guard let out = run(["upgrade", "compare", a, b]), let n = Int(out) else { return nil }
        return n
    }

    /// Latest dsh version from the registry via core (or nil).
    static func latestVersion(registry: String) -> String? {
        run(["upgrade", "latest", registry])
    }

    /// Stepwise upgrade target via core: the next release candidate (stable/rc)
    /// strictly newer than `current`. Returns nil when core is unavailable or
    /// prints an empty result (nothing newer — an empty string then means "no
    /// update"; the caller can treat a returned "" as none).
    static func nextStepTarget(current: String, versions: [String]) -> String? {
        guard !versions.isEmpty else { return nil }
        return run(["upgrade", "next", current] + versions)
    }
}

// MARK: - dsh web server management

final class ServerManager {

    private(set) var port = 3080
    private(set) var spawned = false
    private(set) var process: Process?

    /// The entry URL dsh web advertises ("http://127.0.0.1:<port>/?token=…").
    /// dsh 0.1.2+ fences /api behind a browser cookie minted from that token, so
    /// the shell hands it to the channel runner (native clients have no cookie).
    private(set) var entryURL: URL?

    /// True while the dsh web process this shell spawned is still alive.
    /// The refresh path uses it to tell "our auth is stale" (reload through the
    /// launch token) from "our server is gone" (respawn it) — issue #6 in
    /// docs/feedback/ux-feedback.md.
    var isRunning: Bool { process?.isRunning ?? false }

    /// The launch token from the entry URL, nil when dsh advertises none.
    var webToken: String? {
        guard let url = entryURL,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = items.first(where: { $0.name == "token" })?.value,
              !value.isEmpty else { return nil }
        return value
    }

    /// Resolved runtime facts, surfaced in the About panel.
    private(set) var dshVersion = L10n.tr("fact.unknown")
    private(set) var nodeVersion = L10n.tr("fact.unknown")
    private(set) var nodePath = L10n.tr("fact.unknown")
    private(set) var runtimeSource = L10n.tr("fact.unknown")

    /// Dedicated session for readiness probes: NO cookies, NO cache.
    ///
    /// Both matter. `URLSession.shared` shares the app's persisted cookie store,
    /// and a `dsh-auth-*` cookie (minted once per authority, 30-day lifetime) made
    /// a bare GET to an authenticated dsh >= 0.1.2 answer 200 + the real page,
    /// which contains `__DSH_BOOT__` — so "is a legacy dsh serving here?" said yes
    /// for a server that actually demands a launch token (docs/process/dsh-version-impact.md
    /// §4.4). A cached copy of that page could do the same.
    private static let probeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// Same, but never follows a redirect: the launch-token exchange answers 303
    /// and its target needs the cookie it just set, so following it would answer
    /// 401 and hide the fact that the token matched.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let tokenProbeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// True when the web UI root page answers with `window.__DSH_BOOT__` — always
    /// the case on dsh <= 0.1.1, which serves it to an unauthenticated GET.
    func isDSHServing(port: Int, timeout: TimeInterval = 2) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/"),
              let data = httpGet(url, timeout: timeout),
              let body = String(data: data, encoding: .utf8) else { return false }
        return body.contains("__DSH_BOOT__")
    }

    /// Parse the self-advertised entry URL a spawned dsh web prints to its log,
    /// e.g. "dsh web: http://127.0.0.1:<port>/?token=…". Returns nil until the
    /// line appears. Handles token and tokenless forms (whatever dsh advertises,
    /// we load exactly that URL so token-auth'd versions work).
    private func servedEntryURL(logPath: String, port: Int) -> URL? {
        guard let text = try? String(contentsOfFile: logPath, encoding: .utf8) else { return nil }
        let needle = "http://127.0.0.1:\(port)"
        for line in text.split(separator: "\n") {
            let s = String(line)
            guard let range = s.range(of: needle) else { continue }
            var tail = String(s[range.lowerBound...])
            if let sp = tail.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == ")" }) {
                tail = String(tail[..<sp])
            }
            if let u = URL(string: tail), (u.scheme == "http" || u.scheme == "https") {
                return u
            }
        }
        return nil
    }

    private func httpGet(_ url: URL, timeout: TimeInterval) -> Data? {
        httpGetWithStatus(url, timeout: timeout).data
    }

    private func httpGetWithStatus(_ url: URL, timeout: TimeInterval) -> (status: Int, data: Data?) {
        let semaphore = DispatchSemaphore(value: 0)
        var status = -1
        var result: Data?
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        let task = ServerManager.probeSession.dataTask(with: request) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? -1
            result = data
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        task.cancel()
        return (status, result)
    }

    private func isPortFree(_ port: Int) -> Bool {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CFSwapInt16HostToBig(UInt16(port))
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return rc != 0
    }

    private func freePort() -> Int {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return 3080 }
        defer { close(fd) }
        _ = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        return Int(CFSwapInt16BigToHost(bound.sin_port))
    }

    private func mtime(_ path: String) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
    }

    /// Bundled self-contained node binary (Contents/Resources/runtime/node).
    /// Universal builds embed runtime/node-arm64 + runtime/node-x86_64 and a
    /// plain `node` (host arch) for compatibility; pick by uname -m.
    func bundledNode() -> String? {
        guard let res = Bundle.main.resourceURL else { return nil }
        let runtime = res.appendingPathComponent("runtime")
        var machine = utsname()
        if uname(&machine) == 0 {
            let arch = withUnsafeBytes(of: &machine.machine) { raw -> String in
                let bytes = raw.bindMemory(to: UInt8.self)
                var s = ""
                for b in bytes where b != 0 { s.append(Character(UnicodeScalar(b))) }
                return s
            }
            let perArch = runtime.appendingPathComponent("node-\(arch)").path
            if FileManager.default.isExecutableFile(atPath: perArch) { return perArch }
        }
        let plain = runtime.appendingPathComponent("node").path
        return FileManager.default.isExecutableFile(atPath: plain) ? plain : nil
    }

    /// Bundled self-contained dsh entry (Contents/Resources/runtime/dsh/…).
    private func bundledDSHBin() -> String? {
        guard let res = Bundle.main.resourceURL else { return nil }
        return res.appendingPathComponent("runtime/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js").path
    }

    /// First usable `node` installed on the OS (PATH → nvm current → nvm
    /// default → nvm newest → Homebrew). GUI-launched processes have a minimal
    /// PATH, so we search known locations explicitly. The nvm branch prefers
    /// `~/.nvm/current` (set by the last `nvm use`, including the automatic
    /// `nvm use default` a fresh shell runs) over `~/.nvm/alias/default`.
    /// OS nodes below the version floor (dsh needs Node ≥ 22) are skipped —
    /// the bundled runtime is the fallback for missing or too-old nodes.
    func resolveSystemNode() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        /// Executable + version gate: dsh rc.6 needs Node ≥ 22 (ESM exports
        /// zstd in node:zlib, Promise.withResolvers, stripTypeScriptTypes in
        /// node:module — all present in 22, missing in 20). Too-old OS nodes
        /// are skipped so the bundled runtime is used instead of letting dsh
        /// web half-boot and crash. DSH_NODE_MIN overrides the floor.
        func usable(_ cand: String) -> String? {
            guard fm.isExecutableFile(atPath: cand) else { return nil }
            if let v = nodeVersionString(nodePath: cand)?.replacingOccurrences(of: "v", with: "", options: [.anchored]),
               compareNodeVersions(v, minSystemNodeVersion) < 0 {
                AppLog.shared.log("skipping too-old system node \(cand) (\(v) < \(minSystemNodeVersion))")
                return nil
            }
            return cand
        }
        if let path = env["PATH"] {
            for dir in path.split(separator: ":") where !dir.isEmpty {
                if let hit = usable(String(dir) + "/node") { return hit }
            }
        }
        let home = NSHomeDirectory()
        let nvmRoot = home + "/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmRoot), !versions.isEmpty {

            // 1. nvm current symlink (~/.nvm/current → versions/node/<v>): set
            //    by every `nvm use` (including the automatic `nvm use default`
            //    a fresh shell runs), so it reflects the most recently
            //    activated version — the closest to the user's actual choice.
            if let curRaw = try? fm.destinationOfSymbolicLink(atPath: home + "/.nvm/current"), !curRaw.isEmpty {
                let cur = curRaw.hasPrefix("/") ? curRaw : (home + "/.nvm/" + curRaw)
                if let hit = usable(cur + "/bin/node") { return hit }
            }

            // 2. nvm default alias (~/.nvm/alias/default), e.g. "20" or
            //    "v20.19.6": what a fresh shell activates.
            if let alias = try? String(contentsOfFile: home + "/.nvm/alias/default", encoding: .utf8) {
                let v = alias.trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty {
                    // Exact full-version hit (v20.19.6 / 20.19.6).
                    let exact = nvmRoot + "/" + (v.hasPrefix("v") ? v : "v" + v) + "/bin/node"
                    if let hit = usable(exact) { return hit }
                    // Major-only alias ("20") → newest installed within that major.
                    let prefix = v.hasPrefix("v") ? v : "v" + v
                    for c in versions.filter({ $0.hasPrefix(prefix) })
                        .sorted(by: { mtime(nvmRoot + "/" + $0) > mtime(nvmRoot + "/" + $1) }) {
                        if let hit = usable(nvmRoot + "/" + c + "/bin/node") { return hit }
                    }
                }
            }

            // 3. Most recently installed version (previous behavior).
            for v in versions.sorted(by: { mtime(nvmRoot + "/" + $0) > mtime(nvmRoot + "/" + $1) }) {
                if let hit = usable(nvmRoot + "/" + v + "/bin/node") { return hit }
            }
        }
        for p in ["/opt/homebrew/bin/node", "/usr/local/bin/node"] {
            if let hit = usable(p) { return hit }
        }
        return nil
    }

    /// Minimum OS node version accepted for dsh web: DSH_NODE_MIN env override,
    /// else 22.0.0 — empirically what dsh rc.6 needs (zstd ESM exports in
    /// node:zlib, Promise.withResolvers, node:module.stripTypeScriptTypes; all
    /// present in Node ≥ 22, missing in 20). The bundled runtime (v24 LTS) is
    /// the fallback below this.
    private var minSystemNodeVersion: String {
        let env = ProcessInfo.processInfo.environment
        if let m = env["DSH_NODE_MIN"], !m.isEmpty {
            return m.replacingOccurrences(of: "v", with: "", options: [.anchored])
        }
        return "22.0.0"
    }

    /// Lightweight x.y.z compare (-1/0/1). Deliberately NOT routed through
    /// CoreBridge (which calls resolveNode — would recurse).
    private func compareNodeVersions(_ a: String, _ b: String) -> Int {
        func nums(_ s: String) -> [Int] {
            let core = s.replacingOccurrences(of: "v", with: "", options: [.anchored]).split(separator: "-")[0]
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let pa = nums(a), pb = nums(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// Preferred `node`: explicit DSH_NODE override, else the first OS-installed
    /// node, else the bundled runtime. ServerManager.start() retries with the
    /// bundled runtime when an OS node fails to boot dsh web — the bundled
    /// node only guarantees that dsh web starts.
    func resolveNode() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        if let p = env["DSH_NODE"], fm.isExecutableFile(atPath: p) { return p }
        if let p = resolveSystemNode() { return p }
        return bundledNode()
    }

    /// Best-effort PATH from a login shell, so dsh web's bash sees the user's
    /// tools (nvm bins, ~/.local/bin, …). Finder-launched apps inherit a
    /// minimal PATH from launchd; a login shell reproduces what the user would
    /// get in a terminal. Read once and cached; nil on failure/timeout (the
    /// caller then keeps the inherited PATH). Nothing bundled is injected.
    private static var cachedLoginShellPath: String?
    private func loginShellPath() -> String? {
        if let cached = ServerManager.cachedLoginShellPath { return cached }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-ilc", "print -r -- \"$PATH\""]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        var result: String?
        do {
            try proc.run()
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                result = String(data: data, encoding: .utf8)?
                    .split(separator: "\n").last.map(String.init)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                sem.signal()
            }
            if sem.wait(timeout: .now() + 8) == .timedOut {
                proc.terminate()
                proc.waitUntilExit()
                AppLog.shared.log("login shell PATH read timed out; keeping inherited PATH")
                return nil
            }
            proc.waitUntilExit()
        } catch {
            return nil
        }
        guard let result, !result.isEmpty else { return nil }
        ServerManager.cachedLoginShellPath = result
        AppLog.shared.log("dsh web PATH from login shell: \(result.count) chars")
        return result
    }

    /// Locate `dsh`'s entry script (lib/bin.js): bundled runtime first, then
    /// npx cache, global installs, or PATH — newest wins.
    func resolveDSHBin() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        if let p = env["DSH_CLI"], fm.fileExists(atPath: p) { return p }
        if let p = bundledDSHBin(), fm.fileExists(atPath: p) { return p }
        let home = NSHomeDirectory()
        var candidates: [String] = []

        let npxRoot = home + "/.npm/_npx"
        if let hashes = try? fm.contentsOfDirectory(atPath: npxRoot) {
            for h in hashes {
                let p = npxRoot + "/" + h + "/node_modules/@deepseek-ai/dsh/lib/bin.js"
                if fm.fileExists(atPath: p) { candidates.append(p) }
            }
        }
        let nvmRoot = home + "/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmRoot) {
            for v in versions {
                let p = nvmRoot + "/" + v + "/lib/node_modules/@deepseek-ai/dsh/lib/bin.js"
                if fm.fileExists(atPath: p) { candidates.append(p) }
            }
        }
        if let path = env["PATH"] {
            for dir in path.split(separator: ":") where !dir.isEmpty {
                let shim = String(dir) + "/dsh"
                if fm.isExecutableFile(atPath: shim) {
                    let target = (try? fm.destinationOfSymbolicLink(atPath: shim)) ?? shim
                    let full = target.hasPrefix("/") ? target : (String(dir) + "/" + target)
                    let std = URL(fileURLWithPath: full).standardizedFileURL.path
                    if fm.fileExists(atPath: std) { candidates.append(std) }
                }
            }
        }
        return candidates.sorted(by: { mtime($0) > mtime($1) }).first
    }

    /// Re-read the resolved runtime facts (used by the About panel; call
    /// again after an upgrade, or after the server settles on a node so the
    /// panel reflects the node dsh web actually runs on).
    func refreshFacts(node actual: String? = nil) {
        if let node = actual ?? resolveNode(), let bin = resolveDSHBin() {
            runtimeSource = (bin == bundledDSHBin()) ? L10n.tr("fact.bundled") : L10n.tr("fact.system")
            dshVersion = readPackageVersion(bin: bin) ?? L10n.tr("fact.unknown")
            nodeVersion = nodeVersionString(nodePath: node) ?? L10n.tr("fact.unknown")
            nodePath = node
            AppLog.shared.log("runtime facts: source=\(runtimeSource) dsh=\(dshVersion) node=\(nodeVersion) path=\(node)")
        } else {
            runtimeSource = L10n.tr("fact.unknown")
            dshVersion = L10n.tr("fact.unknown")
            nodeVersion = L10n.tr("fact.unknown")
            nodePath = L10n.tr("fact.unknown")
        }
    }

    /// Read the `version` field from the package.json next to a bin.js.
    private func readPackageVersion(bin: String) -> String? {
        let pkg = URL(fileURLWithPath: bin)
            .deletingLastPathComponent() // lib
            .deletingLastPathComponent() // <package root>
            .appendingPathComponent("package.json").path
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: pkg)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = json["version"] as? String else { return nil }
        return v
    }

    /// Run `<node> --version` and return its output (e.g. "v22.23.2").
    private func nodeVersionString(nodePath: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = ["--version"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do { try proc.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ensure a DSH web server is reachable: ALWAYS spawns its own
    /// `dsh web` (an already-running instance is never adopted, see below).
    func start() throws -> URL {
        let env = ProcessInfo.processInfo.environment

        // Resolve runtime facts first — the About panel shows them even when
        // the app reuses an already-running server instead of spawning one.
        refreshFacts()

        // 1. Never adopt an already-running dsh web — always spawn our own.
        //
        //    Adopting cannot work on dsh >= 0.1.2: /api is fenced by a cookie
        //    minted from a launch token that only ever exists in the owning
        //    process stdout, so an adopted server leaves this shell with
        //    webToken == nil and EVERY native RPC (session/create, session/prompt
        //    — i.e. wiki generation, the issue runner, session cwd) answers 401.
        //    That is exactly what happened: a leftover instance held 3080, a stale
        //    persisted dsh-auth cookie made the readiness probe read 200 +
        //    __DSH_BOOT__ from it, the shell adopted it, and "Generate wiki"
        //    silently did nothing (docs/process/dsh-version-impact.md §4.4).
        //    Adopting also leaked the server: an adopted one is never stopped on
        //    quit (spawned == false), so it held 3080 across runs.
        //    Same DSH_HOME ⇒ the spawned instance shares workspaces/sessions/
        //    settings with any other dsh web, so nothing is lost (R2).
        reapRecordedOrphan()

        // 2. Pick the port (env override for testing, otherwise 3080, else a free port).
        var port = 3080
        if let p = env["DSH_NATIVE_PORT"], let n = Int(p) { port = n }
        if !isPortFree(port) { port = freePort() }
        self.port = port

        // 3. Resolve the dsh entry and the preferred node. The bundled runtime
        //    is only a safety net: any OS-installed node is tried first, and
        //    DSH_NODE (explicit override) always wins.
        guard let bin = resolveDSHBin() else {
            throw NSError(domain: "DSHShell", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.noDSH")])
        }
        let explicitNode = env["DSH_NODE"].flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
        let bundled = bundledNode()
        let system = resolveSystemNode()
        let firstNode = explicitNode ?? system ?? bundled
        guard let firstNode else {
            throw NSError(domain: "DSHShell", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.noNode")])
        }
        AppLog.shared.log("using node=\(firstNode) dsh=\(bin) port=\(port) system=\(system ?? "-") bundled=\(bundled ?? "-")")

        // 4. Spawn `node <bin> web --no-open --port <port>`. The shell renders
        //    the UI in its own window, so dsh web must not also hand the URL to
        //    the default browser (dsh web opens it unless --no-open is passed).
        //    If the chosen OS node fails to boot dsh web (exits early or never
        //    serves in time), retry once with the bundled runtime. DSH_NODE is
        //    explicit — no fallback.
        let logPath = NSHomeDirectory() + "/Library/Logs/oh-my-dsh/server.log"
        var attempt: String? = firstNode
        while let node = attempt {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: node)
            proc.arguments = [bin, "web", "--no-open", "--port", String(port)]

            var penv = env
            // Merge the login-shell PATH (read once) so dsh web's bash sees
            // the user's tools — nvm bins, ~/.local/bin, etc. Finder-launched
            // apps inherit a minimal launchd PATH. Nothing bundled is injected
            // here, and on failure the inherited PATH is kept unchanged.
            if let login = loginShellPath(), !login.isEmpty { penv["PATH"] = login }
            if penv["DSH_HOME"] == nil { penv["DSH_HOME"] = ShellPaths.home() }
            // Seatbelt for the same 16 KiB header budget the janitor cleans up:
            // the client-modules plugin batch is one ~2.1 KB combo URL, so a
            // growing Cookie header can 431 the whole UI. The janitor is the fix;
            // this keeps any future header growth from taking the app down.
            penv["NODE_OPTIONS"] = DshWebServerOptions.appendingHeaderLimit(to: penv["NODE_OPTIONS"])
            proc.environment = penv
            proc.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())

            FileManager.default.createFile(atPath: logPath, contents: nil)
            if let fh = FileHandle(forWritingAtPath: logPath) {
                fh.seekToEndOfFile()
                proc.standardOutput = fh
                proc.standardError = fh
            }

            do { try proc.run() } catch {
                throw NSError(domain: "DSHShell", code: 3, userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.spawnFailed", error.localizedDescription)])
            }
            process = proc
            spawned = true

            // 5. Poll until the UI is served. dsh web (since 0.1.2-rc.1) prints the
            //    address it is serving on, including its per-instance token, e.g.
            //    "dsh web: http://127.0.0.1:<port>/?token=...". We load exactly that
            //    advertised URL so token-auth'd dsh works; for versions that don't
            //    print one we fall back to the legacy __DSH_BOOT__ probe.
            var servedURL: URL?
            var failed = false
            let deadline = Date().addingTimeInterval(90)
            while Date() < deadline && !failed {
                if let advertised = servedEntryURL(logPath: logPath, port: port) {
                    // Settle: require the process to still be alive a moment later
                    // (a too-old node can briefly serve then crash while loading the
                    // plugin tree).
                    Thread.sleep(forTimeInterval: 1.0)
                    if proc.isRunning {
                        servedURL = advertised
                        break
                    }
                    failed = true
                } else if isDSHServing(port: port, timeout: 1) {
                    Thread.sleep(forTimeInterval: 1.0)
                    if proc.isRunning && isDSHServing(port: port, timeout: 1) {
                        servedURL = URL(string: "http://127.0.0.1:\(port)")!
                        break
                    }
                    failed = true
                }
                if !proc.isRunning { failed = true }
                if !failed { Thread.sleep(forTimeInterval: 0.5) }
            }
            if let servedURL = servedURL, proc.isRunning {
                refreshFacts(node: node)
                entryURL = servedURL
                AppLog.shared.log("dsh web is up on \(servedURL.absoluteString) (node=\(node))")
                // Record it (pid + port + launch token) so a later run can
                // reap it if this process never got to stop it.
                Self.writeRecord(pid: proc.processIdentifier, port: port, token: webToken)
                return servedURL
            }
            failed = true

            if failed, node != explicitNode, let bundled, node != bundled {
                // OS node failed to boot dsh web; the bundled runtime is the
                // guarantee that the app starts.
                proc.terminate()
                AppLog.shared.log("node \(node) failed to start dsh web; retrying with bundled \(bundled)")
                attempt = bundled
                continue
            }

            proc.terminate()
            spawned = false
            process = nil
            if failed {
                let tail = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
                let last = tail.split(separator: "\n").suffix(5).joined(separator: "\n")
                throw NSError(domain: "DSHShell", code: 4, userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.exited", last)])
            }
            throw NSError(domain: "DSHShell", code: 5, userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.timeout", logPath)])
        }
        throw NSError(domain: "DSHShell", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("err.noNode")])
    }

    // MARK: spawn record (leftover cleanup)

    /// One dsh web this shell spawned: pid, port and its launch token.
    /// `appPid` is the shell instance that spawned it — a live sibling sharing the
    /// same DSH_HOME (dev + release launched with an explicit DSH_HOME) still owns
    /// its own server, so its record must never be reaped.
    private struct Record: Codable {
        var pid: Int32
        var port: Int
        var token: String?
        var appPid: Int32?
    }

    /// `$DSH_HOME/oh-my-dsh/shell/dsh-web.json` — the instance this shell spawned last.
    private static func recordPath() -> String {
        let dir = ShellPaths.shellDir()
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return (dir as NSString).appendingPathComponent("dsh-web.json")
    }

    private static func writeRecord(pid: Int32, port: Int, token: String?) {
        let record = Record(pid: pid, port: port, token: token,
                            appPid: ProcessInfo.processInfo.processIdentifier)
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: URL(fileURLWithPath: recordPath()), options: .atomic)
    }

    private static func readRecord() -> Record? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: recordPath())) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private static func removeRecord() {
        try? FileManager.default.removeItem(atPath: recordPath())
    }

    /// Kill the dsh web a PREVIOUS run of this shell left behind.
    ///
    /// `stop()` only runs on a clean exit, so a crash or a Force Quit leaves the
    /// instance running (observed: leftovers holding ports for days, and one of
    /// them held 3080 and made every later run adopt a server it could not
    /// authenticate to). The record carries the launch token, which is random per
    /// process: answering the token URL proves the pid is still OUR instance, so a
    /// recycled pid can never be killed by mistake.
    private func reapRecordedOrphan() {
        guard let record = Self.readRecord() else { return }
        defer { Self.removeRecord() }
        let selfPid = ProcessInfo.processInfo.processIdentifier
        guard record.pid > 0, record.pid != selfPid else { return }
        // A live sibling shell (dev + release sharing an explicit DSH_HOME) still
        // owns the server it spawned — never reap that one.
        if let appPid = record.appPid, appPid != selfPid, kill(appPid, 0) == 0 { return }
        guard kill(record.pid, 0) == 0 else { return }   // already gone
        guard let token = record.token, !token.isEmpty,
              Self.tokenAccepted(port: record.port, token: token) else { return }
        AppLog.shared.log("reaping dsh web left by a previous run (pid \(record.pid), port \(record.port))")
        kill(record.pid, SIGTERM)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && kill(record.pid, 0) == 0 && Self.portOpen(record.port) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if Self.portOpen(record.port) {
            kill(record.pid, SIGKILL)
            AppLog.shared.log("orphaned dsh web did not exit in time; SIGKILL sent")
        }
    }

    /// True when `port` answers the recorded launch token (dsh >= 0.1.2 answers
    /// 303 to /?token=…; the redirect is followed, so 200 also counts).
    private static func tokenAccepted(port: Int, token: String) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/?token=\(token)") else { return false }
        let semaphore = DispatchSemaphore(value: 0)
        var status = -1
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.httpMethod = "GET"
        let task = tokenProbeSession.dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? -1
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 3)
        task.cancel()
        return status == 200 || status == 302 || status == 303
    }

    private static func portOpen(_ port: Int) -> Bool {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CFSwapInt16HostToBig(UInt16(port))
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return rc == 0
    }

    /// Stop the server we spawned. Never touches a server we did not spawn.
    /// Waits briefly for a graceful exit, then escalates to SIGKILL.
    func stop() {
        guard spawned, let proc = process else { return }
        AppLog.shared.log("stopping spawned dsh web (pid \(proc.processIdentifier))")
        proc.terminate()
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && proc.isRunning {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
            AppLog.shared.log("dsh web did not exit in time; SIGKILL sent")
        } else {
            AppLog.shared.log("dsh web exited cleanly")
        }
        spawned = false
        process = nil
        // The launch token died with the process: never let a later reload (or
        // a panel RPC) reuse the old entry URL / token (issue #6).
        entryURL = nil
        Self.removeRecord()
    }
}

// MARK: - Shared host RPC (project directory)

/// The shell's shared notion of the active project directory. It follows the
/// session the user is currently viewing in dsh web (see the dshSession
/// message handler): switching to a session under another workspace re-roots
/// the preview tree, the terminal's start directory and the wiki root.
enum ProjectDirectory {
    static var current: String?
    static func set(_ path: String) {
        let std = (path as NSString).standardizingPath
        if current != std {
            current = std
            AppLog.shared.log("project directory set: \(std)")
        }
    }
}

/// Resolve the active dsh session's working directory via the host RPC
/// (same protocol the web client uses: HTTP POST /api/session.list with a
/// `client-request` envelope). Used by the preview panel's project tree, the
/// terminal panel's session start directory and the wiki root.
enum DSHSessionRPC {
    /// dsh 0.1.2+ persists workspaces (path + member sessions) under
    /// $DSH_HOME/storages/workspace.json. Read it to recover a session's project
    /// directory without the live API. That layout is PRIVATE to dsh, so the read
    /// goes through DshWorkspaceStore (domain name/version gate + diagnostic log)
    /// instead of parsing the file a third time. With a sessionId, returns the path
    /// of a workspace containing it; otherwise the most recently updated existing one.
    static func persistedWorkspacePath(sessionId: String?) -> String? {
        let items = DshWorkspaceStore.persistedItems(log: { AppLog.shared.log($0) })
        let fm = FileManager.default
        func existingPath(_ item: [String: Any]) -> String? {
            guard let path = item["path"] as? String, !path.isEmpty,
                  fm.fileExists(atPath: path) else { return nil }
            return path
        }
        func updatedAt(_ item: [String: Any]) -> String { (item["updatedAt"] as? String) ?? "" }
        if let sid = sessionId, !sid.isEmpty {
            let hit = items
                .filter { ($0["sessionIds"] as? [String])?.contains(sid) == true }
                .compactMap { item -> ([String: Any], String)? in
                    guard let path = existingPath(item) else { return nil }
                    return (item, path)
                }
                .max { updatedAt($0.0) < updatedAt($1.0) }
            if let path = hit?.1 { return path }
        }
        return items
            .compactMap { item -> ([String: Any], String)? in
                guard let path = existingPath(item) else { return nil }
                return (item, path)
            }
            .max { updatedAt($0.0) < updatedAt($1.0) }?.1
    }

    /// Query the session list and pick the most relevant session's working
    /// directory — running sessions first, then the most recently updated
    /// non-blank one. Blocks on a background caller; nil when unresolved.
    /// Works on both dsh API generations (see DshWebRPC): on dsh >= 0.1.2 the live
    /// call needs the launch-token cookie, and a nil result still falls back to the
    /// persisted workspace store.
    static func fetchActiveSessionCwd(port: Int, timeout: TimeInterval = 6) -> String? {
        var result: String?
        if let value = DshWebRPC.call(DshWebRPC.sessionList, [:], port: port, timeout: timeout),
           let items = value["items"] as? [[String: Any]] {
            // Ignore throwaway sessions whose working dir lives under the system
            // temp folder (e.g. leftover `chan-e2e-*` dirs from channel E2E tests)
            // so the terminal never defaults into them. If every candidate is
            // temp-only, return nothing and let the caller fall back to home.
            let tmpPrefix = FileManager.default.temporaryDirectory.standardizedFileURL.path
            let real = items.compactMap { session -> [String: Any]? in
                guard (session["blank"] as? Bool) != true,
                      let cwd = session["cwd"] as? String,
                      !(cwd as NSString).standardizingPath.hasPrefix(tmpPrefix) else { return nil }
                return session
            }
            let running = real.filter { ($0["running"] as? Bool) == true }
            let pool = running.isEmpty ? real : running
            result = pool
                .sorted { ($0["updatedAt"] as? Double ?? 0) > ($1["updatedAt"] as? Double ?? 0) }
                .first?["cwd"] as? String
        }
        // No token / older-method-less server: fall back to the persisted store.
        if result == nil { result = persistedWorkspacePath(sessionId: nil) }
        return result
    }

    /// The working directory of one specific session (session list lookup by
    /// id) — used to follow the session the user just opened in dsh web.
    static func fetchSessionCwd(port: Int, sessionId: String, timeout: TimeInterval = 6) -> String? {
        var result: String?
        if let value = DshWebRPC.call(DshWebRPC.sessionList, [:], port: port, timeout: timeout),
           let items = value["items"] as? [[String: Any]] {
            result = items.first { ($0["sessionId"] as? String) == sessionId }?["cwd"] as? String
        }
        // Fall back to the persisted workspace store, mapping the session id to
        // its containing workspace.
        if result == nil { result = persistedWorkspacePath(sessionId: sessionId) }
        return result
    }

    /// Resolve on a background queue, then call the completion on the main
    /// queue (nil when unresolved). Prefers the shared `ProjectDirectory`
    /// (kept in sync with the session the user is viewing); falls back to a
    /// live `session.list` query and caches its result.
    static func resolveProjectDirectory(port: Int, timeout: TimeInterval = 6,
                                        completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if let current = ProjectDirectory.current,
               FileManager.default.fileExists(atPath: current) {
                DispatchQueue.main.async { completion(current) }
                return
            }
            let cwd = fetchActiveSessionCwd(port: port, timeout: timeout)
            DispatchQueue.main.async {
                if let cwd = cwd { ProjectDirectory.set(cwd) }
                completion(cwd)
            }
        }
    }
}

// MARK: - App delegate

/// 关闭页签时 CEF（窗口化模式）会关闭宿主主窗口 → AppKit 误判
/// "last window closed" 而退出。此标记在 CEF 关闭浏览器期间有效，
/// applicationShouldTerminate 据此取消退出并恢复主窗口。
var g_cefClosingWindow = false

/// Result of the home-isolation decision made before AppKit/ShellConfig exist.
struct HomeIsolationBoot {
    let explicitHome: Bool
    let result: ShellPaths.HomeMoveResult?
    let isolatedHome: String
    let officialHome: String
}

/// Runs at process entry BEFORE NSApplication / AppDelegate / ShellConfig.
/// AppDelegate's stored ServerManager creates L10n strings during init, which
/// reads ShellConfig; if the home were chosen in applicationDidFinishLaunching
/// that first read would already have written config.json to the wrong home.
enum HomeIsolationBootstrap {
    static var isDevBuild: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "DSHDevBuild") as? String) == "1"
    }
    static var preferenceKey: String {
        isDevBuild ? "ohMyDshUseOfficialHome.dev" : "ohMyDshUseOfficialHome"
    }

    /// Decide DSH_HOME + run the marker-guarded migration:
    ///   - explicit DSH_HOME always wins (no auto-migration);
    ///   - official-mode preference uses ~/.dsh (dev ~/.dsh-dev);
    ///   - otherwise isolated ~/.oh-my-dsh (dev ~/.oh-my-dsh-dev), migrating once.
    static func apply(appVersion: String?) -> HomeIsolationBoot {
        let env = ProcessInfo.processInfo.environment
        let explicit = env["DSH_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let official = isDevBuild ? ShellPaths.legacyDevHome() : ShellPaths.officialHome()
        let isolated = ShellPaths.defaultAppHome(dev: isDevBuild)
        if !explicit.isEmpty {
            AppLog.shared.log("home isolation: explicit DSH_HOME=\(explicit) (no auto-migration)")
            return HomeIsolationBoot(explicitHome: true, result: nil, isolatedHome: explicit, officialHome: official)
        }
        if UserDefaults.standard.bool(forKey: preferenceKey) {
            setenv("DSH_HOME", official, 1)
            AppLog.shared.log("home isolation: official mode DSH_HOME=\(official)")
            return HomeIsolationBoot(explicitHome: false, result: nil, isolatedHome: isolated, officialHome: official)
        }
        let result = ShellPaths.migrateIsolatedHome(from: official, to: isolated, appVersion: appVersion)
        if result.moved {
            AppLog.shared.log("home isolation: migrated \(result.from) -> \(result.to)")
        } else if result.reason == "failed" {
            setenv("DSH_HOME", official, 1)
            AppLog.shared.log("home isolation: migration failed, falling back to \(official)")
            return HomeIsolationBoot(explicitHome: false, result: nil, isolatedHome: isolated, officialHome: official)
        } else {
            AppLog.shared.log("home isolation: DSH_HOME=\(isolated) (\(result.reason))")
        }
        setenv("DSH_HOME", isolated, 1)
        return HomeIsolationBoot(explicitHome: false,
                                 result: result.moved ? result : nil,
                                 isolatedHome: isolated, officialHome: official)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate,
                         WKScriptMessageHandler, NSSplitViewDelegate, NSWindowDelegate {

    private let server = ServerManager()
    private var didSpawnServer = false
    private var autoUpgradeMenuItem: NSMenuItem!
    /// "Check & Upgrade dsh…" menu item (⌘U) — greyed out while an upgrade is
    /// busy so the user cannot start a manual check concurrently.
    private var checkUpgradeMenuItem: NSMenuItem!
    // Stepwise / staged upgrade state: at most one check→download→apply flow
    // runs at a time; upgradeCancelToken lets the user abort an in-flight
    // download before the final (confirmed) in-place install.
    private var upgradeInFlight = false {
        didSet { refreshCheckUpgradeEnabled() }
    }
    /// True while an AUTO round is actively running its background detection /
    /// download. Keeps "Check & Upgrade dsh" greyed out so it cannot be
    /// clicked mid auto-upgrade. (Manual rounds grey it via upgradeInFlight.)
    private var autoUpgradeRunning = false {
        didSet { refreshCheckUpgradeEnabled() }
    }
    private var upgradeCancelToken: UpgradeCancelToken?
    /// Auto-upgrade "remind me later" timer (scheduled when the user defers an
    /// auto offer; fires scheduleAutoUpgradeIfNeeded again after ~2h).
    private var autoUpgradeReminderTimer: Timer?
    /// Keep "Check & Upgrade dsh" enabled only when nothing upgrade-related is
    /// running (auto round or an in-flight download/apply).
    private func refreshCheckUpgradeEnabled() {
        checkUpgradeMenuItem?.isEnabled = !(autoUpgradeRunning || upgradeInFlight)
    }
    /// Where a check→download→apply round was started (drives how "Later" and
    /// the throttle behave).
    enum UpgradeOrigin { case manual, auto }
    /// Test hook: when DSH_AUTO_UPGRADE_NOW=1, the auto-upgrade runs on every
    /// launch (throttle ignored) and never writes a next-run timestamp, so the
    /// flow can be exercised repeatedly without clearing UserDefaults.
    private var forceAutoUpgradeNow: Bool {
        ProcessInfo.processInfo.environment["DSH_AUTO_UPGRADE_NOW"] == "1"
    }
    private var previewToggleMenuItem: NSMenuItem?
    private var terminalToggleMenuItem: NSMenuItem?
    private var wikiToggleMenuItem: NSMenuItem?
    private var tasksToggleMenuItem: NSMenuItem?
    /// The three View → Appearance menu items (system/light/dark), so their
    /// checkmarks stay in sync with AppTheme.current.
    private var appearanceMenuItems: [NSMenuItem] = []
    private var browserToggleMenuItem: NSMenuItem?
    private var channelToggleMenuItem: NSMenuItem?
    private var reviewToggleMenuItem: NSMenuItem?
    private var projectsToggleMenuItem: NSMenuItem?
    private var requirementsToggleMenuItem: NSMenuItem?
    private var workstreamsToggleMenuItem: NSMenuItem?
    private var skillsToggleMenuItem: NSMenuItem?
    /// Activity-bar entries (leftmost icon strip). "项目" comes first (design D4).
    private var projectsBarButton: ActivityBarButton!
    private var requirementsBarButton: ActivityBarButton!
    private var workstreamsBarButton: ActivityBarButton!
    private var previewBarButton: ActivityBarButton!
    private var closeTabMenuItem: NSMenuItem?
    private var terminalBarButton: ActivityBarButton!
    private var wikiBarButton: ActivityBarButton!
    private var tasksBarButton: ActivityBarButton!
    private var browserBarButton: ActivityBarButton!
    private var channelBarButton: ActivityBarButton!
    private var reviewBarButton: ActivityBarButton!
    private var skillsBarButton: ActivityBarButton!

    private var window: NSWindow!
    private var webView: WKWebView!
    private var splitView: NSSplitView!
    private var previewPanel: FilePanelController!
    private var terminalPanel: TerminalPanelController!
    private var wikiPanel: WikiPanelController!
    private var tasksPanel: IssueRunnerPanelController!
    private var browserPanel: BrowserPanelController!
    private var channelPanel: ChannelPanelController!
    private var reviewPanel: ReviewPanelController!
    private var projectsPanel: ProjectsPanelController!
    private var requirementsPanel: RequirementsPanelController!
    private var workstreamsPanel: WorkstreamsPanelController!
    private var skillsPanel: SkillsPanelController!
    /// Browser panel localhost REST API (Agent / user curl). Runs from launch.
    private var browserAPIServer: BrowserAPIServer!
    private var browserAPIBridge: BrowserAPIBridge!
    /// CEF 消息泵定时器（external_message_pump 模式需要周期性驱动）。
    private var cefPumpTimer: Timer?

    /// Which panel occupies the right-side slot (none = hidden). The preview,
    /// terminal, wiki, tasks and browser panels share one slot; the activity
    /// bar toggles between them, and they are mutually exclusive.
    enum RightPanel { case none, preview, terminal, wiki, tasks, browser, channel, review, skills, projects, requirements, workstreams }
    private var rightPanel: RightPanel = .none
    /// Set by prepareSessionSnapshot() when session snapshots need the user's
    /// attention (unavailable runtime / an unfinished rollback). Surfaced by the
    /// snapshot UI; logged at launch either way.
    private var snapshotNotice: String?
    /// Shell-data entries moved by the launch-time layout migration. Empty on a
    /// fresh install or an already-migrated home, so the post-launch notice is
    /// only shown when something actually moved.
    private var storageMigrationEntries: [String] = []
    /// Set when this launch moved the whole dsh home to the isolated directory
    /// (~/.dsh -> ~/.oh-my-dsh / dev equivalents). Drives the one-time notice.
    private var homeMigrationInfo: ShellPaths.HomeMoveResult?
    /// True when the user explicitly set DSH_HOME (we must never override or auto-migrate).
    private var homeWasExplicit = false
    private var homeModePreferenceKey: String { HomeIsolationBootstrap.preferenceKey }
    /// Called once before app.run() with the result of the pre-AppKit bootstrap.
    func applyHomeIsolationBoot(_ boot: HomeIsolationBoot) {
        homeWasExplicit = boot.explicitHome
        homeMigrationInfo = boot.result
    }
    /// Whether this launch should use the isolated home rather than the official default.
    private var usesIsolatedHome: Bool {
        !homeWasExplicit && !UserDefaults.standard.bool(forKey: homeModePreferenceKey)
    }
    /// One post-boot tree capture per launch (see captureRuntimeTree).
    private var didCaptureRuntimeTree = false
    /// The session whose "open in dsh" is currently being attempted, so a retry
    /// chain and a fresh click for the same id cannot overlap (see openDSHSession).
    private var openInFlight: String?
    /// The session the user is currently viewing in dsh web (posted by the
    /// dshSession tracker). Panel buttons hand their prompt to THIS conversation.
    private var activeSessionId: String?
    /// The「会话快照…」window (created lazily).
    private var snapshotWindowController: SnapshotWindowController?
    /// Oldest dsh generation this shell still adapts to (core keeps both API
    /// surfaces and the review reader understands every log generation). A
    /// snapshot whose dsh is older than this may only be rolled back data-only.
    private static let minSupportedDshVersion = "0.1.2-rc.1"
    /// Re-entrancy guard for window widening (see ensureWebViewWidth).
    private var isWideningWindow = false
    /// True while the right panel is being laid out programmatically (panel
    /// switch / width application). The divider resize callback must NOT save
    /// the width then — only a genuine user drag updates the saved width,
    /// otherwise a programmatic re-layout would clobber it with the default.
    private var isProgrammaticPanelLayout = false
    /// Minimum web-view width. dsh web auto-collapses its left sidebar below
    /// its LG breakpoint (1024pt); keeping the web view at 1100pt leaves a
    /// comfortable margin so the sidebar never folds away.
    private let minWebViewWidth: CGFloat = 1100
    /// **Minimum** allowed width of the right panel slot. 560 is a comfortable
    /// reading floor; a panel's own minimum (300/260) is never higher, but we
    /// still take the max so a panel can raise the floor if it ever needs to.
    private static let rightPanelMinWidth: CGFloat =
        max(560,
            max(FilePanelController.minWidth,
                max(TerminalPanelController.minWidth,
                    max(WikiPanelController.minWidth,
                        max(IssueRunnerPanelController.minWidth,
                            max(BrowserPanelController.minWidth,
                                max(ChannelPanelController.minWidth,
                                    max(ReviewPanelController.minWidth,
                                        max(SkillsPanelController.minWidth,
                                            max(ProjectsPanelController.minWidth,
                                                max(RequirementsPanelController.minWidth,
                                                    WorkstreamsPanelController.minWidth)))))))))))
    /// *Initial* panel width when the user has never chosen one. The user's
    /// saved/dragged width always wins (clamped to the minimum above); this is
    /// only the first-run width. Deliberately NOT window-relative: a "half the
    /// window" default made the width chase the window, flip-flopping on toggle.
    private static let rightPanelDefaultWidth: CGFloat = 560
    /// Width of the activity bar (leftmost/rightmost icon strip).
    private let activityBarWidth: CGFloat = 48

    // Status overlay (shown while the server boots / on errors)
    private var statusView: NSView!
    private var statusLabel: NSTextField!
    private var statusSpinner: NSProgressIndicator!
    private var retryButton: NSButton!

    // MARK: Lifecycle

    /// QA 调试开关：--ui-debug 参数（open --args 场景）或 DSH_UI_DEBUG 环境变量。
    /// 启用后打开浏览器面板并在面板渲染后 dump 视图层级 + 截图。
    private var uiDebug: Bool {
        ProcessInfo.processInfo.environment["DSH_UI_DEBUG"] == "1" ||
        CommandLine.arguments.contains("--ui-debug")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.shared.log("launch: didFinishLaunching begin (NSApp=\(NSStringFromClass(type(of: NSApp))))")
        // 单实例约束：两个 App 副本共用同一 CEF 用户数据目录（~/.dsh/browser），
        // 同时启动会让 Chromium 争抢同一 profile、互相异常终止（表现为
        // "Chromium didn't shut down correctly."）。若已有其他实例在跑，聚焦它并
        // 立即退出本实例（本检查在最前，此时尚未拉起 dsh web / CEF / channel，
        // 直接 exit 无副作用、也不会碰共享 profile）。开发版（isDevBuild）已用独立
        // CEF profile，可与正式版并存，故跳过单实例退出。
        if !isDevBuild,
           let bundleId = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
               .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            AppLog.shared.log("single-instance: another instance running (pid \(existing.processIdentifier)); activating & exiting")
            existing.activate(options: [.activateAllWindows])
            exit(0)
        }
        NSApp.setActivationPolicy(.regular)
        // 独立 dsh 主目录已在进程入口（HomeIsolationBootstrap）决定并迁移完成，
        // 早于 AppDelegate/ServerManager/L10n/ShellConfig 的首次初始化；这里只需处理开发版端口。
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        applyDevIsolation()
        // 壳层数据收敛：$DSH_HOME 根 -> $DSH_HOME/oh-my-dsh/（幂等，见
        // docs/design/shell/storage-layout-refactor.md）。必须在任何 ShellConfig 读取之前完成。
        let layoutMoved = ShellPaths.migrateLegacyLayout(home: dshDataHome, appVersion: appVersion)
        if !layoutMoved.isEmpty {
            storageMigrationEntries = layoutMoved
            AppLog.shared.log("shell data layout migrated: " + layoutMoved.joined(separator: ", "))
        }
        if isDevBuild { migrateLegacyDevBrowserProfile(toHome: dshDataHome) }
        // Snapshot the real system language BEFORE overriding AppleLanguages.
        L10n.captureSystemLang()
        // Make the WebView's navigator.language follow the shell language so
        // the dsh web page UI matches (dsh web defaults to browser language).
        UserDefaults.standard.set([L10n.isZh ? "zh-CN" : "en-US"], forKey: "AppleLanguages")
        // Apply the persisted appearance before any window is created, so the
        // first frame already uses the right theme (no flash of the default).
        AppTheme.apply()
        installSignalHandlers()
        buildMenu()
        AppLog.shared.log("launch: menu built")
        // Provision built-in skills into the global dsh home before dsh web starts,
        // so the agent can discover them in any workspace. Best-effort; never blocks.
        SkillInstaller.installBuiltinSkills()
        buildWindow()
        AppLog.shared.log("launch: window built")
        AppLog.shared.log("app did finish launching (lang=\(L10n.lang) followSystem=\(!L10n.hasExplicitChoice) AppleLanguages=\(UserDefaults.standard.array(forKey: "AppleLanguages") ?? []))")
        startServer()
        startCEF()
        startBrowserAPIServer()
        // Channel runners start once the server is up (see startServer): they
        // need its actual port and, on dsh 0.1.2+, its advertised launch token.
        showOnboardingIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        // Post-launch, non-blocking notice only when the layout migration
        // actually moved something (a fresh install moves nothing).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if self?.homeMigrationInfo != nil {
                self?.presentHomeMigrationNoticeIfNeeded()
            } else {
                self?.presentStorageMigrationNoticeIfNeeded()
            }
        }
    }

    /// Route SIGTERM/SIGINT/SIGHUP (kill, logout, system shutdown) through the
    /// normal quit path so the spawned server is always cleaned up.
    private func installSignalHandlers() {
        signal(SIGTERM) { _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
        signal(SIGINT) { _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
        signal(SIGHUP) { _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 关闭页签时 CEF（窗口化模式）会关闭宿主主窗口 → AppKit 触发
    /// "last window closed" 检查 → 误退出。用标记区分：CEF 引发的退出
    /// 取消并恢复主窗口；用户主动关闭窗口照常退出。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if g_cefClosingWindow {
            AppLog.shared.log("terminate: cancelled (CEF closing window)")
            if let w = window, !w.isVisible {
                // 延迟恢复：CEF 关闭流程可能异步二次关窗，等它收尾再恢复。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if !w.isVisible { w.makeKeyAndOrderFront(nil) }
                }
            }
            return .terminateCancel
        }
        AppLog.shared.log("terminate: applicationShouldTerminate (user-initiated)\n" + Thread.callStackSymbols.prefix(10).joined(separator: "\n"))
        return .terminateNow
    }

    /// 拦截 CEF 误关主窗口（若走 performClose 路径；[window close] 直接关则
    /// 由 applicationShouldTerminate 的恢复兜底）。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if g_cefClosingWindow, sender === window {
            AppLog.shared.log("terminate: windowShouldClose blocked (CEF)")
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        let w = notification.object as? NSWindow
        AppLog.shared.log("terminate: windowWillClose title=\(w?.title ?? "?") visible=\(w?.isVisible ?? false)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.shared.log("terminate: begin")
        // Flush any debounced ShellConfig writes before exit.
        ShellConfig.shared.flushNow()
        terminalPanel?.shutdownAll()
        browserPanel?.shutdownAll()
        browserAPIServer?.stop()
        stopChannelRunners()
        cefPumpTimer?.invalidate()
        CEFShim.shutdown()
        if didSpawnServer { server.stop() }
        // WKWebView's cookie store outlives the process and dsh mints a fresh
        // cookie per launch, so leave none of ours behind (see DshWebCookieJanitor).
        DshWebCookieJanitor.purgeAll { AppLog.shared.log($0) }
        AppLog.shared.log("terminate: done")
    }

    // MARK: Window

    private func buildWindow() {
        AppLog.shared.log("launch: buildWindow begin")
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "oh-my-dsh (DeepSeek Harness)"
        window.contentView = content
        window.delegate = self  // NSWindowDelegate（windowWillClose 诊断 / CEF 误关拦截）
        // Minimum window width keeps the web view ≥ minWebViewWidth even with
        // the panel hidden (activity bar takes activityBarWidth), so shrinking
        // the window can never fold dsh's sidebar away.
        window.minSize = NSSize(width: minWebViewWidth + activityBarWidth, height: 480)
        window.center()
        window.setFrameAutosaveName("oh-my-dshMainWindow")
        window.makeKeyAndOrderFront(nil)

        buildStatusOverlay()
        buildSplitView()
        // Self-test hook (debugging / QA only): opens one or more paths
        // (comma-separated) in the preview panel at launch when
        // DSH_PREVIEW_TEST_PATH is set.
        if let testPath = ProcessInfo.processInfo.environment["DSH_PREVIEW_TEST_PATH"], !testPath.isEmpty {
            for p in testPath.split(separator: ",") where !p.isEmpty {
                previewPanel.open(path: String(p))
            }
            setRightPanel(.preview)
            AppLog.shared.log("preview self-test path: \(testPath)")
        }
        // Terminal self-test hook (debugging / QA only): opens the terminal
        // panel at launch when DSH_TERMINAL_TEST=1 is set.
        if ProcessInfo.processInfo.environment["DSH_TERMINAL_TEST"] == "1" {
            setRightPanel(.terminal)
            AppLog.shared.log("terminal self-test enabled")
        }
        // Wiki self-test hook (debugging / QA only): opens the wiki panel at
        // launch when DSH_WIKI_TEST=1 is set. Optionally point the panel at a
        // fixture wiki root with DSH_WIKI_TEST_PATH=<dir> instead of resolving
        // the active session's project directory.
        if ProcessInfo.processInfo.environment["DSH_WIKI_TEST"] == "1" {
            setRightPanel(.wiki)
            AppLog.shared.log("wiki self-test enabled")
        }
        // Browser self-test hook (debugging / QA only): opens the browser
        // panel at launch when DSH_BROWSER_TEST=1 is set.
        if uiDebug || ProcessInfo.processInfo.environment["DSH_BROWSER_TEST"] == "1" {
            setRightPanel(.browser)
            AppLog.shared.log("browser self-test enabled")
        }
        // Review self-test hook (debugging / QA only): opens the change-audit
        // panel when DSH_REVIEW_TEST=1. Deliberately LAST so it also wins under
        // --ui-debug/DSH_UI_DEBUG=1, whose browser-panel default would otherwise
        // take the slot (and the panel snapshot along with it).
        if ProcessInfo.processInfo.environment["DSH_REVIEW_TEST"] == "1" {
            setRightPanel(.review)
            AppLog.shared.log("review self-test enabled")
        }
        // Skills self-test hook (debugging / QA): opens the skills manager.
        // DSH_SKILLS_TEST_ROOT points the panel's user root at a fixture home.
        if ProcessInfo.processInfo.environment["DSH_SKILLS_TEST"] == "1" {
            setRightPanel(.skills)
            AppLog.shared.log("skills self-test enabled")
        }
        // Projects self-test hook (debugging / QA): opens the Projects panel.
        // DSH_PROJECTS_TEST_ROOT points it at a fixture projects root without
        // touching shell/config.json (see ProjectsCore.envRootKey).
        if ProcessInfo.processInfo.environment["DSH_PROJECTS_TEST"] == "1" {
            setRightPanel(.projects)
            AppLog.shared.log("projects self-test enabled")
        }
        // Requirements pool self-test hook (debugging / QA): DSH_REQUIREMENTS_TEST=1.
        if ProcessInfo.processInfo.environment["DSH_REQUIREMENTS_TEST"] == "1" {
            setRightPanel(.requirements)
            AppLog.shared.log("requirements self-test enabled")
        }
        // Workstreams panel self-test hook (debugging / QA): DSH_WORKSTREAMS_TEST=1.
        if ProcessInfo.processInfo.environment["DSH_WORKSTREAMS_TEST"] == "1" {
            setRightPanel(.workstreams)
            AppLog.shared.log("workstreams self-test enabled")
        }
        // Tasks self-test hook (debugging / QA): opens the task panel. With
        // DSH_TASKS_TEST_PATH=<repo> it loads that repo's .dsh/tasks/ board
        // instead of waiting for the workspace to resolve (fixture QA).
        if ProcessInfo.processInfo.environment["DSH_TASKS_TEST"] == "1" {
            setRightPanel(.tasks)
            AppLog.shared.log("tasks self-test enabled")
        }
        // Panel sweep hook (QA only): DSH_PANEL_TEST="projects,files,terminal,wiki,
        // tasks,browser,channel,review,skills" shows every named panel in sequence,
        // so a dsh upgrade can be checked end to end (with DSH_UI_DEBUG=1 each one
        // also writes panel-<label>-debug.png). The one-panel hooks above only
        // cover eight of the nine panels, and the ones they miss (tasks, channel)
        // are exactly the ones with no menu shortcut reachable from a script.
        if let sweep = ProcessInfo.processInfo.environment["DSH_PANEL_TEST"], !sweep.isEmpty {
            runPanelSweep(sweep)
        }
    }

    /// Sequentially show the panels named in a comma-separated DSH_PANEL_TEST
    /// list, one every few seconds (QA hook — see buildSplitView).
    private func runPanelSweep(_ list: String) {
        let names = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        AppLog.shared.log("panel sweep: \(names.joined(separator: ","))")
        for (index, name) in names.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0 + Double(index) * 5.0) { [weak self] in
                guard let self = self else { return }
                guard let panel = Self.panelNamed(name) else {
                    AppLog.shared.log("panel sweep: unknown panel '\(name)'")
                    return
                }
                self.setRightPanel(panel)
                AppLog.shared.log("panel sweep: showing \(name)")
            }
        }
    }

    /// Map a DSH_PANEL_TEST name onto its panel (QA hook).
    private static func panelNamed(_ name: String) -> RightPanel? {
        switch name.lowercased() {
        case "files", "preview", "文件": return .preview
        case "terminal", "终端": return .terminal
        case "wiki", "知识库": return .wiki
        case "tasks", "任务": return .tasks
        case "browser", "浏览器": return .browser
        case "channel", "通道": return .channel
        case "review", "审查": return .review
        case "skills", "技能": return .skills
        case "projects", "项目": return .projects
        case "requirements", "需求池": return .requirements
        case "workstreams", "事项": return .workstreams
        default: return nil
        }
    }

    /// Build the activity bar (leftmost icon strip) + the main split view:
    /// WKWebView (middle) + preview panel (right). The preview panel starts
    /// hidden; it expands when a file link is clicked or the bar/menu toggles.
    private func buildSplitView() {
        AppLog.shared.log("launch: buildSplitView begin")
        guard let content = window.contentView else { return }

        previewPanel = FilePanelController()
        AppLog.shared.log("launch: previewPanel created")
        previewPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        previewPanel.serverPortProvider = { [weak self] in self?.server.port ?? 3080 }
        previewPanel.onTabsChanged = { [weak self] in self?.updateCloseTabMenuState() }
        // Files 面板 → dsh web 输入框：右键「添加到对话」把文件/文件夹作为 @ 引用
        // 追加到草稿（引用语法与相对路径由面板的 ComposerReference 决定）。
        previewPanel.onAddToConversation = { [weak self] reference in
            self?.insertComposerReference(reference)
        }

        terminalPanel = TerminalPanelController()
        AppLog.shared.log("launch: terminalPanel created")
        terminalPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        terminalPanel.serverPortProvider = { [weak self] in self?.server.port ?? 3080 }

        wikiPanel = WikiPanelController()
        AppLog.shared.log("launch: wikiPanel created")
        wikiPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        wikiPanel.serverPortProvider = { [weak self] in self?.server.port ?? 3080 }
        // The panel can flip the auto-update setting via its first-generation
        // prompt; rebuild the menu so the checkbox stays in sync.
        wikiPanel.onAutoUpdateSettingChanged = { [weak self] in self?.buildMenu() }

        tasksPanel = IssueRunnerPanelController()
        AppLog.shared.log("launch: tasksPanel created")
        tasksPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        tasksPanel.serverPortProvider = { [weak self] in self?.server.port ?? 3080 }
        tasksPanel.workspacePath = { [weak self] in self?.activeWorkspacePath() }
        // The task panel's session actions: both land in machinery the shell has
        // had all along — the dsh-web session bridge (ChannelPanel uses it) and the
        // audit panel, which can be pointed at any session.
        tasksPanel.onOpenSession = { [weak self] sessionId in
            // A failure comes back to the TASK panel's status line (see reportStatus):
            // the click happened there, so the answer has to appear there.
            self?.openDSHSession(sessionId, report: { [weak self] message in
                self?.tasksPanel?.reportStatus(message)
            })
        }
        tasksPanel.onReviewSession = { [weak self] sessionId in
            guard let self = self else { return }
            self.setRightPanel(.review)
            self.reviewPanel.setActiveSession(sessionId)
        }
        // Running tasks are invisible while the tasks panel is closed: the activity
        // bar gets a dot, and a task that finishes while the app is in the
        // background asks for attention (dock bounce + badge, no permission needed).
        tasksPanel.onRunStateChanged = { [weak self] busy in
            self?.tasksBarButton?.showsActivityDot = busy
        }
        tasksPanel.onTaskFinished = { [weak self] workspace, title, ok in
            self?.taskFinished(workspace: workspace, title: title, ok: ok)
        }
        // Another workspace is running a task: jump to it (the same re-root
        // primitive the Projects panel's quick entries use).
        tasksPanel.onSelectWorkspace = { [weak self] path in
            guard let self = self else { return }
            AppLog.shared.log("tasks: switching to the workspace running a task: " + path)
            _ = self.adoptProjectDirectory(path)
        }
        // 任务面板的本地 API（技能 task-todo / curl）建完任务时把面板亮出来：
        // 用户刚要求建的任务，就落在眼前的那块面板上。
        tasksPanel.onShowPanel = { [weak self] in
            self?.setRightPanel(.tasks)
        }

        browserPanel = BrowserPanelController()
        AppLog.shared.log("launch: browserPanel created")
        browserPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        channelPanel = ChannelPanelController()
        AppLog.shared.log("launch: channelPanel created")
        channelPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        channelPanel.workspacePath = { [weak self] in self?.activeWorkspacePath() }
        channelPanel.channelLoginRunner = { [weak self] channelId, onQRUrl, completion in
            self?.runChannelLogin(channelId: channelId, onQRUrl: onQRUrl, completion: completion)
        }
        channelPanel.channelUnbind = { [weak self] channelId in
            self?.unbindChannel(channelId: channelId)
        }
        channelPanel.channelLoginCancel = { [weak self] channelId in
            self?.cancelChannelLogin(channelId: channelId)
        }
        // Panel → web session link: clicking a session's "open in dsh" drives the
        // web view to switch to that session.
        channelPanel.onOpenSession = { [weak self] sessionId in
            self?.openDSHSession(sessionId)
        }

        reviewPanel = ReviewPanelController()
        AppLog.shared.log("launch: reviewPanel created")
        reviewPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        // QA (--ui-debug): snapshot the panel again once it has rendered data.
        reviewPanel.onDidRender = { [weak self] in
            guard let self = self, self.uiDebug else { return }
            self.dumpPanelDebugInfo(panelView: self.reviewPanel.view, label: "review-loaded")
        }
        // QA hook: DSH_REVIEW_TEST_PATH points the audit at a fixed workspace
        // (mirrors DSH_PREVIEW_TEST_PATH / DSH_WIKI_TEST_PATH).
        reviewPanel.portProvider = { [weak self] in self?.server.port ?? 3080 }
        reviewPanel.workspacePath = { [weak self] in
            if let override = ProcessInfo.processInfo.environment["DSH_REVIEW_TEST_PATH"], !override.isEmpty {
                return override
            }
            return self?.activeWorkspacePath()
        }
        // Warm the session listing right away — AFTER both providers are wired:
        // prewarming before them resolved no workspace and left the panel empty on
        // its first open. This way the first open already has content.
        reviewPanel.prewarm()

        skillsPanel = SkillsPanelController()
        AppLog.shared.log("launch: skillsPanel created")
        skillsPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        skillsPanel.workspacePath = { [weak self] in self?.activeWorkspacePath() }
        skillsPanel.onOpenFile = { [weak self] path in
            guard let self = self else { return }
            self.previewPanel.open(path: path)
            self.setRightPanel(.preview)
        }
        skillsPanel.onRevealInFinder = { path in
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        // Skill detail pages open in the SYSTEM default browser (the embedded
        // browser panel is for troubleshooting pages, not for reading docs).
        skillsPanel.onOpenURL = { url in
            guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                AppLog.shared.log("skills: refusing to open non-http url " + url)
                return
            }
            NSWorkspace.shared.open(parsed)
            AppLog.shared.log("skills: opened in system browser " + url)
        }
        // dsh web caches the user-invocable skill catalog per session and only
        // drops that cache on connection/reset, so a change made here would not
        // show up in the composer's "/" menu until the page was reloaded.
        skillsPanel.onCatalogChanged = { [weak self] in self?.nudgeDSHWebCaches() }
        // QA (--ui-debug): snapshot the panel again once it has rendered content.
        skillsPanel.onDidRender = { [weak self] in
            guard let self = self, self.uiDebug else { return }
            self.dumpPanelDebugInfo(panelView: self.skillsPanel.view, label: "skills-loaded")
        }

        projectsPanel = ProjectsPanelController()
        AppLog.shared.log("launch: projectsPanel created")
        projectsPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        projectsPanel.portProvider = { [weak self] in self?.server.port ?? 3080 }
        projectsPanel.dshHomeProvider = { [weak self] in self?.dshDataHome ?? ShellPaths.home() }
        projectsPanel.currentWorkspacePath = { ProjectDirectory.current }
        projectsPanel.onOpenSettings = { [weak self] in self?.openSettingsWindow(nil) }
        // 六个快捷入口：先重根（adoptProjectDirectory），再切面板。
        projectsPanel.onOpenPanel = { [weak self] path, target in
            self?.openWorkspace(path, in: target)
        }
        // 卡片名称 / 点击卡片 = 在 dsh 中打开：复用该工作区最近一条会话，没有则新建。
        projectsPanel.onEnterWorkspace = { [weak self] path in
            self?.openWorkspaceInDsh(path)
        }
        // 「新会话」：在该工作区建一条会话并切过去。
        projectsPanel.onCreateSession = { [weak self] path in
            self?.createSessionInWorkspace(path)
        }
        // A workspace was just created (or adopted) in the panel: make it the
        // shell's current workspace right away, so its card comes up highlighted
        // and the other panels point at the folder the user just asked for.
        // Nothing else selects it: the panel has no selection state of its own.
        projectsPanel.onSelectWorkspace = { [weak self] path in
            guard let self = self else { return }
            guard self.adoptProjectDirectory(path) else { return }
            self.dlog("projects: selected the new workspace " + path)
        }
        // The folder is now a dsh workspace: put dsh web on it, the way dsh's own
        // "添加工作区 / Add workspace" entry does (its picker resolves the folder
        // and immediately starts a session there: WorkspacePickFlow.onPick ->
        // startSession). That session start is also the only thing that makes the
        // sidebar SELECT the new workspace — a workspace row alone is not
        // "current", and a workspace with no session has nothing to select.
        //
        // No nudge for the row itself: an added workspace reaches every connected
        // client through dsh's workspace stream (measured ~0.2 s), and the old
        // synthetic offline/online nudge only made the page reconnect.
        projectsPanel.onWorkspaceRegistered = { [weak self] path in
            self?.dshWebFollowNewWorkspace(path)
        }
        // QA (--ui-debug): snapshot the panel again once it has rendered.
        projectsPanel.onDidRender = { [weak self] in
            guard let self = self, self.uiDebug else { return }
            self.dumpPanelDebugInfo(panelView: self.projectsPanel.view, label: "projects-loaded")
        }

        requirementsPanel = RequirementsPanelController()
        AppLog.shared.log("launch: requirementsPanel created")
        requirementsPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        requirementsPanel.workspaceProvider = { [weak self] in self?.activeWorkspacePath() }
        // Children buttons open the workstream card in the file panel.
        requirementsPanel.onOpenWorkstream = { [weak self] path in
            guard let self = self else { return }
            self.previewPanel.open(path: path)
            self.setRightPanel(.preview)
        }
        // REST focus=true: bring the workspace up and show this panel.
        requirementsPanel.onFocus = { [weak self] _ in
            self?.setRightPanel(.requirements)
        }
        // 子事项 ↗：跳到事项面板并聚焦该 WS（次级按钮仍打开卡文件，D6）。
        requirementsPanel.onFocusWorkstream = { [weak self] id in
            self?.focusWorkstream(id)
        }
        // 拆解：把提示词直接发进对话——优先该卡片的**来源会话**（由 agent 落卡时
        // 带上 $DSH_SESSION_ID），否则当前会话；agent 随后调面板 API 提方案。
        requirementsPanel.onBreakdown = { [weak self] id, title, session in
            self?.sendBreakdownPrompt(id, title: title, preferredSession: session)
        }
        // 人在面板确认 / 驳回后，把结果回写到该需求的会话（同一会话闭环）。
        requirementsPanel.onBreakdownResolved = { [weak self] id, confirmed, created, reason in
            self?.notifyBreakdownResolved(id, confirmed: confirmed, created: created, reason: reason)
        }
        // 抽屉的「创建并细化」与卡片「细化」：为需求起 / 续一条「细化」会话并绑定；
        // 已有绑定会话时优先复用（同一需求同一会话）。
        requirementsPanel.onRefineRequested = { [weak self] id, title, created in
            self?.startRequirementRefinementSession(id, title: title, created: created)
        }
        requirementsPanel.onDidRender = { [weak self] in
            guard let self = self, self.uiDebug else { return }
            self.dumpPanelDebugInfo(panelView: self.requirementsPanel.view, label: "requirements-loaded")
        }

        workstreamsPanel = WorkstreamsPanelController()
        AppLog.shared.log("launch: workstreamsPanel created")
        workstreamsPanel.onRequestHide = { [weak self] in self?.setRightPanel(.none) }
        workstreamsPanel.workspaceProvider = { [weak self] in self?.activeWorkspacePath() }
        workstreamsPanel.serverPortProvider = { [weak self] in self?.server.port ?? 3080 }
        // 事项汇总的兜底会话：人正在看的这条对话（任务完成 / 事项完成要回到会话里）。
        workstreamsPanel.activeSessionProvider = { [weak self] in self?.activeSessionId }
        // 聚焦通道（A11 / D6）：/api/workstreams/* 带 focus 时把右栏切到事项面板。
        workstreamsPanel.onFocus = { [weak self] _ in self?.setRightPanel(.workstreams) }
        // 「拆分任务」(design §6 / UX): the panel resolves the first unprocessed
        // stage and hands it here; reuse the workstream's bound session when it is
        // alive, otherwise create one and bind it (falling back to the current
        // session), then send that stage's split prompt.
        workstreamsPanel.onSplitTasks = { [weak self] id, title, stage, session in
            self?.startWorkstreamSession(id, title: title, stage: stage, boundSession: session)
        }
        // 对话内阶段推进（队列第 24 项 / design §5 + §6）：人在面板确认某阶段后，
        // 若该事项有绑定的主场会话，就把**下一阶段**交接提示词发过去，让对话自然续到
        // 下一阶段；无绑定会话则不发（不凭空起会话）。形状对齐需求池的
        // notifyBreakdownResolved：面板只报事实，主程序负责会话选择与发送。
        workstreamsPanel.onStageConfirmed = { [weak self] card, stage in
            self?.continueWorkstreamInSession(card: card, stage: stage)
        }
        // Clicking a card opens its WS-*.md in the file panel (same as the
        // requirements pool's child-workstream button).
        workstreamsPanel.onOpenCard = { [weak self] path in
            guard let self = self else { return }
            self.previewPanel.open(path: path)
            self.setRightPanel(.preview)
        }
        workstreamsPanel.onDidRender = { [weak self] in
            guard let self = self, self.uiDebug else { return }
            self.dumpPanelDebugInfo(panelView: self.workstreamsPanel.view, label: "workstreams-loaded")
        }

        // --- leftmost activity bar (icon entries; extensible) ---
        // DynamicFillView keeps the strip's background following light/dark
        // (a fixed CGColor layer background would not).
        let activityBar = DynamicFillView()
        activityBar.kind = .panel
        activityBar.translatesAutoresizingMaskIntoConstraints = false

        // 活动栏图标：tooltip 跟随系统语言（L10n 中英切换）；
        // 顺序 = 项目、文件、终端、Wiki、需求池、事项、任务、通道、审查、浏览器、技能
        // （「项目」在首位，见设计 §5/D4；「事项」紧邻「需求池」之后，见 A11/D14；
        // 「浏览器」改到末位「技能」之前，2026-09-24）。
        projectsBarButton = makeActivityButton(symbol: "folder",
                                               tooltip: L10n.tr("bar.projects"),
                                               action: #selector(projectsEntryTapped(_:)))
        previewBarButton = makeActivityButton(symbol: "doc.on.doc",
                                              tooltip: L10n.tr("bar.preview"),
                                              action: #selector(togglePreviewPanel(_:)))
        terminalBarButton = makeActivityButton(symbol: "terminal",
                                               tooltip: L10n.tr("bar.terminal"),
                                               action: #selector(terminalEntryTapped(_:)))
        wikiBarButton = makeActivityButton(symbol: "book.closed",
                                           tooltip: L10n.tr("bar.wiki"),
                                           action: #selector(wikiEntryTapped(_:)))
        tasksBarButton = makeActivityButton(symbol: "checkmark.circle",
                                            tooltip: L10n.tr("bar.tasks"),
                                            action: #selector(tasksEntryTapped(_:)))
        channelBarButton = makeActivityButton(symbol: "dot.radiowaves.left.and.right",
                                              tooltip: L10n.tr("bar.channel"),
                                              action: #selector(channelEntryTapped(_:)))
        reviewBarButton = makeActivityButton(symbol: "doc.text",
                                             tooltip: L10n.tr("bar.review"),
                                             action: #selector(reviewEntryTapped(_:)))
        browserBarButton = makeActivityButton(symbol: "globe",
                                              tooltip: L10n.tr("bar.browser"),
                                              action: #selector(browserEntryTapped(_:)))
        skillsBarButton = makeActivityButton(symbol: "puzzlepiece",
                                             tooltip: L10n.tr("bar.skills"),
                                             action: #selector(skillsEntryTapped(_:)))
        requirementsBarButton = makeActivityButton(symbol: "tray.full",
                                                   tooltip: L10n.tr("bar.requirements"),
                                                   action: #selector(requirementsEntryTapped(_:)))
        // 「事项」紧邻「需求池」之后（设计 A11 / D14）。
        workstreamsBarButton = makeActivityButton(symbol: "square.stack.3d.up",
                                                   tooltip: L10n.tr("bar.workstreams"),
                                                   action: #selector(workstreamsEntryTapped(_:)))
        let barStack = NSStackView(views: [projectsBarButton, previewBarButton, terminalBarButton, wikiBarButton, requirementsBarButton, workstreamsBarButton, tasksBarButton, channelBarButton, reviewBarButton, browserBarButton, skillsBarButton])
        barStack.orientation = .vertical
        barStack.alignment = .centerX
        barStack.spacing = 6
        barStack.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 0, right: 0)
        barStack.translatesAutoresizingMaskIntoConstraints = false
        activityBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.topAnchor.constraint(equalTo: activityBar.topAnchor),
            barStack.leadingAnchor.constraint(equalTo: activityBar.leadingAnchor),
            barStack.trailingAnchor.constraint(equalTo: activityBar.trailingAnchor),
        ])

        content.addSubview(activityBar, positioned: .below, relativeTo: statusView)

        splitView = NSSplitView(frame: content.bounds)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(splitView, positioned: .below, relativeTo: statusView)
        NSLayoutConstraint.activate([
            // Activity bar on the right edge (next to the preview panel).
            activityBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            activityBar.topAnchor.constraint(equalTo: content.topAnchor),
            activityBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            activityBar.widthAnchor.constraint(equalToConstant: 48),
            splitView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: activityBar.leadingAnchor),
            splitView.topAnchor.constraint(equalTo: content.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        AppLog.shared.log("launch: activity bar + split view ready")
        rebuildWebView() // creates the WKWebView and adds it as the left pane
        AppLog.shared.log("launch: webview ready")

        // The right slot is the ACTIVE panel's view mounted DIRECTLY as the
        // split view's second pane (the arrangement that rendered reliably
        // for the original preview panel). Swapping = replace subviews[1];
        // hiding = setPosition collapses the pane to zero width. No container,
        // no isHidden, no stacking — each of those visibility tricks failed to
        // re-composite panel content in this layer-backed window.
        AppLog.shared.log("launch: split ready (active panel mounted by setRightPanel)")

        // Restore the last state: "previewPanelState" marks the panel visible
        // (not the legacy "previewPanelVisible" key, which older builds may
        // have left set to true), "rightPanelKind" picks which panel — so a
        // fresh install starts with the panel closed, and only explicit user
        // actions mark it open.
        let visible = ShellConfig.shared.bool(forKey: "previewPanelState")
        let kind: RightPanel
        switch ShellConfig.shared.string(forKey: "rightPanelKind") {
        case "terminal": kind = .terminal
        case "wiki": kind = .wiki
        case "tasks": kind = .tasks
        case "browser": kind = .browser
        case "channel": kind = .channel
        case "review": kind = .review
        case "skills": kind = .skills
        case "projects": kind = .projects
        case "requirements": kind = .requirements
        case "workstreams": kind = .workstreams
        default: kind = .preview
        }
        setRightPanel(visible ? kind : .none)
    }

    /// The active panel's root view (preview / terminal / wiki).
    private func activePanelView(_ panel: RightPanel) -> NSView {
        switch panel {
        case .preview: return previewPanel.view
        case .terminal: return terminalPanel.view
        case .wiki: return wikiPanel.view
        case .tasks: return tasksPanel.view
        case .browser: return browserPanel.view
        case .channel: return channelPanel.view
        case .review: return reviewPanel.view
        case .skills: return skillsPanel.view
        case .projects: return projectsPanel.view
        case .requirements: return requirementsPanel.view
        case .workstreams: return workstreamsPanel.view
        case .none: return NSView()
        }
    }

    /// A borderless toggle button for the activity bar (hover highlight,
    /// pointing-hand cursor, accent highlight while active). The icon color is
    /// baked into the image (ActivityBarButton) so it stays visible in dark
    /// mode regardless of tint resolution.
    private func makeActivityButton(symbol: String, tooltip: String, action: Selector) -> ActivityBarButton {
        ActivityBarButton(symbol: symbol, tooltip: tooltip, action: action)
    }

    /// Show/hide the preview panel. The panel width is remembered across
    /// sessions (persisted when the divider is dragged / the panel resized).
    /// When called before the window has laid out (bounds width 0) the request
    /// is retried on the next runloop — a setPosition at width 0 is a no-op and
    /// leaves NSSplitView to equal-split the panes ("half-and-half" on launch).
    /// Show/hide the right-side panel slot and pick which panel occupies it
    /// (.preview or .terminal; both hidden when .none). The panel width is
    /// remembered across sessions (persisted when the divider is dragged /
    /// the panel resized). When called before the window has laid out (bounds
    /// width 0) the request is retried on the next runloop — a setPosition at
    /// width 0 is a no-op and leaves NSSplitView to equal-split the panes.
    private func setRightPanel(_ panel: RightPanel) {
        guard let split = splitView else { return }
        if ProcessInfo.processInfo.environment["DSH_PREVIEW_DEBUG"] == "1" {
            AppLog.shared.log("setRightPanel enter: panel=\(panel) win=\(window.frame) split=\(split.bounds) content=\(window.contentView?.bounds ?? .zero) pwSaved=\(ShellConfig.shared.object(forKey: "previewPanelWidth") ?? "nil" as Any)")
        }
        // Wait until Auto Layout has actually laid the split out: its bounds
        // width must be windowWidth - activityBar. Using the pre-layout frame
        // (which equals the window width, or a stale default while the window
        // restores its saved frame) computes a divider position against the
        // wrong total and leaves the panel huge / the web view tiny.
        guard split.bounds.width > 0, window.frame.width > 0 else {
            DispatchQueue.main.async { [weak self] in self?.setRightPanel(panel) }
            return
        }
        window.contentView?.layoutSubtreeIfNeeded()
        let expectedSplitW = window.frame.width - activityBarWidth
        guard abs(split.bounds.width - expectedSplitW) < 2 else {
            DispatchQueue.main.async { [weak self] in self?.setRightPanel(panel) }
            return
        }
        rightPanel = panel
        // The layout work below is programmatic: its divider changes must not be
        // recorded as a user-chosen width (see isProgrammaticPanelLayout).
        isProgrammaticPanelLayout = true
        defer { isProgrammaticPanelLayout = false }
        let visible = panel != .none
        AppLog.shared.log("setRightPanel apply panel=\(panel) splitW=\(split.bounds.width) winW=\(window.frame.width)")
        previewToggleMenuItem?.state = (panel == .preview) ? .on : .off
        terminalToggleMenuItem?.state = (panel == .terminal) ? .on : .off
        wikiToggleMenuItem?.state = (panel == .wiki) ? .on : .off
        tasksToggleMenuItem?.state = (panel == .tasks) ? .on : .off
        browserToggleMenuItem?.state = (panel == .browser) ? .on : .off
        channelToggleMenuItem?.state = (panel == .channel) ? .on : .off
        reviewToggleMenuItem?.state = (panel == .review) ? .on : .off
        skillsToggleMenuItem?.state = (panel == .skills) ? .on : .off
        projectsToggleMenuItem?.state = (panel == .projects) ? .on : .off
        requirementsToggleMenuItem?.state = (panel == .requirements) ? .on : .off
        workstreamsToggleMenuItem?.state = (panel == .workstreams) ? .on : .off
        previewBarButton?.setActive(panel == .preview)
        terminalBarButton?.setActive(panel == .terminal)
        wikiBarButton?.setActive(panel == .wiki)
        tasksBarButton?.setActive(panel == .tasks)
        browserBarButton?.setActive(panel == .browser)
        channelBarButton?.setActive(panel == .channel)
        reviewBarButton?.setActive(panel == .review)
        skillsBarButton?.setActive(panel == .skills)
        projectsBarButton?.setActive(panel == .projects)
        requirementsBarButton?.setActive(panel == .requirements)
        workstreamsBarButton?.setActive(panel == .workstreams)
        // Mount the ACTIVE panel's view directly as the split view's right
        // pane (subviews[1]) — the arrangement that rendered reliably for the
        // original preview panel. Swapping replaces subviews[1]; hiding just
        // collapses its width via the divider below.
        if panel != .none {
            let activeView: NSView = activePanelView(panel)
            if split.subviews.count > 1, split.subviews[1] !== activeView {
                split.subviews[1].removeFromSuperview()
            }
            if !split.subviews.contains(activeView) {
                // Pre-size to the target BEFORE adding: NSSplitView otherwise
                // lays out an equal split on the subview swap, which briefly
                // shrinks the web view below minWebViewWidth (dsh web collapses
                // its sidebar for a frame) before applyRightPanelLayout corrects
                // it. Setting the frame first makes that first layout correct.
                let divider = split.dividerThickness
                let bound = max(split.bounds.width - minWebViewWidth - divider, Self.rightPanelMinWidth)
                let target = min(targetPanelWidth(), bound)
                activeView.frame = NSRect(x: max(0, split.bounds.width - target - divider), y: 0,
                                          width: target, height: split.bounds.height)
                split.addSubview(activeView)
                split.setHoldingPriority(NSLayoutConstraint.Priority(rawValue: 260), forSubviewAt: 1)
            }
            activeView.needsLayout = true
            activeView.needsDisplay = true
        }
        if visible {
            applyRightPanelLayout()
            switch panel {
            case .preview:
                // Show the project tree by default whenever the panel opens.
                previewPanel.ensureTreeLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: previewPanel.view, label: "preview")
                }
            case .terminal:
                // Lazily spawn the first terminal session, then focus it.
                // Adopt the shell's current workspace first when it already
                // knows one (startup resolution), so the tab bar shows this
                // workspace's tabs instead of the home default.
                if let dir = ProjectDirectory.current {
                    terminalPanel.setWorkspaceDirectory(dir)
                }
                terminalPanel.ensureSession()
                DispatchQueue.main.async { [weak self] in self?.terminalPanel.focusActiveTerminal() }
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: terminalPanel.view, label: "terminal")
                }
            case .wiki:
                wikiPanel.ensureWikiLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: wikiPanel.view, label: "wiki")
                }
            case .tasks:
                tasksPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: tasksPanel.view, label: "tasks")
                }
            case .browser:
                browserPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: browserPanel.view, label: "browser")
                }
            case .none:
                break
            case .channel:
                channelPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: channelPanel.view, label: "channel")
                }
            case .review:
                reviewPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: reviewPanel.view, label: "review")
                }
            case .skills:
                skillsPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: skillsPanel.view, label: "skills")
                }
            case .projects:
                projectsPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: projectsPanel.view, label: "projects")
                }
            case .requirements:
                requirementsPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: requirementsPanel.view, label: "requirements")
                }
            case .workstreams:
                workstreamsPanel.ensureLoaded()
                if uiDebug {
                    self.dumpPanelDebugInfo(panelView: workstreamsPanel.view, label: "workstreams")
                }
            }
        } else {
            split.setPosition(split.bounds.width, ofDividerAt: 0)
            split.adjustSubviews()
        }
        split.adjustSubviews()
        // Force a synchronous layout + display of the newly mounted panel so
        // its content actually draws (defends against stale/empty layer
        // contents after a swap).
        if panel != .none {
            let activeView: NSView = activePanelView(panel)
            window.contentView?.layoutSubtreeIfNeeded()
            activeView.layoutSubtreeIfNeeded()
            activeView.display()
            if uiDebug {
                let content = activeView.subviews.last
                AppLog.shared.log("ui debug: \(panel) after-layout pane=\(activeView.bounds.width)pt header=\(activeView.subviews.first?.frame.width ?? -1)pt content=\(content?.frame.width ?? -1)pt")
                // Re-dump AFTER the forced layout so frames reflect what is
                // actually on screen (the pre-layout dump shows stale widths).
                dumpHierarchy(activeView, label: "\(panel)-post", maxDepth: 4)
            }
        }
        ShellConfig.shared.set(visible, forKey: "previewPanelState")
        let kind: String
        switch panel {
        case .terminal: kind = "terminal"
        case .wiki: kind = "wiki"
        case .tasks: kind = "tasks"
        case .browser: kind = "browser"
        case .channel: kind = "channel"
        case .review: kind = "review"
        case .skills: kind = "skills"
        case .projects: kind = "projects"
        case .requirements: kind = "requirements"
        case .workstreams: kind = "workstreams"
        default: kind = "preview"
        }
        ShellConfig.shared.set(kind, forKey: "rightPanelKind")
        // Note: the panel width is persisted only while the user drags the
        // divider (splitViewDidResizeSubviews) — never overwrite the user's
        // setting here with a clamped value.
        AppLog.shared.log("right panel \(visible ? "shown(\(panel))" : "hidden") webView≈\(split.bounds.width - (split.subviews.count > 1 ? split.subviews[1].frame.width : 0) - split.dividerThickness)pt panelW≈\(split.subviews.count > 1 ? split.subviews[1].frame.width : 0)pt")
        // Layout may not be settled yet at startup; once the window has laid
        // out, make sure the web view never dips below dsh's sidebar
        // auto-collapse breakpoint (also widens too-narrow windows while the
        // panel is hidden).
        DispatchQueue.main.async { [weak self] in self?.ensureWebViewWidth() }
    }

    /// Diagnostics for the dark-mode / blank-panel reports (DSH_UI_DEBUG=1):
    /// logs the panel's window/layer/appearance state and writes a snapshot
    /// of what the VIEW hierarchy renders to the logs folder.
    private func dumpPanelDebugInfo(panelView: NSView, label: String) {
        dlog("ui debug: \(label) panel inWindow=\(panelView.window != nil) layer=\(panelView.layer != nil) isHidden=\(panelView.isHidden) layerHidden=\(panelView.layer?.isHidden ?? false) frame=\(panelView.frame) windowAppearance=\(String(describing: window.appearance)) effective=\(String(describing: panelView.effectiveAppearance.name)) splitSubviews=\(splitView?.subviews.map { $0 === previewPanel?.view ? "preview" : ($0 === terminalPanel?.view ? "terminal" : "web/other") } ?? [])")
        // Recursive view-hierarchy + frame dump of the panel's top levels, so
        // a "header renders blank" report can be pinned to frames/hierarchy.
        // The review panel renders a 会话→对话→文件→变更 tree, so its dump needs the
        // same depth as the browser panel's own view stack.
        dumpHierarchy(panelView, label: label, maxDepth: (label == "browser" || label.hasPrefix("review") || label.hasPrefix("skills")) ? 8 : 4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self, panelView.window != nil, panelView.bounds.width > 10 else { return }
            guard let rep = panelView.bitmapImageRepForCachingDisplay(in: panelView.bounds) else { return }
            panelView.cacheDisplay(in: panelView.bounds, to: rep)
            let dir = NSHomeDirectory() + "/Library/Logs/oh-my-dsh"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            if let png = rep.representation(using: .png, properties: [:]) {
                let url = URL(fileURLWithPath: dir + "/panel-\(label)-debug.png")
                try? png.write(to: url)
                AppLog.shared.log("ui debug: \(label) panel snapshot -> \(url.path) size=\(rep.pixelsWide)x\(rep.pixelsHigh)")
            }
            // Also snapshot the preview panel for comparison.
            if let pv = self.previewPanel?.view, pv.window != nil, pv.bounds.width > 10,
               let rep2 = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) {
                pv.cacheDisplay(in: pv.bounds, to: rep2)
                if let png2 = rep2.representation(using: .png, properties: [:]) {
                    let url2 = URL(fileURLWithPath: dir + "/panel-preview-debug.png")
                    try? png2.write(to: url2)
                    AppLog.shared.log("ui debug: preview panel snapshot -> \(url2.path)")
                }
            }
        }
    }

    /// Recursive frame/hierarchy dump used to pin down blank-header reports.
    /// Includes per-view color info (layer background, and the resolved
    /// icon/label color for the custom-drawn header views) so the preview and
    /// terminal panels can be compared side by side.
    private func dumpHierarchy(_ view: NSView, label: String, indent: String = "", maxDepth: Int) {
        guard maxDepth > 0 else { return }
        var extra = ""
        if let layer = view.layer {
            extra += " layerBg=\(String(describing: layer.backgroundColor))"
        }
        let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if view is HeaderLabel {
            extra += " labelColor=\(dark ? "light(0.78)" : "dark(0.38)")"
        }
        if let cb = view as? CustomIconButton {
            extra += " iconColor=\(dark ? "light(0.9)" : "dark(0.25)") enabled=\(cb.isEnabled)"
        }
        AppLog.shared.log("hier[\(label)]: \(indent)\(type(of: view)) frame=\(view.frame) hidden=\(view.isHidden) alpha=\(view.alphaValue) appearance=\(dark ? "dark" : "light")\(extra)")
        dlog("hier[\(label)]: \(indent)\(type(of: view)) frame=\(view.frame) hidden=\(view.isHidden) alpha=\(view.alphaValue) appearance=\(dark ? "dark" : "light")\(extra)")
        for sub in view.subviews {
            dumpHierarchy(sub, label: label, indent: indent + "  ", maxDepth: maxDepth - 1)
        }
    }

    /// 调试日志：同时写 AppLog 与 stdout（直接运行二进制时可从终端捕获）。
    private func dlog(_ msg: String) {
        AppLog.shared.log(msg)
        print(msg)
    }

    // MARK: 遮挡诊断（QA）

    /// 全窗口层级 JSON + 命中测试 + 窗口/面板截图。
    /// 返回数据由 POST /api/browser/hierarchy 拉取，截图写 /tmp。
    private func dumpBrowserHierarchyJSON() -> [String: Any] {
        var info: [String: Any] = [:]
        DispatchQueue.main.sync {
            guard let window = self.window, let content = window.contentView else { return }
            info["windowFrame"] = NSStringFromRect(window.frame)
            info["contentFrame"] = NSStringFromRect(content.frame)
            // 全窗口清单（排查 CEF 辅助窗口/DevTools 混入导致的误退出）。
            info["allWindows"] = NSApp.windows.map { w -> String in
                "\(type(of: w)) title=\(w.title) visible=\(w.isVisible) frame=\(NSStringFromRect(w.frame))"
            }
            let splits = self.splitView?.subviews.map { sub -> String in
                let wf = sub.window != nil ? NSStringFromRect(sub.convert(sub.bounds, to: nil)) : "no-window"
                return "\(type(of: sub)) \(wf) hidden=\(sub.isHidden)"
            } ?? []
            info["splitPanes"] = splits
            if let panel = self.browserPanel?.view {
                let wf = panel.window != nil ? NSStringFromRect(panel.convert(panel.bounds, to: nil)) : "no-window"
                info["panelFrameInWindow"] = wf
                info["panelHierarchy"] = self.hierarchyJSON(panel, maxDepth: 8)
                if panel.window != nil {
                    let center = NSPoint(x: panel.bounds.midX, y: panel.bounds.midY)
                    let winPt = panel.convert(center, to: nil)
                    let hit = window.contentView?.hitTest(winPt)
                    info["hitAtPanelCenter"] = hit.map { view -> String in
                        let vf = view.window != nil ? NSStringFromRect(view.convert(view.bounds, to: nil)) : "no-window"
                        return "\(type(of: view)) inWindowFrame=\(vf) hidden=\(view.isHidden)"
                    } ?? "nil"
                    info["hitAtPanelCenterPoint"] = NSStringFromPoint(winPt)
                    // 内容区中心（内容容器中央）命中测试
                    if let container = self.browserPanel?.contentContainerView {
                        let c = NSPoint(x: container.bounds.midX, y: container.bounds.midY)
                        let cWin = container.convert(c, to: nil)
                        let cHit = window.contentView?.hitTest(cWin)
                        info["hitAtContentCenter"] = cHit.map { "\(type(of: $0))" } ?? "nil"
                        info["hitAtContentCenterPoint"] = NSStringFromPoint(cWin)
                    }
                }
                self.writeScreenshot(panel, to: "/tmp/panel-browser-shot.png")
            }
            self.writeScreenshot(content, to: "/tmp/window-shot.png")
        }
        return info
    }

    /// 递归视图层级（含 layer 关键属性），JSON 可序列化。
    private func hierarchyJSON(_ view: NSView, maxDepth: Int) -> [String: Any] {
        var d: [String: Any] = [
            "class": String(describing: type(of: view)),
            "frame": NSStringFromRect(view.frame),
            "hidden": view.isHidden,
            "alpha": view.alphaValue,
            "opaque": view.isOpaque,
            "wantsLayer": view.wantsLayer,
        ]
        if let layer = view.layer {
            d["layerFrame"] = NSStringFromRect(layer.frame)
            d["layerZ"] = layer.zPosition
            d["layerHidden"] = layer.isHidden
            d["layerOpacity"] = layer.opacity
            d["layerMasks"] = layer.masksToBounds
            d["layerContents"] = layer.contents != nil
            d["layerBg"] = layer.backgroundColor.map { String(describing: $0) } ?? "nil"
            // 显示树挂接诊断：layer 是否真的挂进窗口 layer 树（superlayer 链）。
            var chain: [String] = []
            var sl = layer.superlayer
            var hop = 0
            while let s = sl, hop < 6 {
                chain.append("\(type(of: s)):\(NSStringFromRect(s.frame))")
                sl = s.superlayer
                hop += 1
            }
            d["layerSuperChain"] = chain
        }
        if maxDepth > 1 {
            d["subviews"] = view.subviews.map { self.hierarchyJSON($0, maxDepth: maxDepth - 1) }
        } else if !view.subviews.isEmpty {
            d["subviews"] = "…(\(view.subviews.count))"
        }
        return d
    }

    /// 把视图当前合成结果存 PNG（等价于屏幕上看到的内容）。
    private func writeScreenshot(_ view: NSView, to path: String) {
        guard view.bounds.width > 10, view.bounds.height > 10,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
            dlog("snapshot \(type(of: view)) \(rep.pixelsWide)x\(rep.pixelsHigh) -> \(path)")
        }
    }

    /// The target panel width: the user's dragged width when saved, else the
    /// fixed default (never window-relative).
    private func targetPanelWidth() -> CGFloat {
        if let saved = ShellConfig.shared.object(forKey: "previewPanelWidth") as? NSNumber,
           saved.doubleValue >= Self.rightPanelMinWidth {
            return CGFloat(saved.doubleValue)
        }
        return Self.rightPanelDefaultWidth
    }

    /// THE single place that lays out the right panel: widen the window when
    /// needed (keeping the panel + min web view on screen), then set the
    /// divider so the panel is exactly `targetPanelWidth` wide and the web
    /// view takes the rest. Idempotent — calling it repeatedly yields the
    /// same divider, so toggling panels never changes the widths.
    private func applyRightPanelLayout() {
        guard let split = splitView, rightPanel != .none else { return }
        isProgrammaticPanelLayout = true
        defer { isProgrammaticPanelLayout = false }
        let divider = split.dividerThickness
        let pw = targetPanelWidth()
        let neededW = activityBarWidth + pw + minWebViewWidth + divider
        if window.frame.width < neededW {
            isWideningWindow = true
            widenWindow(to: neededW)
            isWideningWindow = false
            window.contentView?.layoutSubtreeIfNeeded()
        }
        let maxPw = split.bounds.width - minWebViewWidth - divider
        let target = min(pw, max(maxPw, Self.rightPanelMinWidth))
        // Apply without implicit animation so no intermediate frame is shown.
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        split.setPosition(split.bounds.width - target - divider, ofDividerAt: 0)
        split.adjustSubviews()
        NSAnimationContext.endGrouping()
        window.contentView?.layoutSubtreeIfNeeded()
        AppLog.shared.log("layout: panel=\(split.subviews.count > 1 ? split.subviews[1].frame.width : 0)pt webView=\(split.bounds.width - (split.subviews.count > 1 ? split.subviews[1].frame.width : 0) - divider)pt")
    }

    // MARK: NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        // When visible, the right pane keeps a minimum width; when hidden the
        // divider may slide all the way to the edge.
        rightPanel != .none ? splitView.bounds.width - Self.rightPanelMinWidth : splitView.bounds.width
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        // Keep the web view at least minWebViewWidth wide (dsh collapses its
        // sidebar below 1024pt); on narrow windows the right pane keeps its
        // own minimum instead.
        min(minWebViewWidth, splitView.bounds.width - Self.rightPanelMinWidth - splitView.dividerThickness)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard splitView.subviews.count > 1 else { return }
        guard rightPanel != .none else { return }
        let pw = splitView.subviews[1].frame.width
        if pw >= Self.rightPanelMinWidth && !isProgrammaticPanelLayout {
            ShellConfig.shared.set(pw, forKey: "previewPanelWidth")
        }
        // Auto-hide ONLY when the window is genuinely too narrow for even the
        // minimum panel + web view (user shrank the window) — NOT during
        // transient programmatic states like the launch half-split, which are
        // corrected by applyRightPanelLayout moments later.
        // WebView-priority policy: the panel needs >= rightPanelMinWidth (560)
        // and the web view >= minWebViewWidth (1100). The two together need
        // activityBar + panelMin + webViewMin + divider (~1709pt). When the
        // window is narrower than that both cannot fit, so the panel yields and
        // auto-hides (the web view keeps its minimum).
        let webW = splitView.bounds.width - pw - splitView.dividerThickness
        let requiredW = activityBarWidth + Self.rightPanelMinWidth + minWebViewWidth + splitView.dividerThickness
        if webW < minWebViewWidth && window.frame.width < requiredW {
            AppLog.shared.log("window too narrow for panel(\(Int(Self.rightPanelMinWidth))) + webView(\(Int(minWebViewWidth))): need \(Int(requiredW))pt, have \(Int(window.frame.width))pt; auto-hiding panel")
            setRightPanel(.none)
        }
    }

    /// Ensure the web view stays at least minWebViewWidth wide. When the
    /// panel is visible this re-runs the single layout routine (widening the
    /// window AND re-applying the divider — the divider would otherwise stay
    /// stale and the panel would grow with the window). Called after every
    /// setRightPanel and on layout settle, so the launch "half and half" is
    /// corrected automatically without any toggle.
    private func ensureWebViewWidth() {
        guard let split = splitView,
              split.subviews.count > 1, let win = window else { return }
        if rightPanel != .none {
            applyRightPanelLayout()
        } else if win.frame.width < minWebViewWidth + activityBarWidth {
            isWideningWindow = true
            widenWindow(to: minWebViewWidth + activityBarWidth)
            isWideningWindow = false
            AppLog.shared.log("window widened to keep web view ≥ \(Int(minWebViewWidth))pt")
        }
    }

    /// Grow the window to the given width, clamping width AND position to the
    /// screen's visible frame so the right edge (activity bar) never ends up
    /// off-screen.
    private func widenWindow(to width: CGFloat) {
        guard let win = window else { return }
        let vf = win.screen?.visibleFrame ?? win.frame
        var f = win.frame
        f.size.width = min(width, vf.width)
        // Keep the right edge inside the screen (the activity bar lives there).
        if f.maxX > vf.maxX { f.origin.x = vf.maxX - f.width }
        if f.minX < vf.minX { f.origin.x = vf.minX }
        win.setFrame(f, display: true)
    }

    /// Create a fresh WKWebView pinned to the window content (below the status
    /// overlay). A user script injected at document start overrides
    /// `navigator.language`/`navigator.languages` to follow the shell language —
    /// dsh web reads the browser language to pick its UI locale, and WebKit's
    /// own language is fixed at process start (can't be changed at runtime).
    /// The website data store stays shared, so localStorage/cookies/sessions
    /// are preserved across rebuilds.
    ///
    /// A second user script intercepts clicks on dsh web's file links (inline
    /// mentions, the produced-files row `[data-produced-files-row]`, the
    /// read/write/edit tool rows, and the delivered-file cards
    /// `[data-presented-files-row]`). It blocks the click from reaching the
    /// page's sidebar preview / `host.openPath` RPC (which would open the file
    /// with the system default app) and posts the path to the native preview
    /// panel instead.
    private func rebuildWebView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let langTag = L10n.isZh ? "zh-CN" : "en-US"
        let langScript = """
        Object.defineProperty(Navigator.prototype, 'language', { get: () => '\(langTag)', configurable: true });
        Object.defineProperty(Navigator.prototype, 'languages', { get: () => ['\(langTag)'], configurable: true });
        """
        config.userContentController.addUserScript(
            WKUserScript(source: langScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        // dsh 0.1.5-rc.3 的实时 assistant-stream「打开快照」里，某些 chunk 经 typert 解码
        // 后不再是无损 JSON，客户端 expandAssistantStream 会抛 unhandled rejection，运行中
        // 的会话于是打不开（跑完再打开没有这段快照，所以正常）。这里在 WebSocket 文本帧
        // 进页面之前把 activeAttempt.stream 清空：保留 attemptId / nextIndex（后续实时帧
        // 照常接上），只丢掉「打开前那几段」——第一次点即可正常加载，且不改 dsh 源码。
        config.userContentController.addUserScript(
            WKUserScript(source: Self.assistantStreamSanitizeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        config.userContentController.addUserScript(
            WKUserScript(source: Self.previewInterceptorScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "dshPreview")

        // Reports the session the user is viewing/interacting with in dsh web
        // (see sessionTrackerScript), so the project directory follows
        // workspace switches.
        config.userContentController.addUserScript(
            WKUserScript(source: Self.sessionTrackerScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "dshSession")

        // dsh 0.1.5-rc.3 的客户端在展开 assistant-stream 的「打开快照」时，遇到一个非
        // 对象的 chunk 会抛 unhandled rejection，会话视图就停在加载态（实测再点一次即恢复）。
        // 捕获这条 rejection 自动重开当前会话；有界重试，绝不改 dsh 源码。
        config.userContentController.addUserScript(
            WKUserScript(source: Self.assistantStreamRetryScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        // Panel → web session link: exposes window.__dshOpenSession(sessionId)
        // so the Channel panel can switch dsh web to a specific session.
        config.userContentController.addUserScript(
            WKUserScript(source: Self.sessionOpenerScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        // Files panel → web composer: exposes window.__dshInsertFileReference(…)
        // so "Add to Conversation" can append an @ reference to the draft.
        config.userContentController.addUserScript(
            WKUserScript(source: Self.composerReferenceScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        // 开发版诊断：WKWebView 的 JS console 壳层看不到，客户端卡住时没有证据。
        // 开发版把页面 error / unhandledrejection / 长任务(>=200ms) / 点击目标经
        // `dshPerf` message 落到 app.log，并允许 Safari Web Inspector 附加（13.3+）。
        if isDevBuild {
            config.userContentController.addUserScript(
                WKUserScript(source: Self.webViewDiagnosticsScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            config.userContentController.add(self, name: "dshPerf")
        }

        webView?.removeFromSuperview()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        // The split view manages the pane frames; plain autoresizing is enough.
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.autoresizingMask = [.width, .height]
        if isDevBuild, #available(macOS 13.3, *) { webView.isInspectable = true }

        guard let split = splitView else { return }
        if split.subviews.first is WKWebView {
            split.subviews[0].removeFromSuperview()
        }
        // Keep the web view as the left pane (insert below the existing pane).
        split.addSubview(webView, positioned: .below, relativeTo: split.subviews.first)
    }

    /// Drop the undecodable part of dsh's live assistant-stream opening baseline.
    ///
    /// dsh 0.1.5-rc.3: the live follow/\$events opening carries
    /// `assistantStream.activeAttempt.stream` — a compact snapshot of the chunks already
    /// streamed. A chunk in it fails the client's lossless-JSON check after the typert
    /// decode (`Assistant stream raw chunk must be a lossless JSON object`), which
    /// rejects the session open and leaves the view stuck on loading. A finished session
    /// has no active attempt, which is why opening one only fails while it RUNS.
    ///
    /// The frame arrives as a WebSocket text message and is JSON-parsed by the client,
    /// so clearing `activeAttempt.stream` before it is parsed is safe: the empty array
    /// expands to nothing, while attemptId / nextIndex stay, so live frames after the
    /// open keep flowing. Only the chunks streamed before the user opened the session
    /// are dropped from the transient view (they arrive again in the durable settle).
    private static let assistantStreamSanitizeScript = """
    (function () {
      if (window.__dshWsSanitize) return;
      window.__dshWsSanitize = true;
      function scrub(text) {
        if (typeof text !== 'string' || text.indexOf('activeAttempt') === -1) return text;
        var parsed;
        try { parsed = JSON.parse(text); } catch (e) { return text; }
        var changed = false;
        var stack = [parsed];
        while (stack.length > 0) {
          var node = stack.pop();
          if (node === null || typeof node !== 'object') continue;
          if (Array.isArray(node)) {
            for (var i = 0; i < node.length; i += 1) stack.push(node[i]);
            continue;
          }
          var attempt = node.activeAttempt;
          if (attempt && typeof attempt === 'object' && Array.isArray(attempt.stream) && attempt.stream.length > 0) {
            attempt.stream = [];
            changed = true;
          }
          for (var key in node) {
            if (Object.prototype.hasOwnProperty.call(node, key)) stack.push(node[key]);
          }
        }
        if (changed) {
          try {
            var perf = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dshPerf;
            if (perf) perf.postMessage({ kind: 'sanitize', detail: 'cleared the live assistant-stream baseline' });
          } catch (e) {}
          return JSON.stringify(parsed);
        }
        return text;
      }
      function wrap(handler) {
        return function (event) {
          try {
            var data = event && event.data;
            var fixed = scrub(data);
            if (fixed !== data) event = { data: fixed };
          } catch (e) {}
          return handler.call(this, event);
        };
      }
      var proto = WebSocket.prototype;
      var addEventListener = proto.addEventListener;
      proto.addEventListener = function (type, listener, options) {
        if (type === 'message' && typeof listener === 'function') {
          return addEventListener.call(this, type, wrap(listener), options);
        }
        return addEventListener.apply(this, arguments);
      };
      var descriptor = Object.getOwnPropertyDescriptor(proto, 'onmessage');
      if (descriptor && descriptor.set) {
        Object.defineProperty(proto, 'onmessage', {
          configurable: true,
          enumerable: descriptor.enumerable,
          get: descriptor.get,
          set: function (handler) {
            descriptor.set.call(this, handler === null || handler === undefined ? handler : wrap(handler));
          }
        });
      }
    })()
    """

    /// Workaround for a dsh 0.1.5-rc.3 client defect (dsh's own source is never
    /// patched): opening a RUNNING session can reject while expanding the
    /// assistant-stream opening snapshot (`Assistant stream raw chunk must be a
    /// lossless JSON object`), leaving the session view stuck on its loading state.
    /// A second click recovers — the bad frame exists only in that instant's live
    /// snapshot — so re-open the session once on that rejection. Bounded, and only
    /// for the assistant-stream family.
    private static let assistantStreamRetryScript = """
    (function () {
      if (window.__dshStreamRetryInstalled) return;
      window.__dshStreamRetryInstalled = true;
      var tries = 0;
      var resetAt = 0;
      function retry() {
        var row = document.querySelector('[role="treeitem"][aria-selected="true"]');
        if (row && row.click) { row.click(); return; }
        var sid = window.__dshLastTrackedSession;
        if (sid && typeof window.__dshOpenSession === 'function') {
          try { window.__dshOpenSession(sid, null); } catch (e) {}
        }
      }
      window.addEventListener('unhandledrejection', function (event) {
        var reason = event.reason;
        var message = String((reason && (reason.message || reason)) || reason);
        if (message.indexOf('Assistant stream') === -1) return;
        var now = Date.now();
        if (now > resetAt) { tries = 0; }
        if (tries >= 3) return;
        tries += 1;
        resetAt = now + 3000;
        setTimeout(retry, 500);
      });
    })()
    """

    /// Dev-only WebView diagnostics (see rebuildWebView): forwards what the native
    /// side cannot see — uncaught errors, unhandled rejections, long tasks (>=200ms)
    /// and click targets — through the `dshPerf` message handler into app.log.
    private static let webViewDiagnosticsScript = """
    (function () {
      if (window.__dshPerfInstalled) return;
      window.__dshPerfInstalled = true;
      function post(kind, detail) {
        try {
          window.webkit.messageHandlers.dshPerf.postMessage({ kind: kind, detail: String(detail).slice(0, 900) });
        } catch (e) {}
      }
      window.addEventListener('error', function (e) {
        post('error', (e.message || '') + ' @ ' + (e.filename || '') + ':' + (e.lineno || 0));
      });
      window.addEventListener('unhandledrejection', function (e) {
        var r = e.reason;
        var cause = r && r.cause ? String((r.cause && (r.cause.message || r.cause)) || '') : '';
        var stack = r && r.stack ? String(r.stack).split(String.fromCharCode(10)).slice(0, 6).join(' > ') : '';
        post('rejection', ((r && (r.message || r)) || 'unknown') + ' | cause=' + cause + ' | ' + stack);
      });
      try {
        var po = new PerformanceObserver(function (list) {
          list.getEntries().forEach(function (entry) {
            if (entry.duration >= 200) post('longtask', Math.round(entry.duration) + 'ms');
          });
        });
        po.observe({ entryTypes: ['longtask'] });
      } catch (e) {}
      document.addEventListener('click', function (e) {
        var t = e.target; var label = '';
        try {
          label = (t && t.getAttribute && (t.getAttribute('aria-label') || t.getAttribute('title')))
                  || (t && (t.textContent || '').trim().slice(0, 60)) || '';
        } catch (err) {}
        post('click', label + ' @' + Math.round(performance.now()) + 'ms');
      }, true);
    })()
    """

    /// Tracks which dsh session the user is currently viewing / interacting
    /// with and posts its id to the shell (the `dshSession` handler), so the
    /// project directory (preview tree / terminal cwd / wiki root / tasks)
    /// follows switches in dsh web.
    ///
    /// Two generations of transport must be hooked:
    ///   * **dsh <= 0.1.5** — session open/message RPCs are unary
    ///     `window.fetch` posts (`callUnary → postJson`). `session.history` is
    ///     idempotent, so merely revisiting a loaded session emits nothing;
    ///     the reliable per-switch signal was the non-idempotent
    ///     `subagent(s).list {parentSessionId}`.
    ///   * **dsh >= 0.1.7** — `subagents/list` was removed, and every Typert
    ///     Remote stream (incl. `session/follow`, the real session-open path)
    ///     moved onto ONE WebSocket: `{type:'open', streamId, endpoint,
    ///     payload}` (see `@deepseek-ai/dsh-api-gateway`). Fetch never sees it,
    ///     so the WebSocket `send` is hooked as well. The session identity now
    ///     rides a `SessionAddress` (`request.address`), not a flat
    ///     `sessionId`; a subagent child is owned by its parent.
    ///
    /// Only posts when the id changes, to avoid noise.
    private static let sessionTrackerScript = """
    (function () {
      if (window.__dshSessionTracked) return;
      window.__dshSessionTracked = true;

      function postSession(sid) {
        if (!sid || window.__dshLastTrackedSession === sid) return;
        window.__dshLastTrackedSession = sid;
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dshSession) {
            window.webkit.messageHandlers.dshSession.postMessage({ sessionId: sid });
          }
        } catch (e) {}
      }

      function remember(method, sid) {
        if (!window.__dshSessionSeen) window.__dshSessionSeen = [];
        if (window.__dshSessionSeen.length < 100) {
          window.__dshSessionSeen.push(method + ':' + (sid || ''));
        }
      }

      // SessionAddress (0.1.7) is a discriminated union. A direct subagent
      // child belongs to its parent's project directory, so prefer the parent.
      function addressSession(address) {
        if (!address || typeof address !== 'object') return null;
        if (address.kind === 'subagent') return address.parentSessionId || null;
        return address.sessionId || address.parentSessionId || address.childSessionId || null;
      }

      // One request object, across both generations of field naming.
      function requestSession(req) {
        if (!req || typeof req !== 'object') return null;
        if (req.address !== undefined) return addressSession(req.address);
        return req.sessionId || req.parentSessionId || req.agentId || null;
      }

      // Emit one observed request: the id may sit at several depths, depending
      // on the generation (payload.args.request.address, payload.args.sessionId,
      // or the legacy flat payload.parentSessionId).
      function observe(method, payload) {
        if (!payload || typeof payload !== 'object') return;
        var a = payload.args || {};
        var req = a.request || a._request || {};
        var sid = requestSession(req) || a.parentSessionId || a.agentId || a.sessionId
                  || payload.sessionId || payload.parentSessionId || null;
        remember(method, sid);
        postSession(sid);
      }

      // dsh 0.1.2+ uses slash method names; keep the legacy dot names/shape so
      // older clients stay tracked. subagent(s).list is retained for dsh <=
      // 0.1.5, where it was the per-switch signal.
      var tracked = {
        'session.history': 1, 'session.prompt': 1, 'session.rename': 1,
        'session.selectModel': 1, 'subagent.list': 1, 'subagents.list': 1,
        'session/history': 1, 'session/prompt': 1, 'session/rename': 1,
        'session/selectModel': 1, 'subagent/list': 1, 'subagents/list': 1,
        // dsh 0.1.7 moves session open onto these Remote streams.
        'session/follow': 1, 'session/control': 0, 'session/page': 1,
        'session/projections': 1
      };

      // Layer 1 — unary RPCs (still window.fetch on every generation).
      var origFetch = window.fetch;
      window.fetch = function (input, init) {
        var url = typeof input === 'string' ? input : (input && (input.href || input.url)) || '';
        if (url.indexOf('/api/') !== -1 && init && init.body) {
          try {
            var body = typeof init.body === 'string' ? JSON.parse(init.body) : null;
            if (body && body.type === 'client-request' && tracked[body.method] && body.payload) {
              observe(body.method, body.payload);
            }
          } catch (e) {}
        }
        return origFetch.apply(this, arguments);
      };

      // Layer 2 — dsh 0.1.7+ carries every Remote stream on one WebSocket; a
      // session-open frame is the non-idempotent per-switch signal that
      // subagent(s).list used to provide. Observe only, never alter the frame,
      // and never replace the constructor (WebSocket.OPEN and friends are read
      // off it by the client).
      try {
        var origSend = WebSocket.prototype.send;
        WebSocket.prototype.send = function (data) {
          try {
            if (typeof data === 'string') {
              var frame = JSON.parse(data);
              if (frame && frame.type === 'open' && tracked[frame.endpoint] && frame.payload) {
                observe(frame.endpoint, frame.payload);
              }
            }
          } catch (e) {}
          return origSend.apply(this, arguments);
        };
      } catch (e) {}
    })()
    """

    /// Panel → web session bridge. Two entry points, both DOM-driven because
    /// dsh web exposes no session store and no per-session URL — clicking what
    /// the user would click is the only gesture available:
    ///
    ///   * window.__dshNewSession(workspaceName) — the Projects panel's "新会话":
    ///     clicks the workspace row's own "+" button, i.e. dsh's create-or-reuse
    ///     gesture (reuse the workspace's blank session, else create, then open).
    ///     The shell never POSTs session/create for this: a session created
    ///     behind the page's back stays invisible (the sidebar shows a blank
    ///     session only while it is the current one), so there would be no row
    ///     to click and one empty session would pile up per click.
    ///   * window.__dshOpenSession(sessionId, workspaceName) — switch dsh web to
    ///     an existing session. Two strategies, in order:
    ///   1. the row whose text equals the session's title (session/list ->
    ///      projections.values.title) — exact, but only named sessions have one;
    ///   2. the first session row INSIDE the sidebar group named after the
    ///      workspace directory (the shell knows that name) — this is what makes
    ///      an untitled, just-created session reachable at all.
    /// Resolves to {ok, via} or {ok:false, reason}; main.swift awaits it through
    /// callAsyncJavaScript because evaluateJavaScript cannot return a promise
    /// (docs/process/dsh-version-impact.md B10).
    private static let sessionOpenerScript = """
    (function () {
      if (window.__dshSessionOpener) return;
      window.__dshSessionOpener = true;
      function rows() {
        return Array.prototype.slice.call(document.querySelectorAll('[role="treeitem"]'));
      }
      function isSessionRow(node) {
        return (node.className || "").indexOf("sessionRow") !== -1;
      }
      function lines(node) {
        return (node.innerText || "").split(String.fromCharCode(10)).map(function (s) { return s.trim(); });
      }
      function expandGroups() {
        var all = rows();
        for (var g = 0; g < all.length; g++) {
          if (all[g].getAttribute("aria-expanded") === "false") all[g].click();
        }
      }
      function findAndClick(title) {
        var all = rows();
        for (var i = 0; i < all.length; i++) {
          if (!isSessionRow(all[i])) continue;
          if (lines(all[i]).indexOf(title) !== -1) { all[i].click(); return true; }
        }
        return false;
      }
      // The workspace (group) row whose text mentions the directory name.
      function groupRow(name) {
        var all = rows();
        for (var i = 0; i < all.length; i++) {
          if (isSessionRow(all[i])) continue;
          if (lines(all[i]).indexOf(name) !== -1) return all[i];
        }
        for (var j = 0; j < all.length; j++) {
          if (isSessionRow(all[j])) continue;
          if ((all[j].innerText || "").indexOf(name) !== -1) return all[j];
        }
        return null;
      }
      // The first session row nested under a group (dsh lists a group's sessions
      // by recency, so the first one is the most recent).
      function firstSessionUnder(group) {
        var all = rows(), seen = false;
        for (var i = 0; i < all.length; i++) {
          var node = all[i];
          if (node === group) { seen = true; continue; }
          if (!seen) continue;
          if (isSessionRow(node)) return node;
          if (group.contains && group.contains(node)) continue;
          return null;
        }
        return null;
      }
      // What the sidebar looked like — main.swift logs this on failure (B10).
      function probe() {
        var all = rows(), groups = 0, sessionRows = 0;
        for (var i = 0; i < all.length; i++) { if (isSessionRow(all[i])) sessionRows++; else groups++; }
        return { groups: groups, sessionRows: sessionRows };
      }
      function failed(reason, name) {
        var out = probe();
        out.ok = false;
        out.reason = reason;
        out.workspaceFound = name ? !!groupRow(name) : false;
        return out;
      }
      function openByWorkspace(name, attempt) {
        if (!name) { console.log("[dsh-opener] row-not-found (no workspace name)"); return failed("row-not-found", null); }
        expandGroups();
        var group = groupRow(name);
        if (group) {
          if (group.getAttribute("aria-expanded") === "false") group.click();
          var session = firstSessionUnder(group);
          if (session) { session.click(); return { ok: true, via: "workspace" }; }
        }
        if (attempt < 8) {
          return new Promise(function (resolve) {
            setTimeout(function () { resolve(openByWorkspace(name, attempt + 1)); }, 150);
          });
        }
        console.log("[dsh-opener] workspace-row-not-found", name);
        return failed("workspace-row-not-found", name);
      }
      function openById(sessionId, title, workspaceName, attempt) {
        if (findAndClick(title)) return { ok: true, via: "title" };
        if (attempt < 8) {
          expandGroups();
          return new Promise(function (resolve) {
            setTimeout(function () { resolve(openById(sessionId, title, workspaceName, attempt + 1)); }, 120);
          });
        }
        return openByWorkspace(workspaceName, 0);
      }
      // One session-list call in the shape the RUNNING server expects:
      //   dsh >= 0.1.2 — POST /api/session/list, method = "session/list",
      //                  args wrapped in payload.args._request;
      //   dsh <= 0.1.1 — POST /api/session.list, method = "session.list", payload = args.
      // The two must match (0.1.2 rejects "method does not match endpoint"), and
      // which one is right is only known at runtime — hence the fallback below.
      function fetchSessions(modern) {
        var rpcId = "dsh-open-" + Date.now();
        var req = modern
          ? {
              url: "/api/session/list",
              body: { type: "client-request", rpcId: rpcId, method: "session/list", payload: { args: { _request: {} } } }
            }
          : {
              url: "/api/session.list",
              body: { type: "client-request", rpcId: rpcId, method: "session.list", payload: {} }
            };
        return fetch(req.url, {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify(req.body)
        }).then(function (res) { return res.json(); }).then(function (json) {
          var ok = json && json.result && json.result.ok && json.result.value;
          var items = (ok && json.result.value.items) || null;
          if (!items) console.log("[dsh-opener] list failed", modern ? "modern" : "legacy", json && json.result && json.result.error && json.result.error.message);
          return items;
        }).catch(function (err) { console.log("[dsh-opener] list error", String(err)); return null; });
      }
      // The workspace row's own "new session" button. dsh's gesture (not ours):
      // reuse the workspace's blank session when there is one, otherwise create
      // it, then OPEN it. Reusing it here rather than POSTing session/create is
      // what makes the result visible at all — the sidebar renders a blank
      // session ONLY while it is the current one ("among blank sessions, only
      // the current one is visible"), so a session created behind the page's
      // back has no row to open, and clicking a row is how the shell switches
      // the page. It also stops one empty session piling up per click.
      function newSessionButton(row) {
        var buttons = row.querySelectorAll("button");
        return buttons.length === 0 ? null : buttons[buttons.length - 1];
      }
      function newSessionInWorkspace(name, attempt) {
        var group = groupRow(name);
        if (group !== null) {
          var button = newSessionButton(group);
          if (button !== null) {
            var label = button.getAttribute("aria-label") || "";
            button.click();
            // The sidebar does not scroll to a newly selected workspace on its
            // own, and a long list hides it below the fold: bring the row into
            // view once React has re-rendered the selection (re-find it — the
            // click can replace the row element).
            setTimeout(function () {
              var row = groupRow(name);
              if (row && row.scrollIntoView) {
                try { row.scrollIntoView({ block: "nearest" }); } catch (e) {}
              }
            }, 300);
            return { ok: true, via: "workspace-new-session", button: label };
          }
        }
        // The row can be a moment late (a workspace registered seconds ago
        // arrives through dsh's own workspace stream).
        if (attempt < 12) {
          return new Promise(function (resolve) {
            setTimeout(function () { resolve(newSessionInWorkspace(name, attempt + 1)); }, 150);
          });
        }
        console.log("[dsh-opener] new-session workspace-row-not-found", name);
        return failed("workspace-row-not-found", name);
      }
      window.__dshNewSession = function (workspaceName) {
        if (!workspaceName) return { ok: false, reason: "no-workspace" };
        return newSessionInWorkspace(workspaceName, 0);
      };
      window.__dshOpenSession = function (sessionId, workspaceName) {
        if (!sessionId) return { ok: false, reason: "no-id" };
        return fetchSessions(true).then(function (items) {
          if (items) return items;
          return fetchSessions(false);   // older dsh: dot method surface
        }).then(function (items) {
          items = items || [];
          var target = null;
          for (var i = 0; i < items.length; i++) { if (items[i].sessionId === sessionId) { target = items[i]; break; } }
          if (!target) {
            // Not in the page's list yet (client has not re-fetched): fall back to
            // the workspace group rather than giving up.
            if (workspaceName) return openByWorkspace(workspaceName, 0);
            console.log("[dsh-opener] no-session", sessionId);
            return failed("no-session", workspaceName);
          }
          var projections = target.projections && target.projections.values;
          var title = (projections && projections.title) || "";
          if (!title) return openByWorkspace(workspaceName, 0);   // untitled: no text to match
          return openById(sessionId, title, workspaceName, 0);
        }).catch(function (err) { console.log("[dsh-opener] error", String(err)); return { ok: false, reason: String(err) }; });
      };
    })()
    """


    /// Panel → composer bridge. dsh web's composer is a Lexical editor whose
    /// references are `reference-chip` decorator nodes: a reference picked from
    /// the "@" menu and this insertion are therefore the SAME node, and the
    /// source registry serializes it back to its `ref` text ("@path") when the
    /// message is sent — what the model reads is identical either way. Writing
    /// the node beats faking keystrokes: it does not depend on which element
    /// holds focus, and it cannot half-type a token the user then sends.
    ///
    /// Coupling surface (docs/process/dsh-version-impact.md — "composer DOM + node
    /// registry"). Every hop is a dsh-private detail, so every hop is guarded
    /// and reports WHY it failed instead of throwing into the void:
    ///   [data-composer-input]        the composer's contenteditable (slot mark)
    ///   el.__lexicalEditor           Lexical stamps the editor onto its root
    ///   editor._nodes[type].klass    the node classes (module-private, so the
    ///                                chip class is only reachable here)
    ///   editor._pendingEditorState   the state an update() callback edits
    private static let composerReferenceScript = """
    (function () {
      if (window.__dshInsertFileReference) return;
      window.__dshInsertFileReference = function (mention, label, appearance) {
        var el = document.querySelector('[data-composer-input]');
        if (!el) return { ok: false, reason: 'no-composer' };
        var editor = el.__lexicalEditor;
        // No session open: the composer renders inert (the hero state) with no
        // editor behind it — nothing to write into.
        if (!editor) return { ok: false, reason: 'no-editor' };
        var chipReg = editor._nodes && editor._nodes.get('reference-chip');
        var textReg = editor._nodes && editor._nodes.get('text');
        var chipClass = chipReg && chipReg.klass;
        var textClass = textReg && textReg.klass;
        if (!chipClass || !textClass) return { ok: false, reason: 'unknown-composer' };
        var out = { ok: false, reason: 'not-run' };
        try {
          editor.update(function () {
            var state = editor._pendingEditorState;
            var root = state && state._nodeMap && state._nodeMap.get('root');
            if (!root) { out.reason = 'no-root'; return; }
            var nodes = [];
            // An @ token only reads as a reference at the start of a line or
            // after whitespace, so never glue it to the draft's last character.
            var tail = root.getTextContent();
            // No escape sequences anywhere in this script: it is a Swift string
            // literal, and Swift EATS a lone escape before the page ever sees it
            // (the page then gets a raw newline inside a JS string literal, the
            // script fails to parse, and the bridge silently never installs).
            // Whitespace is therefore matched by character code: 32 space, 10 LF,
            // 9 TAB, 13 CR, 160 NBSP.
            var lastCode = tail === '' ? -1 : tail.charCodeAt(tail.length - 1);
            var atWhitespace = [32, 10, 9, 13, 160].indexOf(lastCode) !== -1;
            if (tail !== '' && !atWhitespace) nodes.push(new textClass(' '));
            nodes.push(new chipClass({ source: 'reference', ref: mention, label: label,
                                       appearance: appearance, clipboardText: mention }));
            nodes.push(new textClass(' '));
            root.selectEnd().insertNodes(nodes);
            out.ok = true;
            out.mode = 'chip';
            delete out.reason;
          });
        } catch (e) {
          out.ok = false;
          out.reason = 'throw: ' + (e && e.message ? e.message : String(e));
        }
        // Leave the caret in the composer so the user can keep typing.
        if (out.ok) { try { el.focus(); } catch (e2) {} }
        return out;
      };
    })()
    """

    /// Interceptor for dsh web's file-open requests, in two layers because
    /// dsh changed how its file links open:
    ///
    /// 1. CLICK capture (dsh >= 0.1.5, where dsh ships its own file/document
    ///    panel). `openFile` now calls `ctx.sidebarRight.openResource(...)`
    ///    entirely in-page, so NO host RPC is issued and the fetch patch below
    ///    never fires. We catch the click at the document capture phase for the
    ///    three file-link surfaces — inline mentions
    ///    (`<code><button class="…fileMention…" title="<path>">`), the
    ///    produced-files row (`[data-produced-files-row] button[title="<path>"]`)
    ///    and tool rows (`read` / `write` / `edit` render
    ///    `<button class="…fileLink…">` whose text is the display path and which
    ///    has no title) — post the path to the native preview panel, and swallow
    ///    the event so dsh's own panel stays closed. Workspace-relative paths are
    ///    resolved natively against the active project directory and a leading
    ///    `~` against home (dsh <= 0.1.4 resolved relative paths against the
    ///    session cwd before sending the RPC).
    ///
    /// 2. FETCH patch (dsh <= 0.1.4 and any future host-RPC surface). dsh web
    ///    opened files by calling the host RPC `host.openPath` (<= 0.1.1) or
    ///    the session controller's `session/openWorkspacePath` (0.1.2 … 0.1.4),
    ///    which the client sends as an HTTP POST to `/api/<method>` with body
    ///    `{type:"client-request", rpcId, method, payload:{args:{request:{path}}}}`
    ///    (see @deepseek-ai/dsh-client-connection: callUnary → postJson →
    ///    doFetch → globalThis.fetch). The request is swallowed and replaced
    ///    with a fake successful `server-response`, so the page never opens the
    ///    system default app and the client promise resolves cleanly. All other
    ///    API calls pass through untouched.
    ///
    /// Diagnostic flags (DSH_PREVIEW_DEBUG=1) record install + hits.
    private static let previewInterceptorScript = """
    (function () {
      window.__dshPreviewInstalled = true;

      // Layer 1 — capture clicks on dsh's own file links (dsh >= 0.1.5). From
      // 0.1.5 dsh ships its own file/document panel and `openFile` opens it
      // in-page via ctx.sidebarRight.openResource(...): no host RPC is issued,
      // so the fetch patch below never sees the path. The click is the last
      // place it is visible. File-link surfaces, by dsh generation:
      //   * inline mentions  — <code><button class="…fileMention…" title="<path>">
      //   * markdown file links — <button class="…fileMention …fileLink…" title="<path>">
      //   * produced files   — 0.1.5/0.1.6 [data-produced-files-row] button[title];
      //     0.1.7 dropped that row and renders produced files as inline mentions.
      //   * tool rows        — read/write/edit render <button class="…fileLink…">
      //     whose TEXT is the workspace-relative (or `~`-abbreviated) path and
      //     which carries no title at all.
      //   * delivered files  — [data-presented-files-row] cards: the full-card
      //     overlay previews through `openFile`; the overlay carries the absolute
      //     path in `title`. dsh >= 0.1.7 also adds an "open in app" split
      //     control ([data-open-target], primary + chevron) inside the card that
      //     launches the OS default app / reveals in Finder — that belongs to dsh
      //     and is NEVER hijacked (see the guard below).
      //   * changes review   — 0.1.7 [data-changed-files] card: its header / file
      //     rows open dsh's sidebar diff tab; we route them to the native preview
      //     panel instead (the old produced-files behaviour), reading the absolute
      //     path from the hidden span named by the control's aria-describedby.
      // dsh's own file-tree rows also carry a path title and must keep their own
      // behaviour, so only these surfaces are matched. A card's chevron
      // (aria-haspopup="menu") opens its own default-app/reveal menu and is left
      // to dsh.
      document.addEventListener('click', function (event) {
        var target = event.target;
        var control = target && target.closest ? target.closest('button') : null;
        if (!control) return;
        if (control.getAttribute('aria-haspopup') === 'menu') return;
        // dsh >= 0.1.7 delivered-file cards (and sidebars) grow an "open in app"
        // split control ([data-open-target]): its primary button opens the OS
        // default app and its chevron opens the app/reveal menu. Both belong to
        // dsh and the OS — never redirect them to the native preview panel.
        if (control.closest('[data-open-target]') !== null) return;
        var className = String(control.className || '');
        var clickPath = null;
        if (control.closest('[data-changed-files]') !== null) {
          // dsh 0.1.7 "changes review" card: the header / a file row opens dsh's
          // sidebar diff tab. Route it to the native preview panel instead (what
          // the old produced-files row did). The hidden span named by the
          // control's aria-describedby carries the absolute path; a multi-file
          // header falls back to its first row. The expand/collapse toggle is
          // left to dsh (no path, so nothing is swallowed below).
          if (className.indexOf('toggle') === -1) {
            var describedId = control.getAttribute('aria-describedby');
            var holder = describedId !== null ? document.getElementById(describedId) : null;
            if (!holder || !holder.textContent) {
              var firstRow = control.closest('[data-changed-files]').querySelector('button[aria-describedby]');
              var firstId = firstRow !== null ? firstRow.getAttribute('aria-describedby') : null;
              holder = firstId !== null ? document.getElementById(firstId) : null;
            }
            clickPath = holder && holder.textContent ? holder.textContent.trim() : null;
          }
        } else if (control.closest('[data-presented-files-row]') !== null) {
          // Delivered-file card: the overlay button holds the absolute path in
          // its title; the "Open" button has no title, so read the card's.
          var card = control.closest('[data-presented-file]');
          var titled = card && card.querySelector ? card.querySelector('button[title]') : null;
          clickPath = control.getAttribute('title') || (titled && titled.getAttribute('title')) || null;
        } else if (control.closest('code') !== null || className.indexOf('fileMention') !== -1
            || control.closest('[data-produced-files-row]') !== null) {
          clickPath = control.getAttribute('title');
        } else if (className.indexOf('fileLink') !== -1) {
          // Tool row: the raw path lives only in the closure, not the DOM; the
          // link text is its display form, which the native side resolves
          // (relative → project dir, `~` → home).
          clickPath = (control.textContent || '').trim();
        }
        if (!clickPath) return;
        window.__dshPreviewClick = clickPath;
        try {
          window.webkit.messageHandlers.dshPreview.postMessage({ path: clickPath, source: 'click' });
        } catch (err) {}
        event.preventDefault();
        event.stopPropagation();
        if (event.stopImmediatePropagation) event.stopImmediatePropagation();
      }, true);

      // Layer 2 — swallow the legacy host RPC older dsh clients sent.
      var origFetch = window.fetch;
      window.fetch = function (input, init) {
        var url = typeof input === 'string' ? input : (input && (input.href || input.url)) || '';
        // dsh 0.1.2+ moved file-open to the session controller RPC
        // session/openWorkspacePath (endpoint /api/session/openWorkspacePath,
        // payload.args.path); match the legacy host.openPath too and accept
        // either payload shape.
        if (url.indexOf('/api/host.openPath') !== -1 || url.indexOf('/openWorkspacePath') !== -1) {
          var body = null;
          try { body = JSON.parse((init && init.body) || '{}'); } catch (e) {}
          var pl = (body && body.payload) || {};
          var args = pl.args || {};
          var req = args.request || {};
          var path = (typeof req.path === 'string') ? req.path
                   : (typeof args.path === 'string') ? args.path
                   : (typeof pl.path === 'string') ? pl.path : null;
          if (path && path.charAt(0) === '/') {
            window.__dshPreviewHit = path;
            try {
              window.webkit.messageHandlers.dshPreview.postMessage({ path: path });
            } catch (err) {}
            return Promise.resolve(new Response(JSON.stringify({
              type: 'server-response',
              rpcId: body.rpcId,
              result: { ok: true, value: { opened: true } }
            }), { status: 200, headers: { 'content-type': 'application/json' } }));
          }
        }
        return origFetch.apply(this, arguments);
      };
    })();
    """

    private func buildStatusOverlay() {
        guard let content = window.contentView else { return }
        statusView = NSView(frame: content.bounds)
        statusView.autoresizingMask = [.width, .height]
        statusView.wantsLayer = true
        statusView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        statusSpinner = NSProgressIndicator()
        statusSpinner.style = .spinning
        statusSpinner.controlSize = .large
        statusSpinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel = NSTextField(labelWithString: L10n.tr("status.starting"))
        statusLabel.font = .systemFont(ofSize: 15)
        statusLabel.alignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        retryButton = NSButton(title: L10n.tr("btn.retry"), target: self, action: #selector(retryTapped))
        retryButton.isHidden = true
        retryButton.translatesAutoresizingMaskIntoConstraints = false

        statusView.addSubview(statusSpinner)
        statusView.addSubview(statusLabel)
        statusView.addSubview(retryButton)
        NSLayoutConstraint.activate([
            statusSpinner.centerXAnchor.constraint(equalTo: statusView.centerXAnchor),
            statusSpinner.centerYAnchor.constraint(equalTo: statusView.centerYAnchor, constant: -24),
            statusLabel.topAnchor.constraint(equalTo: statusSpinner.bottomAnchor, constant: 16),
            statusLabel.centerXAnchor.constraint(equalTo: statusView.centerXAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: statusView.leadingAnchor, constant: 40),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusView.trailingAnchor, constant: -40),
            retryButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 16),
            retryButton.centerXAnchor.constraint(equalTo: statusView.centerXAnchor),
        ])
        content.addSubview(statusView, positioned: .above, relativeTo: nil)
    }

    private func showStatus(_ text: String, spinner: Bool, retry: Bool) {
        statusLabel.stringValue = text
        statusSpinner.isHidden = !spinner
        if spinner { statusSpinner.startAnimation(nil) } else { statusSpinner.stopAnimation(nil) }
        retryButton.isHidden = !retry
        statusView.isHidden = false
    }

    private func hideStatus() {
        statusSpinner.stopAnimation(nil)
        statusView.isHidden = true
    }

    // MARK: Server boot

    // MARK: session snapshots — window, rollback, quit

    /// Menu entry: show the snapshot list (creating the window on first use).
    @objc private func openSessionSnapshots(_ sender: Any?) {
        if snapshotWindowController == nil {
            let controller = SnapshotWindowController()
            controller.dshHome = { [weak self] in
                self?.dshDataHome ?? ShellPaths.home()
            }
            controller.onRollback = { [weak self] entry in
                self?.confirmAndRollback(entry)
            }
            snapshotWindowController = controller
        }
        snapshotWindowController?.setNotice(snapshotNotice)
        snapshotWindowController?.show()
    }

    /// Preview the rollback, confirm what it will touch, then — with dsh web
    /// stopped — run the transaction and quit. The app must not keep running
    /// afterwards: a live dsh would immediately re-migrate the restored sessions.
    private func confirmAndRollback(_ entry: SnapshotModel.Entry) {
        guard let updater = currentUpdater(), let dshVersion = updater.currentVersion else {
            presentSimpleAlert(L10n.tr("snapshot.title"), L10n.tr("snapshot.unavailable"))
            return
        }
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        let base = ["--home", dshDataHome]
        let planJSON = CoreBridge.run(["snapshot", "plan-rollback", "--id", entry.id,
                                       "--current-dsh", dshVersion,
                                       "--min-supported", Self.minSupportedDshVersion] + base,
                                      timeout: 120, preferBundledNode: true)
        guard let planJSON = planJSON, let plan = SnapshotModel.parseRollback(planJSON) else {
            presentSimpleAlert(L10n.tr("snapshot.title"), L10n.tr("snapshot.unavailable"))
            return
        }

        var lines: [String] = []
        if plan.restoreCount + plan.addMissingCount > 0 {
            lines.append(L10n.tr("snapshot.confirm.restore", plan.restoreCount + plan.addMissingCount))
        }
        if plan.quarantineCount > 0 {
            lines.append(L10n.tr("snapshot.confirm.quarantine", plan.quarantineCount))
        }
        if plan.touchesTree, let target = plan.treeVersion {
            lines.append(L10n.tr("snapshot.confirm.tree", target))
        } else {
            lines.append(L10n.tr("snapshot.confirm.treeNone"))
        }
        if let reason = plan.fallbackReason {
            lines.append("(" + reason + ")")
        }
        lines.append(L10n.tr("snapshot.confirm.quit"))

        let alert = NSAlert()
        alert.messageText = L10n.tr("snapshot.confirm.title")
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: L10n.tr("snapshot.action.rollback"))
        alert.addButton(withTitle: L10n.tr("btn.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // dsh web must be gone before the files move: a live writer would race
        // the quarantine/clone steps (and its own session locks would survive).
        server.stop()
        AppLog.shared.log("snapshot rollback: dsh web stopped, running transaction for " + entry.id)
        var rollbackArgs = ["snapshot", "rollback", "--id", entry.id, "--server-stopped",
                            "--current-app", appVersion, "--current-dsh", dshVersion,
                            "--dsh-dir", updater.dshDir,
                            "--min-supported", Self.minSupportedDshVersion]
        if let lock = committedRuntimeLockPath(dshVersion: entry.dshVersion) {
            rollbackArgs += ["--expected-lock", lock]
        }
        let out = CoreBridge.run(rollbackArgs + base, timeout: 900, preferBundledNode: true)
        guard let out = out,
              let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            AppLog.shared.log("snapshot rollback: transaction failed to run")
            presentSimpleAlert(L10n.tr("snapshot.title"), L10n.tr("snapshot.rollback.failed", "cli"))
            return
        }
        if (json["partial"] as? Bool) == true, let needed = json["needsTreeInstall"] as? String {
            // The pool never captured that dsh version (the user jumped straight
            // from an app that predates this feature). Fill it now — the version
            // is on the registry — then let the CLI finish the transaction
            // (swap the tree, write the state file, clear the journal).
            AppLog.shared.log("snapshot rollback: data rolled back; filling the tree pool with dsh " + needed)
            let poolDir = (ShellPaths.shellDir(home: dshDataHome) as NSString)
                .appendingPathComponent("snapshots/trees/" + needed)
            // Install from the committed lock when the app ships one for that
            // version (reproducible closure — see docs/process/dsh-version-impact.md R8).
            guard updater.installVersion(needed, into: poolDir, registry: RegistryConfig.current,
                                         lockPath: committedRuntimeLockPath(dshVersion: needed)) != nil else {
                presentSimpleAlert(L10n.tr("snapshot.title"), L10n.tr("snapshot.rollback.needsTree", needed))
                return
            }
            let finished = CoreBridge.run(["snapshot", "finish-rollback", "--id", entry.id,
                                           "--current-app", appVersion, "--current-dsh", dshVersion,
                                           "--dsh-dir", updater.dshDir] + base,
                                          timeout: 600, preferBundledNode: true)
            if finished == nil {
                AppLog.shared.log("snapshot rollback: finish-rollback failed after filling the pool")
                presentSimpleAlert(L10n.tr("snapshot.title"), L10n.tr("snapshot.rollback.needsTree", needed))
                return
            }
        }
        AppLog.shared.log("snapshot rollback done for " + entry.id + " — quitting")
        let done = NSAlert()
        done.messageText = L10n.tr("snapshot.title")
        done.informativeText = L10n.tr("snapshot.rollback.done", entry.id)
        done.addButton(withTitle: L10n.tr("btn.ok"))
        done.runModal()
        NSApp.terminate(nil)
    }

    /// One-time notice after the whole dsh home was moved to the isolated directory.
    private func presentHomeMigrationNoticeIfNeeded() {
        guard let info = homeMigrationInfo, let window = window else { return }
        let guide = info.guide ?? ShellPaths.homeMigrationGuidePath(home: dshDataHome)
        let alert = NSAlert()
        alert.messageText = L10n.tr("home.migrated.title")
        alert.informativeText = L10n.tr("home.migrated.info", info.from, info.to, guide)
        alert.addButton(withTitle: L10n.tr("home.migrated.guide"))
        alert.addButton(withTitle: L10n.tr("btn.ok"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: guide))
        }
        AppLog.shared.log("home migration notice shown (\(info.from) -> \(info.to))")
    }

    /// Settings menu toggle: restore the official ~/.dsh home, or switch back to the isolated home.
    @objc private func toggleHomeIsolation(_ sender: Any?) {
        guard !homeWasExplicit else { return }
        let isolated = ShellPaths.defaultAppHome(dev: isDevBuild)
        let official = isDevBuild ? ShellPaths.legacyDevHome() : ShellPaths.officialHome()
        let usingOfficial = UserDefaults.standard.bool(forKey: homeModePreferenceKey)

        if usingOfficial {
            let alert = NSAlert()
            alert.messageText = L10n.tr("home.enable.title")
            alert.informativeText = L10n.tr("home.enable.confirm", isolated, official)
            alert.addButton(withTitle: L10n.tr("home.enable.title"))
            alert.addButton(withTitle: L10n.tr("btn.cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(false, forKey: homeModePreferenceKey)
            AppLog.shared.log("home isolation: switched back to isolated mode (\(isolated))")
            presentSimpleAlert(L10n.tr("home.enable.title"), L10n.tr("home.enable.done", isolated))
            NSApp.terminate(nil)
            return
        }

        let alert = NSAlert()
        alert.messageText = L10n.tr("home.restore.title")
        alert.informativeText = L10n.tr("home.restore.confirm", isolated, official)
        alert.addButton(withTitle: L10n.tr("home.restore.title"))
        alert.addButton(withTitle: L10n.tr("btn.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // A live dsh writer would race the rename; stop it first (same rule as
        // snapshot rollback). The app quits right after a successful restore.
        server.stop()
        let result = ShellPaths.restoreIsolatedHome(appHome: isolated, official: official)
        guard result.moved else {
            AppLog.shared.log("home isolation: restore failed (\(result.reason)) \(isolated) -> \(official)")
            presentSimpleAlert(L10n.tr("home.restore.title"),
                               L10n.tr("home.restore.failed", result.reason, isolated, official))
            return
        }
        UserDefaults.standard.set(true, forKey: homeModePreferenceKey)
        AppLog.shared.log("home isolation: restored \(result.from) -> \(result.to)" + (result.backup.map { " (backup: \($0))" } ?? ""))
        let body = result.backup.map { L10n.tr("home.restore.doneBackup", result.to, $0) }
            ?? L10n.tr("home.restore.done", result.to)
        presentSimpleAlert(L10n.tr("home.restore.title"), body)
        NSApp.terminate(nil)
    }

    /// One-time notice after a real shell-data layout migration. Never shown on
    /// a fresh install or an already-migrated home (they move nothing).
    private func presentStorageMigrationNoticeIfNeeded() {
        guard !storageMigrationEntries.isEmpty, let window = window else { return }
        let guide = ShellPaths.rollbackGuidePath(home: dshDataHome)
        let alert = NSAlert()
        alert.messageText = L10n.tr("storage.migrated.title")
        alert.informativeText = L10n.tr("storage.migrated.info", storageMigrationEntries.count, guide)
        alert.addButton(withTitle: L10n.tr("storage.migrated.guide"))
        alert.addButton(withTitle: L10n.tr("btn.ok"))
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: guide))
        }
        AppLog.shared.log("storage migration notice shown (\(storageMigrationEntries.count) entries)")
    }

    /// One-button informational alert.
    private func presentSimpleAlert(_ title: String, _ body: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.addButton(withTitle: L10n.tr("btn.ok"))
        alert.runModal()
    }

    @objc private func openSessionSnapshotsPlaceholder() {}
    /// Capture the running dsh tree into the version pool — called only once the
    /// page has finished loading, i.e. this tree has PROVEN it boots. A tree
    /// captured any earlier can be one that never started, and a rollback would
    /// then reinstall that broken tree (see docs/process/dsh-version-impact.md R8).
    private func captureRuntimeTree() {
        guard !didCaptureRuntimeTree else { return }
        guard let updater = currentUpdater(), let dshVersion = updater.currentVersion else { return }
        didCaptureRuntimeTree = true
        let lockPath = committedRuntimeLockPath(dshVersion: dshVersion)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var args = ["snapshot", "tree",
                        "--dsh-version", dshVersion,
                        "--dsh-dir", updater.dshDir,
                        "--home", self.dshDataHome]
            if let lockPath = lockPath { args += ["--expected-lock", lockPath] }
            guard let out = CoreBridge.run(args, timeout: 300, preferBundledNode: true) else {
                AppLog.shared.log("snapshot tree: capture hook unavailable")
                return
            }
            AppLog.shared.log("snapshot tree: " + out)
        }
    }

    /// The committed runtime lock for one dsh version, shipped inside the app
    /// (`Contents/Resources/runtime-locks/dsh-<version>/package-lock.json`).
    private func committedRuntimeLockPath(dshVersion: String) -> String? {
        guard let res = Bundle.main.resourceURL else { return nil }
        let path = res.appendingPathComponent("runtime-locks/dsh-" + dshVersion + "/package-lock.json").path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    // MARK: session snapshots — upgrade integration

    /// Take the pre-upgrade snapshot (data + the outgoing tree). Failure never
    /// blocks the upgrade, but it is logged loudly: without it the migration
    /// cannot be rolled back.
    private func snapshotBeforeUpgrade(from current: String, to target: String, updater: DSHUpdater) {
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        let out = CoreBridge.run(["snapshot", "create",
                                  "--reason", "dsh-upgrade",
                                  "--app-version", appVersion,
                                  "--dsh-version", target,
                                  "--from-app", appVersion,
                                  "--from-dsh", current,
                                  "--dsh-dir", updater.dshDir,
                                  "--home", dshDataHome],
                                 timeout: 600, preferBundledNode: true)
        guard let out = out, let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String else {
            snapshotNotice = L10n.tr("snapshot.unavailable")
            AppLog.shared.log("snapshot before upgrade: FAILED — the dsh upgrade will not be rollbackable")
            return
        }
        let tree = ((json["tree"] as? [String: Any])?["action"] as? String) ?? "?"
        AppLog.shared.log("snapshot before upgrade: id=\(id) tree=\(tree) (" + current + " -> " + target + ")")
    }

    /// After a successful in-place install: pin the new combo so the next launch
    /// does not snapshot again (the pre-upgrade snapshot already covers it).
    private func adoptComboAfterUpgrade(dshVersion: String, updater: DSHUpdater) {
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        let out = CoreBridge.run(["snapshot", "launch",
                                  "--app-version", appVersion,
                                  "--dsh-version", dshVersion,
                                  "--dsh-dir", updater.dshDir,
                                  "--no-snapshot",
                                  "--home", dshDataHome],
                                 timeout: 600, preferBundledNode: true)
        AppLog.shared.log(out == nil
                          ? "snapshot after upgrade: could not record the new combo"
                          : "snapshot after upgrade: recorded dsh " + dshVersion)
    }

    // MARK: session snapshots (docs/design/shell/session-snapshot-rollback-design.md)

    /// The pre-spawn half of the snapshot feature (called from startServer on a
    /// background queue): capture the running dsh tree into the version pool,
    /// take a data snapshot when the (app, dsh) combo changed, update
    /// `shell/dsh-state.json` and prune. Never blocks or fails startup — every
    /// problem is logged and remembered in `snapshotNotice`.
    private func prepareSessionSnapshot() {
        guard let updater = currentUpdater(), let dshVersion = updater.currentVersion else {
            AppLog.shared.log("session snapshot: bundled runtime not found — skipped")
            return
        }
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        // --no-tree: the tree is captured AFTER the page loads (captureRuntimeTree).
        // Pooling a tree that never booted is how a broken build poisons every
        // later rollback (measured 2026-09-23).
        let args = ["snapshot", "launch",
                    "--app-version", appVersion,
                    "--dsh-version", dshVersion,
                    "--dsh-dir", updater.dshDir,
                    "--no-tree",
                    "--home", dshDataHome]
        guard let out = CoreBridge.run(args, timeout: 300, preferBundledNode: true),
              let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            AppLog.shared.log("session snapshot: launch hook unavailable (core CLI / bundled node missing)")
            snapshotNotice = L10n.tr("snapshot.unavailable")
            return
        }
        let launch = json["launch"] as? [String: Any]
        let action = (launch?["action"] as? String) ?? "?"
        let reason = (launch?["reason"] as? String) ?? "-"
        let id = (json["snapshotId"] as? String) ?? "-"
        let tree = ((json["tree"] as? [String: Any])?["action"] as? String) ?? "?"
        AppLog.shared.log("session snapshot: app=\(appVersion) dsh=\(dshVersion) action=\(action) reason=\(reason) id=\(id) tree=\(tree)")
        if let journal = json["journal"] as? [String: Any],
           (journal["status"] as? String) == "in-progress" {
            let step = (journal["nextStep"] as? String) ?? "?"
            AppLog.shared.log("session snapshot: an earlier rollback is unfinished at step '\(step)'")
            snapshotNotice = L10n.tr("snapshot.unfinished", step)
        }
        if (json["mismatch"] as? Bool) == true {
            let state = json["state"] as? [String: Any]
            let combo = state?["dataCombo"] as? [String: Any]
            AppLog.shared.log("session snapshot: session data belongs to dsh \((combo?["dsh"] as? String) ?? "?") but \(dshVersion) is installed")
        }
    }

    private func startServer() {
        showStatus(L10n.tr("status.starting"), spinner: true, retry: false)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            // Session snapshot FIRST. dsh migrates a session the moment it opens
            // one (it appends `session/end-seed`), and an upgrade makes that
            // migration irreversible — so the pre-upgrade state must be captured
            // before dsh web is allowed to run. Cheap: one tree clone per dsh
            // version, one data snapshot per (app, dsh) combo change.
            self.prepareSessionSnapshot()
            do {
                let url = try self.server.start()
                let didSpawn = self.server.spawned
                AppLog.shared.log("server ready: \(url.absoluteString) spawned=\(didSpawn)")
                DispatchQueue.main.async {
                    self.didSpawnServer = didSpawn
                    // Drop the auth cookies of long-gone instances BEFORE the page
                    // loads. dsh names each cookie after its authority (host:port)
                    // and cookies ignore ports, so every launch left one more behind
                    // — until the pile pushed the plugin-bundle request past node's
                    // 16 KiB header cap and every launch failed with 431
                    // ("Failed to load plugins"). See DshWebCookieJanitor.
                    DshWebCookieJanitor.purgeStale(keeping: DshWebCookieJanitor.authority(port: self.server.port)) {
                        AppLog.shared.log($0)
                    }
                    self.webView.load(URLRequest(url: url))
                    // Tell the terminal panel the server is reachable so any
                    // spawn deferred during server boot starts in the
                    // project directory (not ~).
                    self.terminalPanel?.serverReady(port: self.server.port)
                    // Tell the wiki panel too: deferred root loads resolve now.
                    self.wikiPanel?.serverReady(port: self.server.port)
                    // Tell the tasks panel: repo detection + issue load resolve now.
                    self.tasksPanel?.serverReady(port: self.server.port)
                    self.channelPanel?.ensureLoaded()
                    // Native RPC (wiki / issue-runner / session cwd) authenticates
                    // like a browser on dsh 0.1.2+: exchange the advertised launch
                    // token for its cookie once the server is up.
                    DshWebRPC.token = self.server.webToken
                    // Every launch records whether the native RPC surface actually
                    // authenticates: a fenced /api fails silently otherwise (401 →
                    // nil → "it just did not work"), and the panels can only say
                    // "failed". One line here answers it for good.
                    Self.probeNativeRPC(port: self.server.port)
                    if DshWebRPC.token == nil {
                        // Without the launch token nothing on /api can authenticate:
                        // session/create and session/prompt answer 401, so wiki
                        // generation and the issue runner fail (loudly, since the
                        // panels now report it) instead of silently doing nothing.
                        AppLog.shared.log("warning: dsh web advertised no launch token — native RPC cannot authenticate (401)")
                    }
                    // Listeners need the actual port + (0.1.2+) the launch token,
                    // both only known once dsh web is up.
                    self.startConfiguredChannelRunners()
                    // Stepwise auto-upgrade (throttled, non-blocking): detect +
                    // background-download a newer dsh, then ask the user before
                    // the in-place install. Deliberately after the server is up
                    // so boot is never delayed by a registry check or download.
                    self.scheduleAutoUpgradeIfNeeded()
                }
            } catch {
                AppLog.shared.log("server start failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.showStatus(L10n.tr("status.startFailed", error.localizedDescription), spinner: false, retry: true)
                }
            }
        }
    }

    /// After a successful dsh upgrade the running dsh web still serves the old
    /// code loaded into memory, so stop the server we spawned and bring dsh web
    /// up again for the newly installed dsh to take effect. A reused external
    /// server can't be restarted — the new dsh applies on next app launch. Also
    /// covers the case where startup previously failed (nothing serving): we
    /// then just start the server with the new code.
    private func restartServerAfterUpgrade() {
        // Stop a server this app spawned — it still runs the pre-upgrade code
        // in memory. If startup previously failed (nothing serving) or the
        // server was reused from outside, there is nothing of ours to stop.
        if server.spawned {
            server.stop()
        }
        // startServer() either reuses an already-serving external server (which
        // we cannot restart — the new dsh applies on next app launch) or spawns
        // a fresh dsh web with the newly installed code, then reloads the
        // WebView on the main thread (re-running the panel server-ready wiring).
        DispatchQueue.main.async {
            self.startServer()
        }
    }

    @objc private func retryTapped() {
        startServer()
    }

    // MARK: dsh upgrade & registry

    func autoUpgradeEnabled() -> Bool {
        if ProcessInfo.processInfo.environment["DSH_AUTO_UPGRADE"] == "0" { return false }
        return ShellConfig.shared.object(forKey: "autoUpgradeDsh") as? Bool ?? true
    }

    /// A DSHUpdater for the active bundled runtime, or nil when dsh is not the
    /// self-contained bundled runtime (auto/manual upgrades only apply there).
    private func currentUpdater() -> DSHUpdater? {
        guard let node = server.resolveNode(), let bin = server.resolveDSHBin(),
              let updater = DSHUpdater(nodePath: node, dshBin: bin) else { return nil }
        return updater
    }

    /// The next STEPWISE upgrade target for \`updater\`: among published stable/rc
    /// versions strictly newer than the installed one, the immediately-next by
    /// semver (never jumps to dist-tags.latest). Chosen in the shared core so
    /// every platform shares the rule; falls back to latest only if core is
    /// unavailable (degraded).
    private func stepTarget(for updater: DSHUpdater) -> String? {
        guard let current = updater.currentVersion else { return nil }
        let versions = updater.publishedVersions(registry: RegistryConfig.current)
        if let t = CoreBridge.nextStepTarget(current: current, versions: versions) {
            return t.isEmpty ? nil : t
        }
        if let latest = updater.latestVersion(registry: RegistryConfig.current),
           VersionKit.compare(latest, current) > 0 { return latest }
        return nil
    }

    /// Persist the next auto-upgrade run time as a delay from now. Only called
    /// when an auto round reaches a terminal outcome — never at the start — so
    /// a brief-session quit before a round completes does not consume the
    /// window and the next launch retries.
    private func deferAutoUpgrade(by delay: TimeInterval) {
        // When force-testing (DSH_AUTO_UPGRADE_NOW=1) leave the throttle alone so
        // every launch re-checks; otherwise persist the next-run delay.
        guard !forceAutoUpgradeNow else { return }
        ShellConfig.shared.set(Date().timeIntervalSince1970 + delay, forKey: "nextAutoUpgradeCheck")
    }

    /// Schedule a main-thread "remind me later" that re-runs the (now due) auto
    /// check. Added to .common so it also fires while a modal alert is up.
    private func remindAutoUpgradeLater(after delay: TimeInterval) {
        autoUpgradeReminderTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.scheduleAutoUpgradeIfNeeded()
        }
        RunLoop.main.add(t, forMode: .common)
        autoUpgradeReminderTimer = t
    }

    /// Auto-upgrade entry, called on the main thread (at boot and on a reminder
    /// timer). Due only once the persisted next-run time has passed. It never
    /// commits that next-run time up front — the next run time is written only
    /// when this round reaches an outcome (up-to-date → +24h; offline/step error
    /// → +2h; offered and deferred → +2h; applied → +24h). A newer step target
    /// is downloaded silently in the background, then the user is asked before
    /// the in-place install.
    private func scheduleAutoUpgradeIfNeeded() {
        guard autoUpgradeEnabled(), !upgradeInFlight else { return }
        let nextAt = ShellConfig.shared.double(forKey: "nextAutoUpgradeCheck")
        guard forceAutoUpgradeNow || Date().timeIntervalSince1970 >= nextAt else { return }
        // Grey out "Check & Upgrade dsh" while this auto round runs.
        autoUpgradeRunning = true

        DispatchQueue.global(qos: .utility).async { [weak self] in
            // Resolve on the background thread; every path below brings a single
            // terminal decision back to the main thread so autoUpgradeRunning is
            // always cleared (or carried into the download, which keeps the menu
            // greyed via upgradeInFlight).
            guard let self = self, let updater = self.currentUpdater(),
                  let current = updater.currentVersion else {
                DispatchQueue.main.async { self?.autoUpgradeRunning = false }
                return
            }
            let latest = updater.latestVersion(registry: RegistryConfig.current)
            guard latest != nil else {
                // Registry unreachable — retry shortly instead of burning the day.
                DispatchQueue.main.async {
                    self.autoUpgradeRunning = false
                    self.deferAutoUpgrade(by: 7200)
                    AppLog.shared.log("auto-upgrade: version check failed; will retry (registry=\(RegistryConfig.current))")
                }
                return
            }
            guard let target = self.stepTarget(for: updater) else {
                DispatchQueue.main.async {
                    self.autoUpgradeRunning = false
                    self.deferAutoUpgrade(by: 86_400)
                    AppLog.shared.log("auto-upgrade: up to date (\(current))")
                }
                return
            }
            AppLog.shared.log("auto-upgrade: next step \(current) -> \(target) via \(RegistryConfig.current)")
            DispatchQueue.main.async {
                // self is already non-optional here (bg guard); autoUpgradeRunning
                // stays true and download+apply keep the menu greyed.
                self.startDownloadThenPromptApply(updater: updater, current: current, target: target, origin: .auto)
            }
        }
    }

    /// Download phase shared by manual & auto: background-prefetch \`target\` into
    /// the shared npm cache (the live dsh tree is untouched), then prompt for
    /// the in-place install once the download completes. Runs fully in the
    /// background; only the step-completion prompt is surfaced to the user.
    private func startDownloadThenPromptApply(updater: DSHUpdater, current: String, target: String, origin: UpgradeOrigin) {
        guard !upgradeInFlight else { return }
        upgradeInFlight = true
        autoUpgradeReminderTimer?.invalidate()
        autoUpgradeReminderTimer = nil
        let token = UpgradeCancelToken()
        upgradeCancelToken = token

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var failure: String?
            do {
                _ = try updater.prefetch(registry: RegistryConfig.current, version: target, cancel: token)
            } catch {
                if !token.cancelled { failure = error.localizedDescription }
            }
            AppLog.shared.log("upgrade download \(target): \(failure ?? "ok")")

            DispatchQueue.main.async {
                self.upgradeCancelToken = nil
                if let failure = failure {
                    // Round ends here: re-enable the menu and retry auto shortly.
                    self.upgradeInFlight = false
                    self.autoUpgradeRunning = false
                    if origin == .auto { self.deferAutoUpgrade(by: 7200) }
                    let a = NSAlert()
                    a.messageText = L10n.tr("alert.downloadFailed")
                    a.informativeText = failure
                    a.addButton(withTitle: L10n.tr("btn.ok"))
                    a.runModal()
                    return
                }
                // upgradeInFlight stays true through the install-confirm + apply so
                // the menu remains greyed; it is cleared in offerApply/performApply.
                self.offerApply(updater: updater, current: current, target: target, origin: origin)
            }
        }
    }

    /// Second confirmation (manual & auto): the download finished; ask the user
    /// before replacing the live dsh tree and restarting. "Later" defers an
    /// auto offer by ~2h and schedules a reminder; a manual "Later" just stops
    /// (the user can re-check anytime).
    private func offerApply(updater: DSHUpdater, current: String, target: String, origin: UpgradeOrigin) {
        let a = NSAlert()
        a.messageText = L10n.tr("alert.downloadDone", target)
        a.informativeText = L10n.tr("alert.downloadDoneInfo")
        a.addButton(withTitle: L10n.tr("btn.installNow"))
        a.addButton(withTitle: L10n.tr("btn.later"))
        if a.runModal() == .alertFirstButtonReturn {
            // upgradeInFlight / autoUpgradeRunning stay true through the apply.
            performApply(updater: updater, current: current, target: target, origin: origin)
        } else {
            // Declined ("Later"): this round is done.
            upgradeInFlight = false
            autoUpgradeRunning = false
            if origin == .auto {
                deferAutoUpgrade(by: 7200)
                remindAutoUpgradeLater(after: 7200)
            }
        }
    }

    /// In-place install (with backup & automatic rollback on failure) on a
    /// background queue, then restart the server so the new dsh takes effect.
    private func performApply(updater: DSHUpdater, current: String, target: String, origin: UpgradeOrigin) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            // Snapshot FIRST: upgrading dsh migrates every session it opens and
            // that migration cannot be undone by dsh itself, so the pre-upgrade
            // state (data + the tree being replaced) must be on disk before a
            // single new-dsh byte runs. See docs/design/shell/session-snapshot-rollback-design.md §5.
            self.snapshotBeforeUpgrade(from: current, to: target, updater: updater)
            do {
                let new = try updater.apply(registry: RegistryConfig.current, version: target)
                self.server.refreshFacts()
                AppLog.shared.log("upgrade applied: \(current) -> \(new)")
                // Record the new combo WITHOUT a second snapshot (this upgrade's
                // snapshot is already on disk) so the next launch does not
                // snapshot a half-migrated data set.
                self.adoptComboAfterUpgrade(dshVersion: new, updater: updater)
                DispatchQueue.main.async {
                    self.upgradeInFlight = false
                    self.autoUpgradeRunning = false
                    self.autoUpgradeReminderTimer?.invalidate()
                    self.autoUpgradeReminderTimer = nil
                    if origin == .auto { self.deferAutoUpgrade(by: 86_400) }
                    self.restartServerAfterUpgrade()
                    let a = NSAlert()
                    a.messageText = L10n.tr("alert.dshUpgrade")
                    a.informativeText = L10n.tr("alert.upgraded", current, new)
                    a.addButton(withTitle: L10n.tr("btn.ok"))
                    a.runModal()
                }
            } catch {
                let msg = error.localizedDescription
                let rolledBack = updater.currentVersion
                AppLog.shared.log("upgrade apply failed: \(msg)")
                DispatchQueue.main.async {
                    self.upgradeInFlight = false
                    self.autoUpgradeRunning = false
                    self.autoUpgradeReminderTimer?.invalidate()
                    self.autoUpgradeReminderTimer = nil
                    if origin == .auto { self.deferAutoUpgrade(by: 7200) }
                    let a = NSAlert()
                    a.messageText = L10n.tr("alert.upgradeFailed")
                    if let rolledBack {
                        a.informativeText = L10n.tr("alert.rolledBack", rolledBack, msg)
                    } else {
                        a.informativeText = msg
                    }
                    a.addButton(withTitle: L10n.tr("btn.ok"))
                    a.runModal()
                    // A failed install / rollback may have left a stale tree on
                    // disk — restart so the server reloads whatever is there.
                    self.restartServerAfterUpgrade()
                }
            }
        }
    }

    /// Opens dsh web's Settings view, same as clicking its "Settings" entry.
    /// Located via the stable `data-slot="sidebar.settings"` slot attribute
    /// (works whether the sidebar is expanded or collapsed to an icon rail),
    /// with a localized-label match as fallback.
    private static let openDSHSettingsJS = """
    (function () {
      // 1) stable slot: the sidebar settings entry
      var slot = document.querySelector('[data-slot="sidebar.settings"]');
      if (slot) {
        var b = slot.querySelector('button');
        if (b) { b.click(); return true; }
      }
      // 2) fallback: match by localized label
      var btns = document.querySelectorAll('button');
      for (var i = 0; i < btns.length; i++) {
        var t = (btns[i].textContent || '').trim();
        var a = (btns[i].getAttribute('aria-label') || '').toLowerCase();
        if (t === 'Settings' || t === '设置' || a.indexOf('settings') !== -1) {
          btns[i].click();
          return true;
        }
      }
      return false;
    })()
    """

    @objc private func openDSHSettings(_ sender: Any?) {
        guard let webView = webView else { return }
        webView.evaluateJavaScript(Self.openDSHSettingsJS) { result, error in
            if let ok = result as? Bool, ok {
                AppLog.shared.log("dsh settings opened")
            } else {
                AppLog.shared.log("dsh settings open failed: \(String(describing: error))")
            }
        }
    }

    /// Panel → web session link: switch dsh web to the given session. Driven by
    /// the sessionOpenerScript bridge injected into the web view.
    ///
    /// MUST go through callAsyncJavaScript: the bridge resolves a Promise, and
    /// evaluateJavaScript cannot serialize one — it failed with "the type of the
    /// JavaScript return value is not supported", which made every fallback below
    /// unreachable (the user saw "clicking a project does nothing").
    ///
    /// A session created through the host RPC is not in the page's sidebar until
    /// the client re-fetches its lists, so an attempt can miss the row. The policy
    /// is deliberately bounded and NON-DISRUPTIVE:
    ///   nudge the client -> try (the bridge retries internally) -> retry up to
    ///   `retry` more times -> give up with a status-line message.
    /// It used to reload the whole page as a last resort, which turned a plain
    /// click into a page reload — and, because the reload replayed the request
    /// through webView(_:didFinish:), into an endless reload loop (~10 s apart)
    /// whenever the sidebar really had no row for that session id.
    /// - Parameter report: where a FAILURE should be shown. The caller knows which
    ///   panel the user is looking at; without it the message went to the PROJECTS
    ///   panel's status line, so an 「打开会话」 click in the task list looked like
    ///   nothing had happened (2026-09-27).
    private func openDSHSession(_ sessionId: String, retry: Int = 1, workspaceName: String? = nil,
                                report: ((String) -> Void)? = nil) {
        guard let webView = webView else { return }
        guard !sessionId.isEmpty else { return }
        // One open per session at a time: overlapping chains (a fresh click racing
        // a retry of the previous one) only produce confusing logs. The guard must not
        // be permanent, though: a bridge call whose promise never settles would swallow
        // every later click on the same session, silently — so it expires.
        if openInFlight == sessionId { return }
        openInFlight = sessionId
        let inFlight = sessionId
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self = self, self.openInFlight == inFlight else { return }
            self.openInFlight = nil
            AppLog.shared.log("openDSHSession " + inFlight + ": the bridge call never answered; the click is no longer blocked")
        }
        // ALWAYS pass workspaceName, even when there is none: callAsyncJavaScript turns
        // the arguments into local variables of the body, so a body that mentions an
        // argument nobody passed throws a ReferenceError — and THAT is what made
        // 「打开会话」 do nothing at all from the TASKS panel (it has no workspace name to
        // offer) while the same bridge worked from the projects panel (which always has
        // one). The app log said it plainly: "bridge error: 发生了JavaScript异常". An empty
        // string means 「no workspace hint」 to the page script (it checks `if (workspaceName)`).
        var args: [String: Any] = ["sessionId": sessionId]
        args["workspaceName"] = (workspaceName?.isEmpty == false) ? workspaceName! : ""
        // …and the body stays defensive about it as well, so a future caller that forgets
        // the argument gets a lookup without the workspace hint instead of an exception.
        let body = "return await window.__dshOpenSession(sessionId, typeof workspaceName === 'undefined' ? '' : workspaceName);"
        webView.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { [weak self] result in
            guard let self = self else { return }
            guard self.openInFlight == sessionId else { return }
            self.openInFlight = nil
            switch result {
            case .failure(let error):
                // A JS exception is a deterministic failure: retrying it changes nothing,
                // and logging it silently is how this looked like a dead button.
                AppLog.shared.log("openDSHSession \(sessionId) bridge error: \(error.localizedDescription)")
                self.reportOpenFailure(sessionId: sessionId, reason: "bridge-error",
                                       workspaceName: workspaceName, report: report)
            case .success(let value):
                guard let dict = value as? [String: Any] else {
                    AppLog.shared.log("openDSHSession \(sessionId): unexpected bridge result")
                    return
                }
                if (dict["ok"] as? Bool) == true {
                    AppLog.shared.log("openDSHSession \(sessionId): ok via \(dict["via"] as? String ?? "?")")
                    return
                }
                let reason = dict["reason"] as? String ?? "?"
                AppLog.shared.log("openDSHSession \(sessionId): \(reason) \(Self.sidebarProbe(dict))")
                if retry > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                        self?.openDSHSession(sessionId, retry: retry - 1, workspaceName: workspaceName,
                                             report: report)
                    }
                    return
                }
                self.reportOpenFailure(sessionId: sessionId, reason: reason,
                                       workspaceName: workspaceName, report: report)
            }
        }
    }

    /// What the page's sidebar looked like when the lookup failed — the one piece
    /// of evidence a "click does not switch" report needs (B10 diagnostics).
    private static func sidebarProbe(_ dict: [String: Any]) -> String {
        let groups = dict["groups"] as? Int ?? -1
        let rows = dict["sessionRows"] as? Int ?? -1
        let workspace = (dict["workspaceFound"] as? Bool) == true ? "yes" : "no"
        return "(sidebar: groups=\(groups) sessionRows=\(rows) workspaceRow=\(workspace))"
    }

    /// Give up (no page reload): say what happened where the user is looking.
    private func reportOpenFailure(sessionId: String, reason: String, workspaceName: String?,
                                   report: ((String) -> Void)? = nil) {
        let short = String(sessionId.prefix(18))
        AppLog.shared.log("openDSHSession \(sessionId): giving up (\(reason)); the session is not in dsh web's sidebar")
        let message: String
        switch reason {
        case "no-session":
            message = L10n.tr("projects.openFailedNoSession", short)
        case "bridge-error":
            message = L10n.tr("projects.openFailedBridge", short)
        default:
            message = L10n.tr("projects.openFailed", short)
        }
        // The panel that ASKED hears it (where the user is looking); the projects panel
        // keeps its own message when nobody claimed the report.
        if let report = report {
            report(message)
        } else {
            projectsPanel?.setStatus(message, isError: true)
        }
    }

    // MARK: - Projects panel actions (a workspace = a directory under the root)

    /// Re-root the whole shell to `path`: the ONE place that writes
    /// ProjectDirectory and re-points every project-dir consumer. Shared by the
    /// Projects panel's quick entries and by the dshSession follow below, so the
    /// two can never fight over what "the current workspace" means.
    ///
    /// A path that is no longer a directory is refused (the old dshSession code
    /// re-rooted anyway, pointing every panel at a directory that had vanished).
    @discardableResult
    private func adoptProjectDirectory(_ path: String) -> Bool {
        let std = (path as NSString).standardizingPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: std, isDirectory: &isDir), isDir.boolValue else {
            AppLog.shared.log("project directory refused (not an existing directory): " + std)
            return false
        }
        let changed = ProjectDirectory.current != std
        ProjectDirectory.set(std)
        guard changed else { return true }
        previewPanel?.setProjectDirectory(std)
        // Terminal tabs belong to a workspace too: hide the ones from the
        // workspace being left (their shells keep running) and bring this
        // workspace's tabs back.
        terminalPanel?.setWorkspaceDirectory(std)
        wikiPanel?.reloadRoot()
        tasksPanel?.workspaceChanged()
        channelPanel?.workspaceChanged()
        reviewPanel?.workspaceChanged()
        // The Projects panel only re-renders its highlight + badges here.
        projectsPanel?.workspaceChanged()
        requirementsPanel?.workspaceChanged()
        workstreamsPanel?.workspaceChanged()
        AppLog.shared.log("project directory adopted: " + std)
        return true
    }

    /// A Projects-panel quick entry: re-root to the workspace, then show the panel.
    private func openWorkspace(_ path: String, in target: ProjectTargetPanel) {
        guard adoptProjectDirectory(path) else { return }
        switch target {
        case .files: setRightPanel(.preview)
        case .terminal: setRightPanel(.terminal)
        case .wiki: setRightPanel(.wiki)
        case .tasks: setRightPanel(.tasks)
        case .channel: setRightPanel(.channel)
        case .review: setRightPanel(.review)
        }
        AppLog.shared.log("projects: opened the \(target.rawValue) panel for " + path)
    }

    /// "Open in dsh" (the card's title / a click on the card): reuse the
    /// workspace's newest REAL session, or start one when it has none yet (its
    /// only sessions are blank ones, which dsh web's sidebar hides — the start
    /// path reuses exactly such a session rather than making another).
    private func openWorkspaceInDsh(_ path: String) {
        let port = server.port
        let workspaceName = (path as NSString).lastPathComponent
        AppLog.shared.log("projects: open request for " + path)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let existing = DshWorkspaceOps.newestSessionId(port: port, inPath: path)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let sid = existing {
                    _ = self.adoptProjectDirectory(path)
                    AppLog.shared.log("projects: re-opened the newest session of " + path)
                    self.openDSHSession(sid, workspaceName: workspaceName)
                } else {
                    self.createSessionInWorkspace(path)
                }
            }
        }
    }

    /// A workspace was just registered from the Projects panel (created from
    /// scratch, or an existing folder adopted). dsh web itself answers "add
    /// workspace" by starting a session in it — `WorkspacePickFlow.onPick` calls
    /// `startSession(workspaceId)` right after the picker resolves — and that is
    /// also the only way the new workspace becomes the page's current one: a
    /// workspace row on its own is not "current", and a workspace with no session
    /// has nothing to select. So the shell does the same thing here.
    private func dshWebFollowNewWorkspace(_ path: String) {
        AppLog.shared.log("projects: workspace registered — opening it in dsh web: " + path)
        createSessionInWorkspace(path)
    }

    /// "New session": let dsh web's OWN sidebar entry do it — click the "+" on
    /// that workspace's row (window.__dshNewSession). That is dsh's
    /// create-or-reuse gesture: it reuses the workspace's blank session when
    /// there is one, otherwise creates it, and then OPENS it.
    ///
    /// Doing it here instead of POSTing session/create ourselves is what makes
    /// the session usable at all: the sidebar renders a blank session ONLY while
    /// it is the current one, so a session created behind the page's back has no
    /// row to click (the shell's only way to switch the page) — and every click
    /// left one more empty session behind. The shell still re-roots itself to the
    /// workspace first; the page's own switch reaches it through the session
    /// tracker, so ProjectDirectory and the panel stay in agreement.
    ///
    /// Failures land in the panel's status line — never in a modal alert (the
    /// panel may be a narrow column).
    private func createSessionInWorkspace(_ path: String) {
        _ = adoptProjectDirectory(path)
        guard let web = webView, web.url != nil else {
            projectsPanel?.setStatus(L10n.tr("projects.newSessionFailed", "dsh web is not loaded"), isError: true)
            return
        }
        let name = (path as NSString).lastPathComponent
        AppLog.shared.log("projects: asking dsh web for a new session in " + path)
        web.callAsyncJavaScript("return await window.__dshNewSession(workspaceName);",
                                arguments: ["workspaceName": name], in: nil, in: .page) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let value):
                let dict = value as? [String: Any]
                if (dict?["ok"] as? Bool) == true {
                    AppLog.shared.log("projects: dsh web started a session in " + path
                                      + " (via " + (dict?["via"] as? String ?? "?") + ")")
                    return
                }
                let reason = dict?["reason"] as? String ?? "unexpected bridge result"
                AppLog.shared.log("projects: dsh web could not start a session in " + path + ": " + reason
                                  + " " + Self.sidebarProbe(dict ?? [:]))
                self.createSessionOverRPC(path, because: reason)
            case .failure(let error):
                AppLog.shared.log("projects: new-session bridge error: " + error.localizedDescription)
                self.createSessionOverRPC(path, because: "bridge-error")
            }
        }
    }

    /// Fallback for a sidebar whose DOM no longer answers (it is a private detail
    /// of dsh web — docs/process/dsh-version-impact.md B10). Create the session over the
    /// host RPC so the click still leaves a usable session in dsh's registry, and
    /// say why dsh web did not switch: a session created this way is blank, and
    /// it appears the moment the user clicks that workspace's "+" in the sidebar
    /// (which reuses exactly this session instead of making another one).
    private func createSessionOverRPC(_ path: String, because reason: String) {
        let port = server.port
        guard port > 0 else {
            projectsPanel?.setStatus(L10n.tr("projects.newSessionFailed", "dsh web is not running"), isError: true)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let workspaceId = DshWorkspaceOps.register(port: port, path: path)
            let sessionId = DshWorkspaceOps.createSession(port: port, cwd: path, workspaceId: workspaceId)
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let sid = sessionId else {
                    self.projectsPanel?.setStatus(L10n.tr("projects.newSessionFailed", "session/create was rejected"),
                                                  isError: true)
                    return
                }
                AppLog.shared.log("projects: created session \(sid) in " + path
                                  + " (the sidebar bridge said: " + reason + ")")
                self.projectsPanel?.setStatus(L10n.tr("projects.newSessionFallback",
                                                      (path as NSString).lastPathComponent), isError: true)
            }
        }
    }

    /// 拆解：send the breakdown handoff prompt into the conversation the user is
    /// viewing, so the agent proposes through the panel API. Without an active
    /// session (or when the send fails) the prompt is copied instead, and the
    /// panel's status line says which happened.
    private func sendBreakdownPrompt(_ requirementId: String, title: String, preferredSession: String?) {
        let prompt = RequirementsCore.breakdownPrompt(requirementId, title: title)
        let port = server.port
        // Prefer the session that CAPTURED the card; fall back to the one on screen.
        var targets: [String] = []
        if let source = preferredSession?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            targets.append(source)
        }
        if let current = activeSessionId, !current.isEmpty, !targets.contains(current) {
            targets.append(current)
        }
        guard port > 0, !targets.isEmpty else {
            requirementsPanel?.copyBreakdownPrompt(id: requirementId)
            requirementsPanel?.setStatus(L10n.tr("requirements.breakdownNoSession"), isError: false)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var used: String?
            for target in targets {
                if DshSessionOps.sendPrompt(port: port, sessionId: target, text: prompt) {
                    used = target
                    break
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let used = used {
                    AppLog.shared.log("requirements: breakdown prompt for \(requirementId) sent to session \(used)")
                    self.requirementsPanel?.setStatus(L10n.tr("requirements.breakdownSent"), isError: false)
                    // Keep the requirement bound to the session actually used, so
                    // every later action stays in ONE conversation.
                    if used != preferredSession, let workspace = self.activeWorkspacePath() {
                        RequirementsCore.rememberSession(workspace: workspace, id: requirementId, session: used)
                    }
                    // Bring that conversation on screen when it is not the one the
                    // user is already looking at, so the breakdown is visible.
                    if used != self.activeSessionId {
                        self.openDSHSession(used)
                    }
                } else {
                    AppLog.shared.log("requirements: breakdown send failed (\(DshWebRPC.lastFailure ?? "?"))")
                    self.requirementsPanel?.copyBreakdownPrompt(id: requirementId)
                    self.requirementsPanel?.setStatus(L10n.tr("requirements.breakdownSendFailed"), isError: true)
                }
            }
        }
    }

    /// 人在面板确认 / 驳回拆解后，把结果写回该需求的会话——同一会话闭环，agent
    /// 由此知道该继续按事项推进（通知只是「收到即可」，不自动开工）。
    private func notifyBreakdownResolved(_ requirementId: String, confirmed: Bool, created: [String], reason: String?) {
        guard let workspace = activeWorkspacePath(), !workspace.isEmpty else { return }
        let requirement = RequirementsCore.load(workspace: workspace).requirements
            .first { $0.requirement.id == requirementId }?.requirement
        let title = requirement?.title ?? ""
        // 拆解确认后「改指事项面板」：回写文案里带上 focus 提示
        // （requirements.notify.confirmedFocus），右栏也真的聚焦过去，用户顺着
        // 新生成的 WS 继续处理。即使此刻写不回会话（无端口 / 无会话）也要聚焦。
        if confirmed && !created.isEmpty { setRightPanel(.workstreams) }
        let port = server.port
        guard port > 0,
              let sessionId = (requirement?.session?.isEmpty == false ? requirement?.session : activeSessionId),
              !sessionId.isEmpty else {
            AppLog.shared.log("requirements: no session to write the \(requirementId) result back to")
            return
        }
        let text: String
        if confirmed {
            // 第 5 个参数是 focus 提示（可带）：单独成行，指出事项面板入口。
            text = L10n.tr("requirements.notify.confirmed", requirementId, title, requirementId,
                           created.joined(separator: "、"),
                           "\n" + L10n.tr("requirements.notify.confirmedFocus"))
        } else {
            // 驳回：带上原因（若有）请 agent 改了再提案；reason 为空时省略原因行。
            text = RequirementsCore.rejectPrompt(requirementId, title: title, reason: reason)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sent = DshSessionOps.sendPrompt(port: port, sessionId: sessionId, text: text)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if sent {
                    AppLog.shared.log("requirements: \(requirementId) result written back to session \(sessionId)")
                    if sessionId != self.activeSessionId { self.openDSHSession(sessionId) }
                } else {
                    AppLog.shared.log("requirements: result write-back failed (\(DshWebRPC.lastFailure ?? "?"))")
                }
            }
        }
    }

    /// 面板的「创建并细化」(created) / 卡片「细化」：优先复用该需求已绑定的会话；没有
    /// （或发送失败）才在活动工作区起一条会话、改名「细化 REQ-xxx」、发细化提示词，并把
    /// 卡片绑定到它——之后拆解 / 确认都回到这条对话（同一需求同一会话）。
    private func startRequirementRefinementSession(_ requirementId: String, title: String, created: Bool) {
        guard let workspace = activeWorkspacePath(), !workspace.isEmpty else { return }
        let port = server.port
        guard port > 0 else {
            requirementsPanel?.setStatus(L10n.tr("requirements.refineFailed"), isError: true)
            return
        }
        let current = activeSessionId
        let prompt = RequirementsCore.refinementPrompt(requirementId, title: title)
        // A card already bound to a session (agent capture / an earlier refinement)
        // resumes THAT conversation; a just-created card has none and starts fresh.
        let bound = RequirementsCore.load(workspace: workspace).requirements
            .first { $0.requirement.id == requirementId }?.requirement.session?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var used: String?
            var reused = false
            if let bound = bound, !bound.isEmpty,
               DshSessionOps.sendPrompt(port: port, sessionId: bound, text: prompt) {
                used = bound
                reused = true
            } else {
                // Resolve the workspace id so dsh groups the new session under the
                // active workspace instead of leaving it Ungrouped (same as the
                // Projects panel / wiki do). Only register when the lookup misses.
                let workspaceId = DshWorkspaceStore.workspaceId(forPath: workspace, port: port,
                                                                log: { AppLog.shared.log($0) })
                    ?? DshWorkspaceOps.register(port: port, path: workspace)
                var target = DshWorkspaceOps.createSession(port: port, cwd: workspace, workspaceId: workspaceId)
                if let sid = target {
                    _ = DshSessionOps.rename(port: port, sessionId: sid, title: "细化 " + requirementId + " " + title)
                } else {
                    target = current
                }
                if let target = target, DshSessionOps.sendPrompt(port: port, sessionId: target, text: prompt) {
                    used = target
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let used = used else {
                    AppLog.shared.log("requirements: could not start a refinement session for \(requirementId)")
                    self.requirementsPanel?.setStatus(L10n.tr("requirements.refineFailed"), isError: true)
                    return
                }
                RequirementsCore.rememberSession(workspace: workspace, id: requirementId, session: used)
                AppLog.shared.log("requirements: refinement session \(used) for \(requirementId) (reused: \(reused))")
                let message: String
                if reused {
                    message = L10n.tr("requirements.refineContinued", requirementId)
                } else if created {
                    message = L10n.tr("requirements.refineStarted", requirementId)
                } else {
                    message = L10n.tr("requirements.refineStartedExisting", requirementId)
                }
                self.requirementsPanel?.setStatus(message, isError: false)
                if used != self.activeSessionId { self.openDSHSession(used) }
            }
        }
    }

    /// 需求池子事项 ↗（D6）：切到事项面板并高亮该 WS。setRightPanel 会按需
    /// 加载面板，随后 focus 在面板内解析工作区并滚动 / 高亮；工作区不变，故
    /// 无需 adopt。
    private func focusWorkstream(_ workstreamId: String) {
        setRightPanel(.workstreams)
        workstreamsPanel?.focus(onWorkstream: workstreamId)
    }

    /// 「拆分任务」(design §6 / UX): the workstream analogue of the requirements
    /// pool's「细化」. Send `stage`'s split prompt: reuse the bound session when it
    /// is alive; otherwise create a session and bind it; otherwise fall back to the
    /// current session. The binding is always recorded so the next action stays in
    /// the same conversation.
    private func startWorkstreamSession(_ workstreamId: String, title: String,
                                        stage: WorkstreamStage, boundSession: String?) {
        guard let workspace = activeWorkspacePath(), !workspace.isEmpty else { return }
        let port = server.port
        guard port > 0 else {
            workstreamsPanel?.setStatus(L10n.tr("workstreams.split.failed"), isError: true)
            return
        }
        guard let card = try? WorkstreamsCore.loadCard(workspace: workspace, id: workstreamId) else {
            workstreamsPanel?.setStatus(L10n.tr("workstreams.split.failed"), isError: true)
            return
        }
        let current = activeSessionId
        let prompt = WorkstreamHandoff.splitPrompt(card: card, stage: stage, workspace: workspace)
        let bound = boundSession?.trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // 1) 绑定的主场会话活着 → 复用它；2) 没有绑定（或绑定坏了）时优先**当前
            // 会话**（同一工作区）——用户在一个聊天里从需求一路聊到事项时，拆分提示词
            // 应该续在这条对话里，而不是另起一条；3) 两者都不可用才新建会话。
            var boundAlive = false
            if let bound = bound, !bound.isEmpty,
               DshSessionOps.sendPrompt(port: port, sessionId: bound, text: prompt) {
                boundAlive = true
            }
            var fallback: String?
            if !boundAlive, let current = current, !current.isEmpty,
               Self.sessionMatchesWorkspace(current, workspace: workspace, port: port),
               DshSessionOps.sendPrompt(port: port, sessionId: current, text: prompt) {
                fallback = current
            }
            var created: String?
            if !boundAlive, fallback == nil {
                let workspaceId = DshWorkspaceStore.workspaceId(forPath: workspace, port: port,
                                                                log: { AppLog.shared.log($0) })
                    ?? DshWorkspaceOps.register(port: port, path: workspace)
                if let sid = DshWorkspaceOps.createSession(port: port, cwd: workspace, workspaceId: workspaceId) {
                    _ = DshSessionOps.rename(port: port, sessionId: sid,
                                             title: "事项 " + workstreamId + " " + title)
                    if DshSessionOps.sendPrompt(port: port, sessionId: sid, text: prompt) {
                        created = sid
                    }
                }
            }
            let target = WorkstreamsCore.sessionTarget(bound: bound, boundAlive: boundAlive,
                                                       created: created, current: fallback)
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let used = target?.session else {
                    AppLog.shared.log("workstreams: could not start a session for \(workstreamId)")
                    self.workstreamsPanel?.setStatus(L10n.tr("workstreams.split.failed"), isError: true)
                    return
                }
                WSStore.rememberWorkstreamSession(workspace, id: workstreamId, session: used)
                AppLog.shared.log("workstreams: split session \(used) for \(workstreamId)")
                let message: String
                switch target {
                case .reuse?: message = L10n.tr("workstreams.split.continued", workstreamId)
                case .fallback?: message = L10n.tr("workstreams.split.fallback", workstreamId)
                default: message = L10n.tr("workstreams.split.started", workstreamId)
                }
                self.workstreamsPanel?.setStatus(message, isError: false)
                if used != self.activeSessionId { self.openDSHSession(used) }
            }
        }
    }

    /// 当前会话是否属于这个工作区（解析不出 cwd 时按 best-effort 允许）。防止在 A
    /// 项目里点拆分，提示词却发进 B 项目的那条对话。
    private static func sessionMatchesWorkspace(_ sessionId: String, workspace: String, port: Int) -> Bool {
        guard let cwd = DSHSessionRPC.fetchSessionCwd(port: port, sessionId: sessionId) else { return true }
        let a = (cwd as NSString).resolvingSymlinksInPath
        let b = (workspace as NSString).resolvingSymlinksInPath
        return a == b
    }

    /// 对话内阶段推进（队列第 24 项 / design §5 + §6）：人在面板确认某阶段后，若该
    /// 事项有绑定的主场会话（`local.json` 的 `workstreamSessions`），就把**下一阶段**
    /// 的交接提示词发过去，让对话自然续到下一阶段；**无绑定会话则不发**（不凭空起
    /// 会话——只有「拆分任务」才允许新建）。形状与需求池的
    /// `notifyBreakdownResolved` 一致：面板只报事实，主程序负责会话选择与发送。
    private func continueWorkstreamInSession(card: WorkstreamCard, stage: WorkstreamStage) {
        guard let workspace = activeWorkspacePath(), !workspace.isEmpty else { return }
        let bound = WSStore.workstreamSessions(workspace)[card.id]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sessionId = bound, !sessionId.isEmpty else {
            AppLog.shared.log("workstreams: \(card.id) advanced to \(stage.rawValue) with no bound session; next-stage handoff skipped")
            return
        }
        let port = server.port
        guard port > 0 else { return }
        let prompt = WorkstreamHandoff.prompt(card: card, stage: stage, workspace: workspace)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let sent = DshSessionOps.sendPrompt(port: port, sessionId: sessionId, text: prompt)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if sent {
                    AppLog.shared.log("workstreams: next-stage handoff for \(card.id) -> \(stage.rawValue) written to session \(sessionId)")
                    if sessionId != self.activeSessionId { self.openDSHSession(sessionId) }
                } else {
                    AppLog.shared.log("workstreams: next-stage handoff for \(card.id) failed to send (\(DshWebRPC.lastFailure ?? "?"))")
                }
            }
        }
    }

    /// Files panel → composer: append one workspace-relative `@` reference to
    /// the draft dsh web is showing (the panel decided WHICH reference; the
    /// shell owns the page). The draft is only ever appended to — the user's
    /// text, images and chips stay untouched.
    private func insertComposerReference(_ reference: ComposerReference) {
        guard let web = webView, web.url != nil else {
            presentComposerNotice(L10n.tr("files.addToConversationNoSession"))
            return
        }
        let js = "window.__dshInsertFileReference"
            + " ? window.__dshInsertFileReference(\(Self.jsLiteral(reference.text)),"
            + " \(Self.jsLiteral(reference.label)), \(Self.jsLiteral(reference.appearance)))"
            + " : { ok: false, reason: 'bridge-unavailable' }"
        // The composer is a web input: focusing the page is what lets the user
        // keep typing right after the reference lands.
        window?.makeFirstResponder(web)
        web.evaluateJavaScript(js) { [weak self] result, error in
            let dict = result as? [String: Any]
            if dict == nil, let error = error {
                AppLog.shared.log("composer reference failed: \(error.localizedDescription)")
                self?.presentComposerNotice(L10n.tr("files.addToConversationFailed", error.localizedDescription))
                return
            }
            guard (dict?["ok"] as? Bool) == true else {
                let reason = (dict?["reason"] as? String) ?? "unknown"
                // dlog: the outcome also goes to stdout, so a shell started from
                // a terminal (dev / QA) reports it even when the log file is not
                // writable — this bridge fails silently otherwise.
                self?.dlog("composer reference refused: \(reason)")
                // The one failure worth explaining: there is nothing to write into.
                if reason == "no-editor" || reason == "no-composer" {
                    self?.presentComposerNotice(L10n.tr("files.addToConversationNoSession"))
                } else {
                    self?.presentComposerNotice(L10n.tr("files.addToConversationFailed", reason))
                }
                return
            }
            self?.dlog("composer reference inserted"
                + " (\(dict?["mode"] as? String ?? "?")): \(reference.text)")
        }
    }

    /// A JSON string literal, for embedding a value in an evaluated script.
    private static func jsLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8), array.count >= 2 else {
            return "\"\""
        }
        return String(array.dropFirst().dropLast())
    }

    /// Non-blocking notice over the main window (log only when there is none,
    /// e.g. a headless run — never `runModal()`).
    private func presentComposerNotice(_ message: String) {
        AppLog.shared.log("composer notice: \(message)")
        guard let window = window else { return }
        let alert = NSAlert()
        alert.messageText = L10n.tr("files.addToConversation")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.tr("btn.ok"))
        alert.beginSheetModal(for: window, completionHandler: nil)
    }

    /// Once-per-launch guard for the composer QA probe.
    private var composerProbeStarted = false

    /// QA hook: exercise Files-panel → composer without a click.
    ///
    /// `DSH_COMPOSER_TEST_PATH` is the entry to reference (absolute, or relative
    /// to the project directory) and `DSH_COMPOSER_TEST_SESSION` the session to
    /// open first — a freshly loaded page shows the hero screen, whose composer
    /// has no editor to write into. Both go through the SAME formatting and
    /// injection the context menu uses; the outcome lands in the app log.
    private func runComposerTestProbeIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard !composerProbeStarted,
              let raw = env["DSH_COMPOSER_TEST_PATH"], !raw.isEmpty else { return }
        composerProbeStarted = true
        if let session = env["DSH_COMPOSER_TEST_SESSION"], !session.isEmpty {
            openDSHSession(session)
        }
        // The session open + session tracker round trip needs a moment before
        // the project directory (the mention's root) is the session's.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self = self else { return }
            let root = self.activeWorkspacePath() ?? FileManager.default.currentDirectoryPath
            let path = raw.hasPrefix("/") ? raw : (root as NSString).appendingPathComponent(raw)
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            guard let reference = ComposerReferenceFormatter.mention(path: path, root: root,
                                                                     isDirectory: isDirectory.boolValue) else {
                self.dlog("composer probe: no reference for \(path)"
                    + " (exists: \(exists), root: \(root))")
                return
            }
            self.dlog("composer probe: inserting \(reference.text) (exists: \(exists), root: \(root))")
            self.insertComposerReference(reference)
        }
    }

    /// Manual "Check & Upgrade": three-stage. (1) Check the next STEPWISE target
    /// and prompt with its version; (2) download it in the background on
    /// confirm (live dsh untouched); (3) after the download, ask again before
    /// the in-place install + restart.
    @objc func upgradeDSH() {
        if upgradeInFlight || autoUpgradeRunning {
            let busy = NSAlert()
            busy.messageText = L10n.tr("alert.dshUpgrade")
            busy.informativeText = L10n.tr("alert.upgradeInProgress")
            busy.addButton(withTitle: L10n.tr("btn.ok"))
            busy.runModal()
            return
        }
        guard let updater = currentUpdater() else {
            let alert = NSAlert()
            alert.messageText = L10n.tr("alert.cannotUpgrade")
            alert.informativeText = L10n.tr("alert.noRuntime")
            alert.addButton(withTitle: L10n.tr("btn.ok"))
            alert.runModal()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            guard let current = updater.currentVersion else {
                DispatchQueue.main.async {
                    self.hideStatus()
                    let a = NSAlert()
                    a.messageText = L10n.tr("alert.upgradeFailed")
                    a.informativeText = L10n.tr("alert.noVersionInfo", RegistryConfig.current)
                    a.addButton(withTitle: L10n.tr("btn.ok"))
                    a.runModal()
                }
                return
            }
            guard let target = self.stepTarget(for: updater) else {
                AppLog.shared.log("manual upgrade: up to date (\(current))")
                DispatchQueue.main.async {
                    self.hideStatus()
                    let a = NSAlert()
                    a.messageText = L10n.tr("alert.dshUpgrade")
                    a.informativeText = L10n.tr("alert.upToDate", current)
                    a.addButton(withTitle: L10n.tr("btn.ok"))
                    a.runModal()
                }
                return
            }
            AppLog.shared.log("manual upgrade: found \(current) -> \(target)")
            DispatchQueue.main.async {
                self.hideStatus()
                let a = NSAlert()
                a.messageText = L10n.tr("alert.upgradeAvailable", target)
                a.informativeText = L10n.tr("alert.upgradeAvailableInfo", current, target)
                a.addButton(withTitle: L10n.tr("btn.download"))
                a.addButton(withTitle: L10n.tr("btn.cancel"))
                if a.runModal() == .alertFirstButtonReturn {
                    self.startDownloadThenPromptApply(updater: updater, current: current, target: target, origin: .manual)
                }
            }
        }
    }

    /// Shared auto-upgrade toggle used by the Settings menu and the Settings
    /// window; keeps the menu checkbox in sync.
    func setAutoUpgradeEnabled(_ enabled: Bool) {
        ShellConfig.shared.set(enabled, forKey: "autoUpgradeDsh")
        autoUpgradeMenuItem?.state = enabled ? .on : .off
        AppLog.shared.log("auto-upgrade \(enabled ? "enabled" : "disabled")")
    }

    @objc private func toggleAutoUpgrade(_ sender: NSMenuItem) {
        setAutoUpgradeEnabled(sender.state == .off)
    }

    @objc private func setRegistry() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("alert.setRegistryTitle")
        alert.informativeText = L10n.tr("alert.setRegistryInfo", RegistryConfig.current)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        field.stringValue = RegistryConfig.current
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.tr("btn.save"))
        alert.addButton(withTitle: L10n.tr("btn.cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            let url = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if url.isEmpty { RegistryConfig.reset() } else { RegistryConfig.set(url) }
            AppLog.shared.log("registry set to \(RegistryConfig.current)")
        }
    }

    @objc private func resetRegistry() {
        RegistryConfig.reset()
        AppLog.shared.log("registry reset to \(RegistryConfig.current)")
    }

    // MARK: WKNavigationDelegate

    private func isLocal(_ url: URL) -> Bool {
        guard let host = url.host else { return true } // about:, blob:, data:, file:
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if isLocal(url) {
            decisionHandler(.allow)
        } else {
            // External links open in the default browser, never inside the shell.
            AppLog.shared.log("opening externally: \(url.absoluteString)")
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        // dsh answers an unauthenticated page load with 401 + a plain-text body
        // ("dsh web authentication required…"). WebKit would happily render that
        // text, which is how a stale browser cookie turned a reload into "the
        // page won't open" (docs/feedback/ux-feedback.md #6). Re-authenticate through the
        // launch token instead — the same exchange the first load performs.
        if navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse,
           http.statusCode == 401,
           let url = navigationResponse.response.url, isLocal(url) {
            AppLog.shared.log("page load answered 401 from \(url.absoluteString): browser cookie no longer accepted — re-authenticating")
            decisionHandler(.cancel)
            retryWithFreshAuth(reason: "401")
            return
        }
        if navigationResponse.canShowMIMEType {
            decisionHandler(.allow)
        } else {
            decisionHandler(.download)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        AppLog.shared.log("page did finish loading: \(webView.url?.absoluteString ?? "?")")
        // The page loading proves the bundled dsh actually boots — only now is its
        // tree safe to keep for a later rollback.
        captureRuntimeTree()
        loadRecoveryAttempted = false      // a good page re-arms the one-shot recovery
        // Warm the Review panel's session listing now that a workspace resolves,
        // so opening the panel renders immediately instead of waiting on the core
        // CLI (the first-open "empty panel" the user sees). Session titles are read
        // when the panel is opened, not here — nothing else to do at page load.
        reviewPanel?.prewarm()
        // QA hook (DSH_COMPOSER_TEST_PATH): drive the panel → composer path
        // once the page is up, so the feature can be verified without a click.
        runComposerTestProbeIfNeeded()
        // Report the page's actual browser language (follows AppleLanguages).
        webView.evaluateJavaScript("navigator.language") { result, _ in
            if let lang = result as? String {
                AppLog.shared.log("webview navigator.language=\(lang)")
            }
        }
        // Debug probe (DSH_PREVIEW_DEBUG=1): fires a host.openPath request the
        // way the page would and reports whether the interceptor captured it,
        // swallowed it (fake success), and left the UI untouched.
        if ProcessInfo.processInfo.environment["DSH_PREVIEW_DEBUG"] == "1" {
            webView.evaluateJavaScript(Self.previewDebugProbeJS) { result, error in
                if let r = result {
                    AppLog.shared.log("preview debug probe: \(r)")
                } else {
                    AppLog.shared.log("preview debug probe failed: \(String(describing: error))")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    webView.evaluateJavaScript("JSON.stringify(window.__dshProbeAsync)") { r2, _ in
                        AppLog.shared.log("preview debug probe async: \(r2 ?? "none")")
                    }
                    webView.evaluateJavaScript("JSON.stringify(window.__dshProbeModernAsync)") { r3, _ in
                        AppLog.shared.log("preview debug probe modern async: \(r3 ?? "none")")
                    }
                }
            }
            // Report dsh web's actual viewport and sidebar state inside the
            // real WKWebView (debugging the "sidebar collapsed" reports).
            webView.evaluateJavaScript("""
            JSON.stringify({
              innerWidth: window.innerWidth,
              innerHeight: window.innerHeight,
              sidebarCollapsed: (document.querySelector('[data-sidebar-collapsed]') || {}).getAttribute
                ? (document.querySelector('[data-sidebar-collapsed]').getAttribute('data-sidebar-collapsed') || false)
                : null
            })
            """) { result, _ in
                AppLog.shared.log("dsh viewport/sidebar: \(result ?? "?")")
            }
            // Injected-bridge health: the four scripts patch the page at document
            // start, so a dsh web change that breaks them fails SILENTLY (no row
            // click, no directory follow, no preview intercept, no composer
            // reference). Report installed flags — plus whether the composer is
            // the expected Lexical editor — so a broken bridge is visible in the
            // log (docs/process/dsh-version-impact.md B9).
            webView.evaluateJavaScript("""
            JSON.stringify({
              tracker: !!window.__dshSessionTracked,
              opener: !!window.__dshSessionOpener,
              preview: !!window.__dshPreviewInstalled,
              composer: !!window.__dshInsertFileReference,
              composerEditor: !!(document.querySelector('[data-composer-input]') || {}).__lexicalEditor,
              rows: document.querySelectorAll('[role="treeitem"]').length
            })
            """) { result, _ in
                AppLog.shared.log("dsh injected bridges: \(result ?? "?")")
            }
        }
        // Session-tracking diagnostics (DSH_SESSION_DEBUG=1): dump the
        // session.* / subagent.list requests the tracker has observed so far.
        if ProcessInfo.processInfo.environment["DSH_SESSION_DEBUG"] == "1" {
            webView.evaluateJavaScript("JSON.stringify(window.__dshSessionSeen || [])") { result, _ in
                AppLog.shared.log("session tracker seen: \(result ?? "[]")")
            }
            webView.evaluateJavaScript("JSON.stringify({ tracked: !!window.__dshSessionTracked, last: window.__dshLastTrackedSession || null })") { result, _ in
                AppLog.shared.log("session tracker state: \(result ?? "?")")
            }
        }
        hideStatus()
    }

    /// Probe evaluated in the page when DSH_PREVIEW_DEBUG=1. It checks the
    /// interceptor installed state and exercises every file-open surface it
    /// must handle:
    ///   * the legacy `host.openPath` fetch shape, and the modern
    ///     (dsh 0.1.2…0.1.4) `session/openWorkspacePath` fetch shape
    ///     (`payload.args.request.path`), each the way the dsh web client
    ///     builds it: the interceptor must capture the path synchronously (the
    ///     hit flag is set before the promise resolves) and return a fake
    ///     success (read back via __dshProbeAsync);
    ///   * the click shapes (dsh >= 0.1.5, where dsh opens its own panel with no
    ///     RPC): a synthesized produced-files chip (path in `title`), a
    ///     synthesized tool-row link (path in the button text, no title), and a
    ///     synthesized delivered-file card overlay (path in the card's `title`
    ///     button) must all be captured and their events swallowed, while the
    ///     card chevron (aria-haspopup="menu") is left to dsh.
    /// An interceptor that only knows one of these fails here instead of
    /// silently in the UI (see docs/process/dsh-version-impact.md B7).
    private static let previewDebugProbeJS = """
    (function () {
      var out = { installed: !!window.__dshPreviewInstalled, hit: window.__dshPreviewHit || null };
      var chips = document.querySelectorAll('[data-produced-files-row] button[title]');
      out.chips = chips.length;
      out.mentions = document.querySelectorAll('button[class*="fileMention"]').length;
      window.__dshProbeAsync = null;
      window.__dshProbeModernAsync = null;
      var testPath = '/tmp/dsh-preview-fetch-test.txt';
      var modernPath = '/tmp/dsh-preview-modern-test.txt';
      var fakeBody = JSON.stringify({
        type: 'client-request',
        rpcId: 'debug-probe-rpc',
        method: 'host.openPath',
        payload: { path: testPath }
      });
      fetch('/api/host.openPath', { method: 'POST', body: fakeBody }).then(function (r) {
        return r.json();
      }).then(function (json) {
        window.__dshProbeAsync = { fakeResponse: json, hitAfter: window.__dshPreviewHit || null };
        return true;
      }).catch(function (e) {
        window.__dshProbeAsync = { error: String(e) };
        return true;
      });
      out.hitSync = window.__dshPreviewHit || null;
      // dsh >= 0.1.2 shape: endpoint session/openWorkspacePath, args.request.path.
      window.__dshPreviewHit = null;
      var modernBody = JSON.stringify({
        type: 'client-request',
        rpcId: 'debug-probe-modern',
        method: 'session/openWorkspacePath',
        payload: { args: { request: { path: modernPath } } }
      });
      fetch('/api/session/openWorkspacePath', { method: 'POST', body: modernBody }).then(function (r) {
        return r.json();
      }).then(function (json) {
        window.__dshProbeModernAsync = { fakeResponse: json, hitAfter: window.__dshPreviewHitModern || null };
        return true;
      }).catch(function (e) {
        window.__dshProbeModernAsync = { error: String(e) };
        return true;
      });
      // Read the modern hit BEFORE restoring the legacy probe's flag (the
      // interceptor sets it synchronously, the promise resolves later).
      out.hitSyncModern = window.__dshPreviewHit || null;
      window.__dshPreviewHitModern = out.hitSyncModern;
      window.__dshPreviewHit = out.hitSync;
      // dsh >= 0.1.5 shape: file links open dsh's own panel in-page, so the
      // interceptor catches the CLICK instead of an RPC. Synthesize a chip in a
      // produced-files row and dispatch a bubbling click: it must be captured
      // (posted to the native handler) and swallowed (default prevented).
      window.__dshPreviewClick = null;
      var clickProbe = document.createElement('button');
      clickProbe.type = 'button';
      clickProbe.title = '/tmp/dsh-preview-click-test.txt';
      var clickRow = document.createElement('div');
      clickRow.setAttribute('data-produced-files-row', '');
      clickRow.appendChild(clickProbe);
      document.body.appendChild(clickRow);
      var clickEvent = new MouseEvent('click', { bubbles: true, cancelable: true });
      clickProbe.dispatchEvent(clickEvent);
      out.clickHit = window.__dshPreviewClick || null;
      out.clickPrevented = clickEvent.defaultPrevented;
      clickRow.parentNode.removeChild(clickRow);
      // Tool-row shape (read / write / edit): <button class="…fileLink…"> with
      // no title, whose text is the display path.
      window.__dshPreviewClick = null;
      var toolProbe = document.createElement('button');
      toolProbe.type = 'button';
      toolProbe.className = '_fileLink_probe_1';
      toolProbe.textContent = 'src/tool-probe.swift';
      document.body.appendChild(toolProbe);
      var toolEvent = new MouseEvent('click', { bubbles: true, cancelable: true });
      toolProbe.dispatchEvent(toolEvent);
      out.toolClickHit = window.__dshPreviewClick || null;
      out.toolClickPrevented = toolEvent.defaultPrevented;
      toolProbe.parentNode.removeChild(toolProbe);
      // Delivered-file card shape (dsh >= 0.1.5 `present` tool): the card's
      // overlay button carries the absolute path in `title` and the card's
      // chevron (aria-haspopup="menu") opens dsh's own menu. A click on the
      // overlay must be captured and swallowed; the chevron must stay with dsh.
      window.__dshPreviewClick = null;
      var cardRow = document.createElement('div');
      cardRow.setAttribute('data-presented-files-row', '');
      var card = document.createElement('div');
      card.setAttribute('data-presented-file', '');
      var cardOverlay = document.createElement('button');
      cardOverlay.type = 'button';
      cardOverlay.title = '/tmp/dsh-preview-card-test.txt';
      card.appendChild(cardOverlay);
      var cardChevron = document.createElement('button');
      cardChevron.type = 'button';
      cardChevron.setAttribute('aria-haspopup', 'menu');
      card.appendChild(cardChevron);
      cardRow.appendChild(card);
      document.body.appendChild(cardRow);
      var cardEvent = new MouseEvent('click', { bubbles: true, cancelable: true });
      cardOverlay.dispatchEvent(cardEvent);
      out.cardClickHit = window.__dshPreviewClick || null;
      out.cardClickPrevented = cardEvent.defaultPrevented;
      window.__dshPreviewClick = null;
      var chevronEvent = new MouseEvent('click', { bubbles: true, cancelable: true });
      cardChevron.dispatchEvent(chevronEvent);
      out.cardChevronHit = window.__dshPreviewClick || null;
      out.cardChevronPrevented = chevronEvent.defaultPrevented;
      cardRow.parentNode.removeChild(cardRow);
      return JSON.stringify(out);
    })()
    """

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        AppLog.shared.log("provisional navigation failed: \(error.localizedDescription) (our dsh web alive=\(server.isRunning) port=\(server.port))")
        // A dead or restarted dsh web cannot be fixed by reloading the same
        // URL: respawn/ re-authenticate ONCE, then surface the error state so
        // the user still gets the retry button (issue #6).
        if !loadRecoveryAttempted {
            loadRecoveryAttempted = true
            showStatus(L10n.tr("status.reconnecting"), spinner: true, retry: false)
            retryWithFreshAuth(reason: "load failure")
            return
        }
        showStatus(L10n.tr("status.pageLoadFailed", error.localizedDescription), spinner: false, retry: true)
    }

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, !isLocal(url) {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L10n.tr("btn.ok"))
        alert.addButton(withTitle: L10n.tr("btn.cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.tr("btn.ok"))
        alert.addButton(withTitle: L10n.tr("btn.cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            completionHandler(field.stringValue)
        } else {
            completionHandler(nil)
        }
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.begin { resp in
            completionHandler(resp == .OK ? panel.url : nil)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        AppLog.shared.log("download finished")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        AppLog.shared.log("download failed: \(error.localizedDescription)")
    }

    // MARK: WKScriptMessageHandler (file preview bridge)

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // 开发版诊断（仅 dev 注入）：把主 WebView 的页面错误 / 长任务写进 app.log。
        if message.name == "dshPerf" {
            if let body = message.body as? [String: Any] {
                AppLog.shared.log("webview: \(body["kind"] ?? "?") \(body["detail"] ?? "")")
            }
            return
        }
        if message.name == "dshPreview" {
            guard let body = message.body as? [String: Any], let path = body["path"] as? String else { return }
            // dsh >= 0.1.5 hands the raw (possibly workspace-relative) path to
            // its own panel; resolve it against the active project directory so
            // the native panel can open the same file (see resolveIncomingPath).
            let root = ProjectDirectory.current ?? previewPanel?.projectRootPath
            let resolved = FilePanelController.resolveIncomingPath(path, projectRoot: root)
            AppLog.shared.log("preview request: \(path) (source=\(body["source"] ?? "rpc")) -> \(resolved)")
            if rightPanel != .preview { setRightPanel(.preview) }
            previewPanel.open(path: resolved)
            return
        }
        // The user switched to a different session in dsh web: resolve its
        // working directory and re-point every project-dir consumer.
        guard message.name == "dshSession" else { return }
        guard let body = message.body as? [String: Any], let sid = body["sessionId"] as? String else { return }
        activeSessionId = sid
        AppLog.shared.log("active session changed: \(sid)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let cwd = DSHSessionRPC.fetchSessionCwd(port: self.server.port, sessionId: sid)
            DispatchQueue.main.async {
                // Update ProjectDirectory FIRST so the tasks panel (and any
                // consumer) reads the NEW workspace path, then re-point it.
                // If fetch failed (cwd nil), still re-trigger — the panel's
                // resolver falls back to scanning registered workspaces.
                if let cwd = cwd {
                    // One shared re-root primitive (see adoptProjectDirectory):
                    // the Projects panel's quick entries use the same one.
                    if self.adoptProjectDirectory(cwd) {
                        AppLog.shared.log("project directory followed session \(sid): \(cwd)")
                    }
                }
                self.tasksPanel?.workspaceChanged()
                self.channelPanel?.workspaceChanged()
                self.reviewPanel?.workspaceChanged()
                // Web → panel session link: follow the session the user is
                // viewing — the panel auto-expands its row (or collapses all
                // when no session matches, e.g. a different workspace).
                self.channelPanel?.setActiveSession(sid)
                self.reviewPanel?.setActiveSession(sid)
            }
        }
    }

    // MARK: Menu

    private func buildMenu() {
        let mainMenu = NSMenu()

        // App menu (shown under the app name) — items carry no app-name text.
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.tr("menu.about"), action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.tr("menu.hide"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // File menu: save the active preview-editor buffer (⌘S).
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: L10n.tr("menu.file"))
        let saveItem = fileMenu.addItem(withTitle: L10n.tr("menu.save"), action: #selector(saveActiveFile(_:)), keyEquivalent: "s")
        saveItem.target = self
        let closeTabItem = fileMenu.addItem(withTitle: L10n.tr("preview.closeTab"), action: #selector(closeActiveFileTab(_:)), keyEquivalent: "w")
        closeTabItem.keyEquivalentModifierMask = [.command]
        closeTabItem.isEnabled = false
        closeTabItem.target = self
        closeTabMenuItem = closeTabItem
        fileItem.submenu = fileMenu

        // Edit menu: routes Cmd+C/V/X/A/Z etc. to the first responder
        // (WKWebView). Without it, copy/paste shortcuts stop working.
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: L10n.tr("menu.edit"))
        editMenu.addItem(withTitle: L10n.tr("edit.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L10n.tr("edit.redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.tr("edit.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.tr("edit.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.tr("edit.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.tr("edit.selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // View menu: preview/terminal panel toggles (checked while visible).
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: L10n.tr("menu.view"))
        // ⌘R reloads the dsh web page — the same thing (and more) as WebKit's
        // context-menu "Reload": it goes through the launch token, so a stale
        // browser cookie is repaired instead of showing dsh's 401 page
        // (docs/feedback/ux-feedback.md #6).
        let reloadItem = viewMenu.addItem(withTitle: L10n.tr("menu.reloadPage"), action: #selector(reloadPage), keyEquivalent: "r")
        reloadItem.keyEquivalentModifierMask = [.command]
        reloadItem.target = self
        viewMenu.addItem(.separator())
        // 「项目」在首位（与活动栏一一对应，设计 §5/D4）；⌥⌘P 由「文件面板」
        // 让出（PR #57 已把文件面板改为 ⌥⌘F）。
        // 其余各项顺序与活动栏保持一一对应：项目 / 文件 / 终端 / 知识库 / 需求池 /
        // 事项 / 任务 / 通道 / 审查 / 浏览器 / 技能（「浏览器」2026-09-24 移到末位「技能」之前）。
        let toggleProjects = viewMenu.addItem(withTitle: L10n.tr("menu.toggleProjects"), action: #selector(projectsEntryTapped(_:)), keyEquivalent: "p")
        toggleProjects.keyEquivalentModifierMask = [.command, .option]
        toggleProjects.target = self
        toggleProjects.state = (rightPanel == .projects) ? .on : .off
        projectsToggleMenuItem = toggleProjects
        let togglePreview = viewMenu.addItem(withTitle: L10n.tr("menu.toggleFiles"), action: #selector(togglePreviewPanel(_:)), keyEquivalent: "f")
        togglePreview.keyEquivalentModifierMask = [.command, .option]
        togglePreview.target = self
        togglePreview.state = (rightPanel == .preview) ? .on : .off
        previewToggleMenuItem = togglePreview
        let toggleTerminal = viewMenu.addItem(withTitle: L10n.tr("menu.toggleTerminal"), action: #selector(terminalEntryTapped(_:)), keyEquivalent: "t")
        toggleTerminal.keyEquivalentModifierMask = [.command, .option]
        toggleTerminal.target = self
        toggleTerminal.state = (rightPanel == .terminal) ? .on : .off
        terminalToggleMenuItem = toggleTerminal
        let toggleWiki = viewMenu.addItem(withTitle: L10n.tr("menu.toggleWiki"), action: #selector(wikiEntryTapped(_:)), keyEquivalent: "w")
        toggleWiki.keyEquivalentModifierMask = [.command, .option]
        toggleWiki.target = self
        toggleWiki.state = (rightPanel == .wiki) ? .on : .off
        wikiToggleMenuItem = toggleWiki
        // 「需求池」在知识库之后、任务之前（与活动栏一一对应），快捷键 ⌥⌘I。
        let toggleRequirements = viewMenu.addItem(withTitle: L10n.tr("menu.toggleRequirements"), action: #selector(requirementsEntryTapped(_:)), keyEquivalent: "i")
        toggleRequirements.keyEquivalentModifierMask = [.command, .option]
        toggleRequirements.target = self
        toggleRequirements.state = (rightPanel == .requirements) ? .on : .off
        requirementsToggleMenuItem = toggleRequirements
        // 「事项」紧邻「需求池」之后（设计 A11 / D14）；⌥⌘K 经查无占用。
        let toggleWorkstreams = viewMenu.addItem(withTitle: L10n.tr("menu.toggleWorkstreams"), action: #selector(workstreamsEntryTapped(_:)), keyEquivalent: "k")
        toggleWorkstreams.keyEquivalentModifierMask = [.command, .option]
        toggleWorkstreams.target = self
        toggleWorkstreams.state = (rightPanel == .workstreams) ? .on : .off
        workstreamsToggleMenuItem = toggleWorkstreams
        let toggleTasks = viewMenu.addItem(withTitle: L10n.tr("menu.toggleTasks"), action: #selector(tasksEntryTapped(_:)), keyEquivalent: "j")
        toggleTasks.keyEquivalentModifierMask = [.command, .option]
        toggleTasks.target = self
        toggleTasks.state = (rightPanel == .tasks) ? .on : .off
        tasksToggleMenuItem = toggleTasks
        let toggleChannel = viewMenu.addItem(withTitle: L10n.tr("menu.toggleChannel"), action: #selector(channelEntryTapped(_:)), keyEquivalent: "h")
        toggleChannel.keyEquivalentModifierMask = [.command, .option]
        toggleChannel.target = self
        toggleChannel.state = (rightPanel == .channel) ? .on : .off
        channelToggleMenuItem = toggleChannel
        let toggleReview = viewMenu.addItem(withTitle: L10n.tr("menu.toggleReview"), action: #selector(reviewEntryTapped(_:)), keyEquivalent: "r")
        toggleReview.keyEquivalentModifierMask = [.command, .option]
        toggleReview.target = self
        toggleReview.state = (rightPanel == .review) ? .on : .off
        reviewToggleMenuItem = toggleReview

        let toggleBrowser = viewMenu.addItem(withTitle: L10n.tr("menu.toggleBrowser"), action: #selector(browserEntryTapped(_:)), keyEquivalent: "b")
        toggleBrowser.keyEquivalentModifierMask = [.command, .option]
        toggleBrowser.target = self
        toggleBrowser.state = (rightPanel == .browser) ? .on : .off
        browserToggleMenuItem = toggleBrowser
        let toggleSkills = viewMenu.addItem(withTitle: L10n.tr("menu.toggleSkills"), action: #selector(skillsEntryTapped(_:)), keyEquivalent: "s")
        toggleSkills.keyEquivalentModifierMask = [.command, .option]
        toggleSkills.target = self
        toggleSkills.state = (rightPanel == .skills) ? .on : .off
        skillsToggleMenuItem = toggleSkills
        viewItem.submenu = viewMenu

        // Settings menu: dsh settings/upgrade/registry + logs + language.
        let settingsItem = NSMenuItem()
        mainMenu.addItem(settingsItem)
        let settingsMenu = NSMenu(title: L10n.tr("menu.settings"))
        // Settings window (⌘,) — the richer surface; the items below stay as
        // a fast path.
        let settingsWindowItem = settingsMenu.addItem(withTitle: L10n.tr("settings.openMenu"), action: #selector(openSettingsWindow(_:)), keyEquivalent: ",")
        settingsWindowItem.target = self
        settingsMenu.addItem(.separator())
        let dshSettings = settingsMenu.addItem(withTitle: L10n.tr("menu.dshSettings"), action: #selector(openDSHSettings(_:)), keyEquivalent: "")
        dshSettings.target = self
        settingsMenu.addItem(.separator())
        let upgrade = settingsMenu.addItem(withTitle: L10n.tr("menu.checkUpgrade"), action: #selector(upgradeDSH), keyEquivalent: "u")
        upgrade.target = self
        checkUpgradeMenuItem = upgrade
        refreshCheckUpgradeEnabled()
        let auto = settingsMenu.addItem(withTitle: L10n.tr("menu.autoUpgrade"), action: #selector(toggleAutoUpgrade(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = autoUpgradeEnabled() ? .on : .off
        autoUpgradeMenuItem = auto
        settingsMenu.addItem(.separator())
        let setReg = settingsMenu.addItem(withTitle: L10n.tr("menu.setRegistry"), action: #selector(setRegistry), keyEquivalent: "")
        setReg.target = self
        let resetReg = settingsMenu.addItem(withTitle: L10n.tr("menu.resetRegistry"), action: #selector(resetRegistry), keyEquivalent: "")
        resetReg.target = self
        settingsMenu.addItem(.separator())
        // Wiki (Repo Wiki) settings — toggles persist in UserDefaults.
        let wikiAuto = settingsMenu.addItem(withTitle: L10n.tr("wiki.settingsAuto"), action: #selector(toggleWikiAutoRegenerate(_:)), keyEquivalent: "")
        wikiAuto.target = self
        wikiAuto.state = wikiAutoRegenerateEnabled() ? .on : .off
        // Terminal behaviour: copy a finished selection (drag / double click)
        // straight to the pasteboard so ⌘V works without ⌘C (issue #4).
        let termAutoCopy = settingsMenu.addItem(withTitle: L10n.tr("settings.terminalAutoCopy"), action: #selector(toggleTerminalAutoCopy(_:)), keyEquivalent: "")
        termAutoCopy.target = self
        termAutoCopy.state = TerminalView.autoCopyEnabled ? .on : .off
        let wikiRegister = settingsMenu.addItem(withTitle: L10n.tr("wiki.settingsRegister"), action: #selector(toggleWikiRegisterAgentsMD(_:)), keyEquivalent: "")
        wikiRegister.target = self
        wikiRegister.state = wikiRegisterAgentsMdEnabled() ? .on : .off
        let rootItem = NSMenuItem(title: L10n.tr("wiki.settingsRoot"), action: nil, keyEquivalent: "")
        settingsMenu.addItem(rootItem)
        let rootMenu = NSMenu(title: L10n.tr("wiki.settingsRoot"))
        let inRepo = rootMenu.addItem(withTitle: L10n.tr("wiki.settingsRootInRepo"), action: #selector(setWikiRootMode(_:)), keyEquivalent: "")
        inRepo.target = self
        inRepo.tag = 0
        inRepo.state = WikiPaths.rootMode == "in-repo" ? .on : .off
        let dshHome = rootMenu.addItem(withTitle: L10n.tr("wiki.settingsRootHome"), action: #selector(setWikiRootMode(_:)), keyEquivalent: "")
        dshHome.target = self
        dshHome.tag = 1
        dshHome.state = WikiPaths.rootMode == "dsh-home" ? .on : .off
        rootItem.submenu = rootMenu
        settingsMenu.addItem(.separator())
        let snapshots = settingsMenu.addItem(withTitle: L10n.tr("snapshot.menu"), action: #selector(openSessionSnapshots(_:)), keyEquivalent: "")
        snapshots.target = self
        settingsMenu.addItem(.separator())
        let homeModeTitle = usesIsolatedHome ? "menu.restoreHome" : "menu.enableIsolatedHome"
        let homeMode = settingsMenu.addItem(withTitle: L10n.tr(homeModeTitle), action: #selector(toggleHomeIsolation(_:)), keyEquivalent: "")
        homeMode.target = self
        homeMode.isEnabled = !homeWasExplicit
        if homeWasExplicit { homeMode.toolTip = L10n.tr("home.explicit.tooltip") }
        settingsMenu.addItem(.separator())
        let dataFolder = settingsMenu.addItem(withTitle: L10n.tr("menu.openDataFolder"), action: #selector(openDataFolder), keyEquivalent: "d")
        dataFolder.target = self
        let logs = settingsMenu.addItem(withTitle: L10n.tr("menu.openLogs"), action: #selector(openLogs), keyEquivalent: "l")
        logs.target = self
        settingsMenu.addItem(.separator())
        let langItem = NSMenuItem(title: L10n.tr("menu.language"), action: nil, keyEquivalent: "")
        settingsMenu.addItem(langItem)
        let langMenu = NSMenu(title: L10n.tr("menu.language"))
        let followSystem = langMenu.addItem(withTitle: L10n.tr("menu.followSystem"), action: #selector(setLanguage(_:)), keyEquivalent: "")
        followSystem.target = self
        followSystem.tag = 0
        followSystem.state = L10n.hasExplicitChoice ? .off : .on
        let zh = langMenu.addItem(withTitle: "中文", action: #selector(setLanguage(_:)), keyEquivalent: "")
        zh.target = self
        zh.tag = 1
        zh.state = (L10n.hasExplicitChoice && L10n.isZh) ? .on : .off
        let en = langMenu.addItem(withTitle: "English", action: #selector(setLanguage(_:)), keyEquivalent: "")
        en.target = self
        en.tag = 2
        en.state = (L10n.hasExplicitChoice && !L10n.isZh) ? .on : .off
        langItem.submenu = langMenu
        settingsMenu.addItem(.separator())
        // Appearance submenu (System / Light / Dark) — kept in sync with the
        // Settings window radio group.
        let appearanceItem = NSMenuItem(title: L10n.tr("menu.appearance"), action: nil, keyEquivalent: "")
        settingsMenu.addItem(appearanceItem)
        let appearanceMenu = NSMenu(title: L10n.tr("menu.appearance"))
        let systemItem = appearanceMenu.addItem(withTitle: L10n.tr("settings.appearanceSystem"), action: #selector(appearanceMenuItemTapped(_:)), keyEquivalent: "")
        systemItem.target = self
        systemItem.tag = 0
        let lightItem = appearanceMenu.addItem(withTitle: L10n.tr("settings.appearanceLight"), action: #selector(appearanceMenuItemTapped(_:)), keyEquivalent: "")
        lightItem.target = self
        lightItem.tag = 1
        let darkItem = appearanceMenu.addItem(withTitle: L10n.tr("settings.appearanceDark"), action: #selector(appearanceMenuItemTapped(_:)), keyEquivalent: "")
        darkItem.target = self
        darkItem.tag = 2
        appearanceMenuItems = [systemItem, lightItem, darkItem]
        refreshAppearanceMenuState()
        appearanceItem.submenu = appearanceMenu
        settingsItem.submenu = settingsMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func appearanceMenuItemTapped(_ sender: NSMenuItem) {
        switch sender.tag {
        case 1: AppTheme.set("light")
        case 2: AppTheme.set("dark")
        default: AppTheme.set("system")
        }
        themeDidChange()
    }

    /// Keep every theme UI in sync after AppTheme changes — the View menu
    /// checkmark and (if open) the Settings window radio group.
    func themeDidChange() {
        refreshAppearanceMenuState()
        settingsWindowController?.syncThemeRadios()
    }

    private func refreshAppearanceMenuState() {
        let mode = AppTheme.current
        for item in appearanceMenuItems {
            item.state = ((item.tag == 0 && mode == "system")
                || (item.tag == 1 && mode == "light")
                || (item.tag == 2 && mode == "dark")) ? .on : .off
        }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: applyLanguage(nil)              // follow system
        case 1: applyLanguage("zh")
        default: applyLanguage("en")
        }
    }

    /// Apply a shell language and refresh everything that displays it — the
    /// menu and the dsh web page (the rebuilt WebView injects a
    /// navigator.language override, so the page language follows immediately).
    /// Shared by the Language menu and the Settings window.
    func applyLanguage(_ lang: String?) {
        L10n.set(lang)
        UserDefaults.standard.set([L10n.isZh ? "zh-CN" : "en-US"], forKey: "AppleLanguages")
        AppLog.shared.log("language set: lang=\(L10n.lang) followSystem=\(!L10n.hasExplicitChoice) AppleLanguages=\(UserDefaults.standard.array(forKey: "AppleLanguages") ?? [])")
        buildMenu() // rebuild the whole menu in the new language
        // 活动栏 tooltip 跟随语言（构建时一次性设置，切换后需手动刷新）
        projectsBarButton?.toolTip = L10n.tr("bar.projects")
        previewBarButton?.toolTip = L10n.tr("bar.preview")
        terminalBarButton?.toolTip = L10n.tr("bar.terminal")
        browserBarButton?.toolTip = L10n.tr("bar.browser")
        channelBarButton?.toolTip = L10n.tr("bar.channel")
        reviewBarButton?.toolTip = L10n.tr("bar.review")
        skillsBarButton?.toolTip = L10n.tr("bar.skills")
        wikiBarButton?.toolTip = L10n.tr("bar.wiki")
        tasksBarButton?.toolTip = L10n.tr("bar.tasks")
        requirementsBarButton?.toolTip = L10n.tr("bar.requirements")
        workstreamsBarButton?.toolTip = L10n.tr("bar.workstreams")
        // 各面板头部操作按钮 tooltip 同样跟随语言
        previewPanel?.refreshTooltips()
        terminalPanel?.refreshTooltips()
        wikiPanel?.refreshTooltips()
        tasksPanel?.refreshTooltips()
        browserPanel?.refreshTooltips()
        channelPanel?.refreshTooltips()
        reviewPanel?.refreshTooltips()
        skillsPanel?.refreshTooltips()
        projectsPanel?.refreshTooltips()
        requirementsPanel?.refreshTooltips()
        workstreamsPanel?.refreshTooltips()
        // Reload the dsh web page: the rebuilt WebView injects a navigator.language
        // override, so the page language follows immediately (no restart needed).
        let currentURL = webView.url
        rebuildWebView()
        webView.load(URLRequest(url: currentURL ?? URL(string: "http://127.0.0.1:\(server.port)")!))
        // rebuildWebView replaced the WebView pane, which resets the split
        // divider position — re-apply the panel's state and width so the web
        // view stays ≥ minWebViewWidth (and dsh's sidebar doesn't collapse).
        setRightPanel(rightPanel)
    }

    /// Custom, wider About window (the stock About panel wraps long lines).
    private var aboutWindow: NSWindow?

    /// Settings window (⌘,) — one instance, kept alive like the About window.
    private var settingsWindowController: SettingsWindowController?
    /// In-memory guard so the onboarding sheet can never appear twice in one
    /// session, even if the UserDefaults flag write is delayed.
    private var didShowOnboarding = false

    @objc private func openSettingsWindow(_ sender: Any?) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(appDelegate: self)
        }
        settingsWindowController?.show()
    }

    /// dsh runtime version for the Settings window (facts refreshed so the
    /// value is current after an upgrade).
    func settingsDSHVersion() -> String {
        server.refreshFacts()
        return server.dshVersion
    }

    /// First-run welcome sheet (once, ever). Shown shortly after launch once
    /// the main window is on screen; dismissed with "Get Started" or
    /// "Learn More" (which opens the repo README in the browser).
    private func showOnboardingIfNeeded() {
        guard !didShowOnboarding, !ShellConfig.shared.bool(forKey: "hasCompletedOnboarding") else { return }
        didShowOnboarding = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self, let window = self.window else { return }
            let alert = NSAlert()
            alert.messageText = L10n.tr("onboarding.title")
            alert.informativeText = L10n.tr("onboarding.points")
            alert.addButton(withTitle: L10n.tr("onboarding.getStarted"))
            alert.addButton(withTitle: L10n.tr("onboarding.learnMore"))
            alert.beginSheetModal(for: window) { response in
                ShellConfig.shared.set(true, forKey: "hasCompletedOnboarding")
                if response == .alertSecondButtonReturn,
                   let url = URL(string: "https://github.com/insky2005/oh-my-dsh") {
                    NSWorkspace.shared.open(url)
                }
            }
            AppLog.shared.log("onboarding sheet shown")
        }
    }

    @objc private func showAbout() {
        if let w = aboutWindow {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.8.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "64"

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 330),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("menu.about")
        window.isReleasedWhenClosed = false

        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: "oh-my-dsh")
        name.font = .systemFont(ofSize: 22, weight: .bold)
        name.translatesAutoresizingMaskIntoConstraints = false

        let ver = NSTextField(labelWithString: L10n.tr("about.version", version, build))
        ver.textColor = .secondaryLabelColor
        ver.translatesAutoresizingMaskIntoConstraints = false

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        let info = NSTextField(wrappingLabelWithString:
            L10n.tr("about.credits", server.dshVersion, server.runtimeSource, server.nodeVersion, server.nodePath, RegistryConfig.current))
        info.font = .systemFont(ofSize: 12)
        info.preferredMaxLayoutWidth = 500
        info.translatesAutoresizingMaskIntoConstraints = false

        let ok = NSButton(title: L10n.tr("btn.ok"), target: window, action: #selector(NSWindow.performClose(_:)))
        ok.keyEquivalent = "\r"
        ok.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(icon)
        content.addSubview(name)
        content.addSubview(ver)
        content.addSubview(separator)
        content.addSubview(info)
        content.addSubview(ok)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            icon.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 16),
            name.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            ver.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            ver.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 4),
            separator.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 20),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            info.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 16),
            info.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            info.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            info.bottomAnchor.constraint(lessThanOrEqualTo: ok.topAnchor, constant: -12),
            ok.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            ok.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            ok.widthAnchor.constraint(equalToConstant: 88),
        ])

        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        aboutWindow = window
        AppLog.shared.log("about window shown (size \(window.frame.size.width)x\(window.frame.size.height))")
    }

    /// Save the active preview-editor tab (File ▸ Save / ⌘S).
    @objc private func saveActiveFile(_ sender: Any?) {
        previewPanel.saveActiveTab()
    }

    /// Close the active preview tab (File ▸ 关闭页签 / ⌘W). When no tab is open
    /// the item is disabled so ⌘W falls through to closing the window.
    @objc private func closeActiveFileTab(_ sender: Any?) {
        previewPanel.closeActiveTab()
    }

    private func updateCloseTabMenuState() {
        closeTabMenuItem?.isEnabled = previewPanel?.hasOpenTabs ?? false
    }

    @objc private func togglePreviewPanel(_ sender: Any?) {
        setRightPanel(rightPanel == .preview ? .none : .preview)
    }

    /// Toggle the integrated terminal panel (activity bar entry / ⌥⌘T).
    @objc private func terminalEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .terminal ? .none : .terminal)
    }

    /// Toggle the Repo Wiki panel (activity bar entry / ⌥⌘W).
    @objc private func wikiEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .wiki ? .none : .wiki)
    }

    /// Toggle the IssueRunner task panel (activity bar entry / ⌥⌘J).
    @objc private func tasksEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .tasks ? .none : .tasks)
    }

    /// Toggle the Browser panel (activity bar entry / ⌥⌘B).
    @objc private func browserEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .browser ? .none : .browser)
    }
    @objc private func channelEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .channel ? .none : .channel)
    }
    /// Toggle the Projects panel (activity bar's first entry / ⌥⌘P).
    @objc private func projectsEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .projects ? .none : .projects)
    }
    /// Toggle the Requirements Pool panel (activity bar's last entry / ⌥⌘I).
    @objc private func requirementsEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .requirements ? .none : .requirements)
    }
    /// Toggle the Workstreams panel (activity bar entry right after 需求池 / ⌥⌘K).
    @objc private func workstreamsEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .workstreams ? .none : .workstreams)
    }
    /// Toggle the Review (change audit) panel (activity bar entry / ⌥⌘R).
    @objc private func reviewEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .review ? .none : .review)
    }

    /// Timestamp of the last skill-catalog nudge (throttled: toggling several
    /// skills in a row must not reconnect the page repeatedly).
    private var lastCatalogNudge = Date.distantPast

    /// Make dsh web drop its client-side caches WITHOUT reloading the page.
    ///
    /// The client keeps the per-session skill catalog in memory and clears it
    /// only on "connection/reset" (or when the agent preset changes). Synthetic
    /// browser offline→online events make the client's own connection loop
    /// reconnect, which emits connection/reset inside the page — the same
    /// invalidation a manual refresh performs, minus the document reload.
    func nudgeDSHWebCaches() {
        guard ProcessInfo.processInfo.environment["DSH_SKILLS_NO_NUDGE"] != "1" else { return }
        guard let web = webView, web.url != nil else { return }
        let now = Date()
        guard now.timeIntervalSince(lastCatalogNudge) > 1.5 else {
            AppLog.shared.log("skills: catalog nudge throttled")
            return
        }
        lastCatalogNudge = now
        let js = "try{window.dispatchEvent(new Event('offline'));"
            + "setTimeout(function(){window.dispatchEvent(new Event('online'));},200);}catch(e){}"
        web.evaluateJavaScript(js) { _, error in
            AppLog.shared.log("skills: catalog nudge sent"
                + (error == nil ? "" : " (error: " + (error?.localizedDescription ?? "?") + ")"))
        }
    }

    /// Toggle the Skills manager panel (activity bar entry / ⌥⌘S).
    @objc private func skillsEntryTapped(_ sender: Any?) {
        setRightPanel(rightPanel == .skills ? .none : .skills)
    }
    /// Run QR login for a channel via the core CLI, open the QR URL in the
    /// browser, and save the token to ~/.dsh/oh-my-dsh/channels/<channelId>.json.
    /// completion(true) when login confirmed.
    private func runChannelLogin(channelId: String, onQRUrl: @escaping (String?) -> Void, completion: @escaping (Bool) -> Void) {
        guard let cli = CoreBridge.coreCLIPath, let node = ServerManager().resolveNode() else {
            completion(false)
            return
        }
        let saveDir = ShellPaths.channelsDir(home: dshDataHome)
        let savePath = (saveDir as NSString).appendingPathComponent(channelId + ".json")
        try? FileManager.default.createDirectory(atPath: saveDir, withIntermediateDirectories: true)

        // DingTalk uses the device-code app-registration flow (channel login-dingtalk);
        // WeChat uses the ClawBot QR login (channel login). Dispatch by channel id prefix.
        let isDingTalk = channelId.hasPrefix("dingtalk")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: node)
        proc.arguments = [cli, "channel", isDingTalk ? "login-dingtalk" : "login", "--save", savePath]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        let outHandle = pipe.fileHandleForReading
        var outputData = Data()
        outHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { return }
            outputData.append(data)
            if let str = String(data: data, encoding: .utf8),
               let url = str.range(of: isDingTalk ? "https://open-dev.dingtalk.com" : "https://liteapp.weixin.qq.com") {
                let sub = str[url.lowerBound...]
                let end = sub.firstIndex(where: { $0 == "）" || $0 == "\n" }) ?? sub.endIndex
                let link = String(sub[..<end])
                DispatchQueue.main.async { onQRUrl(link) }
            }
        }
        proc.terminationHandler = { [weak self] _ in
            self?.loginProcs.removeValue(forKey: channelId)
            let out = String(data: outputData, encoding: .utf8) ?? ""
            let ok = out.contains("\"connected\":true") || FileManager.default.fileExists(atPath: savePath)
            DispatchQueue.main.async {
                if ok { self?.startChannelRunner(channelId: channelId) }
                completion(ok)
            }
        }
        loginProcs[channelId] = proc
        try? proc.run()
    }

    /// Cancel an in-flight login (user left the wizard on step 1/2).
    private func cancelChannelLogin(channelId: String) {
        guard let proc = loginProcs.removeValue(forKey: channelId) else { return }
        proc.terminate()
        AppLog.shared.log("channel login cancelled for \(channelId)")
    }

    /// Start the live channel listener (channel run) in the background so
    /// inbound WeChat messages — including slash commands like /help — are
    /// received and answered. Uses the saved token + the active workspace's
    /// refs. Kept strongly by the delegate so it survives after login returns.
    private var channelRunnerProcs: [Process] = []
    private var channelRunnerIds: [String] = []
    // In-flight QR / device-code login processes (channel login / login-dingtalk),
    // keyed by channelId, so leaving the wizard can cancel them.
    private var loginProcs: [String: Process] = [:]
    private func startChannelRunner(channelId: String) {
        // dedup: never run two listeners for the same channel (each would
        // long-poll the same token and re-handle every message -> duplicates)
        if channelRunnerIds.contains(channelId) {
            AppLog.shared.log("channel runner already running for \(channelId)")
            return
        }
        guard let cli = CoreBridge.coreCLIPath, let node = ServerManager().resolveNode() else { return }
        let port = server.port
        // The runner's "project" = the active workspace root; it re-reads the
        // channel's global workspaces.json to decide whether this project has the
        // channel enabled (docs/design/channels/channel-project-switch.md). Per-project refs are no
        // longer read/force-added here.
        let activeRoot = activeWorkspacePath() ?? ""

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: node)
        var args = [cli, "channel", "run", channelId, String(port), "[]", "--project-root", activeRoot]
        // dsh 0.1.2+ authenticates /api with a cookie minted from the launch
        // token dsh web advertises; a spawned runner has no browser cookie, so
        // pass the token (never logged). Without it /wks, /ses and message
        // routing cannot reach dsh at all (docs/plans/dsh-012rc1-compat-audit.md).
        if let token = server.webToken {
            args.append(contentsOf: ["--dsh-token", token])
        }
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        // Route the runner's stdout/stderr to a per-channel log under
        // ~/Library/Logs/oh-my-dsh/ (so channel/core logs like [weixin-clawbot]
        // are inspectable), and drain it so the pipe doesn't fill and block the child.
        let runnerLogPath = NSHomeDirectory() + "/Library/Logs/oh-my-dsh/channel-runner-" + channelId + ".log"
        let runnerLogDir = (runnerLogPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: runnerLogDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: runnerLogPath) {
            FileManager.default.createFile(atPath: runnerLogPath, contents: nil)
        }
        let runnerLog = FileHandle(forWritingAtPath: runnerLogPath)
        try? runnerLog?.seekToEnd()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if !data.isEmpty, let runnerLog {
                try? runnerLog.write(contentsOf: data)
            }
        }
        do {
            try proc.run()
            channelRunnerProcs.append(proc)
            channelRunnerIds.append(channelId)
            AppLog.shared.log("channel runner started for \(channelId) on port \(port)")
        } catch {
            AppLog.shared.log("channel runner failed to start: \(error.localizedDescription)")
        }
    }

    /// Start channel listeners for every configured global channel at launch.
    private func startConfiguredChannelRunners() {
        guard let data = ShellConfig.shared.data(forKey: "channel.global.list"),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            AppLog.shared.log("channel runners: no configured channels")
            return
        }
        for dict in arr {
            if let id = dict["id"] as? String, (dict["enabled"] as? Bool) ?? true {
                startChannelRunner(channelId: id)
            }
        }
    }

    /// Stop all channel listener processes on quit.
    private func stopChannelRunners() {
        for proc in channelRunnerProcs { proc.terminate() }
        channelRunnerProcs.removeAll()
        channelRunnerIds.removeAll()
        AppLog.shared.log("channel runners stopped")
    }

    /// Stop a single channel's runner (dedup-safe).
    private func stopChannelRunner(channelId: String) {
        if let idx = channelRunnerIds.firstIndex(of: channelId) {
            channelRunnerProcs[idx].terminate()
            channelRunnerProcs.remove(at: idx)
            channelRunnerIds.remove(at: idx)
            AppLog.shared.log("channel runner stopped for \(channelId)")
        }
    }

    /// Unbind a channel: stop its runner and remove its local channel files.
    private func unbindChannel(channelId: String) {
        stopChannelRunner(channelId: channelId)
        let dir = ShellPaths.channelsDir(home: dshDataHome)
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(atPath: dir) {
            for f in files where f.hasPrefix(channelId) {
                try? fm.removeItem(atPath: (dir as NSString).appendingPathComponent(f))
            }
        }
        AppLog.shared.log("channel unbound: \(channelId)")
    }

    /// 开发版构建（DSH_DEV_BUILD=1 打包，Info.plist 写入 DSHDevBuild=1）。开发版用于与
    /// 已安装正式版并存测试：CEF 用独立 profile，且跳过单实例退出。未来如需隔离其他
    /// 资源（端口 / channel runner 等），都以 isDevBuild 为入口在此处快速追加覆盖项。
    private var isDevBuild: Bool { HomeIsolationBootstrap.isDevBuild }

    /// 开发版端口错开（CEF CDP 9333→9433、Browser API 3081→4081，均尊重显式覆盖）。
    /// DSH_HOME 已由进程入口的 HomeIsolationBootstrap 统一处理。

    private func applyDevIsolation() {
        guard isDevBuild else { return }
        let env = ProcessInfo.processInfo.environment
        if env["DSH_CDP_PORT"].flatMap({ Int($0) }) == nil {
            setenv("DSH_CDP_PORT", "9433", 1)
        }
        if env["DSH_BROWSER_PORT"].flatMap({ Int($0) }) == nil {
            setenv("DSH_BROWSER_PORT", "4081", 1)
        }
        let e = ProcessInfo.processInfo.environment
        AppLog.shared.log("dev isolation: DSH_HOME=\(e["DSH_HOME"] ?? "?") cdp=\(e["DSH_CDP_PORT"] ?? "?") browserApi=\(e["DSH_BROWSER_PORT"] ?? "?")")
    }

    /// 迁移旧开发版（隔离前）在共享 ~/.dsh 下创建的 CEF profile（~/.dsh/browser-dev）
    /// 到开发隔离目录的统一下落 <devHome>/oh-my-dsh/browser，保留既有浏览器数据。
    /// 幂等：源不存在或目标已存在（已迁过/已有新数据）则跳过，避免覆盖。
    private func migrateLegacyDevBrowserProfile(toHome devHome: String) {
        for shared in [ShellPaths.home(), ShellPaths.officialHome()] {
            if ShellPaths.migrateLegacyDevBrowserProfile(sharedHome: shared, devHome: devHome) {
                AppLog.shared.log("dev isolation: migrated \(shared)/browser-dev -> " + ShellPaths.browserDir(home: devHome))
                return
            }
        }
    }

    /// 本 App（shell 侧）读写 dsh 数据目录的实际路径：优先 $DSH_HOME（开发版已由
    /// applyDevIsolation() 注入 ~/.dsh-dev），否则默认 ~/.dsh。让 shell 自己的文件
    /// （如 channel token/清理）与 dsh 运行空间保持一致，开发版不会写入正式 ~/.dsh。
    private var dshDataHome: String {
        if let h = ProcessInfo.processInfo.environment["DSH_HOME"],
           !h.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return h.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ShellPaths.home()
    }

    /// 初始化 CEF（浏览器面板渲染内核）并启动消息泵定时器。
    /// CDP 端口：DSH_CDP_PORT 覆盖，默认 9333（与 BrowserCDP.port 一致）。
    private func startCEF() {
        let dshHome = ProcessInfo.processInfo.environment["DSH_HOME"] ?? ShellPaths.home()
        // Chromium 数据全部收进 $DSH_HOME/oh-my-dsh/browser/ 专用子树：
        //   root_cache_path = .../oh-my-dsh/browser（单例锁/组件缓存）
        //   cache_path      = .../oh-my-dsh/browser/profile（profile 数据）
        // 绝不把 root 指向 $DSH_HOME 本身（会把 Chromium 文件洒进 dsh 主目录，
        // 曾因 cachePath=~/.dsh/browser-profile 导致 root=~/.dsh 污染）。
        // 调试钩子：--browser-cache-dir=<dir> 指定全新 profile。
        // 开发版已由 applyDevIsolation() 使用独立 DSH_HOME（~/.dsh-dev），故正式版
        // 与开发版本就隔离，无需再追加 browser-dev 后缀。
        let browserRoot = ShellPaths.browserDir(home: dshHome)
        var cachePath = browserRoot + "/profile"
        if let idx = CommandLine.arguments.firstIndex(of: "--browser-cache-dir"),
           CommandLine.arguments.count > idx + 1 {
            cachePath = CommandLine.arguments[idx + 1]
        }
        try? FileManager.default.createDirectory(atPath: cachePath, withIntermediateDirectories: true)
        cleanStaleCEFSingleton(in: browserRoot)
        cleanStaleCEFSingleton(in: cachePath)
        let logPath = NSHomeDirectory() + "/Library/Logs/oh-my-dsh/cef.log"
        do {
            // 渲染模式：默认 **窗口化**（Chromium 原生绘制、零拷贝），与
            // docs/plans/BROWSER_PLAN-browser-panel.md §十一 的最终决策一致；
            // 设成 "osr" 可回退到离屏帧自绘（帧由 BrowserOSRView 画在 pageView 上）。
            // 注意：此键 1.13 及以前只存在于 UserDefaults，1.14 起读 ShellConfig
            // （$DSH_HOME/shell/config.json）——旧值由 ShellConfig 一次性迁移补齐，
            // 否则用户显式设的 windowed 会丢失、静默回落到另一条渲染路径。
            let windowed = ShellConfig.shared.string(forKey: "browserRenderMode") != "osr"
            CEFShim.setWindowedMode(windowed)
            AppLog.shared.log("CEF render mode: \(windowed ? "windowed" : "osr")")
            try CEFShim.initialize(withCachePath: cachePath,
                                   remoteDebuggingPort: Int32(BrowserCDP.port),
                                   logPath: logPath)
        } catch {
            AppLog.shared.log("CEF init failed: \(error.localizedDescription)")
            return
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.008, repeats: true) { _ in
            CEFShim.runMessageLoopWork()
        }
        RunLoop.main.add(timer, forMode: .common)
        cefPumpTimer = timer
        AppLog.shared.log("CEF initialized (cdp port \(BrowserCDP.port), cache \(cachePath))")
    }

    /// 清理上次异常退出（kill -9 等）残留的 Chromium 进程单例锁。
    /// 只清理"连接被拒绝"的陈旧 socket（还有活实例时不动，避免双实例
    /// 共用 profile 导致损坏）。
    private func cleanStaleCEFSingleton(in dir: String) {
        let socketPath = dir + "/SingletonSocket"
        guard FileManager.default.fileExists(atPath: socketPath) else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            let n = min(pathBytes.count, buf.count - 1)
            pathBytes[0..<n].withUnsafeBytes { src in
                buf.copyMemory(from: src)
            }
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        close(fd)
        if connected != 0 {
            for name in ["SingletonLock", "SingletonSocket", "SingletonCookie"] {
                try? FileManager.default.removeItem(atPath: dir + "/" + name)
            }
            AppLog.shared.log("cleaned stale CEF singleton in \(dir)")
        }
    }

    /// Start the browser panel's localhost REST API (Agent / user curl).
    /// 端口：DSH_BROWSER_PORT 覆盖，默认 3081；被占用自动递增；生效端口写
    /// $DSH_HOME/oh-my-dsh/browser-api.port 供 web-dev-tools 技能发现。
    private func startBrowserAPIServer() {
        let bridge = BrowserAPIBridge()
        bridge.panel = browserPanel
        // 同一个服务上的第二块路由面：/api/tasks/*（技能 task-todo 批量建任务）。
        // 闭包注入 + weak self：桥接层不认识也不拖住面板。
        bridge.tasksList = { [weak self] workspace in
            self?.tasksPanel?.apiTaskList(workspace: workspace) ?? BrowserAPIBridge.tasksUnavailable
        }
        bridge.tasksCreate = { [weak self] workspace, focus, drafts in
            self?.tasksPanel?.apiTaskCreate(workspace: workspace, focus: focus, drafts: drafts)
                ?? BrowserAPIBridge.tasksUnavailable
        }
        bridge.tasksQueueCreate = { [weak self] request in
            self?.tasksPanel?.apiTaskQueueCreate(request) ?? BrowserAPIBridge.tasksUnavailable
        }
        bridge.tasksQueueStart = { [weak self] request in
            self?.tasksPanel?.apiTaskQueueStart(request) ?? BrowserAPIBridge.tasksUnavailable
        }
        bridge.tasksQueueAppend = { [weak self] request in
            self?.tasksPanel?.apiTaskQueueAppend(request) ?? BrowserAPIBridge.tasksUnavailable
        }
        bridge.tasksQueueDeliver = { [weak self] request in
            self?.tasksPanel?.apiTaskQueueDeliver(request) ?? BrowserAPIBridge.tasksUnavailable
        }
        // 同一服务上的第三块路由面：/api/requirements/*（收件箱 + 拆解器提案）。
        bridge.requirementsList = { [weak self] workspace in
            self?.requirementsPanel?.apiRequirementsList(workspace: workspace) ?? BrowserAPIBridge.requirementsUnavailable
        }
        bridge.requirementsCreate = { [weak self] request in
            self?.requirementsPanel?.apiRequirementsCreate(request) ?? BrowserAPIBridge.requirementsUnavailable
        }
        bridge.requirementsSetState = { [weak self] request in
            self?.requirementsPanel?.apiRequirementsSetState(request) ?? BrowserAPIBridge.requirementsUnavailable
        }
        bridge.requirementsUpdate = { [weak self] request in
            self?.requirementsPanel?.apiRequirementsUpdate(request) ?? BrowserAPIBridge.requirementsUnavailable
        }
        bridge.requirementsPropose = { [weak self] request in
            self?.requirementsPanel?.apiRequirementsPropose(request) ?? BrowserAPIBridge.requirementsUnavailable
        }
        bridge.requirementsConfirm = { [weak self] request in
            self?.requirementsPanel?.apiRequirementsConfirm(request) ?? BrowserAPIBridge.requirementsUnavailable
        }
        bridge.requirementsReject = { [weak self] request in
            self?.requirementsPanel?.apiRequirementsReject(request) ?? BrowserAPIBridge.requirementsUnavailable
        }
        // 同一服务上的第四块路由面：/api/workstreams/*（事项面板；A5 面板是
        // WS-*.md 的唯一写者，agent 经此写卡而非直改文件）。
        bridge.workstreamsList = { [weak self] workspace in
            self?.workstreamsPanel?.apiWorkstreamsList(workspace: workspace) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        // 反查：会话 -> 绑定的事项（agent 用 $DSH_SESSION_ID 查自己的事项）。
        bridge.workstreamsBound = { [weak self] session in
            self?.workstreamsPanel?.apiWorkstreamsBound(session: session) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsCreate = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsCreate(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsUpdate = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsUpdate(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsStage = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsStage(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsPlan = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsPlan(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsQueues = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsQueues(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsStageConfirm = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsStageConfirm(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsStageReject = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsStageReject(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsTaskCreate = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsTaskCreate(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsTaskList = { [weak self] workspace in
            self?.workstreamsPanel?.apiWorkstreamsTaskList(workspace: workspace) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsQueueStart = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsQueueStart(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsQueuePause = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsQueuePause(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsCovered = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsCovered(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        bridge.workstreamsDelivery = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsDelivery(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        // 发起交付（等价面板「交付」按钮）：同一台 initiateDelivery，不再第二套。
        bridge.workstreamsDeliver = { [weak self] request in
            self?.workstreamsPanel?.apiWorkstreamsDeliver(request) ?? BrowserAPIBridge.workstreamsUnavailable
        }
        // 聚焦通道（A11 / D6）：亮面板并按 id 高亮事项。任何带 focus 的
        // /api/workstreams/* 请求（写操作 focus:true 也走这里）都会命中。
        bridge.workstreamsFocus = { [weak self] workspace, id in
            self?.workstreamsPanel?.apiWorkstreamsFocus(workspace: workspace, id: id)
        }
        bridge.showPanel = { [weak self] in self?.setRightPanel(.browser) }
        bridge.hidePanel = { [weak self] in
            if self?.rightPanel == .browser { self?.setRightPanel(.none) }
        }
        bridge.isPanelVisible = { [weak self] in self?.rightPanel == .browser }
        bridge.debugDump = { [weak self] in
            guard let self = self, let panelView = self.browserPanel?.view else { return }
            self.dumpPanelDebugInfo(panelView: panelView, label: "browser")
        }
        bridge.debugState = { [weak self] in
            self?.browserPanel?.debugState() ?? [:]
        }
        bridge.debugHierarchy = { [weak self] in
            self?.dumpBrowserHierarchyJSON() ?? [:]
        }
        browserAPIBridge = bridge

        let server = BrowserAPIServer()
        browserAPIServer = server
        let envPort = ProcessInfo.processInfo.environment["DSH_BROWSER_PORT"].flatMap { Int($0) }
        let preferred = envPort ?? 3081
        let dshHome = ProcessInfo.processInfo.environment["DSH_HOME"] ?? ShellPaths.home()
        let rootDir = ShellPaths.root(home: dshHome)
        try? FileManager.default.createDirectory(atPath: rootDir, withIntermediateDirectories: true)
        let portFile = ShellPaths.browserPortPath(home: dshHome)
        let port = server.start(preferredPort: preferred, delegate: bridge, portFile: portFile)
        // 同一份服务、同一个端口，第二个语义正确的发现文件：技能 task-todo 读
        // $DSH_HOME/oh-my-dsh/shell-api.port（浏览器面板的技能继续读 browser-api.port）。
        // 两个文件写同一个数字，谁先被读到都一样。
        let shellPortFile = ShellPaths.shellPortPath(home: dshHome)
        if port > 0 {
            try? "\(port)\n".write(toFile: shellPortFile, atomically: true, encoding: .utf8)
        }
        AppLog.shared.log(port > 0
            ? "shell api server listening on 127.0.0.1:\(port) (port files \(portFile), \(shellPortFile))"
            : "shell api server failed to start (preferred \(preferred))")
    }

    /// The settings window changed the projects root: the Projects panel re-reads
    /// it (its own "更改…" button goes the other way — panel → setting).
    func projectsRootDidChange() {
        projectsPanel?.workRootChanged()
    }

    /// A task just finished. Only worth interrupting for when the user is looking
    /// somewhere else: bounce the dock icon once and leave a badge until the app is
    /// focused again (UNUserNotification would need a permission prompt for the
    /// same effect).
    private func taskFinished(workspace: String, title: String, ok: Bool) {
        // The workspace is named: several can be tracked at once, so "a task
        // finished" alone would not tell the user where to look.
        AppLog.shared.log("tasks: finished \(title) in \(workspace) (\(ok ? "done" : "failed"))")
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        NSApp.dockTile.badgeLabel = ok ? "✓" : "!"
        AppLog.shared.log("tasks: app is in the background — dock attention + badge")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // The badge is a "you were away" marker, not a permanent state.
        if NSApp.dockTile.badgeLabel != nil { NSApp.dockTile.badgeLabel = nil }
    }

    /// One session/list on a background queue, logged WITH its reason when it
    /// fails (see DshWebRPC.lastFailure). Called right after the launch token is
    /// installed, so a broken native RPC is visible in app.log from the first
    /// second instead of only as "the panel did nothing".
    private static func probeNativeRPC(port: Int) {
        DispatchQueue.global(qos: .utility).async {
            let value = DshWebRPC.call(DshWebRPC.sessionList, [:], port: port, timeout: 10)
            if value != nil {
                AppLog.shared.log("native RPC self-test: ok (port " + String(port) + ")")
            } else {
                AppLog.shared.log("native RPC self-test: FAILED — "
                                  + (DshWebRPC.lastFailure ?? "no reason reported"))
            }
        }
    }

    /// The workspace directory the task panel should operate on: the shell's
    /// shared active project directory (follows the session the user is
    /// viewing), falling back to the workspace root of the main repo.
    private func activeWorkspacePath() -> String? {
        if let current = ProjectDirectory.current,
           FileManager.default.fileExists(atPath: current) {
            return current
        }
        // Fallback: a panel can be opened before dsh web reports the session the
        // user is viewing (fresh launch / page still loading), and a nil
        // workspace leaves it with nothing to show. dsh persists the workspace
        // list itself, so read the last one from there.
        if let persisted = DSHSessionRPC.persistedWorkspacePath(sessionId: nil),
           FileManager.default.fileExists(atPath: persisted) {
            return persisted
        }
        return ProjectDirectory.current
    }

    // MARK: Wiki settings (UserDefaults-backed menu toggles)

    private func wikiAutoRegenerateEnabled() -> Bool {
        ShellConfig.shared.object(forKey: WikiPaths.autoRegenerateKey) as? Bool ?? false
    }

    private func wikiRegisterAgentsMdEnabled() -> Bool {
        ShellConfig.shared.object(forKey: WikiPaths.registerAgentsMdKey) as? Bool ?? false
    }

    /// Terminal «copy on select» (issue #4): the selection is written to the
    /// pasteboard as soon as it is made, so a paste needs no ⌘C. Stored in
    /// ShellConfig; the terminal reads it per selection.
    @objc private func toggleTerminalAutoCopy(_ sender: NSMenuItem) {
        let enabled = sender.state == .off
        ShellConfig.shared.set(enabled, forKey: TerminalView.autoCopyKey)
        sender.state = enabled ? .on : .off
        AppLog.shared.log("terminal copy-on-select \(enabled ? "enabled" : "disabled")")
    }

    @objc private func toggleWikiAutoRegenerate(_ sender: NSMenuItem) {
        let enabled = sender.state == .off
        ShellConfig.shared.set(enabled, forKey: WikiPaths.autoRegenerateKey)
        sender.state = enabled ? .on : .off
        AppLog.shared.log("wiki auto-regenerate \(enabled ? "enabled" : "disabled")")
    }

    /// Enabling writes the registration block on the next generation
    /// completion (the panel does that); disabling removes it immediately for
    /// the current project when one is resolved.
    @objc private func toggleWikiRegisterAgentsMD(_ sender: NSMenuItem) {
        let enabled = sender.state == .off
        ShellConfig.shared.set(enabled, forKey: WikiPaths.registerAgentsMdKey)
        sender.state = enabled ? .on : .off
        AppLog.shared.log("wiki AGENTS.md register \(enabled ? "enabled" : "disabled")")
        if let repo = wikiPanel?.currentRepoRoot {
            if enabled {
                _ = WikiAgentsMD.register(repoRoot: repo)
            } else {
                _ = WikiAgentsMD.unregister(repoRoot: repo)
            }
        }
    }

    @objc private func setWikiRootMode(_ sender: NSMenuItem) {
        let mode = sender.tag == 1 ? "dsh-home" : "in-repo"
        ShellConfig.shared.set(mode, forKey: WikiPaths.rootModeKey)
        AppLog.shared.log("wiki root mode set to \(mode)")
        wikiPanel?.reloadRoot()
        // Rebuild the menu so the radio state updates.
        buildMenu()
    }

    /// One-shot guard for the automatic recovery so a server that is really
    /// gone cannot make the shell reload in a loop (issue #6). Re-armed by a
    /// successful page load.
    private var loadRecoveryAttempted = false
    /// Guards the re-authentication path itself (the 401 interception and the
    /// load-failure path can both fire for one reload).
    private var reauthInFlight = false
    private var lastPageLoadRequestAt = Date.distantPast

    /// View ▸ Reload Page (⌘R). Kept identical in effect to WebKit's own
    /// context-menu "Reload" — both end up reloading through the launch-token
    /// entry URL, because a bare reload of the tokenless `/` depends on a
    /// browser cookie that can go stale (docs/feedback/ux-feedback.md #6).
    @objc private func reloadPage() {
        reloadPageReauthenticating(reason: "menu")
    }

    /// Reload dsh web in a way that also repairs its authentication.
    @objc func reloadPageReauthenticating(reason: String) {
        let now = Date()
        let sinceLast = now.timeIntervalSince(lastPageLoadRequestAt)
        lastPageLoadRequestAt = now
        AppLog.shared.log("page load request (\(reason)): port=\(server.port) ourServerAlive=\(server.isRunning) "
                          + "entryToken=\(server.webToken == nil ? "none" : "yes") sinceLast=\(String(format: "%.1f", sinceLast))s")
        logAuthCookieState(reason: reason)
        if let entry = server.entryURL {
            // The advertised entry URL carries this process's launch token; dsh
            // answers 303 + a fresh 30-day cookie, so this also repairs a cookie
            // that was dropped, expired, or minted for another instance.
            webView.load(URLRequest(url: entry))
        } else {
            // Legacy dsh (no token) or a server that is already gone.
            webView.reload()
        }
    }

    /// Recover from a failed load or a 401: re-authenticate once, respawning our
    /// own dsh web when it is the thing that died.
    private func retryWithFreshAuth(reason: String) {
        guard !reauthInFlight else { return }
        reauthInFlight = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            self.reauthInFlight = false
            if let entry = self.server.entryURL, self.server.isRunning {
                AppLog.shared.log("page recovery (\(reason)): re-authenticating via the launch token")
                self.webView.load(URLRequest(url: entry))
            } else if self.didSpawnServer {
                // Our child is gone (crash / external kill / upgrade): bring a
                // fresh dsh web up; startServer() loads the new entry URL and
                // re-wires the panels' port + token.
                AppLog.shared.log("page recovery (\(reason)): our dsh web is not running — starting a new one")
                self.startServer()
            } else {
                AppLog.shared.log("page recovery (\(reason)): nothing to recover with; reloading the current URL")
                self.webView.reload()
            }
        }
    }

    /// Diagnostics for issue #6: what the WebView's cookie jar actually holds
    /// for the server we are talking to. A stale/absent cookie for the current
    /// authority is exactly the state that produced dsh's 401 page.
    func logAuthCookieState(reason: String) {
        let authority = DshWebCookieJanitor.authority(port: server.port)
        let expected = DshWebCookieJanitor.cookieName(forAuthority: authority)
        let store = webView?.configuration.websiteDataStore ?? WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { cookies in
            let mine = cookies.first { $0.name == expected }
            let others = cookies.filter { $0.name.hasPrefix(DshWebCookieJanitor.prefix) }.count
            let expiry = mine?.expiresDate.map { ISO8601DateFormatter().string(from: $0) } ?? "session"
            AppLog.shared.log("page auth cookie (\(reason)): \(authority) -> "
                              + (mine == nil ? "MISSING" : "present (expires \(expiry))")
                              + ", other dsh-auth cookies: \(max(0, others - (mine == nil ? 0 : 1)))")
        }
    }

    @objc private func goBack() {
        webView.goBack()
    }

    @objc private func goForward() {
        webView.goForward()
    }

    @objc private func openInBrowser() {
        if let url = webView.url {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "http://127.0.0.1:\(server.port)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openDataFolder() {
        let dir = URL(fileURLWithPath: ShellPaths.root(home: dshDataHome))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func openLogs() {
        let dir = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/oh-my-dsh")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}

// MARK: - Settings window

/// The app's Settings window: language / registry / upgrade / theme /
/// shortcuts. One instance per app, owned strongly by AppDelegate (same
/// pattern as the About window). The existing Settings menu items stay as a
/// fast path; this window is the richer surface.
final class SettingsWindowController {

    weak var appDelegate: AppDelegate?
    private var window: NSWindow!
    private var registryField: NSTextField!
    private var registryHint: NSTextField!
    private var autoUpgradeCheckbox: NSButton!
    private var versionLabel: NSTextField!
    private var languageButtons: [NSButton] = []
    private var themeButtons: [NSButton] = []
    private var projectsField: NSTextField!
    private var projectsHint: NSTextField!

    /// (label key, key equivalent) pairs for the read-only Shortcuts list.
    private let shortcutRows: [(key: String, shortcut: String)] = [
        ("menu.checkUpgrade", "⌘U"),
        ("menu.openDataFolder", "⌘D"),
        ("menu.openLogs", "⌘L"),
        ("menu.toggleProjects", "⌥⌘P"),
        ("menu.toggleFiles", "⌥⌘F"),
        ("menu.toggleTerminal", "⌥⌘T"),
        ("menu.toggleWiki", "⌥⌘W"),
        ("menu.toggleRequirements", "⌥⌘I"),
        ("menu.toggleWorkstreams", "⌥⌘K"),
        ("menu.toggleBrowser", "⌥⌘B"),
        ("menu.toggleChannel", "⌥⌘H"),
        ("menu.toggleReview", "⌥⌘R"),
        ("menu.toggleSkills", "⌥⌘S"),
        ("settings.openMenu", "⌘,"),
    ]

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
    }

    func show() {
        if window == nil { buildWindow() }
        syncVersion()
        autoUpgradeCheckbox?.state = (appDelegate?.autoUpgradeEnabled() ?? true) ? .on : .off
        // The Projects panel's "更改…" writes the same setting, so re-read it here.
        projectsField?.stringValue = ShellConfig.shared.string(forKey: ProjectsCore.configKey) ?? ""
        refreshProjectsHint()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppLog.shared.log("settings window shown")
    }

    // MARK: Construction

    private func buildWindow() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 480, height: 460)
        window = w
        buildContent()
        w.center()
    }

    /// (Re)build the window content. Called on first show and again after a
    /// language change so every label is localized in the new language.
    private func buildContent() {
        guard let window = window else { return }
        window.title = L10n.tr("settings.title")

        let languageSection = buildLanguageSection()
        let projectsSection = buildProjectsSection()
        let registrySection = buildRegistrySection()
        let upgradeSection = buildUpgradeSection()
        let themeSection = buildThemeSection()
        let shortcutsSection = buildShortcutsSection()

        let sep1 = makeSeparator(), sep2 = makeSeparator(), sep3 = makeSeparator()
        let sep4 = makeSeparator(), sep5 = makeSeparator()
        let sections = [languageSection, sep1, projectsSection, sep2, registrySection, sep3,
                        upgradeSection, sep4, themeSection, sep5, shortcutsSection]

        let mainStack = NSStackView(views: sections)
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 16
        mainStack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = mainStack
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            mainStack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            mainStack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        window.contentView = scroll

        // Stretch every section/separator across the content width (the stack
        // otherwise hugs its content) and let the registry field fill its row.
        for view in sections {
            view.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -40).isActive = true
        }
        registryField.widthAnchor.constraint(equalTo: registrySection.widthAnchor).isActive = true
    }

    /// A vertical section: bold header + arranged controls, leading-aligned.
    private func makeSection(headerKey: String, views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: [sectionHeader(headerKey)] + views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func sectionHeader(_ key: String) -> NSTextField {
        let label = NSTextField(labelWithString: L10n.tr(key))
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeSeparator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    private func makeRadio(title: String, tag: Int, action: Selector) -> NSButton {
        let b = NSButton(radioButtonWithTitle: title, target: self, action: action)
        b.tag = tag
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    // MARK: Projects root

    @objc private func pickProjectsRoot(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.message = L10n.tr("projects.changeRootTooltip")
        panel.prompt = L10n.tr("projects.settingsPick")
        let current = projectsField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty field means the default root; a configured path that does not
        // exist yet starts at its nearest existing ancestor so the sheet still
        // opens next to where projects live.
        let wanted = ProjectsCore.absolutePath(current)
            ?? ProjectsCore.absolutePath(projectsField.placeholderString ?? "")
        if let resolved = wanted.flatMap({ ProjectsCore.existingDirectoryForPicker($0) }) {
            panel.directoryURL = URL(fileURLWithPath: resolved)
        }
        guard let window = window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.projectsField.stringValue = url.path
        }
    }

    /// Save the projects root (the panel reads the same key, so a save is
    /// immediately visible there). Only an absolute path is accepted; an empty
    /// field clears the setting and means "use the default".
    @objc private func saveProjectsRoot(_ sender: Any?) {
        let raw = projectsField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            resetProjectsRoot(sender)
            return
        }
        guard let absolute = ProjectsCore.absolutePath(raw) else {
            projectsHint.stringValue = L10n.tr("projects.settingsInvalidPath")
            projectsHint.textColor = .systemRed
            return
        }
        ShellConfig.shared.set(absolute, forKey: ProjectsCore.configKey)
        projectsField.stringValue = absolute
        appDelegate?.projectsRootDidChange()
        refreshProjectsHint()
        AppLog.shared.log("settings: projects root = " + absolute)
    }

    @objc private func resetProjectsRoot(_ sender: Any?) {
        ShellConfig.shared.removeObject(forKey: ProjectsCore.configKey)
        projectsField.stringValue = ""
        appDelegate?.projectsRootDidChange()
        refreshProjectsHint()
        AppLog.shared.log("settings: projects root reset to the default")
    }

    private func refreshProjectsHint() {
        let dshHome = ProcessInfo.processInfo.environment["DSH_HOME"] ?? ShellPaths.home()
        projectsHint.textColor = .secondaryLabelColor
        projectsHint.stringValue = L10n.tr("projects.settingsRootHint", ProjectsCore.defaultRoot(dshHome: dshHome))
    }

    // MARK: Sections

    private func buildLanguageSection() -> NSStackView {
        let follow = makeRadio(title: L10n.tr("settings.followSystem"), tag: 0, action: #selector(languageChanged(_:)))
        let zh = makeRadio(title: "中文", tag: 1, action: #selector(languageChanged(_:)))
        let en = makeRadio(title: "English", tag: 2, action: #selector(languageChanged(_:)))
        languageButtons = [follow, zh, en]
        if L10n.hasExplicitChoice {
            (L10n.isZh ? zh : en).state = .on
        } else {
            follow.state = .on
        }
        let row = NSStackView(views: languageButtons)
        row.orientation = .horizontal
        row.spacing = 18
        row.translatesAutoresizingMaskIntoConstraints = false
        return makeSection(headerKey: "settings.language", views: [row])
    }

    private func buildRegistrySection() -> NSStackView {
        registryField = NSTextField(string: RegistryConfig.current)
        registryField.translatesAutoresizingMaskIntoConstraints = false

        let save = NSButton(title: L10n.tr("btn.save"), target: self, action: #selector(saveRegistry(_:)))
        save.translatesAutoresizingMaskIntoConstraints = false
        let reset = NSButton(title: L10n.tr("menu.resetRegistry"), target: self, action: #selector(resetRegistry(_:)))
        reset.translatesAutoresizingMaskIntoConstraints = false
        let buttons = NSStackView(views: [save, reset])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        registryHint = NSTextField(wrappingLabelWithString: registryHintText())
        registryHint.font = .systemFont(ofSize: 11)
        registryHint.textColor = .secondaryLabelColor
        registryHint.translatesAutoresizingMaskIntoConstraints = false

        let section = makeSection(headerKey: "settings.registry", views: [registryField, buttons, registryHint])
        buttons.trailingAnchor.constraint(equalTo: section.trailingAnchor).isActive = true
        registryHint.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    /// Projects root (the folder the Projects panel creates workspaces in).
    /// Same setting the panel's own "更改…" button writes — empty means default.
    private func buildProjectsSection() -> NSStackView {
        let dshHome = ProcessInfo.processInfo.environment["DSH_HOME"] ?? ShellPaths.home()
        let defaultRoot = ProjectsCore.defaultRoot(dshHome: dshHome)
        projectsField = NSTextField(string: ShellConfig.shared.string(forKey: ProjectsCore.configKey) ?? "")
        projectsField.placeholderString = defaultRoot
        projectsField.translatesAutoresizingMaskIntoConstraints = false

        let pick = NSButton(title: L10n.tr("projects.settingsPick"), target: self, action: #selector(pickProjectsRoot(_:)))
        pick.translatesAutoresizingMaskIntoConstraints = false
        let save = NSButton(title: L10n.tr("btn.save"), target: self, action: #selector(saveProjectsRoot(_:)))
        save.translatesAutoresizingMaskIntoConstraints = false
        let reset = NSButton(title: L10n.tr("projects.settingsReset"), target: self, action: #selector(resetProjectsRoot(_:)))
        reset.translatesAutoresizingMaskIntoConstraints = false
        let buttons = NSStackView(views: [pick, save, reset])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        projectsHint = NSTextField(wrappingLabelWithString: L10n.tr("projects.settingsRootHint", defaultRoot))
        projectsHint.font = .systemFont(ofSize: 11)
        projectsHint.textColor = .secondaryLabelColor
        projectsHint.translatesAutoresizingMaskIntoConstraints = false

        let section = makeSection(headerKey: "projects.settingsSection",
                                  views: [projectsField, buttons, projectsHint])
        projectsField.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        buttons.trailingAnchor.constraint(equalTo: section.trailingAnchor).isActive = true
        projectsHint.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func buildUpgradeSection() -> NSStackView {
        autoUpgradeCheckbox = NSButton(checkboxWithTitle: L10n.tr("menu.autoUpgrade"),
                                       target: self, action: #selector(autoUpgradeToggled(_:)))
        autoUpgradeCheckbox.state = (appDelegate?.autoUpgradeEnabled() ?? true) ? .on : .off
        autoUpgradeCheckbox.translatesAutoresizingMaskIntoConstraints = false

        versionLabel = NSTextField(labelWithString: L10n.tr("settings.dshVersion",
                                                            appDelegate?.settingsDSHVersion() ?? L10n.tr("fact.unknown")))
        versionLabel.font = .systemFont(ofSize: 11)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.translatesAutoresizingMaskIntoConstraints = false

        let check = NSButton(title: L10n.tr("menu.checkUpgrade"), target: self, action: #selector(checkUpgradeTapped(_:)))
        check.translatesAutoresizingMaskIntoConstraints = false

        return makeSection(headerKey: "settings.upgrade", views: [autoUpgradeCheckbox, versionLabel, check])
    }

    private func buildThemeSection() -> NSStackView {
        let system = makeRadio(title: L10n.tr("settings.appearanceSystem"), tag: 0, action: #selector(themeChanged(_:)))
        let light = makeRadio(title: L10n.tr("settings.appearanceLight"), tag: 1, action: #selector(themeChanged(_:)))
        let dark = makeRadio(title: L10n.tr("settings.appearanceDark"), tag: 2, action: #selector(themeChanged(_:)))
        themeButtons = [system, light, dark]
        switch AppTheme.current {
        case "light": light.state = .on
        case "dark": dark.state = .on
        default: system.state = .on
        }
        let row = NSStackView(views: themeButtons)
        row.orientation = .horizontal
        row.spacing = 18
        row.translatesAutoresizingMaskIntoConstraints = false
        return makeSection(headerKey: "settings.appearance", views: [row])
    }

    private func buildShortcutsSection() -> NSStackView {
        var cells: [[NSView]] = []
        for row in shortcutRows {
            let label = NSTextField(labelWithString: L10n.tr(row.key))
            label.translatesAutoresizingMaskIntoConstraints = false
            let key = NSTextField(labelWithString: row.shortcut)
            key.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            key.textColor = .secondaryLabelColor
            key.alignment = .right
            key.translatesAutoresizingMaskIntoConstraints = false
            cells.append([label, key])
        }
        let grid = NSGridView(views: cells)
        grid.rowSpacing = 6
        grid.columnSpacing = 24
        grid.column(at: 0).xPlacement = .leading
        grid.column(at: 1).xPlacement = .fill
        grid.translatesAutoresizingMaskIntoConstraints = false
        let section = makeSection(headerKey: "settings.shortcuts", views: [grid])
        grid.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    // MARK: Actions

    @objc private func languageChanged(_ sender: NSButton) {
        for b in languageButtons { b.state = (b === sender) ? .on : .off }
        let lang: String? = sender.tag == 0 ? nil : (sender.tag == 1 ? "zh" : "en")
        appDelegate?.applyLanguage(lang)
        // Every label in this window is localized — rebuild it in the new language.
        buildContent()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func themeChanged(_ sender: NSButton) {
        for b in themeButtons { b.state = (b === sender) ? .on : .off }
        switch sender.tag {
        case 1: AppTheme.set("light")
        case 2: AppTheme.set("dark")
        default: AppTheme.set("system")
        }
        // NSApp.appearance drives every window (incl. the WKWebView), which
        // re-renders with the new appearance automatically — no reload needed.
        // Keep the View menu checkmark in sync too.
        appDelegate?.themeDidChange()
    }

    /// Sync the theme radio group from AppTheme.current — used when the theme
    /// was changed from the View menu while the settings window is open.
    func syncThemeRadios() {
        guard themeButtons.count == 3 else { return }
        let mode = AppTheme.current
        for b in themeButtons {
            b.state = ((b.tag == 0 && mode == "system")
                || (b.tag == 1 && mode == "light")
                || (b.tag == 2 && mode == "dark")) ? .on : .off
        }
    }

    @objc private func saveRegistry(_ sender: Any?) {
        let url = registryField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty { RegistryConfig.reset() } else { RegistryConfig.set(url) }
        AppLog.shared.log("registry set to \(RegistryConfig.current)")
        registryHint.stringValue = registryHintText()
    }

    @objc private func resetRegistry(_ sender: Any?) {
        RegistryConfig.reset()
        registryField.stringValue = RegistryConfig.current
        registryHint.stringValue = registryHintText()
        AppLog.shared.log("registry reset to \(RegistryConfig.current)")
    }

    @objc private func autoUpgradeToggled(_ sender: NSButton) {
        appDelegate?.setAutoUpgradeEnabled(sender.state == .on)
    }

    @objc private func checkUpgradeTapped(_ sender: Any?) {
        appDelegate?.upgradeDSH()
    }

    // MARK: Sync helpers

    private func syncVersion() {
        guard let delegate = appDelegate else { return }
        versionLabel?.stringValue = L10n.tr("settings.dshVersion", delegate.settingsDSHVersion())
    }

    private func registryHintText() -> String {
        let env = ProcessInfo.processInfo.environment["DSH_REGISTRY"] ?? ""
        if !env.isEmpty {
            return L10n.tr("settings.registryEnvOverride", RegistryConfig.current)
        }
        return L10n.tr("settings.registryHint", RegistryConfig.current)
    }
}

// MARK: - Entry point

// Choose DSH_HOME (and migrate once) before AppKit creates AppDelegate/ServerManager,
// whose L10n defaults read ShellConfig.
let homeIsolationBoot = HomeIsolationBootstrap.apply(
    appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
let app = NSApplication.shared
let delegate = AppDelegate()
delegate.applyHomeIsolationBoot(homeIsolationBoot)
app.delegate = delegate
app.run()
