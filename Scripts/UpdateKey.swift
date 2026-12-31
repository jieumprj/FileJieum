import CryptoKit
import Foundation

// This tool is only built on the release Mac, never bundled in FileJieum.
@main
enum UpdateKey {
    static func main() {
        do { try run() }
        catch { fputs("업데이트 서명 실패. \(error.localizedDescription)\n", stderr); exit(1) }
    }

    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let fm = FileManager.default
        let folder = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                appropriateFor: nil, create: true).appendingPathComponent("FileJieum Release")
        let url = folder.appendingPathComponent("signing.key")
        if args == ["init"] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let key = Curve25519.Signing.PrivateKey()
            umask(0o077)
            try key.rawRepresentation.write(to: url, options: .withoutOverwriting)
            print(key.publicKey.rawRepresentation.base64EncodedString())
            return
        }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: url))
        let plist = try UpdateManifest.info(at: URL(fileURLWithPath: "Resources/Info.plist"))
        guard key.publicKey.rawRepresentation.base64EncodedString() == plist["FileJieumUpdateKey"] as? String
        else { throw UpdateFailure.invalid }
        if args == ["check"] { return }
        guard args.count == 2, let version = plist["CFBundleShortVersionString"] as? String,
              let build = plist["CFBundleVersion"] as? String else { throw UpdateFailure.invalid }
        let dmg = try Data(contentsOf: URL(fileURLWithPath: args[0]), options: .mappedIfSafe)
        var feed = UpdateManifest(version: version, build: build, sha256: UpdateManifest.digest(dmg), signature: Data())
        feed.signature = try key.signature(for: feed.message)
        try feed.verify(publicKey: key.publicKey.rawRepresentation)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(feed) + Data([10])
        try data.write(to: URL(fileURLWithPath: args[1]), options: .atomic)
    }
}
