import AppKit
import Foundation
import Network
import Security
import TrainerCore

/// The rider's Strava link: sign-in through the browser (OAuth), tokens in a private file, automatic .FIT upload.
///
/// Strava has no "public" desktop client, so the rider creates their own free API application at
/// strava.com/settings/api and pastes its Client ID + Secret here once. Sign-in then redirects back to a tiny
/// web server on 127.0.0.1 (Strava allows localhost/127.0.0.1 redirects) that lives only while signing in.
@MainActor
final class StravaAccount: ObservableObject {
    enum LinkState: Equatable {
        case disconnected
        case waitingForBrowser
        case connected
    }

    enum UploadState: Equatable {
        case idle
        case uploading(String)      // progress text
        case done(URL)              // the new activity
        case failed(String)
    }

    @Published var clientID: String { didSet { UserDefaults.standard.set(clientID, forKey: Keys.clientID) } }
    @Published var autoUpload: Bool { didSet { UserDefaults.standard.set(autoUpload, forKey: Keys.autoUpload) } }
    @Published private(set) var link: LinkState = .disconnected
    @Published private(set) var athleteName: String?
    @Published private(set) var hasSecret = false
    @Published private(set) var message: String?
    @Published private(set) var upload: UploadState = .idle
    @Published private(set) var uploadedFile: URL?   // which ride `upload` refers to

    private var tokens: StravaTokens?
    private var server: CallbackServer?
    private var expectedState = ""

    private enum Keys {
        static let clientID = "stravaClientID"
        static let autoUpload = "stravaAutoUpload"
        static let secret = "clientSecret"
        static let tokens = "tokens"
    }

    init() {
        if Snapshots.folder != nil {    // test runs look signed in, but never read the real sign-in
            clientID = ""
            autoUpload = true
            athleteName = "Test Rider"
            link = .connected
            return
        }
        clientID = UserDefaults.standard.string(forKey: Keys.clientID) ?? ""
        autoUpload = UserDefaults.standard.object(forKey: Keys.autoUpload) as? Bool ?? true
        SecretStore.migrateFromKeychain([Keys.secret, Keys.tokens])
        hasSecret = SecretStore.read(Keys.secret) != nil
        if let d = SecretStore.read(Keys.tokens), let t = try? JSONDecoder().decode(StravaTokens.self, from: d) {
            tokens = t
            athleteName = t.athleteName
            link = .connected
        }
    }

    var isConnected: Bool { link == .connected }
    var canConnect: Bool { !clientID.trimmingCharacters(in: .whitespaces).isEmpty && hasSecret }

    func setSecret(_ secret: String) {
        let s = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        SecretStore.write(Keys.secret, Data(s.utf8))
        hasSecret = true
    }

    func openAPISettings() { NSWorkspace.shared.open(StravaAPI.settingsURL) }

    // MARK: Sign in

    func connect() {
        guard canConnect else { message = "Enter the Client ID and Client Secret first."; return }
        cancelSignIn()
        message = nil
        expectedState = UUID().uuidString
        let server = CallbackServer { [weak self] params in
            MainActor.assumeIsolated { self?.handleCallback(params) }
        }
        self.server = server
        link = .waitingForBrowser
        server.start { [weak self] port in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let port else {
                    self.link = .disconnected
                    self.message = "Could not start the sign-in listener on this Mac."
                    return
                }
                let redirect = "http://127.0.0.1:\(port)/exchange"
                NSWorkspace.shared.open(StravaAPI.authorizeURL(clientID: self.clientID.trimmingCharacters(in: .whitespaces),
                                                               redirectURI: redirect, state: self.expectedState))
            }
        }
    }

    func cancelSignIn() {
        server?.stop()
        server = nil
        if link == .waitingForBrowser { link = tokens == nil ? .disconnected : .connected }
    }

    private func handleCallback(_ p: [String: String]) {
        server?.stop()
        server = nil
        guard p["state"] == expectedState else { link = .disconnected; message = "Sign-in was not from this app; try again."; return }
        if let e = p["error"] { link = .disconnected; message = e == "access_denied" ? "You cancelled on Strava." : "Strava said: \(e)"; return }
        guard let code = p["code"] else { link = .disconnected; message = "Strava did not send a sign-in code."; return }
        if let scope = p["scope"], !scope.contains("activity:write") {
            link = .disconnected
            message = "Tick \"Upload your activities\" on the Strava page so rides can be uploaded."
            return
        }
        guard let secret = secret else { link = .disconnected; message = "Client Secret missing."; return }
        let req = StravaAPI.tokenExchange(clientID: clientID.trimmingCharacters(in: .whitespaces), secret: secret, code: code)
        Task {
            do {
                let t = try await Self.send(req, StravaTokens.parse)
                store(t)
                athleteName = t.athleteName
                link = .connected
                message = nil
                NSApp.activate(ignoringOtherApps: true)
            } catch {
                link = .disconnected
                message = "Sign-in failed: \(error.localizedDescription)"
            }
        }
    }

    func disconnect() {
        if let t = tokens {
            let req = StravaAPI.deauthorize(accessToken: t.accessToken)
            Task { _ = try? await URLSession.shared.data(for: req) } // best effort: also revokes access on Strava's side
        }
        tokens = nil
        athleteName = nil
        SecretStore.delete(Keys.tokens)
        link = .disconnected
        upload = .idle
        uploadedFile = nil
    }

    /// Drops a sign-in Strava has refused; the Client ID, Secret and saved rides stay, so one Connect puts it right.
    private func signedOut(_ why: String) {
        tokens = nil
        SecretStore.delete(Keys.tokens)
        link = .disconnected
        message = why
    }

    /// Removes the Client ID/Secret too (e.g. after deleting the API application on Strava).
    func forgetApp() {
        disconnect()
        SecretStore.delete(Keys.secret)
        hasSecret = false
        clientID = ""
    }

    // MARK: Upload

    /// Uploads a saved ride and waits for Strava to turn it into an activity.
    func upload(_ file: URL, name: String, description: String = "Recorded with Bryathlon") {
        guard isConnected else { upload = .failed(StravaError.notConnected.localizedDescription); return }
        if case .uploading = upload { return }
        uploadedFile = file
        if let folder = Snapshots.folder {      // test runs write the request down instead of sending it
            let request = (try? Data(contentsOf: file)).map {
                StravaAPI.upload(fit: $0, fileName: file.lastPathComponent, name: name, description: description, accessToken: "test")
            }
            try? request?.httpBody?.write(to: folder.appendingPathComponent("strava-request.txt"))
            upload = .failed("Test run: nothing was sent to Strava.")
            return
        }
        upload = .uploading("Uploading to Strava…")
        Task {
            do {
                let fit = try Data(contentsOf: file)
                var status = try await authorized { token in
                    try await Self.send(StravaAPI.upload(fit: fit, fileName: file.lastPathComponent, name: name,
                                                         description: description, accessToken: token),
                                        StravaUploadStatus.parse)
                }
                upload = .uploading("Strava is processing the ride…")
                var waited = 0.0
                while !status.isDone && waited < 90 {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    waited += 2
                    let id = status.id
                    status = try await authorized { token in
                        try await Self.send(StravaAPI.uploadStatus(id: id, accessToken: token), StravaUploadStatus.parse)
                    }
                }
                if let a = status.activityID {
                    upload = .done(StravaUploadStatus.activityURL(a))
                } else {
                    upload = .failed(status.error ?? "Strava is still processing; check your feed in a minute.")
                }
            } catch {
                upload = .failed(error.localizedDescription)
                if !isConnected { upload = .idle; uploadedFile = nil } // after Connect the ride offers Upload again
            }
        }
    }

    /// Runs `call` with a valid access token, refreshing first if needed and once more after a 401.
    private func authorized<T>(_ call: (String) async throws -> T) async throws -> T {
        if tokens?.needsRefresh() ?? true { try await refresh() }
        guard let t = tokens else { throw StravaError.notConnected }
        do {
            return try await call(t.accessToken)
        } catch HTTPError.unauthorized {
            try await refresh()
            guard let t2 = tokens else { throw StravaError.notConnected }
            return try await call(t2.accessToken)
        }
    }

    private func refresh() async throws {
        guard let t = tokens, let secret else { throw StravaError.notConnected }
        do {
            var fresh = try await Self.send(StravaAPI.tokenRefresh(clientID: clientID.trimmingCharacters(in: .whitespaces),
                                                                   secret: secret, refreshToken: t.refreshToken),
                                            StravaTokens.parse)
            fresh.athleteName = fresh.athleteName ?? t.athleteName
            store(fresh)
        } catch StravaError.signInExpired {
            signedOut(StravaError.signInExpired.localizedDescription)
            throw StravaError.signInExpired
        } catch HTTPError.unauthorized {
            // The token address answers 401 when it doesn't know the API app or its secret.
            let why = "Strava didn't accept the Client ID or Client Secret. Check them, then connect again."
            signedOut(why)
            throw StravaError.api(why)
        }
    }

    private var secret: String? { SecretStore.read(Keys.secret).flatMap { String(data: $0, encoding: .utf8) } }

    private func store(_ t: StravaTokens) {
        tokens = t
        if let d = try? JSONEncoder().encode(t) { SecretStore.write(Keys.tokens, d) }
    }

    private enum HTTPError: Error { case unauthorized }

    private static func send<T>(_ req: URLRequest, _ parse: (Data) throws -> T) async throws -> T {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw HTTPError.unauthorized }
        if code == 429 { throw StravaError.api("Strava rate limit hit; try again in 15 minutes.") }
        return try parse(data) // Strava error bodies carry a "message" the parsers turn into StravaError.api
    }
}

// MARK: - Secret store

/// Keeps the Strava client secret and tokens in ~/Library/Application Support/Bryathlon/strava-secrets.json,
/// readable only by your user account (0600). The login Keychain was used before, but it ties an item to the
/// exact build that saved it, so every rebuild of a self-signed app asked for the Mac password at launch.
enum SecretStore {
    private static let legacyService = "Bryathlon.Strava"
    private static let migratedKey = "secretsMovedFromKeychain"

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bryathlon", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("strava-secrets.json")
    }

    private static func load() -> [String: Data] {
        guard let d = try? Data(contentsOf: fileURL),
              let dict = try? JSONDecoder().decode([String: Data].self, from: d) else { return [:] }
        return dict
    }

    private static func save(_ dict: [String: Data]) {
        guard let d = try? JSONEncoder().encode(dict) else { return }
        let url = fileURL
        try? d.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func read(_ account: String) -> Data? { load()[account] }

    static func write(_ account: String, _ data: Data) {
        var dict = load()
        dict[account] = data
        save(dict)
    }

    static func delete(_ account: String) {
        var dict = load()
        guard dict.removeValue(forKey: account) != nil else { return }
        save(dict)
    }

    /// One-time copy of items saved by older versions in the SecretStore. macOS may ask for the password
    /// this one last time; the flag is set first so it is never asked again, even if you click Deny.
    static func migrateFromKeychain(_ accounts: [String]) {
        // Snapshot/debug runs are a different program to macOS: never touch the Keychain from them.
        guard ProcessInfo.processInfo.environment["BRYATHLON_SNAPSHOTS"] == nil,
              Bundle.main.bundleIdentifier == "local.biketrain.app",
              !UserDefaults.standard.bool(forKey: migratedKey) else { return }
        UserDefaults.standard.set(true, forKey: migratedKey)
        var dict = load()
        for account in accounts where dict[account] == nil {
            var out: CFTypeRef?
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: legacyService,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { dict[account] = d }
        }
        if !dict.isEmpty { save(dict) }
    }
}

// MARK: - One-shot loopback HTTP server for the OAuth redirect

/// Listens on 127.0.0.1 only (nothing outside this Mac can reach it) and stops after the first real callback.
final class CallbackServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "bryathlon.strava.callback")
    private let onCallback: @Sendable ([String: String]) -> Void

    init(onCallback: @escaping @Sendable ([String: String]) -> Void) { self.onCallback = onCallback }

    /// Calls `ready` on the main queue with the port, or nil if listening failed.
    func start(ready: @escaping @Sendable (UInt16?) -> Void) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { DispatchQueue.main.async { ready(nil) }; return }
        listener = l
        var reported = false
        l.stateUpdateHandler = { state in
            switch state {
            case .ready where !reported:
                reported = true
                let port = l.port?.rawValue
                DispatchQueue.main.async { ready(port) }
            case .failed where !reported:
                reported = true
                DispatchQueue.main.async { ready(nil) }
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        l.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { c.cancel(); return }
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = text.components(separatedBy: "\r\n").first ?? ""
            let isCallback = firstLine.hasPrefix("GET /exchange")
            let params = isCallback ? StravaAPI.callbackParameters(requestLine: firstLine) : [:]
            let ok = params["code"] != nil
            let body = isCallback ? Self.page(ok: ok) : ""
            let status = isCallback ? "200 OK" : "404 Not Found"
            let resp = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            c.send(content: Data(resp.utf8), completion: .contentProcessed { _ in c.cancel() })
            if isCallback {
                let cb = self.onCallback
                DispatchQueue.main.async { cb(params) }
            }
        }
    }

    private static func page(ok: Bool) -> String {
        let msg = ok ? "Bryathlon is connected to Strava. You can close this tab and go back to the app."
                     : "Strava sign-in did not finish. Go back to Bryathlon and try again."
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>Bryathlon</title></head>
        <body style="background:#4390C7;color:#fff;font:600 20px -apple-system,sans-serif;display:flex;
        align-items:center;justify-content:center;height:90vh;text-align:center">
        <div><div style="font:800 48px Futura,sans-serif;font-style:italic">Bryathlon</div><p>\(msg)</p></div></body></html>
        """
    }
}
