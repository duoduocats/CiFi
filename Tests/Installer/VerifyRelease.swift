import Foundation
import CryptoKit

// Integrate the signed distribution with the client verifier and read-only
// DMG staging. Never launch the program or write to an installed copy.
@main enum VerifyRelease {
    static func main() async throws {
        let product = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let previous = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let manifest = product.appendingPathComponent("CiFi.app/Contents/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: manifest),format: nil) as! [String:Any]
        let version = plist["CiFiReleaseVersion"] as! String
        let key = Data(base64Encoded: plist["CiFiUpdatePublicKey"] as! String)!
        let name = "CiFi-\(version)-universal.dmg"

        func asset(_ suffix: String) throws -> (UpdateRelease.Asset,Data) {
            let filename = name + suffix
            let bytes = try Data(contentsOf:product.appendingPathComponent(filename))
            let digest = SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
            let url = "\(UpdateRelease.repository)/releases/download/v\(version)/\(filename)"
            return (.init(name:filename,state:"uploaded",size:bytes.count,digest:"sha256:"+digest,browserDownloadUrl:url),bytes)
        }
        let (image, data) = try asset("")
        let (checksum, line) = try asset(".sha256")
        let (signature, proof) = try asset(".sig")
        let package = UpdateRelease.Package(image:image,checksum:checksum,signature:signature)
        try PackageVerifier.authenticate(package,checksum:line,signature:proof,publicKey:key)
        try PackageVerifier.check(data,asset:image)
        let fm=FileManager.default
        let scratch = product.appendingPathComponent(".check-\(UUID())", isDirectory:true)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false)
        let target = scratch.appendingPathComponent("CiFi.app")
        try fm.copyItem(at:previous,to:target)
        defer {try? fm.removeItem(at:target);try? fm.removeItemIfEmpty(scratch)}
        let dmg=product.appendingPathComponent(name)
        let work=try await UpdateInstaller.stage(dmg:dmg,version:version,target:target)
        defer {UpdateInstaller.discard(staged:work,target:target)}
        let binary="CiFi.app/Contents/MacOS/CiFi"
        let staged=try Data(contentsOf:work.appendingPathComponent(binary))
        let built=try Data(contentsOf:product.appendingPathComponent(binary))
        precondition(staged==built)
        print("Passed \(version): publisher, digest, signed package, universal staging and binary identity")
    }
}
private extension FileManager {
    func removeItemIfEmpty(_ dir:URL) throws {
        if try contentsOfDirectory(atPath:dir.path).isEmpty {try removeItem(at:dir)}
    }
}
