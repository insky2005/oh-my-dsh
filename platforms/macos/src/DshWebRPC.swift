import Foundation

// MARK: - Native dsh web RPC (both API generations)
//
// The panels' native clients (WikiRPC, IssueRunner, DSHSessionRPC) used to speak
// only the dsh <= 0.1.1 wire shape: POST /api/<dot.method> with the request args
// as the payload and no authentication. dsh >= 0.1.2 changed both halves:
//
//   * /api is fenced by a browser cookie minted from the per-instance launch
//     token: GET /?token=<token> -> 303 + Set-Cookie dsh-auth-*;
//   * endpoints moved to slash paths and wrap their args in
//     payload.args.<request|_request> (the field name differs per endpoint).
//
// call() hides the difference: it tries the modern endpoint first and falls back
// to the legacy method when the running server does not know it, remembering the
// decision per (port, endpoint) — a server may serve session/list but not
// workspace/list, so this is not a per-server switch.
//
// The cookie is handled by URLSession's own (ephemeral) cookie store: visiting
// the advertised token URL once is enough for every later /api request on the
// same session. WebView cookies are NOT visible here (WKWebView keeps them in
// its own data store), which is why the token is passed in explicitly.
//
// Docs: docs/process/dsh-version-impact.md (R1), docs/plans/dsh-012rc1-compat-audit.md.

enum DshWebRPC {

    /// One logical call on both surfaces.
    struct Endpoint {
        let modern: String
        let legacy: String
        let field: String
        init(_ modern: String, _ legacy: String, field: String = "request") {
            self.modern = modern
            self.legacy = legacy
            self.field = field
        }
    }

    static let sessionList = Endpoint("session/list", "session.list", field: "_request")
    static let sessionCreate = Endpoint("session/create", "session.create")
    static let sessionRename = Endpoint("session/rename", "session.rename")
    static let sessionPrompt = Endpoint("session/prompt", "session.prompt")
    static let sessionCancel = Endpoint("session/cancel", "session.cancel")
    /// Removed on dsh >= 0.1.2 (served as a workspace/follow stream there), so the
    /// modern attempt is expected to fail and callers fall back to the persisted
    /// store (see DshWorkspaceStore).
    static let workspaceList = Endpoint("workspace/list", "workspace.list", field: "_request")
    /// dsh >= 0.1.2: register (or resolve) a workspace over an existing directory.
    /// `workspace/create { request: { path } }` -> `{workspace:{workspaceId,…},created}`.
    /// Idempotent — an already-registered path returns the existing workspace
    /// (`created:false`), and the verb carries no capability gate (only
    /// `directoryPicker/*` does). See docs/design/panels/projects-panel-design.md §4.2 / C10a.
    static let workspaceCreate = Endpoint("workspace/create", "workspace.create")

    /// Launch token from the URL dsh web advertises (nil on dsh <= 0.1.1).
    /// ServerManager sets it once dsh web is up; never logged.
    static var token: String?

    /// Single HTTP seam — tests inject a fake to exercise the fallback logic.
    static var perform: (URLRequest) -> (status: Int, body: Data?) = { request in
        DshWebRPCTransport.shared.perform(request)
    }

    /// Why the most recent call returned nil, in one line, for a log.
    ///
    /// The panels can only report "it failed", and a failed native RPC used to be
    /// indistinguishable from a rejected payload: 401 (no cookie), the modern
    /// endpoint missing, a business error (workspace/not-found), or a transport
    /// error all ended as nil. One log line turns that into an answer.
    private static var lastFailureStorage: String?

    static var lastFailure: String? { lock.lock_run { lastFailureStorage } }

    private static func noteFailure(_ reason: String) {
        lock.lock_run { lastFailureStorage = reason }
    }

    private static var authenticatedPorts: Set<Int> = []
    /// "port:modern endpoint" -> server speaks it (nil = not decided yet).
    private static var surface: [String: Bool] = [:]
    private static let lock = NSLock()

    /**
     * Run one RPC and return its `result.value` (nil when the call failed).
     * `modernExtras` are merged into the request only on the dsh >= 0.1.2 surface
     * (e.g. the requestId session/prompt now requires).
     */
    static func call(_ endpoint: Endpoint, _ payload: [String: Any], port: Int,
                     timeout: TimeInterval = 6,
                     modernExtras: [String: Any] = [:]) -> [String: Any]? {
        let key = "\(port):\(endpoint.modern)"
        let known = lock.lock_run { surface[key] }
        var modernWhy: String?
        if known != false {
            var args = payload
            for (k, v) in modernExtras { args[k] = v }
            let modern = post(method: endpoint.modern, payload: ["args": [endpoint.field: args]],
                              port: port, timeout: timeout)
            if let value = modernValue(modern.json) {
                lock.lock_run { surface[key] = true }
                noteFailure("")      // a later failure must not inherit this one's story
                return value
            }
            modernWhy = describe(modern, method: endpoint.modern, token: token)
            // Only a genuinely ABSENT endpoint (404/405) means this server wants
            // the legacy dot method. Pinning on anything else was a trap: one
            // transient failure (401 while the launch token is still being
            // exchanged, a timeout on a busy server, a business error) disabled
            // the slash endpoint for the whole process — and on dsh >= 0.1.2 every
            // later call then fell through to <dot.method>, which it does not
            // serve, so the feature stayed dead until the app was restarted.
            if modern.status == 404 || modern.status == 405 {
                lock.lock_run { surface[key] = false }
            }
        }
        let legacy = post(method: endpoint.legacy, payload: payload, port: port, timeout: timeout)
        if let value = legacyValue(legacy.json) {
            noteFailure("")
            return value
        }
        let legacyWhy = describe(legacy, method: endpoint.legacy, token: token)
        noteFailure([modernWhy, "legacy " + legacyWhy].compactMap { $0 }.joined(separator: "; "))
        return nil
    }

    /// One line about a failed POST — status, the server's error code/message when
    /// it sent one, and the auth state that explains a 401.
    private static func describe(_ res: (status: Int, json: [String: Any]?),
                                 method: String, token: String?) -> String {
        var parts = ["\(method) HTTP \(res.status)"]
        if let error = (res.json?["result"] as? [String: Any])?["error"] as? [String: Any] {
            if let code = error["code"] as? String { parts.append(code) }
            if let message = error["message"] as? String { parts.append(message) }
        }
        if res.status == 401, token == nil || token?.isEmpty == true {
            parts.append("no launch token — a token-fenced /api can never authenticate")
        }
        return parts.joined(separator: " ")
    }

    /// The client-request envelope (pure — unit tested).
    static func envelope(method: String, payload: [String: Any], rpcId: String = UUID().uuidString) -> [String: Any] {
        ["type": "client-request", "rpcId": rpcId, "method": method, "payload": payload]
    }

    /// A usable dsh >= 0.1.2 answer: ok AND a value (parsers answer 404/ok:false).
    static func modernValue(_ json: [String: Any]?) -> [String: Any]? {
        guard let result = json?["result"] as? [String: Any],
              (result["ok"] as? Bool) == true,
              let value = result["value"] as? [String: Any] else { return nil }
        return value
    }

    /// A usable dsh <= 0.1.1 answer (some legacy methods answer ok with no value).
    static func legacyValue(_ json: [String: Any]?) -> [String: Any]? {
        guard let result = json?["result"] as? [String: Any],
              (result["ok"] as? Bool) == true else { return nil }
        return (result["value"] as? [String: Any]) ?? [:]
    }

    private static func post(method: String, payload: [String: Any], port: Int,
                             timeout: TimeInterval) -> (status: Int, json: [String: Any]?) {
        authenticate(port: port, timeout: timeout)
        var res = send(method: method, payload: payload, port: port, timeout: timeout)
        if res.status == 401, let token = token, !token.isEmpty {
            // Cookie outlived the dsh web process that minted it — re-exchange once.
            markUnauthenticated(port)
            authenticate(port: port, timeout: timeout)
            res = send(method: method, payload: payload, port: port, timeout: timeout)
        }
        guard let body = res.body else { return (res.status, nil) }
        return (res.status, (try? JSONSerialization.jsonObject(with: body)) as? [String: Any])
    }

    private static func send(method: String, payload: [String: Any], port: Int,
                             timeout: TimeInterval) -> (status: Int, body: Data?) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/\(method)") else { return (-1, nil) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: envelope(method: method, payload: payload))
        return perform(request)
    }

    /// Visit the advertised token URL once per port so the cookie lands in the
    /// transport's cookie store (dsh >= 0.1.2). Older dsh needs no cookie.
    static func authenticate(port: Int, timeout: TimeInterval = 6) {
        if lock.lock_run({ authenticatedPorts.contains(port) }) { return }
        guard let token = token, !token.isEmpty,
              let url = URL(string: "http://127.0.0.1:\(port)/?token=\(token)") else { return }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        // Remember the port only when the exchange actually answered: a timed-out
        // GET stores no cookie, and marking it anyway left every later call on
        // that port answering 401 forever.
        let res = perform(request)
        guard res.status == 200 || res.status == 302 || res.status == 303 else { return }
        _ = lock.lock_run { authenticatedPorts.insert(port) }
    }

    private static func markUnauthenticated(_ port: Int) {
        lock.lock_run { authenticatedPorts.remove(port) }
    }

    /// Test hook: forget cached surface decisions / auth state.
    static func resetForTests() {
        lock.lock_run {
            authenticatedPorts.removeAll()
            surface.removeAll()
        }
    }
}

/// A dedicated URLSession for native dsh RPC. Its cookie store is separate from
/// the WKWebView's (and from any other URLSession), ephemeral and in-memory, so
/// the exchanged dsh-auth-* cookie never leaks to unrelated requests.
final class DshWebRPCTransport {
    static let shared = DshWebRPCTransport()
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    func perform(_ request: URLRequest) -> (status: Int, body: Data?) {
        let semaphore = DispatchSemaphore(value: 0)
        var status = -1
        var body: Data?
        let task = session.dataTask(with: request) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? -1
            body = data
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + (request.timeoutInterval + 2))
        return (status, body)
    }
}

// MARK: - Workspace list

/// The dsh workspaces of a server: the live RPC when that server still serves it
/// (dsh <= 0.1.1), otherwise the store dsh persists at
/// `$DSH_HOME/storages/workspace.json` (dsh >= 0.1.2 has no workspace.list).
/// Mirrors core/lib/workspace-store.js so shell and core agree on the fallback.
enum DshWorkspaceStore {

    /// dsh data home (env DSH_HOME or ~/.oh-my-dsh).
    static func dataHome() -> String {
        if let h = ProcessInfo.processInfo.environment["DSH_HOME"],
           !h.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return h.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (NSHomeDirectory() as NSString).appendingPathComponent(".oh-my-dsh")
    }

    /// The domain this reader understands (dsh-workspace/lib/invariant.js:
    /// `defineDomain({ name: "workspace", version: 2, … })`). The persisted layout is
    /// PRIVATE to dsh — it may rename fields, move the file or bump this version
    /// without notice — so a mismatch is reported rather than silently returning [].
    static let supportedDomainName = "workspace"
    static let supportedDomainVersion = 2

    /// Outcome of reading the persisted store (items are best-effort even when the
    /// layout is not the one we know).
    struct StoreRead {
        var items: [[String: Any]]
        var reason: String            // ok | missing | unreadable | unexpected | version
        var name: String?
        var version: Int?
        var file: String

        /// Line to log, or nil when there is nothing to report.
        var diagnostic: String? {
            switch reason {
            case "ok", "missing":
                return nil
            case "version":
                return "persisted workspace store \(file) is domain \(name ?? "?") v\(version.map(String.init) ?? "?")"
                    + ", this build understands v\(DshWorkspaceStore.supportedDomainVersion)"
                    + (items.isEmpty ? " — cannot read it" : " — read best-effort")
            case "unexpected":
                return "persisted workspace store \(file) has an unexpected shape (no tables.workspaces / domain name)"
            default:
                return "persisted workspace store \(file) could not be read (\(reason))"
            }
        }
    }

    /// Workspaces persisted by dsh, in dsh web's own order (`global.workspaceIds`).
    /// Each item mirrors the old workspace.list shape:
    /// `{workspaceId, path, title, sessionIds, createdAt, updatedAt}`.
    static func readStore(dshHome: String? = nil) -> StoreRead {
        let home = dshHome ?? dataHome()
        let file = (home as NSString).appendingPathComponent("storages/workspace.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)) else {
            return StoreRead(items: [], reason: FileManager.default.fileExists(atPath: file) ? "unreadable" : "missing", file: file)
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return StoreRead(items: [], reason: "unreadable", file: file)
        }
        let unit = json["unit"] as? [String: Any]
        let name = unit?["name"] as? String
        let version = unit?["version"] as? Int
        guard let tables = json["tables"] as? [String: Any],
              let workspaces = tables["workspaces"] as? [String: Any] else {
            return StoreRead(items: [], reason: "unexpected", name: name, version: version, file: file)
        }
        let order = (json["global"] as? [String: Any])?["workspaceIds"] as? [String] ?? []
        let ids = order.filter { workspaces[$0] != nil }
            + workspaces.keys.filter { !order.contains($0) }.sorted()
        var items: [[String: Any]] = []
        for id in ids {
            guard let ws = workspaces[id] as? [String: Any],
                  let path = ws["path"] as? String, !path.isEmpty else { continue }
            var item: [String: Any] = [
                "workspaceId": id,
                "path": path,
                "title": (ws["title"] as? String) ?? "",
                "sessionIds": (ws["sessionIds"] as? [String]) ?? [],
            ]
            if let created = ws["createdAt"] { item["createdAt"] = created }
            if let updated = ws["updatedAt"] { item["updatedAt"] = updated }
            items.append(item)
        }
        if name != supportedDomainName {
            return StoreRead(items: items, reason: "unexpected", name: name, version: version, file: file)
        }
        if version != supportedDomainVersion {
            return StoreRead(items: items, reason: "version", name: name, version: version, file: file)
        }
        return StoreRead(items: items, reason: "ok", name: name, version: version, file: file)
    }

    /// Persisted workspaces; `log` receives a diagnostic when the store is not the
    /// layout we know (callers pass AppLog so this never degrades silently).
    static func persistedItems(dshHome: String? = nil, log: ((String) -> Void)? = nil) -> [[String: Any]] {
        let read = readStore(dshHome: dshHome)
        if let note = read.diagnostic { log?("[workspace-store] " + note) }
        return read.items
    }

    /// Live workspace.list when the server still serves it, else the persisted store.
    static func items(port: Int?, timeout: TimeInterval = 6, dshHome: String? = nil,
                      log: ((String) -> Void)? = nil) -> [[String: Any]] {
        if let port = port,
           let value = DshWebRPC.call(DshWebRPC.workspaceList, [:], port: port, timeout: timeout),
           let items = value["items"] as? [[String: Any]] {
            return items
        }
        return persistedItems(dshHome: dshHome, log: log)
    }

    /// Canonical form of a path (standardized + symlinks resolved) so session cwds
    /// and workspace paths compare reliably.
    ///
    /// Uses `realpath(3)` rather than Foundation's `resolvingSymlinksInPath()`:
    /// a directory listing on macOS reports `/private/var/…` while the same path
    /// written by a user (or stored by dsh) may say `/var/…` — Foundation's
    /// variant leaves both as-is, so the two spellings of one directory failed to
    /// match (the Projects panel would report a workspace as unregistered, and
    /// `workspaceId(forPath:)` would miss). `realpath` resolves the existing
    /// prefix exactly the way the listing does, folding the two together; a path
    /// that does not exist yet falls back to the standardized form (which is what
    /// this returned before).
    static func canonical(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        if let resolved = realpath(standardized, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return standardized
    }

    /// The workspaceId of the workspace whose path matches `path` (nil when unknown).
    static func workspaceId(forPath path: String, port: Int?, dshHome: String? = nil,
                            log: ((String) -> Void)? = nil) -> String? {
        let target = canonical(path)
        for ws in items(port: port, dshHome: dshHome, log: log) {
            guard let wsPath = ws["path"] as? String else { continue }
            if canonical(wsPath) == target { return ws["workspaceId"] as? String }
        }
        return nil
    }
}


// MARK: - Workspace registration & sessions (Projects panel)

/// The three dsh operations the Projects panel needs, kept next to the endpoint
/// they use instead of being inlined into the panel (the panel must stay testable
/// through a fake `DshWebRPC.perform`). Behaviour mirrors what the dsh web client
/// itself does when the user adds a folder / starts a session there.
///
/// WikiPanel keeps its own private `WikiRPC.createSession` twin on purpose: it is
/// shipped code with its own tests, and this feature must not refactor it.
enum DshWorkspaceOps {

    /// Register the directory as a dsh workspace and return its workspaceId, or
    /// nil when the call cannot be served (dsh ≤ 0.1.1, server still booting,
    /// store drift). Callers MUST treat nil as "unregistered", never as a failure
    /// that aborts the operation — the directory itself is already there.
    static func register(port: Int, path: String, timeout: TimeInterval = 8) -> String? {
        guard let value = DshWebRPC.call(DshWebRPC.workspaceCreate, ["path": path], port: port, timeout: timeout),
              let workspace = value["workspace"] as? [String: Any],
              let id = workspace["workspaceId"] as? String, !id.isEmpty else { return nil }
        return id
    }

    /// Create one session whose working directory is `cwd`.
    ///
    /// Passing `workspaceId` first makes dsh web group the session under that
    /// workspace (the same thing its own "new session" button does); a server that
    /// rejects the id (stale store, archived workspace, older dsh) falls back to a
    /// plain `cwd` create, which still produces a usable session.
    static func createSession(port: Int, cwd: String, workspaceId: String?,
                              timeout: TimeInterval = 15) -> String? {
        if let wid = workspaceId, !wid.isEmpty,
           let sid = createSession(port: port, payload: ["workspaceId": wid], timeout: timeout) {
            return sid
        }
        return createSession(port: port, payload: ["cwd": cwd], timeout: timeout)
    }

    private static func createSession(port: Int, payload: [String: Any], timeout: TimeInterval) -> String? {
        guard let value = DshWebRPC.call(DshWebRPC.sessionCreate, payload, port: port, timeout: timeout),
              let sid = value["sessionId"] as? String, !sid.isEmpty else { return nil }
        return sid
    }

    /// The session to re-open when the user asks for a workspace: among the
    /// sessions whose cwd canonicalizes to `path`, a running one wins; otherwise
    /// the most recently updated.
    ///
    /// BLANK sessions (never prompted — dsh's own `blank` flag) are skipped on
    /// purpose: dsh web renders one only while it IS the current session, so a
    /// blank session cannot be opened from outside the page, and returning it
    /// would hide the workspace's real, visible sessions. nil therefore also
    /// means "nothing worth re-opening here" — the caller then starts a session,
    /// which dsh web answers by reusing that very blank session.
    static func newestSessionId(port: Int, inPath path: String, timeout: TimeInterval = 6) -> String? {
        guard let value = DshWebRPC.call(DshWebRPC.sessionList, [:], port: port, timeout: timeout),
              let items = value["items"] as? [[String: Any]] else { return nil }
        let target = DshWorkspaceStore.canonical(path)
        let matches = items.filter { item in
            if (item["blank"] as? Bool) == true { return false }
            guard let cwd = item["cwd"] as? String, !cwd.isEmpty else { return false }
            return DshWorkspaceStore.canonical(cwd) == target
        }
        guard !matches.isEmpty else { return nil }
        let running = matches.filter { ($0["running"] as? Bool) == true }
        let pool = running.isEmpty ? matches : running
        let sid = pool.sorted { updatedAt($0) > updatedAt($1) }.first?["sessionId"] as? String
        return (sid?.isEmpty == false) ? sid : nil
    }

    private static func updatedAt(_ item: [String: Any]) -> Double {
        if let d = item["updatedAt"] as? Double { return d }
        if let n = item["updatedAt"] as? NSNumber { return n.doubleValue }
        return 0
    }
}

/// Hand a user turn to an EXISTING dsh session — the same session/prompt envelope
/// the wiki generator and the task queues use. A panel button that "sends the
/// prompt into the conversation" goes through here instead of copying to the
/// clipboard.
enum DshSessionOps {

    /// session.prompt { sessionId, mode: "queue", content: [{type:"text",text}] }.
    /// dsh >= 0.1.2 requires a client request id for idempotent delivery.
    static func sendPrompt(port: Int, sessionId: String, text: String,
                           timeout: TimeInterval = 15) -> Bool {
        guard !sessionId.isEmpty, !text.isEmpty else { return false }
        let payload: [String: Any] = [
            "sessionId": sessionId,
            "mode": "queue",
            "content": [["type": "text", "text": text]],
        ]
        return DshWebRPC.call(DshWebRPC.sessionPrompt, payload, port: port, timeout: timeout,
                              modernExtras: ["requestId": UUID().uuidString]) != nil
    }

    /// session.rename { sessionId, title } — best effort (a server that rejects the
    /// title must not fail the caller's real work).
    static func rename(port: Int, sessionId: String, title: String) -> Bool {
        guard !sessionId.isEmpty, !title.isEmpty else { return false }
        return DshWebRPC.call(DshWebRPC.sessionRename,
                              ["sessionId": sessionId, "title": title], port: port) != nil
    }
}

private extension NSLock {
    /// Run `body` with the lock held (keeps the call sites readable).
    func lock_run<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
