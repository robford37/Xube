import Foundation

enum LocalNetwork {
    /// The IPv4 address that other devices on the home network can reach, preferring Ethernet and Wi-Fi.
    static func ipv4Address() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var candidates: [(name: String, address: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            let flags = Int32(bitPattern: interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let socketAddress = interface.ifa_addr, socketAddress.pointee.sa_family == UInt8(AF_INET) else { continue }

            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                socketAddress, socklen_t(socketAddress.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST
            ) == 0 else { continue }
            let address = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            candidates.append((String(cString: interface.ifa_name), address))
        }
        return best(of: candidates)
    }

    static func best(of candidates: [(name: String, address: String)]) -> String? {
        let usable = candidates.filter { PairingLink.isLocalHost($0.address) }
        let physical = usable.filter { $0.name.hasPrefix("en") }.sorted { $0.name < $1.name }
        // 169.254.x.x means the interface has no DHCP lease, so phones on Wi-Fi can't reach it.
        return (physical + usable).first { !$0.address.hasPrefix("169.254.") }?.address ?? physical.first?.address
    }
}
