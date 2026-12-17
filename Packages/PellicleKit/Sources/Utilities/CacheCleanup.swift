import Foundation

public enum CacheCleanup {
    /// Deletes regular files under directory last modified before cutoff, then the folders that emptied as a result.
    /// Symbolic links are never followed or deleted. Returns how many files went.
    @discardableResult
    public static func removeFiles(in directory: URL, modifiedBefore cutoff: Date, fileManager: FileManager = .default) -> Int {
        let root = directory.resolvingSymlinksInPath()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: keys) else { return 0 }
        var removed = 0
        var emptiedCandidates = Set<URL>()
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true, values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified < cutoff,
                  (try? fileManager.removeItem(at: url)) != nil else { continue }
            removed += 1
            emptiedCandidates.insert(url.deletingLastPathComponent().resolvingSymlinksInPath())
        }
        removeEmptyFolders(emptiedCandidates, below: root, fileManager: fileManager)
        return removed
    }

    private static func removeEmptyFolders(_ candidates: Set<URL>, below root: URL, fileManager: FileManager) {
        var pending = candidates
        while let folder = pending.max(by: { $0.pathComponents.count < $1.pathComponents.count }) {
            pending.remove(folder)
            guard folder.path.hasPrefix(root.path + "/"),
                  (try? fileManager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true,
                  (try? fileManager.removeItem(at: folder)) != nil else { continue }
            pending.insert(folder.deletingLastPathComponent())
        }
    }
}
