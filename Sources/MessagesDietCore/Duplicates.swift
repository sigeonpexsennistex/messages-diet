import Foundation
import CryptoKit
import Darwin

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let contentHash: String
    public let fileSize: Int64
    public let attachments: [Attachment]
    /// What collapsing would actually reclaim. Copies that already share blocks
    /// (APFS clones) do not count toward this.
    public let reclaimableBytes: Int64

    public init(
        id: String,
        contentHash: String,
        fileSize: Int64,
        attachments: [Attachment],
        reclaimableBytes: Int64? = nil
    ) {
        self.id = id
        self.contentHash = contentHash
        self.fileSize = fileSize
        self.attachments = attachments
        self.reclaimableBytes = reclaimableBytes ?? fileSize * Int64(max(0, attachments.count - 1))
    }

    public var copyCount: Int { attachments.count }
    public var fileName: String { attachments.first?.displayName ?? "File" }
}

public struct DuplicateScanResult: Sendable {
    public let groups: [DuplicateGroup]
    public let candidateFileCount: Int
    public let hashedFileCount: Int
    public let skipped: [String]
    /// Content-identical groups whose copies already share APFS blocks, so there is
    /// nothing left to reclaim.
    public let sharedOnlyGroupCount: Int

    public init(
        groups: [DuplicateGroup],
        candidateFileCount: Int,
        hashedFileCount: Int,
        skipped: [String],
        sharedOnlyGroupCount: Int = 0
    ) {
        self.groups = groups
        self.candidateFileCount = candidateFileCount
        self.hashedFileCount = hashedFileCount
        self.skipped = skipped
        self.sharedOnlyGroupCount = sharedOnlyGroupCount
    }

    public var totalReclaimableBytes: Int64 {
        groups.reduce(0) { $0 + $1.reclaimableBytes }
    }
}

public enum FileHasher {
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1_048_576) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Finds files with identical bytes. It only hashes files that share a size with another file.
public enum DuplicateFinder {
    public static func findGroups(
        in attachments: [Attachment],
        progress: ((_ done: Int, _ total: Int) -> Void)? = nil
    ) -> DuplicateScanResult {
        var byPath: [String: Attachment] = [:]
        for attachment in attachments where attachment.existsOnDisk {
            guard let url = attachment.url else { continue }
            let path = url.resolvingSymlinksInPath().path
            if byPath[path] == nil { byPath[path] = attachment }
        }

        let bySize = Dictionary(grouping: Array(byPath.values), by: { $0.fileBytes })
        let buckets = bySize.values.filter { $0.count > 1 && ($0.first?.fileBytes ?? 0) > 0 }
        let total = buckets.reduce(0) { $0 + $1.count }

        var hashed: [String: [Attachment]] = [:]
        var skipped: [String] = []
        var done = 0

        for bucket in buckets {
            for attachment in bucket {
                guard let url = attachment.url else {
                    done += 1
                    continue
                }
                do {
                    let hash = try FileHasher.sha256(of: url)
                    hashed[hash, default: []].append(attachment)
                } catch {
                    skipped.append("\(attachment.displayName): \(error.localizedDescription)")
                }
                done += 1
                progress?(done, total)
            }
        }

        var groups: [DuplicateGroup] = []
        var sharedOnlyGroupCount = 0

        for (hash, list) in hashed {
            guard list.count > 1, let first = list.first else { continue }
            let sorted = list.sorted { $0.id < $1.id }
            // Some "duplicates" may already be APFS clones that share their blocks.
            // They cost no extra space, so do not offer to reclaim them again.
            var offsets: [Int64] = []
            var probedAll = true
            for attachment in sorted {
                if let url = attachment.url, let offset = StorageProbe.physicalOffset(of: url) {
                    offsets.append(offset)
                } else {
                    probedAll = false
                    break
                }
            }
            let storageUnits = probedAll ? Set(offsets).count : sorted.count
            let reclaimable = first.fileBytes * Int64(max(0, storageUnits - 1))
            guard reclaimable > 0 else {
                if probedAll {
                    sharedOnlyGroupCount += 1
                }
                continue
            }
            groups.append(DuplicateGroup(
                id: "\(hash)-\(first.fileBytes)",
                contentHash: hash,
                fileSize: first.fileBytes,
                attachments: sorted,
                reclaimableBytes: reclaimable
            ))
        }

        groups.sort {
            if $0.reclaimableBytes != $1.reclaimableBytes { return $0.reclaimableBytes > $1.reclaimableBytes }
            return $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending
        }

        return DuplicateScanResult(
            groups: groups,
            candidateFileCount: total,
            hashedFileCount: total - skipped.count,
            skipped: skipped,
            sharedOnlyGroupCount: sharedOnlyGroupCount
        )
    }
}

/// Replaces duplicate files with APFS clones of one canonical copy.
/// The path, file contents and every chat bubble stay valid; only the duplicate blocks go.
public enum Deduplicator {
    public struct Result: Sendable {
        public var groupsProcessed: Int = 0
        public var filesCloned: Int = 0
        public var bytesReclaimed: Int64 = 0
        public var freeBytesBefore: Int64?
        public var freeBytesAfter: Int64?
        public var errors: [String] = []
    }

    public static func collapse(
        _ groups: [DuplicateGroup],
        progress: ((_ done: Int, _ total: Int) -> Void)? = nil
    ) -> Result {
        var result = Result()
        result.freeBytesBefore = freeDiskBytes()
        let total = groups.reduce(0) { $0 + max(0, $1.attachments.count - 1) }
        var done = 0

        for group in groups {
            result.groupsProcessed += 1
            let unitsBefore = storageUnitCount(group.attachments)

            // Keep the biggest already-shared group as the canonical copy, so cloning
            // the rest really does leave one shared set of blocks. Only files that are
            // still on disk count: a file can disappear between the scan and the click.
            let pool: [Attachment]
            if let biggest = largestStorageUnit(group.attachments) {
                pool = biggest
            } else if let first = group.attachments.first(where: fileExists) {
                pool = [first]
            } else {
                result.errors.append("Skipped \(group.fileName): the original file is missing")
                done += max(0, group.attachments.count - 1)
                continue
            }

            guard let canonical = pool.min(by: { $0.id < $1.id }), let source = canonical.url else {
                result.errors.append("Skipped \(group.fileName): the original file is missing")
                done += max(0, group.attachments.count - 1)
                continue
            }

            let canonicalIDs = Set(pool.map { $0.id })
            let toClone = group.attachments.filter { !canonicalIDs.contains($0.id) && fileExists($0) }

            for other in toClone {
                do {
                    // The scan may be seconds or minutes old. Check the bytes again
                    // before replacing anything, so a changed file is never overwritten.
                    guard let otherURL = other.url else {
                        throw NSError(domain: "MessagesDiet", code: 4, userInfo: [NSLocalizedDescriptionKey: "The duplicate file is missing"])
                    }
                    let sourceNow = try FileHasher.sha256(of: source)
                    let otherNow = try FileHasher.sha256(of: otherURL)
                    guard sourceNow == group.contentHash, otherNow == group.contentHash else {
                        throw NSError(domain: "MessagesDiet", code: 3, userInfo: [NSLocalizedDescriptionKey: "Changed since the scan; left untouched"])
                    }
                    try replaceWithClone(source: source, destination: other)
                    result.filesCloned += 1
                } catch {
                    result.errors.append("\(other.displayName): \(error.localizedDescription)")
                }
                done += 1
                progress?(min(done, total), total)
            }

            let unitsAfter = storageUnitCount(group.attachments)
            let unitsSaved = max(0, unitsBefore - unitsAfter)
            result.bytesReclaimed += Int64(unitsSaved) * group.fileSize
        }

        result.freeBytesAfter = freeDiskBytes()
        return result
    }

    /// Number of distinct sets of blocks behind the files still on disk. Falls back to
    /// one per remaining file when the filesystem cannot tell us.
    private static func storageUnitCount(_ attachments: [Attachment]) -> Int {
        let existing = attachments.filter(fileExists)
        guard !existing.isEmpty else { return 0 }
        var offsets: [Int64] = []
        for attachment in existing {
            guard let url = attachment.url, let offset = StorageProbe.physicalOffset(of: url) else {
                return existing.count
            }
            offsets.append(offset)
        }
        return max(1, Set(offsets).count)
    }

    private static func largestStorageUnit(_ attachments: [Attachment]) -> [Attachment]? {
        let existing = attachments.filter(fileExists)
        guard !existing.isEmpty else { return nil }
        var units: [Int64: [Attachment]] = [:]
        for attachment in existing {
            guard let url = attachment.url, let offset = StorageProbe.physicalOffset(of: url) else {
                return nil
            }
            units[offset, default: []].append(attachment)
        }
        return units.values.max { $0.count < $1.count }
    }

    private static func fileExists(_ attachment: Attachment) -> Bool {
        guard let url = attachment.url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func replaceWithClone(source: URL, destination: Attachment) throws {
        guard let destinationURL = destination.url,
              FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw NSError(domain: "MessagesDiet", code: 1, userInfo: [NSLocalizedDescriptionKey: "The duplicate file is missing"])
        }
        let sourcePath = source.path
        let destinationPath = destinationURL.path
        guard sourcePath != destinationPath else { return }

        let temp = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).messagesdiet-\(UUID().uuidString)")
        try? FileManager.default.removeItem(at: temp)

        let cloned = sourcePath.withCString { sourcePointer in
            temp.path.withCString { destinationPointer in
                clonefile(sourcePointer, destinationPointer, 0)
            }
        }
        guard cloned == 0 else {
            let code = errno
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: "Could not clone the file: \(String(cString: strerror(code)))"]
            )
        }
        defer { try? FileManager.default.removeItem(at: temp) }

        let clonedSize = try Int64(temp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1)
        guard clonedSize == destination.fileBytes else {
            throw NSError(domain: "MessagesDiet", code: 2, userInfo: [NSLocalizedDescriptionKey: "Clone size check failed; left the original untouched"])
        }

        let renamed = rename(temp.path, destinationPath)
        guard renamed == 0 else {
            let code = errno
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: "Could not replace the original: \(String(cString: strerror(code)))"]
            )
        }
    }

    public static func freeDiskBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? Int64(values?.volumeAvailableCapacity ?? 0)
    }
}
