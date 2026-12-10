import AppKit
import CommonCrypto

/// Google sign-in for this app alone (its own "Desktop app" client): the browser signs in, Google hands the answer
/// back to a one-time listener on this Mac (127.0.0.1), and the sign-in is kept in the keychain. Read-only access to
/// Drive: the app never changes anything there.
enum Google {
    static let clientID = "744508604699-82l1fgi7qtl39sb0u0f9rduq31vfmumt.apps.googleusercontent.com"
    static let scope = "https://www.googleapis.com/auth/drive.readonly"

    /// The client's secret (Google asks for it even from a desktop app), typed in once on this Mac.
    /// What's kept for this client (a secret typed in, the sign-in): kept under its id, so a new client starts clean.
    private static var tag: String { return String(clientID.prefix(24)) }
    static var secret: String? { BuiltIn.get("google.secret") ?? Keychain.get("google.secret.\(tag)") }
    static var signedIn: Bool { kept() != nil }
    static func keepSecret(_ s: String) { Keychain.set(s, for: "google.secret.\(tag)") }

    private static var access: String?
    private static var expires = Date.distantPast
    private static var waiting: [(Result<Token, Error>) -> Void] = []
    /// Each ask of Google for a new token has its number: an answer that comes after it was given up on changes
    /// nothing for those waiting on the next.
    private static var round = 0
    /// The lasting sign-in, read from the keychain once and kept while the app is open: the hourly renewal doesn't
    /// wait on the keychain.
    private static var lasting: String?
    private static let lock = NSLock()

    /// A token, and when Google stops taking it.
    struct Token { let text: String; let ends: Date }

    /// Google's own line, with its own patience: a renewal waits behind nothing else the app asks for, and one that
    /// hangs is given up in seconds.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 40
        return URLSession(configuration: c)
    }()

    private static func kept() -> String? {
        lock.lock(); let have = lasting; lock.unlock()
        if let h = have { return h }
        let read = Keychain.get("google.refresh.\(tag)")
        lock.lock(); lasting = read; lock.unlock()
        return read
    }

    struct Failure: LocalizedError {
        let text: String
        init(_ t: String) { text = t }
        var errorDescription: String? { return text }
    }

    static func signOut() {
        Keychain.set(nil, for: "google.refresh.\(tag)")
        lock.lock(); access = nil; expires = .distantPast; lasting = nil; lock.unlock()
    }

    // MARK: Signing in

    private static var listener: Loopback?

    /// Opens Google's sign-in in the browser; [done] is called on the main thread with nil, or why it failed.
    static func signIn(_ done: @escaping (Error?) -> Void) {
        guard let secret = secret else { done(Failure("Type in the Google client secret first.")); return }
        let verifier = randomString(64)
        let state = randomString(24)
        let server: Loopback
        do { server = try Loopback() } catch { done(error); return }
        listener = server
        let redirect = "http://127.0.0.1:\(server.port)"
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        server.wait { query in
            DispatchQueue.main.async {
                listener = nil
                guard let query = query else { done(Failure("The sign-in didn't come back. Try again.")); return }
                if let e = query["error"] { done(Failure("Google said: \(e)")); return }
                guard query["state"] == state, let code = query["code"] else { done(Failure("The sign-in didn't match. Try again.")); return }
                post(["code": code, "client_id": clientID, "client_secret": secret, "redirect_uri": redirect,
                      "grant_type": "authorization_code", "code_verifier": verifier]) { result in
                    switch result {
                    case .failure(let e): done(e)
                    case .success(let j):
                        guard let refresh = j["refresh_token"] as? String else { done(Failure("Google gave no lasting sign-in. Try again.")); return }
                        Keychain.set(refresh, for: "google.refresh.\(tag)")
                        lock.lock(); lasting = refresh; lock.unlock()
                        keep(j)
                        done(nil)
                    }
                }
            }
        }
        NSWorkspace.shared.open(c.url!)
    }

    // MARK: The access token

    /// A token good for at least a minute more; [done] is called on the main thread.
    static func token(_ done: @escaping (Result<String, Error>) -> Void) {
        token(atLeast: 60) { done($0.map { $0.text }) }
    }

    /// A token good for at least [life] seconds more, and when it ends; [done] is called on the main thread. A film
    /// asks for most of the hour: its token is fixed in it as it opens.
    static func token(atLeast life: TimeInterval, _ done: @escaping (Result<Token, Error>) -> Void) {
        lock.lock()
        if let a = access, expires.timeIntervalSinceNow > life {
            let t = Token(text: a, ends: expires)
            lock.unlock()
            DispatchQueue.main.async { done(.success(t)) }
            return
        }
        waiting.append(done)
        let first = waiting.count == 1
        if first { round += 1 }
        let mine = round
        lock.unlock()
        guard first else { return }
        guard let refresh = kept(), let secret = secret else {
            finish(.failure(Failure("Not signed in to Google.")), mine)
            return
        }
        // No answer in three quarters of a minute: those waiting are told so, and the next ask starts afresh. (An
        // ask that never came back would leave every later one waiting behind it: no film could open, or go on past
        // its hour, until the app was opened again.)
        DispatchQueue.global().asyncAfter(deadline: .now() + 45) { finish(.failure(Failure("Google didn't answer.")), mine) }
        post(["refresh_token": refresh, "client_id": clientID, "client_secret": secret, "grant_type": "refresh_token"]) { result in
            switch result {
            case .failure(let e): finish(.failure(e), mine)
            case .success(let j):
                keep(j)
                lock.lock(); let t = access.map { Token(text: $0, ends: expires) }; lock.unlock()
                finish(t.map { .success($0) } ?? .failure(Failure("Google sent no token.")), mine)
            }
        }
    }

    /// A token for a film's next piece (DriveDoor), good for a few minutes more. For the door's own threads only:
    /// it waits here. [again]: Google turned the last one down, so a new one. nil when there's none to be had
    /// (nobody signed in, or Google can't be reached).
    ///
    /// It never waits for the main thread. `token` answers there, and a main thread that was itself waiting for
    /// the film (the player asked something of it that needs the film's first bytes) would wait for this, and
    /// this for it. So the token that's kept is read here as it is, and a new one as soon as Google has sent it.
    static func forPiece(again: Bool) -> String? {
        if again { dropToken() }
        func good() -> String? {
            lock.lock(); defer { lock.unlock() }
            if let a = access, expires.timeIntervalSinceNow > 5 * 60 { return a }
            return nil
        }
        if let t = good() { return t }
        let waitFor = DispatchSemaphore(value: 0)
        let box = NSLock()
        var text: String?
        token(atLeast: 5 * 60) { r in
            if case .success(let t) = r { box.lock(); text = t.text; box.unlock() }
            waitFor.signal()
        }
        let end = Date().addingTimeInterval(50)
        while Date() < end {
            if waitFor.wait(timeout: .now() + 0.25) == .success { break }
            if let t = good() { return t }
        }
        box.lock(); defer { box.unlock() }
        return text ?? good()
    }

    /// Forgets the token now (Google turned it down): the next ask gets a new one.
    static func dropToken() {
        lock.lock(); access = nil; expires = .distantPast; lock.unlock()
    }

    private static func finish(_ r: Result<Token, Error>, _ mine: Int) {
        lock.lock()
        guard mine == round else { lock.unlock(); return }
        let all = waiting
        waiting = []
        lock.unlock()
        DispatchQueue.main.async { all.forEach { $0(r) } }
    }

    private static func keep(_ j: [String: Any]) {
        guard let a = j["access_token"] as? String else { return }
        let life = (j["expires_in"] as? Double) ?? 3600
        lock.lock(); access = a; expires = Date().addingTimeInterval(life); lock.unlock()
    }

    private static func post(_ form: [String: String], _ done: @escaping (Result<[String: Any], Error>) -> Void) {
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        r.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        r.timeoutInterval = 20
        session.dataTask(with: r) { data, resp, err in
            if let err = err { done(.failure(err)); return }
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200, let json = j else {
                let why = (j?["error_description"] as? String) ?? (j?["error"] as? String) ?? "HTTP \(code)"
                if (j?["error"] as? String) == "invalid_grant" {
                    Keychain.set(nil, for: "google.refresh.\(tag)")
                    lock.lock(); lasting = nil; lock.unlock()
                }
                done(.failure(Failure("Google turned down the sign-in: \(why)")))
                return
            }
            done(.success(json))
        }.resume()
    }

    // MARK: PKCE

    private static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    private static func challenge(_ verifier: String) -> String {
        let d = Data(verifier.utf8)
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        d.withUnsafeBytes { p in _ = CC_SHA256(p.baseAddress, CC_LONG(d.count), &hash) }
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// A one-time HTTP listener on 127.0.0.1 for Google's answer to the sign-in.
final class Loopback {
    let port: UInt16
    private let fd: Int32

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Google.Failure("Couldn't open a listener for the sign-in.") }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 4) == 0 else { close(fd); throw Google.Failure("Couldn't listen for the sign-in.") }
        var got = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        self.fd = fd
        port = UInt16(bigEndian: got.sin_port)
    }

    /// Waits (five minutes at most) for the browser to come back with the answer's query; nil when it never does.
    func wait(_ done: @escaping ([String: String]?) -> Void) {
        let fd = self.fd
        DispatchQueue.global().async {
            var tv = timeval(tv_sec: 300, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            defer { close(fd) }
            while true {
                let c = accept(fd, nil, nil)
                guard c >= 0 else { done(nil); return }
                var buf = [UInt8](repeating: 0, count: 8192)
                let n = recv(c, &buf, buf.count, 0)
                let text = n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""
                let line = text.components(separatedBy: "\r\n").first ?? ""
                let parts = line.components(separatedBy: " ")
                let path = parts.count > 1 ? parts[1] : ""
                let query = URLComponents(string: "http://x" + path)?.queryItems ?? []
                var out: [String: String] = [:]
                for q in query { out[q.name] = q.value ?? "" }
                let body = "<html><body style=\"font:16px -apple-system;background:#111;color:#eee;text-align:center;padding-top:80px\">"
                    + (out["code"] != nil ? "Signed in. You can close this window and go back to Woodruff Watch." : "Sign-in didn't finish. Go back to Shows and try again.")
                    + "</body></html>"
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
                _ = reply.withCString { send(c, $0, strlen($0), 0) }
                close(c)
                // (The browser also asks for /favicon.ico: only an answer with a code or an error ends the wait.)
                if out["code"] != nil || out["error"] != nil { done(out); return }
            }
        }
    }
}
