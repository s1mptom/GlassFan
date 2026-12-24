import Foundation
import Testing
import FanKit
@testable import fanctld

@Suite("Socket server")
struct SocketServerTests {
    /// The control loop does the sending, so a client that never reads used to stop it.
    @Test("a client that has stopped reading, or hardly reads, is let go, not waited for",
          arguments: [false, true])
    func silentClient(trickles: Bool) throws {
        let path = NSTemporaryDirectory() + "gf-\(UUID().uuidString.prefix(8)).sock"
        let server = SocketServer(path: path)
        let connected = DispatchSemaphore(value: 0)
        server.onConnect = { _ in connected.signal() }
        try server.start()
        defer { server.stop() }

        let client = try connect(to: path)
        defer { close(client) }
        #expect(connected.wait(timeout: .now() + 5) == .success)

        // Far more than the socket's buffers hold.
        let message = DaemonMessage.history((0..<5000).map {
            HistorySample(t: Double($0), temps: ["TCMz": 60, "TCMb": 55], fanRPM: [2000, 2100])
        })
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            for _ in 0..<3 { server.broadcast(message) }
            sent.signal()
        }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        let deadline = DispatchTime.now() + 6
        var done = DispatchTimeoutResult.timedOut
        while done == .timedOut, .now() < deadline {
            if trickles { _ = recv(client, &chunk, 4096, MSG_DONTWAIT) }
            done = sent.wait(timeout: .now() + 0.1)
        }
        #expect(done == .success)

        // And let go for good: what was already sent, then the end of it.
        var patience = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        var received = 1
        while received > 0 { received = recv(client, &chunk, chunk.count, 0) }
        #expect(received == 0)
    }

    private func connect(to path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return fd
    }
}
