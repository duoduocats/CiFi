import Foundation
import CryptoKit
import Security

/// Maintainer utility only. The public pin is ANSI X9.63, the detached signature is DER.
@main
private enum SignUpdate {
    private static let tag = Data("com.duoduocat.cifi.release-signing.v1".utf8)
    private static let algorithm = SecKeyAlgorithm.ecdsaSignatureMessageX962SHA256

    private struct Failure: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    static func main() {
        do { try run() }
        catch {
            let detail = (error as? Failure)?.reason ?? "Invalid input or file operation failed."
            FileHandle.standardError.write(Data(("CiFi signing: " + detail + "\n").utf8))
            exit(1)
        }
    }

    private static func run() throws {
        let args = CommandLine.arguments
        if args.count == 3 && args[2] == "test" {
            try test()
            return
        }
        guard (args.count == 3 && args[2] == "init") || (args.count == 4 && args[2] == "sign") else {
            throw Failure("Usage: Scripts/sign-update.sh init | sign <CiFi-version-universal.dmg> | test")
        }
        let info = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        guard let plist = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == "com.duoduocat.cifi" else {
            throw Failure("Expected CiFi Info.plist.")
        }
        let pin = (plist["CiFiUpdatePublicKey"] as? String) ?? ""
        let key: SecKey
        if let existing = try savedKey() {
            key = existing
        } else {
            guard args[2] == "init", pin.isEmpty, plist["CiFiUpdatePublicKey"] == nil || plist["CiFiUpdatePublicKey"] as? String == "" else {
                throw Failure("No signing key in this Keychain. Use the original release Mac.")
            }
            _ = try makeKey(persistent: true)
            guard let saved = try savedKey() else { throw Failure("Cannot reopen the new signing key.") }
            key = saved
        }

        let publicBytes = try publicRepresentation(key)
        if args[2] == "init" {
            guard pin.isEmpty || publicBytes.base64EncodedString() == pin else {
                throw Failure("This Keychain entry differs from the existing public key.")
            }
            print(publicBytes.base64EncodedString())
            return
        }
        guard publicBytes.base64EncodedString() == pin else {
            throw Failure("The Keychain public key must match CiFiUpdatePublicKey in Info.plist.")
        }

        let url = URL(fileURLWithPath: args[3]).standardizedFileURL
        let file = url.lastPathComponent
        guard file.range(of: #"^CiFi-(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}(?:-beta\.[1-9][0-9]*)?-universal\.dmg\z"#,
                         options: .regularExpression) != nil,
              let version = plist["CiFiReleaseVersion"] as? String, file == "CiFi-\(version)-universal.dmg" else {
            throw Failure("DMG filename must match CiFiReleaseVersion and the universal release naming convention.")
        }
        let attributes = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard attributes.isSymbolicLink == false, attributes.isRegularFile == true, let count = attributes.fileSize,
              count > 0 && count <= 32 * 1024 * 1024 else { throw Failure("Expected a regular nonempty DMG up to 32 MiB.") }
        let image = try Data(contentsOf: url)
        guard image.count == count else { throw Failure("The input file changed.") }
        let line = checksum(image, file: file)
        let result = try signature(line, key: key)
        guard try valid(result, line: line, publicBytes: publicBytes) else { throw Failure("Signature self-check failed.") }
        try line.write(to: url.appendingPathExtension("sha256"), options: .atomic)
        try result.write(to: url.appendingPathExtension("sig"), options: .atomic)
        print("Verified \(file).sha256 and \(file).sig")
    }

    private static func savedKey() throws -> SecKey? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrApplicationTag: tag,
            kSecReturnRef: true, kSecMatchLimit: kSecMatchLimitAll
        ]
        var item: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &item)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let keys = item as? [SecKey], keys.count == 1,
              let key = keys.first, SecKeyIsAlgorithmSupported(key, .sign, algorithm) else {
            throw Failure("Unable to identify exactly one local signing key (OSStatus \(code)).")
        }
        return key
    }

    private static func makeKey(persistent: Bool) throws -> SecKey {
        var attributes: [CFString: Any] = [kSecAttrIsPermanent: persistent]
        if persistent {
            attributes[kSecAttrApplicationTag] = tag
            attributes[kSecAttrLabel] = "CiFi Release Signing v1"
            attributes[kSecAttrIsSensitive] = true
            attributes[kSecAttrIsExtractable] = false
        }
        let options: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecPrivateKeyAttrs: attributes,
            kSecPublicKeyAttrs: [kSecAttrIsPermanent: false]
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(options as CFDictionary, &error) else {
            let code = error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? -1
            throw Failure("Could not create signing key (\(code)).")
        }
        return key
    }

    private static func publicRepresentation(_ key: SecKey) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(key),
              let bytes = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              bytes.count == 65, bytes.first == 4 else { throw Failure("Expected an uncompressed P-256 public key.") }
        return bytes
    }

    private static func checksum(_ image: Data, file: String) -> Data {
        let digest = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        return Data("\(digest)  \(file)\n".utf8)
    }

    private static func signature(_ line: Data, key: SecKey) throws -> Data {
        guard let bytes = SecKeyCreateSignature(key, algorithm, line as CFData, nil) as Data? else {
            throw Failure("Signing failed. Check Keychain permissions.")
        }
        return bytes
    }

    private static func valid(_ bytes: Data, line: Data, publicBytes: Data) throws -> Bool {
        let publicKey = try P256.Signing.PublicKey(x963Representation: publicBytes)
        let signature = try P256.Signing.ECDSASignature(derRepresentation: bytes)
        return publicKey.isValidSignature(signature, for: line)
    }

    private static func test() throws {
        let key = try makeKey(persistent: false)
        let other = try makeKey(persistent: false)
        let pub = try publicRepresentation(key)
        let file = "CiFi-0.1.0-beta.2-universal.dmg"
        let image = Data("abc".utf8)
        let line = checksum(image, file: file)
        let result = try signature(line, key: key)
        guard line == Data("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  \(file)\n".utf8),
              try valid(result, line: line, publicBytes: pub),
              try !valid(result, line: checksum(Data(), file: file), publicBytes: pub),
              try !valid(result, line: checksum(image, file: "another.dmg"), publicBytes: pub),
              try !valid(result, line: line, publicBytes: publicRepresentation(other)) else {
            throw Failure("Ephemeral signature test failed.")
        }
        print("Passed: P-256 X9.63 public key, canonical checksum, DER signature, wrong key, altered image and filename.")
    }
}
