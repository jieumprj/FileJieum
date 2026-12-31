import Foundation

/// One discovery session per window. The sidebar and both panes observe the same
/// servers and share requests, even when navigating away from a server view.
final class NetworkCatalog {
    private let discovery = NetworkDiscovery()
    private let lists = NSHashTable<NetworkList>.weakObjects()
    private var browsing = false
    private var treeOpen = false
    private var requests = [URL: ShareRequest]()
    private var warning: String?
    private(set) var hosts = [NetworkHost]()
    private(set) var mounts = [ShareMount]()
    var serversChanged: (() -> Void)?
    var sharesChanged: ((NetworkHost, [String]?) -> Void)?

    init() {
        discovery.changed = { [weak self] hosts, warning in self?.receive(hosts, warning: warning) }
    }

    func receive(_ found: [NetworkHost], warning: String?) {
        #if TESTING
        mounts = found.flatMap { host in
            host.shares.map { ShareMount(host: host, name: $0.lastPathComponent, volume: $0, account: "studio") }
        }
        #endif
        self.warning = warning
        hosts = NetworkHost.merged(found.filter { $0.address?.scheme == "smb" } + mounts.map(\.host))
        serversChanged?()
        for list in lists.allObjects where list.server == nil { list.receive(found, warning: warning) }
    }

    func volumesChanged() {
        #if !TESTING
        mounts = NetworkHost.connections().filter { $0.host.address?.scheme == "smb" }
        hosts = NetworkHost.merged(hosts.filter { $0.shares.isEmpty } + mounts.map(\.host))
        #endif
        if browsing { discovery.updateVolumes() }
        for list in lists.allObjects where list.server != nil { list.updateVolumes() }
    }

    func connections(to server: NetworkHost) -> [ShareMount] {
        mounts.filter { !$0.host.aliases.isDisjoint(with: server.aliases) }
    }

    func setTreeOpen(_ open: Bool) {
        treeOpen = open
        updateDiscovery()
    }

    func start(_ list: NetworkList) {
        let refresh = lists.contains(list) && list.server == nil
        lists.add(list)
        if let server = list.server {
            list.updateVolumes()
            fetch(server)
        } else {
            list.receive(hosts, warning: warning)
            updateDiscovery(refresh: refresh)
        }
    }

    func stop(_ list: NetworkList) {
        lists.remove(list)
        updateDiscovery()
    }

    private func updateDiscovery(refresh: Bool = false) {
        let needed = treeOpen || lists.allObjects.contains { $0.server == nil }
        guard needed != browsing || refresh else { return }
        browsing = needed
        if needed { discovery.start() } else { discovery.stop() }
    }

    #if TESTING
    private(set) var fetchCount = 0
    #endif
    func fetch(_ server: NetworkHost) {
        guard let address = connections(to: server).first?.host.address ?? server.address,
              address.scheme == "smb", requests[address] == nil else { return }
        #if TESTING
        fetchCount += 1
        #else
        let request = ShareRequest()
        requests[address] = request
        request.load(address) { [weak self] names in
            guard let self else { return }
            self.requests[address] = nil
            self.receiveShares(names, for: server)
        }
        #endif
    }

    func receiveShares(_ names: [String]?, for server: NetworkHost) {
        sharesChanged?(server, names)
        for list in lists.allObjects {
            guard let other = list.server, !other.aliases.isDisjoint(with: server.aliases) else { continue }
            list.receiveShares(names)
        }
    }

    deinit {
        for request in requests.values { request.cancel() }
    }
}
