import Foundation
import Darwin

public struct FileEntryInfo: Sendable {
    public let path: String
    public let exists: Bool
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let isWritable: Bool
    public let ownerUID: UInt32?
    public let fileSize: Int64
    public let creationDate: Date?

    public init(
        path: String,
        exists: Bool,
        isDirectory: Bool,
        isSymlink: Bool,
        symlinkTarget: String?,
        isWritable: Bool,
        ownerUID: UInt32?,
        fileSize: Int64,
        creationDate: Date?
    ) {
        self.path = path
        self.exists = exists
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.isWritable = isWritable
        self.ownerUID = ownerUID
        self.fileSize = fileSize
        self.creationDate = creationDate
    }
}

public protocol FileSystemProvider: Sendable {
    var homeDirectoryPath: String { get }
    var currentUID: UInt32 { get }
    var darwinCacheDirectory: String? { get }
    var darwinTempDirectory: String? { get }

    func lstatInfo(at path: String) -> FileEntryInfo
    func contentsOfDirectory(at path: String) throws -> [String]
    func readData(at path: String) throws -> Data
    func allocatedSize(of path: String) -> Int64
    func removeItem(at path: String) throws
    func trashItem(at path: String) throws -> String?
    func clearUserImmutableFlag(at path: String) throws
}

public struct DefaultFileSystemProvider: FileSystemProvider, Sendable {
    public let homeDirectoryPath: String
    public let currentUID: UInt32
    public let darwinCacheDirectory: String?
    public let darwinTempDirectory: String?

    public init(
        homeDirectoryPath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        currentUID: UInt32 = getuid(),
        darwinCacheDirectory: String? = Self.confstrPath(_CS_DARWIN_USER_CACHE_DIR),
        darwinTempDirectory: String? = Self.confstrPath(_CS_DARWIN_USER_TEMP_DIR)
    ) {
        self.homeDirectoryPath = (homeDirectoryPath as NSString).standardizingPath
        self.currentUID = currentUID
        self.darwinCacheDirectory = darwinCacheDirectory
        self.darwinTempDirectory = darwinTempDirectory
    }

    public static func confstrPath(_ name: Int32) -> String? {
        let len = confstr(name, nil, 0)
        guard len > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: len)
        let written = confstr(name, &buffer, len)
        guard written > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return path.isEmpty ? nil : (path as NSString).standardizingPath
    }

    public func lstatInfo(at path: String) -> FileEntryInfo {
        var st = stat()
        let result = lstat(path, &st)
        guard result == 0 else {
            return FileEntryInfo(
                path: path,
                exists: false,
                isDirectory: false,
                isSymlink: false,
                symlinkTarget: nil,
                isWritable: false,
                ownerUID: nil,
                fileSize: 0,
                creationDate: nil
            )
        }

        let mode = st.st_mode & S_IFMT
        let isSymlink = mode == S_IFLNK
        let isDir = mode == S_IFDIR
        let target: String? = isSymlink ? (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) : nil
        let isWritable = access(path, W_OK) == 0
        let birthtime = Date(timeIntervalSince1970: TimeInterval(st.st_birthtimespec.tv_sec))

        return FileEntryInfo(
            path: path,
            exists: true,
            isDirectory: isDir,
            isSymlink: isSymlink,
            symlinkTarget: target,
            isWritable: isWritable,
            ownerUID: st.st_uid,
            fileSize: Int64(max(0, st.st_size)),
            creationDate: birthtime
        )
    }

    public func contentsOfDirectory(at path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path)
    }

    public func readData(at path: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe])
    }

    public func allocatedSize(of path: String) -> Int64 {
        let info = lstatInfo(at: path)
        guard info.exists else { return 0 }
        if info.isSymlink {
            return info.fileSize
        }
        if !info.isDirectory {
            let url = URL(fileURLWithPath: path)
            if let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]),
               let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize {
                return Int64(bytes)
            }
            return info.fileSize
        }

        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: path, isDirectory: true)
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) else {
                continue
            }
            if values.isSymbolicLink == true {
                continue
            }
            if values.isRegularFile == true {
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
            }
        }
        return total
    }

    public func removeItem(at path: String) throws {
        try FileManager.default.removeItem(atPath: path)
    }

    public func trashItem(at path: String) throws -> String? {
        var resultURL: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &resultURL)
        return resultURL?.path
    }

    public func clearUserImmutableFlag(at path: String) throws {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        if (st.st_flags & UInt32(UF_IMMUTABLE)) != 0 {
            _ = lchflags(path, st.st_flags & ~UInt32(UF_IMMUTABLE))
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            let rootURL = URL(fileURLWithPath: path, isDirectory: true)
            if let enumerator = FileManager.default.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: [],
                errorHandler: { _, _ in true }
            ) {
                for case let url as URL in enumerator {
                    var childStat = stat()
                    if lstat(url.path, &childStat) == 0, (childStat.st_flags & UInt32(UF_IMMUTABLE)) != 0 {
                        _ = lchflags(url.path, childStat.st_flags & ~UInt32(UF_IMMUTABLE))
                    }
                }
            }
        }
    }
}
