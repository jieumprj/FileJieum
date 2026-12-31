import Foundation
import Darwin

/// Windows computers can advertise their file-sharing presence through WS-Discovery
/// rather than Bonjour. Only listen for responses to this view's own multicast request.
final class WindowsDiscovery {
    private var sockets = [DispatchSourceRead]()
    private var timer: DispatchSourceTimer?
    private var found = [String: NetworkHost]()
    private var seen = Set<String>()
    private var changed: (([String: NetworkHost]) -> Void)?
    private var request = ""

    func start(_ changed: @escaping ([String: NetworkHost]) -> Void) {
        self.changed = changed
        search()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 30, repeating: 30)
        timer.setEventHandler { [weak self] in self?.search() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        closeListeners()
        request = ""
        changed = nil
    }
    deinit { stop() }
    private func closeListeners() {
        sockets.forEach { $0.cancel() }
        sockets.removeAll()
    }

    private func search() {
        closeListeners()
        seen.removeAll()
        let id = "urn:uuid:" + UUID().uuidString.lowercased()
        request = id
        let probe = """
        <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope"
          xmlns:a="http://schemas.xmlsoap.org/ws/2004/08/addressing"
          xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"
          xmlns:wsdp="http://schemas.xmlsoap.org/ws/2006/02/devprof">
          <s:Header><a:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</a:To>
          <a:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</a:Action>
          <a:ReplyTo><a:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</a:Address></a:ReplyTo>
          <a:MessageID>\(id)</a:MessageID></s:Header>
          <s:Body><d:Probe><d:Types>wsdp:Device</d:Types></d:Probe></s:Body>
        </s:Envelope>
        """
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return }
        defer { freeifaddrs(first) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == AF_INET,
                  let mask = interface.ifa_netmask, interface.ifa_flags & UInt32(IFF_UP | IFF_MULTICAST) == UInt32(IFF_UP | IFF_MULTICAST),
                  interface.ifa_flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0 else { continue }
            let local = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            let subnet = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            listen(local, mask: subnet, probe: Data(probe.utf8), id: id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.request == id else { return }
            self.closeListeners()
            self.found = self.found.filter { self.seen.contains($0.key) }
            self.changed?(self.found)
        }
    }

    private func listen(_ local: sockaddr_in, mask: UInt32, probe: Data, id: String) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        var sender = local.sin_addr
        var ttl: UInt8 = 1
        guard setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &sender, socklen_t(MemoryLayout<in_addr>.size)) == 0,
              setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, 1) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { close(fd); return }
        var group = sockaddr_in()
        group.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        group.sin_family = sa_family_t(AF_INET)
        group.sin_port = UInt16(3702).bigEndian
        group.sin_addr.s_addr = inet_addr("239.255.255.250")
        let send = {
            _ = withUnsafePointer(to: &group) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { dest in
                    probe.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, 0, dest, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            }
        }
        let listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        listener.setCancelHandler { close(fd) }
        listener.setEventHandler { [weak self] in
            guard let self, self.request == id else { return }
            var peer = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            var buffer = [UInt8](repeating: 0, count: 16384)
            let count = withUnsafeMutablePointer(to: &peer) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, 16384, 0, $0, &length)
                }
            }
            let source = peer.sin_addr.s_addr
            guard count > 0, source != local.sin_addr.s_addr,
                  source & mask == local.sin_addr.s_addr & mask,
                  Self.isComputer(Data(buffer.prefix(count)), request: id) else { return }
            var ipBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &peer.sin_addr, &ipBuffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return }
            let ip = String(cString: ipBuffer)
            guard self.seen.insert(ip).inserted else { return }
            if self.found[ip] == nil {
                self.found[ip] = NetworkHost(name: ip, host: ip, windows: true)
                self.changed?(self.found)
                self.resolve(peer, ip: ip, id: id)
            }
        }
        listener.resume()
        sockets.append(listener)
        send()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if self?.request == id && !listener.isCancelled { send() }
        }
    }

    // Do not follow URLs embedded in device announcements. Resolve only the local responder.
    private func resolve(_ peer: sockaddr_in, ip: String, id: String) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let code = withUnsafePointer(to: peer) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &name, socklen_t(NI_MAXHOST), nil, 0, NI_NAMEREQD)
                }
            }
            guard code == 0, let title = String(cString: name).split(separator: ".").first else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == id, self.found[ip] != nil else { return }
                self.found[ip]?.name = String(title)
                self.found[ip]?.aliases.insert(NetworkHost.key(String(title)))
                self.changed?(self.found)
            }
        }
    }

    static func isComputer(_ packet: Data, request: String) -> Bool {
        guard !request.isEmpty, packet.count <= 16384, let xml = String(data: packet, encoding: .utf8),
              !xml.contains("<!"), xml.contains("ProbeMatches") else { return false }
        let parser = XMLParser(data: packet)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        let result = DiscoveryReply()
        parser.delegate = result
        return parser.parse() && result.reference.caseInsensitiveCompare(request) == .orderedSame && result.computer
    }
}

private final class DiscoveryReply: NSObject, XMLParserDelegate {
    var reference = ""
    var computer = false
    private var value = ""
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) { value = "" }
    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "RelatesTo" { reference = value.trimmingCharacters(in: .whitespacesAndNewlines) }
        if elementName == "Types" {
            computer = computer || value.split(whereSeparator: { $0.isWhitespace }).contains { $0.split(separator: ":").last == "Computer" }
        }
    }
}
