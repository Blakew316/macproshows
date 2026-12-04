import SwiftUI
import UIKit

// What the pages share that isn't the Mac Pro: its films' pictures, Woodruff's colours, and a time as a clock
// shows it.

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
