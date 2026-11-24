import Foundation
import Network

struct DiscoveredEmbyServer: Identifiable, Equatable, Hashable, Sendable, Codable {
    let id: String
    let name: String
    let address: String

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case address = "Address"
    }

    var normalizedURL: URL? {
        MediaServerAdapterFactory.normalizedServerURL(address)
    }
}

/// Discovers Emby servers on the local network via UDP broadcast probe on port 7359.
/// Emby servers respond to the message "who is EmbyServer?" with JSON metadata:
/// {"Address": "http://192.168.1.50:8096", "Id": "...", "Name": "..."}
actor EmbyDiscoveryService {
    static let broadcastPort: UInt16 = 7359
    static let queryPayload = "who is EmbyServer?"

    private struct ServerPayload: Decodable {
        let address: String
        let id: String
        let name: String
        enum CodingKeys: String, CodingKey {
            case address = "Address"
            case id = "Id"
            case name = "Name"
        }
    }

    /// Discovers active Emby servers on the local subnet with a specified timeout.
    /// Safely handles network permissions, socket errors, or simulator restrictions by returning an empty list.
    static func discover(timeoutSeconds: TimeInterval = 2.0) async -> [DiscoveredEmbyServer] {
        await Task.detached(priority: .userInitiated) {
            discoverSync(timeout: timeoutSeconds)
        }.value
    }

    private static func discoverSync(timeout: TimeInterval) -> [DiscoveredEmbyServer] {
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return [] }
        defer { close(sock) }

        var broadcastEnable: Int32 = 1
        guard setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcastEnable, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            return []
        }

        // Set non-blocking / read timeout
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout.truncatingRemainder(dividingBy: 1)) * 1_000_000))
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = broadcastPort.bigEndian
        addr.sin_addr.s_addr = INADDR_BROADCAST.bigEndian

        let query = queryPayload
        let sent = query.withCString { cstr in
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    sendto(sock, cstr, strlen(cstr), 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return [] }

        var results: [DiscoveredEmbyServer] = []
        var seenIDs = Set<String>()
        let bufferSize = 2048
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            var srcAddr = sockaddr_in()
            var srcLen = socklen_t(MemoryLayout<sockaddr_in>.size)

            let received = withUnsafeMutablePointer(to: &srcAddr) { srcPtr in
                srcPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(sock, &buffer, bufferSize - 1, 0, saPtr, &srcLen)
                }
            }

            guard received > 0 else { break }
            buffer[received] = 0
            let data = Data(buffer[0..<received])

            if let parsed = try? JSONDecoder().decode(ServerPayload.self, from: data) {
                if seenIDs.insert(parsed.id).inserted {
                    results.append(DiscoveredEmbyServer(id: parsed.id, name: parsed.name, address: parsed.address))
                }
            }
        }

        return results
    }
}
