import Flutter
import UIKit
import LocalAuthentication

final class IosSecurity {
    private let storage = LocalKeychain(service: "trackx.security.v1")
    private let queue = DispatchQueue(label: "trackx.ios.security")
    private var biometricContext: LAContext?
    private var privacy = true
    private var overlays: [UIView] = []

    init() {
        NotificationCenter.default.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cover()
        }
        NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.uncover()
        }
    }
    private func cover() {
        guard privacy, overlays.isEmpty else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.isKeyWindow {
                let cover = UIView(frame: window.bounds)
                cover.backgroundColor = UIColor.systemBackground
                cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                window.addSubview(cover)
                overlays.append(cover)
            }
        }
    }
    private func uncover() {
        overlays.forEach { $0.removeFromSuperview() }
        overlays.removeAll()
    }

    private struct Record: Codable {
        var salt: Data?
        var verifier: Data?
        var biometricDomain: Data?
        var appLockEnabled = false
        var setupPrompted = false
        var hideAppPreview = true
        var autoLockSeconds = 60
        var failedAttempts = 0
        var cooldown = 0.0
        var uptime = 0.0
        var biometricInvalidated = false
        var hasPin: Bool { salt != nil && verifier != nil }
    }

    private func read(_ key: String) throws -> Record {
        guard let data = try storage.read(key) else { return Record() }
        return try JSONDecoder().decode(Record.self, from: data)
    }
    private func write(_ value: Record, key: String) throws {
        try storage.write(JSONEncoder().encode(value), account: key)
    }
    private func settle(_ record: inout Record) {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now >= record.uptime ? now - record.uptime : 0
        record.cooldown = max(0, record.cooldown - elapsed)
        record.uptime = now
    }
    private func status(_ record: inout Record) -> [String: Any] {
        let context = LAContext()
        var error: NSError?
        let enrolled = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let supported = enrolled || context.biometryType != .none
        if let old = record.biometricDomain, enrolled,
           context.evaluatedPolicyDomainState != old {
            record.biometricDomain = nil
            record.biometricInvalidated = true
        }
        return ["supported": supported, "enrolled": enrolled, "hasPin": record.hasPin,
                "appLockEnabled": record.appLockEnabled, "biometricsEnabled": record.biometricDomain != nil,
                "setupPrompted": record.setupPrompted, "autoLockSeconds": record.autoLockSeconds,
                "hideAppPreview": record.hideAppPreview, "failedAttempts": record.failedAttempts,
                "lockoutRemainingSeconds": Int(record.cooldown.rounded(.up)),
                "biometricInvalidated": record.biometricInvalidated]
    }

    func register(_ messenger: FlutterBinaryMessenger) {
        FlutterMethodChannel(name: "trackx/app-security", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(FlutterError(code: "security", message: "Security unavailable.", details: nil)); return }
            let args = call.arguments as? [String: Any] ?? [:]
            if call.method == "applyWindowPrivacy" {
                self.privacy = args["secured"] as? Bool ?? true
                if !self.privacy { self.uncover() }
                result(nil); return
            }
            if call.method == "cancelBiometrics" {
                self.biometricContext?.invalidate()
                self.biometricContext = nil
                result(nil); return
            }
            if call.method == "authenticateBiometrics" {
                self.authenticate(args, result); return
            }
            self.queue.async {
                do {
                    let response = try self.handle(call.method, args)
                    DispatchQueue.main.async { result(response) }
                } catch {
                    DispatchQueue.main.async { result(FlutterError(code: "security", message: "Could not access TrackX security state.", details: nil)) }
                }
            }
        }
    }

    private func handle(_ method: String, _ args: [String: Any]) throws -> Any? {
        if method == "clearAllMockForTestingReset" {
            guard TrackXPlatform.debugMock else { throw TrackXNativeError.invalid }
            try storage.clearAll()
            return nil
        }
        let key = try scopedKey(args)
        if method == "clearScope" { try storage.clear(key); return nil }
        var record = try read(key)
        settle(&record)
        switch method {
        case "status": break
        case "markSetupSkipped": record.setupPrompted = true
        case "setupPin", "resetPinAfterRecovery":
            guard let pin = args["pin"] as? String, pin.range(of: #"^[0-9]{6}$"#, options: .regularExpression) != nil else {
                throw TrackXNativeError.invalid
            }
            let salt = try randomBytes(16)
            record.salt = salt
            record.verifier = try deriveKey(pin, salt: salt, rounds: 210000)
            record.appLockEnabled = true
            record.setupPrompted = true
            record.failedAttempts = 0
            record.cooldown = 0
        case "verifyPin":
            var verified = false
            if record.cooldown == 0, let salt = record.salt, let expected = record.verifier,
               let pin = args["pin"] as? String, pin.utf8.count == 6 {
                let actual = try deriveKey(pin, salt: salt, rounds: 210000)
                verified = actual.count == expected.count &&
                    zip(actual, expected).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
                if verified { record.failedAttempts = 0 }
                else {
                    record.failedAttempts = min(record.failedAttempts + 1, 100)
                    switch record.failedAttempts {
                    case 0...4: record.cooldown = 0
                    case 5: record.cooldown = 30
                    case 6: record.cooldown = 60
                    case 7: record.cooldown = 300
                    default: record.cooldown = 900
                    }
                }
            }
            try write(record, key: key)
            return ["verified": verified, "failedAttempts": record.failedAttempts,
                    "lockoutRemainingSeconds": Int(record.cooldown.rounded(.up))]
        case "setAppLockEnabled":
            guard let enabled = args["enabled"] as? Bool, !enabled || record.hasPin else { throw TrackXNativeError.invalid }
            record.appLockEnabled = enabled
            record.setupPrompted = true
            if !enabled { record.biometricDomain = nil; record.biometricInvalidated = false; record.failedAttempts = 0; record.cooldown = 0 }
        case "disableBiometrics": record.biometricDomain = nil; record.biometricInvalidated = false
        case "setAutoLockSeconds":
            guard let seconds = args["seconds"] as? Int, [0,30,60,300,900].contains(seconds) else { throw TrackXNativeError.invalid }
            record.autoLockSeconds = seconds
        case "setHideAppPreview":
            guard let hide = args["hide"] as? Bool else { throw TrackXNativeError.invalid }
            record.hideAppPreview = hide
        default: return FlutterMethodNotImplemented
        }
        let output = status(&record)
        try write(record, key: key)
        return output
    }

    private func authenticate(_ args: [String: Any], _ result: @escaping FlutterResult) {
        do {
            let key = try scopedKey(args)
            let enabling = args["enabling"] as? Bool ?? false
            let initial = try queue.sync { try read(key) }
            guard initial.hasPin && initial.appLockEnabled else { result(["status": "pin_required"]); return }
            guard enabling || initial.biometricDomain != nil else { result(["status": "disabled"]); return }
            biometricContext?.invalidate()
            let context = LAContext()
            var error: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
                result(["status": (error as? LAError)?.code == .biometryLockout ? "locked_out" : "none_enrolled"])
                return
            }
            if !enabling && initial.biometricDomain != context.evaluatedPolicyDomainState {
                try queue.sync {
                    var record = try read(key)
                    record.biometricDomain = nil; record.biometricInvalidated = true
                    try write(record, key: key)
                }
                result(["status": "enrollment_changed"]); return
            }
            context.localizedFallbackTitle = ""
            biometricContext = context
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Unlock your TrackX financial records.") { [weak self] success, error in
                DispatchQueue.main.async {
                    guard let self = self else { result(["status": "cancelled"]); return }
                    guard self.biometricContext === context else { result(["status": "cancelled"]); return }
                    self.biometricContext = nil
                    if success, let domain = context.evaluatedPolicyDomainState {
                        do {
                            try self.queue.sync {
                                var record = try self.read(key)
                                guard record.hasPin && record.appLockEnabled,
                                      record.verifier == initial.verifier,
                                      enabling || record.biometricDomain == domain else { throw TrackXNativeError.conflict }
                                record.biometricDomain = domain
                                record.biometricInvalidated = false
                                record.cooldown = 0; record.failedAttempts = 0
                                try self.write(record, key: key)
                            }
                            result(["status": "succeeded"])
                        } catch { result(["status": "failed"]) }
                    } else {
                        let code = (error as? LAError)?.code
                        switch code {
                        case .biometryLockout: result(["status": "locked_out"])
                        case .userCancel, .appCancel, .systemCancel, .userFallback: result(["status": "cancelled"])
                        default: result(["status": "failed"])
                        }
                    }
                }
            }
        } catch { result(["status": "unavailable"]) }
    }
}
