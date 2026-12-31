import CryptoKit
import Foundation

enum UpdateFailure: LocalizedError {
    case invalid, connection, install, changed
    var errorDescription: String? {
        switch self {
        case .invalid: return "업데이트 서명이나 파일 정보를 확인할 수 없습니다."
        case .connection: return "GitHub에서 업데이트 정보를 가져오지 못했습니다. 잠시 후 다시 시도하세요."
        case .install: return "설치할 수 없습니다. 응용 프로그램 폴더의 쓰기 권한과 여유 공간을 확인하세요."
        case .changed: return "실행 중에 설치된 앱이 변경되었습니다. 다시 실행해 주세요."
        }
    }
}

struct UpdateManifest: Codable {
    let version: String
    let build: String
    let sha256: String
    var signature: Data

    static let latest = URL(string: "https://raw.githubusercontent.com/jieumprj/FileJieum/main/Updates/latest.json")!
    static let releases = URL(string: "https://github.com/jieumprj/FileJieum/releases/latest")!
    var download: URL {
        URL(string: "https://github.com/jieumprj/FileJieum/releases/download/v\(version)/FileJieum-\(version)-universal.dmg")!
    }

    var message: Data { Data("FileJieum-v1\n\(version)\n\(build)\n\(sha256)\n".utf8) }

    static func components(_ version: String) throws -> [Int] {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard (2...3).contains(parts.count), numbers.count == parts.count,
              numbers.allSatisfy({ $0 >= 0 }), numbers.map(String.init).joined(separator: ".") == version
        else { throw UpdateFailure.invalid }
        return numbers.count == 2 ? numbers + [0] : numbers
    }

    func verify(publicKey: Data) throws {
        _ = try Self.components(version)
        guard let n = Int(build), n > 0, String(n) == build,
              sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signature, for: message) else { throw UpdateFailure.invalid }
    }

    func isNewer(than version: String, build: String) throws -> Bool {
        guard let old = Int(build), let new = Int(self.build) else { throw UpdateFailure.invalid }
        return try Self.components(version).lexicographicallyPrecedes(Self.components(self.version)) && new > old
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func info(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw UpdateFailure.invalid }
        return info
    }
}
