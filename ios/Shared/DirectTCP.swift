import Darwin
import Foundation

/// The caller is the app when disconnected, the packet tunnel provider
/// when connected. An ordinary provider socket is outside its own tunnel.
enum DirectTCP {
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 8
        q.qualityOfService = .utility
        return q
    }()

    static func measure(_ data: Data) async -> Int {
        guard data.count < 1024,
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              request["op"] as? String == "direct_tcp",
              let host = request["host"] as? String, !host.isEmpty, host.utf8.count <= 253,
              !host.contains("\0"),
              let port = request["port"] as? Int, (1...65535).contains(port) else { return 0 }
        return await withCheckedContinuation { continuation in
            queue.addOperation {
                continuation.resume(returning: resolve(host, port))
            }
        }
    }

    private static func resolve(_ host: String, _ port: Int) -> Int {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_family = AF_UNSPEC
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &first) == 0, let head = first else { return 65000 }
        defer { freeaddrinfo(head) }
        var current = first
        for _ in 0..<2 {
            guard let value = current?.pointee else { break }
            if let ms = probe(value, current == first && value.ai_next == nil ? 2500 : 1250) { return ms }
            current = value.ai_next
        }
        return 65000
    }

    private static func probe(_ address: addrinfo, _ timeout: Int32) -> Int? {
        let fd = socket(address.ai_family, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return nil }
        let start = DispatchTime.now().uptimeNanoseconds
        if Darwin.connect(fd, address.ai_addr, address.ai_addrlen) != 0 {
            guard errno == EINPROGRESS else { return nil }
            var item = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard poll(&item, 1, timeout) > 0,
                  getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { return nil }
        }
        return max(1, Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
    }
}
