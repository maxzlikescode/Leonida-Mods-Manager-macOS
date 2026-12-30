import Darwin
import Foundation

/// Zero-dependency UPnP IGD TCP port mapper using built-in Darwin UDP sockets and URLSession.
/// Runs strictly between the host player's Mac and their own local router — no external server.
final class UPnPPortMapper: @unchecked Sendable {
    struct Mapping: Sendable {
        let controlURL: URL
        let serviceType: String
        let externalPort: UInt16
        let externalIPv4: String
    }

    enum MapperError: LocalizedError {
        case noLocalIP
        case routerNotFound
        case serviceNotFound
        case mappingRejected(String)
        case noExternalIP
        case cgnatDetected

        var errorDescription: String? {
            switch self {
            case .noLocalIP:
                return "No active Wi-Fi or Ethernet address found."
            case .routerNotFound:
                return "No UPnP router responded. UPnP may be disabled in your router settings."
            case .serviceNotFound:
                return "Router does not advertise UPnP port forwarding."
            case .mappingRejected(let msg):
                return "Router rejected automatic port forwarding (\(msg))."
            case .noExternalIP:
                return "Router did not return a public IPv4 address."
            case .cgnatDetected:
                return "Your ISP appears to use CGNAT (private WAN address). Use same Wi-Fi, Tailscale, or playit.gg."
            }
        }
    }

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4
        cfg.timeoutIntervalForResource = 6
        return URLSession(configuration: cfg)
    }()

    /// Maps `localPort` (TCP) on the local router via UPnP IGD and returns the mapping handle.
    func mapTCPPort(_ localPort: UInt16, description: String = "LeonidaModLoader") async throws -> Mapping {
        guard let localIP = Self.detectLANIPv4() else {
            throw MapperError.noLocalIP
        }
        guard let locationURL = Self.discoverGatewayLocation() else {
            throw MapperError.routerNotFound
        }
        let (controlURL, serviceType) = try await fetchControlURL(from: locationURL)
        try await addPortMapping(
            controlURL: controlURL,
            serviceType: serviceType,
            internalIP: localIP,
            port: localPort,
            description: description
        )
        let extIP = try await getExternalIP(controlURL: controlURL, serviceType: serviceType)
        guard !Self.isPrivateOrCGNAT(extIP) else {
            await unmap(Mapping(controlURL: controlURL, serviceType: serviceType, externalPort: localPort, externalIPv4: extIP))
            throw MapperError.cgnatDetected
        }
        return Mapping(
            controlURL: controlURL,
            serviceType: serviceType,
            externalPort: localPort,
            externalIPv4: extIP
        )
    }

    /// Best-effort cleanup removing the port mapping from the router when hosting stops.
    func unmap(_ mapping: Mapping) async {
        let body = """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:DeletePortMapping xmlns:u="\(mapping.serviceType)">
              <NewRemoteHost></NewRemoteHost>
              <NewExternalPort>\(mapping.externalPort)</NewExternalPort>
              <NewProtocol>TCP</NewProtocol>
            </u:DeletePortMapping>
          </s:Body>
        </s:Envelope>
        """
        _ = try? await sendSOAP(
            to: mapping.controlURL,
            serviceType: mapping.serviceType,
            action: "DeletePortMapping",
            body: body
        )
    }

    // MARK: - SSDP Discovery

    private static func discoverGatewayLocation() -> URL? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = UInt16(1900).bigEndian
        inet_pton(AF_INET, "239.255.255.250", &dest.sin_addr)

        let targets = [
            "urn:schemas-upnp-org:device:InternetGatewayDevice:1",
            "urn:schemas-upnp-org:service:WANIPConnection:1",
            "urn:schemas-upnp-org:service:WANPPPConnection:1",
        ]

        for st in targets {
            let msg = [
                "M-SEARCH * HTTP/1.1",
                "HOST: 239.255.255.250:1900",
                "MAN: \"ssdp:discover\"",
                "MX: 2",
                "ST: \(st)",
                "",
                "",
            ].joined(separator: "\r\n")

            msg.withCString { ptr in
                withUnsafePointer(to: &dest) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        _ = sendto(fd, ptr, strlen(ptr), 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            let n = recv(fd, &buffer, buffer.count - 1, 0)
            if n <= 0 { continue }
            buffer[n] = 0
            let response = String(cString: buffer)
            for line in response.components(separatedBy: "\r\n") {
                if line.lowercased().hasPrefix("location:") {
                    let raw = line.dropFirst("location:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let url = URL(string: raw),
                       let scheme = url.scheme?.lowercased(),
                       (scheme == "http" || scheme == "https"),
                       let host = url.host,
                       Self.isPrivateLANIPv4(host) {
                        return url
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Description XML + SOAP Calls

    private func fetchControlURL(from location: URL) async throws -> (URL, String) {
        let (data, _) = try await session.data(from: location)
        guard let xml = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw MapperError.serviceNotFound
        }
        let serviceTypes = [
            "urn:schemas-upnp-org:service:WANIPConnection:2",
            "urn:schemas-upnp-org:service:WANIPConnection:1",
            "urn:schemas-upnp-org:service:WANPPPConnection:1",
        ]
        for st in serviceTypes {
            guard let serviceRange = xml.range(of: st) else { continue }
            let after = xml[serviceRange.upperBound...]
            let section = after.range(of: "</service>").map { String(after[..<$0.lowerBound]) } ?? String(after.prefix(800))
            if let controlRaw = Self.xmlTagValue("controlURL", in: section) {
                let resolved: URL?
                if controlRaw.lowercased().hasPrefix("http") {
                    resolved = URL(string: controlRaw)
                } else {
                    resolved = URL(string: controlRaw, relativeTo: location)?.absoluteURL
                }
                if let resolved,
                   resolved.scheme?.lowercased() == location.scheme?.lowercased(),
                   resolved.host == location.host {
                    return (resolved, st)
                }
            }
        }
        throw MapperError.serviceNotFound
    }

    private func addPortMapping(
        controlURL: URL,
        serviceType: String,
        internalIP: String,
        port: UInt16,
        description: String
    ) async throws {
        let body = """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:AddPortMapping xmlns:u="\(serviceType)">
              <NewRemoteHost></NewRemoteHost>
              <NewExternalPort>\(port)</NewExternalPort>
              <NewProtocol>TCP</NewProtocol>
              <NewInternalPort>\(port)</NewInternalPort>
              <NewInternalClient>\(internalIP)</NewInternalClient>
              <NewEnabled>1</NewEnabled>
              <NewPortMappingDescription>\(description)</NewPortMappingDescription>
              <NewLeaseDuration>7200</NewLeaseDuration>
            </u:AddPortMapping>
          </s:Body>
        </s:Envelope>
        """
        let (_, status) = try await sendSOAP(to: controlURL, serviceType: serviceType, action: "AddPortMapping", body: body)
        guard (200...299).contains(status) else {
            throw MapperError.mappingRejected("HTTP \(status)")
        }
    }

    private func getExternalIP(controlURL: URL, serviceType: String) async throws -> String {
        let body = """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:GetExternalIPAddress xmlns:u="\(serviceType)"></u:GetExternalIPAddress>
          </s:Body>
        </s:Envelope>
        """
        let (resp, status) = try await sendSOAP(to: controlURL, serviceType: serviceType, action: "GetExternalIPAddress", body: body)
        guard (200...299).contains(status),
              let ip = Self.xmlTagValue("NewExternalIPAddress", in: resp),
              !ip.isEmpty, ip != "0.0.0.0" else {
            throw MapperError.noExternalIP
        }
        return ip
    }

    private func sendSOAP(to url: URL, serviceType: String, action: String, body: String) async throws -> (String, Int) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPAction")
        req.httpBody = body.data(using: .utf8)
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        return (text, status)
    }

    // MARK: - Helpers

    private static func xmlTagValue(_ tag: String, in xml: String) -> String? {
        let open = "<\(tag)>"
        let close = "</\(tag)>"
        guard let r1 = xml.range(of: open), let r2 = xml.range(of: close, range: r1.upperBound..<xml.endIndex) else {
            return nil
        }
        return xml[r1.upperBound..<r2.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strict RFC1918 private LAN IPv4 check to block SSRF / external SSDP spoofing.
    static func isPrivateLANIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4 else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 10 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        return false
    }

    static func isPrivateOrCGNAT(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4 else { return true }
        let (a, b) = (parts[0], parts[1])
        if a == 10 || a == 127 || a == 0 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 100 && (64...127).contains(b) { return true } // RFC 6598 CGNAT
        return false
    }

    static func detectLANIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = current.pointee
            let flags = Int32(iface.ifa_flags)
            if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0,
               let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    let name = String(cString: iface.ifa_name)
                    if name == "en0" || name == "en1" { return ip }
                    if fallback == nil { fallback = ip }
                }
            }
            ptr = iface.ifa_next
        }
        return fallback
    }
}
