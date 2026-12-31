import AppKit
import Darwin
import Network
import SystemConfiguration

/// One Finder-style computer row may represent several services and mounted shares.
struct NetworkHost {
    var name: String
    var address: URL?
    var aliases: Set<String>
    var shares: [URL]
    private var priority: Int

    init(name: String, host: String?, scheme: String = "smb", port: Int? = nil,
         addresses: [String] = [], shares: [URL] = [], windows: Bool = false) {
        self.name = Self.displayName(name)
        self.shares = shares
        // Prefer SMB, then the advertised name, then the responder over a mount alias.
        priority = (scheme == "smb" ? 4 : 0) + (windows ? 1 : shares.isEmpty ? 2 : 0)
        var components = URLComponents()
        components.scheme = scheme
        if let host, !host.isEmpty, host.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?#%\\").union(.whitespacesAndNewlines)) == nil {
            components.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if let port, (1...65535).contains(port), port != (scheme == "smb" ? 445 : 548) { components.port = port }
            address = components.url
        }
        aliases = Set((addresses + [host].compactMap { $0 }).map(Self.key))
        if aliases.isEmpty { aliases.insert("volume:" + (shares.first?.path ?? name)) }
    }

    // macOS can record a Bonjour service instance instead of a host in the mount table.
    static func displayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        for suffix in ["._smb._tcp.local", "._afpovertcp._tcp.local", ".local"]
            where trimmed.lowercased().hasSuffix(suffix) && trimmed.count > suffix.count {
            return String(trimmed.dropLast(suffix.count))
        }
        return name
    }

    static func key(_ host: String) -> String {
        let lower = displayName(host).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return lower
    }

    static func merged(_ sources: [NetworkHost]) -> [NetworkHost] {
        var hosts: [NetworkHost] = []
        for var host in sources {
            for i in hosts.indices.reversed() where !host.aliases.isDisjoint(with: hosts[i].aliases) {
                let existing = hosts.remove(at: i)
                host.aliases.formUnion(existing.aliases)
                host.shares = Array(Set(host.shares + existing.shares)).sorted {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
                if existing.address != nil && (host.address == nil || existing.priority > host.priority) {
                    host.priority = existing.priority
                    host.name = existing.name
                    host.address = existing.address
                }
            }
            hosts.append(host)
        }
        return hosts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func mounted() -> [NetworkHost] { connections().map(\.host) }

    static func connections() -> [ShareMount] {
        // A server may be asleep. Read the cached mount table without querying the share.
        var table: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&table, MNT_NOWAIT)
        guard let table else { return [] }
        defer { free(table) }
        func string<T>(_ field: inout T) -> String {
            withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        return (0..<Int(count)).compactMap { index in
            var entry = table[index]
            guard entry.f_flags & UInt32(MNT_LOCAL | MNT_DONTBROWSE) == 0 else { return nil }
            let kind = string(&entry.f_fstypename)
            guard !["devfs", "autofs", "map", "fdesc"].contains(kind) else { return nil }
            let volume = URL(fileURLWithPath: string(&entry.f_mntonname), isDirectory: true)
            let source = string(&entry.f_mntfromname)
            let scheme = kind == "afpfs" ? "afp" : "smb"
            let remote = ["smbfs", "afpfs"].contains(kind) && source.hasPrefix("//")
                ? URLComponents(string: scheme + ":" + source) : nil
            // Keep the account label local to the server view. Never put it in a URL.
            let host = NetworkHost(name: remote?.host ?? volume.lastPathComponent, host: remote?.host,
                                   scheme: scheme, port: remote?.port, shares: [volume])
            let name = remote?.path.split(separator: "/").first.map(String.init) ?? volume.lastPathComponent
            let account = remote?.user?.split(separator: ";").last.map(String.init)
            return ShareMount(host: host, name: name, volume: volume, account: account)
        }
    }
}

final class NetworkDiscovery: NSObject, NetServiceDelegate {
    var changed: (([NetworkHost], String?) -> Void)?
    private var browsers = [NWBrowser]()
    private var unavailable = Set<String>()
    private var services = [NetService]()
    private var mounted = [NetworkHost]()
    private var pcs = [String: NetworkHost]()
    private var windows: WindowsDiscovery?
    private var issue: String?
    private var revision = 0

    func start() {
        stop()
        issue = nil
        #if !TESTING
        updateVolumes()
        for type in ["_smb._tcp", "_afpovertcp._tcp"] {
            let browser = NWBrowser(for: .bonjour(type: type, domain: "local."), using: .tcp)
            browsers.append(browser)
            browser.stateUpdateHandler = { [weak self, weak browser] state in
                guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                switch state {
                case .waiting, .failed: self.unavailable.insert(type)
                case .ready: self.unavailable.remove(type)
                default: return
                }
                self.publish()
            }
            browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
                guard let self, let browser, self.browsers.contains(where: { $0 === browser }) else { return }
                let names = Set(results.compactMap { result -> String? in
                    guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                    return name
                })
                self.updateServices(type: type + ".", names: names)
            }
            browser.start(queue: .main)
        }
        let discovery = WindowsDiscovery()
        windows = discovery
        discovery.start { [weak self] computers in
            self?.pcs = computers
            self?.publish()
        }
        #endif
    }

    func stop() {
        revision += 1
        for browser in browsers { browser.cancel() }
        unavailable.removeAll()
        for service in services { service.delegate = nil; service.stop() }
        browsers.removeAll()
        services.removeAll()
        pcs.removeAll()
        mounted.removeAll()
        windows?.stop()
        windows = nil
    }
    deinit { stop() }

    func updateVolumes() {
        #if !TESTING
        revision += 1
        let token = revision
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = NetworkHost.mounted()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == token else { return }
                self.mounted = result
                self.publish()
            }
        }
        #endif
    }

    private func publish() {
        let local = (SCDynamicStoreCopyLocalHostName(nil) as String?).map(NetworkHost.key)
        let resolved = services.compactMap { service -> NetworkHost? in
            guard let host = service.hostName, !host.isEmpty, NetworkHost.key(host) != local else { return nil }
            let ips = (service.addresses ?? []).compactMap { bytes -> String? in
                bytes.withUnsafeBytes { data in
                    guard let pointer = data.baseAddress, data.count >= MemoryLayout<sockaddr>.size else { return nil }
                    let address = pointer.assumingMemoryBound(to: sockaddr.self)
                    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    guard getnameinfo(address, socklen_t(data.count), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
                    return String(cString: buffer)
                }
            }
            return NetworkHost(name: service.name, host: host, scheme: service.type.hasPrefix("_smb.") ? "smb" : "afp",
                               port: service.port, addresses: ips + [service.name + "." + service.type + service.domain])
        }
        let warning = unavailable.isEmpty ? issue : "네트워크 연결과 시스템 설정의 로컬 네트워크 접근 권한을 확인하세요."
        changed?(NetworkHost.merged(resolved + Array(pcs.values) + mounted), warning)
    }

    private func updateServices(type: String, names: Set<String>) {
        services.removeAll { service in
            guard service.type == type, !names.contains(service.name) else { return false }
            service.delegate = nil
            service.stop()
            return true
        }
        for name in names where !services.contains(where: { $0.type == type && $0.name == name }) {
            let service = NetService(domain: "local.", type: type, name: name)
            services.append(service)
            service.delegate = self
            service.resolve(withTimeout: 6)
        }
        publish()
    }
    func netServiceDidResolveAddress(_ sender: NetService) { publish() }
    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        issue = "일부 서버 주소를 확인하지 못했습니다. 다시 검색하세요."
        publish()
    }
}
