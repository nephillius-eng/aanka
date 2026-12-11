import Foundation

enum NativeArchive {
    static func read(_ name: String,from url: URL,limit: Int) throws -> Data {
        guard limit >= 0 else { throw DrawingFileError.tooLarge }
        var bytes: UnsafeMutableRawPointer?
        var count = 0
        let status = aanka_archive_read(url.path,name,limit,&bytes,&count)
        if status == AANKA_ARCHIVE_LIMIT { throw DrawingFileError.tooLarge }
        guard status == AANKA_ARCHIVE_OK,let bytes else { throw DrawingFileError.archive }
        if count == 0 {
            aanka_archive_release(bytes)
            return Data()
        }
        return Data(bytesNoCopy:bytes,count:count,deallocator:.custom { pointer,_ in aanka_archive_release(pointer) })
    }

    static func write(to url: URL,entries: (_ add: (String,Data) throws -> Void) throws -> Void) throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:false,
                                                attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:scratch) }
        let archive = scratch.appendingPathComponent("package.zip")
        guard let stream = aanka_archive_writer(archive.path) else { throw DrawingFileError.archive }
        do {
            try entries { name,data in
                let written = data.withUnsafeBytes { aanka_archive_add(stream,name,$0.baseAddress,$0.count) }
                guard written else { throw DrawingFileError.archive }
            }
        } catch {
            _ = aanka_archive_close(stream)
            throw error
        }
        guard aanka_archive_close(stream) else { throw DrawingFileError.archive }
        try Data(contentsOf:archive,options:.mappedIfSafe).write(to:url,options:.atomic)
    }
}
