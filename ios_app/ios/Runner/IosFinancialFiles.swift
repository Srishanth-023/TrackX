import Flutter
import UIKit
import UniformTypeIdentifiers
import CryptoKit

final class IosFinancialFiles: NSObject, UIDocumentPickerDelegate {
    static let limit = 16 * 1024 * 1024
    static let magic = Data([0x54, 0x58, 0x42, 0x4b, 1])
    private var format: String?
    private var pending: FlutterResult?
    private var exportSource: URL?
    private var exportBytes: Data?
    private let worker = DispatchQueue(label: "trackx.ios.financial-files")

    func register(_ messenger: FlutterBinaryMessenger) {
        FlutterMethodChannel(name: "trackx/financial-files", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(FlutterError(code: "files", message: "Local files unavailable.", details: nil)); return }
            let args = call.arguments as? [String: Any] ?? [:]
            do {
                switch call.method {
                case "encryptionAvailable": result(true)
                case "seal", "unseal":
                    guard let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
                          let password = args["password"] as? String,
                          (12...128).contains(password.utf16.count),
                          bytes.count <= Self.limit + 49 else { throw TrackXNativeError.invalid }
                    self.worker.async {
                        do {
                            let output = try Self.crypt(bytes, password: password, seal: call.method == "seal")
                            DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: output)) }
                        } catch {
                            DispatchQueue.main.async { result(self.failure("Could not verify the encrypted backup.")) }
                        }
                    }
                case "chooseDestination":
                    guard self.pending == nil, let format = args["format"] as? String,
                          ["csv", "json", "txbk"].contains(format) else { throw TrackXNativeError.invalid }
                    self.format = format
                    result(true)
                case "discardDestination": self.format = nil; result(nil)
                case "writeSelected":
                    guard self.pending == nil, let format = self.format,
                          let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
                          !bytes.isEmpty, bytes.count <= Self.limit + 49 else { throw TrackXNativeError.invalid }
                    self.format = nil
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                        attributes: [.protectionKey: FileProtectionType.complete])
                    let name = format == "txbk" ? "TrackX-backup.txbk" : "TrackX-transactions.\(format)"
                    let file = dir.appendingPathComponent(name)
                    self.exportSource = file
                    try bytes.write(to: file, options: [.atomic, .completeFileProtection])
                    self.exportBytes = bytes
                    try self.present(UIDocumentPickerViewController(forExporting: [file], asCopy: true), result: result)
                case "chooseBackup":
                    guard self.pending == nil else { throw TrackXNativeError.conflict }
                    try self.present(UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false), result: result)
                default: result(FlutterMethodNotImplemented)
                }
            } catch {
                if self.pending == nil { self.cleanup() }
                result(self.failure("The iOS file operation could not be completed."))
            }
        }
    }

    private func failure(_ message: String) -> FlutterError {
        FlutterError(code: "financial-files", message: message, details: nil)
    }
    private func present(_ picker: UIDocumentPickerViewController, result: @escaping FlutterResult) throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var controller = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let top = controller?.presentedViewController { controller = top }
        guard let presenter = controller else { throw TrackXNativeError.unavailable }
        pending = result
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }
    private func cleanup() {
        if let file = exportSource { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        exportSource = nil
        exportBytes = nil
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let callback = pending
        pending = nil
        cleanup()
        callback?(nil)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let callback = pending
        pending = nil
        defer { cleanup() }
        guard let url = urls.first else { callback?(nil); return }
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size = size, size <= Self.limit + 49 else { throw TrackXNativeError.invalid }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: Self.limit + 50) ?? Data()
            guard data.count <= Self.limit + 49 else { throw TrackXNativeError.invalid }
            if let expected = exportBytes {
                guard expected == data else { throw TrackXNativeError.conflict }
                callback?(true)
            } else {
                callback?(FlutterStandardTypedData(bytes: data))
            }
        } catch {
            callback?(failure("The selected file could not be read or verified."))
        }
    }

    static func crypt(_ bytes: Data, password: String, seal: Bool) throws -> Data {
        // TXBK v1: authenticated magic + 16-byte salt + 12-byte nonce, followed by ciphertext and GCM tag.
        let header: Data
        if seal {
            guard !bytes.isEmpty, bytes.count <= limit else { throw TrackXNativeError.invalid }
            header = magic + (try randomBytes(28))
        } else {
            guard bytes.count >= 49, bytes.prefix(5) == magic else { throw TrackXNativeError.invalid }
            header = Data(bytes.prefix(33))
        }
        let key = SymmetricKey(data: try deriveKey(password, salt: header.subdata(in: 5..<21), rounds: 600000))
        let nonce = try AES.GCM.Nonce(data: header.subdata(in: 21..<33))
        if seal {
            let box = try AES.GCM.seal(bytes, using: key, nonce: nonce, authenticating: header)
            return header + box.ciphertext + box.tag
        }
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: bytes.subdata(in: 33..<(bytes.count - 16)), tag: Data(bytes.suffix(16)))
        return try AES.GCM.open(box, using: key, authenticating: header)
    }
}
