// Headless tests for ShellConfig (platforms/macos/src/ShellConfig.swift):
// the legacy UserDefaults merge that keeps pre-1.14 settings from being lost
// when the shell moved them into $DSH_HOME/shell/config.json.
//
// Compiled together with a local AppLog/CoreBridge stub (no app, no core CLI).

import Foundation

var failures = 0
var passed = 0

func check(_ cond: Bool, _ name: String, _ detail: String = "") {
    if cond { passed += 1; print("PASS \(name)") }
    else { failures += 1; print("FAIL \(name) \(detail)") }
}

func eq<T: Equatable>(_ a: T, _ b: T, _ name: String) {
    check(a == b, name, "expected \(b), got \(a)")
}

// MARK: - helpers

/// 每个用例一个全新的 DSH_HOME（ShellConfig 按 DSH_HOME 解析文件路径）。
func freshHome(_ tag: String) -> String {
    let dir = NSTemporaryDirectory() + "shell-config-test-" + tag + "-\(getpid())"
    try? FileManager.default.removeItem(atPath: dir)
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    setenv("DSH_HOME", dir, 1)
    return dir
}

func configPath(_ home: String) -> String { home + "/oh-my-dsh/shell/config.json" }

func json(_ home: String) -> [String: Any] {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath(home))),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return obj
}

func clearLegacyDefaults(_ keys: [String]) {
    for k in keys { UserDefaults.standard.removeObject(forKey: k) }
}

// MARK: - tests

/// 1.13 及以前存在的 UserDefaults 值在 1.14 迁移后必须还在（这正是
/// browserRenderMode=windowed 丢失、浏览器面板变空白的那次事故）。
func testLegacyUserDefaultsAreMigrated() {
    let home = freshHome("migrate")
    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
    UserDefaults.standard.set("windowed", forKey: "browserRenderMode")
    UserDefaults.standard.set("zh", forKey: "appLanguage")
    UserDefaults.standard.set(907.0, forKey: "previewPanelWidth")
    let list = try! JSONSerialization.data(withJSONObject: [["id": "c1", "platform": "dingtalk"]])
    UserDefaults.standard.set(list, forKey: "channel.global.list")
    UserDefaults.standard.synchronize()

    // 第一次读触发迁移。
    eq(ShellConfig.shared.string(forKey: "browserRenderMode"), "windowed",
       "migrate: browserRenderMode survives the move to config.json")
    eq(ShellConfig.shared.string(forKey: "appLanguage"), "zh", "migrate: appLanguage")
    eq(Int(ShellConfig.shared.double(forKey: "previewPanelWidth")), 907, "migrate: previewPanelWidth")
    eq((ShellConfig.shared.array(forKey: "channel.global.list")?.count) ?? 0, 1,
       "migrate: channel list data decoded to JSON")

    let onDisk = json(home)
    eq(onDisk["browserRenderMode"] as? String, "windowed", "migrate: persisted to config.json")
    check(onDisk["legacyUserDefaultsMigratedAt"] != nil, "migrate: marker recorded (single shot)")

    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
}

/// 迁移只做一次：之后用户（或旧版 App）再改 UserDefaults 不再覆盖 config.json。
func testMigrationRunsOnce() {
    let home = freshHome("once")
    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
    UserDefaults.standard.set("windowed", forKey: "browserRenderMode")
    UserDefaults.standard.synchronize()
    eq(ShellConfig.shared.string(forKey: "browserRenderMode"), "windowed", "once: first read migrates")

    UserDefaults.standard.set("osr", forKey: "browserRenderMode")
    UserDefaults.standard.synchronize()
    eq(ShellConfig.shared.string(forKey: "browserRenderMode"), "windowed",
       "once: later UserDefaults writes do not re-migrate")
    eq(json(home)["browserRenderMode"] as? String, "windowed", "once: config.json unchanged")

    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
}

/// config.json 里已有值 → 以它为准（用户在新版里改过的设置不被旧值回滚）。
func testExistingConfigWins() {
    let home = freshHome("existing")
    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
    try? FileManager.default.createDirectory(atPath: home + "/oh-my-dsh/shell", withIntermediateDirectories: true)
    try? Data("{\"browserRenderMode\": \"osr\"}".utf8).write(to: URL(fileURLWithPath: configPath(home)))
    UserDefaults.standard.set("windowed", forKey: "browserRenderMode")
    UserDefaults.standard.synchronize()

    eq(ShellConfig.shared.string(forKey: "browserRenderMode"), "osr", "existing: config.json wins over UserDefaults")
    eq(json(home)["browserRenderMode"] as? String, "osr", "existing: not overwritten on disk")

    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
}

/// 迁移不会把无关键（AppleLanguages 等）搬进 config.json。
func testOnlyOwnedKeysAreMigrated() {
    let home = freshHome("owned")
    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
    UserDefaults.standard.set(["en-US"], forKey: "AppleLanguages")
    UserDefaults.standard.set("secret", forKey: "someUnrelatedKey")
    UserDefaults.standard.synchronize()
    _ = ShellConfig.shared.string(forKey: "appTheme")   // 触发加载/迁移
    let onDisk = json(home)
    check(onDisk["someUnrelatedKey"] == nil, "owned: unrelated key not migrated")
    check(onDisk["AppleLanguages"] == nil, "owned: AppleLanguages not migrated")

    UserDefaults.standard.removeObject(forKey: "AppleLanguages")
    clearLegacyDefaults(ShellConfig.legacyUserDefaultsKeys)
}

/// 独立 dsh 主目录：默认 ~/.oh-my-dsh；迁移由 home-migration.json 标记决策（标记存在即不再迁移）。
func testIsolatedHomeDefaultsAndMigration() {
    let prev = ProcessInfo.processInfo.environment["DSH_HOME"]
    unsetenv("DSH_HOME")
    let defaultHome = ShellPaths.home()
    check(defaultHome.hasSuffix("/.oh-my-dsh"), "home isolation: default is ~/.oh-my-dsh", defaultHome)
    check(ShellPaths.officialHome().hasSuffix("/.dsh"), "home isolation: official is ~/.dsh")
    check(ShellPaths.defaultAppHome(dev: true).hasSuffix("/.oh-my-dsh-dev"), "home isolation: dev is ~/.oh-my-dsh-dev")
    if let prev = prev { setenv("DSH_HOME", prev, 1) }

    let base = NSTemporaryDirectory() + "home-isolation-test-\(getpid())"
    let from = base + "/.dsh"
    let to = base + "/.oh-my-dsh"
    try? FileManager.default.removeItem(atPath: base)
    try? FileManager.default.createDirectory(atPath: from + "/oh-my-dsh", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: from + "/sessions", withIntermediateDirectories: true)
    try? Data("x: 1".utf8).write(to: URL(fileURLWithPath: from + "/settings.yaml"))
    try? Data("{}".utf8).write(to: URL(fileURLWithPath: from + "/sessions/s.json"))

    let moved = ShellPaths.migrateIsolatedHome(from: from, to: to, appVersion: "9.9.9")
    check(moved.moved && moved.reason == "migrated", "home isolation: migration moves the whole home")
    check(!FileManager.default.fileExists(atPath: from), "home isolation: source gone after move")
    check(FileManager.default.fileExists(atPath: to + "/sessions/s.json"), "home isolation: nested data moved")
    let guide = to + "/oh-my-dsh/HOME-MIGRATION.md"
    check(FileManager.default.fileExists(atPath: guide), "home isolation: restore guide written")
    let marker = ShellPaths.readHomeMigrationMarker(home: to)
    check((marker?["migrated"] as? Bool) == true && (marker?["reason"] as? String) == "migrated",
          "home isolation: marker records the migration")
    let again = ShellPaths.migrateIsolatedHome(from: from, to: to)
    check(!again.moved && again.reason == "already-migrated", "home isolation: marker makes the second run a no-op")

    // 标记存在后，即使官方目录又被重新创建，也不再导入/覆盖。
    try? FileManager.default.createDirectory(atPath: from, withIntermediateDirectories: true)
    try? Data("official".utf8).write(to: URL(fileURLWithPath: from + "/official.txt"))
    try? Data("isolated".utf8).write(to: URL(fileURLWithPath: to + "/isolated.txt"))
    let blocked = ShellPaths.migrateIsolatedHome(from: from, to: to)
    check(!blocked.moved && blocked.reason == "already-migrated", "home isolation: marker skips a reappeared official home")
    eq(try? String(contentsOfFile: from + "/official.txt", encoding: .utf8), "official", "home isolation: source kept")
    eq(try? String(contentsOfFile: to + "/isolated.txt", encoding: .utf8), "isolated", "home isolation: target kept")

    // 还原：已存在的官方目录先备份，再把独立目录迁回；标记随还原清除。
    let restored = ShellPaths.restoreIsolatedHome(appHome: to, official: from)
    check(restored.moved, "home isolation: restore moves the isolated home back")
    check(restored.backup != nil && FileManager.default.fileExists(atPath: restored.backup!), "home isolation: existing official kept as backup")
    check(!FileManager.default.fileExists(atPath: to), "home isolation: isolated home gone after restore")
    check(FileManager.default.fileExists(atPath: from + "/isolated.txt"), "home isolation: isolated data is now official")
    eq(try? String(contentsOfFile: restored.backup! + "/official.txt", encoding: .utf8), "official", "home isolation: backup has old official data")
    check(ShellPaths.readHomeMigrationMarker(home: from) == nil, "home isolation: restore clears the isolation marker")
    let missing = ShellPaths.restoreIsolatedHome(appHome: to, official: from)
    check(!missing.moved && missing.reason == "no-source", "home isolation: restore without isolated home is a no-op")

    // 目标已存在但没有标记：只合并缺失的顶层条目，冲突不动目标。
    let base2 = NSTemporaryDirectory() + "home-merge-test-\(getpid())"
    let from2 = base2 + "/.dsh"
    let to2 = base2 + "/.oh-my-dsh"
    try? FileManager.default.removeItem(atPath: base2)
    try? FileManager.default.createDirectory(atPath: from2 + "/oh-my-dsh", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: from2 + "/sessions", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: from2 + "/settings", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: to2 + "/settings", withIntermediateDirectories: true)
    try? Data("old".utf8).write(to: URL(fileURLWithPath: from2 + "/sessions/s.json"))
    try? Data("old".utf8).write(to: URL(fileURLWithPath: from2 + "/settings/old.txt"))
    try? Data("new".utf8).write(to: URL(fileURLWithPath: to2 + "/settings/new.txt"))
    let merged = ShellPaths.migrateIsolatedHome(from: from2, to: to2)
    check(merged.moved && merged.reason == "merged-with-conflicts", "home isolation: merge without marker")
    check(FileManager.default.fileExists(atPath: to2 + "/sessions/s.json"), "home isolation: missing entry moved")
    check(!FileManager.default.fileExists(atPath: from2 + "/sessions"), "home isolation: merged source entry gone")
    check(FileManager.default.fileExists(atPath: from2 + "/settings/old.txt"), "home isolation: conflicting source kept")
    eq(try? String(contentsOfFile: to2 + "/settings/new.txt", encoding: .utf8), "new", "home isolation: conflicting target kept")
    let mergedMarker = ShellPaths.readHomeMigrationMarker(home: to2)
    eq(mergedMarker?["reason"] as? String, "merged-with-conflicts", "home isolation: merge marker written")
    check(ShellPaths.migrateIsolatedHome(from: from2, to: to2).reason == "already-migrated", "home isolation: merge is one-time")

    // 无源也落标记：之后终端官方 dsh 新建的目录不会被意外导入。
    let base3 = NSTemporaryDirectory() + "home-fresh-test-\(getpid())"
    let from3 = base3 + "/.dsh"
    let to3 = base3 + "/.oh-my-dsh"
    try? FileManager.default.removeItem(atPath: base3)
    let fresh = ShellPaths.migrateIsolatedHome(from: from3, to: to3)
    check(!fresh.moved && fresh.reason == "no-source", "home isolation: fresh install has no source")
    try? FileManager.default.createDirectory(atPath: from3, withIntermediateDirectories: true)
    try? Data("later".utf8).write(to: URL(fileURLWithPath: from3 + "/later.txt"))
    check(ShellPaths.migrateIsolatedHome(from: from3, to: to3).reason == "already-migrated",
          "home isolation: no-source marker blocks a later import")
    check(!FileManager.default.fileExists(atPath: to3 + "/later.txt"), "home isolation: later official data not imported")

    // 只用过官方 dsh（没有 oh-my-dsh 目录）的 home 绝不迁移。
    let base4 = NSTemporaryDirectory() + "home-official-test-\(getpid())"
    let from4 = base4 + "/.dsh"
    let to4 = base4 + "/.oh-my-dsh"
    try? FileManager.default.removeItem(atPath: base4)
    try? FileManager.default.createDirectory(atPath: from4 + "/sessions", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: from4 + "/storages", withIntermediateDirectories: true)
    try? Data("official".utf8).write(to: URL(fileURLWithPath: from4 + "/sessions/s.json"))
    let officialOnly = ShellPaths.migrateIsolatedHome(from: from4, to: to4)
    check(!officialOnly.moved && officialOnly.reason == "no-oh-my-dsh", "home isolation: official-only home is not migrated")
    check(FileManager.default.fileExists(atPath: from4 + "/sessions/s.json"), "home isolation: official-only data stays")
    check(!FileManager.default.fileExists(atPath: to4 + "/sessions"), "home isolation: official-only data not imported")
    eq(ShellPaths.readHomeMigrationMarker(home: to4)?["reason"] as? String, "no-oh-my-dsh", "home isolation: no-oh-my-dsh marker")
    check(ShellPaths.migrateIsolatedHome(from: from4, to: to4).reason == "already-migrated", "home isolation: official-only decision is one-time")

    try? FileManager.default.removeItem(atPath: base)
    try? FileManager.default.removeItem(atPath: base2)
    try? FileManager.default.removeItem(atPath: base3)
    try? FileManager.default.removeItem(atPath: base4)
}
testLegacyUserDefaultsAreMigrated()
testMigrationRunsOnce()
testExistingConfigWins()
testOnlyOwnedKeysAreMigrated()
testIsolatedHomeDefaultsAndMigration()

print("== shell-config tests: \(passed) passed, \(failures) failed")
if failures > 0 { exit(1) }