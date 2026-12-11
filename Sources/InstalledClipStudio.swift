import Foundation

struct InstalledClipStudio {
    let root: URL

    static var local: Self? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for path in ["Library/CELSYS","Documents/CELSYS"] {
            let location = Self(root:home.appendingPathComponent(path,isDirectory:true).resolvingSymlinksInPath())
            if FileManager.default.fileExists(atPath:location.toolDatabase.path) { return location }
        }
        return nil
    }

    var toolDatabase: URL {
        root.appendingPathComponent("CLIPStudioPaintVer1_5_0/Tool/EditImageTool.todb")
    }

    var downloadedDatabase: URL {
        toolDatabase.deletingLastPathComponent().appendingPathComponent("EditImageToolDownloadTool.dtdb")
    }

    func readBrushes() throws -> (brushes:[ImportedBrush],warnings:[String]) {
        let active = try SUTReader.load(toolDatabase,installed:self)
        guard FileManager.default.fileExists(atPath:downloadedDatabase.path) else { return active }
        do {
            let downloads = try SUTReader.load(downloadedDatabase,installed:self,downloaded:true)
            let names = Set(active.brushes.map { $0.name.trimmingCharacters(in:.whitespacesAndNewlines) })
            let additional = downloads.brushes.filter { !names.contains($0.name.trimmingCharacters(in:.whitespacesAndNewlines)) }
            return (active.brushes + additional, Array(Set(active.warnings + downloads.warnings)).sorted())
        } catch {
            return (active.brushes,active.warnings + ["The Clip Studio download database could not be read."])
        }
    }

    var catalog: URL { root.appendingPathComponent("CLIPStudioCommon/Material",isDirectory:true) }

    func material(_ reference: String,asGrain: Bool) -> GrainImage? {
        let parts = reference.split(separator:":").map(String.init)
        guard parts.count >= 4,parts.first == ".",
              parts.dropFirst().allSatisfy({ !$0.contains("/") && $0 != "." && $0 != ".." }),
              parts.last?.lowercased().hasSuffix(".layer") == true else { return nil }
        let relative = parts.dropFirst().joined(separator:"/")
        let parents = [catalog,catalog.appendingPathComponent("Install"),catalog.appendingPathComponent("Install2")]
        for parent in parents {
            let url = parent.appendingPathComponent(relative).resolvingSymlinksInPath()
            guard url.path.hasPrefix(catalog.path + "/"),
                  let values = try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
                  values.isRegularFile == true, let length = values.fileSize,(1...32*1024*1024).contains(length),
                  let bytes = try? Data(contentsOf:url,options:.mappedIfSafe),
                  let image = try? CSPMaterial.decode(bytes,asGrain:asGrain) else { continue }
            return image
        }
        return nil
    }
}
