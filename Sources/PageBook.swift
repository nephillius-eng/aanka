import AppKit
import UniformTypeIdentifiers

struct BookPage: Identifiable {
    let id: UUID
    var name: String
    let painting: Painting

    init(id: UUID = UUID(),name: String,painting: Painting) {
        self.id = id
        self.name = name
        self.painting = painting
    }
}

enum BookFiles {
    static let type = UTType(exportedAs:"studio.aanka.book",conformingTo:.zip)
    static let limit = 32
    private static let payloadLimit = 512*1024*1024

    private struct Manifest: Codable {
        struct Page: Codable {
            var id: UUID
            var name: String
            var filename: String { id.uuidString.lowercased()+".json" }
        }
        var version = 1
        var selected: UUID?
        var pages: [Page]

        var valid: Bool {
            version == 1 && (1...BookFiles.limit).contains(pages.count) &&
                Set(pages.map(\.id)).count == pages.count &&
                pages.allSatisfy { !$0.name.isEmpty && $0.name.utf16.count <= 256 }
        }
    }

    static func save(_ pages: [BookPage],selected: UUID?,to url: URL) throws {
        let manifest = Manifest(selected:selected,pages:pages.map { Manifest.Page(id:$0.id,name:$0.name) })
        guard manifest.valid else { throw DrawingFileError.invalid }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:scratch) }
        try JSONEncoder().encode(manifest).write(to:scratch.appendingPathComponent("book.json"))
        var total = 0
        for (page,entry) in zip(pages,manifest.pages) {
            let payload = try DrawingFiles.payload(for:page.painting)
            total += payload.count
            guard total <= payloadLimit else { throw DrawingFileError.tooLarge }
            try payload.write(to:scratch.appendingPathComponent(entry.filename))
        }
        let archive = scratch.appendingPathComponent("book.zip")
        _ = try DrawingFiles.process("/usr/bin/zip",["-q","-6",archive.path,"book.json"]+manifest.pages.map(\.filename),
                                     directory:scratch)
        try Data(contentsOf:archive,options:.mappedIfSafe).write(to:url,options:.atomic)
    }

    static func load(_ url: URL) throws -> (pages:[BookPage],selected:UUID?) {
        let payload = try DrawingFiles.process("/usr/bin/unzip",["-p",url.path,"book.json"],directory:nil,limit:64*1024)
        let manifest = try JSONDecoder().decode(Manifest.self,from:payload)
        guard manifest.valid else { throw DrawingFileError.invalid }
        var total = 0
        let pages = try manifest.pages.map { entry in
            let payload = try DrawingFiles.process("/usr/bin/unzip",["-p",url.path,entry.filename],directory:nil,
                                                   limit:min(DrawingFiles.maximumPayload,payloadLimit-total))
            total += payload.count
            let contents = try DrawingFiles.contents(from:payload)
            let drawing = Painting()
            drawing.install(contents,clean:true)
            return BookPage(id:entry.id,name:entry.name,painting:drawing)
        }
        return (pages,manifest.selected)
    }
}

extension Painting {
    func install(_ contents: DrawingContents,url: URL? = nil,clean: Bool) {
        reset(width:contents.width,height:contents.height,layers:contents.layers,url:url,clean:clean,
              depth:contents.depth,profile:contents.profile,guides:contents.guides,
              selectionChannels:contents.selectionChannels,perspective:contents.perspective,
              symmetry:contents.symmetry,geometricRuler:contents.geometricRuler)
    }
}
