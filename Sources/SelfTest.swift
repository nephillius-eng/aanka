import AppKit

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func runSelfTest() throws {
    func check(_ success: @autoclosure () -> Bool, _ expectation: String) throws {
        guard success() else { throw TestFailure(description: expectation) }
    }
    let ink = Pigment(0xC44A34)
    let painting = Painting()
    painting.reset(width: 193, height: 129, layers: [PaintLayer("Inks")], url: nil, clean: true)
    guard let layer = painting.activeLayer else { throw TestFailure(description: "Missing active layer") }

    func draw(_ settings: BrushSettings, start: CGPoint, end: CGPoint, pressure: Double = 1) {
        let stroke = BrushStroke(painting: painting, layer: layer, settings: settings,
                                 start: PenSample(point: start, pressure: pressure))
        stroke.advance(to: PenSample(point: end, pressure: pressure), final: true)
        stroke.finish()
    }

    let settings = BrushSettings(tip: .ink, pigment: ink, diameter: 8, opacity: 1, smoothing: 0.4, erasing: false)
    draw(settings, start: CGPoint(x: 17, y: 9), end: CGPoint(x: 191, y: 9))
    try check(layer.tiles.count == 4, "Expected continuous painting across four tiles")
    for x in [17, 63, 64, 127, 128, 191, 192] {
        try check(painting.sample(at: CGPoint(x: x, y: 9)) == ink, "Incorrect stroke at pixel \(x), 9")
    }
    try check(painting.sample(at: CGPoint(x: 17, y: 54)) == Pigment(0xFFFFFF), "Tile row orientation")
    try check(painting.modified && painting.canUndo, "Stroke must dirty the document and register undo")
    painting.undo()
    try check(layer.tiles.isEmpty && !painting.modified && painting.canRedo, "Stroke undo must deallocate empty tiles")
    painting.redo()
    try check(painting.sample(at: CGPoint(x: 128, y: 9)) == ink, "Stroke redo")

    draw(settings, start: CGPoint(x: 25, y: 80), end: CGPoint(x: 100, y: 80), pressure: 0.1)
    try check(painting.sample(at: CGPoint(x: 52, y: 80)) != ink, "Light pressure should reduce opacity")
    try check(painting.sample(at: CGPoint(x: 52, y: 83)) == Pigment(0xFFFFFF), "Light pressure should reduce diameter")
    let eraser = BrushSettings(tip: .ink, pigment: ink, diameter: 20, opacity: 1, smoothing: 0, erasing: true)
    draw(eraser, start: CGPoint(x: 36, y: 9), end: CGPoint(x: 36, y: 9))
    try check(painting.sample(at: CGPoint(x: 36, y: 9)) == Pigment(0xFFFFFF), "Eraser should clear alpha")
    painting.undo()
    try check(painting.sample(at: CGPoint(x: 36, y: 9)) == ink, "Eraser undo")
    painting.addLayer()
    guard let top = painting.activeLayer else { throw TestFailure(description: "Missing second layer") }
    painting.change(top, \.blend, .multiply, action: "Set Blend Mode")
    painting.change(top, \.opacity, 0.36, action: "Set Layer Opacity")
    painting.change(top, \.locked, true, action: "Lock layer")

    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let url = temp.appendingPathComponent("Round Trip.aanka")
    try DrawingFiles.save(painting, to: url)
    painting.markSaved(url)
    try check(!painting.modified, "Save should establish the clean revision")
    let reopened = try DrawingFiles.load(url)
    try check(reopened.width == 193 && reopened.height == 129, "Canvas dimensions should survive save")
    try check(reopened.layers.count == 2 && reopened.layers[1].locked &&
              reopened.layers[1].blend == .multiply && reopened.layers[1].opacity == 0.36, "Layer attributes should survive save")
    try check(reopened.layers[0].tiles.mapValues(\.bytes) == layer.tiles.mapValues(\.bytes), "Saved tile content should be lossless")

    let png = temp.appendingPathComponent("Round Trip.png")
    try DrawingFiles.png(painting, to: png)
    let (imported, width, height) = try DrawingFiles.imageLayer(png)
    try check((width, height) == (193, 129), "Exported PNG size")
    for point in [(17, 9), (192, 9), (19, 51), (38, 80)] {
        let key = TileKey(x: point.0 / tileSize, y: point.1 / tileSize)
        let offset = ((point.1 % tileSize) * tileSize + point.0 % tileSize) * 4
        try check(imported.tiles[key]?.bytes[offset + 3] == layer.tiles[key]?.bytes[offset + 3],
                  "PNG round trip should preserve orientation and transparency")
    }
    painting.change(layer, \.visible, false, action: "Hide layer")
    try check(painting.sample(at: CGPoint(x: 17, y: 9)) == Pigment(0xFFFFFF), "Hidden layers must leave the composite")
    painting.undo()
    try check(!painting.modified && painting.sample(at: CGPoint(x: 17, y: 9)) == ink, "Undo back to the save point")
}

func runStudioChecks(fixtures: URL? = nil) throws {
    func check(_ test: @autoclosure () -> Bool, _ expected: String) throws {
        guard test() else { throw TestFailure(description: expected) }
    }

    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Aanka-Checks-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let group = PaintLayer("Foreground", kind: .group)
    let layer = PaintLayer("Precision"); layer.parent = group.id
    let clip = PaintLayer("Glaze"); clip.parent = group.id; clip.clipped = true; clip.blend = .linearDodge
    let vector = PaintLayer("Thread", kind: .vector)
    let painting = Painting()
    let profile = CGColorSpace(name: CGColorSpace.displayP3)?.copyICCData() as Data?
    painting.reset(width: 193, height: 129, layers: [group, layer, clip, vector], url: nil, clean: true,
                   depth: 16, profile: profile, guides: [CanvasGuide(vertical: true, position: 80)])
    let key = TileKey(x: 0, y: 0)
    var base = Tile(depth: 16)
    base.put(SIMD4(10001, 22347, 41675, 65535), at: 0)
    base.put(SIMD4(4000, 9000, 18000, 28001), at: 4)
    var top = Tile(depth: 16)
    top.put(SIMD4(15000, 8750, 3750, 65535), at: 0)
    top.put(SIMD4(12345, 20000, 30000, 65535), at: 8)
    layer.tiles[key] = base; layer.label = .blue
    clip.tiles[key] = top
    painting.redraw()
    try check(painting.renderedTile(key)?.channel(0) == 25001, "Layered 16-bit blend rounds at 16 bits")
    try check(painting.renderedTile(key)?.channel(11) == 0, "Clipped pixel extends beyond its clipping base")
    group.offset = CGPoint(x: 9, y: 8)
    painting.redraw()
    let moved = tileAddress(9, 8)
    try check(painting.renderedTile(moved.key)?.channel(moved.index) == 25001, "Moving a group moves its visible descendants")
    painting.select(layer)
    painting.addMask(layer)
    try check(painting.paintingMask, "New masks should be selected as the painting target")
    let settings = BrushSettings(tip: .ink, pigment: Pigment(0), diameter: 2, opacity: 1, smoothing: 0, erasing: false)
    let stroke = BrushStroke(painting: painting, layer: layer, settings: settings,
                             start: PenSample(point: CGPoint(x: 9.5, y: 8.5), pressure: 1))
    stroke.finish()
    try check(layer.mask?[key]?.channel(3) == 0, "A black brush paints zero coverage in a 16-bit layer mask")
    painting.undo()
    try check(layer.mask?.isEmpty == true, "Undo should restore the mask's sparse default")

    let path = VectorPath(nodes: [VectorNode(point: CGPoint(x: 8, y: 14), outgoing: CGPoint(x: 10, y: 30)),
                                  VectorNode(point: CGPoint(x: 48, y: 10), incoming: CGPoint(x: 42, y: 0))],
                          stroke: 0xD6A341, width: 3)
    painting.change(vector, \.paths, [path], action: "Add Test Path")
    let svg = temp.appendingPathComponent("paths.svg")
    try SVGWriter.write(painting, to: svg)
    let text = try String(contentsOf: svg, encoding: .utf8)
    try check(text.contains("<path") && text.contains("C 10.0000 30.0000"), "SVG export retains editable cubic geometry")
    let svgHeader = try SVGSource(url: svg)
    try check(svgHeader.width == 193 && svgHeader.height == 129, "SVG dimensions and view box")
    let archive = temp.appendingPathComponent("Studio.aanka")
    try DrawingFiles.save(painting, to: archive)
    let reopened = try DrawingFiles.load(archive)
    try check(reopened.depth == 16 && reopened.profile == profile && reopened.guides == painting.guides, "Native v2 color, guides, and depth")
    try check(reopened.layers.map(\.id) == painting.layers.map(\.id) && reopened.layers[1].parent == group.id &&
              reopened.layers[1].mask != nil && reopened.layers[2].clipped && reopened.layers[3].paths == [path],
              "Native v2 layer hierarchy, masks, and vectors")

    painting.reset(width: 65, height: 67, layers: [layer.duplicate(parent: nil, rename: false)], url: nil,
                   clean: true, depth: 16, profile: profile)
    let png = temp.appendingPathComponent("Precision.png")
    try DrawingFiles.png(painting, to: png)
    let (pixels, width, height, precision, loadedProfile) = try DrawingFiles.decodedImage(png)
    try check((width, height, precision) == (65, 67, 16), "PNG preserves bit depth and dimensions")
    try check(loadedProfile != nil, "PNG retained an RGB color profile")
    try check(pixels.tiles[key]?.channel(0) == 10001 && pixels.tiles[key]?.channel(3) == 65535, "16-bit RGBA PNG preserved channel values")

    let a = PaintLayer("Left"); a.tiles[key] = base; a.offset.x = 5
    let b = PaintLayer("Key"); b.tiles[key] = base; b.offset.x = 23
    let c = PaintLayer("Right"); c.tiles[key] = base; c.offset.x = 39
    painting.reset(width: 100, height: 100, layers: [a,b,c], url: nil, clean: true, depth: 16)
    painting.selected = b.id; painting.additional = [a.id, c.id]; painting.keyLayer = a.id
    painting.align(.gapX, target: .canvas)
    try check(a.offset.x == 0 && c.offset.x == 98 && b.offset.x == 49, "Canvas-target distribution")
    painting.jumpHistory(to: 0)
    try check(a.offset.x == 5 && b.offset.x == 23 && c.offset.x == 39, "History jumps atomically undo distribution")
    painting.align(.left, target: .key)
    try check(a.offset.x == 5 && b.offset.x == 5 && c.offset.x == 5, "Align to the designated key layer")
    try check(!painting.canRedo, "A new history branch clears redo")

    let line = PaintLayer("Diagonal")
    painting.reset(width: 193, height: 129, layers: [line], url: nil, clean: true)
    let start = CGPoint(x: 10.5, y: 10.5), finish = CGPoint(x: 182.5, y: 96.5)
    let paintedLine = BrushStroke(painting: painting, layer: line,
        settings: BrushSettings(tip: .ink, pigment: Pigment(0), diameter: 12, opacity: 1, smoothing: 0.24, erasing: false),
        start: PenSample(point: start, pressure: 1))
    paintedLine.advance(to: PenSample(point: finish, pressure: 1), final: true)
    paintedLine.finish()
    for x in 11...181 {
        try check(painting.sample(at: CGPoint(x: Double(x) + 0.5, y: 10.5 + Double(x - 10) / 2)) == Pigment(0),
                  "Diagonal stroke has a gap at tile pixel \(x)")
    }

    var v2 = BinaryWriter()
    v2.u32(0); v2.u16(19); v2.unicode("Legacy Sample")
    v2.byte(1)
    for _ in 0..<4 { v2.u16(0) }
    v2.u32(0); v2.u32(0); v2.u32(2); v2.u32(3); v2.u16(8); v2.byte(1)
    v2.u16(4); v2.u16(2)
    v2.data.append(contentsOf: [2, 0, 128, 255, 254, 64])
    var abr = BinaryWriter()
    abr.u16(2); abr.u16(1); abr.u16(2); abr.block(v2.data)
    let legacy = try ABRReader.decode(abr.data, pack: "Fixture")
    try check(legacy.brushes.first?.name == "Legacy Sample" && legacy.brushes.first?.samples ==
              [0, 32896, 65535, 16448, 16448, 16448], "Legacy ABR names, spacing and PackBits decoding")

    var legacyV1 = BinaryWriter()
    legacyV1.u16(1); legacyV1.u16(1); legacyV1.u16(1)
    var computed = BinaryWriter()
    computed.u32(0); computed.u16(25); computed.u16(21); computed.u16(77)
    computed.u16(0); computed.u16(100)
    legacyV1.block(computed.data)
    let computedPack = try ABRReader.decode(legacyV1.data, pack: "Legacy v1")
    try check(computedPack.brushes.first?.diameter == 21 && computedPack.brushes.first?.samples.contains(65535) == true,
              "Legacy v1 computed brush geometry")

    if PSDCodec.installed {
        let psd = temp.appendingPathComponent("Bands.psd")
        group.offset = .zero
        vector.visible = false
        layer.mask = [key: top]
        layer.maskEnabled = false
        painting.reset(width: 193, height: 129, layers: [group, layer, clip], url: nil, clean: true, depth: 16, profile: profile)
        try PSDCodec.write(painting, to: psd)
        let (roundTrip, warnings) = try PSDCodec.read(psd)
        try check(warnings.isEmpty, "Editable PSD round-trip reported: \(warnings)")
        try check(roundTrip.depth == 16 && roundTrip.profile == profile && roundTrip.layers.count == 3, "PSD dimensions, layer count, and color")
        let found = roundTrip.layers.first { $0.name == "Precision" }
        let foundClip = roundTrip.layers.first { $0.name == "Glaze" }
        try check(found?.kind == .raster && found?.parent == roundTrip.layers.first?.id && found?.mask != nil &&
                  found?.maskEnabled == false && foundClip?.clipped == true && foundClip?.blend == .linearDodge,
                  "PSD group membership and mask / clipping attributes")
        try check(found?.tiles[key]?.channel(0) == 10001, "Untouched 16-bit PSD sample must remain exact")
        if let fixtures {
            let files = try FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)
            for url in files where url.pathExtension.lowercased() == "psd" {
                let (imported, notices) = try PSDCodec.read(url)
                try check(imported.layers.count > 0 || !notices.isEmpty, "PSD fixture has an editable stack or preflight warnings")
                print("\(url.lastPathComponent): \(imported.depth)-bit, \(imported.layers.count) layers; \(notices.joined(separator: "; "))")
                if notices.isEmpty, !url.lastPathComponent.contains("Roundtrip") {
                    let target = temp.appendingPathComponent("Retest-" + url.lastPathComponent)
                    painting.reset(width: imported.width, height: imported.height, layers: imported.layers, url: nil,
                                   clean: true, depth: imported.depth, profile: imported.profile)
                    try PSDCodec.write(painting, to: target)
                    let (actual, loss) = try PSDCodec.read(target)
                    try check(loss.isEmpty && actual.depth == imported.depth && actual.profile == imported.profile &&
                              actual.layers.count == imported.layers.count, "Real PSD round-trip header: \(url.lastPathComponent)")
                    for (before, after) in zip(imported.layers, actual.layers) {
                        try check(before.name == after.name && before.kind == after.kind &&
                                  before.offset == after.offset && before.pixelFrame == after.pixelFrame &&
                                  before.clipped == after.clipped && before.blend == after.blend &&
                                  before.maskEnabled == after.maskEnabled && before.maskFrame == after.maskFrame,
                                  "Real PSD layer attributes: \(before.name)")
                        try check(before.tiles.mapValues(\.sourceChannels) == after.tiles.mapValues(\.sourceChannels),
                                  "Real PSD untouched raster channel values: \(before.name)")
                    }
                }

            }
        }
    }

    if let fixtures {
        for url in try FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil) {
            if url.pathExtension.lowercased() == "abr" {
                let pack = try ABRReader.load(url)
                try check(!pack.brushes.isEmpty, "Real ABR fixture should contain paintable brushes")
                if url.lastPathComponent == "Krita-legacy-test.abr" {
                    guard let leaf = pack.brushes.first(where:{ $0.name == "29" }),let profile = leaf.design else {
                        throw TestFailure(description:"Krita leaf preset is missing")
                    }
                    try check(profile.control(.size).minimum == 0.24 && profile.scatterFollowsStroke == true &&
                              profile.control(.scatterY).maximum == 0.9 && profile.scatter == 0,
                              "Krita leaf preset preserves the size floor and perpendicular scatter")
                }
                if let brush = pack.brushes.first {
                    let target = PaintLayer("ABR Stamp")
                    painting.reset(width: 64, height: 64, layers: [target], url: nil, clean: true, depth: 16)
                    let settings = BrushSettings(tip: .ink, pigment: Pigment(0xAA4422), diameter: 36, opacity: 1,
                                                 smoothing: 0, erasing: false, stamp: brush, profile: brush.design)
                    let stroke = BrushStroke(painting: painting, layer: target, settings: settings,
                                             start: PenSample(point: CGPoint(x: 32, y: 32), pressure: 1))
                    stroke.finish()
                    try check(target.tiles.values.contains(where: \.hasAlpha), "Imported ABR preset can paint")
                }
                print("\(url.lastPathComponent): \(pack.brushes.count) brushes; \(pack.brushes.first?.name ?? ""); \(pack.warnings.joined(separator: "; "))")
            } else if url.pathExtension.lowercased() == "aanka" {
                let old = try DrawingFiles.load(url)
                try check(old.depth == 8 && !old.layers.isEmpty && old.layers[0].tiles.values.contains(where: \.hasAlpha),
                          "Aanka 0.1 file migrates with original raster content")
            }
        }
    }
}

func runSelectionAndTransformChecks() throws {
    func check(_ value: @autoclosure () -> Bool, _ expectation: String) throws {
        guard value() else { throw TestFailure(description: expectation) }
    }

    let painting = Painting()
    let layer = PaintLayer("Selection Check")
    painting.reset(width: 160, height: 100, layers: [layer], url: nil, clean: true, depth:16)
    let rect = CGRect(x:52,y:20,width:18,height:20)
    let region = SelectionMask.shape(CGPath(rect:rect,transform:nil),width:160,height:100)
    try check(region.bounds == rect && region.coverage(52,20) == 255 && region.coverage(51,20) == 0,
              "Marquee mask dimensions and row orientation")
    try check(region.coverage(64,25) == 255, "A marquee crosses a tile boundary")
    let ellipse = SelectionMask.shape(CGPath(ellipseIn: CGRect(x:61,y:20,width:25,height:25),transform:nil),width:160,height:100)
    try check(ellipse.coverage(73,32) == 255 && ellipse.coverage(61,20) < 128, "Elliptical marquee coverage")
    try check(region.merged(with:ellipse,mode:.add).coverage(73,32) == 255, "Add selections")
    try check(region.merged(with:ellipse,mode:.intersect).coverage(55,27) == 0, "Intersect selections")
    try check(region.merged(with:ellipse,mode:.subtract).coverage(67,32) == 0, "Subtract selections")
    try check(region.inverted().coverage(0,0) == 255 && region.inverted().coverage(55,25) == 0, "Invert sparse selection")
    try check(region.refined(.grow,radius:3).coverage(49,29) == 255, "Grow across geometry")
    try check(region.refined(.shrink,radius:2).coverage(52,32) == 0, "Shrink an edge")
    let feather = region.refined(.feather,radius:2)
    try check((1...254).contains(feather.coverage(52,30)) && feather.coverage(58,30) == 255, "Feather alpha")

    painting.setSelection(region, action:"Rectangular Marquee")
    try check(!painting.modified, "Making a transient selection should not dirty document")
    let ink = Pigment(0xA54522)
    let stroke = BrushStroke(painting:painting,layer:layer,
        settings:BrushSettings(tip:.ink,pigment:ink,diameter:28,opacity:1,smoothing:0,erasing:false),
        start:PenSample(point:CGPoint(x:55.5,y:28.5),pressure:1))
    stroke.advance(to:PenSample(point:CGPoint(x:69.5,y:28.5),pressure:1),final:true)
    stroke.finish()
    try check(painting.sample(at:CGPoint(x:51,y:28)) == Pigment(0xFFFFFF), "Paint honors a selected boundary")
    try check(painting.sample(at:CGPoint(x:64,y:28)) == ink, "Paint is applied inside the selected area")
    try check(painting.sample(at:CGPoint(x:71,y:27)) == Pigment(0xFFFFFF), "Brush respects next-tile selection edge")

    let marqueeBefore = painting.selection
    guard let transform = RasterTransform(painting:painting,mode:.free) else { throw TestFailure(description:"Free transform starts") }
    let shifted = transform.original.controls.map { CGPoint(x:$0.x+24,y:$0.y+8) }
    transform.current = TransformMapping(source: transform.original.source, controls:shifted, mode:.free)
    try check(transform.preview(), "Free transform preview")
    try check(painting.sample(at:CGPoint(x:88,y:36)) == ink && painting.sample(at:CGPoint(x:64,y:28)) == Pigment(0xFFFFFF),
              "Free transform translates selected paint")
    transform.cancel()
    try check(painting.selection == marqueeBefore && painting.sample(at:CGPoint(x:64,y:28)) == ink,
              "Cancelling transform restores paint and selection")
    try check(transform.commit(), "Apply transforms in one command")
    try check(painting.selection?.coverage(88,36) == 255, "Transform moves selection outline with pixels")
    painting.undo()
    try check(painting.sample(at:CGPoint(x:64,y:28)) == ink && painting.selection == marqueeBefore, "Transform undo is atomic")
    painting.redo()
    try check(painting.sample(at:CGPoint(x:88,y:36)) == ink, "Transform redo restores movement")

    painting.setSelection(nil,action:"Deselect")
    let perspective = TransformMapping(source:rect,controls:[
        CGPoint(x:52,y:20),CGPoint(x:76,y:17),CGPoint(x:57,y:42),CGPoint(x:68,y:42)],mode:.perspective)
    try check(perspective.inverse()?(CGPoint(x:62,y:30)) != nil, "Projective mapping covers a deformed quad")
    let warpBase = TransformMapping.start(rect,mode:.warp)
    var nodes = warpBase.controls
    nodes[4].x += 2
    let warp = TransformMapping(source:rect,controls:nodes,mode:.warp)
    let mapped = warp.inverse()?(CGPoint(x:63,y:30))
    try check(mapped != nil && abs((mapped?.x ?? 0)-61) < 0.1, "Warp inverse reaches the moved central lattice node")

    let blue = Pigment(0x3066AC)
    for x in [12.5,134.5] {
        let dot = BrushStroke(painting:painting,layer:layer,
            settings:BrushSettings(tip:.ink,pigment:blue,diameter:8,opacity:1,smoothing:0,erasing:false),
            start:PenSample(point:CGPoint(x:x,y:74.5),pressure:1))
        dot.finish()
    }
    let start = CGPoint(x:12,y:74)
    let contiguous = painting.selectionFromColor(at:start,tolerance:0.02,contiguous:true,merged:false)
    let global = painting.selectionFromColor(at:start,tolerance:0.02,contiguous:false,merged:true)
    try check(contiguous?.coverage(12,74) == 255 && contiguous?.coverage(134,74) == 0, "Wand selects connected color only")
    try check(global?.coverage(12,74) == 255 && global?.coverage(134,74) == 255, "Color range spans disconnected islands")
    var quick = QuickSelectionStroke(mask:SelectionMask(width:160,height:100,defaultCoverage:255),radius:6,opacity:1,target:0)
    quick.move(to:CGPoint(x:8.5,y:8.5))
    try check(quick.mask.coverage(8,8) == 0 && quick.mask.coverage(40,9) == 255, "Quick Mask locally edits sparse coverage")
    painting.setSelection(global,action:"Color Range")
    painting.saveSelectionChannel("Blues")
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("Selection-" + UUID().uuidString + ".aanka")
    defer { try? FileManager.default.removeItem(at:scratch) }
    try DrawingFiles.save(painting,to:scratch)
    let reopened = try DrawingFiles.load(scratch)
    try check(reopened.selectionChannels.first?.name == "Blues" && reopened.selectionChannels.first?.mask == global,
              "Named selection channels survive saving and reopening")
    painting.deleteSelectedPixels()
    try check(painting.sample(at:CGPoint(x:12,y:74)) == Pigment(0xFFFFFF), "Clear removes only selected pixels")
    painting.undo()
    try check(painting.sample(at:CGPoint(x:12,y:74)) == blue, "Clear selected pixels is undoable")
}

func runBrushEngineChecks() throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        guard value() else { throw TestFailure(description: message) }
    }

    let curve = TransferCurve(values:[0,0.12,0.44,0.75,1])
    try check(curve.value(0)==0 && curve.value(1)==1 && abs(curve.value(0.5)-0.44)<0.00001,
              "Editable curve matches the knots")
    try check((0...40).allSatisfy { (0...1).contains(curve.value(Double($0)/40)) }, "Curves remain bounded")

    let start = PenSample(point:.zero,pressure:0.25,time:1)
    let target = PenSample(point:CGPoint(x:80,y:24),pressure:0.75,tilt:CGVector(dx:0.3,dy:0.4),time:1.016)
    var results = Set<Double>()
    for kind in StabilizerKind.allCases where kind != .none {
        var filter = StrokeFilter(start:start)
        let smoothed = filter.update(target,final:false,kind:kind,strength:0.7,pressureStrength:0.55,diameter:25)
        try check(smoothed.point.x > 0 && smoothed.point.x < 80 && smoothed.pressure > 0.25 && smoothed.pressure < 0.75,
                  "\(kind.rawValue) filters position and pressure")
        results.insert(smoothed.point.x)
        try check(filter.speed>0, "Input timestamps provide a velocity signal")
        let end = filter.update(target,final:true,kind:kind,strength:0.7,pressureStrength:0.55,diameter:25)
        try check(end.point==target.point && end.pressure==target.pressure, "Release settles at the final point")
    }
    try check(results.count==4, "Four position filters produce distinct responses")
    var noFilter = StrokeFilter(start:start)
    let pressureOnly = noFilter.update(target,final:false,kind:.none,strength:0.99,pressureStrength:0.6,diameter:30)
    try check(pressureOnly.point==target.point && pressureOnly.pressure<target.pressure, "Pressure filtering runs independently")

    let input = DabDynamics(sequence:16,pressure:0.6,tilt:CGVector(dx:0,dy:0.5),velocity:1200,direction:CGVector(dx:1,dy:0))
    var authored = BrushProfile()
    authored.setControl(.roundness,DynamicControl(input:.tilt,minimum:0.2,maximum:0.8))
    authored.setControl(.flow,DynamicControl(input:.velocity,minimum:0.4,maximum:1))
    authored.setControl(.opacity,DynamicControl(input:.pressure,minimum:0.2,maximum:1))
    try check(abs(input.response(.roundness,authored)-0.5)<0.0001 &&
              abs(input.response(.flow,authored)-0.7)<0.0001 &&
              abs(input.response(.opacity,authored)-0.68)<0.0001,"Tilt, velocity and pressure drive independent parameters")

    let red = Pigment(0xEE2222), blue = Pigment(0x1450E7)
    let position = CGPoint(x:34.5,y:45.5), end = CGPoint(x:115.5,y:61.5)
    func rgba(_ layer: PaintLayer,_ point: CGPoint) -> SIMD4<UInt16> {
        let a = tileAddress(Int(point.x),Int(point.y))
        let tile = layer.tiles[a.key]
        return SIMD4(tile?.channel(a.index) ?? 0,tile?.channel(a.index+1) ?? 0,
                     tile?.channel(a.index+2) ?? 0,tile?.channel(a.index+3) ?? 0)
    }
    func fingerprint(_ layer: PaintLayer) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for key in layer.tiles.keys.sorted(by: { ($0.y,$0.x)<($1.y,$1.x) }) {
            let tile = layer.tiles[key]!
            for index in 0..<tileByteCount {
                hash = (hash ^ UInt64(tile.channel(index))) &* 0x100000001b3
            }
        }
        return hash
    }

    func paint(_ painting: Painting,_ layer: PaintLayer,_ profile: BrushProfile, from: CGPoint = position,
               to: CGPoint = end, color: Pigment = red, size: Double = 25) {
        let setting = BrushSettings(tip:.ink,pigment:color,diameter:size,opacity:1,smoothing:0,erasing:false,profile:profile)
        let stroke = BrushStroke(painting:painting,layer:layer,settings:setting,
                                 start:PenSample(point:from,pressure:1,time:1))
        if stroke.isAirbrush {
            for i in 1...12 { stroke.tickAirbrush(at:1+Double(i)/30) }
        } else {
            for i in 1...8 {
                let t = Double(i)/8
                stroke.advance(to:PenSample(point:CGPoint(x:from.x+(to.x-from.x)*t,y:from.y+(to.y-from.y)*t),
                                            pressure:1,time:1+t/2),final:i==8)
            }
        }
        stroke.finish()
    }

    var fingerprints = Set<UInt64>()
    let studio = Painting()
    let paintEngines = StrokeEngine.allCases.filter { ![.smudge,.eraser].contains($0) }
    for engine in paintEngines {
        let layer = PaintLayer(engine.rawValue)
        studio.reset(width:160,height:105,layers:[layer],url:nil,clean:true,depth:16)
        paint(studio,layer,BrushProfile.standard(engine))
        try check(layer.tiles.values.contains(where:\.hasAlpha), "\(engine.rawValue) produces pixels")
        fingerprints.insert(fingerprint(layer))
        studio.undo()
        try check(layer.tiles.isEmpty, "\(engine.rawValue) undo clears the complete stroke")
    }
    try check(fingerprints.count==paintEngines.count, "Each non-smudge paint engine leaves a distinct footprint")

    let air = PaintLayer("Timed Airbrush")
    studio.reset(width:160,height:105,layers:[air],url:nil,clean:true,depth:16)
    let timed = BrushStroke(painting:studio,layer:air,
        settings:BrushSettings(tip:.ink,pigment:red,diameter:34,opacity:1,smoothing:0,erasing:false,
                               profile:BrushProfile.standard(.airbrush)),start:PenSample(point:position,pressure:1,time:1))
    let initial = rgba(air,position).w
    timed.tickAirbrush(at:1.09); timed.tickAirbrush(at:1.18); timed.finish()
    try check(rgba(air,position).w > initial,"Stationary airbrush deposits timed dabs")
    let eraser = BrushProfile.standard(.eraser)
    let beforeErase = rgba(air,position).w
    paint(studio,air,eraser,from:position,to:position,size:32)
    try check(rgba(air,position).w < beforeErase,"Eraser engine removes coverage")

    let experimental = PaintLayer("Paint Dynamics")
    studio.reset(width:160,height:105,layers:[experimental],url:nil,clean:true,depth:16)
    var profile = BrushProfile()
    profile.density = 0
    paint(studio,experimental,profile)
    try check(experimental.tiles.isEmpty,"Zero density leaves transparent pixels unchanged")
    profile.density = 1
    profile.dabCap = 0.22
    paint(studio,experimental,profile,from:position,to:position)
    try check(abs(Int(rgba(experimental,position).w)-14418)<=1,"Brush density sets a maximum dab opacity")
    profile.dabCap = 1
    profile.amount = 0
    let existing = rgba(experimental,position)
    // Amount shares the existing alpha as its weight, so use an opaque version for the assertion.
    let a = tileAddress(Int(position.x),Int(position.y))
    var opaque = experimental.tiles[a.key]!
    opaque.put(SIMD4(65535,0,0,65535),at:a.index)
    experimental.tiles[a.key] = opaque
    studio.redraw()
    paint(studio,experimental,profile,from:position,to:position,color:blue)
    try check(rgba(experimental,position)==SIMD4(65535,0,0,65535) && existing.w>0,
              "Zero paint amount preserves opaque color")

    let grain = PaintLayer("Canvas Grain"), solid = PaintLayer("Solid")
    studio.reset(width:160,height:105,layers:[grain],url:nil,clean:true)
    var textured = BrushProfile()
    textured.grain = .canvas; textured.grainStrength = 1
    textured.dual = .square; textured.dualSize = 0.38
    paint(studio,grain,textured)
    studio.reset(width:160,height:105,layers:[solid],url:nil,clean:true)
    paint(studio,solid,BrushProfile())
    try check(fingerprint(grain) != fingerprint(solid),"Texture and secondary tips modulate coverage")

    let palette = PaintLayer("Smudge Swatch")
    studio.reset(width:160,height:105,layers:[palette],url:nil,clean:true,depth:16)
    paint(studio,palette,BrushProfile(),from:CGPoint(x:32,y:52),to:CGPoint(x:72,y:52),size:34)
    paint(studio,palette,BrushProfile(),from:CGPoint(x:89,y:52),to:CGPoint(x:130,y:52),color:blue,size:34)
    let snapshot = palette.tiles
    let baseline = fingerprint(palette)
    var smudge = BrushProfile.standard(.smudge)
    smudge.colorRate = 0
    paint(studio,palette,smudge,from:CGPoint(x:62,y:52),to:CGPoint(x:106,y:52),size:35)
    let smeared = fingerprint(palette)
    try check(smeared != baseline && rgba(palette,CGPoint(x:87,y:52)).x > 4000,"Smearing carries existing red into the neighboring swatch")
    studio.undo()
    try check(fingerprint(palette)==baseline,"Smudge undo restores 16-bit samples exactly")
    palette.tiles = snapshot
    studio.redraw()
    smudge.smudgeMode = .dull
    smudge.colorRate = 0.24
    paint(studio,palette,smudge,from:CGPoint(x:62,y:52),to:CGPoint(x:106,y:52),color:blue,size:35)
    try check(fingerprint(palette) != baseline && fingerprint(palette) != smeared,"Dulling and foreground mixing differ from smearing")

    let taperLayer = PaintLayer("Taper")
    studio.reset(width:160,height:105,layers:[taperLayer],url:nil,clean:true,depth:16)
    var tapered = BrushProfile()
    tapered.startTaper = 0.35; tapered.endTaper = 0.35
    let horizontalStart = CGPoint(x:20.5,y:50.5), horizontalEnd = CGPoint(x:139.5,y:50.5)
    paint(studio,taperLayer,tapered,from:horizontalStart,to:horizontalEnd,size:24)
    try check(rgba(taperLayer,CGPoint(x:80.5,y:57.5)).w>0 &&
              rgba(taperLayer,CGPoint(x:139.5,y:57.5)).w==0,
              "End taper replays the stroke with a narrower last segment")
    studio.undo()
    try check(taperLayer.tiles.isEmpty,"Taper replay remains a single undo step")

    let small = BrushSampleRequest(id:"check",tip:.ink,design:BrushProfile(),stamp:nil,size:14,
        opacity:1,smoothing:0.18,pigment:Pigment(0xFFFFFF),detailed:false)
    let large = BrushSampleRequest(id:"check",tip:.ink,design:tapered,stamp:nil,size:48,
        opacity:1,smoothing:0.18,pigment:Pigment(0xFFFFFF),detailed:false)
    let smallPixels = BrushSampleRenderer.render(small)?.dataProvider?.data as Data?
    let largePixels = BrushSampleRenderer.render(large)?.dataProvider?.data as Data?
    try check(smallPixels != nil && largePixels != nil && smallPixels != largePixels,
              "Preset stroke samples render the current size and taper, with independent cache entries")

    let encoded = try JSONEncoder().encode(authored)
    let restored = try JSONDecoder().decode(BrushProfile.self,from:encoded)
    try check(authored == restored,"Dynamics and curve settings serialize losslessly")
}

func runTabletInputChecks() throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        guard value() else { throw TestFailure(description: message) }
    }

    func point(_ x: Double, _ pressure: Double, _ time: Double, device: Int = 7,
               tilt: CGVector = .zero) -> TabletPoint {
        TabletPoint(device:device, point:CGPoint(x:x,y:24.5), pressure:pressure, tilt:tilt, time:time)
    }

    var tablet = TabletInput()
    tablet.proximity(device:7, enters:true, tool:.pen)
    tablet.proximity(device:8, enters:true, tool:.eraser)
    let hover = point(10.5,0,1)
    tablet.observe(hover)
    try check(tablet.associatedPoint(at:hover.sample.point,time:1,tolerance:2) == nil,
              "Hover does not attach pen pressure to a mouse click")
    let light = point(10.5,0.12,1.1)
    tablet.observe(light)
    try check(tablet.associatedPoint(at:light.sample.point,time:1.104,tolerance:2) == light &&
              tablet.associatedPoint(at:CGPoint(x:20,y:24.5),time:1.104,tolerance:2) == nil &&
              tablet.associatedPoint(at:light.sample.point,time:1.12,tolerance:2) == nil,
              "Companion mouse clicks correlate with a fresh pen point at the same location")
    try check(!tablet.begin(light) && tablet.sampleCount == 1, "Pen contact begins with light pressure")
    try check(tablet.advance(point(10.5,0.12,1.101)) == nil &&
              tablet.advance(point(20.5,1,1.11,device:8)) == nil &&
              tablet.advance(point(20.5,1,1.09)) == nil, "Duplicate, foreign and stale points are ignored")

    let painting = Painting()
    let layer = PaintLayer("Tablet Test")
    painting.reset(width:128,height:64,layers:[layer],url:nil,clean:true)
    let ink = Pigment(0x332211)
    var profile = BrushProfile()
    profile.setControl(.size, DynamicControl(input:.pressure, minimum:0.15, maximum:1))
    profile.pressureSmoothing = 0
    let settings = BrushSettings(tip:.ink,pigment:ink,diameter:24,opacity:1,smoothing:0,
                                 erasing:false,profile:profile)
    let stroke = BrushStroke(painting:painting, layer:layer, settings:settings, start:light.sample)
    for next in [point(39.5,0.12,1.13), point(68.5,0.90,1.18,tilt:CGVector(dx:0.6,dy:0.3)),
                 point(100.5,0.90,1.23)] {
        if let sample = tablet.advance(next) { stroke.advance(to:sample) }
    }
    try check(tablet.advance(point(123.5,0,1.24)) == nil && tablet.lastContact?.point.x == 100.5,
              "Pen lift keeps the last contact position")
    if let last = tablet.lastContact { stroke.advance(to:last, final:true) }
    stroke.finish()
    try check(painting.sample(at:CGPoint(x:24.5,y:30.5)) == Pigment(0xFFFFFF) &&
              painting.sample(at:CGPoint(x:85.5,y:30.5)) != Pigment(0xFFFFFF) &&
              painting.sample(at:CGPoint(x:122.5,y:24.5)) == Pigment(0xFFFFFF),
              "Physical input route drives the engine's pressure width and stops before hover")
    try check(tablet.sampleCount == 4 && tablet.low == 0.12 && tablet.high == 0.90 &&
              tablet.tiltPeak > 0.6, "Monitor reports accepted contact samples, pressure range and tilt")
    painting.undo()
    try check(layer.tiles.isEmpty, "A tablet gesture is one undoable stroke")
    tablet.end()
    try check(tablet.begin(point(40.5,0.5,2,device:8)), "Eraser proximity chooses the physical eraser")
    tablet.proximity(device:8, enters:false, tool:.eraser)
    tablet.end()
    try check(tablet.advance(point(49.5,0.5,2.1,device:8)) == nil, "Contact ends when the eraser leaves range")
    tablet.resetReadings()
    let invalid = point(36.5,.nan,3,tilt:CGVector(dx:2,dy:-2))
    try check(invalid.sample.pressure == 0 && invalid.sample.tilt == CGVector(dx:1,dy:-1) &&
              tablet.sampleCount == 0, "Tablet readings can reset and invalid channels are sanitized")

    let tap = BrushStroke(painting:painting, layer:layer, settings:settings, start:invalid.sample)
    tap.advance(to:invalid.sample, final:true)
    tap.finish()
    try check(layer.tiles.isEmpty, "Zero-pressure input never lays down paint")
}

func runPerspectiveChecks() throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let origin = CGPoint(x:15.5,y:15.5)
    let ruler = PerspectiveRuler(points:[CGPoint(x:115.5,y:115.5)])
    try check(ruler.valid && ruler.families == [.vanishing(0),.horizontal,.vertical],
              "One-point perspective includes two parallel directions")
    try check(PerspectiveRuler.centered(count:2,width:200,height:200).families == [.vanishing(0),.vanishing(1),.vertical] &&
              PerspectiveRuler.centered(count:3,width:200,height:200).families == [.vanishing(0),.vanishing(1),.vanishing(2)],
              "Two- and three-point rulers expose their available axes")
    var snap = PerspectiveStroke(ruler:ruler,origin:origin,threshold:5,strength:1)
    let early = PenSample(point:CGPoint(x:17.5,y:16.5),pressure:0.4,time:1.02)
    try check(snap.project(early,final:false).point == origin && snap.family == nil,
              "Small contact motion does not choose an axis")
    let raw = PenSample(point:CGPoint(x:55.5,y:45.5),pressure:0.72,tilt:CGVector(dx:0.5,dy:0.14),time:1.2)
    let projected = snap.project(raw,final:false)
    try check(snap.family == .vanishing(0) && abs(projected.point.x-50.5)<0.001 &&
              abs(projected.point.y-50.5)<0.001 && projected.pressure == raw.pressure &&
              projected.tilt == raw.tilt && projected.time == raw.time, "Snap changes position alone")
    let last = snap.project(PenSample(point:CGPoint(x:97.5,y:62.5),pressure:1,time:1.3),final:true)
    try check(abs(last.point.x-last.point.y)<0.001 && snap.family == .vanishing(0),
              "A gesture keeps its direction when it crosses to another ruler family")
    var partial = PerspectiveStroke(ruler:ruler,origin:origin,threshold:5,strength:0.5)
    let blended = partial.project(raw,final:true)
    try check(abs(blended.point.x-53)<0.001 && abs(blended.point.y-48)<0.001,
              "Partial strength blends the raw and projected positions")
    var vertical = PerspectiveStroke(ruler:ruler,origin:origin,threshold:5,strength:1)
    let upward = vertical.project(PenSample(point:CGPoint(x:17.5,y:2.5),pressure:1),final:true)
    try check(upward.point.x == origin.x && vertical.family == .vertical, "Parallel axes work in both directions")
    var coincident = PerspectiveStroke(ruler:ruler,origin:ruler.points[0],threshold:5,strength:1)
    let fromPoint = coincident.project(PenSample(point:CGPoint(x:125.5,y:115.5),pressure:1),final:true)
    try check(fromPoint.point.x == 125.5 && coincident.family == .horizontal,
              "A stroke starting on a vanishing point can choose another axis")

    let painting = Painting()
    let layer = PaintLayer("Perspective Check")
    painting.reset(width:128,height:128,layers:[layer],url:nil,clean:true)
    painting.setPerspective(ruler,action:"Set Perspective Ruler")
    painting.undo()
    try check(painting.perspective == nil && !painting.modified, "Undo restores the prior ruler and revision")
    painting.redo()
    try check(painting.perspective == ruler, "Redo restores the perspective ruler")
    let start = PenSample(point:origin,pressure:1,time:1)
    let ink = Pigment(0x204060)
    let stroke = BrushStroke(painting:painting,layer:layer,
        settings:BrushSettings(tip:.ink,pigment:ink,diameter:5,opacity:1,smoothing:0,erasing:false),start:start)
    stroke.advance(to:projected)
    stroke.advance(to:last,final:true)
    stroke.finish()
    try check(painting.sample(at:CGPoint(x:65.5,y:65.5)) != Pigment(0xFFFFFF) &&
              painting.sample(at:CGPoint(x:65.5,y:58.5)) == Pigment(0xFFFFFF),
              "Projected samples are used by real raster painting")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aanka")
    defer { try? FileManager.default.removeItem(at:url) }
    try DrawingFiles.save(painting,to:url)
    let reopened = try DrawingFiles.load(url)
    try check(reopened.perspective == ruler, "Editable perspective points survive native save and reopen")
}

func runSymmetryChecks() throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let center = CGPoint(x:80,y:80)
    let mirror = SymmetryRuler(center:center)
    let rotational = SymmetryRuler(center:center,axes:4,lineSymmetry:false)
    let cardinal = CGPoint(x:100.5,y:80.5)
    try check(mirror.valid && mirror.transforms().count == 2 &&
              SymmetryRuler(center:center,axes:12).transforms().count == 24 &&
              !SymmetryRuler(center:center,axes:999).valid, "Mirror copies and rotational counts are bounded")
    let forward = cardinal.applying(rotational.transforms()[1])
    try check(abs(forward.x-79.5)<0.001 && abs(forward.y-100.5)<0.001, "Rotational symmetry copies turn about their center")
    let diagonal = SymmetryRuler(center:center,angle:.pi/4)
    let swapped = cardinal.applying(diagonal.transforms()[1])
    try check(abs(swapped.x-80.5)<0.001 && abs(swapped.y-100.5)<0.001, "An angled axis reflects coordinates")

    let painting = Painting()
    let layer = PaintLayer("Symmetry")
    layer.offset = CGPoint(x:13,y:-6)
    painting.reset(width:160,height:160,layers:[layer],url:nil,clean:true,depth:16)
    let ink = Pigment(0x204060), white = Pigment(0xFFFFFF)
    let start = PenSample(point:CGPoint(x:36.5,y:39.5),pressure:1)
    let right = CGPoint(x:123.5,y:39.5)
    let brush = BrushSettings(tip:.ink,pigment:ink,diameter:8,opacity:1,smoothing:0,erasing:false)
    let stroke = BrushStroke(painting:painting,layer:layer,settings:brush,start:start,symmetry:mirror)
    stroke.advance(to:PenSample(point:CGPoint(x:36.5,y:53.5),pressure:1),final:true)
    stroke.finish()
    try check(painting.sample(at:start.point)==ink && painting.sample(at:right)==ink,
              "Both copies share one document-space center on offset 16-bit layers")
    painting.undo()
    try check(layer.tiles.isEmpty && !painting.canUndo, "One undo removes every arm")
    painting.redo()
    try check(painting.sample(at:start.point)==ink && painting.sample(at:right)==ink,
              "Redo restores every arm")
    let eraser = BrushSettings(tip:.ink,pigment:ink,diameter:10,opacity:1,smoothing:0,erasing:true)
    BrushStroke(painting:painting,layer:layer,settings:eraser,start:start,symmetry:mirror).finish()
    try check(painting.sample(at:start.point)==white && painting.sample(at:right)==ink,
              "The eraser only affects the original point")

    let stamp = ImportedBrush(name:"Asymmetric",pack:"Self-test",diameter:24,spacing:0.15,angle:0,
                              width:3,height:1,samples:[65535,0,0])
    let stamped = BrushSettings(tip:.ink,pigment:ink,diameter:24,opacity:1,smoothing:0,erasing:false,stamp:stamp)
    let mark = PenSample(point:CGPoint(x:45.5,y:88.5),pressure:1)
    BrushStroke(painting:painting,layer:layer,settings:stamped,start:mark,symmetry:mirror).finish()
    try check(painting.sample(at:CGPoint(x:37.5,y:88.5))==ink &&
              painting.sample(at:CGPoint(x:122.5,y:88.5))==ink &&
              painting.sample(at:CGPoint(x:106.5,y:88.5))==white,
              "A sampled brush tip is reflected as a shape")

    let reference = PaintLayer("Reference")
    painting.reset(width:160,height:160,layers:[reference],url:nil,clean:true,depth:16)
    var buildup = BrushProfile()
    buildup.buildUp = true
    let soft = BrushSettings(tip:.ink,pigment:ink,diameter:12,opacity:0.4,smoothing:0,erasing:false,profile:buildup)
    let onAxis = PenSample(point:CGPoint(x:80.0,y:65.5),pressure:1)
    BrushStroke(painting:painting,layer:reference,settings:soft,start:onAxis).finish()
    let single = painting.sample(at:onAxis.point)
    painting.undo()
    BrushStroke(painting:painting,layer:reference,settings:soft,start:onAxis,symmetry:mirror).finish()
    try check(painting.sample(at:onAxis.point)==single && single != white, "A coincident copy does not double buildup")

    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aanka")
    defer { try? FileManager.default.removeItem(at:url) }
    painting.setSymmetry(rotational,action:"Set Symmetry")
    try DrawingFiles.save(painting,to:url)
    let contents = try DrawingFiles.load(url)
    try check(contents.symmetry == rotational, "Native drawings retain the symmetry mode and geometry")
    painting.undo()
    try check(painting.symmetry == nil, "Ruler edits undo independently of painting")
}

func runFisheyeChecks() throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let lens = FisheyeProjection(center:CGPoint(x:90,y:90),radius:85)
    let ruler = PerspectiveRuler(points:[],fisheye:lens)
    let origin = CGPoint(x:90,y:45)
    let rawPoint = CGPoint(x:146,y:54)
    let ray = lens.ray(at:rawPoint)
    let mapped = lens.point(on:ray)
    try check(ruler.valid && hypot(mapped.x-rawPoint.x,mapped.y-rawPoint.y)<1e-9,
              "Fisheye projection round-trips an interior point")
    let circle = CGPoint(x:175,y:90)
    try check(abs(lens.ray(at:circle).z)<1e-8 && !lens.contains(CGPoint(x:176,y:90)),
              "The edge of a 180-degree lens maps to the horizon")
    for degrees in [90.0,180.0,210.0] {
        var adjusted = lens
        adjusted.fieldOfView = degrees
        let guides = adjusted.grid().flatMap { $0.line.path(in:adjusted,segments:24) }
        try check(!guides.isEmpty && guides.allSatisfy({ hypot($0.x-lens.center.x,$0.y-lens.center.y)<85.00001 }),
                  "All displayed guides stay within the selected lens")
    }

    var assist = PerspectiveStroke(ruler:ruler,origin:origin,threshold:4,strength:1)
    _ = assist.project(PenSample(point:CGPoint(x:97,y:45),pressure:0.5),final:false)
    let raw = PenSample(point:rawPoint,pressure:0.75,tilt:CGVector(dx:0.2,dy:0.5),time:2)
    let constrained = assist.project(raw,final:true)
    let constrainedRay = lens.ray(at:constrained.point), initialRay = lens.ray(at:origin)
    try check(assist.family == .curved(0) && abs(constrained.point.y-origin.y)>3 &&
              abs(constrainedRay.y*initialRay.z-constrainedRay.z*initialRay.y)<1e-8 &&
              constrained.pressure == raw.pressure && constrained.tilt == raw.tilt && constrained.time == raw.time,
              "Horizontal world directions curve on screen and preserve pen dynamics")
    var partial = PerspectiveStroke(ruler:ruler,origin:origin,threshold:4,strength:0.5)
    _ = partial.project(PenSample(point:CGPoint(x:97,y:45),pressure:0.5),final:false)
    let half = partial.project(raw,final:true)
    try check(abs(2*half.point.y-constrained.point.y-raw.point.y)<1e-8, "Snap strength blends screen positions")
    var outside = PerspectiveStroke(ruler:ruler,origin:.zero,threshold:4,strength:1)
    try check(outside.project(raw,final:true)==raw && outside.family == nil, "Painting starts freely outside the lens")

    let painting = Painting()
    let layer = PaintLayer("Fisheye Check")
    painting.reset(width:180,height:180,layers:[layer],url:nil,clean:true)
    painting.setPerspective(ruler,action:"Fisheye Ruler")
    let ink = Pigment(0x203080)
    let first = PenSample(point:origin,pressure:1)
    let stroke = BrushStroke(painting:painting,layer:layer,
        settings:BrushSettings(tip:.ink,pigment:ink,diameter:5,opacity:1,smoothing:0,erasing:false),start:first)
    var projector = PerspectiveStroke(ruler:ruler,origin:origin,threshold:4,strength:1)
    var checkpoint = origin
    for i in 1...10 {
        let input = PenSample(point:CGPoint(x:90+5*Double(i),y:45),pressure:1)
        let output = projector.project(input,final:i==10)
        stroke.advance(to:output,final:i==10)
        if i==9 { checkpoint = output.point }
    }
    stroke.finish()
    try check(hypot(checkpoint.x-origin.x,checkpoint.y-origin.y)>30 &&
              abs(checkpoint.y-origin.y)>3 && painting.sample(at:checkpoint) != Pigment(0xFFFFFF),
              "The curved assistant drives the raster brush")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aanka")
    defer { try? FileManager.default.removeItem(at:url) }
    try DrawingFiles.save(painting,to:url)
    let reopened = try DrawingFiles.load(url)
    try check(reopened.perspective == ruler, "Fisheye lens stays editable after reopen")
}

func runGeometricRulerChecks() throws {
    func check(_ value: @autoclosure () -> Bool,_ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let levels = GeometricRuler.Kind.allCases.map { GeometricRuler(kind:$0,width:200,height:160) }
    try check(levels.allSatisfy { $0.valid && !$0.guides(width:200,height:160).isEmpty },
              "Every geometric ruler has finite default handles and visible guides")
    let center = CGPoint(x:80,y:70)
    let origin = CGPoint(x:104,y:70)
    func sample(_ x: Double,_ y: Double) -> PenSample {
        PenSample(point:CGPoint(x:x,y:y),pressure:0.75,tilt:CGVector(dx:0.2,dy:0.3),time:1)
    }
    func close(_ point: CGPoint,_ x: Double,_ y: Double) -> Bool {
        hypot(point.x-x,point.y-y)<0.01
    }
    let linear = GeometricRuler(kind:.linear,points:[center,origin])
    let parallel = GeometricRuler(kind:.parallel,points:[center,origin])
    func projected(_ ruler: GeometricRuler,_ point: PenSample) -> PenSample? {
        ruler.constraint(from:CGPoint(x:56,y:34))?.project(point,strength:1)
    }
    let source = sample(114,60)
    let onLine = projected(linear,source)
    try check(onLine?.point == CGPoint(x:114,y:70) && onLine?.pressure == source.pressure &&
              onLine?.tilt == source.tilt && onLine?.time == source.time,
              "The fixed line projects positions and carries all brush input channels")
    try check(projected(parallel,source)?.point == CGPoint(x:114,y:34),
              "A parallel constraint goes through the contact point")

    let curve = GeometricRuler(kind:.bezier,points:[CGPoint(x:40,y:100),CGPoint(x:60,y:60),
                                                    CGPoint(x:100,y:60),CGPoint(x:120,y:100)])
    try check(projected(curve,sample(80,64)).map { close($0.point,80,70) } == true,
              "Bézier snapping follows the cubic path")
    var ellipse = GeometricRuler(kind:.ellipse,points:[center,origin,CGPoint(x:80,y:81)])
    try check(projected(ellipse,sample(80,89)).map { close($0.point,80,81) } == true,
              "Ellipse snaps to the shorter radius")
    ellipse.moveHandle(1,to:CGPoint(x:80,y:94))
    try check(projected(ellipse,sample(60,70)).map { close($0.point,69,70) } == true,
              "The ellipse angle handle rotates both perpendicular axes")

    let concentric = GeometricRuler(kind:.concentric,points:[center])
    var ring = GeometricStroke(ruler:concentric,start:origin,threshold:4,strength:1)
    try check(close(ring.project(sample(80,100)).point,80,94) &&
              close(ring.project(sample(80,70)).point,80,94),
              "A concentric stroke keeps its starting radius when crossing the center")
    let focus = GeometricRuler(kind:.focus,points:[center])
    var focusStroke = GeometricStroke(ruler:focus,start:center,threshold:4,strength:1)
    _ = focusStroke.project(sample(96,70))
    try check(close(focusStroke.project(sample(104,83)).point,104,70), "A stroke from the focus point picks a direction once")

    let painting = Painting()
    let layer = PaintLayer("Geometric Ruler")
    painting.reset(width:160,height:140,layers:[layer],url:nil,clean:true)
    painting.setGeometricRuler(curve,action:"Bézier Ruler")
    var assistant = GeometricStroke(ruler:curve,start:CGPoint(x:45,y:84),threshold:4,strength:1)
    let start = assistant.project(PenSample(point:CGPoint(x:45,y:84),pressure:1))
    let stroke = BrushStroke(painting:painting,layer:layer,
        settings:BrushSettings(tip:.ink,pigment:Pigment(0x303050),diameter:6,opacity:1,smoothing:0,erasing:false),start:start)
    for x in 46...114 {
        let point = PenSample(point:CGPoint(x:Double(x),y:64),pressure:1)
        stroke.advance(to:assistant.project(point),final:x==114)
    }
    stroke.finish()
    try check(painting.sample(at:CGPoint(x:80.5,y:70.5)) != Pigment(0xFFFFFF) &&
              painting.sample(at:CGPoint(x:80.5,y:62.5)) == Pigment(0xFFFFFF),
              "The raster stroke follows the curved ruler rather than the raw pointer position")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aanka")
    defer { try? FileManager.default.removeItem(at:url) }
    try DrawingFiles.save(painting,to:url)
    let reopened = try DrawingFiles.load(url)
    try check(reopened.geometricRuler == curve, "The editable ruler persists in the native file")
    painting.undo()
    try check(layer.tiles.isEmpty && painting.geometricRuler == curve, "Undo removes paint before ruler geometry")
}

func runLetteringChecks() throws {
    func check(_ value: @autoclosure () -> Bool,_ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let attributes: [NSAttributedString.Key:Any] = [.font:NSFont.boldSystemFont(ofSize:32),
        .foregroundColor:Pigment(0xB32822).color]
    let source = NSMutableAttributedString(string:"Ink + Lettering",attributes:attributes)
    source.addAttributes([.font:NSFont.systemFont(ofSize:24),.foregroundColor:Pigment(0x205090).color,
                          .kern:NSNumber(value:2)],range:NSRange(location:6,length:9))
    let text = Lettering(source,origin:CGPoint(x:18,y:12),wrapWidth:128,defaultColor:Pigment(0))
    try check(text.valid && text.runs.count == 2 && text.runs.last?.tracking == 2 &&
              text.runs.first?.color == 0xB32822 && text.runs.last?.color == 0x205090,
              "Lettering stores mixed fonts, color, and tracking")
    let unwrapped = Lettering(source,origin:text.origin,wrapWidth:nil,defaultColor:Pigment(0))
    guard let bounded = LetteringLayout(text), let open = LetteringLayout(unwrapped) else {
        throw TestFailure(description:"Lettering produces a Core Text frame")
    }
    try check(bounded.bounds.width == 128 && open.bounds.width > bounded.bounds.width &&
              bounded.bounds.height > open.bounds.height, "Word wrapping increases height while keeping the frame width")

    let painting = Painting()
    let layer = PaintLayer("Lettering",kind:.text)
    layer.lettering = text
    layer.offset = CGPoint(x:11,y:6)
    painting.reset(width:250,height:190,layers:[layer],url:nil,clean:true,depth:16)
    let area = CGRect(x:0,y:0,width:250,height:190)
    let keys = SelectionMask.keys(in:area)
    let originals = keys.map { painting.renderedTile($0) }
    var red = 0, blue = 0
    for tile in originals.compactMap({$0}) {
        for index in stride(from:0,to:tileByteCount,by:4) where tile.channel(index+3)>0 {
            if tile.channel(index)>tile.channel(index+2) { red += 1 }
            if tile.channel(index+2)>tile.channel(index) { blue += 1 }
        }
    }
    try check(red>100 && blue>100, "The 16-bit compositor renders both text colors")
    try painting.rasterizeText(layer)
    try check(layer.kind == .raster && layer.lettering == nil && !layer.tiles.isEmpty,
              "Rasterizing leaves a paintable layer")
    let raster = keys.map { painting.renderedTile($0) }
    try check(zip(originals,raster).allSatisfy { first,second in
        (0..<tileByteCount).allSatisfy { (first?.channel($0) ?? 0) == (second?.channel($0) ?? 0) }
    }, "Rasterizing preserves visible pixels across tile boundaries")
    painting.undo()
    try check(layer.kind == .text && layer.lettering == text, "Undo restores editable lettering")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aanka")
    defer { try? FileManager.default.removeItem(at:url) }
    try DrawingFiles.save(painting,to:url)
    let reopened = try DrawingFiles.load(url)
    try check(reopened.layers.first?.lettering == text && reopened.layers.first?.offset == layer.offset,
              "Native round-trip preserves editable runs and placement")
}

func runColorToolChecks() throws {
    func check(_ value: @autoclosure () -> Bool,_ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    for color in [0x102030,0xFFFFFF,0x000000,0x010203,0x72FF50,0xFF4100,0xFD10EC,0xFF0000] {
        let pigment = Pigment(UInt32(color))
        let hsv = StudioColor(pigment,retainedHue:0.63)
        try check(hsv.pigment == pigment &&
            StudioColor.hsl(hue:hsv.hue,saturation:hsv.hslSaturation,lightness:hsv.lightness).pigment == pigment,
            "RGB, HSV and HSL preserve color across round trips")
    }
    try check(StudioColor.parseHex(" #a1b2c3 ") == Pigment(0xA1B2C3) &&
              StudioColor.parseHex("0xabcd") == nil &&
              StudioColor(Pigment(0x808080),retainedHue:0.68).hue == 0.68 &&
              StudioColor.ringHue(x:0,y:1) == 0.25 &&
              StudioColor.ringHue(x:0,y:-1) == 0.75, "Hex input, gray hue retention and wheel winding")
    let old = (0..<16).map { Pigment(UInt32($0)) }
    let repeated = ColorBook.inserting(Pigment(9),into:old)
    let fresh = ColorBook.inserting(Pigment(255),into:old)
    try check(repeated.count==16 && repeated.first==Pigment(9) && repeated.filter({ $0==Pigment(9) }).count==1 &&
              fresh.count==16 && fresh.last==Pigment(14), "Color history is unique, recent-first and bounded")

    let painting = Painting()
    let base = PaintLayer("Base"), top = PaintLayer("Current")
    top.offset = CGPoint(x:3,y:1)
    painting.reset(width:128,height:72,layers:[base,top],url:nil,clean:true,depth:16)
    func pixel(_ layer: PaintLayer,_ x: Int,_ y: Int,_ color: SIMD4<UInt16>) {
        let address = tileAddress(x,y)
        var tile = layer.tiles[address.key] ?? Tile(depth:16)
        tile.put(color,at:address.index)
        layer.tiles[address.key] = tile
    }
    pixel(top,60,36,SIMD4(65535,0,0,65535))
    pixel(top,61,36,SIMD4(0,0,65535,65535))
    pixel(base,65,37,SIMD4(0,65535,0,65535))
    let point = CGPoint(x:63.5,y:37.5)
    try check(painting.sample(at:point,source:top) == Pigment(0xFF0000), "The eyedropper respects layer offsets")
    try check(painting.sample(at:point,radius:1,source:top) == Pigment(0x800080),
              "Current-layer area sampling averages painted pixels across tiles and ignores transparent pixels")
    try check(painting.sample(at:CGPoint(x:65.5,y:37.5),source:top) == nil &&
              painting.sample(at:CGPoint(x:65.5,y:37.5)) == Pigment(0x00FF00),
              "Current-layer sampling stays separate from the composite")

    var profile = BrushProfile.standard(.bristle)
    profile.quickSettings = BrushQuickSettings(diameter:84,opacity:0.42,smoothing:0.17)
    let payload = try JSONEncoder().encode(profile)
    let decoded = try JSONDecoder().decode(BrushProfile.self,from:payload)
    try check(decoded == profile && decoded.quickSettings?.valid == true,
              "Brush quick settings persist with the engine profile")
}

func runDesktopWorkflowChecks() throws {
    func check(_ value: @autoclosure () -> Bool,_ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let painting = Painting()
    let layer = PaintLayer("Inks")
    painting.reset(width:240,height:130,layers:[layer],url:nil,clean:true)
    func thinStroke(_ continuous: Bool, y: Double) {
        var profile = BrushProfile()
        profile.continuousSpacing = continuous
        profile.spacing = 0.65
        profile.roundness = 0.14
        profile.angle = 90
        profile.pressureSmoothing = 0
        let start = PenSample(point:CGPoint(x:20.5,y:y),pressure:0.8)
        let stroke = BrushStroke(painting:painting,layer:layer,
            settings:BrushSettings(tip:.ink,pigment:Pigment(0),diameter:70,opacity:1,smoothing:0,erasing:false,profile:profile),
            start:start)
        stroke.advance(to:PenSample(point:CGPoint(x:74.5,y:y),pressure:0.06))
        stroke.advance(to:PenSample(point:CGPoint(x:208.5,y:y),pressure:0.06),final:true)
        stroke.finish()
    }
    thinStroke(true,y:40.5)
    thinStroke(false,y:100.5)
    let white = Pigment(0xFFFFFF)
    try check((79...198).allSatisfy { painting.sample(at:CGPoint(x:Double($0)+0.5,y:40.5)) != white },
              "Adaptive spacing keeps a narrow pressure stroke continuous")
    try check((79...198).contains { painting.sample(at:CGPoint(x:Double($0)+0.5,y:100.5)) == white },
              "Authored spacing can still make separated dabs")

    let box = CGRect(x:20,y:30,width:40,height:60)
    let starting = TransformMapping.start(box,mode:.free)
    let exact = starting.scaling(width:175,height:50,fromCenter:true)
    try check(exact?.bounds == CGRect(x:5,y:45,width:70,height:30) &&
              exact?.scalePercent == CGSize(width:175,height:50) &&
              starting.scaling(width:200,height:100,fromCenter:false)?.bounds.origin == box.origin,
              "Numeric scale respects independent dimensions and the chosen anchor")

    let second = Painting()
    second.reset(width:96,height:144,layers:[PaintLayer("Second")],url:nil,clean:true,depth:16)
    let firstPage = BookPage(name:"Cover",painting:painting)
    let secondPage = BookPage(name:"Interior",painting:second)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".aankabook")
    defer { try? FileManager.default.removeItem(at:url) }
    try BookFiles.save([secondPage,firstPage],selected:secondPage.id,to:url)
    let opened = try BookFiles.load(url)
    try check(opened.pages.map(\.id) == [secondPage.id,firstPage.id] && opened.pages.map(\.name) == ["Interior","Cover"] &&
              opened.selected == secondPage.id && opened.pages[0].painting.depth == 16 &&
              opened.pages[0].painting.height == 144 &&
              opened.pages[1].painting.sample(at:CGPoint(x:100.5,y:40.5)) != white,
              "Books retain independent page art, size, order, names, depth and selected page")

    let swatches = [ColorPalette.Swatch(Pigment(0xB05530),name:"Rust"),
                    ColorPalette.Swatch(Pigment(0x1050A2),name:"Blue"),
                    ColorPalette.Swatch(Pigment(0xB05530),name:"Named duplicate")]
    let palette = ColorPalette(name:"Tests",swatches:swatches)
    for format in PaletteFormat.allCases {
        let decoded = try format.decode(format.encode(palette),filename:"Tests")
        try check(decoded.palette.name == palette.name && decoded.palette.swatches == swatches &&
                  decoded.omitted == 0, "Named swatches survive \(format.title) exchange")
    }
}

func runLiveMediaChecks() throws {
    func check(_ value: @autoclosure () -> Bool,_ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let drawing = Painting()
    let layer = PaintLayer("Wet Media")
    drawing.reset(width:180,height:128,layers:[layer],url:nil,clean:true,depth:16)
    func pixels(_ region: CGRect) -> [SIMD4<UInt16>] {
        var values: [SIMD4<UInt16>] = []
        for y in Int(region.minY)..<Int(region.maxY) {
            for x in Int(region.minX)..<Int(region.maxX) {
                let address = tileAddress(x,y)
                if let tile = layer.tiles[address.key] {
                    let i = address.index
                    values.append(SIMD4(tile.channel(i),tile.channel(i+1),tile.channel(i+2),tile.channel(i+3)))
                } else { values.append(.zero) }
            }
        }
        return values
    }
    func makeStroke(_ profile: BrushProfile,color: UInt32,from point: CGPoint,
                    pressure: Double = 1,tilt: CGVector = .zero) -> BrushStroke {
        BrushStroke(painting:drawing,layer:layer,
            settings:BrushSettings(tip:.ink,pigment:Pigment(color),diameter:34,opacity:1,smoothing:0,erasing:false,profile:profile),
            start:PenSample(point:point,pressure:pressure,tilt:tilt,time:1))
    }
    let point = CGPoint(x:70.5,y:52.5)
    let region = CGRect(x:46,y:28,width:49,height:49)
    var wash = BrushProfile.standard(.watercolor)
    wash.waterMedia = WaterMedia(water:0.92,pigment:0.8,granulation:0.68,edgeDarkening:0.7)
    let wet = makeStroke(wash,color:0x2040B0,from:point)
    let initial = pixels(region)
    wet.tickWetMedia(at:1.18)
    wet.tickWetMedia(at:1.4)
    wet.tickWetMedia(at:1.70)
    let bloomed = pixels(region)
    wet.tickWetMedia(at:2)
    try check(bloomed == pixels(region) &&
              bloomed.filter({ $0.w>0 }).count > initial.filter({ $0.w>0 }).count,
              "Wet contact widens the wash and then stops spreading")
    wet.finish()
    drawing.undo()
    try check(layer.tiles.isEmpty && !drawing.canUndo, "The watercolor bloom is one undoable stroke")

    var dry = wash
    dry.waterMedia?.water = 0
    makeStroke(dry,color:0x2040B0,from:point).finish()
    let dryPaint = pixels(region)
    drawing.undo()
    makeStroke(wash,color:0x2040B0,from:point).finish()
    try check(pixels(region).filter { $0.w>0 }.count > dryPaint.filter { $0.w>0 }.count,
              "Wet paper carries pigment farther than a dry brush")
    let textured = pixels(region)
    drawing.undo()
    wash.grain = .none
    makeStroke(wash,color:0x2040B0,from:point).finish()
    try check(pixels(region) != textured, "The paper texture changes the deposited wash")
    drawing.undo()

    wash.waterMedia?.pigment = 0
    makeStroke(wash,color:0xEE0000,from:point).finish()
    try check(layer.tiles.isEmpty, "Water alone leaves blank paper clear")
    let underpaint = makeStroke(BrushProfile(),color:0x1058CE,from:point)
    underpaint.finish()
    let washOnly = makeStroke(wash,color:0xEE0000,from:point)
    washOnly.advance(to:PenSample(point:CGPoint(x:99.5,y:52.5),pressure:1,time:1.2),final:true)
    washOnly.finish()
    let spread = pixels(CGRect(x:88,y:48,width:17,height:9))
    try check(spread.contains { $0.w>0 && $0.z>$0.x }, "Water-only painting carries existing blue pigment")
    drawing.undo()
    drawing.undo()

    var oil = BrushProfile.standard(.impasto)
    oil.impastoMedia = ImpastoMedia(thickness:0,pickup:0,ridges:0.75,lightAngle:-45)
    makeStroke(oil,color:0xBE5C29,from:point).finish()
    let flat = pixels(region)
    drawing.undo()
    oil.impastoMedia?.thickness = 0.95
    makeStroke(oil,color:0xBE5C29,from:point).finish()
    let raised = pixels(region)
    try check(zip(flat,raised).contains { $0.w == $1.w && $0.w > 0 && $0.x != $1.x },
              "Thickness lights the paint without changing the footprint")
    drawing.undo()
    makeStroke(oil,color:0xBE5C29,from:point,tilt:CGVector(dx:0,dy:0.8)).finish()
    try check(pixels(region) != raised, "Tilt changes the bristle direction")
    let encoded = try JSONEncoder().encode(oil)
    let restored = try JSONDecoder().decode(BrushProfile.self,from:encoded)
    try check(restored == oil, "Impasto controls persist with the brush preset")
}


func runCompactToolChecks() throws {
    func check(_ value: @autoclosure () -> Bool,_ message: String) throws {
        guard value() else { throw TestFailure(description:message) }
    }
    let families = BrushFamily.allCases.filter { $0 != .all }
    for engine in StrokeEngine.allCases {
        try check(families.filter { $0.contains(engine) }.count == 1,"Each engine has one specific family")
    }
    for tip in BrushTip.allCases {
        try check(families.filter { $0.contains(tip) }.count == 1,"Each built-in tip has one specific family")
    }
    for tool in PaintTool.allCases {
        try check(NSImage(systemSymbolName:tool.icon,accessibilityDescription:nil) != nil,
                  "The tool rail has an icon for \(tool.rawValue)")
    }

    let painting = Painting()
    let layer = PaintLayer("Guide")
    layer.offset = CGPoint(x:5,y:-4)
    painting.reset(width:80,height:60,layers:[layer],url:nil,clean:true,depth:16)
    let red = Pigment(0xB53B40), blue = Pigment(0x3061BB), ink = Pigment(0x25252C)
    let white = Pigment(0xFFFFFF)
    painting.paintFigure(.line,from:CGPoint(x:35.5,y:0),to:CGPoint(x:35.5,y:60),weight:3,filled:false,color:ink,opacity:1)
    let left = CGPoint(x:20,y:20), right = CGPoint(x:55,y:20)
    guard let connected = painting.selectionFromColor(at:left,tolerance:0,contiguous:true,merged:false),
          let similar = painting.selectionFromColor(at:left,tolerance:0,contiguous:false,merged:false) else {
        throw TestFailure(description:"Fill could not find its seed")
    }
    try check(connected.coverage(55,20) == 0 && similar.coverage(55,20) == 255,
              "Contiguous fill cannot cross an ink boundary")
    let selection = SelectionMask.shape(CGPath(rect:CGRect(x:0,y:0,width:80,height:30),transform:nil),width:80,height:60)
    painting.setSelection(selection,action:"Select")
    painting.fill(connected,color:red,opacity:1)
    try check(painting.sample(at:left) == red && painting.sample(at:right) == white &&
              painting.sample(at:CGPoint(x:20,y:45)) == white &&
              layer.tiles.values.allSatisfy { $0.words != nil },
              "Fill respects selection and layer offset with 16-bit pixels")
    painting.undo()
    try check(painting.sample(at:left) == white,"One undo reverses the fill")
    painting.redo()
    try check(painting.sample(at:left) == red,"Redo restores the fill")

    let shapes = PaintLayer("Shapes")
    painting.reset(width:80,height:60,layers:[shapes],url:nil,clean:true)
    painting.paintFigure(.ellipse,from:CGPoint(x:10,y:10),to:CGPoint(x:50,y:50),weight:4,filled:false,color:ink,opacity:1)
    try check(painting.sample(at:CGPoint(x:10,y:30)) == ink &&
              painting.sample(at:CGPoint(x:30,y:30)) == white,"An outlined ellipse has a clear center")
    shapes.locked = true
    painting.paintFigure(.rectangle,from:.zero,to:CGPoint(x:70,y:55),weight:1,filled:true,color:red,opacity:1)
    try check(painting.sample(at:CGPoint(x:30,y:30)) == white,"Figures cannot edit a locked layer")

    let gradient = PaintLayer("Gradient")
    painting.reset(width:80,height:60,layers:[gradient],url:nil,clean:true,depth:16)
    let start = CGPoint(x:10.5,y:20.5), end = CGPoint(x:50.5,y:20.5)
    painting.paintGradient(.linear,from:start,to:end,foreground:blue,background:nil,opacity:1)
    func alpha(_ x: Int,_ y: Int) -> UInt16 {
        let address = tileAddress(x,y)
        return gradient.tiles[address.key]?.channel(address.index+3) ?? 0
    }
    try check(alpha(10,20) == 65535 && alpha(30,20) == 32768 && alpha(50,20) == 0,
              "Transparent linear gradient preserves full 16-bit alpha")
    painting.undo()
    painting.paintGradient(.radial,from:start,to:end,foreground:blue,background:red,opacity:1)
    try check(painting.sample(at:start) == blue && painting.sample(at:end) == red,
              "Radial gradient follows the drag radius and both color stops")

    let workspace = Workspace()
    let brushBefore = workspace.liveBrushSample
    workspace.choose(StrokeEngine.eraser)
    let eraser = workspace.liveBrushSample
    try check(workspace.tool == .eraser && eraser.design.engine == .eraser &&
              eraser.stamp == nil && BrushSampleRenderer.render(eraser) != nil,
              "Selecting Eraser uses the dedicated eraser and its live preview")
    workspace.tool = .brush
    try check(workspace.liveBrushSample == brushBefore,"The paint preset survives switching to eraser")
}

func runBrushSpacingAndDensityChecks() throws {
    func check(_ condition: Bool,_ message: String) throws {
        if !condition { throw TestFailure(description:message) }
    }
    func alpha(_ layer: PaintLayer,_ x: Int,_ y: Int) -> UInt16 {
        let address = tileAddress(x,y)
        return layer.tiles[address.key]?.channel(address.index+3) ?? 0
    }
    func stroke(_ profile: BrushProfile, diameter: Double = 24, pressure: Double = 1,
                vertical: Bool = false) -> PaintLayer {
        let painting = Painting()
        let layer = PaintLayer("Engine check")
        painting.reset(width:176,height:176,layers:[layer],url:nil,clean:true,depth:16)
        let start = CGPoint(x:24.5,y:24.5)
        let end = vertical ? CGPoint(x:24.5,y:150.5) : CGPoint(x:150.5,y:24.5)
        let stroke = BrushStroke(painting:painting,layer:layer,
            settings:BrushSettings(tip:.ink,pigment:Pigment(0x295759),diameter:diameter,opacity:1,smoothing:0,erasing:false,profile:profile),
            start:PenSample(point:start,pressure:pressure))
        stroke.advance(to:PenSample(point:end,pressure:pressure),final:true)
        stroke.finish()
        return layer
    }

    var profile = BrushProfile()
    profile.basicPressure = false
    profile.roundness = 0.12
    profile.spacing = 0.8
    profile.spacingFollowsTip = true
    let narrow = stroke(profile,vertical:true)
    try check((26...148).allSatisfy { alpha(narrow,24,$0) > 0 },"Tip-aware spacing closes gaps across the thin axis")
    try check(DabDynamics.tipSpacingScale(angle:0,along:0,roundness:0.12) == 1 &&
              abs(DabDynamics.tipSpacingScale(angle:0,along:.pi/2,roundness:0.12)-0.12)<0.001,
              "Dab spacing uses the width of the rotated tip along the stroke")

    profile.roundness = 1
    profile.spacing = 1.4
    profile.spacingFollowsTip = false
    profile.continuousSpacing = false
    profile.setControl(.spacing,DynamicControl(input:.pressure))
    let low = stroke(profile,diameter:12,pressure:0.2), high = stroke(profile,diameter:12)
    try check((30...143).allSatisfy { alpha(low,$0,24) > 0 } &&
              (30...143).contains { alpha(high,$0,24) == 0 },"Spacing dynamics change dab separation")

    profile.spacing = 0.16
    profile.setControl(.spacing,DynamicControl())
    profile.setControl(.dabDensity,DynamicControl(input:.pressure))
    let pale = stroke(profile,pressure:0.25), opaque = stroke(profile)
    try check(abs(Int(alpha(pale,80,24))-16384) < 2 &&
              alpha(opaque,80,24) == 65535,"Tip density changes opacity independently of size")

    profile.setControl(.dabDensity,DynamicControl())
    profile.buildUp = true
    profile.dabDensity = 0.15
    profile.spacing = 0.05
    let dense = stroke(profile)
    profile.spacing = 0.20
    let sparse = stroke(profile)
    profile.compensateDabDensity = true
    let sparseBalanced = stroke(profile)
    profile.spacing = 0.05
    let denseBalanced = stroke(profile)
    func totalAlpha(_ layer: PaintLayer) -> Int { (42...127).reduce(0) { $0 + Int(alpha(layer,$1,24)) } }
    try check(abs(totalAlpha(denseBalanced)-totalAlpha(sparseBalanced)) < abs(totalAlpha(dense)-totalAlpha(sparse))/3,
              "Density compensation reduces spacing-dependent buildup")

    let motion = DabDynamics(sequence:0,pressure:1,tilt:.zero,velocity:0,direction:CGVector(dx:0,dy:1))
    let scatter = CGVector(dx:2,dy:5)
    try check(motion.offset(for:scatter,followingStroke:true) == CGVector(dx:-5,dy:2) &&
              motion.offset(for:scatter,followingStroke:false) == scatter,"Scatter can follow the local stroke axes")

    profile.scatterFollowsStroke = true
    profile.smudgePickupRadius = 0.7
    profile.smudgePreserveAlpha = true
    let encoded = try JSONEncoder().encode(profile)
    let decoded = try JSONDecoder().decode(BrushProfile.self,from:encoded)
    try check(decoded == profile,"New engine controls persist with the preset")

    func smudge(preserveAlpha: Bool, mode: SmudgeMode = .smear, pickup: Double = 0.8) -> PaintLayer {
        let painting = Painting()
        let layer = PaintLayer("Smudge")
        painting.reset(width:176,height:60,layers:[layer],url:nil,clean:true,depth:16)
        painting.paintFigure(.rectangle,from:CGPoint(x:12,y:10),to:CGPoint(x:50,y:50),weight:1,filled:true,
                             color:Pigment(0x234567),opacity:0.5)
        var design = BrushProfile.standard(.smudge)
        design.smudgeMode = mode
        design.smudgePickupRadius = pickup
        design.smudgePreserveAlpha = preserveAlpha
        let stroke = BrushStroke(painting:painting,layer:layer,
            settings:BrushSettings(tip:.ink,pigment:Pigment(0x234567),diameter:26,opacity:1,smoothing:0,erasing:false,profile:design),
            start:PenSample(point:CGPoint(x:34.5,y:28.5),pressure:1))
        stroke.advance(to:PenSample(point:CGPoint(x:90.5,y:28.5),pressure:1),final:true)
        stroke.finish()
        return layer
    }
    let protected = smudge(preserveAlpha:true), spread = smudge(preserveAlpha:false)
    try check(alpha(protected,49,28) == 32768 && alpha(protected,53,28) == 0 && alpha(spread,53,28)>0,
              "Preserve Layer Alpha keeps the coverage of partially transparent paint fixed")
    let narrowPickup = smudge(preserveAlpha:false,mode:.dull,pickup:0.1)
    let widePickup = smudge(preserveAlpha:false,mode:.dull,pickup:1.4)
    try check((42...66).contains { alpha(narrowPickup,$0,28) != alpha(widePickup,$0,28) },
              "Pickup radius changes the sampled area in Dulling mode")
}

func runStudioCorrectionChecks() throws {
    func check(_ result: Bool,_ message: String) throws {
        if !result { throw TestFailure(description:message) }
    }
    let start = PenSample(point:.zero,pressure:0.2,time:1)
    func filtered(rate: Double,mode: StabilizerSpeed,speed: Double) -> Double {
        var filter = StrokeFilter(start:start)
        let count = Int(rate*0.25)
        for n in 1...count {
            let time = Double(n)/rate
            _ = filter.update(PenSample(point:CGPoint(x:time*speed,y:0),pressure:0.8,time:1+time),
                final:false,kind:.exponential,strength:0.9,pressureStrength:0.5,diameter:20,speedMode:mode)
        }
        return filter.last.point.x
    }
    let coarse = filtered(rate:60,mode:.fixed,speed:180)
    let frequent = filtered(rate:240,mode:.fixed,speed:180)
    try check(abs(coarse-frequent)<1.3 && frequent<40,"Stabilization follows elapsed time across input rates")
    try check(filtered(rate:120,mode:.responsive,speed:850)>filtered(rate:120,mode:.fixed,speed:850)+30,
              "Speed-aware stabilization reduces lag on fast strokes")
    try check(filtered(rate:120,mode:.steady,speed:40)<filtered(rate:120,mode:.fixed,speed:40),
              "Slow-stroke correction increases filtering on slow gestures")

    let curve = TransferCurve(customPoints:[CurvePoint(x:0,y:0),CurvePoint(x:0.21,y:0.7),CurvePoint(x:1,y:1)])
    let curveRoundtrip = try JSONDecoder().decode(TransferCurve.self,from:JSONEncoder().encode(curve))
    try check(abs(curve.value(0.21)-0.7)<0.000001 && curveRoundtrip == curve &&
              CurvePreset.soft.curve.value(0.5)>CurvePreset.firm.curve.value(0.5),
              "Dynamics retain movable control points and respond to built-in curve presets")

    let grain = GrainImage(width:2,height:2,pixels:Data([0,255,0,255]))
    try check(abs(grain.sample(x:0.5,y:-0.5)-0.5)<0.00001 && grain.sample(x:2,y:3)==0,
              "Imported textures wrap and interpolate at fractional coordinates")

    func corrected(_ amount: Double) -> [TileKey:Tile] {
        let painting = Painting(), layer = PaintLayer("Stroke")
        painting.reset(width:120,height:80,layers:[layer],url:nil,clean:true)
        var profile = BrushProfile()
        profile.postCorrection = amount
        profile.basicPressure = false
        let start = PenSample(point:CGPoint(x:8,y:36),pressure:1)
        let stroke = BrushStroke(painting:painting,layer:layer,settings:BrushSettings(
            tip:.ink,pigment:Pigment(0),diameter:4,opacity:1,smoothing:0,erasing:false,profile:profile),start:start)
        for x in stride(from:10,through:108,by:2) {
            stroke.advance(to:PenSample(point:CGPoint(x:x,y:x.isMultiple(of:4) ? 33 : 39),pressure:1))
        }
        stroke.finish()
        let result = layer.tiles
        painting.undo()
        precondition(layer.tiles.isEmpty)
        return result
    }
    let original = corrected(0), smoothed = corrected(1)
    try check(original.keys.contains(where:{ original[$0]?.bytes != smoothed[$0]?.bytes }),
              "Post correction changes the finished raster stroke and folds into one undo step")

    let drawing = Painting(), reference = PaintLayer("Boundary"), draft = PaintLayer("Draft")
    let ink = PaintLayer("Ink"), vector = PaintLayer("Path",kind:.vector)
    drawing.reset(width:64,height:64,layers:[reference,draft,ink,vector],url:nil,clean:true,depth:16)
    reference.referenceLayer = true
    draft.draftLayer = true
    drawing.select(reference)
    let black = Pigment(0x000000), red = Pigment(0xDD4444), blue = Pigment(0x1246A0)
    drawing.paintFigure(.line,from:CGPoint(x:30.5,y:0),to:CGPoint(x:30.5,y:64),
                        weight:3,filled:false,color:black,opacity:1)
    drawing.select(draft)
    drawing.paintFigure(.rectangle,from:CGPoint(x:2,y:2),to:CGPoint(x:23,y:23),
                        weight:1,filled:true,color:red,opacity:1)
    drawing.select(ink)
    let region = drawing.selectionFromColor(at:CGPoint(x:7,y:7),tolerance:0,contiguous:true,merged:false,references:true)
    try check(region?.coverage(28,28) == 255 && region?.coverage(35,28) == 0,
              "Reference-only fill uses the linework and ignores non-reference paint")
    let draftPoint = tileAddress(7,7)
    try check((drawing.renderedTile(draftPoint.key)?.channel(draftPoint.index+3) ?? 0)>0 &&
              (TileCompositor(painting:drawing,key:draftPoint.key,exporting:true).render()?.channel(draftPoint.index+3) ?? 0)==0,
              "Draft layers remain on the canvas and are omitted from the exported composite")

    drawing.paintFigure(.rectangle,from:CGPoint(x:7,y:7),to:CGPoint(x:27,y:27),
                        weight:1,filled:true,color:red,opacity:0.5)
    ink.alphaLocked = true
    let outside = tileAddress(39,39)
    drawing.paintGradient(.linear,from:CGPoint(x:8,y:8),to:CGPoint(x:55,y:40),foreground:blue,background:nil,opacity:1)
    let stroke = BrushStroke(painting:drawing,layer:ink,settings:BrushSettings(
        tip:.ink,pigment:blue,diameter:36,opacity:1,smoothing:0,erasing:false,profile:BrushProfile()),
        start:PenSample(point:CGPoint(x:10,y:10),pressure:1))
    stroke.finish()
    try check(ink.tiles[draftPoint.key]?.channel(draftPoint.index+3)==32768 &&
              (ink.tiles[outside.key]?.channel(outside.index+3) ?? 0)==0,
              "Alpha lock preserves partial alpha and blocks drawing into transparent pixels")

    vector.paths = [VectorPath(nodes:[CGPoint(x:9,y:9),CGPoint(x:20,y:9),CGPoint(x:20,y:20),CGPoint(x:9,y:20)]
        .map { VectorNode(point:$0) },closed:true)]
    vector.visible = false
    drawing.setVectorMask(ink,from:vector)
    let inside = tileAddress(15,15)
    let vectorCoverage = TileCompositor(painting:drawing,key:inside.key).vectorCoverage(ink,origin:.zero)
    try check(vectorCoverage?[inside.index/4]==255 && vectorCoverage?[draftPoint.index/4]==0,
              "Closed paths become an independent vector mask")
    let exportedMask = drawing.rasterizedVectorMask(ink)
    try check(exportedMask?[inside.key]?.channel(inside.index+3)==65535,
              "PSD fallback preserves coverage as an alpha mask")
    drawing.setRulerScope(.layer,on:ink)
    ink.rulerInsideMask = true
    try check(drawing.allowsRuler(on:ink,near:CGPoint(x:15,y:15)) &&
              !drawing.allowsRuler(on:ink,near:CGPoint(x:4,y:4)) && !drawing.allowsRuler(on:reference),
              "Layer ruler scope and mask gating control snapping")
    let reopened = try DrawingFiles.contents(from:DrawingFiles.payload(for:drawing))
    try check(reopened.layers[0].referenceLayer && reopened.layers[1].draftLayer &&
              reopened.layers[2].alphaLocked && reopened.layers[2].vectorMask?.count==1 &&
              reopened.layers[2].rulerScope == .layer && reopened.layers[2].rulerInsideMask,
              "Native documents preserve layer, mask and ruler options")
}

func runSUTChecks(fixtures: URL) throws {
    let expectations = [
        (name:"details",tipWidth:1,grainWidth:0,dual:DualTip.round,knots:2),
        (name:"lineart",tipWidth:763,grainWidth:0,dual:DualTip.none,knots:3),
        (name:"sketches",tipWidth:763,grainWidth:502,dual:DualTip.none,knots:3)
    ]
    for expected in expectations {
        let result = try SUTReader.load(fixtures.appendingPathComponent(expected.name+".sut"))
        guard result.brushes.count == 1,let brush = result.brushes.first,let design = brush.design,
              brush.width == expected.tipWidth,(design.grainImage?.width ?? 0) == expected.grainWidth,
              design.dual == expected.dual,design.control(.size).curve.points.count == expected.knots,
              !result.warnings.contains(where:{ $0.contains("embedded preview") }) else {
            throw TestFailure(description:"SUT material or dynamics regression in \(expected.name)")
        }
        let sample = BrushSampleRequest(id:brush.name,tip:.ink,design:design,stamp:brush,
            size:brush.diameter,opacity:brush.presetOpacity ?? 1,smoothing:0.24,pigment:Pigment(0x36291B),detailed:true)
        guard BrushSampleRenderer.render(sample) != nil else { throw TestFailure(description:"SUT brush preview did not render") }
        print("SUT \(brush.name): tip \(brush.width)×\(brush.height), grain \(expected.grainWidth), \(expected.knots) curve points")
    }
}


func runNativeEngineIntegrationChecks() throws {
    func check(_ passed: Bool,_ message: String) throws {
        if !passed { throw TestFailure(description:message) }
    }

    let painting = Painting()
    let art = PaintLayer("Color")
    painting.reset(width:132,height:85,layers:[art],url:nil,clean:true,depth:16)
    let swatch = Pigment(0x8040C0)
    painting.paintFigure(.rectangle,from:CGPoint(x:3,y:3),to:CGPoint(x:129,y:82),
                         weight:1,filled:true,color:swatch,opacity:0.5)
    let point = CGPoint(x:65.5,y:50.5)
    let address = tileAddress(65,50)
    guard let before = painting.renderedTile(address.key) else { throw TestFailure(description:"Missing native engine swatch") }
    painting.addAdjustment(.invert)
    guard let adjustment = painting.activeLayer,let corrected = painting.renderedTile(address.key) else {
        throw TestFailure(description:"Adjustment layer did not render")
    }
    try check(corrected.channel(address.index+3) == before.channel(address.index+3) &&
              abs(Int(corrected.channel(address.index)) + Int(before.channel(address.index)) - Int(before.channel(address.index+3))) <= 1,
              "Live invert correction preserves the tile alpha in the regular canvas compositor")
    let mask = SelectionMask.shape(CGPath(rect:CGRect(x:0,y:0,width:64,height:85),transform:nil),width:132,height:85)
    painting.setSelection(mask,action:"Select left side")
    painting.addSelectionMask(adjustment)
    try check(painting.renderedTile(address.key)?.channel(address.index) == before.channel(address.index),
              "A painted or selected layer mask limits the editable adjustment")
    painting.undo()
    try check(painting.renderedTile(address.key)?.channel(address.index) == corrected.channel(address.index),
              "Undo restores adjustment coverage")

    painting.change(adjustment,\.opacity,0.42,action:"Adjustment Opacity")
    let contents = try DrawingFiles.contents(from:DrawingFiles.payload(for:painting))
    try check(contents.layers[1].kind == .adjustment &&
              contents.layers[1].adjustment?.kind == .invert && contents.layers[1].opacity == 0.42,
              "Editable adjustment round-trips through the native document")
    let flattened = try painting.flattenedForExchange()
    try check(flattened.layers.count == 1 && flattened.layers[0].kind == .raster &&
              flattened.sample(at:point) == painting.sample(at:point),
              "Flattened file exchange retains the rendered adjustments")

    let shifted = PaintLayer("Shifted")
    shifted.offset = CGPoint(x:11,y:-5)
    painting.reset(width:132,height:85,layers:[shifted],url:nil,clean:true,depth:16)
    painting.paintFigure(.line,from:CGPoint(x:64.5,y:0),to:CGPoint(x:64.5,y:85),weight:1,
                         filled:false,color:swatch,opacity:1)
    let selected = painting.selectionFromColor(at:CGPoint(x:18,y:20),tolerance:0,contiguous:true,merged:false)
    try check(selected?.coverage(63,20) == 255 && selected?.coverage(65,20) == 0,
              "Native color selection reads a shifted layer correctly across tile boundaries")
}

func runFillAndRecoveryChecks() throws {
    func check(_ passed: Bool, _ message: String) throws {
        if !passed { throw TestFailure(description:message) }
    }

    let painting = Painting()
    let layer = PaintLayer("Gradient",kind:.fill)
    layer.fill = LayerFill(kind:.linear,foreground:0xFF0000,background:0,transparent:true)
    painting.reset(width:132,height:85,layers:[layer],url:nil,clean:false,depth:16)
    let left = tileAddress(0,40), right = tileAddress(131,40)
    let nearAlpha = painting.renderedTile(left.key)?.channel(left.index+3) ?? 0
    let farAlpha = painting.renderedTile(right.key)?.channel(right.index+3) ?? 65535
    try check(nearAlpha > 65000 && farAlpha < 300,"A transparent fill fades across tile boundaries")
    let mask = SelectionMask.shape(CGPath(rect:CGRect(x:64,y:0,width:68,height:85),transform:nil),
                                   width:132,height:85)
    painting.setSelection(mask,action:"Select right side")
    painting.addSelectionMask(layer)
    try check((painting.renderedTile(left.key)?.channel(left.index+3) ?? 0) == 0,
              "A selection mask limits generated fill coverage")

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    var writer: RecoveryStore? = try RecoveryStore(root:root)
    let scanner = try RecoveryStore(root:root)
    var finished: Bool?
    let page = BookPage(id:UUID(),name:"Gradient Page",painting:painting.recoveryCopy())
    writer?.checkpoint(.book([page],selected:page.id)) { finished = $0 }
    let deadline = Date().addingTimeInterval(5)
    while finished == nil && Date() < deadline {
        RunLoop.current.run(until:Date().addingTimeInterval(0.01))
    }
    try check(finished == true,"Recovery checkpoint completed")
    try check(scanner.latest() == nil,"A live session's checkpoint is excluded from recovery")
    writer = nil
    guard let candidate = scanner.latest() else { throw TestFailure(description:"Closed session checkpoint missing") }
    let book = try BookFiles.load(candidate.url)
    let recovered = book.pages.first?.painting.layers.first
    try check(candidate.isBook && book.selected == page.id && recovered?.fill == layer.fill &&
              recovered?.tiles.isEmpty == true && recovered?.mask != nil,
              "Recovery preserves the active page, editable fill, and mask without storing raster pixels")
    try scanner.adopt(candidate)
    try check(!FileManager.default.fileExists(atPath:candidate.url.path),
              "Adopting a recovered book removes the previous checkpoint")
    scanner.finish()
}


func runPigmentAndOpacityChecks() throws {
    let painting = Painting()
    let layer = PaintLayer("Pressure and pigment")
    painting.reset(width:96,height:64,layers:[layer],url:nil,clean:true,depth:16)
    let center = CGPoint(x:48.5,y:32.5)
    let address = tileAddress(48,32)
    var ink = BrushProfile.standard(.pixel)
    ink.buildUp = true
    ink.basicPressure = false
    let settings = BrushSettings(tip:.ink,pigment:Pigment(0x202020),diameter:24,opacity:0.30,
                                 smoothing:0,erasing:false,profile:ink)
    let stroke = BrushStroke(painting:painting,layer:layer,settings:settings,start:PenSample(point:CGPoint(x:14.5,y:32.5),pressure:1))
    stroke.advance(to:PenSample(point:CGPoint(x:84.5,y:32.5),pressure:1),final:true)
    stroke.finish()
    let accumulated = layer.tiles[address.key]?.channel(address.index+3) ?? 0
    guard (19_300...19_710).contains(Int(accumulated)) else {
        throw TestFailure(description:"Overlapping dabs should respect 30% stroke opacity (alpha \(accumulated))")
    }

    painting.undo()
    painting.paintFigure(.rectangle,from:CGPoint(x:2,y:2),to:CGPoint(x:94,y:62),
                         weight:1,filled:true,color:Pigment(0xFFFF00),opacity:1)
    var mixer = BrushProfile.standard(.smudge)
    mixer.colorRate = 0.5
    mixer.sampleMerged = false
    mixer.smudgeMode = .dull
    let blue = BrushSettings(tip:.ink,pigment:Pigment(0x0000FF),diameter:30,opacity:1,
                             smoothing:0,erasing:false,profile:mixer)
    let dab = BrushStroke(painting:painting,layer:layer,settings:blue,start:PenSample(point:center,pressure:1))
    dab.finish()
    guard let tile = layer.tiles[address.key],
          tile.channel(address.index+1) > tile.channel(address.index),
          tile.channel(address.index+1) > tile.channel(address.index+2) else {
        throw TestFailure(description:"A loaded blue smudge dab mixes a yellow swatch toward green")
    }
}


func runLegacyNativeArchiveCheck(fixtures: URL) throws {
    let old = fixtures.appendingPathComponent("Aanka-0.1.aanka")
    guard FileManager.default.fileExists(atPath:old.path) else { return }
    let contents = try DrawingFiles.load(old)
    let painting = Painting()
    painting.install(contents,clean:true)
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:destination) }
    try DrawingFiles.save(painting,to:destination)
    let reopened = try DrawingFiles.load(destination)
    guard contents.width == reopened.width, contents.height == reopened.height,
          contents.layers.map(\.id) == reopened.layers.map(\.id),
          zip(contents.layers,reopened.layers).allSatisfy({ a,b in
              a.tiles.mapValues(\.bytes) == b.tiles.mapValues(\.bytes) &&
              a.tiles.mapValues(\.words) == b.tiles.mapValues(\.words)
          }) else { throw TestFailure(description:"Legacy drawing did not survive conversion and reopen") }
}
