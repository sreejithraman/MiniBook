// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
public import Foundation

/// The icons of the apps seen on saved Macs, so that the Apps page has them at once when it is opened
/// again. They tell which apps somebody uses: they stay out of backups, as everything in Caches does, can
/// be read only while the device is unlocked, and go with the computer they belong to.
///
/// Nothing depends on them. One that cannot be written or read is fetched from the Mac.
///
/// All work is done on one queue, so that icons on their way to the disk when their computer is removed
/// are removed with it.
public final class AppIconStore: Sendable {
    struct Icon: Sendable, Hashable {
        var png: Data
        /// Old enough, or of an app whose version is not known, to be fetched again: an icon can also
        /// change with the Mac's settings.
        var isOutdated: Bool
    }

    /// The icons of one computer.
    struct Shelf: Sendable {
        let store: AppIconStore
        let computer: UUID

        func icons(of apps: [MacState.App], now: Date) async -> [MacState.App.ID: Icon] {
            await withCheckedContinuation { found in
                store.queue.async { found.resume(returning: store.icons(of: apps, computer: computer, now: now)) }
            }
        }

        /// Keeps these icons in place of the apps' earlier ones.
        func keep(_ icons: [MacState.App.ID: Data], of apps: [MacState.App]) {
            store.queue.async { store.keep(icons, of: apps, computer: computer) }
        }
    }

    /// Room for several Macs' apps, at about 15 kB an icon.
    public static let defaultLimit = 10 << 20
    /// How long an icon is shown without asking for it again.
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    public static var defaultFolder: URL {
        URL.cachesDirectory.appending(path: "MiniBook/AppIcons", directoryHint: .isDirectory)
    }

    private let folder: URL
    /// The most bytes kept, of all computers together. The icons fetched longest ago go first.
    private let limit: Int
    private let queue = DispatchQueue(label: "world.sree.minibook.app-icons", qos: .userInitiated)

    public init(folder: URL = AppIconStore.defaultFolder, limit: Int = AppIconStore.defaultLimit) {
        self.folder = folder
        self.limit = limit
    }

    /// Done once this returns.
    func removeAll(of computer: UUID) {
        queue.sync { try? FileManager.default.removeItem(at: folder(of: computer)) }
    }

    private func folder(of computer: UUID) -> URL {
        folder.appending(path: computer.uuidString, directoryHint: .isDirectory)
    }

    /// Both parts are the Mac's to choose, and neither is a file name as it is.
    private static func name(of app: MacState.App) -> (app: String, file: String) {
        func digest(_ text: String) -> String {
            SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        }
        let id = digest(app.id)
        return (id, "\(id)-\(digest(app.version ?? "")).png")
    }

    private func icons(of apps: [MacState.App], computer: UUID, now: Date) -> [MacState.App.ID: Icon] {
        let folder = folder(of: computer)
        var icons: [MacState.App.ID: Icon] = [:]
        for app in apps {
            let file = folder.appending(path: Self.name(of: app).file)
            guard let png = try? Data(contentsOf: file) else { continue }
            let fetched = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            // A date to come is a clock that was wrong.
            let isRecent = fetched.map { abs(now.timeIntervalSince($0)) < Self.lifetime } ?? false
            icons[app.id] = Icon(png: png, isOutdated: app.version == nil || !isRecent)
        }
        return icons
    }

    private func keep(_ icons: [MacState.App.ID: Data], of apps: [MacState.App], computer: UUID) {
        let folder = folder(of: computer), files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let earlier = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for app in apps {
            guard let png = icons[app.id] else { continue }
            let name = Self.name(of: app)
            for file in earlier where file.lastPathComponent.hasPrefix(name.app) { try? files.removeItem(at: file) }
            try? png.write(to: folder.appending(path: name.file), options: [.atomic, .completeFileProtection])
        }
        trim()
    }

    private func trim() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var kept: [(file: URL, size: Int, fetched: Date)] = []
        for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) ?? .init() {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            kept.append((file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast))
        }
        var size = kept.reduce(0) { $0 + $1.size }
        for old in kept.sorted(by: { $0.fetched < $1.fetched }) {
            guard size > limit else { return }
            try? FileManager.default.removeItem(at: old.file)
            size -= old.size
        }
    }
}
