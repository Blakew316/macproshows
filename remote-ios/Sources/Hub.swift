import Foundation
import SwiftUI
import UIKit

/// The Mac Pro, as the phone reaches it: through the Mac Studio's meeting point (relay/remote.py there, through
/// Tailscale Funnel), from anywhere. The address and key are built into the app (Remote.plist, from the Mac Studio's
/// keys file; never in the repository).
/// A text box on the Mac Pro that has the focus: its name, what's in it.
struct TypingBox: Decodable, Equatable {
    var label: String?
    var text: String?
    var secure: Bool?
}

struct MacState: Decodable, Equatable {
    var typing: TypingBox?
    var playing = false
    var title: String?
    var titleID: String?
    var pos: Double?
    var dur: Double?
    var paused: Bool?
    var volume: Int?
    var volumeKind: String?   // "mac": the Mac's own sound; "film": the film's (the Mac's can't be set)
    var muted: Bool?
    var pointer: Bool?
}

struct Item: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String
    var title: String
    var year: Int?
    var poster: String?
    var backdrop: String?
    var overview: String?
    var file: String?
    var pos: Double?
    var dur: Double?
    var added: String?
}

struct Going: Decodable, Identifiable, Hashable {
    var file: String
    var titleID: String
    var label: String
    var pos: Double
    var dur: Double
    var id: String { file }
}

struct LibraryList: Decodable {
    var movies: [Item] = []
    var shows: [Item] = []
    var `continue`: [Going]? = []
}

struct EpisodeItem: Decodable, Identifiable, Hashable {
    var file: String
    var label: String
    var season: Int
    var number: Int?
    var name: String
    var pos: Double?
    var dur: Double?
    var id: String { file }
}

final class Hub: ObservableObject {
    @Published var online = false
    @Published var reached = true          // the meeting point answered last time
    @Published var state = MacState()
    @Published var library = LibraryList()
    @Published var libraryLoaded = false
    /// A newer build of this app on the Mac Studio, and the address that installs it.
    @Published var update: URL?

    func checkForUpdate() {
        guard let r = request("/phone/latest") else { return }
        session.dataTask(with: r) { [weak self] data, _, _ in
            guard let d = data, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let latest = j["build"] as? Int, let link = (j["install"] as? String).flatMap(URL.init(string:)) else { return }
            let mine = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
            DispatchQueue.main.async { self?.update = latest > mine ? link : nil }
        }.resume()
    }

    func item(_ id: String?) -> Item? {
        guard let id else { return nil }
        return library.movies.first { $0.id == id } ?? library.shows.first { $0.id == id }
    }

    private let base: String
    private let key: String
    private var timer: Timer?
    private var flushTimer: Timer?
    private var pending: [[String: Any]] = []
    private var moveX = 0.0, moveY = 0.0, scrollX = 0.0, scrollY = 0.0
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    init() {
        let d = Bundle.main.url(forResource: "Remote", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0) }
        base = d?["remote.url"] as? String ?? ""
        key = d?["remote.key"] as? String ?? ""
    }

    var configured: Bool { !base.isEmpty && !key.isEmpty }

    func start() {
        guard timer == nil else { return }
        refresh()
        loadLibrary()
        connect()
        checkForUpdate()
        // Asked for every second only while the live line is down (it brings the state as it changes).
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.socket == nil || !self.live else { return }
            self.refresh()
        }
        // The trackpad's moves go out 60 times a second, added up between.
        flushTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.flush() }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        flushTimer?.invalidate(); flushTimer = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        live = false
    }

    // MARK: The live line (a WebSocket to the meeting point): commands out at once, the Mac Pro's state back as it
    // changes. Plain requests whenever it's down.

    private var socket: URLSessionWebSocketTask?
    private var live = false
    private var generation = 0

    private func connect() {
        guard configured, socket == nil, var r = request("/phone/ws") else { return }
        r.url = URL(string: base.replacingOccurrences(of: "https://", with: "wss://") + "/phone/ws")
        generation += 1
        let me = generation
        let ws = session.webSocketTask(with: r)
        socket = ws
        ws.resume()
        receive(ws, me)
    }

    private func receive(_ ws: URLSessionWebSocketTask, _ me: Int) {
        ws.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, me == self.generation else { return }
                switch result {
                case .failure:
                    self.live = false
                    self.socket = nil
                    // Again in a moment, while the app's open.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if self.timer != nil { self.connect() } }
                case .success(let m):
                    self.live = true
                    if self.reached != true { self.reached = true }
                    if case .string(let text) = m, let data = text.data(using: .utf8),
                       let a = try? JSONDecoder().decode(StateAnswer.self, from: data) {
                        if self.online != a.online { self.online = a.online }
                        if self.state != a.state { self.state = a.state }
                        if a.online, self.library.movies.isEmpty, self.library.shows.isEmpty { self.loadLibrary() }
                    }
                    self.receive(ws, me)
                }
            }
        }
    }

    /// Down the live line, or as a request when it's down.
    private func deliver(_ body: [String: Any]) -> Bool {
        guard live, let ws = socket, let data = try? JSONSerialization.data(withJSONObject: body),
              let text = String(data: data, encoding: .utf8) else { return false }
        ws.send(.string(text)) { [weak self] err in
            if err != nil { DispatchQueue.main.async { self?.live = false } }
        }
        return true
    }

    private func request(_ path: String, body: Any? = nil) -> URLRequest? {
        guard let url = URL(string: base + path) else { return nil }
        var r = URLRequest(url: url)
        r.setValue(key, forHTTPHeaderField: "X-Remote-Key")
        if let body, let data = try? JSONSerialization.data(withJSONObject: body) {
            r.httpMethod = "POST"
            r.httpBody = data
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private struct StateAnswer: Decodable { var online: Bool; var state: MacState }

    func refresh() {
        guard let r = request("/phone/state") else { return }
        session.dataTask(with: r) { [weak self] data, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            let a = data.flatMap { try? JSONDecoder().decode(StateAnswer.self, from: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.reached != ok { self.reached = ok }
                if let a {
                    if self.online != a.online { self.online = a.online }
                    if self.state != a.state { self.state = a.state }
                    if a.online, self.library.movies.isEmpty, self.library.shows.isEmpty { self.loadLibrary() }
                } else if self.online {
                    self.online = false
                }
            }
        }.resume()
    }

    func loadLibrary() {
        guard let r = request("/phone/library") else { return }
        session.dataTask(with: r) { [weak self] data, _, _ in
            guard let data, let l = try? JSONDecoder().decode(LibraryList.self, from: data) else { return }
            DispatchQueue.main.async { self?.library = l; self?.libraryLoaded = true }
        }.resume()
    }

    /// A command for the Mac Pro.
    func send(_ c: [String: Any]) {
        if deliver(c) { return }
        guard let r = request("/phone/cmd", body: c) else { return }
        session.dataTask(with: r) { [weak self] _, _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refresh() }
        }.resume()
    }

    func episodes(_ show: Item, _ done: @escaping ([EpisodeItem]?) -> Void) {
        guard var r = request("/phone/ask", body: ["op": "episodes", "id": show.id]) else { done(nil); return }
        r.timeoutInterval = 20
        session.dataTask(with: r) { data, _, _ in
            let list = data.flatMap { try? JSONDecoder().decode([EpisodeItem].self, from: $0) }
            DispatchQueue.main.async { done(list) }
        }.resume()
    }

    // MARK: The trackpad: moves and scrolls added up and sent thirty times a second; clicks in their place among them.

    func move(_ dx: Double, _ dy: Double) { moveX += dx; moveY += dy }
    func scroll(_ dx: Double, _ dy: Double) { scrollX += dx; scrollY += dy }
    func pointer(_ c: [String: Any]) {
        takeMoves()
        pending.append(c)
        flush()
    }

    private func takeMoves() {
        if abs(moveX) >= 0.5 || abs(moveY) >= 0.5 {
            pending.append(["op": "move", "dx": moveX.rounded(), "dy": moveY.rounded()])
            moveX -= moveX.rounded(); moveY -= moveY.rounded()
        }
        if abs(scrollX) >= 1 || abs(scrollY) >= 1 {
            pending.append(["op": "scroll", "dx": scrollX.rounded(), "dy": scrollY.rounded()])
            scrollX -= scrollX.rounded(); scrollY -= scrollY.rounded()
        }
    }

    private func flush() {
        takeMoves()
        guard !pending.isEmpty else { return }
        let batch: [String: Any] = ["batch": pending]
        pending = []
        if deliver(batch) { return }
        guard let r = request("/phone/cmd", body: batch) else { return }
        session.dataTask(with: r).resume()
    }
}

/// Pictures from TMDB, kept in memory and on disk, so posters come at once and stay put.
final class Pictures {
    static let shared = Pictures()
    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 30_000_000, diskCapacity: 400_000_000)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    func cached(_ url: String) -> UIImage? { memory.object(forKey: url as NSString) }

    func load(_ url: String) async -> UIImage? {
        if let i = cached(url) { return i }
        guard let u = URL(string: url), let (data, _) = try? await session.data(from: u), let img = UIImage(data: data) else { return nil }
        let ready = await img.byPreparingForDisplay() ?? img
        memory.setObject(ready, forKey: url as NSString)
        return ready
    }
}

/// A picture from an address, faded in; [placeholder] until it comes.
struct Picture<Placeholder: View>: View {
    let url: String?
    var placeholder: Placeholder
    @State private var image: UIImage?

    init(_ url: String?, @ViewBuilder placeholder: () -> Placeholder) {
        self.url = url
        self.placeholder = placeholder()
        _image = State(initialValue: url.flatMap { Pictures.shared.cached($0) })
    }

    var body: some View {
        ZStack {
            placeholder
            if let image {
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
            }
        }
        .task(id: url) {
            guard let url, image == nil else { return }
            let got = await Pictures.shared.load(url)
            withAnimation(.easeOut(duration: 0.25)) { image = got }
        }
    }
}

/// Woodruff's colours.
enum Look {
    static let deep = Color(red: 0.031, green: 0.067, blue: 0.122)
    static let mid = Color(red: 0.114, green: 0.200, blue: 0.314)
    static let steel = Color(red: 0.220, green: 0.325, blue: 0.443)
    static let cyan = Color(red: 0.227, green: 0.678, blue: 0.875)
    static let ice = Color(red: 0.659, green: 0.831, blue: 0.961)
    static let background = LinearGradient(colors: [steel, mid, deep], startPoint: .top, endPoint: .bottom)
}

func clock(_ s: Double?) -> String {
    let t = Int(max(0, s ?? 0))
    let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}
