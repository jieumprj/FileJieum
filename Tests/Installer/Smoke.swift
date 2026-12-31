import Foundation

// Exercise the real DMG mounting, validation and swap only in a disposable folder.
@main
enum Smoke {
    static func main() async throws {
        let fm = FileManager.default
        let args = CommandLine.arguments
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("테스트 FileJieum.app")
        try fm.copyItem(at: URL(fileURLWithPath: args[1]), to: app)
        let plist = try UpdateManifest.info(at: URL(fileURLWithPath: "Resources/Info.plist"))
        let key = Data(base64Encoded: plist["FileJieumUpdateKey"] as! String)!
        let update: PreparedUpdate
        if args.count == 2 {
            let feed = try await Updater.latest(key)
            update = try await Updater.prepare(feed, publicKey: key, target: app)
        } else {
            let feed = try JSONDecoder().decode(UpdateManifest.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
            let bad = root.appendingPathComponent("bad.dmg")
            try Data("damaged".utf8).write(to: bad)
            do {
                _ = try PreparedUpdate(manifest: feed, publicKey: key, dmg: bad, target: app)
                fatalError("bad digest accepted")
            } catch UpdateFailure.invalid { print("OK corrupt DMG blocked") }
            update = try PreparedUpdate(manifest: feed, publicKey: key, dmg: URL(fileURLWithPath: args[3]), target: app)
        }
        try update.install(restart: false)
        try PreparedUpdate.validate(app, manifest: update.manifest, publicKey: key)
        do {
            try update.install(restart: false)
            fatalError("stale update accepted")
        } catch UpdateFailure.changed { print("OK stale replacement refused") }
        print("OK update installed and verified", update.manifest.version)
    }
}
