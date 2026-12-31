import AppKit
import CryptoKit

@MainActor
func checkUpdates() throws {
    func expect(_ condition: Bool, _ label: String) {
        guard condition else { print("FAIL", label); exit(1) }
        print("OK", label)
    }
    let key = Curve25519.Signing.PrivateKey()
    var feed = UpdateManifest(version: "0.10", build: "17", sha256: UpdateManifest.digest(Data()), signature: Data())
    feed.signature = try key.signature(for: feed.message)
    let decoded = try JSONDecoder().decode(UpdateManifest.self, from: JSONEncoder().encode(feed))
    try decoded.verify(publicKey: key.publicKey.rawRepresentation)
    expect(try decoded.isNewer(than: "0.9.9", build: "16"), "numeric release version comparison")
    expect(try !decoded.isNewer(than: "0.10.0", build: "16"), "equivalent release ignored")
    expect(try !decoded.isNewer(than: "0.11", build: "15"), "older release ignored")
    expect(try !decoded.isNewer(than: "0.9", build: "18"), "build downgrade blocked")
    expect(decoded.download.absoluteString == "https://github.com/jieumprj/FileJieum/releases/download/v0.10/FileJieum-0.10-universal.dmg", "pinned GitHub download location")
    for invalid in ["0.3-beta", "../3", "1.2.3.4", "1..2", "-1.0", "0.2/foo"] {
        expect((try? UpdateManifest.components(invalid)) == nil, "invalid release ignored \(invalid)")
    }
    let altered = UpdateManifest(version: "0.11", build: feed.build, sha256: feed.sha256, signature: feed.signature)
    expect((try? altered.verify(publicKey: key.publicKey.rawRepresentation)) == nil, "tampered manifest rejected")
    expect((try? feed.verify(publicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)) == nil, "untrusted key rejected")
    let menu = NSApp.mainMenu!.items[0].submenu!
    let toggle = menu.item(withTitle: "시작 시 자동 업데이트")!
    expect(menu.item(withTitle: "업데이트 확인…") != nil && toggle.state == .on, "manual check and automatic updates enabled by default")
    menu.performActionForItem(at: menu.index(of: toggle))
    expect(defaults.bool(forKey: "disableAutomaticUpdates") && toggle.state == .off, "update opt-out persisted")
}
