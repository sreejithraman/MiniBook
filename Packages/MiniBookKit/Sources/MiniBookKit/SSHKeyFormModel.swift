// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation
import Observation

/// The form that makes a new SSH key or brings in an existing one. Nothing is stored until
/// ``save()``.
@MainActor
@Observable
public final class SSHKeyFormModel: Identifiable {
    public enum Kind: Sendable, Hashable {
        /// A key made here.
        case new
        /// A private key the user pastes or picks from a file.
        case importing
    }

    public enum ProblemPlace: Sendable, Hashable {
        case name
        case privateKey
        case storage

        init(_ error: SSHKeyError) {
            self = switch error {
            case .nameInUse: .name
            case .notAPrivateKey, .unsupportedKeyType: .privateKey
            case .secureEnclaveUnavailable, .storage: .storage
            }
        }
    }

    public let id = UUID()
    public let kind: Kind
    /// Empty means a generic name (``namePlaceholder``).
    public var name = "" {
        didSet { if name != oldValue, problemPlace == .name { problem = nil } }
    }
    public var type: SSHKeyType = .ed25519 {
        didSet { if type != oldValue { bits = type.defaultSize } }
    }
    public var bits = SSHKeyType.ed25519.defaultSize
    public var storage = SSHKeyStorage() {
        didSet { if storage != oldValue, problemPlace == .storage { problem = nil } }
    }
    /// The private key to import, pasted or read from a file.
    public var text = "" {
        didSet { if text != oldValue, problemPlace == .privateKey { problem = nil } }
    }
    /// Why the last ``save()`` or ``loadFile(at:)`` failed. Changing the input it is about clears it.
    public private(set) var problem: String?
    /// The input ``problem`` is about, to show it there.
    public private(set) var problemPlace = ProblemPlace.storage
    public private(set) var isSaving = false

    private let store: SSHKeyStore
    /// How the device confirms its owner, which names the option that requires it.
    public let ownerCheck: OwnerCheck

    public init(kind: Kind, store: SSHKeyStore, ownerCheck: OwnerCheck) {
        self.kind = kind
        self.store = store
        self.ownerCheck = ownerCheck
    }

    /// What will be made: always ECDSA P-256 in the Secure Enclave.
    public var algorithm: SSHKeyAlgorithm {
        storage.isInSecureEnclave ? .secureEnclave : SSHKeyAlgorithm(type: type, bits: bits)
    }

    /// Only a new key can be made in the Secure Enclave, and only where there is one.
    public var offersSecureEnclave: Bool { kind == .new && store.hardware.isAvailable }

    /// The name the key gets if the field is left empty.
    public var namePlaceholder: String {
        store.availableName(basedOn: kind == .new ? SSHKeyStore.defaultName(for: algorithm, storage: storage) : SSHKeyStore.defaultImportName)
    }

    /// Something has been entered that closing the form would lose.
    public var hasDraft: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || storage != SSHKeyStorage() || (kind == .new && (type != .ed25519 || bits != SSHKeyType.ed25519.defaultSize))
    }

    /// How the key would be kept, as far as this device can: without a passcode nothing can be required.
    public var effectiveStorage: SSHKeyStorage {
        var storage = storage
        if ownerCheck == .unavailable { storage.protection.requiresUserPresence = false }
        return storage
    }

    public var canSave: Bool {
        !isSaving && (kind == .new || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// Fills the paste box with a key file's contents, if the file holds a private key; otherwise
    /// says why not and leaves the box as it was.
    public func loadFile(at url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        // A key file is a few kilobytes; anything far larger is not one.
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1 << 20,
              let data = try? Data(contentsOf: url), let contents = String(data: data, encoding: .utf8)
        else {
            show(.notAPrivateKey)
            return
        }
        do throws(SSHKeyError) {
            _ = try SSHPrivateKeyFile(text: contents)
            text = contents
            problem = nil
        } catch {
            show(error)
        }
    }

    private func show(_ error: SSHKeyError) {
        problemPlace = ProblemPlace(error)
        problem = error.message
    }

    /// Makes or imports the key. Returns it, or `nil` with ``problem`` saying why not.
    @discardableResult
    public func save() async -> SSHKeyInfo? {
        guard canSave else { return nil }
        isSaving = true
        defer { isSaving = false }
        let (store, kind, name, text, algorithm, storage) = (store, kind, name, text, algorithm, effectiveStorage)
        // A large RSA key takes a moment to make; the form stays responsive meanwhile.
        let result = await Task.detached { () -> Result<SSHKeyInfo, SSHKeyError> in
            do throws(SSHKeyError) {
                return switch kind {
                case .new: .success(try store.generate(named: name, algorithm: algorithm, storage: storage))
                case .importing: .success(try store.importKey(named: name, text: text, protection: storage.protection))
                }
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let info):
            problem = nil
            return info
        case .failure(let error):
            show(error)
            return nil
        }
    }
}
