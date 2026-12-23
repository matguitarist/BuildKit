import Foundation

/// Inspects and prunes stale tool/library/build caches created under a launcher's cache root.
public enum BuildCache {
    /// Total allocated/file bytes inside `folder` (returns 0 if missing).
    public static func diskUsage(of folder: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return 0 }
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    /// Removes top-level subdirectories in `folder` matching `prefix` whose names are not in `keeping`.
    /// Returns the URLs removed.
    @discardableResult
    public static func prune(in folder: URL, matchingPrefix prefix: String, keeping: Set<String>) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        var removed: [URL] = []
        for item in items {
            let name = item.lastPathComponent
            guard name.hasPrefix(prefix), !keeping.contains(name) else { continue }
            if (try? fm.removeItem(at: item)) != nil {
                removed.append(item)
            }
        }
        return removed
    }

    /// Removes any leftover `.partial-*` or `.staging-*` temporary folders inside `folder`.
    @discardableResult
    public static func cleanIncompleteStaging(in folder: URL) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return []
        }
        var removed: [URL] = []
        for item in items {
            let name = item.lastPathComponent
            guard name.hasPrefix(".") && (name.contains(".partial-") || name.contains(".staging-")) else { continue }
            if (try? fm.removeItem(at: item)) != nil {
                removed.append(item)
            }
        }
        return removed
    }
}
