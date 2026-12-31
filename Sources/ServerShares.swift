import Foundation

/// A share name on the server can differ from its local mount point (e.g. home-1).
struct ShareMount {
    let host: NetworkHost
    let name: String
    let volume: URL
    let account: String?
}

struct ServerShare {
    let name: String
    let volume: URL?

    static func rows(names: [String], mounts: [ShareMount]) -> [ServerShare] {
        var items = [String: ServerShare]()
        for name in names {
            items[name.lowercased()] = ServerShare(name: name, volume: nil)
        }
        for mount in mounts {
            let key = mount.name.lowercased()
            items[key] = ServerShare(name: items[key]?.name ?? mount.name, volume: mount.volume)
        }
        return items.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func url(on server: URL, name: String) -> URL? {
        guard server.scheme == "smb", !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/" + name
        return parts.url
    }
}

/// Run the macOS share browser only after a user opens an SMB server.
/// -N uses the system session without asking for a password in a terminal.
final class ShareRequest {
    private let task = Process()
    private var deadline: DispatchWorkItem?

    static func names(in output: String) -> [String] {
        // smbutil pads Share to 48 bytes and Type to 8. Keep spaces in share
        // names, and ignore comments, IPC pipes, printers and hidden shares.
        output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let type = fields.first(where: { field in
                line.utf8.distance(from: line.startIndex, to: field.startIndex) >= 48
            }), type == "Disk" else { return nil }
            let name = line[..<type.startIndex].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasSuffix("$"), !name.contains("/"), !name.contains("\\"),
                  name != ".", name != ".." else { return nil }
            return name
        }
    }

    func load(_ address: URL, completion: @escaping ([String]?) -> Void) {
        guard address.scheme == "smb", address.host != nil, address.user == nil, address.password == nil,
              address.path.isEmpty, address.query == nil, address.fragment == nil else { completion(nil); return }
        let output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/smbutil")
        task.arguments = ["view", "-N", String(address.absoluteString.dropFirst("smb:".count))]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.environment = ["LC_ALL": "C", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        do { try task.run() } catch { completion(nil); return }
        let limit = DispatchWorkItem { [weak self] in self?.cancel() }
        deadline = limit
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: limit)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, task] in
            let data = try? output.fileHandleForReading.readToEnd()
            task.waitUntilExit()
            let names = task.terminationStatus == 0 ? data.map { Self.names(in: String(decoding: $0, as: UTF8.self)) } : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.deadline?.cancel()
                completion(names)
            }
        }
    }

    func cancel() {
        deadline?.cancel()
        if task.isRunning { task.terminate() }
    }
}
