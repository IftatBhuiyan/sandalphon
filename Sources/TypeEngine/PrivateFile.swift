import Foundation

/// Files that hold something of the user's: readable by their account only, from the first byte.
public enum PrivateFile {
    /// Writes `data` to `url` in one step (the old file stays whole until the new one is complete). The folder is
    /// made private to the user, the new file is created private before anything is written to it, and a link
    /// left where the file should be is replaced, never followed. False if the disk refused.
    @discardableResult
    public static func write(_ data: Data, to url: URL) -> Bool {
        #if os(WASI)
        return false
        #else
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        // Only into a folder that is really this user's and closed to everyone else.
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0 else { return false }
        // A copy left half-written by a run that was cut short is not kept around.
        let prefix = ".\(url.lastPathComponent)."
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) {
            unlink(folder.appendingPathComponent(name).path)
        }
        let scratch = folder.appendingPathComponent(".\(url.lastPathComponent).\(UInt64.random(in: 0 ... .max))")
        let fd = open(scratch.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let written = data.withUnsafeBytes { bytes -> Bool in
            var done = 0
            while done < bytes.count {
                let n = Foundation.write(fd, bytes.baseAddress! + done, bytes.count - done)
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        let closed = close(fd) == 0
        guard written, closed, rename(scratch.path, url.path) == 0 else {
            unlink(scratch.path)
            return false
        }
        return true
        #endif
    }
}
