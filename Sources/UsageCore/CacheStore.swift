import Darwin
import Foundation

public final class CacheStore: Sendable {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            let dir = appSupport.appendingPathComponent("AgentBaro", isDirectory: true)
            self.fileURL = dir.appendingPathComponent("status.json")
        }
    }

    public func load() -> UsageStoreSnapshot? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return nil
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(UsageStoreSnapshot.self, from: data)
        } catch {
            // Lenient recovery: if a single snapshot entry is corrupted, keep valid siblings.
            guard let data = try? Data(contentsOf: fileURL),
                  let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawSnapshots = raw["snapshots"] as? [Any] else {
                return nil
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var recovered: [AgentUsageSnapshot] = []
            for item in rawSnapshots {
                guard let dict = item as? [String: Any],
                      JSONSerialization.isValidJSONObject(dict),
                      let itemData = try? JSONSerialization.data(withJSONObject: dict),
                      let snap = try? decoder.decode(AgentUsageSnapshot.self, from: itemData) else {
                    continue
                }
                recovered.append(snap)
            }
            guard !recovered.isEmpty else { return nil }
            let iso = ISO8601DateFormatter()
            let updatedAt = (raw["lastUpdatedAt"] as? String).flatMap { iso.date(from: $0) }
                ?? recovered.map(\.updatedAt).max()
                ?? Date()
            return UsageStoreSnapshot(snapshots: recovered, lastUpdatedAt: updatedAt)
        }
    }

    public func save(_ snapshot: UsageStoreSnapshot) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)

        // Create temporary sibling with 0o600 permissions from birth, then atomically rename(2).
        let tempURL = dir.appendingPathComponent(".status.json.tmp.\(UUID().uuidString)")
        var renamed = false
        defer {
            if !renamed {
                try? fm.removeItem(at: tempURL)
            }
        }

        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var writeError: Error?
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    writeError = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    break
                }
                offset += written
                remaining -= written
            }
        }
        let closeResult = Darwin.close(fd)
        if let writeError {
            throw writeError
        }
        if closeResult != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        guard Darwin.rename(tempURL.path, fileURL.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        renamed = true
    }

    public var cacheFilePath: String {
        fileURL.path
    }
}
