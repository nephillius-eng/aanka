import Foundation
import Darwin

private final class RecoveryDirectoryLock {
    private let descriptor: Int32

    init?(_ directory: URL) {
        let path = directory.appendingPathComponent("session.lock").path
        let fd = open(path,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd,LOCK_EX|LOCK_NB) == 0 else { close(fd); return nil }
        descriptor = fd
    }

    deinit { close(descriptor) }
}

struct RecoveryCandidate {
    let url: URL
    let modified: Date
    fileprivate let directory: URL
    fileprivate let lock: RecoveryDirectoryLock

    var isBook: Bool { url.pathExtension == "aankabook" }
}

enum RecoverySnapshot {
    case drawing(Painting)
    case book([BookPage],selected: UUID?)

    var fileName: String {
        switch self {
        case .drawing: "Drawing.aanka"
        case .book: "Book.aankabook"
        }
    }

    func write(to url: URL) throws {
        switch self {
        case .drawing(let drawing): try DrawingFiles.save(drawing,to:url)
        case .book(let pages,let selected): try BookFiles.save(pages,selected:selected,to:url)
        }
    }
}

final class RecoveryStore {
    private let root: URL
    private let current: URL
    private let lock: RecoveryDirectoryLock
    private let queue = DispatchQueue(label:"studio.aanka.recovery",qos:.utility)
    private static let names = ["Drawing.aanka","Book.aankabook"]

    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("Aanka Builders/Recovery",isDirectory:true)) throws {
        self.root = root
        current = root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:current,withIntermediateDirectories:true,
                                                attributes:[.posixPermissions:0o700])
        guard let lock = RecoveryDirectoryLock(current) else { throw DrawingFileError.archive }
        self.lock = lock
    }

    func checkpoint(_ snapshot: RecoverySnapshot,completion: @escaping (Bool) -> Void) {
        queue.async {
            var saved = false
            do {
                try snapshot.write(to:self.current.appendingPathComponent(snapshot.fileName))
                for name in Self.names where name != snapshot.fileName {
                    try? FileManager.default.removeItem(at:self.current.appendingPathComponent(name))
                }
                saved = true
            } catch {
                NSLog("Aanka could not create its recovery checkpoint: %@",error.localizedDescription)
            }
            let outcome = saved
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    func latest() -> RecoveryCandidate? {
        let keys: [URLResourceKey] = [.isDirectoryKey,.isSymbolicLinkKey,.contentModificationDateKey,.isRegularFileKey]
        guard let directories = try? FileManager.default.contentsOfDirectory(at:root,
            includingPropertiesForKeys:keys,options:.skipsHiddenFiles) else { return nil }
        var latest: RecoveryCandidate?
        for directory in directories where directory != current {
            guard UUID(uuidString:directory.lastPathComponent) != nil,
                  let values = try? directory.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
                  values.isDirectory == true,values.isSymbolicLink != true,
                  let lock = RecoveryDirectoryLock(directory) else { continue }
            for name in Self.names {
                let file = directory.appendingPathComponent(name)
                guard let properties = try? file.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),
                      properties.isRegularFile == true,properties.isSymbolicLink != true,
                      let date = properties.contentModificationDate,
                      latest.map({ date > $0.modified }) ?? true else { continue }
                latest = RecoveryCandidate(url:file,modified:date,directory:directory,lock:lock)
            }
        }
        return latest
    }

    func adopt(_ candidate: RecoveryCandidate) throws {
        try queue.sync {
            let destination = current.appendingPathComponent(candidate.url.lastPathComponent)
            try Data(contentsOf:candidate.url,options:.mappedIfSafe).write(to:destination,options:.atomic)
            for name in Self.names where name != destination.lastPathComponent {
                try? FileManager.default.removeItem(at:current.appendingPathComponent(name))
            }
            try? FileManager.default.removeItem(at:candidate.directory)
        }
    }

    func clear() {
        queue.async {
            for name in Self.names { try? FileManager.default.removeItem(at:self.current.appendingPathComponent(name)) }
        }
    }

    func finish() {
        queue.sync { try? FileManager.default.removeItem(at:current) }
    }
}

extension Painting {
    func recoveryCopy() -> Painting {
        let copy = Painting()
        // Tile storage is copy-on-write. The worker owns separate layer objects.
        let snapshot = layers.map { $0.duplicate(parent:$0.parent,rename:false,id:$0.id,includeRuler:true) }
        copy.reset(width:width,height:height,layers:snapshot,url:nil,clean:true,depth:depth,profile:profile,
                   guides:guides,selectionChannels:selectionChannels,perspective:perspective,
                   symmetry:symmetry,geometricRuler:geometricRuler)
        return copy
    }
}
