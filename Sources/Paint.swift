import AppKit
import Combine

let tileSize = 64
let tileByteCount = tileSize * tileSize * 4
let paintSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let rasterInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

struct TileKey: Hashable, Codable {
    let x: Int
    let y: Int
    var rect: CGRect {
        CGRect(x: x * tileSize, y: y * tileSize, width: tileSize, height: tileSize)
    }
}

struct Tile {
    var bytes = [UInt8](repeating: 0, count: tileByteCount)
    var words: [UInt16]?
    var sourceChannels: Data?

    init(bytes: [UInt8] = [UInt8](repeating: 0, count: tileByteCount)) { self.bytes = bytes }
    init(words: [UInt16]) { self.bytes = []; self.words = words }
    init(depth: Int) {
        if depth == 16 { self.init(words: [UInt16](repeating: 0, count: tileByteCount)) }
        else { self.init() }
    }

    func channel(_ index: Int) -> UInt16 {
        if let words { return words[index] }
        return UInt16(bytes[index]) * 257
    }

    mutating func put(_ entry: SIMD4<UInt16>, at index: Int) {
        if sourceChannels != nil {
            let alpha = UInt32(entry.w)
            let wide = words != nil
            sourceChannels?.withUnsafeMutableBytes { (data: UnsafeMutableRawBufferPointer) in
                for channel in 0..<4 {
                    let value = channel == 3 ? entry.w : alpha == 0 ? 0 :
                        UInt16(clamping: (UInt32(entry[channel]) * 65535 + alpha / 2) / alpha)
                    if wide { data.storeBytes(of: value, toByteOffset: (index + channel) * 2, as: UInt16.self) }
                    else { data[index + channel] = UInt8((UInt32(value) + 128) / 257) }
                }
            }
        }
        if words != nil {
            words?[index] = entry.x; words?[index + 1] = entry.y
            words?[index + 2] = entry.z; words?[index + 3] = entry.w
        } else {
            bytes[index] = UInt8((UInt32(entry.x) + 128) / 257)
            bytes[index + 1] = UInt8((UInt32(entry.y) + 128) / 257)
            bytes[index + 2] = UInt8((UInt32(entry.z) + 128) / 257)
            bytes[index + 3] = UInt8((UInt32(entry.w) + 128) / 257)
        }
    }

    mutating func preserveAlpha(_ alpha: UInt16,at offset: Int) {
        let current = channel(offset+3)
        guard current > 0,current != alpha else { return }
        func premultiply(_ index: Int) -> UInt16 {
            UInt16(clamping:(UInt32(channel(index))*UInt32(alpha)+UInt32(current)/2)/UInt32(current))
        }
        put(SIMD4(premultiply(offset),premultiply(offset+1),premultiply(offset+2),alpha),at:offset)
    }

    var hasAlpha: Bool { stride(from: 3, to: tileByteCount, by: 4).contains { channel($0) != 0 } }

    func image(in space: CGColorSpace = paintSpace) -> CGImage? {
        let depth = words == nil ? 8 : 16
        let data = words?.withUnsafeBytes { Data($0) } ?? Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = depth == 16 ? rasterInfo.union(.byteOrder16Little) : rasterInfo
        return CGImage(width: tileSize, height: tileSize, bitsPerComponent: depth, bitsPerPixel: depth * 4,
                       bytesPerRow: tileSize * (depth / 2), space: space, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

struct Pigment: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    init(_ hex: UInt32) {
        red = UInt8(truncatingIfNeeded: hex >> 16)
        green = UInt8(truncatingIfNeeded: hex >> 8)
        blue = UInt8(truncatingIfNeeded: hex)
    }

    var color: NSColor {
        NSColor(srgbRed: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: 1)
    }

    var hex: String { String(format: "%02X%02X%02X", Int(red), Int(green), Int(blue)) }
}

enum LayerBlend: String, Codable, CaseIterable {
    case normal = "Normal", dissolve = "Dissolve", pass = "Pass Through"
    case darken = "Darken", multiply = "Multiply", colorBurn = "Color Burn", linearBurn = "Linear Burn", darker = "Darker Color"
    case lighten = "Lighten", screen = "Screen", colorDodge = "Color Dodge", linearDodge = "Linear Dodge (Add)", lighter = "Lighter Color"
    case overlay = "Overlay", softLight = "Soft Light", hardLight = "Hard Light", vividLight = "Vivid Light"
    case linearLight = "Linear Light", pinLight = "Pin Light", hardMix = "Hard Mix"
    case difference = "Difference", exclusion = "Exclusion", subtract = "Subtract", divide = "Divide"
    case hue = "Hue", saturation = "Saturation", color = "Color", luminosity = "Luminosity"

    var psdKey: String {
        switch self {
        case .normal: "norm"
        case .dissolve: "diss"
        case .pass: "pass"
        case .darken: "dark"
        case .multiply: "mul "
        case .colorBurn: "idiv"
        case .linearBurn: "lbrn"
        case .darker: "dkCl"
        case .lighten: "lite"
        case .screen: "scrn"
        case .colorDodge: "div "
        case .linearDodge: "lddg"
        case .lighter: "lgCl"
        case .overlay: "over"
        case .softLight: "sLit"
        case .hardLight: "hLit"
        case .vividLight: "vLit"
        case .linearLight: "lLit"
        case .pinLight: "pLit"
        case .hardMix: "hMix"
        case .difference: "diff"
        case .exclusion: "smud"
        case .subtract: "fsub"
        case .divide: "fdiv"
        case .hue: "hue "
        case .saturation: "sat "
        case .color: "colr"
        case .luminosity: "lum "
        }
    }

    init?(psdKey: String) {
        guard let match = Self.allCases.first(where: { $0.psdKey == psdKey }) else { return nil }
        self = match
    }
}

enum LayerKind: String, Codable { case raster, vector, group, text, adjustment, fill }
enum LayerLabel: String, Codable, CaseIterable { case none, red, orange, yellow, green, blue, violet, gray }

final class PaintLayer: Identifiable {
    let id: UUID
    var parent: UUID?
    var kind: LayerKind
    var name: String
    var visible = true
    var locked = false
    var clipped = false
    var alphaLocked = false
    var draftLayer = false
    var referenceLayer = false
    var rulerScope: LayerRulerScope?
    var rulerInsideMask = false
    var vectorMask: [VectorPath]?
    var adjustment: LayerAdjustment?
    var fill: LayerFill?
    var maskEnabled = true
    var maskLinked = true
    var opacity = 1.0
    var blend = LayerBlend.normal
    var label = LayerLabel.none
    var offset = CGPoint.zero
    var tiles: [TileKey: Tile] = [:]
    var mask: [TileKey: Tile]?
    var maskDefault = UInt16.max
    var paths: [VectorPath] = []
    var lettering: Lettering? {
        didSet { letteringLayout = lettering.flatMap(LetteringLayout.init) }
    }
    private(set) var letteringLayout: LetteringLayout?
    var pixelFrame: CGRect?
    var maskFrame: CGRect?

    init(_ name: String, kind: LayerKind = .raster, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.kind = kind
        if kind == .group { blend = .pass }
    }

    func duplicate(parent: UUID?, rename: Bool, id: UUID = UUID(), includeRuler: Bool = false) -> PaintLayer {
        let copy = PaintLayer(rename ? name + " copy" : name, kind: kind,id:id)
        copy.parent = parent
        copy.visible = visible
        copy.locked = locked
        copy.clipped = clipped
        copy.alphaLocked = alphaLocked
        copy.draftLayer = draftLayer
        copy.referenceLayer = referenceLayer
        copy.rulerInsideMask = rulerInsideMask
        if includeRuler { copy.rulerScope = rulerScope }
        copy.vectorMask = vectorMask
        copy.adjustment = adjustment
        copy.fill = fill
        copy.maskEnabled = maskEnabled
        copy.maskLinked = maskLinked
        copy.opacity = opacity
        copy.blend = blend
        copy.label = label
        copy.offset = offset
        copy.tiles = tiles
        copy.mask = mask
        copy.maskDefault = maskDefault
        copy.paths = paths
        copy.lettering = lettering
        copy.pixelFrame = pixelFrame
        copy.maskFrame = maskFrame
        return copy
    }
}

enum PaintTool: String, CaseIterable {
    case brush = "Brush", eraser = "Eraser", picker = "Eyedropper", hand = "Hand"
    case move = "Move", pen = "Pen", nodes = "Edit Nodes"
    case select = "Selection", transform = "Transform", text = "Text"
    case fill = "Fill", gradient = "Gradient", figure = "Figure"
    var icon: String {
        switch self {
        case .brush: "paintbrush.pointed"
        case .eraser: "eraser"
        case .picker: "eyedropper"
        case .hand: "hand.raised"
        case .move: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .pen: "pencil.tip.crop.circle"
        case .nodes: "point.topleft.down.to.point.bottomright.curvepath"
        case .select: "selection.pin.in.out"
        case .text: "textformat"
        case .fill: "drop.fill"
        case .gradient: "circle.lefthalf.filled"
        case .figure: "square.on.circle"
        case .transform: "arrow.up.left.and.arrow.down.right"
        }
    }

    var shortcut: String {
        switch self {
        case .brush: "B"
        case .eraser: "E"
        case .picker: "I"
        case .hand: "H"
        case .move: "V"
        case .pen: "P"
        case .nodes: "A"
        case .select: "R"
        case .text: "T"
        case .fill: "F"
        case .gradient: "G"
        case .figure: "U"
        case .transform: "⌘T"
        }
    }
}

enum BrushTip: String, CaseIterable {
    case ink = "Studio Ink", pencil = "Graphite", wash = "Soft Wash", marker = "Marker"

    var icon: String {
        switch self {
        case .ink: "pencil.tip"
        case .pencil: "pencil"
        case .wash: "drop"
        case .marker: "highlighter"
        }
    }

    var diameter: Double {
        switch self {
        case .ink: 14
        case .pencil: 8
        case .wash: 96
        case .marker: 34
        }
    }

    var spacing: Double { self == .wash ? 0.13 : 0.16 }
}

struct BrushSettings {
    let tip: BrushTip
    let pigment: Pigment
    let diameter: Double
    let opacity: Double
    let smoothing: Double
    let erasing: Bool
    var stamp: ImportedBrush? = nil
    var profile: BrushProfile? = nil
}

struct PenSample: Equatable {
    var point: CGPoint
    var pressure: Double
    var tilt: CGVector = .zero
    var time: TimeInterval = 0
}

private struct PaintCommand {
    let name: String
    let before: UUID
    let after: UUID
    let undo: () -> Void
    let redo: () -> Void
}

final class Painting: ObservableObject {
    @Published fileprivate(set) var width = 1600
    @Published fileprivate(set) var height = 1100
    @Published var layers = [PaintLayer("Layer 1")]
    @Published var selected: UUID?
    @Published var additional = Set<UUID>()
    @Published var keyLayer: UUID?
    @Published var paintingMask = false
    @Published var selection: SelectionMask?
    var lastSelection: SelectionMask?
    @Published var selectionChannels: [SelectionChannel] = []
    var selectionDidChange: (() -> Void)?
    @Published var guides: [CanvasGuide] = []
    @Published var perspective: PerspectiveRuler?
    @Published var symmetry: SymmetryRuler?
    @Published var geometricRuler: GeometricRuler?
    @Published private(set) var contentVersion = 0
    private(set) var depth = 8
    private(set) var profile: Data?
    private(set) var colorSpace = paintSpace
    @Published fileprivate(set) var revision = UUID()
    @Published fileprivate(set) var savedRevision: UUID?
    @Published var url: URL?
    var invalidate: ((Set<TileKey>?) -> Void)?
    var resetView: (() -> Void)?
    private var undoStack: [PaintCommand] = []
    private var redoStack: [PaintCommand] = []
    private var composite: [TileKey: CGImage] = [:]
    private var precision: [TileKey: Tile] = [:]
    private var empty: Set<TileKey> = []

    init() {
        selected = layers.first?.id
        savedRevision = revision
    }

    var title: String { url?.deletingPathExtension().lastPathComponent ?? "Untitled" }
    var modified: Bool { revision != savedRevision }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func reset(width: Int, height: Int, layers: [PaintLayer], url: URL?, clean: Bool,
               depth: Int = 8, profile: Data? = nil, guides: [CanvasGuide] = [],
               selectionChannels: [SelectionChannel] = [], perspective: PerspectiveRuler? = nil, symmetry: SymmetryRuler? = nil,
               geometricRuler: GeometricRuler? = nil) {
        self.width = width
        self.height = height
        self.layers = layers
        self.selected = layers.last?.id
        self.depth = depth
        self.profile = profile
        self.colorSpace = profile.flatMap { CGColorSpace(iccData: $0 as CFData) } ?? paintSpace
        self.guides = guides
        self.perspective = perspective
        self.symmetry = symmetry
        self.geometricRuler = geometricRuler
        self.selectionChannels = selectionChannels
        self.selection = nil
        self.lastSelection = nil
        selectionDidChange?()
        additional.removeAll()
        keyLayer = nil
        paintingMask = false
        self.url = url
        undoStack.removeAll()
        redoStack.removeAll()
        revision = UUID()
        savedRevision = clean ? revision : nil
        contentVersion &+= 1
        redraw()
        resetView?()
    }

    func record(_ name: String, undo: @escaping () -> Void, redo: @escaping () -> Void, documentChange: Bool = true) {
        let id = documentChange ? UUID() : revision
        undoStack.append(PaintCommand(name: name, before: revision, after: id, undo: undo, redo: redo))
        if undoStack.count > 48 { undoStack.removeFirst() }
        redoStack.removeAll()
        revision = id
        if documentChange { contentVersion &+= 1 }
    }

    func undo() {
        guard let command = undoStack.popLast() else { return }
        command.undo()
        redoStack.append(command)
        revision = command.before
        if command.before != command.after { contentVersion &+= 1 }
    }

    func redo() {
        guard let command = redoStack.popLast() else { return }
        command.redo()
        undoStack.append(command)
        revision = command.after
        if command.before != command.after { contentVersion &+= 1 }
    }

    func markPageSaved() { savedRevision = revision }

    func markSaved(_ url: URL) {
        self.url = url
        savedRevision = revision
    }

    func change<T: Equatable>(_ layer: PaintLayer, _ property: ReferenceWritableKeyPath<PaintLayer, T>,
                              _ value: T, previous: T? = nil, action: String) {
        let old = previous ?? layer[keyPath: property]
        guard old != value else { return }
        preview(layer, property, value)
        record(action, undo: { [weak self] in self?.preview(layer, property, old) },
               redo: { [weak self] in self?.preview(layer, property, value) })
    }

    func preview<T>(_ layer: PaintLayer, _ property: ReferenceWritableKeyPath<PaintLayer, T>, _ value: T) {
        objectWillChange.send()
        layer[keyPath: property] = value
        redraw()
    }

    var historyNames: [String] { ["Opened Drawing"] + undoStack.map(\.name) + redoStack.reversed().map(\.name) }
    var historyPosition: Int { undoStack.count }

    func jumpHistory(to index: Int) {
        guard historyNames.indices.contains(index) else { return }
        while historyPosition > index { undo() }
        while historyPosition < index { redo() }
    }

    func redrawOverlay() { invalidate?(nil) }

    func redraw(_ keys: Set<TileKey>? = nil) {
        if let keys {
            for key in keys {
                composite.removeValue(forKey: key)
                precision.removeValue(forKey: key)
                empty.remove(key)
            }
        } else {
            composite.removeAll(keepingCapacity: true)
            precision.removeAll(keepingCapacity: true)
            empty.removeAll(keepingCapacity: true)
        }
        invalidate?(keys)
    }

    func renderedTile(_ key: TileKey) -> Tile? {
        if let cached = precision[key] { return cached }
        if empty.contains(key) { return nil }
        guard let tile = TileCompositor(painting: self, key: key).render() else {
            empty.insert(key)
            return nil
        }
        precision[key] = tile
        return tile
    }

    func image(for key: TileKey) -> CGImage? {
        if let cached = composite[key] { return cached }
        let result = renderedTile(key)?.image(in: colorSpace)
        composite[key] = result
        return result
    }

    func flattenedImage(white: Bool = false, exporting: Bool = false) -> CGImage? {
        let excludeDraft = exporting && layers.contains(where:\.draftLayer)
        let pixelCount = width * height
        let samples = depth == 16 ? 8 : 4
        var pixels = Data(repeating: white ? 255 : 0, count: pixelCount * samples)
        let columns = (width + tileSize - 1) / tileSize
        let rows = (height + tileSize - 1) / tileSize
        pixels.withUnsafeMutableBytes { output in
            for y in 0..<rows {
                for x in 0..<columns {
                    let key = TileKey(x:x,y:y)
                    let rendered = excludeDraft ? TileCompositor(painting:self,key:key,exporting:true).render() : renderedTile(key)
                    guard let tile = rendered else { continue }
                    for row in 0..<min(tileSize, height - y * tileSize) {
                        let count = min(tileSize, width - x * tileSize)
                        let start = ((y * tileSize + row) * width + x * tileSize) * 4
                        let source = row * tileSize * 4
                        if !white {
                            if let words = tile.words {
                                words.withUnsafeBytes { data in
                                    output.baseAddress!.advanced(by: start * 2).copyMemory(from: data.baseAddress!.advanced(by: source * 2), byteCount: count * 8)
                                }
                            } else {
                                tile.bytes.withUnsafeBytes { data in
                                    output.baseAddress!.advanced(by: start).copyMemory(from: data.baseAddress!.advanced(by: source), byteCount: count * 4)
                                }
                            }
                            continue
                        }
                        for column in 0..<count {
                            let index = source + column * 4
                            let background = 65535 - Int(tile.channel(index + 3))
                            for channel in 0..<3 {
                                let value = min(65535, Int(tile.channel(index + channel)) + background)
                                let position = start + column * 4 + channel
                                if depth == 16 { output.storeBytes(of: UInt16(value), toByteOffset: position * 2, as: UInt16.self) }
                                else { output[position] = UInt8((value + 128) / 257) }
                            }
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: depth, bitsPerPixel: samples * 8,
                       bytesPerRow: width * samples, space: colorSpace,
                       bitmapInfo: depth == 16 ? rasterInfo.union(.byteOrder16Little) : rasterInfo,
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    func sample(at point: CGPoint,radius: Int = 0,source layer: PaintLayer? = nil) -> Pigment? {
        guard point.x >= 0, point.y >= 0, point.x < Double(width), point.y < Double(height) else { return nil }
        let cx = Int(point.x), cy = Int(point.y), r = max(0,min(5,radius))
        let origin = layer.map(absoluteOffset) ?? .zero
        var cache: [TileKey:Tile] = [:]
        var empty: Set<TileKey> = []
        var total = SIMD3<Double>.zero
        var weight = 0.0
        for y in max(0,cy-r)...min(height-1,cy+r) {
            for x in max(0,cx-r)...min(width-1,cx+r) {
                let address = tileAddress(x,y)
                if !empty.contains(address.key) && cache[address.key] == nil {
                    let tile: Tile?
                    if let layer { tile = TileCompositor(painting:self,key:address.key).rasterized(layer,origin:origin) }
                    else { tile = renderedTile(address.key) }
                    if let tile { cache[address.key] = tile } else { empty.insert(address.key) }
                }
                let tile = cache[address.key]
                let i = address.index
                let alpha = Double(tile?.channel(i+3) ?? 0)
                let white = layer == nil ? 65535-alpha : 0
                total += SIMD3(Double(tile?.channel(i) ?? 0)+white,
                               Double(tile?.channel(i+1) ?? 0)+white,
                               Double(tile?.channel(i+2) ?? 0)+white)
                weight += layer == nil ? 65535 : alpha
            }
        }
        guard weight > 0 else { return nil }
        let channels = total/weight
        let c = [channels.x,channels.y,channels.z,1].map { CGFloat(brushUnit($0)) }
        let converted = CGColor(colorSpace:colorSpace,components:c)?.converted(to:paintSpace,intent:.defaultIntent,options:nil)
        let rgb = (converted?.components ?? c).prefix(3).map(Double.init)
        return StudioColor.rgb(rgb)
    }

}

final class BrushStroke {
    private enum Snapshot {
        case empty
        case tile(Tile)

        init(_ tile: Tile?) { self = tile.map(Self.tile) ?? .empty }

        var value: Tile? {
            guard case let .tile(tile) = self else { return nil }
            return tile
        }
    }

    private let painting: Painting
    private let layer: PaintLayer
    private let settings: BrushSettings
    private let profile: BrushProfile
    private let engine: any BrushEngine
    private let alternateStamps: [ImportedBrush]
    private let eraser: Bool
    private let buildsPaint: Bool
    private var filter: StrokeFilter
    private var direction = CGVector(dx: 1, dy: 0)
    private var ordinal: UInt64 = 0
    private var recent: [CGPoint] = []
    private var loadedColors: [Int: SIMD4<Float>] = [:]
    private let symmetryTransforms: [CGAffineTransform]
    private var lastAirTime: TimeInterval?
    private var timeScale = 1.0
    private var lastWaterTime: TimeInterval?
    private var waterBloom = 0.0
    private var distance = 0.0
    private var lastDabPoint: CGPoint?
    private var taperDistance: Double?
    private var replaying = false
    private var tapeOverflow = false
    private var hasDirection = false
    private struct DabRecord {
        let pen: PenSample
        let direction: CGVector
        let speed: Double
        let timeScale: Double
        let waterBloom: Double
    }
    private var tape: [DabRecord] = []
    private let isMask: Bool
    private let origin: CGPoint
    private let ink: SIMD3<UInt16>
    private let spacing: Double
    private let defaultInterval: Double
    private let selection: SelectionMask?
    private var before: [TileKey: Snapshot] = [:]
    private var coverage: [TileKey: [UInt16]] = [:]
    private var previous: PenSample
    private var lastStamp: PenSample?
    private var remaining: Double
    private var nextSpacing: Double
    private var changed: Set<TileKey> = []

    init(painting: Painting, layer: PaintLayer, settings: BrushSettings, start: PenSample,
         symmetry: SymmetryRuler? = nil) {
        self.painting = painting
        self.layer = layer
        self.settings = settings
        self.selection = painting.selection
        isMask = painting.paintingMask && layer.mask != nil
        let design = settings.profile ?? BrushProfile()
        let isEraser = settings.erasing || design.engine == .eraser
        eraser = isEraser
        let kind: StrokeEngine = isEraser ? .eraser : isMask && design.engine == .smudge ? .pixel : design.engine
        engine = makeBrushEngine(kind)
        profile = design
        if !settings.erasing, let primary = settings.stamp, let tips = primary.alternateTips {
            alternateStamps = tips.filter { tip in
                (1...2048).contains(tip.width) && (1...2048).contains(tip.height) && tip.pixels.count == tip.width*tip.height
            }.map { tip in
                ImportedBrush(name:primary.name,pack:primary.pack,diameter:primary.diameter,spacing:primary.spacing,
                              angle:primary.angle,roundness:primary.roundness,flipX:primary.flipX,flipY:primary.flipY,
                              width:tip.width,height:tip.height,samples:tip.pixels.map { UInt16(255-$0)*257 })
            }
        } else {
            alternateStamps = []
        }
        buildsPaint = !isEraser && (design.buildUp || kind.buildsPaint)
        filter = StrokeFilter(start: start)
        let offset = painting.absoluteOffset(layer)
        let layerOrigin = CGPoint(x:offset.x.rounded(),y:offset.y.rounded())
        origin = layerOrigin
        if let symmetry, symmetry.valid, !isEraser {
            symmetryTransforms = symmetry.transforms(layerOrigin:layerOrigin)
        } else {
            symmetryTransforms = [.identity]
        }
        let rgb = settings.pigment.color.cgColor.converted(to: painting.colorSpace, intent: .defaultIntent, options: nil)
        let components = rgb?.components ?? settings.pigment.color.cgColor.components!
        ink = SIMD3(UInt16((min(1, max(0, components[0])) * 65535).rounded()),
                    UInt16((min(1, max(0, components[1])) * 65535).rounded()),
                    UInt16((min(1, max(0, components[2])) * 65535).rounded()))
        previous = start
        defaultInterval = settings.erasing ? settings.tip.spacing : settings.stamp?.spacing ?? settings.tip.spacing
        let interval = design.spacing > 0 ? design.spacing : defaultInterval
        spacing = max(0.65, settings.diameter * interval)
        remaining = spacing
        nextSpacing = spacing
        if kind == .airbrush { lastAirTime = start.time }
        dab(start)
        remaining = nextSpacing
        flush()
    }

    private func tile(_ key: TileKey) -> Tile? { isMask ? layer.mask?[key] : layer.tiles[key] }

    private func set(_ key: TileKey, value: Tile?) {
        if isMask { layer.mask?[key] = value }
        else { layer.tiles[key] = value }
    }

    var isAirbrush: Bool { engine.kind == .airbrush }
    var usedForeground: Pigment? {
        !eraser && !isMask && !before.isEmpty && (engine.kind != .watercolor || profile.waterSettings.pigment > 0)
            ? settings.pigment : nil
    }

    var usesMediaTimer: Bool { isAirbrush || engine.kind == .watercolor }

    func tickWetMedia(at time: TimeInterval) {
        if isAirbrush { tickAirbrush(at:time); return }
        guard engine.kind == .watercolor else { return }
        let held = filter.last
        let elapsed = time-held.time
        guard elapsed > 0.045, elapsed <= 0.72, time-(lastWaterTime ?? held.time) >= 0.035 else { return }
        lastWaterTime = time
        waterBloom = elapsed/0.72
        timeScale = brushUnit(profile.waterSettings.water)*0.48*(1-waterBloom*0.55)
        dab(held)
        waterBloom = 0
        timeScale = 1
        flush()
    }

    func tickAirbrush(at time: TimeInterval) {
        guard isAirbrush, let lastAirTime, time > lastAirTime else { return }
        timeScale = min(3, (time-lastAirTime)*30)
        self.lastAirTime = time
        dab(filter.last)
        timeScale = 1
        flush()
    }

    func advance(to input: PenSample, final: Bool = false) {
        let end = filter.update(input, final:final && profile.catchUpOnRelease != false, kind: profile.stabilizer, strength: settings.smoothing,
                                pressureStrength: settings.profile == nil ? settings.smoothing : profile.pressureSmoothing,
                                diameter: settings.diameter,speedMode:profile.stabilizerSpeed ?? .fixed,
                                preserveCorners:profile.preserveCorners == true)
        let beginning = previous
        let edge = CGPoint(x:end.point.x-beginning.point.x,y:end.point.y-beginning.point.y)
        let length = hypot(edge.x,edge.y)
        let incoming = direction
        let outgoing = length > 0.00001 ? CGVector(dx:edge.x/length,dy:edge.y/length) : incoming
        if isAirbrush {
            direction = outgoing
            tickAirbrush(at:input.time)
            previous = end
            return
        }
        if length > 0.00001 {
            let turning = incoming.dx*outgoing.dx + incoming.dy*outgoing.dy < 0.994
            let curved = hasDirection && turning && settings.smoothing > 0 && profile.stabilizer != .none
            let pieces = curved ? max(3,min(24,Int(ceil(length/3)))) : 1
            let tangent = length * min(0.75,settings.smoothing)
            func point(_ t: Double) -> CGPoint {
                guard curved else { return CGPoint(x:beginning.point.x+edge.x*t,y:beginning.point.y+edge.y*t) }
                let squared = t*t, cubic = squared*t
                let progress = 3*squared-2*cubic
                let incomingWeight = (cubic-2*squared+t)*tangent
                let outgoingWeight = (cubic-squared)*tangent
                return CGPoint(x:beginning.point.x+edge.x*progress+incoming.dx*incomingWeight+outgoing.dx*outgoingWeight,
                               y:beginning.point.y+edge.y*progress+incoming.dy*incomingWeight+outgoing.dy*outgoingWeight)
            }
            var a = beginning.point
            for piece in 1...pieces {
                let u = Double(piece-1)/Double(pieces), v = Double(piece)/Double(pieces)
                let b = point(v)
                let dx = b.x-a.x, dy = b.y-a.y, segment = hypot(dx,dy)
                if segment > 0.00001 {
                    direction = CGVector(dx:dx/segment,dy:dy/segment)
                    let pressure = beginning.pressure+(end.pressure-beginning.pressure)*v
                    let limit = profile.fillsStrokeGaps ? continuousInterval(pressure:pressure,tilt:end.tilt) : .infinity
                    remaining = min(remaining,limit)
                    while remaining <= segment {
                        let fraction = remaining/segment
                        let t = u+(v-u)*fraction
                        let sample = PenSample(point:CGPoint(x:a.x+dx*fraction,y:a.y+dy*fraction),
                            pressure:beginning.pressure+(end.pressure-beginning.pressure)*t,
                            tilt:CGVector(dx:beginning.tilt.dx+(end.tilt.dx-beginning.tilt.dx)*t,
                                          dy:beginning.tilt.dy+(end.tilt.dy-beginning.tilt.dy)*t),
                            time:beginning.time+(end.time-beginning.time)*t)
                        dab(sample)
                        remaining += min(nextSpacing,limit)
                    }
                    remaining -= segment
                }
                a = b
            }
            direction = outgoing
            hasDirection = true
        }
        if final && (lastStamp?.point != end.point || lastStamp?.pressure != end.pressure ||
                     lastStamp?.tilt != end.tilt) { dab(end) }
        previous = end
        flush()
    }

    func finish() {
        finishStrokeReplay()
        guard !before.isEmpty else { return }
        let old = before
        var final: [TileKey: Snapshot] = [:]
        for key in old.keys {
            if eraser, !isMask, let tile = tile(key), !tile.hasAlpha { set(key, value: nil) }
            final[key] = Snapshot(tile(key))
        }
        let keys = Set(old.keys)
        let area = origin != .zero || isMask ? nil : keys
        let target = layer
        let isMask = self.isMask
        func restore(_ state: [TileKey: Snapshot], in painting: Painting?) {
            for (key, value) in state {
                if isMask { target.mask?[key] = value.value }
                else { target.tiles[key] = value.value }
            }
            painting?.redraw(area)
        }
        let name = isMask ? "Paint Layer Mask" : eraser ? "Erase" : engine.kind == .pixel ? "Brush Stroke" : engine.kind.rawValue
        painting.record(name,
                        undo: { [weak painting] in restore(old, in: painting) },
                        redo: { [weak painting] in restore(final, in: painting) })
    }

    private func flush() {
        guard !changed.isEmpty else { return }
        painting.redraw(origin != .zero || isMask ? nil : changed)
        changed.removeAll(keepingCapacity: true)
    }

    private func finishStrokeReplay() {
        defer { tape.removeAll(keepingCapacity:false) }
        let correction = usesMediaTimer ? 0 : brushUnit(profile.postCorrection ?? 0)
        guard ((profile.endTaper ?? 0) > 0 || correction > 0), !isAirbrush,
              !tapeOverflow, tape.count > 1, distance > 0.75 else { return }
        let length = distance
        let points = correction > 0 ? correctedStroke() : tape.map { $0.pen.point }
        for (key, value) in before { set(key,value:value.value) }
        painting.redraw()
        before.removeAll(keepingCapacity:true)
        coverage.removeAll(keepingCapacity:true)
        changed.removeAll(keepingCapacity:true)
        ordinal = 0
        recent.removeAll(keepingCapacity:true)
        loadedColors.removeAll(keepingCapacity:true)
        distance = 0
        lastDabPoint = nil
        taperDistance = length
        replaying = true
        for (index, entry) in tape.enumerated() {
            timeScale = entry.timeScale
            waterBloom = entry.waterBloom
            var sample = entry.pen
            sample.point = points[index]
            let a = points[max(0,index-1)], b = points[min(points.count-1,index+1)]
            let length = hypot(b.x-a.x,b.y-a.y)
            let heading = correction > 0 && length > 0.0001 ? CGVector(dx:(b.x-a.x)/length,dy:(b.y-a.y)/length) : entry.direction
            dab(sample,recordedDirection:heading,recordedSpeed:entry.speed)
        }
        timeScale = 1
        waterBloom = 0
        replaying = false
        taperDistance = nil
        flush()
    }

    private func correctedStroke() -> [CGPoint] {
        let input = tape.map { $0.pen.point }
        var points = input
        let amount = brushUnit(profile.postCorrection ?? 0)
        let passes = max(1,Int((amount*6).rounded()))
        let preserve = profile.preserveCorners == true
        for _ in 0..<passes {
            var next = points
            for i in 1..<(points.count-1) {
                let before = points[i-1], after = points[i+1], center = points[i]
                if preserve {
                    let u = CGVector(dx:center.x-before.x,dy:center.y-before.y)
                    let v = CGVector(dx:after.x-center.x,dy:after.y-center.y)
                    let reach = hypot(u.dx,u.dy)*hypot(v.dx,v.dy)
                    if (u.dx*v.dx+u.dy*v.dy) < 0.35*reach { continue }
                }
                next[i] = CGPoint(x:center.x+((before.x+after.x)*0.5-center.x)*amount*0.48,
                                  y:center.y+((before.y+after.y)*0.5-center.y)*amount*0.48)
            }
            points = next
        }
        return points
    }

    private func sizeFactor(for dynamics: DabDynamics) -> Double {
        if profile.control(.size).input != .off { return max(0.03,dynamics.response(.size,profile)) }
        return profile.basicPressure == false ? 1 : 0.22+0.78*sqrt(dynamics.pressure)
    }

    private func continuousInterval(pressure: Double,tilt: CGVector) -> Double {
        let dynamics = DabDynamics(sequence:ordinal,pressure:brushUnit(pressure),tilt:tilt,
                                   velocity:filter.speed,direction:direction)
        let width = spacingWidth(for:dynamics,geometry:profile.spacingFollowsTip == true ? tipGeometry(for:dynamics) : nil)
        let size = sizeFactor(for:dynamics)
        return continuousInterval(size:size,taper:1,width:width,gap:spacing*spacingFactor(for:dynamics)*widthScale(width))
    }

    private func continuousInterval(size: Double,taper: Double,width: Double,gap: Double) -> Double {
        let diameter = max(1.1,settings.diameter*size*taper)
        return max(0.22,min(gap*size*taper,diameter*width*0.48))
    }

    private var activeStamp: ImportedBrush? { eraser && settings.erasing || settings.stamp?.usesProceduralTip == true ? nil : settings.stamp }

    private func tipGeometry(for dynamics: DabDynamics) -> (angle: Double,roundness: Double,stretch: Double) {
        let stamp = activeStamp
        let tilted = settings.tip == .pencil && !eraser && stamp == nil && engine.kind == .pixel
        let tilt = tilted ? dynamics.tiltStrength : 0
        let rotationInput = profile.control(.rotation).input
        let centered = rotationInput == .direction || rotationInput == .tilt
        let modulation = rotationInput == .off ? 0 :
            (dynamics.response(.rotation,profile) - (centered ? 0.5 : 0))*2 * .pi
        let baseAngle = stamp?.angle ?? (tilt > 0 ? dynamics.tiltAngle : 0)
        let directionAngle = engine.kind == .impasto && rotationInput == .off
            ? (dynamics.tiltStrength > 0.15 ? dynamics.tiltAngle : dynamics.angle)
            : engine.kind == .bristle ? dynamics.angle : 0
        let stretch = 1+tilt*0.85
        let roundness = min(1,max(0.08,profile.roundness*dynamics.response(.roundness,profile)/stretch))
        return (baseAngle+profile.angle * .pi/180+modulation+directionAngle,roundness,stretch)
    }

    private func spacingWidth(for dynamics: DabDynamics,geometry: (angle: Double,roundness: Double,stretch: Double)?) -> Double {
        if let geometry {
            return DabDynamics.tipSpacingScale(angle:geometry.angle,along:dynamics.angle,roundness:geometry.roundness)
                * geometry.stretch
        }
        return max(0.08,min(1,profile.roundness*dynamics.response(.roundness,profile)))
    }

    private func widthScale(_ width: Double) -> Double { profile.spacingFollowsTip == true ? width : 1 }

    private func spacingFactor(for dynamics: DabDynamics) -> Double {
        profile.control(.spacing).input == .off ? 1 : max(0.1,dynamics.response(.spacing,profile)*2)
    }

    private func dab(_ sample: PenSample, recordedDirection: CGVector? = nil, recordedSpeed: Double? = nil) {
        guard sample.pressure > 0 else { return }
        lastStamp = sample
        let sequence = ordinal
        ordinal &+= 1
        let heading = recordedDirection ?? direction
        let speed = recordedSpeed ?? filter.speed
        let startTaper = brushUnit(profile.startTaper ?? 0)
        let endTaper = brushUnit(profile.endTaper ?? 0)
        let correction = usesMediaTimer ? 0 : brushUnit(profile.postCorrection ?? 0)
        if startTaper > 0 || endTaper > 0 || correction > 0 {
            if let lastDabPoint { distance += hypot(lastDabPoint.x-sample.point.x,lastDabPoint.y-sample.point.y) }
            lastDabPoint = sample.point
        }
        if !replaying && (endTaper > 0 || correction > 0) && !isAirbrush && !tapeOverflow {
            if tape.count < 262144 { tape.append(DabRecord(pen:sample,direction:heading,speed:speed,timeScale:timeScale,waterBloom:waterBloom)) }
            else { tapeOverflow = true; tape.removeAll() }
        }
        let length = max(1,settings.diameter)
        let head = startTaper > 0 ? brushUnit(distance/(length*(0.7+startTaper*5))) : 1
        let tail = endTaper > 0 && taperDistance != nil ?
            brushUnit(((taperDistance ?? distance)-distance)/(length*(0.7+endTaper*5))) : 1
        let pressureTaper = 0.14 + 0.86 * min(head,tail)
        let pressure = brushUnit(sample.pressure)
        let dynamics = DabDynamics(sequence:sequence,pressure:pressure,tilt:sample.tilt,velocity:speed,direction:heading)
        func value(_ target: DynamicTarget) -> Double { dynamics.response(target, profile) }
        let sizeFactor = sizeFactor(for:dynamics)
        let radius = max(0.55,settings.diameter*sizeFactor*pressureTaper/2)
        let scatter = brushUnit(profile.scatter)
        let scatterX = max(scatter,value(.scatterX)), scatterY = max(scatter,value(.scatterY))
        let scatterOffset = dynamics.offset(for:CGVector(
            dx:(brushNoise(sequence &* 11 &+ 1)*2-1)*radius*scatterX,
            dy:(brushNoise(sequence &* 11 &+ 2)*2-1)*radius*scatterY),followingStroke:profile.scatterFollowsStroke == true)
        let center = CGPoint(x:sample.point.x-origin.x+scatterOffset.dx,y:sample.point.y-origin.y+scatterOffset.dy)
        let geometry = tipGeometry(for:dynamics)
        let width = radius*geometry.stretch*(engine.kind == .watercolor
            ? 1+0.20*waterBloom*brushUnit(profile.waterSettings.water) : 1)
        let links = engine.kind == .sketch ? recent.filter { point in
            let distance = hypot(point.x-center.x,point.y-center.y)
            return distance > radius*0.62 && distance < radius*1.85
        }.suffix(4) : []
        let bristles = engine.kind == .bristle ? Self.bristles(count:5+Int(brushUnit(profile.mediaDensity)*17)) : []
        let particles = engine.kind == .spray ? Self.particles(sequence:sequence,count:3+Int(brushUnit(profile.sprayRate)*22)) : []
        let fitted = profile.spacingFollowsTip == true
        let spacingWidth = spacingWidth(for:dynamics,geometry:fitted ? geometry : nil)
        let gap = spacing * spacingFactor(for:dynamics) * widthScale(spacingWidth)
        if profile.fillsStrokeGaps {
            nextSpacing = continuousInterval(size:sizeFactor,taper:pressureTaper,width:spacingWidth,gap:gap)
        } else {
            let sizeScale = fitted || profile.control(.size).input != .off ? sizeFactor : 1
            nextSpacing = max(0.65,gap*sizeScale)
        }
        let compensate = !eraser && profile.compensateDabDensity == true && profile.supportsDensityCompensation
        let nominalGap = max(0.22,2*radius*defaultInterval)
        let densityScale = compensate ? min(4,max(0.1,nextSpacing/nominalGap)) : 1
        let grainAngle = (profile.grainAngle ?? 0) * .pi/180
        let tipIndex = Int(sequence % UInt64(alternateStamps.count+1))
        let stamp = tipIndex == 0 ? activeStamp : alternateStamps[tipIndex-1]
        let footprint = DabFootprint(center:center,radius:width,cosine:cos(geometry.angle),sine:sin(geometry.angle),roundness:geometry.roundness,
            feather:brushUnit(profile.hardness),profile:profile,tip:settings.tip,stamp:stamp,sequence:sequence,
            spread:engine.kind == .watercolor ? 1.28 : 1,grainCosine:cos(grainAngle),grainSine:sin(grainAngle),
            connections:Array(links),particles:particles,bristles:bristles)
        if engine.kind == .sketch {
            recent.append(center)
            if recent.count>18 { recent.removeFirst() }
        }
        let smudging = engine.kind == .smudge
        let liveMedia = !isMask && (engine.kind == .watercolor || engine.kind == .impasto)
        let sourceTiles = liveMedia || (smudging && !profile.sampleMerged) ? layer.tiles : [:]
        var mergedTiles: [TileKey: Tile] = [:]
        if smudging && profile.sampleMerged {
            let document = CGRect(x:0,y:0,width:painting.width,height:painting.height)
            for transform in symmetryTransforms {
                let scope = footprint.bounds.applying(transform).offsetBy(dx:origin.x,dy:origin.y)
                    .insetBy(dx:-radius*2-2,dy:-radius*2-2).intersection(document)
                for key in SelectionMask.keys(in:scope) where mergedTiles[key] == nil {
                    mergedTiles[key] = painting.renderedTile(key)
                }
            }
        }
        let avoidCoincidentCopies = buildsPaint && symmetryTransforms.count > 1
        var paintedCenters: [CGPoint] = []
        for (lane, transform) in symmetryTransforms.enumerated() {
            if avoidCoincidentCopies {
                let copyCenter = center.applying(transform)
                if paintedCenters.contains(where:{ hypot($0.x-copyCenter.x,$0.y-copyCenter.y)<0.25 }) { continue }
                paintedCenters.append(copyCenter)
            }
            paintDab(footprint, radius:radius, dynamics:dynamics, pressureTaper:pressureTaper,
                     densityScale:densityScale, transform:transform, lane:lane, sourceTiles:sourceTiles, mergedTiles:mergedTiles)
        }
        if smudging && profile.sampleMerged && !changed.isEmpty { flush() }
    }

    private var dabCoverage = [Double](repeating:0,count:tileSize*tileSize)

    private func paintDab(_ footprint: DabFootprint, radius: Double, dynamics: DabDynamics, pressureTaper: Double,
                          densityScale: Double, transform: CGAffineTransform, lane: Int,
                          sourceTiles: [TileKey:Tile], mergedTiles: [TileKey:Tile]) {
        let bounds = footprint.bounds.applying(transform)
        let x0 = max(-Int(origin.x),Int(floor(bounds.minX)))
        let y0 = max(-Int(origin.y),Int(floor(bounds.minY)))
        let x1 = min(painting.width-1-Int(origin.x),Int(ceil(bounds.maxX)))
        let y1 = min(painting.height-1-Int(origin.y),Int(ceil(bounds.maxY)))
        guard x0<=x1,y0<=y1 else { return }
        let inverse = transform.inverted()
        let center = footprint.center.applying(transform)
        let direction = dynamics.direction
        let heading = CGVector(dx:direction.dx*transform.a+direction.dy*transform.c,
                               dy:direction.dx*transform.b+direction.dy*transform.d)
        func value(_ target: DynamicTarget) -> Double { dynamics.response(target,profile) }
        let basic = profile.basicPressure != false
        let pressure = dynamics.pressure
        let pressureOpacity = profile.control(.opacity).input == .off ? (basic ? 0.35+pressure*0.65 : 1) : value(.opacity)
        let tipDensity = brushUnit(profile.dabDensity ?? 1) * value(.dabDensity)
        let strength = settings.opacity * pressureOpacity * brushUnit(profile.flow) * value(.flow) * tipDensity * timeScale * sqrt(pressureTaper)
        let grainStrength = brushUnit(profile.grainStrength) * value(.texture)
        let textured = profile.hasGrain
        let strokeOpacity = brushUnit(settings.opacity)
        let limitsBuildUp = buildsPaint && !isMask && !layer.alphaLocked && strokeOpacity < 1 &&
            ![.smudge,.watercolor,.impasto].contains(engine.kind) && (profile.paintBlend ?? .normal) == .normal
        let alphaLock = layer.alphaLocked && !isMask
        if alphaLock && eraser { return }
        let cap = brushUnit(profile.dabCap)
        let amount = brushUnit(profile.amount), density = brushUnit(profile.density)
        let smudging = engine.kind == .smudge
        let water = !isMask && engine.kind == .watercolor
        let raised = !isMask && engine.kind == .impasto
        let liquid = profile.waterSettings
        let wet = brushUnit(liquid.water)
        let oil = profile.impastoSettings
        let merged = smudging && profile.sampleMerged
        let colorRate = Float(brushUnit(profile.colorRate) * value(.mixing) * pressure)
        let smudgeLength = brushUnit(profile.smudgeLength)
        func source(_ p: CGPoint) -> SIMD4<Float> {
            let offset = merged ? origin : .zero
            let x = Int(floor(p.x+offset.x)), y = Int(floor(p.y+offset.y))
            let address = tileAddress(x,y)
            guard let tile = (merged ? mergedTiles : sourceTiles)[address.key] else { return .zero }
            let i = address.index
            return SIMD4(Float(tile.channel(i)),Float(tile.channel(i+1)),Float(tile.channel(i+2)),Float(tile.channel(i+3)))/65535
        }
        var centered = SIMD4<Float>.zero
        if smudging {
            if profile.smudgeMode == .dull {
                centered = ColorSmudgeEngine.pickup(at:center,radius:radius*profile.pickupRadius,pigment:true,sample:source)
            } else {
                let along = CGPoint(x:center.x-heading.dx*radius*smudgeLength,y:center.y-heading.dy*radius*smudgeLength)
                centered = ColorSmudgeEngine.pickup(at:along,radius:radius*profile.pickupRadius,pigment:true,sample:source)
            }
            let carry = Float(smudgeLength*(profile.smudgeMode == .smear ? 0.84 : 0.37))
            centered = mixBrushPigment(centered,loadedColors[lane] ?? centered,carry)
            loadedColors[lane] = centered
        } else if water || raised {
            let reach = water ? 0.48+wet*0.44 : 0.45
            let behind = CGPoint(x:center.x-heading.dx*radius*reach,y:center.y-heading.dy*radius*reach)
            let pickup = ColorSmudgeEngine.pickup(at:behind,radius:radius*(water ? 0.76 : 0.56),sample:source)
            let carry: Float = water ? Float(wet*0.73) : Float(brushUnit(oil.pickup)*0.75)
            centered = pickup*(1-carry)+(loadedColors[lane] ?? pickup)*carry
            loadedColors[lane] = centered
        }
        let foreground = SIMD4(Float(ink.x),Float(ink.y),Float(ink.z),65535)/65535
        let brightness = Double(ink.x)*0.2126 + Double(ink.y)*0.7152 + Double(ink.z)*0.0722
        let maskLevel = eraser ? layer.maskDefault : UInt16(clamping:Int(brightness.rounded()))
        let first = tileAddress(x0,y0).key,last = tileAddress(x1,y1).key
        let dab = footprint.nativeDab(for:engine.kind,inverse:lane == 0 ? .identity : inverse)
        for ty in first.y...last.y {
            for tx in first.x...last.x {
                let key = TileKey(x:tx,y:ty)
                let current = tile(key)
                if eraser && !isMask && current == nil { continue }
                let original = before[key]?.value ?? (before[key] == nil ? current : nil)
                var tile = current ?? blankTile()
                var peak = buildsPaint && !limitsBuildUp ? [] : coverage.removeValue(forKey:key) ?? [UInt16](repeating:0,count:tileSize*tileSize)
                var dirty = false
                let left = max(x0,tx*tileSize), top = max(y0,ty*tileSize)
                let right = min(x1,(tx+1)*tileSize-1), bottom = min(y1,(ty+1)*tileSize-1)
                let width = right-left+1, height = bottom-top+1
                if let dab {
                    footprint.readNativeTip { tip in
                        aanka_sample_dab(dab,tip,Int32(left),Int32(top),width,height,&dabCoverage)
                    }
                }
                for y in top...bottom {
                    for x in left...right {
                        let point = CGPoint(x:Double(x)+0.5,y:Double(y)+0.5)
                        let tipPoint = lane == 0 ? point : point.applying(inverse)
                        var edge = dab != nil ? dabCoverage[(y-top)*width+x-left] : engine.coverage(tipPoint,dab:footprint)
                        if edge <= 0 { continue }
                        let allowed = selection.map { Double($0.coverage(x+Int(origin.x),y+Int(origin.y))) / 255 } ?? 1
                        if allowed == 0 { continue }
                        let paper = (water || raised || grainStrength > 0) && textured
                            ? footprint.texture(CGPoint(x:point.x+origin.x,y:point.y+origin.y)) : 0.5
                        if grainStrength > 0 && textured {
                            let modulated = (profile.grainMode ?? .multiply).combine(edge,paper)
                            edge += (modulated-edge)*grainStrength
                        }
                        if water && textured {
                            edge *= 1+(0.5-paper)*brushUnit(liquid.granulation)*1.15
                        }
                        if profile.dual != .none { edge = profile.dualMode.combine(edge,footprint.secondary(tipPoint)) }
                        let index = (y-ty*tileSize)*tileSize+x-tx*tileSize
                        let offset = index*4
                        let base = buildsPaint ? current : original
                        let originalAlpha = base?.channel(offset+3) ?? (isMask ? layer.maskDefault : 0)
                        if (eraser && !isMask || alphaLock) && originalAlpha == 0 { continue }
                        let covered = Double(originalAlpha)/65535
                        let paint = eraser || isMask ? 1 : density+(amount-density)*covered
                        let dabAlpha = min(cap,brushUnit(edge*strength*paint))
                        let adjusted = densityScale == 1 ? dabAlpha : min(cap,1-pow(1-dabAlpha,densityScale))
                        var alpha = UInt16(clamping:Int((adjusted*allowed*65535).rounded()))
                        if limitsBuildUp && strokeOpacity > 0 {
                            let previous = Double(peak[index])/65535
                            let step = min(1,adjusted*allowed/strokeOpacity)*max(0,strokeOpacity-previous)
                            let next = UInt16(clamping:Int(((previous+step)*65535).rounded()))
                            alpha = UInt16(clamping:Int((Double(next-peak[index])/max(0.00001,1-previous)).rounded()))
                            peak[index] = next
                        }
                        if alpha == 0 || (!buildsPaint && alpha <= peak[index]) { continue }
                        if !buildsPaint { peak[index] = alpha }
                        if isMask {
                            tile.put(SIMD4(0,0,0,mix(maskLevel,originalAlpha,alpha)), at:offset)
                        } else if smudging {
                            var picked = centered
                            if profile.smudgeMode == .smear {
                                let reach = radius*(0.22+smudgeLength*0.95)
                                let samplePosition = CGPoint(x:point.x-heading.dx*reach,y:point.y-heading.dy*reach)
                                let local = source(samplePosition)
                                let weight = Float(smudgeLength*0.79)
                                picked = mixBrushPigment(centered,local,weight)
                            }
                            let mixed = mixBrushPigment(picked,foreground,colorRate)
                            let laid = mixed*Float(alpha)
                            guard laid.w > 0.01 else { continue }
                            let old = SIMD4(Float(base?.channel(offset) ?? 0),Float(base?.channel(offset+1) ?? 0),
                                            Float(base?.channel(offset+2) ?? 0),Float(originalAlpha))
                            let updated: SIMD4<Float>
                            if profile.smudgePreserveAlpha == true {
                                guard originalAlpha > 0 else { continue }
                                let color = laid*(Float(originalAlpha)/laid.w)
                                let amount = laid.w/65535
                                updated = color*amount+old*(1-amount)
                            } else {
                                updated = laid+old*(1-laid.w/65535)
                            }
                            func word(_ index: Int) -> UInt16 { UInt16(clamping:Int(updated[index].rounded())) }
                            tile.put(SIMD4(word(0),word(1),word(2),word(3)),at:offset)
                        } else if water || raised {
                            let previous = SIMD4(Float(base?.channel(offset) ?? 0),Float(base?.channel(offset+1) ?? 0),
                                                 Float(base?.channel(offset+2) ?? 0),Float(originalAlpha))/65535
                            let local = source(point)
                            let picked = centered*0.72+local*0.28
                            let mixRate = Float(brushUnit(value(.mixing))*(water ? wet*0.58 : brushUnit(oil.pickup)))
                            let pigmentLoad = Float(water ? brushUnit(liquid.pigment) : 1)
                            var pigment = foreground*pigmentLoad*(1-mixRate*picked.w)+picked*mixRate
                            if raised {
                                let lighting = ImpastoEngine.shade(at:tipPoint,dab:footprint,pressure:pressure,
                                                                 tilt:dynamics.tiltStrength,paper:paper)
                                pigment = ImpastoEngine.light(pigment,by:lighting)
                            }
                            let lay = pigment*(Float(alpha)/65535)
                            guard lay.w > 0.00001 else { continue }
                            let mode = profile.paintBlend ?? .normal
                            let blended = brushComposite(lay,onto:previous,mode:mode)*65535
                            func word(_ at: Int) -> UInt16 { UInt16(clamping:Int(blended[at].rounded())) }
                            tile.put(SIMD4(word(0),word(1),word(2),word(3)),at:offset)
                        } else if !eraser, let mode = profile.paintBlend, mode != .normal && mode != .pass && mode != .dissolve {
                            let amount = Float(alpha)/65535
                            let laid = foreground * amount
                            let base = SIMD4(Float(base?.channel(offset) ?? 0),Float(base?.channel(offset+1) ?? 0),
                                             Float(base?.channel(offset+2) ?? 0),Float(originalAlpha))/65535
                            let pixel = brushComposite(laid, onto: base, mode: mode)*65535
                            func word(_ i: Int) -> UInt16 { UInt16(clamping:Int(pixel[i].rounded())) }
                            tile.put(SIMD4(word(0),word(1),word(2),word(3)),at:offset)
                        } else {
                            let color = eraser ? SIMD4<UInt16>.zero : SIMD4(ink.x,ink.y,ink.z,65535)
                            tile.put(SIMD4(mix(color.x,base?.channel(offset) ?? 0,alpha),
                                mix(color.y,base?.channel(offset+1) ?? 0,alpha),mix(color.z,base?.channel(offset+2) ?? 0,alpha),
                                mix(color.w,originalAlpha,alpha)),at:offset)
                        }
                        if alphaLock { tile.preserveAlpha(originalAlpha,at:offset) }
                        dirty = true
                    }
                }
                if dirty {
                    if before[key] == nil { before[key] = Snapshot(original) }
                    changed.insert(key)
                    if !buildsPaint || limitsBuildUp { coverage[key] = peak }
                    set(key,value:tile)
                } else if (!buildsPaint || limitsBuildUp) && before[key] != nil { coverage[key] = peak }
            }
        }
    }

    private static func bristles(count: Int) -> [(CGPoint,Double)] {
        (0..<count).map { index in
            let seed = UInt64(index)
            let angle = Double(index)*2.399963
            let radius = sqrt((Double(index)+0.5)/Double(count))*0.79
            let x = cos(angle)*radius, y = sin(angle)*radius
            return (CGPoint(x:x,y:y),0.072+brushNoise(seed &+ 13)*0.15)
        }
    }

    private static func particles(sequence: UInt64, count: Int) -> [(CGPoint,Double)] {
        (0..<count).map { index in
            let seed = sequence &* 283 &+ UInt64(index &* 5)
            let angle = brushNoise(seed &+ 1)*2 * .pi
            let distance = sqrt(brushNoise(seed &+ 2))*0.94
            return (CGPoint(x:cos(angle)*distance,y:sin(angle)*distance),0.025+brushNoise(seed &+ 3)*0.072)
        }
    }

    private func blankTile() -> Tile {
        var tile = Tile(depth: painting.depth)
        if isMask, layer.maskDefault != 0 {
            for index in stride(from: 0, to: tileByteCount, by: 4) {
                tile.put(SIMD4(0, 0, 0, layer.maskDefault), at: index)
            }
        }
        return tile
    }

    private func mix(_ target: UInt16, _ original: UInt16, _ amount: UInt16) -> UInt16 {
        let alpha = UInt32(amount)
        return UInt16((UInt32(target) * alpha + UInt32(original) * (65535 - alpha) + 32767) / 65535)
    }
}
