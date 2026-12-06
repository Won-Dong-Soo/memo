import Foundation
import CryptoKit

enum VaultError: LocalizedError {
    case encryptionFailed
    case missing

    var errorDescription: String? {
        switch self {
        case .encryptionFailed: return L10n.t("볼트 암호화에 실패했습니다.", "Vault encryption failed.")
        case .missing: return L10n.t("볼트에 저장된 본문을 찾지 못했습니다.", "Could not find the vaulted text.")
        }
    }
}

/// ⑪ #private / #vault 메모는 카카오로 보내지 않고 AES-GCM으로 암호화해 로컬에만 보관합니다.
enum VaultStore {
    private static let keyAccount = "vault-key"

    static var directory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoToKakao/Vault", isDirectory: true)
    }

    static func save(_ text: String, id: UUID) throws {
        let key = try encryptionKey()
        guard let sealed = try? AES.GCM.seal(Data(text.utf8), using: key),
              let combined = sealed.combined else {
            throw VaultError.encryptionFailed
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try combined.write(to: fileURL(id), options: .atomic)
    }

    static func load(id: UUID) throws -> String? {
        guard FileManager.default.fileExists(atPath: fileURL(id).path) else { return nil }
        let data = try Data(contentsOf: fileURL(id))
        let box = try AES.GCM.SealedBox(combined: data)
        let opened = try AES.GCM.open(box, using: try encryptionKey())
        return String(data: opened, encoding: .utf8)
    }

    static func contains(id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(id).path)
    }

    static func delete(id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    private static func fileURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).bin")
    }

    private static func encryptionKey() throws -> SymmetricKey {
        if let raw = KeychainStore.read(account: keyAccount),
           let data = Data(base64Encoded: raw),
           data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        KeychainStore.save(data.base64EncodedString(), account: keyAccount)
        return key
    }
}
