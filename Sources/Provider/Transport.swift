import Foundation
import CryptoKit
import Security

/// A transport belongs to exactly one origin, one certificate and one in-memory cookie jar.
final class Transport: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let endpoint: Endpoint
    private let lock=NSLock()
    private var pin: String?
    private var changed=false
    private var current: URLSession?
    private var closed=false
    private var inFlight=0
    #if TESTING
    var testProtocol: URLProtocol.Type?
    #endif
    var fingerprint: String? { lock.withLock { pin } }
    init(_ endpoint:Endpoint) { self.endpoint=endpoint }

    private func session() throws -> URLSession {
        try lock.withLock {
            guard !closed else { throw CancellationError() }
            inFlight += 1
            if let current { return current }
            let config=URLSessionConfiguration.ephemeral
            #if TESTING
            if let testProtocol { config.protocolClasses=[testProtocol] }
            #endif
            config.timeoutIntervalForRequest=5
            config.timeoutIntervalForResource=9
            config.waitsForConnectivity=false
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache=nil
            config.urlCredentialStorage=nil
            config.httpCookieAcceptPolicy = .onlyFromMainDocumentDomain
            config.httpMaximumConnectionsPerHost=1
            config.connectionProxyDictionary=[:]
            let result=URLSession(configuration:config,delegate:self,delegateQueue:nil)
            current=result
            return result
        }
    }
    func close() {
        lock.withLock { closed=true }
        releaseIfUnused()
    }
    // Creating a task on an invalidated session raises an ObjC exception.
    // Keep the session alive across the async task creation boundary.
    private func releaseIfUnused() {
        let old=lock.withLock { () -> URLSession? in
            guard closed && inFlight == 0 else {return nil}
            let old=current
            current=nil
            return old
        }
        old?.invalidateAndCancel()
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, didReceive challenge:URLAuthenticationChallenge,
                    completionHandler:@escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session,didReceive:challenge,completionHandler:completionHandler)
    }
    func urlSession(_ session:URLSession, didReceive challenge:URLAuthenticationChallenge,
                    completionHandler:@escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space=challenge.protectionSpace
        guard endpoint.secure, space.host == endpoint.url.host, space.port == (endpoint.url.port ?? 443),
              space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust=space.serverTrust,
              let leaf=(SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            completionHandler(.cancelAuthenticationChallenge,nil);return
        }
        let digest=SHA256.hash(data:SecCertificateCopyData(leaf) as Data)
            .map{String(format:"%02X",$0)}.joined(separator:":")
        // Photonicat ships a private self-signed certificate for a local name.
        // Trust is scoped to this TLS session and exact DER identity, never system-wide.
        let matches=lock.withLock { () -> Bool in
            if let pin, pin != digest { changed=true;return false }
            return !closed && !changed
        }
        guard matches, SecTrustSetPolicies(trust,SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust,[leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true) == errSecSuccess,
              SecTrustEvaluateWithError(trust,nil) else {
            lock.withLock { changed=true }
            completionHandler(.cancelAuthenticationChallenge,nil);return
        }
        let accepted=lock.withLock { () -> Bool in
            guard !closed, !changed, pin == nil || pin == digest else { return false }
            pin=digest
            return true
        }
        if accepted { completionHandler(.useCredential,URLCredential(trust:trust)) }
        else { completionHandler(.cancelAuthenticationChallenge,nil) }
    }

    struct Reply {
        let status: Int
        let data: Data
        let location: String?
        var html: String { String(decoding:data,as:UTF8.self) }
    }
    func request(_ path:String, body:Data?=nil, token:String?=nil) async throws -> Reply {
        try Task.checkCancellation()
        guard path.hasPrefix("/"), !path.hasPrefix("//"),
              let url=URL(string:endpoint.url.absoluteString+path),
              !endpoint.secure || fingerprint != nil || (path == "/login" && body == nil) else { throw DeviceError.pin }
        var req=URLRequest(url:url)
        req.mainDocumentURL=endpoint.url
        if let body {
            req.httpMethod="POST";req.httpBody=body
            req.setValue(token == nil ? "application/x-www-form-urlencoded" : "application/json",forHTTPHeaderField:"Content-Type")
            req.setValue(token,forHTTPHeaderField:"X-CSRF-Token")
            req.setValue(endpoint.url.absoluteString,forHTTPHeaderField:"Origin")
            req.setValue(endpoint.url.absoluteString+"/",forHTTPHeaderField:"Referer")
        }
        do {
            let active=try session()
            defer {
                lock.withLock {inFlight -= 1}
                releaseIfUnused()
            }
            try Task.checkCancellation()
            let (bytes,response)=try await active.bytes(for:req, delegate:self)
            guard let http=response as? HTTPURLResponse,http.expectedContentLength <= 1_048_576 else { throw DeviceError.malformed }
            var data=Data()
            for try await byte in bytes {
                guard data.count<1_048_576 else {bytes.task.cancel();throw DeviceError.malformed}
                data.append(byte)
            }
            try Task.checkCancellation()
            return Reply(status:http.statusCode,data:data,location:http.value(forHTTPHeaderField:"Location"))
        } catch {
            try Task.checkCancellation()
            if lock.withLock({ changed }) { throw DeviceError.pin }
            throw (error as? DeviceError) ?? DeviceError.unreachable
        }
    }
}

enum AuthenticationService {
    static func capture(_ pattern:String, in value:String) -> String? {
        guard let re=try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]),
              let match=re.firstMatch(in:value,range:NSRange(value.startIndex...,in:value)),
              let range=Range(match.range(at:1),in:value) else { return nil }
        return String(value[range])
    }
    static func token(_ html:String) -> String? {
        capture(#"name=["']csrf_token["'][^>]*\bvalue=["']([^"']+)["']"#,in:html)
    }
    static func form(password:String,token:String,now:Date=Date()) -> Data {
        let fields=[("password",password),("csrf_token",token),("next","/"),("agree_tos","1"),
                    ("dtt",String(Int64(now.timeIntervalSince1970*1000)))]
        let unreserved=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return Data(fields.map { key,value in key+"="+(value.addingPercentEncoding(withAllowedCharacters:unreserved) ?? "") }
            .joined(separator:"&").utf8)
    }
}
