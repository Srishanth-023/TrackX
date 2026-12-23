import Flutter
import UIKit
import Security
import CryptoKit
import CommonCrypto

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private let platform = TrackXPlatform()

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TrackXPlatform") {
            platform.register(registrar.messenger())
        }
    }
}

enum TrackXNativeError: Error { case invalid, unavailable, conflict }

func scopedKey(_ args: [String: Any], scope: String = "scope", uid: String = "uid") throws -> String {
    guard let realm = args[scope] as? String, !realm.isEmpty, realm.count <= 128,
          let owner = args[uid] as? String, !owner.isEmpty, owner.count <= 128 else {
        throw TrackXNativeError.invalid
    }
    return SHA256.hash(data: Data("\(realm)/\(owner)".utf8)).map { String(format: "%02x", $0) }.joined()
}

func randomBytes(_ count: Int) throws -> Data {
    var data = Data(count: count)
    let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
    guard status == errSecSuccess else { throw TrackXNativeError.unavailable }
    return data
}

func deriveKey(_ password: String, salt: Data, rounds: UInt32, algorithm: CCPseudoRandomAlgorithm = CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256)) throws -> Data {
    let passwordBytes = Array(password.utf8)
    var key = Data(count: 32)
    let result = key.withUnsafeMutableBytes { output in
        salt.withUnsafeBytes { saltBytes in
            passwordBytes.withUnsafeBytes { passwordBuffer in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBuffer.baseAddress?.assumingMemoryBound(to: Int8.self), passwordBytes.count,
                    saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                    algorithm, rounds, output.baseAddress?.assumingMemoryBound(to: UInt8.self), 32)
            }
        }
    }
    guard result == kCCSuccess else { throw TrackXNativeError.unavailable }
    return key
}

struct LocalKeychain {
    let service: String
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
    func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw TrackXNativeError.unavailable }
        return data
    }
    func write(_ data: Data, account: String) throws {
        let fields: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query(account) as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            var request = query(account)
            fields.forEach { request[$0.key] = $0.value }
            guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw TrackXNativeError.unavailable }
        } else if status != errSecSuccess { throw TrackXNativeError.unavailable }
    }
    func clear(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TrackXNativeError.unavailable }
    }
    func clearAll() throws {
        let status = SecItemDelete([kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TrackXNativeError.unavailable }
    }
}

final class TrackXPlatform {
    let notifications = IosNotifications()
    let files = IosFinancialFiles()
    let security = IosSecurity()
    let defaults = UserDefaults.standard
    let pending = LocalKeychain(service: "trackx.pending.v1")
    private let storageQueue = DispatchQueue(label: "trackx.ios.storage")

    static var testing: Bool { Bundle.main.object(forInfoDictionaryKey: "TrackXStream") as? String == "testing" }
    static var debugMock: Bool {
        #if DEBUG
        return testing
        #else
        return false
        #endif
    }

    func register(_ messenger: FlutterBinaryMessenger) {
        for namespace in ["appearance", "recovery", "tutorial", "transaction-preferences", "package", "mock-workspace", "pending-ledger"] {
            FlutterMethodChannel(name: "trackx/\(namespace)", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
                guard let self = self else { result(FlutterError(code: "unavailable", message: "Platform unavailable.", details: nil)); return }
                let execute = {
                    do { result(try self.handle(namespace, call)) }
                    catch { result(FlutterError(code: "platform", message: "TrackX could not complete the local operation.", details: nil)) }
                }
                if ["pending-ledger", "mock-workspace"].contains(namespace) {
                    self.storageQueue.async(execute: execute)
                } else { execute() }
            }
        }
        security.register(messenger)
        files.register(messenger)
        notifications.register(messenger)
    }

    private func handle(_ namespace: String, _ call: FlutterMethodCall) throws -> Any? {
        let args = call.arguments as? [String: Any] ?? [:]
        switch namespace {
        case "package":
            if call.method == "version" {
                return ["version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                        "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                        "bundleId": Bundle.main.bundleIdentifier ?? "",
                        "stream": Bundle.main.object(forInfoDictionaryKey: "TrackXStream") as? String ?? ""]
            }
            if call.method == "openAppStore", let urlText = call.arguments as? String,
               let url = URL(string: urlText), url.scheme == "https", url.host == "apps.apple.com",
               url.path.range(of: #"/app/id[0-9]+$"#, options: .regularExpression) != nil,
               url.user == nil, url.password == nil, url.port == nil {
                UIApplication.shared.open(url)
                return nil
            }
        case "appearance":
            if call.method == "read" { return defaults.string(forKey: "appearance") }
            if call.method == "write", let mode = call.arguments as? String, ["light", "dark", "system"].contains(mode) {
                defaults.set(mode, forKey: "appearance"); return nil
            }
        case "recovery":
            switch call.method {
            case "beginStartup":
                let failures = defaults.integer(forKey: "startupFailures")
                defaults.set(failures + 1, forKey: "startupFailures")
                return ["consecutiveFailures": failures]
            case "markHealthy": defaults.removeObject(forKey: "startupFailures"); return nil
            case "resetPreferences":
                defaults.removeObject(forKey: "appearance"); defaults.removeObject(forKey: "shellState"); return nil
            case "readUiState": return defaults.string(forKey: "shellState")
            case "writeUiState":
                guard let value = call.arguments as? String, value.utf8.count <= 8192 else { throw TrackXNativeError.invalid }
                defaults.set(value, forKey: "shellState"); return nil
            case "clearUiState": defaults.removeObject(forKey: "shellState"); return nil
            default: break
            }
        case "tutorial", "transaction-preferences":
            let prefix = namespace + "."
            if call.method == "clearAllMockForTestingReset" {
                guard Self.debugMock else { throw TrackXNativeError.invalid }
                defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }.forEach { defaults.removeObject(forKey: $0) }
                return nil
            }
            let key = prefix + (try scopedKey(args))
            switch call.method {
            case "read": return defaults.string(forKey: key)
            case "clear": defaults.removeObject(forKey: key); return nil
            case "write":
                let field = namespace == "tutorial" ? "payload" : "walletId"
                guard let value = args[field] as? String else {
                    if namespace == "transaction-preferences" { defaults.removeObject(forKey: key); return nil }
                    throw TrackXNativeError.invalid
                }
                if namespace == "tutorial" {
                    guard value.utf8.count <= 16384 else { throw TrackXNativeError.invalid }
                } else {
                    guard value.range(of: #"^(cash|digital|dw_[0-9a-f]{12})$"#, options: .regularExpression) != nil else { throw TrackXNativeError.invalid }
                }
                defaults.set(value, forKey: key); return nil
            default: break
            }
        case "pending-ledger":
            let key = try scopedKey(args, scope: "projectId")
            switch call.method {
            case "read": return try pending.read(key).map { String(decoding: $0, as: UTF8.self) }
            case "write":
                guard let value = args["payload"] as? String, !value.isEmpty, value.utf8.count <= 65536 else { throw TrackXNativeError.invalid }
                let data = Data(value.utf8)
                if let existing = try pending.read(key), existing != data { throw TrackXNativeError.conflict }
                try pending.write(data, account: key); return nil
            case "clear":
                guard let value = args["payload"] as? String else { throw TrackXNativeError.invalid }
                if let existing = try pending.read(key), existing != Data(value.utf8) { throw TrackXNativeError.conflict }
                try pending.clear(key); return nil
            case "clearAccount": try pending.clear(key); return nil
            default: break
            }
        case "mock-workspace":
            guard Self.debugMock else { throw TrackXNativeError.invalid }
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var target = directory.appendingPathComponent("mock-v1.json")
            if call.method == "read" {
                return FileManager.default.fileExists(atPath: target.path) ? try String(contentsOf: target, encoding: .utf8) : nil
            }
            if call.method == "write", let payload = call.arguments as? String {
                try Data(payload.utf8).write(to: target, options: [.atomic, .completeFileProtection])
                var properties = URLResourceValues()
                properties.isExcludedFromBackup = true
                try target.setResourceValues(properties)
                return nil
            }
            if call.method == "digest", let password = args["password"] as? String, let salt = args["salt"] as? String {
                return try deriveKey(password, salt: Data(salt.utf8), rounds: 210000,
                    algorithm: CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)).base64EncodedString()
            }
        default: break
        }
        return FlutterMethodNotImplemented
    }
}
