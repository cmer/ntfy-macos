#!/usr/bin/env swift
// Makes sure a Developer ID provisioning profile exists for the app and installs it.
//
//   swift Scripts/asc-profile.swift BUNDLE_ID PROFILE_NAME CERT_SHA1 [CAPABILITY...]
//
// Developer ID builds that carry provisioning-only entitlements (time-sensitive
// notifications) need a profile. Xcode only creates one through cloud signing, which an
// App Store Connect API key may not be allowed to use, so this creates it through the API
// for the Developer ID certificate in the local keychain (CERT_SHA1). It also enables the
// given capabilities on the bundle ID. Prints the installed profile's name.
//
// Reads ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH from the environment.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("asc-profile: \(message)\n".utf8))
    exit(1)
}

let args = CommandLine.arguments.dropFirst()
guard args.count >= 3 else { fail("usage: asc-profile.swift BUNDLE_ID PROFILE_NAME CERT_SHA1 [CAPABILITY...]") }
let bundleIdentifier = args[args.startIndex]
let profileName = args[args.startIndex + 1]
let certSHA1 = args[args.startIndex + 2].uppercased()
let capabilities = Array(args.dropFirst(3))

let env = ProcessInfo.processInfo.environment
guard let keyID = env["ASC_KEY_ID"], let issuer = env["ASC_ISSUER_ID"], let keyPath = env["ASC_KEY_PATH"] else {
    fail("ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH must be set")
}

// MARK: API

func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

let token: String = {
    let pem = (try? String(contentsOfFile: (keyPath as NSString).expandingTildeInPath, encoding: .utf8)) ?? ""
    guard let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else { fail("can't read key at \(keyPath)") }
    let now = Int(Date().timeIntervalSince1970)
    let header = base64URL(try! JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "typ": "JWT"]))
    let claims = base64URL(try! JSONSerialization.data(withJSONObject: [
        "iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1",
    ]))
    let signature = try! key.signature(for: Data("\(header).\(claims)".utf8))
    return "\(header).\(claims).\(base64URL(signature.rawRepresentation))"
}()

typealias JSON = [String: Any]

func request(_ method: String, _ path: String, body: JSON? = nil) -> JSON {
    var request = URLRequest(url: URL(string: "https://api.appstoreconnect.apple.com\(path)")!)
    request.httpMethod = method
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try! JSONSerialization.data(withJSONObject: body)
    }
    let semaphore = DispatchSemaphore(value: 0)
    var result: (Data?, URLResponse?, Error?)
    URLSession.shared.dataTask(with: request) { result = ($0, $1, $2); semaphore.signal() }.resume()
    semaphore.wait()
    if let error = result.2 { fail("\(method) \(path): \(error.localizedDescription)") }
    let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
    let json = (try? JSONSerialization.jsonObject(with: result.0 ?? Data())) as? JSON ?? [:]
    guard (200..<300).contains(status) else {
        let detail = ((json["errors"] as? [JSON])?.first?["detail"] as? String) ?? "HTTP \(status)"
        fail("\(method) \(path): \(detail)")
    }
    return json
}

func list(_ path: String) -> [JSON] { request("GET", path)["data"] as? [JSON] ?? [] }

func query(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))) ?? value
}

// MARK: Bundle ID and capabilities

guard let bundle = list("/v1/bundleIds?filter[identifier]=\(query(bundleIdentifier))&limit=200")
    .first(where: { ($0["attributes"] as? JSON)?["identifier"] as? String == bundleIdentifier }),
    let bundleID = bundle["id"] as? String
else { fail("bundle ID \(bundleIdentifier) isn't registered (run an archive with automatic signing first)") }

let enabled = Set(list("/v1/bundleIds/\(bundleID)/bundleIdCapabilities").compactMap {
    ($0["attributes"] as? JSON)?["capabilityType"] as? String
})
for capability in capabilities where !enabled.contains(capability) {
    var attributes: JSON = ["capabilityType": capability]
    if capability == "ICLOUD" {
        attributes["settings"] = [["key": "ICLOUD_VERSION", "options": [["key": "XCODE_6", "enabled": true]]]]
    }
    _ = request("POST", "/v1/bundleIdCapabilities", body: ["data": [
        "type": "bundleIdCapabilities",
        "attributes": attributes,
        "relationships": ["bundleId": ["data": ["type": "bundleIds", "id": bundleID]]],
    ]])
    FileHandle.standardError.write(Data("asc-profile: enabled \(capability) on \(bundleIdentifier)\n".utf8))
}

// MARK: Certificate

let certificates = list("/v1/certificates?filter[certificateType]=DEVELOPER_ID_APPLICATION_G2,DEVELOPER_ID_APPLICATION&limit=200")
guard let certificate = certificates.first(where: { cert in
    guard let content = (cert["attributes"] as? JSON)?["certificateContent"] as? String,
          let der = Data(base64Encoded: content) else { return false }
    return Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined() == certSHA1
}), let certificateID = certificate["id"] as? String
else { fail("the Developer ID certificate \(certSHA1) isn't on the team") }

// MARK: Profile

// Reuse an active profile for this certificate; otherwise replace any stale ones with that
// name. Apple invalidates profiles when the bundle ID's capabilities change.
// The API's name filter is unreliable, so list the bundle ID's profiles and match locally.
let existing = list("/v1/bundleIds/\(bundleID)/profiles?limit=200").filter {
    let attributes = $0["attributes"] as? JSON
    return attributes?["name"] as? String == profileName && attributes?["profileType"] as? String == "MAC_APP_DIRECT"
}
func certificateIDs(of profileID: String) -> [String] {
    list("/v1/profiles/\(profileID)/certificates?limit=200").compactMap { $0["id"] as? String }
}
var profile = existing.first { item in
    guard (item["attributes"] as? JSON)?["profileState"] as? String == "ACTIVE", let id = item["id"] as? String else { return false }
    return certificateIDs(of: id).contains(certificateID)
}
if profile == nil {
    for stale in existing {
        if let id = stale["id"] as? String { _ = request("DELETE", "/v1/profiles/\(id)") }
    }
    profile = request("POST", "/v1/profiles", body: ["data": [
        "type": "profiles",
        "attributes": ["name": profileName, "profileType": "MAC_APP_DIRECT"],
        "relationships": [
            "bundleId": ["data": ["type": "bundleIds", "id": bundleID]],
            "certificates": ["data": [["type": "certificates", "id": certificateID]]],
        ],
    ]])["data"] as? JSON
    FileHandle.standardError.write(Data("asc-profile: created profile \(profileName)\n".utf8))
}

guard let attributes = profile?["attributes"] as? JSON,
      let content = attributes["profileContent"] as? String, let data = Data(base64Encoded: content),
      let uuid = attributes["uuid"] as? String
else { fail("profile has no content") }

for directory in ["~/Library/Developer/Xcode/UserData/Provisioning Profiles", "~/Library/MobileDevice/Provisioning Profiles"] {
    let url = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try? data.write(to: url.appendingPathComponent("\(uuid).provisionprofile"))
}
print(profileName)
