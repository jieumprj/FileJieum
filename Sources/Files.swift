import Foundation

#if TESTING
let home = FileManager.default.temporaryDirectory.appendingPathComponent("FileJieumTests-" + UUID().uuidString, isDirectory: true).standardizedFileURL
let defaults = UserDefaults(suiteName: home.lastPathComponent)!
#else
let home = FileManager.default.homeDirectoryForCurrentUser
let defaults = UserDefaults.standard
#endif
let trash = home.appendingPathComponent(".Trash", isDirectory: true)
extension Notification.Name {
    static let columnWidthsChanged = Notification.Name("JieumColumnWidthsChanged")
    static let filesChanged = Notification.Name("JieumFilesChanged")
    static let favoritesChanged = Notification.Name("JieumFavoritesChanged")
}

struct Entry: Equatable {
    let url: URL
    let folder: Bool
    let size: Int64?
    let date: Date?
    let kind: String
    let tags: [String]
    var name: String { url.lastPathComponent }
    static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey, .tagNamesKey]
    init(_ url: URL) {
        self.url = url
        let v = try? url.resourceValues(forKeys: Self.keys)
        folder = (v?.isDirectory ?? url.hasDirectoryPath) && v?.isPackage != true
        size = folder ? nil : v?.fileSize.map(Int64.init)
        date = v?.contentModificationDate
        kind = v?.localizedTypeDescription ?? (folder ? "폴더" : url.pathExtension.uppercased())
        tags = v?.tagNames ?? []
    }
    // A fresh enumeration avoids reusing cached URLResourceValues from the last display.
    // Do not request tags, icons or file contents during a routine network check.
    static func hasChanges(in dir: URL, hidden: Bool, since entries: [Entry]) throws -> Bool {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys),
            options: hidden ? [] : [.skipsHiddenFiles])
        guard urls.count == entries.count else { return true }
        let previous = Dictionary(entries.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for url in urls {
            guard let entry = previous[url.lastPathComponent],
                  let values = try? url.resourceValues(forKeys: keys) else { return true }
            let folder = values.isDirectory == true && values.isPackage != true
            if folder != entry.folder || values.contentModificationDate != entry.date ||
                (!folder && values.fileSize.map(Int64.init) != entry.size) { return true }
        }
        return false
    }

    static func list(_ dir: URL, hidden: Bool) throws -> [Entry] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys),
            options: hidden ? [] : [.skipsHiddenFiles]).map { file in
                if file.deletingLastPathComponent().path == dir.path { return Entry(file) }
                return Entry(dir.appendingPathComponent(file.lastPathComponent, isDirectory: file.hasDirectoryPath))
            }
    }
}

struct Ordering: Equatable {
    var field = "name"
    var ascending = true

    static func saved(for directory: URL) -> Ordering {
        let key = "folderSort:" + directory.standardizedFileURL.path
        guard let record = defaults.dictionary(forKey: key),
              let field = record["field"] as? String, ["name", "date", "size", "kind"].contains(field),
              let ascending = record["ascending"] as? Bool else { return Ordering() }
        return Ordering(field: field, ascending: ascending)
    }

    func save(for directory: URL) {
        let key = "folderSort:" + directory.standardizedFileURL.path
        if self == Ordering() { defaults.removeObject(forKey: key) }
        else { defaults.set(["field": field, "ascending": ascending], forKey: key) }
    }

    func before(_ a: Entry, _ b: Entry) -> Bool {
        // Only reverse the order within each group, never the folder/file boundary.
        if a.folder != b.folder { return a.folder }
        switch field {
        case "size" where a.size != b.size: return ((a.size ?? -1) < (b.size ?? -1)) == ascending
        case "date" where a.date != b.date: return ((a.date ?? .distantPast) < (b.date ?? .distantPast)) == ascending
        case "kind" where a.kind != b.kind: return (a.kind < b.kind) == ascending
        default: return a.name.localizedStandardCompare(b.name) == (ascending ? .orderedAscending : .orderedDescending)
        }
    }
}

struct FileIssue: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum Change {
    case copy(URL, URL), move(URL, URL), create(URL), trashItem(URL)
    var source: URL {
        switch self {
        case .copy(let u, _), .move(let u, _), .create(let u), .trashItem(let u): return u
        }
    }
    var output: URL? {
        switch self {
        case .copy(_, let u), .move(_, let u), .create(let u): return u
        case .trashItem: return nil
        }
    }
    // FileManager refuses occupied destinations. Never remove an existing target to resolve a conflict.
    func run() throws -> Change? {
        let fm = FileManager.default
        switch self {
        case .create(let url):
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            return .trashItem(url)
        case .trashItem(let src):
            var actual: NSURL?
            try fm.trashItem(at: src, resultingItemURL: &actual)
            return actual.map { .move($0 as URL, src) }
        case .copy(let src, let dst), .move(let src, let dst):
            let resolved = src.resolvingSymlinksInPath().standardizedFileURL.path
            let parent = dst.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            guard resolved != "/", parent != resolved, !parent.hasPrefix(resolved + "/") else {
                throw FileIssue("폴더를 자기 자신이나 하위 폴더에 넣을 수 없습니다.")
            }
            if case .copy = self {
                try fm.copyItem(at: src, to: dst)
                return .trashItem(dst)
            }
            try fm.moveItem(at: src, to: dst)
            return .move(dst, src)
        }
    }
}

func validName(_ name: String) -> Bool {
    !["", ".", ".."].contains(name.trimmingCharacters(in: .whitespacesAndNewlines)) &&
    !name.contains("/") && !name.contains("\0")
}

func availableName(_ dst: URL, reserved: Set<String> = []) -> URL {
    let base = dst.deletingPathExtension().lastPathComponent
    let ext = dst.pathExtension.isEmpty ? "" : "." + dst.pathExtension
    var result = dst
    var n = 2
    while FileManager.default.fileExists(atPath: result.path) || reserved.contains(result.path.lowercased()) {
        result = dst.deletingLastPathComponent().appendingPathComponent("\(base) \(n)\(ext)")
        n += 1
    }
    return result
}

struct Favorites {
    static var paths: [String] {
        get { defaults.stringArray(forKey: "favorites") ?? ["/Applications", home.path + "/Desktop", home.path + "/Downloads"] }
        set {
            defaults.set(newValue, forKey: "favorites")
            NotificationCenter.default.post(name: .favoritesChanged, object: nil)
        }
    }
    static func add(_ urls: [URL], at index: Int? = nil) {
        var list = paths
        var offset = min(max(0, index ?? list.count), list.count)
        for url in urls where Entry(url).folder {
            if let i = list.firstIndex(of: url.path) {
                if index == nil { continue }
                list.remove(at: i)
                if i < offset { offset -= 1 }
            }
            list.insert(url.path, at: offset)
            offset += 1
        }
        paths = list
    }
}
