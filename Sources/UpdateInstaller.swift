import Foundation
import Darwin

// The staged bundle and the installed app must be on the same filesystem.
// Only swap them once the normal application termination checks have passed.
final class PreparedUpdate {
    let manifest: UpdateManifest
    private let root: URL
    private let target: URL
    private let staged: URL
    private let originalID: FileID
    private let fm = FileManager.default

    private struct FileID: Equatable {
        let device: dev_t
        let inode: ino_t
        init(_ app: URL) throws {
            var info = stat()
            guard lstat(app.appendingPathComponent("Contents/MacOS/FileJieum").path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG else { throw UpdateFailure.changed }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private static func tool(_ path: String, _ args: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.standardOutput = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw UpdateFailure.install }
    }

    static func validate(_ app: URL, manifest: UpdateManifest, publicKey: Data) throws {
        let info = try UpdateManifest.info(at: app.appendingPathComponent("Contents/Info.plist"))
        guard info["CFBundleIdentifier"] as? String == "kr.filejieum.explorer",
              info["CFBundleExecutable"] as? String == "FileJieum",
              info["CFBundleShortVersionString"] as? String == manifest.version,
              info["CFBundleVersion"] as? String == manifest.build,
              info["FileJieumUpdateKey"] as? String == publicKey.base64EncodedString(),
              let minimum = info["LSMinimumSystemVersion"] as? String,
              let os = try? UpdateManifest.components(minimum),
              ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: os[0], minorVersion: os[1], patchVersion: os[2])),
              try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw UpdateFailure.invalid }
        try tool("/usr/bin/codesign", ["--verify", "--strict", "--deep", app.path])
    }

    init(manifest: UpdateManifest, publicKey: Data, dmg: URL, target: URL) throws {
        try manifest.verify(publicKey: publicKey)
        guard UpdateManifest.digest(try Data(contentsOf: dmg, options: .mappedIfSafe)) == manifest.sha256
        else { throw UpdateFailure.invalid }
        self.manifest = manifest
        self.target = target
        originalID = try FileID(target)
        let old = try UpdateManifest.info(at: target.appendingPathComponent("Contents/Info.plist"))
        guard old["CFBundleIdentifier"] as? String == "kr.filejieum.explorer",
              let version = old["CFBundleShortVersionString"] as? String, let build = old["CFBundleVersion"] as? String,
              try manifest.isNewer(than: version, build: build) else { throw UpdateFailure.changed }
        guard fm.isWritableFile(atPath: target.deletingLastPathComponent().path),
              try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw UpdateFailure.install }
        root = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        staged = root.appendingPathComponent("FileJieum.app", isDirectory: true)
        do {
            try Task.checkCancellation()
            let mount = root.appendingPathComponent("disk", isDirectory: true)
            try fm.createDirectory(at: mount, withIntermediateDirectories: false)
            try Self.tool("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, dmg.path])
            defer { try? Self.tool("/usr/bin/hdiutil", ["detach", mount.path]) }
            try Task.checkCancellation()
            try Self.tool("/usr/bin/ditto", [mount.appendingPathComponent("FileJieum.app").path, staged.path])
            try Self.validate(staged, manifest: manifest, publicKey: publicKey)
        } catch {
            try? fm.removeItem(at: root)
            throw error
        }
    }

    deinit { try? fm.removeItem(at: root) }

    func install(restart: Bool) throws {
        guard try FileID(target) == originalID else { throw UpdateFailure.changed }
        try Self.tool("/usr/bin/codesign", ["--verify", "--strict", "--deep", staged.path])
        guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateFailure.install }
        if restart {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/bin/sh")
            // Wait until Launch Services can no longer reactivate the old process.
            open.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$2""#,
                              "relaunch", String(getpid()), target.path]
            do { try open.run() }
            catch {
                if renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 { throw error }
                throw UpdateFailure.changed
            }
        }
    }
}
