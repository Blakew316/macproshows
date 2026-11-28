import Foundation
import SwiftUI

/// The Mac Pro, as the phone reaches it: through the Mac Studio's meeting point (relay/remote.py there, through
/// Tailscale Funnel), from anywhere. The address and key are built into the app (Remote.plist, from the Mac Studio's
/// keys file; never in the repository).
struct MacState: Decodable, Equatable {
    var playing = false
    var title: String?
    var titleID: String?
    var pos: Double?
    var dur: Double?
    var paused: Bool?
    var volume: Int?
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
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        flushTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.flush() }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        flushTimer?.invalidate(); flushTimer = nil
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
                self.reached = ok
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
            DispatchQueue.main.async { self?.library = l }
        }.resume()
    }

    /// A command for the Mac Pro.
    func send(_ c: [String: Any]) {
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
        guard !pending.isEmpty, let r = request("/phone/cmd", body: ["batch": pending]) else { return }
        pending = []
        session.dataTask(with: r).resume()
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
