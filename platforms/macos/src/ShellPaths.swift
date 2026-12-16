import Foundation

/// ShellPaths — the single source of truth for where oh-my-dsh SHELL work data
/// lives, plus the one-time layout migration (docs/design/shell/storage-layout-refactor.md).
///
///   $DSH_HOME/oh-my-dsh/
///     projects/         projects panel workspaces (ProjectsCore.defaultSubpath)
///     shell/            shell settings + snapshot state/snapshots
///     browser/          CEF/Chromium profile (release + dev unified)
///     repo-wiki/        wiki panel DSH_HOME-private root
///     channel-runtime/  channel runner runtime
///     channels/         channel credentials/sessions/messages/state
///     tokens/           per-repo GitHub tokens
///     gh-token          generic GitHub token
///     browser-api.port  browser panel localhost API port
///     shell-api.port    tasks panel localhost API port
///
/// dsh's own data (sessions/ storages/ settings.yaml ...) and the upstream
/// contract path $DSH_HOME/skills/ are NOT touched.
enum ShellPaths {
    static let rootName = "oh-my-dsh"
    /// Human-readable migration/rollback note written into the shell root.
    static let rollbackFileName = "ROLLBACK.md"
    static let officialHomeName = ".dsh"
    static let appHomeName = ".oh-my-dsh"
    static let devAppHomeName = ".oh-my-dsh-dev"
    static let legacyDevHomeName = ".dsh-dev"
    static let homeMigrationFileName = "HOME-MIGRATION.md"
    static let homeMigrationMarkerName = "home-migration.json"

    /// Resolved dsh data home: $DSH_HOME (trimmed) or ~/.oh-my-dsh.
    static func home() -> String {
        if let h = ProcessInfo.processInfo.environment["DSH_HOME"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
            return h
        }
        return defaultAppHome(dev: false)
    }

    /// Official dsh default home (~/.dsh), used when the shell is restored to official mode.
    static func officialHome() -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent(officialHomeName)
    }

    /// Default isolated home for oh-my-dsh (~/.oh-my-dsh; dev ~/.oh-my-dsh-dev).
    static func defaultAppHome(dev: Bool) -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent(dev ? devAppHomeName : appHomeName)
    }

    /// Legacy dev home (~/.dsh-dev) migrated to ~/.oh-my-dsh-dev.
    static func legacyDevHome() -> String {
        (NSHomeDirectory() as NSString).appendingPathComponent(legacyDevHomeName)
    }

    private static func join(_ base: String, _ name: String) -> String {
        (base as NSString).appendingPathComponent(name)
    }

    static func root(home explicit: String? = nil) -> String {
        join(explicit ?? home(), rootName)
    }
    static func shellDir(home explicit: String? = nil) -> String { join(root(home: explicit), "shell") }
    static func browserDir(home explicit: String? = nil) -> String { join(root(home: explicit), "browser") }
    static func repoWikiDir(home explicit: String? = nil) -> String { join(root(home: explicit), "repo-wiki") }
    static func channelRuntimeDir(home explicit: String? = nil) -> String { join(root(home: explicit), "channel-runtime") }
    static func channelsDir(home explicit: String? = nil) -> String { join(root(home: explicit), "channels") }
    static func tokensDir(home explicit: String? = nil) -> String { join(root(home: explicit), "tokens") }
    static func ghTokenPath(home explicit: String? = nil) -> String { join(root(home: explicit), "gh-token") }
    static func browserPortPath(home explicit: String? = nil) -> String { join(root(home: explicit), "browser-api.port") }
    static func shellPortPath(home explicit: String? = nil) -> String { join(root(home: explicit), "shell-api.port") }

    /// Result of moving/restoring the isolated dsh home.
    struct HomeMoveResult {
        let moved: Bool
        let reason: String
        let from: String
        let to: String
        let backup: String?
        let guide: String?
    }

    static func homeMigrationGuidePath(home explicit: String) -> String {
        join(root(home: explicit), homeMigrationFileName)
    }

    /// Bilingual note explaining the isolated home and how to restore the official default.
    static func renderHomeMigrationGuide(from: String, to: String, at: Date = Date(), appVersion: String? = nil) -> String {
        let iso = ISO8601DateFormatter().string(from: at)
        let ver = appVersion.map { "`\($0)`" } ?? "（未知）"
        let devNote = to.contains(devAppHomeName)
            ? "开发版目录是 `~/\(devAppHomeName)`（旧开发版为 `~/\(legacyDevHomeName)`）。"
            : ""
        return [
            "# oh-my-dsh 数据目录迁移 / 还原说明",
            "",
            "生成时间：`\(iso)`　App 版本：\(ver)",
            "",
            "oh-my-dsh 已把 **dsh 数据主目录**从 `\(from)` 迁移到 `\(to)`。",
            "oh-my-dsh 里启动的 dsh 之后只读写这个独立目录；在终端直接运行官方 `dsh` 仍使用默认目录。",
            devNote,
            "",
            "## 还原回官方默认目录",
            "",
            "1. 退出 oh-my-dsh；",
            "2. 在菜单选择「设置 → 还原为官方数据目录…」，或手动执行：",
            "",
            "```bash",
            "# 先把之后重新创建的官方目录挪到备份位置（不存在则跳过）",
            "[ -e \"$HOME/\(officialHomeName)\" ] && mv \"$HOME/\(officialHomeName)\" \"$HOME/\(officialHomeName).oh-my-dsh-backup-$(date +%s)\"",
            "mv \"\(to)\" \"$HOME/\(to.contains(devAppHomeName) ? legacyDevHomeName : officialHomeName)\"",
            "```",
            "",
            "还原后再次启动 oh-my-dsh 会继续使用官方目录，除非在菜单里重新启用独立目录。",
            "",
            "---",
            "",
            "# oh-my-dsh data home migration / restore",
            "",
            "oh-my-dsh moved the **dsh data home** from `\(from)` to `\(to)`.",
            "The dsh launched by oh-my-dsh now uses only that isolated directory; running the official `dsh`",
            "in a terminal keeps using the default home.",
            "",
            "To restore the official default: quit oh-my-dsh, use Settings → Restore Official Data Directory…,",
            "or run the bash commands above. Restarting oh-my-dsh afterwards keeps using the official home until",
            "the isolated directory is enabled again from the menu.",
            "",
        ].joined(separator: "\n")
    }

    static func homeMigrationMarkerPath(home explicit: String) -> String {
        join(root(home: explicit), homeMigrationMarkerName)
    }

    static func readHomeMigrationMarker(home explicit: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: homeMigrationMarkerPath(home: explicit))),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }

    @discardableResult
    static func writeHomeMigrationMarker(home explicit: String, record: [String: Any]) -> Bool {
        let file = homeMigrationMarkerPath(home: explicit)
        do {
            try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
            guard let text = String(data: data, encoding: .utf8) else { return false }
            try (text + "\n").write(toFile: file, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    /// Whether a dsh home was ever used by oh-my-dsh. Official-only homes
    /// (sessions / storages / settings.yaml / skills ...) have no `oh-my-dsh/`
    /// shell root and must not be imported; very old app versions kept shell
    /// data at the root instead, so known legacy entries also count.
    static func hasOhMyDshData(home: String) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: join(home, rootName)) { return true }
        return legacyMoves.contains { fm.fileExists(atPath: join(home, $0.0)) }
    }

    /// Migration decision is recorded in `home-migration.json`:
    ///   - marker present -> never migrate again (even if the old dir reappeared);
    ///   - no source -> record a "no-source" marker so a later official dir is not imported;
    ///   - source has no oh-my-dsh data (official dsh only) -> record "no-oh-my-dsh", never move it;
    ///   - source only -> rename the whole home (fast, same volume);
    ///   - source + target -> move only missing top-level entries, never overwrite; conflicts stay in the source.
    static func migrateIsolatedHome(from: String, to: String, appVersion: String? = nil, at: Date = Date()) -> HomeMoveResult {
        let fm = FileManager.default
        if from.isEmpty || to.isEmpty || URL(fileURLWithPath: from).standardizedFileURL == URL(fileURLWithPath: to).standardizedFileURL {
            return HomeMoveResult(moved: false, reason: "invalid", from: from, to: to, backup: nil, guide: nil)
        }
        if let prior = readHomeMigrationMarker(home: to) {
            let priorFrom = (prior["from"] as? String) ?? from
            return HomeMoveResult(moved: false, reason: "already-migrated", from: priorFrom, to: to, backup: nil, guide: nil)
        }
        let iso = ISO8601DateFormatter().string(from: at)
        let base: [String: Any] = [
            "version": 1, "from": from, "to": to, "at": iso, "appVersion": appVersion ?? "",
        ]

        if !fm.fileExists(atPath: from) {
            var rec = base
            rec["migrated"] = false
            rec["reason"] = "no-source"
            rec["moved"] = [String]()
            rec["conflicts"] = [String]()
            writeHomeMigrationMarker(home: to, record: rec)
            return HomeMoveResult(moved: false, reason: "no-source", from: from, to: to, backup: nil, guide: nil)
        }
        // A home used only by the official `dsh` must NOT be moved: keep it
        // untouched and record the decision so this check never runs again.
        if !hasOhMyDshData(home: from) {
            var rec = base
            rec["migrated"] = false
            rec["reason"] = "no-oh-my-dsh"
            rec["moved"] = [String]()
            rec["conflicts"] = [String]()
            writeHomeMigrationMarker(home: to, record: rec)
            return HomeMoveResult(moved: false, reason: "no-oh-my-dsh", from: from, to: to, backup: nil, guide: nil)
        }

        var moved: [String] = []
        var conflicts: [String] = []
        do {
            if !fm.fileExists(atPath: to) {
                try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try fm.moveItem(atPath: from, toPath: to)
                moved.append((from as NSString).lastPathComponent)
                var rec = base
                rec["migrated"] = true
                rec["reason"] = "migrated"
                rec["moved"] = moved
                rec["conflicts"] = conflicts
                writeHomeMigrationMarker(home: to, record: rec)
                let guide = homeMigrationGuidePath(home: to)
                do {
                    try fm.createDirectory(atPath: (guide as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try renderHomeMigrationGuide(from: from, to: to, at: at, appVersion: appVersion)
                        .write(toFile: guide, atomically: true, encoding: .utf8)
                } catch { /* best effort */ }
                return HomeMoveResult(moved: true, reason: "migrated", from: from, to: to, backup: nil, guide: guide)
            }

            // Target already exists without a marker (e.g. an early/failed run):
            // merge missing top-level entries only; never overwrite target data.
            for name in try fm.contentsOfDirectory(atPath: from) {
                let src = join(from, name)
                let dest = join(to, name)
                if fm.fileExists(atPath: dest) { conflicts.append(name); continue }
                try fm.moveItem(atPath: src, toPath: dest)
                moved.append(name)
            }
            let reason = conflicts.isEmpty ? "merged" : "merged-with-conflicts"
            var rec = base
            rec["migrated"] = !moved.isEmpty
            rec["reason"] = reason
            rec["moved"] = moved
            rec["conflicts"] = conflicts
            writeHomeMigrationMarker(home: to, record: rec)
            var guide: String?
            if !moved.isEmpty {
                let path = homeMigrationGuidePath(home: to)
                do {
                    try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try renderHomeMigrationGuide(from: from, to: to, at: at, appVersion: appVersion)
                        .write(toFile: path, atomically: true, encoding: .utf8)
                    guide = path
                } catch { /* best effort */ }
            }
            return HomeMoveResult(moved: !moved.isEmpty, reason: reason, from: from, to: to, backup: nil, guide: guide)
        } catch {
            return HomeMoveResult(moved: false, reason: "failed", from: from, to: to, backup: nil, guide: nil)
        }
    }

    /// Restore the isolated home back to the official default. An existing
    /// official directory is kept as a timestamped backup (never overwritten);
    /// a failed rename restores that backup in place.
    static func restoreIsolatedHome(appHome: String, official: String, at: Date = Date()) -> HomeMoveResult {
        let fm = FileManager.default
        if appHome.isEmpty || official.isEmpty || URL(fileURLWithPath: appHome).standardizedFileURL == URL(fileURLWithPath: official).standardizedFileURL {
            return HomeMoveResult(moved: false, reason: "invalid", from: appHome, to: official, backup: nil, guide: nil)
        }
        if !fm.fileExists(atPath: appHome) {
            return HomeMoveResult(moved: false, reason: "no-source", from: appHome, to: official, backup: nil, guide: nil)
        }
        var backup: String?
        do {
            if fm.fileExists(atPath: official) {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyyMMdd-HHmmss"
                var candidate = official + ".oh-my-dsh-backup-" + f.string(from: at)
                var n = 1
                while fm.fileExists(atPath: candidate) {
                    candidate = official + ".oh-my-dsh-backup-" + f.string(from: at) + "-\(n)"
                    n += 1
                }
                try fm.moveItem(atPath: official, toPath: candidate)
                backup = candidate
            }
            try fm.createDirectory(atPath: (official as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.moveItem(atPath: appHome, toPath: official)
        } catch {
            if let b = backup, !fm.fileExists(atPath: official), fm.fileExists(atPath: b) {
                try? fm.moveItem(atPath: b, toPath: official)
            }
            return HomeMoveResult(moved: false, reason: "failed", from: appHome, to: official, backup: nil, guide: nil)
        }
        // The isolated-home decision marker is meaningless in official mode.
        try? fm.removeItem(atPath: homeMigrationMarkerPath(home: official))
        return HomeMoveResult(moved: true, reason: "restored", from: appHome, to: official, backup: backup, guide: nil)
    }

    /// Legacy $DSH_HOME-root entries -> new shell-root entries. Same order and
    /// semantics as core/lib/shell-paths.js: browser before browser-dev so a home
    /// with both keeps the canonical profile, and a target is never overwritten.
    private static let legacyMoves: [(String, String)] = [
        ("shell", "shell"),
        ("browser", "browser"),
        ("browser-dev", "browser"),
        ("repo-wiki", "repo-wiki"),
        ("channel-runtime", "channel-runtime"),
        ("channels", "channels"),
        ("tokens", "tokens"),
        ("gh-token", "gh-token"),
        ("browser-api.port", "browser-api.port"),
        ("shell-api.port", "shell-api.port"),
    ]

    /// One-time, idempotent move of legacy $DSH_HOME-root shell data into
    /// $DSH_HOME/oh-my-dsh/. Never overwrites an existing target; a failed move
    /// leaves the source in place. Returns "old -> new" names moved (for logging).
    @discardableResult
    static func migrateLegacyLayout(home explicit: String? = nil, appVersion: String? = nil) -> [String] {
        let h = explicit ?? home()
        let fm = FileManager.default
        var moved: [String] = []
        for (oldName, newName) in legacyMoves {
            let from = join(h, oldName)
            guard fm.fileExists(atPath: from) else { continue }
            let to = join(root(home: h), newName)
            if fm.fileExists(atPath: to) { continue }   // never overwrite
            do {
                try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent,
                                       withIntermediateDirectories: true)
                try fm.moveItem(atPath: from, toPath: to)
                moved.append(oldName + " -> " + newName)
            } catch {
                // cross-device or permissions: keep the source, retry next launch
            }
        }
        writeRollbackGuide(root: root(home: h), moved: moved, appVersion: appVersion)
        return moved
    }

    static func rollbackGuidePath(home explicit: String? = nil) -> String {
        join(root(home: explicit), rollbackFileName)
    }

    /// Plain-text (bilingual) rollback note for a human.
    static func renderRollbackGuide(moved: [String], at: Date = Date(), appVersion: String? = nil) -> String {
        let iso = ISO8601DateFormatter().string(from: at)
        let ver = appVersion.map { "`\($0)`" } ?? "（未知）"
        let movedList = moved.isEmpty
            ? "  - （无：本机此前已完成迁移）"
            : moved.map { "  - `\($0)`" }.joined(separator: "\n")
        return [
            "# oh-my-dsh 壳层数据目录迁移 / 回退说明",
            "",
            "生成时间：`\(iso)`　App 版本：\(ver)",
            "",
            "oh-my-dsh 已把**壳层自己的工作数据**从 `$DSH_HOME` 根目录收敛到 `$DSH_HOME/oh-my-dsh/` 下",
            "（与 `projects/` 并列）。dsh 自有的 `sessions/`、`storages/`、`settings.yaml` 以及",
            "上游契约路径 `$DSH_HOME/skills/` **未改动**。迁移是同卷 `rename`：数据未复制、未丢失。",
            "",
            "本次实际迁移：",
            movedList,
            "",
            "## 回退到只认旧根目录的旧版 App",
            "",
            "1. 退出 oh-my-dsh；",
            "2. 在终端执行（默认 `$DSH_HOME=~/.oh-my-dsh`）：",
            "",
            "```bash",
            "H=\"${DSH_HOME:-$HOME/.oh-my-dsh}\"",
            "for n in shell browser repo-wiki channel-runtime channels tokens gh-token browser-api.port shell-api.port; do",
            "  [ -e \"$H/$n\" ] && continue            # 目标已存在，跳过（不覆盖）",
            "  [ -e \"$H/oh-my-dsh/$n\" ] && mv \"$H/oh-my-dsh/$n\" \"$H/$n\"",
            "done",
            "# 开发版（DSH_DEV_BUILD）旧路径是 browser-dev 而非 browser：",
            "# [ -e \"$H/browser-dev\" ] || { [ -e \"$H/browser\" ] && mv \"$H/browser\" \"$H/browser-dev\"; }",
            "```",
            "",
            "3. 重新打开旧版 App。",
            "",
            "说明：反向移动前请先退出 App；重新升级到新版会再次自动归位。此文件由壳层迁移时生成，可安全删除。",
            "",
            "---",
            "",
            "# oh-my-dsh shell data directory migration / rollback",
            "",
            "The shell moved its own work data from the `$DSH_HOME` root into `$DSH_HOME/oh-my-dsh/`",
            "(next to `projects/`). dsh's own `sessions/`, `storages/`, `settings.yaml` and the upstream",
            "contract path `$DSH_HOME/skills/` are untouched. It was a same-volume rename: nothing was",
            "copied or lost.",
            "",
            "To roll back to an older app that only reads the root paths: quit oh-my-dsh, run the bash",
            "loop above, then relaunch the older app. Re-upgrading to a newer version moves the data back",
            "automatically. This file is generated by the shell and can be deleted safely.",
            "",
        ].joined(separator: "\n")
    }

    /// Write the rollback note; keep the first record when nothing new was moved.
    @discardableResult
    static func writeRollbackGuide(root: String, moved: [String], appVersion: String? = nil) -> String {
        let file = join(root, rollbackFileName)
        if moved.isEmpty && FileManager.default.fileExists(atPath: file) { return file }
        do {
            try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
            try renderRollbackGuide(moved: moved, appVersion: appVersion)
                .write(toFile: file, atomically: true, encoding: .utf8)
        } catch { /* best effort */ }
        return file
    }

    /// Dev-only: the pre-isolation shared CEF profile (~/.dsh/browser-dev) moved
    /// into the isolated dev home's unified browser dir. Idempotent; skips when a
    /// target already exists so it never clobbers the dev home's own data.
    @discardableResult
    static func migrateLegacyDevBrowserProfile(sharedHome: String, devHome: String) -> Bool {
        let fm = FileManager.default
        let legacy = join(sharedHome, "browser-dev")
        guard fm.fileExists(atPath: legacy) else { return false }
        let dest = browserDir(home: devHome)
        guard !fm.fileExists(atPath: dest) else { return false }
        do {
            try fm.createDirectory(atPath: root(home: devHome), withIntermediateDirectories: true)
            try fm.moveItem(atPath: legacy, toPath: dest)
            return true
        } catch { return false }
    }
}
