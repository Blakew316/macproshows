import Foundation

/// Reads the meeting point's stream a line at a time, as it comes (Remote.swift opens it). The callbacks come on the
/// stream's own queue, not the main thread: `onOpen` when the meeting point has answered and the line is open,
/// `onLine` for each line, `onEnd` (with the answer's status, 0 when there was none) when the line is over. They're
/// set before a line is opened and not while one is.
final class StreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = StreamDelegate()
    var onOpen: () -> Void = {}
    var onLine: (Data) -> Void = { _ in }
    var onEnd: (Int, Error?) -> Void = { _, _ in }
    private var buffer = Data()
    private var status = 0
    private let guarding = NSLock()
    private var heard: Date?
    private var beat = 0.0

    /// How long the open line has said nothing, and how often the meeting point said it would speak (its X-Beat
    /// header, in seconds; 0 when it didn't say). nil when no line is open. From any thread.
    var quiet: (seconds: Double, beat: Double)? {
        guarding.lock(); defer { guarding.unlock() }
        return heard.map { (Date().timeIntervalSince($0), beat) }
    }

    /// The line is being ended: it isn't a line to be judged quiet any more.
    func forget() {
        guarding.lock()
        heard = nil
        guarding.unlock()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let answer = response as? HTTPURLResponse
        status = answer?.statusCode ?? 0
        buffer = Data()
        // (Looked for whatever its capitals: on the way through Tailscale a header's name may arrive in small letters.)
        let said = answer?.allHeaderFields.first { ($0.key as? String)?.lowercased() == "x-beat" }?.value
        guarding.lock()
        heard = status == 200 ? Date() : nil
        beat = Double(said as? String ?? "") ?? 0
        guarding.unlock()
        if status == 200 { onOpen() }
        completionHandler(status == 200 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guarding.lock()
        heard = Date()
        guarding.unlock()
        buffer.append(data)
        while let i = buffer.firstIndex(of: 10) {
            let line = buffer.subdata(in: buffer.startIndex..<i)
            buffer.removeSubrange(buffer.startIndex...i)
            if !line.isEmpty { onLine(line) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let s = status
        status = 0
        forget()
        onEnd(s, error)
    }
}
