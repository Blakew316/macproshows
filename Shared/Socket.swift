import Foundation
#if canImport(Darwin)
import Darwin
private let cConnect = Darwin.connect, cClose = Darwin.close, cAccept = Darwin.accept, cListen = Darwin.listen
private let cSend = Darwin.send, cRecv = Darwin.recv, cBind = Darwin.bind, cShutdown = Darwin.shutdown
private let streamType = SOCK_STREAM
private let noSignal: Int32 = 0
#else
import Glibc
private let cConnect = Glibc.connect, cClose = Glibc.close, cAccept = Glibc.accept, cListen = Glibc.listen
private let cSend = Glibc.send, cRecv = Glibc.recv, cBind = Glibc.bind, cShutdown = Glibc.shutdown
private let streamType = Int32(SOCK_STREAM.rawValue)
private let noSignal = Int32(MSG_NOSIGNAL)
#endif

/// A TCP connection (or a listening port), with a time limit on everything that waits. Plain BSD sockets, because
/// the Mac Pro's macOS 10.13 has no Network framework, and so that exactly the same code runs at both ends of the
/// direct line and in its tests (Link.swift, Direct.swift). IPv4 only: it's for the home network. Also the Mac
/// Pro's connection to its own helper, which is a Unix socket (`connect(path:)`).
///
/// `close` may be called from any thread and wakes one waiting in `read`; the descriptor itself is given back only
/// when the last reference goes, so a thread still using it never finds it reused under it. Writing from several
/// threads at once is for the caller to prevent (Link does).
final class Socket {
    enum Read { case bytes([UInt8]), nothing, ended }

    private let fd: Int32

    private init(_ fd: Int32, connected: Bool) {
        self.fd = fd
        guard connected else { return }
        var on: Int32 = 1
        // Each small message goes at once, not held back to be sent with the next.
        setsockopt(fd, Int32(IPPROTO_TCP), TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        #if canImport(Darwin)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        // An other end that has stopped reading is given up on, not waited for forever.
        var patience = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
    }

    deinit { _ = cClose(fd) }

    private static func ready(_ fd: Int32, _ what: Int32, _ timeout: Double) -> Int32 {
        var p = pollfd(fd: fd, events: Int16(what), revents: 0)
        return poll(&p, 1, Int32(max(0, min(timeout, 3600)) * 1000))
    }

    /// Connects to [host] (an address, or a name that resolves to IPv4 ones: each is tried), giving each address
    /// [timeout] seconds; nil when none answered. Looking a name up can itself take seconds.
    static func connect(_ host: String, _ port: UInt16, timeout: Double) -> Socket? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = streamType
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &found) == 0 else { return nil }
        defer { if found != nil { freeaddrinfo(found) } }
        var next = found
        while let a = next {
            if let s = attempt(a.pointee, timeout) { return s }
            next = a.pointee.ai_next
        }
        return nil
    }

    private static func attempt(_ a: addrinfo, _ timeout: Double) -> Socket? {
        let fd = socket(a.ai_family, a.ai_socktype, a.ai_protocol)
        guard fd >= 0 else { return nil }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        if cConnect(fd, a.ai_addr, a.ai_addrlen) != 0 {
            var failed = errno != EINPROGRESS || ready(fd, POLLOUT, timeout) != 1
            if !failed {
                var problem: Int32 = 0
                var size = socklen_t(MemoryLayout<Int32>.size)
                failed = getsockopt(fd, SOL_SOCKET, SO_ERROR, &problem, &size) != 0 || problem != 0
            }
            if failed { _ = cClose(fd); return nil }
        }
        _ = fcntl(fd, F_SETFL, flags)
        return Socket(fd, connected: true)
    }

    /// Connects to the Unix socket at [path]: a program on this same machine (the Mac Pro's helper). nil when
    /// nothing is listening there; it never waits.
    static func connect(path: String) -> Socket? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let name = Array(path.utf8)
        guard name.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (i, byte) in name.enumerated() { raw[i] = byte }
        }
        let fd = socket(AF_UNIX, streamType, 0)
        guard fd >= 0 else { return nil }
        // (Not waited for: a listener with no room left says so at once, on Linux only when asked this way.)
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let made = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { cConnect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard made == 0 else { _ = cClose(fd); return nil }
        _ = fcntl(fd, F_SETFL, flags)
        return Socket(fd, connected: true)
    }

    /// Listens on [port] on every address of this machine (0: a port of the system's choosing, see `port`); nil
    /// when the port can't be had.
    static func listen(_ port: UInt16) -> Socket? {
        let fd = socket(AF_INET, streamType, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: 0)
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { cBind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, cListen(fd, 16) == 0 else { _ = cClose(fd); return nil }
        return Socket(fd, connected: false)
    }

    /// The port this end is on (what `listen(0)` was given); 0 when it can't be told.
    var port: UInt16 {
        var address = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
        }
        return ok == 0 ? UInt16(bigEndian: address.sin_port) : 0
    }

    /// The next connection to a listening socket, waiting [timeout] seconds at most; nil when none came (or the
    /// socket was closed).
    func accept(timeout: Double) -> Socket? {
        guard Socket.ready(fd, POLLIN, timeout) == 1 else { return nil }
        let c = cAccept(fd, nil, nil)
        return c >= 0 ? Socket(c, connected: true) : nil
    }

    /// Whatever has arrived, [count] bytes at most, waiting [timeout] seconds at most for the first of it.
    /// `.nothing`: nothing came in that time. `.ended`: the other end closed, the connection failed, or `close` was
    /// called here.
    func read(upTo count: Int, timeout: Double) -> Read {
        let r = Socket.ready(fd, POLLIN, timeout)
        if r == 0 { return .nothing }
        if r < 0 { return errno == EINTR ? .nothing : .ended }
        var buffer = [UInt8](repeating: 0, count: count)
        let n = buffer.withUnsafeMutableBytes { cRecv(fd, $0.baseAddress, count, 0) }
        if n > 0 { return .bytes(Array(buffer[0..<n])) }
        if n < 0 && (errno == EINTR || errno == EAGAIN) { return .nothing }
        return .ended
    }

    /// Sends all of [bytes]; false when the connection wouldn't take them (it's then of no more use).
    func write(_ bytes: [UInt8]) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { cSend(fd, $0.baseAddress! + sent, bytes.count - sent, noSignal) }
            if n > 0 { sent += n; continue }
            if n < 0 && errno == EINTR { continue }
            return false
        }
        return true
    }

    /// Ends the connection in both directions. Safe to call twice, and from any thread.
    func close() {
        _ = cShutdown(fd, Int32(SHUT_RDWR))
    }
}
