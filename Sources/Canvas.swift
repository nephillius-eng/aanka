import AppKit
import SwiftUI

final class Workspace: ObservableObject {
    @Published var painting = Painting()
    @Published var pages: [BookPage] = []
    @Published var activePage: UUID?
    @Published var bookURL: URL?
    @Published var bookStructureChanged = false
    @Published var tool = PaintTool.brush
    @Published var tip = BrushTip.ink
    @Published var pigment = Pigment(0x292421)
    @Published var alternate = Pigment(0xFFFFFF)
    @Published private(set) var recentColors = ColorBook.read("recent") ?? []
    @Published private(set) var colorPalettes = ColorPalette.load()
    @Published private var selectedPalette = UserDefaults.standard.string(forKey:"aanka.palettes.active")
        .flatMap { UUID(uuidString:$0) }
    @Published var diameter = BrushTip.ink.diameter { didSet { saveQuickSettings() } }
    @Published var eraserProfile = BrushProfile.standard(.eraser) {
        didSet {
            if eraserProfile != oldValue { storeProfile(eraserProfile, key:Self.eraserKey) }
        }
    }
    @Published var opacity = 1.0 { didSet { saveQuickSettings() } }
    @Published var smoothing = 0.24 { didSet { saveQuickSettings() } }
    @Published var enginePreset: StrokeEngine?
    @Published var brushProfile = BrushProfile() {
        didSet {
            guard brushProfile != oldValue, !switchingProfile else { return }
            storeProfile(brushProfile, key:presetKey)
        }
    }
    private var profiles = BrushProfiles.load()
    private var switchingProfile = false
    private var saveProfiles: DispatchWorkItem?
    @Published var zoom = 1.0
    @Published var mirrored = false
    @Published var brushes = BrushLibrary.load()
    @Published var imported: ImportedBrush?
    @Published var alignmentTarget = AlignmentTarget.selection
    @Published var rulers = true
    @Published var showGuides = true
    @Published var lockGuides = false
    @Published var showGrid = false
    @Published var snap = true
    @Published var snapGuides = true
    @Published var snapGrid = false
    @Published var snapArtwork = true
    @Published var snapAssistants = true
    @Published var assistantStrength = 1.0
    @Published var showAssistants = true
    @Published var editPerspective = false
    @Published var showGeometricRuler = true
    @Published var useGeometricRuler = true
    @Published var editGeometricRuler = false
    @Published var snapSymmetry = true
    @Published var showSymmetry = true
    @Published var editSymmetry = false
    @Published var gridSpacing = 64.0
    @Published var gridSubdivisions = 4
    @Published var visibleArea = CGRect.zero
    @Published var selectionTool = SelectionTool.rectangle
    @Published var selectionMode = SelectionMode.replace
    @Published var selectionTolerance = 0.12
    @Published var selectionMerged = true
    @Published var selectionSquare = false
    @Published var selectionFixed = false
    @Published var selectionWidth = 200
    @Published var selectionHeight = 200
    @Published var showTabletInput = false
    @Published var fillTolerance = 0.10
    @Published var fillSource = FillSource.visible
    @Published var fillContiguous = true
    @Published var gradientKind = GradientKind.linear
    @Published var gradientTransparent = false
    @Published var figureKind = FigureKind.line
    @Published var figureFilled = false
    @Published var figureWeight = 4.0
    @Published var paintToolOpacity = 1.0
    @Published var pickFromLayer = false
    @Published var pickRadius = 0
    @Published var quickMask = false
    @Published var transformMode = TransformMode.free
    @Published var transformOutlineOnly = false
    @Published var transformActive = false
    @Published var transformError = false
    let shortcuts = CommandRegistry()
    weak var canvas: DrawingView?
    var editLettering: ((CGPoint) -> Void)?

    private var presetKey: String {
        if let imported { return "abr/" + imported.id.uuidString }
        if let enginePreset { return "engine/" + enginePreset.rawValue }
        return "tip/" + tip.rawValue
    }

    private static let eraserKey = "engine/" + StrokeEngine.eraser.rawValue
    private let defaultEraserSettings = BrushQuickSettings(diameter:42,opacity:1,smoothing:0.24)

    var brushTitle: String {
        if tool == .eraser { return StrokeEngine.eraser.rawValue }
        return imported?.name ?? enginePreset?.rawValue ?? tip.rawValue
    }

    init() {
        readProfile(default: BrushProfile())
        if let eraser = profiles[Self.eraserKey] { eraserProfile = eraser }
    }

    private func storeProfile(_ profile: BrushProfile, key: String) {
        profiles[key] = profile
        saveProfiles?.cancel()
        let snapshot = profiles
        let pending = DispatchWorkItem { BrushProfiles.save(snapshot) }
        saveProfiles = pending
        DispatchQueue.main.asyncAfter(deadline:.now() + 0.18,execute:pending)
    }

    var eraserSettings: BrushQuickSettings {
        get { eraserProfile.quickSettings.flatMap { $0.valid ? $0 : nil } ?? defaultEraserSettings }
        set { eraserProfile.quickSettings = newValue }
    }

    var activeBrushProfile: BrushProfile {
        get { tool == .eraser ? eraserProfile : brushProfile }
        set {
            if tool == .eraser { eraserProfile = newValue }
            else { brushProfile = newValue }
        }
    }

    var activeOpacity: Double {
        get { tool == .eraser ? eraserSettings.opacity : opacity }
        set {
            if tool == .eraser { eraserSettings.opacity = newValue }
            else { opacity = newValue }
        }
    }

    var activeSmoothing: Double {
        get { tool == .eraser ? eraserSettings.smoothing : smoothing }
        set {
            if tool == .eraser { eraserSettings.smoothing = newValue }
            else { smoothing = newValue }
        }
    }

    private var defaultQuickSettings: BrushQuickSettings {
        BrushQuickSettings(diameter:min(300,max(1,imported?.diameter ?? enginePreset?.defaultSize ?? tip.diameter)),
                           opacity:max(0.01,brushUnit(imported?.presetOpacity ?? 1)),smoothing:0.24)
    }

    private func readProfile(default design: BrushProfile, reset: Bool = false) {
        let profile = reset ? design : profiles[presetKey] ?? design
        let quick = profile.quickSettings.flatMap { $0.valid ? $0 : nil } ?? defaultQuickSettings
        switchingProfile = true
        diameter = quick.diameter
        opacity = quick.opacity
        smoothing = quick.smoothing
        switchingProfile = false
        if reset { brushProfile = profile }
        else {
            switchingProfile = true
            brushProfile = profile
            switchingProfile = false
        }
    }

    private func saveQuickSettings() {
        guard !switchingProfile else { return }
        let settings = BrushQuickSettings(diameter:diameter,opacity:opacity,smoothing:smoothing)
        if settings.valid && brushProfile.quickSettings != settings { brushProfile.quickSettings = settings }
    }

    func resetBrushProfile() {
        if tool == .eraser {
            eraserProfile = .standard(.eraser)
            canvas?.updateCursor()
            return
        }
        readProfile(default:imported?.design ?? enginePreset.map(BrushProfile.standard) ?? BrushProfile(),reset:true)
    }

    var activeDiameter: Double {
        get { tool == .eraser ? eraserSettings.diameter : diameter }
        set {
            if tool == .eraser { eraserSettings.diameter = newValue }
            else { diameter = newValue }
            canvas?.updateCursor()
        }
    }

    func choose(_ tip: BrushTip) {
        self.tip = tip
        imported = nil
        enginePreset = nil
        readProfile(default: BrushProfile())
        if let canvas { canvas.changeTool(.brush) } else { tool = .brush }
    }

    func choose(_ brush: ImportedBrush) {
        imported = brush
        enginePreset = nil
        tip = .ink
        readProfile(default: brush.design ?? BrushProfile())
        if let canvas { canvas.changeTool(.brush) } else { tool = .brush }
    }

    func choose(_ engine: StrokeEngine) {
        if engine == .eraser {
            if let canvas { canvas.changeTool(.eraser) } else { tool = .eraser }
            return
        }
        imported = nil
        tip = .ink
        enginePreset = engine
        readProfile(default: BrushProfile.standard(engine))
        if let canvas { canvas.changeTool(.brush) } else { tool = .brush }
    }

    func sample(for tip: BrushTip) -> BrushSampleRequest {
        let key = "tip/" + tip.rawValue
        if key == presetKey && tool == .brush { return activeBrushSample(detailed:false) }
        let design = profiles[key] ?? BrushProfile()
        let quick = design.quickSettings
        return BrushSampleRequest(id:key,tip:tip,design:design,stamp:nil,size:quick?.diameter ?? tip.diameter,
                                  opacity:quick?.opacity ?? 1,smoothing:quick?.smoothing ?? 0.24,pigment:Pigment(0xFAEFE1),detailed:false)
    }

    func sample(for engine: StrokeEngine) -> BrushSampleRequest {
        let key = "engine/" + engine.rawValue
        if (key == presetKey && tool == .brush) || (engine == .eraser && tool == .eraser) {
            return activeBrushSample(detailed:false)
        }
        let design = profiles[key] ?? .standard(engine)
        let quick = design.quickSettings
        return BrushSampleRequest(id:key,tip:.ink,design:design,stamp:nil,size:quick?.diameter ?? (engine == .eraser ? defaultEraserSettings.diameter : engine.defaultSize),
                                  opacity:quick?.opacity ?? 1,smoothing:quick?.smoothing ?? 0.24,pigment:Pigment(0xFAEFE1),detailed:false)
    }

    func sample(for brush: ImportedBrush) -> BrushSampleRequest {
        let key = "abr/" + brush.id.uuidString
        if key == presetKey && tool == .brush { return activeBrushSample(detailed:false) }
        let design = profiles[key] ?? brush.design ?? BrushProfile()
        let quick = design.quickSettings
        return BrushSampleRequest(id:key,tip:.ink,design:design,stamp:brush,size:quick?.diameter ?? brush.diameter,
                                  opacity:quick?.opacity ?? brush.presetOpacity ?? 1,smoothing:quick?.smoothing ?? 0.24,
                                  pigment:Pigment(0xFAEFE1),detailed:false)
    }

    var liveBrushSample: BrushSampleRequest { activeBrushSample(detailed:true) }

    private func activeBrushSample(detailed: Bool) -> BrushSampleRequest {
        let erasing = tool == .eraser
        return BrushSampleRequest(id:erasing ? Self.eraserKey : presetKey,tip:erasing ? .ink : tip,
                                  design:activeBrushProfile,stamp:erasing ? nil : imported,size:activeDiameter,
                                  opacity:activeOpacity,smoothing:activeSmoothing,
                                  pigment:detailed ? pigment : Pigment(0xFAEFE1),detailed:detailed)
    }

    func rememberColor(_ color: Pigment) {
        let next = ColorBook.inserting(color,into:recentColors)
        guard next != recentColors else { return }
        recentColors = next
        ColorBook.write(next,"recent")
    }

    private var activePaletteIndex: Int { colorPalettes.firstIndex { $0.id == selectedPalette } ?? 0 }
    var activePalette: ColorPalette { colorPalettes[activePaletteIndex] }

    func selectPalette(_ id: UUID) {
        selectedPalette = id
        UserDefaults.standard.set(id.uuidString,forKey:"aanka.palettes.active")
    }

    func addPalette(_ value: ColorPalette) throws {
        guard colorPalettes.count < 128 else { throw DrawingFileError.tooLarge }
        guard value.valid, !colorPalettes.contains(where:{ $0.id == value.id }) else { throw BinaryError.corrupt }
        colorPalettes.append(value)
        ColorPalette.save(colorPalettes)
        selectPalette(value.id)
    }

    func renamePalette(_ name: String) {
        guard !name.isEmpty, name.utf16.count <= 256 else { return }
        colorPalettes[activePaletteIndex].name = name
        ColorPalette.save(colorPalettes)
    }

    func addSwatch(_ color: Pigment) {
        let index = activePaletteIndex
        guard colorPalettes[index].swatches.count < 4096,
              !colorPalettes[index].swatches.contains(where:{ $0.pigment == color }) else { return }
        colorPalettes[index].swatches.append(.init(color))
        ColorPalette.save(colorPalettes)
    }

    func changeSwatch(_ index: Int, in id: UUID, name: String?) {
        guard let palette = colorPalettes.firstIndex(where:{ $0.id == id }),
              colorPalettes[palette].swatches.indices.contains(index) else { return }
        if let name {
            guard name.utf16.count <= 512 else { return }
            colorPalettes[palette].swatches[index].name = name
        } else {
            colorPalettes[palette].swatches.remove(at:index)
        }
        ColorPalette.save(colorPalettes)
    }

    func swapColors() {
        let previous = pigment
        pigment = alternate
        alternate = previous
    }

    func resetColors() {
        pigment = Pigment(0x292421)
        alternate = Pigment(0xFFFFFF)
    }

    func stepSize(_ scale: Double) { activeDiameter = min(300, max(1, (activeDiameter * scale).rounded())) }

    func mirror() {
        mirrored.toggle()
        canvas?.needsDisplay = true
        canvas?.publishViewport()
    }
}

struct CanvasSurface: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context: Context) -> DrawingView { DrawingView(workspace) }
    func updateNSView(_ view: DrawingView, context: Context) {}
}

final class DrawingView: NSView {
    let workspace: Workspace
    let painting: Painting
    private var stroke: BrushStroke?

    var isEditingForRecovery: Bool {
        stroke != nil || transformSession != nil || editingNode != nil || !moving.isEmpty ||
        quickStroke != nil || !penNodes.isEmpty || paintToolDrag != nil ||
        geometricDrag != nil || perspectiveDrag != nil || symmetryDrag != nil || guideDrag != nil
    }
    private var airbrushTimer: Timer?
    private var pan = CGPoint.zero
    private var zoom = 1.0
    private var hasLayout = false
    private var space = false
    private var dragging = false
    private var panStart = CGPoint.zero
    private var mouseStart = CGPoint.zero
    private(set) var tabletInput = TabletInput()
    private var cursorPoint: CGPoint?
    private var cursorArea: NSTrackingArea?
    private var sampling = false
    private var symmetryDrag: (rotating:Bool, ruler:SymmetryRuler)?
    private var geometricStroke: GeometricStroke?
    private var geometricDrag: (index:Int, ruler:GeometricRuler)?
    private var geometricGuides: (ruler:GeometricRuler, width:Int, height:Int, guides:[RulerConstraint])?
    private var perspectiveStroke: PerspectiveStroke?
    private var perspectiveDrag: (index:Int, ruler:PerspectiveRuler)?
    private var fisheyeGrid: (projection:FisheyeProjection, curves:[(axis:Int, path:[CGPoint])])?
    private var guideDrag: CanvasGuide?
    private var guideOriginal: [CanvasGuide]?
    private var moving: [(PaintLayer, CGPoint)] = []
    private var movingBounds: CGRect?
    private var snapTargets: [(CGRect, UUID)] = []
    private var moveStart = CGPoint.zero
    private var smartX: Double?
    private var smartY: Double?
    private var penNodes: [VectorNode] = []
    private weak var penLayer: PaintLayer?
    private enum NodePart { case anchor, incoming, outgoing }
    private var editingNode: (layer: PaintLayer, path: Int, node: Int, part: NodePart, before: [VectorPath])?
    private let rulerWidth = 19.0
    private var selectPoints: [CGPoint] = []
    private var selectHover: CGPoint?
    private var selectOperation = SelectionMode.replace
    private var selectionEdges: [CGPoint] = []
    private var paintToolDrag: (start:CGPoint,end:CGPoint)?
    private var quickStroke: QuickSelectionStroke?
    private var quickBefore: SelectionMask?
    private var transformSession: RasterTransform?
    private var transformGesture: (handle: Int?, start: CGPoint, mapping: TransformMapping)?
    private let ants = CAShapeLayer()
    private let antsBase = CAShapeLayer()

    init(_ workspace: Workspace) {
        self.workspace = workspace
        painting = workspace.painting
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        workspace.canvas = self
        painting.invalidate = { [weak self] keys in self?.invalidate(keys) }
        painting.resetView = { [weak self] in
            self?.discardTransform(restore: false)
            self?.symmetryDrag = nil
            self?.workspace.editSymmetry = false
            self?.geometricDrag = nil
            self?.workspace.editGeometricRuler = false
            self?.workspace.useGeometricRuler = self?.painting.geometricRuler != nil
            self?.perspectiveDrag = nil
            self?.workspace.editPerspective = false
            self?.workspace.quickMask = false
            self?.fit()
        }
        painting.selectionDidChange = { [weak self] in self?.selectionChanged() }
        for shape in [antsBase, ants] {
            shape.fillColor = nil
            shape.lineWidth = 1
            shape.lineJoin = .round
            layer?.addSublayer(shape)
        }
        antsBase.strokeColor = NSColor.black.cgColor
        ants.strokeColor = NSColor.white.cgColor
        ants.lineDashPattern = [4, 4]
        let march = CABasicAnimation(keyPath: "lineDashPhase")
        march.fromValue = 0
        march.toValue = 8
        march.duration = 1
        march.repeatCount = .infinity
        ants.add(march, forKey: "selection")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var paper: CGRect {
        let w = Double(painting.width) * zoom
        let h = Double(painting.height) * zoom
        return CGRect(x: ((bounds.width - w) / 2 + pan.x).rounded(),
                      y: ((bounds.height - h) / 2 + pan.y).rounded(), width: w, height: h)
    }

    override func layout() {
        super.layout()
        if hasLayout { publishViewport() }
        if !hasLayout && bounds.width > 100 && bounds.height > 100 {
            hasLayout = true
            fit()
            window?.makeFirstResponder(self)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        if window == nil { commitStroke() }
    }

    override func updateTrackingAreas() {
        if let cursorArea { removeTrackingArea(cursorArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        cursorArea = area
        super.updateTrackingAreas()
    }

    func fit() {
        guard bounds.width > 80, bounds.height > 80 else { return }
        pan = .zero
        zoom = max(0.04, min((bounds.width - 96) / Double(painting.width),
                              (bounds.height - 96) / Double(painting.height)))
        needsDisplay = true
        let scale = zoom
        DispatchQueue.main.async { [weak workspace] in workspace?.zoom = scale }
        publishViewport()
    }

    func changeZoom(_ factor: Double) { setZoom(zoom * factor) }

    func setZoom(_ amount: Double, around anchor: CGPoint? = nil) {
        let point = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let old = paper
        let position = CGPoint(x: (point.x - old.minX) / zoom, y: (point.y - old.minY) / zoom)
        zoom = min(16, max(0.04, amount))
        pan = CGPoint(x: point.x - position.x * zoom - (bounds.width - Double(painting.width) * zoom) / 2,
                      y: point.y - position.y * zoom - (bounds.height - Double(painting.height) * zoom) / 2)
        workspace.zoom = zoom
        needsDisplay = true
        publishViewport()
    }

    func publishViewport() {
        updateAnts()
        let a = documentPoint(.zero), b = documentPoint(CGPoint(x: bounds.maxX, y: bounds.maxY))
        let area = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        DispatchQueue.main.async { [weak workspace] in
            if workspace?.visibleArea != area { workspace?.visibleArea = area }
        }
    }

    func center(on point: CGPoint) {
        let current = viewPoint(point)
        pan.x += bounds.midX - current.x
        pan.y += bounds.midY - current.y
        needsDisplay = true
        publishViewport()
    }

    private func viewPoint(_ point: CGPoint) -> CGPoint {
        let page = paper
        let x = workspace.mirrored ? Double(painting.width) - point.x : point.x
        return CGPoint(x: page.minX + x * zoom, y: page.minY + point.y * zoom)
    }

    private func invalidate(_ keys: Set<TileKey>?) {
        guard let keys else { needsDisplay = true; return }
        for key in keys { setNeedsDisplay(viewRect(key.rect).insetBy(dx: -2, dy: -2)) }
    }

    private func viewRect(_ rect: CGRect) -> CGRect {
        let page = paper
        let x = workspace.mirrored ? Double(painting.width) - rect.maxX : rect.minX
        return CGRect(x: page.minX + x * zoom, y: page.minY + rect.minY * zoom,
                      width: rect.width * zoom, height: rect.height * zoom)
    }

    private func documentPoint(_ point: CGPoint) -> CGPoint {
        let page = paper
        let x = (point.x - page.minX) / zoom
        return CGPoint(x: workspace.mirrored ? Double(painting.width) - x : x, y: (point.y - page.minY) / zoom)
    }

    override func draw(_ dirtyRect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let page = paper
        context.setFillColor(NSColor(srgbRed: 0.106, green: 0.106, blue: 0.121, alpha: 1).cgColor)
        context.fill(dirtyRect)

        let grid = 19.0
        context.setFillColor(NSColor(srgbRed: 0.25, green: 0.24, blue: 0.27, alpha: 0.56).cgColor)
        let left = max(0, Int(floor(dirtyRect.minX / grid)))
        let top = max(0, Int(floor(dirtyRect.minY / grid)))
        let right = max(left, Int(ceil(dirtyRect.maxX / grid)))
        let bottom = max(top, Int(ceil(dirtyRect.maxY / grid)))
        for row in top...bottom {
            for column in left...right {
                context.fillEllipse(in: CGRect(x: Double(column) * grid + 8, y: Double(row) * grid + 8,
                                               width: 1.55, height: 1.55))
            }
        }

        let intersection = dirtyRect.intersection(page)
        if dirtyRect.intersects(page.insetBy(dx: -18, dy: -20)) {
            context.saveGState()
            if !page.contains(dirtyRect) {
                context.setShadow(offset: CGSize(width: 0, height: 7), blur: 18,
                                  color: NSColor.black.withAlphaComponent(0.53).cgColor)
            }
            context.setFillColor(NSColor.white.cgColor)
            context.fill(page)
            context.restoreGState()
        }

        if !intersection.isNull && !intersection.isEmpty {
            // A tile edge can move by a device pixel when the display rect is snapped.
            let visible = intersection.insetBy(dx: -1, dy: -1).intersection(page)
            let start = documentPoint(visible.origin)
            let end = documentPoint(CGPoint(x: visible.maxX.nextDown, y: visible.maxY.nextDown))
            let x0 = max(0, Int(min(start.x, end.x)) / tileSize)
            let y0 = max(0, Int(start.y) / tileSize)
            let x1 = min((painting.width - 1) / tileSize, Int(max(start.x, end.x)) / tileSize)
            let y1 = min((painting.height - 1) / tileSize, Int(end.y) / tileSize)
            context.saveGState()
            context.clip(to: page)
            context.interpolationQuality = .none
            if x0 <= x1 && y0 <= y1 {
                drawTiles(columns: x0...x1, rows: y0...y1, into: context)
            }
            context.restoreGState()
        }

        drawOverlays(in: context)
        if let cursorPoint, page.contains(cursorPoint), !dragging, !sampling, !space,
           workspace.tool == .brush || workspace.tool == .eraser {
            let radius = max(3, workspace.activeDiameter * zoom / 2)
            let ring = CGRect(x: cursorPoint.x - radius, y: cursorPoint.y - radius, width: radius * 2, height: radius * 2)
            context.setLineWidth(2.4)
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
            context.strokeEllipse(in: ring)
            context.setLineWidth(1.05)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.85).cgColor)
            context.strokeEllipse(in: ring)
        }
    }

    private func drawOverlays(in context: CGContext) {
        let page = paper
        if workspace.quickMask { drawQuickMask(in: context) }
        if let drag = paintToolDrag { drawPaintTool(drag,in:context) }
        if workspace.showGrid {
            context.saveGState()
            context.clip(to: page)
            let interval = workspace.gridSpacing / Double(workspace.gridSubdivisions)
            if interval * zoom >= 4 {
                for (vertical, limit) in [(true, painting.width), (false, painting.height)] {
                    for index in 0...Int(Double(limit) / interval) {
                        let standard = index.isMultiple(of: workspace.gridSubdivisions)
                        drawLine(vertical: vertical, position: Double(index) * interval, context: context,
                                 color: NSColor.systemBlue.withAlphaComponent(standard ? 0.44 : 0.2), page: page)
                    }
                }
            }
            context.restoreGState()
        }
        if workspace.showGuides {
            for guide in painting.guides where guide.id != guideDrag?.id {
                drawLine(vertical: guide.vertical, position: guide.position, context: context, color: .systemCyan, page: page)
            }
            if let guideDrag {
                drawLine(vertical: guideDrag.vertical, position: guideDrag.position, context: context, color: .systemCyan, page: page)
            }
        }
        let visibleRuler = painting.allowsRuler()
        if workspace.showAssistants && (visibleRuler || workspace.editPerspective) { drawPerspective(in:context) }
        if workspace.showSymmetry && (visibleRuler || workspace.editSymmetry) { drawSymmetry(in:context) }
        if workspace.showGeometricRuler && (visibleRuler || workspace.editGeometricRuler) { drawGeometricRuler(in:context) }
        if let smartX { drawLine(vertical: true, position: smartX, context: context, color: .magenta, page: page) }
        if let smartY { drawLine(vertical: false, position: smartY, context: context, color: .magenta, page: page) }
        if workspace.tool == .pen || workspace.tool == .nodes { drawVectorTool(in: context) }
        if !selectPoints.isEmpty { drawSelectionPreview(in: context) }
        if let transformSession { drawTransform(transformSession.current, in: context) }
        if workspace.rulers { drawRulers(in: context) }
    }

    private func drawLine(vertical: Bool, position: Double, context: CGContext, color: NSColor, page: CGRect) {
        let point = viewPoint(CGPoint(x: position, y: position))
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(0.75)
        context.move(to: vertical ? CGPoint(x: point.x, y: page.minY) : CGPoint(x: page.minX, y: point.y))
        context.addLine(to: vertical ? CGPoint(x: point.x, y: page.maxY) : CGPoint(x: page.maxX, y: point.y))
        context.strokePath()
    }

    private func drawRulers(in context: CGContext) {
        let color = NSColor(srgbRed: 0.14, green: 0.145, blue: 0.155, alpha: 1)
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: rulerWidth))
        context.fill(CGRect(x: 0, y: 0, width: rulerWidth, height: bounds.height))
        let step = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000].first { Double($0) * zoom >= 44 } ?? 2000
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: NSColor(white: 0.7, alpha: 1)]
        context.setStrokeColor(NSColor(white: 0.46, alpha: 1).cgColor)
        context.setLineWidth(0.6)
        for (vertical, end) in [(false, painting.width), (true, painting.height)] {
            let tick = Double(step) / 5
            for index in 0...Int(Double(end) / tick) {
                let point = viewPoint(CGPoint(x: Double(index) * tick, y: Double(index) * tick))
                let coordinate = vertical ? point.y : point.x
                let dimension = vertical ? bounds.height : bounds.width
                guard coordinate >= rulerWidth && coordinate <= dimension else { continue }
                let major = index.isMultiple(of: 5)
                let inset = major ? 7.0 : 3.0
                context.move(to: vertical ? CGPoint(x: rulerWidth - inset, y: coordinate) : CGPoint(x: coordinate, y: rulerWidth - inset))
                context.addLine(to: vertical ? CGPoint(x: rulerWidth, y: coordinate) : CGPoint(x: coordinate, y: rulerWidth))
                context.strokePath()
                if major {
                    let label = String(index / 5 * step) as NSString
                    if vertical {
                        context.saveGState()
                        context.translateBy(x: 10, y: coordinate - 2)
                        context.rotate(by: -.pi / 2)
                        label.draw(at: .zero, withAttributes: attributes)
                        context.restoreGState()
                    } else {
                        label.draw(at: CGPoint(x: coordinate + 2, y: 1), withAttributes: attributes)
                    }
                }
            }
        }
        context.setStrokeColor(NSColor(white: 0.25, alpha: 1).cgColor)
        context.stroke(CGRect(x: 0, y: 0, width: bounds.width, height: rulerWidth))
        context.stroke(CGRect(x: 0, y: 0, width: rulerWidth, height: bounds.height))
    }

    private func drawVectorTool(in context: CGContext) {
        guard let layer = workspace.tool == .pen ? penLayer : painting.activeLayer, layer.kind == .vector else { return }
        let offset = painting.absoluteOffset(layer)
        let paths = workspace.tool == .pen ? [VectorPath(nodes: penNodes)] : layer.paths
        for path in paths {
            context.saveGState()
            let origin = viewPoint(offset)
            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: workspace.mirrored ? -zoom : zoom, y: zoom)
            context.setStrokeColor(NSColor.systemOrange.cgColor)
            context.setLineWidth(1 / zoom)
            context.addPath(path.shape)
            context.strokePath()
            for node in path.nodes {
                for handle in [node.incoming, node.outgoing].compactMap({ $0 }) {
                    context.move(to: node.point)
                    context.addLine(to: handle)
                    context.strokePath()
                    context.strokeEllipse(in: CGRect(x: handle.x - 3 / zoom, y: handle.y - 3 / zoom, width: 6 / zoom, height: 6 / zoom))
                }
                context.setFillColor(NSColor.white.cgColor)
                let anchor = CGRect(x: node.point.x - 3 / zoom, y: node.point.y - 3 / zoom, width: 6 / zoom, height: 6 / zoom)
                context.fill(anchor)
                context.stroke(anchor)
            }
            context.restoreGState()
        }
    }

    private func drawTiles(columns: ClosedRange<Int>, rows: ClosedRange<Int>, into context: CGContext) {
        let tiles = rows.flatMap { row in
            columns.compactMap { column -> (CGImage, CGRect)? in
                let key = TileKey(x: column, y: row)
                return painting.image(for: key).map { ($0, key.rect) }
            }
        }
        guard let first = tiles.first else { return }
        let area = tiles.dropFirst().reduce(first.1) { $0.union($1.1) }
        if tiles.count > 1 {
            // Composite at document resolution first so neighboring tiles share the same display transform.
            let scale = min(1, max(zoom * (window?.backingScaleFactor ?? 1), 0.125))
            let width = max(1, Int((area.width * scale).rounded()))
            let height = max(1, Int((area.height * scale).rounded()))
            if let buffer = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: paintSpace, bitmapInfo: rasterInfo.rawValue) {
                let sx = Double(width) / area.width, sy = Double(height) / area.height
                buffer.interpolationQuality = .none
                buffer.setAllowsAntialiasing(false)
                for (tile, rect) in tiles {
                    let x = ((rect.minX - area.minX) * sx).rounded()
                    let y = ((area.maxY - rect.maxY) * sy).rounded()
                    let right = ((rect.maxX - area.minX) * sx).rounded()
                    let top = ((area.maxY - rect.minY) * sy).rounded()
                    buffer.draw(tile, in: CGRect(x: x, y: y, width: right - x, height: top - y))
                }
                if let image = buffer.makeImage() {
                    drawImage(image, at: viewRect(area), into: context)
                    return
                }
            }
        }
        for (image, rect) in tiles { drawImage(image, at: viewRect(rect), into: context) }
    }

    private func drawImage(_ image: CGImage, at rect: CGRect, into context: CGContext) {
        context.saveGState()
        context.translateBy(x: workspace.mirrored ? rect.maxX : rect.minX, y: rect.maxY)
        context.scaleBy(x: workspace.mirrored ? -1 : 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func cursorBounds(_ point: CGPoint) -> CGRect {
        let radius = max(5, workspace.activeDiameter * zoom / 2 + 4)
        return CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    }

    private func moveCursor(to value: CGPoint?) {
        if let cursorPoint { setNeedsDisplay(cursorBounds(cursorPoint)) }
        cursorPoint = value
        if let value { setNeedsDisplay(cursorBounds(value)) }
    }

    func updateCursor() {
        needsDisplay = true
        setCursor()
    }

    private func setCursor() {
        guard cursorPoint != nil else { return }
        if dragging { NSCursor.closedHand.set() }
        else if space || workspace.tool == .hand { NSCursor.openHand.set() }
        else if workspace.tool == .text { NSCursor.iBeam.set() }
        else { NSCursor.crosshair.set() }
    }

    private func location(_ event: NSEvent) -> CGPoint {
        let point = event.locationInWindow
        if event.window == nil, let window { return convert(window.convertPoint(fromScreen:point), from:nil) }
        return convert(point, from:nil)
    }
    override func mouseMoved(with event: NSEvent) {
        let point = location(event)
        moveCursor(to: point); setCursor()
        if workspace.tool == .select && workspace.selectionTool == .polygon && !selectPoints.isEmpty {
            selectHover = documentPoint(point); needsDisplay = true
        }
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { moveCursor(to: nil); NSCursor.arrow.set() }

    func tabletProximityChanged(_ event: NSEvent) {
        tabletInput.proximity(device:event.deviceID, enters:event.isEnteringProximity, tool:event.pointingDeviceType)
        if !event.isEnteringProximity && tabletInput.contactDevice == event.deviceID {
            commitStroke()
            moveCursor(to:nil)
        }
    }

    func resetTabletReadings() { tabletInput.resetReadings() }

    func tabletPointReceived(_ event: NSEvent) {
        let point = location(event)
        guard bounds.contains(point) || tabletInput.contactDevice == event.deviceID else { return }
        if bounds.contains(point) { moveCursor(to:point) }
        handleTabletPoint(tabletPoint(event, at:point))
    }

    private func handleTabletPoint(_ point: TabletPoint) {
        tabletInput.observe(point)
        guard point.device == tabletInput.contactDevice else { return }
        if point.sample.pressure == 0, tabletInput.lastContact != nil { commitStroke() }
        else if let sample = tabletInput.advance(point) { advanceStroke(sample) }
    }

    private func tabletPoint(_ event: NSEvent, at point: CGPoint) -> TabletPoint {
        TabletPoint(device:event.deviceID, point:documentPoint(point), pressure:Double(event.pressure),
                    tilt:CGVector(dx:workspace.mirrored ? -event.tilt.x : event.tilt.x, dy:event.tilt.y),
                    time:event.timestamp)
    }

    private func mouseSample(_ event: NSEvent, at point: CGPoint) -> PenSample {
        PenSample(point:documentPoint(point), pressure:1, time:event.timestamp)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = location(event)
        moveCursor(to: point)
        if space || workspace.tool == .hand { beginPan(point); return }
        if workspace.editGeometricRuler && workspace.showGeometricRuler && painting.geometricRuler != nil,
           !workspace.rulers || (point.x >= rulerWidth && point.y >= rulerWidth) {
            beginGeometricEdit(at:point)
            return
        }
        if workspace.editSymmetry && workspace.showSymmetry && painting.symmetry != nil,
           !workspace.rulers || (point.x >= rulerWidth && point.y >= rulerWidth) {
            beginSymmetryEdit(at:point)
            return
        }
        if workspace.editPerspective && workspace.showAssistants && painting.perspective != nil,
           !workspace.rulers || (point.x >= rulerWidth && point.y >= rulerWidth) {
            beginPerspectiveEdit(at:point)
            return
        }
        if beginGuide(at: point) { return }
        if workspace.tool == .transform { beginTransformGesture(at: point, event: event); return }
        if workspace.tool == .select { beginSelection(at: point, event: event); return }
        if workspace.quickMask && paper.contains(point) && [.brush,.eraser].contains(workspace.tool) {
            beginQuickStroke(at: point); return
        }
        if workspace.tool == .move, paper.contains(point) { beginMove(at: point); return }
        if paper.contains(point), workspace.tool == .pen { addPenPoint(at: point, closeOnStart: event.clickCount > 1); return }
        if paper.contains(point), workspace.tool == .text {
            workspace.editLettering?(documentPoint(point))
            return
        }
        if paper.contains(point), workspace.tool == .nodes { beginNodeEdit(at: point); return }
        if event.modifierFlags.contains(.option) || workspace.tool == .picker {
            sampling = true
            pick(point)
            return
        }
        if [.fill,.gradient,.figure].contains(workspace.tool) {
            guard paper.contains(point), canUseRasterPaintTool else { return }
            let document = documentPoint(point)
            if workspace.tool == .fill {
                if let region = painting.selectionFromColor(at:document,tolerance:workspace.fillTolerance,
                    contiguous:workspace.fillContiguous,merged:workspace.fillSource == .visible,
                    references:workspace.fillSource == .reference) {
                    painting.fill(region,color:workspace.pigment,opacity:workspace.paintToolOpacity)
                    workspace.rememberColor(workspace.pigment)
                }
            } else {
                paintToolDrag = (document,document)
                needsDisplay = true
            }
            return
        }
        guard paper.contains(point), let layer = painting.activeLayer, painting.editable(layer),
              layer.kind == .raster || painting.paintingMask else { return }
        if stroke != nil { commitStroke() }
        let contact = event.subtype == .tabletPoint ? tabletPoint(event, at:point) :
            tabletInput.associatedPoint(at:documentPoint(point), time:event.timestamp, tolerance:2 / zoom)
        let physicalEraser = contact.map { tabletInput.begin($0) } ?? false
        let erasing = workspace.tool == .eraser || physicalEraser
        let settings = BrushSettings(tip:erasing ? .ink : workspace.tip, pigment:workspace.pigment,
            diameter:erasing ? workspace.eraserSettings.diameter : workspace.activeDiameter,
            opacity:erasing ? workspace.eraserSettings.opacity : workspace.activeOpacity,
            smoothing:erasing ? workspace.eraserSettings.smoothing : workspace.activeSmoothing, erasing:erasing,
            stamp:erasing ? nil : workspace.imported,
            profile:erasing ? workspace.eraserProfile : workspace.activeBrushProfile)
        var first = contact?.sample ?? mouseSample(event, at:point)
        let canSnapRuler = painting.allowsRuler(on:layer,near:first.point)
        if canSnapRuler && workspace.snapAssistants && workspace.assistantStrength > 0 {
            if workspace.useGeometricRuler, let ruler = painting.geometricRuler {
                geometricStroke = GeometricStroke(ruler:ruler,start:first.point,threshold:5 / zoom,
                                                  strength:workspace.assistantStrength)
                first = geometricStroke?.project(first) ?? first
                needsDisplay = true
            } else if let ruler = painting.perspective {
                perspectiveStroke = PerspectiveStroke(ruler:ruler, origin:first.point, threshold:5 / zoom,
                                                      strength:workspace.assistantStrength)
            }
        }
        let symmetry = canSnapRuler && workspace.snapAssistants && workspace.snapSymmetry ? painting.symmetry : nil
        stroke = BrushStroke(painting:painting, layer:layer, settings:settings, start:first, symmetry:symmetry)
        if stroke?.usesMediaTimer == true {
            airbrushTimer?.invalidate()
            let timer = Timer(timeInterval: 1.0/30, repeats: true) { [weak self] _ in
                self?.stroke?.tickWetMedia(at: ProcessInfo.processInfo.systemUptime)
            }
            airbrushTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = location(event)
        moveCursor(to: point)
        if dragging { dragPan(point); return }
        if sampling { pick(point); return }
        if paintToolDrag != nil {
            paintToolDrag?.end = documentPoint(point)
            needsDisplay = true
            return
        }
        if geometricDrag != nil { moveGeometricHandle(to:point); return }
        if symmetryDrag != nil { moveSymmetryHandle(to:point); return }
        if perspectiveDrag != nil { movePerspectivePoint(to:point); return }
        if guideDrag != nil { updateGuide(at: point); return }
        if transformGesture != nil { updateTransform(at: point, modifiers: event.modifierFlags); return }
        if !selectPoints.isEmpty && workspace.tool == .select { updateSelection(at: point); return }
        if quickStroke != nil { updateQuickStroke(at: point); return }
        if !moving.isEmpty { updateMove(at: point, snap: !event.modifierFlags.contains(.control)); return }
        if editingNode != nil { updateNode(at: point); return }
        if workspace.tool == .pen, !penNodes.isEmpty { updatePenHandle(at: point); return }
        guard stroke != nil else { return }
        if event.subtype == .tabletPoint {
            handleTabletPoint(tabletPoint(event, at:point))
        } else if tabletInput.contactDevice == nil {
            advanceStroke(mouseSample(event, at:point))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let drag = paintToolDrag {
            paintToolDrag = nil
            let end = documentPoint(location(event))
            if hypot(end.x-drag.start.x,end.y-drag.start.y)>0.25 {
                if workspace.tool == .gradient {
                    painting.paintGradient(workspace.gradientKind,from:drag.start,to:end,foreground:workspace.pigment,
                        background:workspace.gradientTransparent ? nil : workspace.alternate,opacity:workspace.paintToolOpacity)
                } else {
                    painting.paintFigure(workspace.figureKind,from:drag.start,to:end,weight:workspace.figureWeight,
                        filled:workspace.figureFilled,color:workspace.pigment,opacity:workspace.paintToolOpacity)
                }
                workspace.rememberColor(workspace.pigment)
            }
            needsDisplay = true
            return
        }
        if geometricDrag != nil {
            moveGeometricHandle(to:location(event))
            if let ruler = geometricDrag?.ruler { painting.setGeometricRuler(ruler,action:"Adjust Geometric Ruler") }
            geometricDrag = nil
            needsDisplay = true
            return
        }
        if let drag = symmetryDrag {
            moveSymmetryHandle(to:location(event))
            if let edited = symmetryDrag?.ruler {
                painting.setSymmetry(edited, action:drag.rotating ? "Rotate Symmetry Ruler" : "Move Symmetry Ruler")
            }
            symmetryDrag = nil
            needsDisplay = true
            return
        }
        if perspectiveDrag != nil {
            movePerspectivePoint(to:location(event))
            if let edited = perspectiveDrag?.ruler {
                let action = edited.fisheye == nil ? "Move Vanishing Point" : "Adjust Fisheye Lens"
                painting.setPerspective(edited,action:action)
            }
            perspectiveDrag = nil
            needsDisplay = true
            return
        }
        if guideDrag != nil { endGuide(at: location(event)) }
        if transformGesture != nil {
            updateTransform(at: location(event), modifiers: event.modifierFlags)
            transformGesture = nil
            workspace.transformError = transformSession?.preview() == false
        }
        if workspace.tool == .select && [.rectangle,.ellipse,.lasso,.magnetic].contains(workspace.selectionTool),
           !selectPoints.isEmpty { updateSelection(at: location(event)); finishSelection() }
        if quickStroke != nil { updateQuickStroke(at: location(event)); endQuickStroke() }
        if !moving.isEmpty { endMove() }
        if editingNode != nil { endNodeEdit() }
        if stroke != nil {
            if event.subtype == .tabletPoint {
                let point = tabletPoint(event, at:location(event))
                guard tabletInput.contactDevice == nil || tabletInput.contactDevice == point.device else { return }
                _ = tabletInput.advance(point)
            } else if tabletInput.contactDevice == nil {
                advanceStroke(mouseSample(event, at:location(event)), final:true)
            }
            commitStroke()
        }
        dragging = false
        sampling = false
        setCursor()
    }

    func commitStroke() {
        airbrushTimer?.invalidate()
        airbrushTimer = nil
        if let last = tabletInput.lastContact, stroke?.isAirbrush == false {
            advanceStroke(last, final:true)
        }
        if let pigment = stroke?.usedForeground { workspace.rememberColor(pigment) }
        stroke?.finish()
        stroke = nil
        if geometricStroke != nil || geometricDrag != nil {
            geometricStroke = nil
            geometricDrag = nil
            needsDisplay = true
        }
        if perspectiveStroke != nil { perspectiveStroke = nil; needsDisplay = true }
        if perspectiveDrag != nil { perspectiveDrag = nil; needsDisplay = true }
        if symmetryDrag != nil { symmetryDrag = nil; needsDisplay = true }
        if paintToolDrag != nil { paintToolDrag = nil; needsDisplay = true }
        tabletInput.end()
    }

    private var canUseRasterPaintTool: Bool {
        guard let layer = painting.activeLayer else { return false }
        return layer.kind == .raster && painting.editable(layer) && !painting.paintingMask && !workspace.quickMask
    }

    private func drawPaintTool(_ drag: (start:CGPoint,end:CGPoint),in context: CGContext) {
        context.saveGState()
        context.clip(to:paper)
        let start = viewPoint(drag.start), end = viewPoint(drag.end)
        if workspace.tool == .figure {
            let shape = workspace.figureKind.shape(from:start,to:end,width:workspace.figureWeight*zoom,
                                                   filled:workspace.figureFilled)
            context.setFillColor(workspace.pigment.color.withAlphaComponent(workspace.paintToolOpacity).cgColor)
            context.addPath(shape)
            context.fillPath()
        } else {
            context.setStrokeColor(NSColor.systemOrange.cgColor)
            context.setLineWidth(1.5)
            context.beginPath()
            context.move(to:start)
            context.addLine(to:end)
            context.strokePath()
            for point in [start,end] {
                context.strokeEllipse(in:CGRect(x:point.x-3,y:point.y-3,width:6,height:6))
            }
        }
        context.restoreGState()
    }

    private func pick(_ point: CGPoint) {
        let layer = workspace.pickFromLayer ? painting.activeLayer : nil
        if workspace.pickFromLayer && layer == nil { return }
        if let color = painting.sample(at:documentPoint(point),radius:workspace.pickRadius,source:layer) {
            workspace.pigment = color
        }
    }

    private func beginPan(_ point: CGPoint) {
        dragging = true
        panStart = pan
        mouseStart = point
        setCursor()
    }

    private func dragPan(_ point: CGPoint) {
        pan = CGPoint(x: panStart.x + point.x - mouseStart.x, y: panStart.y + point.y - mouseStart.y)
        needsDisplay = true
        publishViewport()
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { beginPan(location(event)) }
    }
    override func otherMouseDragged(with event: NSEvent) {
        if dragging { dragPan(location(event)) }
    }
    override func otherMouseUp(with event: NSEvent) { dragging = false; setCursor() }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.intersection([.control, .command, .option]).isEmpty && event.hasPreciseScrollingDeltas {
            pan.x += event.scrollingDeltaX
            pan.y += event.scrollingDeltaY
            needsDisplay = true
            publishViewport()
        } else {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 12 : event.scrollingDeltaY
            setZoom(zoom * exp(max(-5, min(5, delta)) * 0.12), around: location(event))
        }
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * max(0.1, 1 + event.magnification), around: location(event))
    }

    override func keyDown(with event: NSEvent) {
        if workspace.shortcuts.matches(.temporaryHand, event: event) {
            space = true
            updateCursor()
            return
        }
        if event.keyCode == 53 {
            if paintToolDrag != nil { paintToolDrag = nil; needsDisplay = true; return }
            if workspace.editGeometricRuler {
                geometricDrag = nil
                workspace.editGeometricRuler = false
                needsDisplay = true
                return
            }
            if workspace.editSymmetry {
                symmetryDrag = nil
                workspace.editSymmetry = false
                needsDisplay = true
                return
            }
            if workspace.editPerspective {
                perspectiveDrag = nil
                workspace.editPerspective = false
                needsDisplay = true
                return
            }
            if transformSession != nil { discardTransform(); return }
            if !selectPoints.isEmpty { selectPoints.removeAll(); selectHover = nil; needsDisplay = true; return }
            if workspace.quickMask { toggleQuickMask(); return }
            penNodes.removeAll()
            penLayer = nil
            needsDisplay = true
            return
        }
        if event.keyCode == 36 && transformSession != nil { applyTransform(); return }
        if event.keyCode == 36 && workspace.tool == .select { finishSelection(); return }
        if [51, 117].contains(event.keyCode), painting.selection != nil { painting.deleteSelectedPixels(); return }
        if event.keyCode == 36 && workspace.tool == .pen { finishPath(closed: false); return }
        if let command = workspace.shortcuts.canvasCommand(for: event) {
            switch command {
            case .brush: changeTool(.brush)
            case .eraser: changeTool(.eraser)
            case .picker: changeTool(.picker)
            case .hand: changeTool(.hand)
            case .move: changeTool(.move)
            case .pen: changeTool(.pen)
            case .nodes: changeTool(.nodes)
            case .text: changeTool(.text)
            case .fill: changeTool(.fill)
            case .gradient: changeTool(.gradient)
            case .figure: changeTool(.figure)
            case .select: changeTool(.select)
            case .quickMask: toggleQuickMask()
            case .mirror: workspace.mirror()
            case .swap: workspace.swapColors()
            case .resetColor: workspace.resetColors()
            case .sizeDown: workspace.stepSize(0.8)
            case .sizeUp: workspace.stepSize(1.25)
            default: break
            }
            updateCursor()
            return
        }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let value = event.charactersIgnoringModifiers.flatMap(Int.init), (0...9).contains(value) {
            workspace.activeOpacity = value == 0 ? 1 : Double(value) / 10
        } else { super.keyDown(with: event) }
    }

    func changeTool(_ tool: PaintTool) {
        paintToolDrag = nil
        if stroke != nil { commitStroke() }
        if tool != .transform { discardTransform() }
        if tool != .select { selectPoints.removeAll(); selectHover = nil }
        if tool != .pen && workspace.tool == .pen { finishPath(closed: false) }
        workspace.tool = tool
        if tool == .transform { startTransform() }
        updateCursor()
    }

    func setSelectionTool(_ tool: SelectionTool) {
        selectPoints.removeAll()
        selectHover = nil
        workspace.selectionTool = tool
        needsDisplay = true
    }

    func toggleQuickMask() {
        if quickStroke != nil { endQuickStroke() }
        discardTransform()
        workspace.quickMask.toggle()
        if workspace.quickMask { changeTool(.brush) }
        selectionChanged()
        needsDisplay = true
    }

    private func selectionChanged() {
        if workspace.quickMask || transformSession != nil { selectionEdges.removeAll() }
        else { selectionEdges = painting.selection?.outlineSegments() ?? [] }
        updateAnts()
        needsDisplay = true
    }

    private func updateAnts() {
        let path = CGMutablePath()
        if !workspace.quickMask && transformSession == nil {
            let ruler = workspace.rulers ? rulerWidth : 0
            let clip = CGRect(x: ruler, y: ruler, width: max(0, bounds.width-ruler), height: max(0, bounds.height-ruler))
            func layerPoint(_ p: CGPoint) -> CGPoint {
                CGPoint(x: p.x, y: layer?.isGeometryFlipped == true ? p.y : bounds.height - p.y)
            }
            for index in stride(from: 0, to: selectionEdges.count, by: 2) {
                let first = viewPoint(selectionEdges[index]), last = viewPoint(selectionEdges[index+1])
                if first.x == last.x {
                    guard first.x >= clip.minX, first.x <= clip.maxX else { continue }
                    let start = max(clip.minY,min(first.y,last.y)), end = min(clip.maxY,max(first.y,last.y))
                    if start >= end { continue }
                    path.move(to: layerPoint(CGPoint(x: first.x,y:start)))
                    path.addLine(to: layerPoint(CGPoint(x:first.x,y:end)))
                } else {
                    guard first.y >= clip.minY, first.y <= clip.maxY else { continue }
                    let start = max(clip.minX,min(first.x,last.x)), end = min(clip.maxX,max(first.x,last.x))
                    if start >= end { continue }
                    path.move(to: layerPoint(CGPoint(x:start,y:first.y)))
                    path.addLine(to: layerPoint(CGPoint(x:end,y:first.y)))
                }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [antsBase, ants] { shape.frame = bounds; shape.path = path }
        CATransaction.commit()
    }

    private func beginSelection(at point: CGPoint, event: NSEvent) {
        guard paper.contains(point) else { return }
        let p = documentPoint(point)
        if selectPoints.isEmpty { selectOperation = workspace.selectionMode.using(event.modifierFlags) }
        switch workspace.selectionTool {
        case .wand, .color:
            guard let mask = painting.selectionFromColor(at: p, tolerance: workspace.selectionTolerance,
                contiguous: workspace.selectionTool == .wand, merged: workspace.selectionMerged) else { return }
            mergeSelection(mask, title: workspace.selectionTool.rawValue)
        case .polygon:
            if let first = selectPoints.first, selectPoints.count >= 3,
               hypot(first.x-p.x, first.y-p.y)*zoom < 7 || event.clickCount >= 2 {
                finishSelection()
            } else { selectPoints.append(p); selectHover = p; needsDisplay = true }
        default:
            selectPoints = [p]
            selectHover = p
            if workspace.selectionFixed && [.rectangle,.ellipse].contains(workspace.selectionTool) {
                updateSelection(at: point); finishSelection()
            } else { needsDisplay = true }
        }
    }

    private func updateSelection(at point: CGPoint) {
        guard let start = selectPoints.first else { return }
        var p = documentPoint(point)
        switch workspace.selectionTool {
        case .rectangle,.ellipse:
            let dx = p.x-start.x, dy = p.y-start.y
            if workspace.selectionFixed {
                p = CGPoint(x: start.x + Double(max(1,min(8192,workspace.selectionWidth))),
                            y: start.y + Double(max(1,min(8192,workspace.selectionHeight))))
            } else if workspace.selectionSquare {
                let size = max(abs(dx),abs(dy))
                p = CGPoint(x:start.x+(dx<0 ? -size:size),y:start.y+(dy<0 ? -size:size))
            }
            selectHover = p
        case .lasso,.magnetic:
            guard let last = selectPoints.last, hypot(p.x-last.x,p.y-last.y)*zoom >= 1.5 else { return }
            if workspace.selectionTool == .magnetic { p = magneticPoint(p) }
            selectPoints.append(p)
        default: break
        }
        needsDisplay = true
    }

    private func magneticPoint(_ guess: CGPoint) -> CGPoint {
        let radius = max(2,min(14,Int(7/zoom)))
        let gx = Int(guess.x.rounded()), gy = Int(guess.y.rounded())
        var best = 8.0
        var answer = guess
        func light(_ x: Int,_ y: Int) -> Double {
            let address = tileAddress(x,y)
            guard let tile = painting.renderedTile(address.key) else { return 65535 }
            let i = address.index
            let red = Double(tile.channel(i)) * 0.2126
            let green = Double(tile.channel(i+1)) * 0.7152
            let blue = Double(tile.channel(i+2)) * 0.0722
            return red + green + blue + 65535 - Double(tile.channel(i+3))
        }
        for y in (gy-radius)...(gy+radius) {
            for x in (gx-radius)...(gx+radius) {
                guard x >= 1, y >= 1, x < painting.width-1, y < painting.height-1 else { continue }
                let gradient = hypot(light(x+1,y)-light(x-1,y),light(x,y+1)-light(x,y-1))/500
                let score = gradient - hypot(Double(x-gx), Double(y-gy))*1.8
                if score > best { best = score; answer = CGPoint(x:x,y:y) }
            }
        }
        return answer
    }

    private func selectionPath(preview: Bool) -> CGPath? {
        guard let first = selectPoints.first else { return nil }
        if [.rectangle,.ellipse].contains(workspace.selectionTool), let last = selectHover {
            let rect = CGRect(x: min(first.x,last.x),y: min(first.y,last.y),
                              width: abs(first.x-last.x),height: abs(first.y-last.y))
            guard rect.width > 0, rect.height > 0 else { return nil }
            return workspace.selectionTool == .ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
        }
        let path = CGMutablePath()
        path.move(to: first)
        for point in selectPoints.dropFirst() { path.addLine(to: point) }
        if preview && workspace.selectionTool == .polygon, let hover = selectHover { path.addLine(to: hover) }
        else if !preview { guard selectPoints.count >= 3 else { return nil }; path.closeSubpath() }
        return path
    }

    func finishSelection() {
        if let path = selectionPath(preview: false) {
            let mask = SelectionMask.shape(path, width: painting.width, height: painting.height)
            mergeSelection(mask, title: workspace.selectionTool.rawValue)
        }
        selectPoints.removeAll(); selectHover = nil
        needsDisplay = true
    }

    private func mergeSelection(_ mask: SelectionMask, title: String) {
        let existing = painting.selection ?? SelectionMask(width: painting.width, height: painting.height)
        painting.setSelection(existing.merged(with: mask, mode: selectOperation), action: title)
    }

    private func drawSelectionPreview(in context: CGContext) {
        guard let path = selectionPath(preview: true) else { return }
        let origin = viewPoint(.zero)
        var transform = CGAffineTransform(a: workspace.mirrored ? -zoom : zoom,b:0,c:0,d:zoom,tx:origin.x,ty:origin.y)
        guard let screen = path.copy(using: &transform) else { return }
        context.saveGState()
        context.clip(to: paper)
        context.setLineWidth(1)
        context.setStrokeColor(NSColor.black.cgColor)
        context.addPath(screen); context.strokePath()
        context.setLineDash(phase: 0,lengths:[4,4]); context.setStrokeColor(NSColor.white.cgColor)
        context.addPath(screen); context.strokePath()
        context.restoreGState()
    }

    private func beginQuickStroke(at point: CGPoint) {
        quickBefore = painting.selection
        let mask = painting.selection ?? SelectionMask(width: painting.width, height: painting.height, defaultCoverage:255)
        let color = workspace.pigment
        let light = 0.2126*Double(color.red)+0.7152*Double(color.green)+0.0722*Double(color.blue)
        quickStroke = QuickSelectionStroke(mask:mask, radius:workspace.activeDiameter/2, opacity:workspace.opacity,
                                           target: workspace.tool == .eraser ? 255 : UInt8(clamping:Int(light.rounded())))
        updateQuickStroke(at: point)
    }

    private func updateQuickStroke(at point: CGPoint) {
        quickStroke?.move(to: documentPoint(point))
        if let quickStroke { painting.selection = quickStroke.mask; needsDisplay = true }
    }

    private func endQuickStroke() {
        guard let quickStroke else { return }
        painting.selection = quickBefore
        painting.setSelection(quickStroke.mask, action:"Edit Quick Mask")
        self.quickStroke = nil; quickBefore = nil
    }

    private func drawQuickMask(in context: CGContext) {
        guard let mask = painting.selection else { return }
        context.saveGState()
        context.clip(to: paper)
        let corners = [documentPoint(.zero), documentPoint(CGPoint(x: bounds.maxX,y:bounds.maxY))]
        let scope = CGRect(x:min(corners[0].x,corners[1].x),y:min(corners[0].y,corners[1].y),
                           width:abs(corners[0].x-corners[1].x),height:abs(corners[0].y-corners[1].y))
            .intersection(mask.canvas)
        for key in SelectionMask.keys(in: scope) {
            let rect = viewRect(key.rect)
            guard let pixels = mask.tiles[key] else {
                context.setFillColor(NSColor.systemRed.withAlphaComponent(0.42*Double(255-mask.defaultCoverage)/255).cgColor)
                context.fill(rect)
                continue
            }
            var tile = Data(repeating:0,count:tileByteCount)
            for i in 0..<SelectionMask.count {
                let alpha = UInt8(Double(255 - pixels[i]) * 0.42)
                tile[i*4] = alpha; tile[i*4+3] = alpha
            }
            if let provider = CGDataProvider(data:tile as CFData),
               let overlay = CGImage(width:tileSize,height:tileSize,bitsPerComponent:8,bitsPerPixel:32,
                   bytesPerRow:tileSize*4,space:paintSpace,bitmapInfo:rasterInfo,
                   provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) {
                drawImage(overlay, at: rect, into: context)
            }
        }
        context.restoreGState()
    }

    func startTransform() {
        discardTransform()
        guard workspace.tool == .transform else { return }
        if workspace.quickMask { workspace.quickMask = false }
        transformSession = RasterTransform(painting:painting, mode:workspace.transformMode,
                                           selectionOnly:workspace.transformOutlineOnly)
        workspace.transformActive = transformSession != nil
        workspace.transformError = false
        updateAnts()
        needsDisplay = true
    }

    func editTransformScale() {
        guard let session = transformSession, session.current.mode == .free else { return }
        let amount = session.current.scalePercent
        let alert = NSAlert()
        alert.messageText = "Scale Selection"
        alert.addButton(withTitle:"Preview")
        alert.addButton(withTitle:"Cancel")
        let w = NSTextField(string:String(format:"%.1f",amount.width))
        let h = NSTextField(string:String(format:"%.1f",amount.height))
        let locked = NSButton(checkboxWithTitle:"Uniform Scale",target:nil,action:nil)
        let anchor = NSPopUpButton(frame:.zero,pullsDown:false)
        anchor.addItems(withTitles:["Center","Top Left"])
        let grid = NSGridView(views:[[NSTextField(labelWithString:"Width (%)"),w],
            [NSTextField(labelWithString:"Height (%)"),h],
            [NSTextField(labelWithString:"Anchor"),anchor],[NSView(),locked]])
        grid.frame = CGRect(x:0,y:0,width:250,height:112)
        grid.rowSpacing = 6
        alert.accessoryView = grid
        alert.window.initialFirstResponder = w
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let mapping = session.current.scaling(width:w.doubleValue,
            height:locked.state == .on ? w.doubleValue : h.doubleValue,fromCenter:anchor.indexOfSelectedItem == 0) else {
            let message = NSAlert()
            message.messageText = "Enter a scale between 1% and 1000%."
            message.runModal()
            return
        }
        session.current = mapping
        workspace.transformError = !session.preview()
        selectionChanged()
    }

    func discardTransform(restore: Bool = true) {
        guard transformSession != nil else { return }
        if restore { transformSession?.cancel() }
        transformSession = nil; transformGesture = nil
        workspace.transformActive = false; workspace.transformError = false
        selectionChanged()
    }

    func applyTransform() {
        guard let transformSession else { return }
        guard transformSession.commit() else { workspace.transformError = true; return }
        self.transformSession = nil
        workspace.transformActive = false; workspace.transformError = false
        selectionChanged()
    }

    private func rotationHandle(_ mapping: TransformMapping) -> CGPoint {
        let p = viewPoint(mapping.controls[0]), q = viewPoint(mapping.controls[1])
        let dx = q.x-p.x, dy = q.y-p.y, length = max(1,hypot(dx,dy))
        let sign = workspace.mirrored ? -1.0 : 1.0
        return CGPoint(x:(p.x+q.x)/2 + dy/length*20*sign, y:(p.y+q.y)/2 - dx/length*20*sign)
    }

    private func beginTransformGesture(at point: CGPoint, event: NSEvent) {
        if transformSession == nil { startTransform() }
        guard let session = transformSession else { return }
        let map = session.current
        let handle: Int?
        if map.mode == .free && hypot(rotationHandle(map).x-point.x,rotationHandle(map).y-point.y) <= 8 { handle = -1 }
        else { handle = map.controls.firstIndex { p in
            let p = viewPoint(p); return hypot(p.x-point.x,p.y-point.y) <= 9
        }}
        let world = documentPoint(point)
        guard handle != nil || map.bounds.insetBy(dx:-4/zoom,dy:-4/zoom).contains(world) else { return }
        transformGesture = (handle,world,map)
    }

    private func updateTransform(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard let session = transformSession, let gesture = transformGesture else { return }
        let world = documentPoint(point)
        let initial = gesture.mapping
        let dx = world.x-gesture.start.x, dy = world.y-gesture.start.y
        var positions = initial.controls
        if let handle = gesture.handle {
            if handle == -1 {
                let center = CGPoint(x:positions.reduce(0){ $0+$1.x }/Double(positions.count),
                                     y:positions.reduce(0){ $0+$1.y }/Double(positions.count))
                var angle = atan2(world.y-center.y,world.x-center.x)-atan2(gesture.start.y-center.y,gesture.start.x-center.x)
                if modifiers.contains(.shift) { angle = (angle / (.pi/12)).rounded() * (.pi/12) }
                let c = cos(angle), s = sin(angle)
                positions = positions.map { p in
                    let x = p.x-center.x, y = p.y-center.y
                    return CGPoint(x:center.x+x*c-y*s,y:center.y+x*s+y*c)
                }
            } else if initial.mode == .free {
                let anchor = positions[3-handle], original = positions[handle]
                let h = CGPoint(x: positions[1].x-positions[0].x, y:positions[1].y-positions[0].y)
                let v = CGPoint(x: positions[2].x-positions[0].x, y:positions[2].y-positions[0].y)
                let det = h.x*v.y-h.y*v.x
                guard abs(det) > 0.0001 else { return }
                let hx = (dx*v.y-dy*v.x)/det, vy = (h.x*dy-h.y*dx)/det
                var sx = 1 + (handle%2 == 0 ? -hx : hx)
                var sy = 1 + (handle/2 == 0 ? -vy : vy)
                if modifiers.contains(.shift) {
                    let s = abs(sx-1)>abs(sy-1) ? sx : sy; sx = s; sy = s
                }
                if modifiers.contains(.option) {
                    let horizontal = handle/2 == 0 ? [0,1] : [2,3]
                    for index in horizontal { positions[index].x += world.x-original.x; positions[index].y += world.y-original.y }
                } else {
                    positions = positions.map { p in
                        let x = p.x-anchor.x, y = p.y-anchor.y
                        let u = (x*v.y-y*v.x)/det, w = (h.x*y-h.y*x)/det
                        return CGPoint(x:anchor.x+h.x*u*sx+v.x*w*sy,y:anchor.y+h.y*u*sx+v.y*w*sy)
                    }
                }
            } else { positions[handle] = CGPoint(x:positions[handle].x+dx,y:positions[handle].y+dy) }
        } else {
            positions = positions.map { CGPoint(x:$0.x+dx.rounded(),y:$0.y+dy.rounded()) }
        }
        session.current = TransformMapping(source: initial.source, controls:positions, mode:initial.mode)
        needsDisplay = true
    }

    private func drawTransform(_ mapping: TransformMapping, in context: CGContext) {
        context.saveGState()
        let tone = workspace.transformError ? NSColor.systemRed : NSColor.systemOrange
        context.setLineWidth(1)
        context.setStrokeColor(tone.cgColor)
        let n = mapping.segments, side = n+1, points = mapping.controls.map(viewPoint)
        for row in 0...n { context.move(to:points[row*side]); context.addLine(to:points[row*side+n]); context.strokePath() }
        for column in 0...n { context.move(to:points[column]); context.addLine(to:points[n*side+column]); context.strokePath() }
        context.setFillColor(NSColor.white.cgColor)
        for point in points {
            let box = CGRect(x:point.x-4,y:point.y-4,width:8,height:8)
            context.fill(box); context.stroke(box)
        }
        if mapping.mode == .free {
            let handle = rotationHandle(mapping)
            context.move(to:CGPoint(x:(points[0].x+points[1].x)/2,y:(points[0].y+points[1].y)/2))
            context.addLine(to:handle); context.strokePath()
            let circle = CGRect(x:handle.x-4,y:handle.y-4,width:8,height:8)
            context.fillEllipse(in:circle); context.strokeEllipse(in:circle)
        }
        context.restoreGState()
    }

    private func advanceStroke(_ sample: PenSample, final: Bool = false) {
        if painting.rulerOwner?.rulerInsideMask == true && !painting.allowsRuler(near:sample.point) {
            stroke?.advance(to:sample,final:final)
            return
        }
        if geometricStroke != nil {
            let known = geometricStroke?.constraint != nil
            if let projected = geometricStroke?.project(sample,final:final) { stroke?.advance(to:projected,final:final) }
            if !known && geometricStroke?.constraint != nil { needsDisplay = true }
            return
        }
        let previous = perspectiveStroke?.family
        let projected = perspectiveStroke?.project(sample, final:final) ?? sample
        if perspectiveStroke?.family != previous { needsDisplay = true }
        stroke?.advance(to:projected, final:final)
    }

    func setPerspectiveCount(_ count: Int) {
        commitStroke()
        perspectiveDrag = nil
        if count == 0 {
            workspace.editPerspective = false
            painting.setPerspective(nil, action:"Remove Perspective Ruler")
            return
        }
        let width = Double(painting.width), height = Double(painting.height)
        var ruler = PerspectiveRuler.centered(count:count, width:width, height:height)
        if let existing = painting.perspective {
            for index in 0..<min(existing.points.count,ruler.points.count) {
                ruler.points[index] = existing.points[index]
            }
        }
        workspace.showAssistants = true
        workspace.editSymmetry = false
        workspace.editPerspective = true
        workspace.useGeometricRuler = false
        workspace.editGeometricRuler = false
        painting.setPerspective(ruler, action:"Set Perspective Ruler")
        needsDisplay = true
    }

    func addFisheye() {
        commitStroke()
        let width = Double(painting.width), height = Double(painting.height)
        let projection = FisheyeProjection(center:CGPoint(x:width/2,y:height/2), radius:max(16,width*0.43))
        workspace.showAssistants = true
        workspace.editSymmetry = false
        workspace.editPerspective = true
        workspace.useGeometricRuler = false
        workspace.editGeometricRuler = false
        painting.setPerspective(PerspectiveRuler(points:[],fisheye:projection),action:"Set Fisheye Ruler")
        needsDisplay = true
    }

    func setFisheyeFieldOfView(_ degrees: Double) {
        commitStroke()
        guard var ruler = painting.perspective, var projection = ruler.fisheye else { return }
        projection.fieldOfView = degrees
        ruler.fisheye = projection
        painting.setPerspective(ruler,action:"Change Fisheye Field of View")
    }

    private func perspectiveHandles(_ ruler: PerspectiveRuler) -> [CGPoint] {
        guard let lens = ruler.fisheye else { return ruler.points }
        return [lens.center,CGPoint(x:lens.center.x+lens.radius,y:lens.center.y)]
    }

    private func beginPerspectiveEdit(at view: CGPoint) {
        guard let ruler = painting.perspective,
              let index = perspectiveHandles(ruler).firstIndex(where:{
                  let p = viewPoint($0)
                  return hypot(view.x-p.x,view.y-p.y) <= 12
              }) else { return }
        perspectiveDrag = (index,ruler)
    }

    private func movePerspectivePoint(to view: CGPoint) {
        guard var drag = perspectiveDrag else { return }
        let point = documentPoint(view)
        let limited = CGPoint(x:max(-65536,min(65536,point.x)),y:max(-65536,min(65536,point.y)))
        if var lens = drag.ruler.fisheye {
            if drag.index == 0 { lens.center = limited }
            else { lens.radius = max(16,min(65536,hypot(point.x-lens.center.x,point.y-lens.center.y))) }
            drag.ruler.fisheye = lens
        } else {
            drag.ruler.points[drag.index] = limited
        }
        perspectiveDrag = drag
        needsDisplay = true
    }

    private func drawPerspective(in context: CGContext) {
        guard let ruler = perspectiveDrag?.ruler ?? painting.perspective else { return }
        if let lens = ruler.fisheye { drawFisheye(lens,in:context); return }
        let page = paper
        let furthestPoint = ruler.points.map {
            let view = viewPoint($0)
            return hypot(view.x-page.midX,view.y-page.midY)
        }.max() ?? 0
        let extent = hypot(page.width,page.height) + furthestPoint
        let colors: [NSColor] = [.systemTeal,.systemBlue,.systemPurple]
        context.saveGState()
        context.clip(to:page)
        context.setLineWidth(1)
        func draw(_ center: CGPoint, _ axis: CGVector) {
            let start = CGPoint(x:center.x-axis.dx*extent,y:center.y-axis.dy*extent)
            let end = CGPoint(x:center.x+axis.dx*extent,y:center.y+axis.dy*extent)
            context.move(to:start); context.addLine(to:end)
        }
        for (index, point) in ruler.points.enumerated() {
            let center = viewPoint(point)
            context.setStrokeColor(colors[index].withAlphaComponent(0.27).cgColor)
            for i in 0..<12 {
                let a = Double(i) * .pi / 12
                draw(center,CGVector(dx:cos(a),dy:sin(a)))
            }
            context.strokePath()
        }
        context.setStrokeColor(NSColor.systemTeal.withAlphaComponent(0.18).cgColor)
        for i in 1..<8 {
            let fraction = Double(i) / 8
            if ruler.points.count == 1 {
                draw(CGPoint(x:page.midX,y:page.minY+page.height*fraction),CGVector(dx:1,dy:0))
            }
            if ruler.points.count < 3 {
                draw(CGPoint(x:page.minX+page.width*fraction,y:page.midY),CGVector(dx:0,dy:1))
            }
        }
        context.strokePath()
        if let stroke = perspectiveStroke, let family = stroke.family,
           let axis = stroke.ruler.axis(family,through:stroke.origin) {
            context.setStrokeColor(NSColor.systemPink.cgColor)
            context.setLineWidth(1.5)
            draw(viewPoint(stroke.origin),CGVector(dx:workspace.mirrored ? -axis.dx : axis.dx,dy:axis.dy))
            context.strokePath()
        }
        context.restoreGState()
        if workspace.editPerspective {
            for (index, point) in ruler.points.enumerated() {
                let view = viewPoint(point)
                let handle = CGRect(x:view.x-6,y:view.y-6,width:12,height:12)
                context.setFillColor(colors[index].cgColor)
                context.fillEllipse(in:handle)
                context.setStrokeColor(NSColor.white.cgColor)
                context.setLineWidth(1.4)
                context.strokeEllipse(in:handle)
            }
        }
    }

    private func drawFisheye(_ lens: FisheyeProjection, in context: CGContext) {
        if fisheyeGrid?.projection != lens {
            fisheyeGrid = (lens,lens.grid().map { ($0.axis,$0.line.path(in:lens,segments:48)) })
        }
        let center = viewPoint(lens.center)
        let radius = lens.radius*zoom
        let ring = CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)
        let colors: [NSColor] = [.systemTeal,.systemBlue,.systemPurple]
        context.saveGState()
        context.clip(to:paper)
        context.setLineWidth(1)
        context.setStrokeColor(NSColor.systemTeal.withAlphaComponent(0.5).cgColor)
        context.strokeEllipse(in:ring)
        for curve in fisheyeGrid?.curves ?? [] {
            context.setStrokeColor(colors[curve.axis].withAlphaComponent(curve.axis == 2 ? 0.18 : 0.32).cgColor)
            context.addLines(between:curve.path.map(viewPoint))
            context.strokePath()
        }
        if let curve = perspectiveStroke?.curve {
            context.setStrokeColor(NSColor.systemPink.cgColor)
            context.setLineWidth(1.5)
            context.addLines(between:curve.path(in:lens,segments:72).map(viewPoint))
            context.strokePath()
        }
        context.restoreGState()
        if workspace.editPerspective {
            for (index, point) in [center,viewPoint(CGPoint(x:lens.center.x+lens.radius,y:lens.center.y))].enumerated() {
                let handle = CGRect(x:point.x-6,y:point.y-6,width:12,height:12)
                context.setFillColor((index == 0 ? NSColor.systemTeal : .white).cgColor)
                context.fillEllipse(in:handle)
                context.setStrokeColor(NSColor.systemTeal.cgColor)
                context.setLineWidth(1.4)
                context.strokeEllipse(in:handle)
            }
        }
    }

    func addSymmetry() {
        commitStroke()
        workspace.showSymmetry = true
        workspace.snapSymmetry = true
        workspace.editPerspective = false
        workspace.editSymmetry = true
        workspace.editGeometricRuler = false
        let center = CGPoint(x:Double(painting.width)/2,y:Double(painting.height)/2)
        painting.setSymmetry(SymmetryRuler(center:center),action:"Add Symmetry Ruler")
        needsDisplay = true
    }

    func removeSymmetry() {
        commitStroke()
        workspace.editSymmetry = false
        painting.setSymmetry(nil,action:"Remove Symmetry Ruler")
    }

    private func symmetryHandle(for ruler: SymmetryRuler) -> CGPoint {
        let center = viewPoint(ruler.center)
        let flip = workspace.mirrored ? -1.0 : 1.0
        return CGPoint(x:center.x+flip*cos(ruler.angle)*48,y:center.y+sin(ruler.angle)*48)
    }

    private func beginSymmetryEdit(at point: CGPoint) {
        guard let ruler = painting.symmetry else { return }
        let center = viewPoint(ruler.center), handle = symmetryHandle(for:ruler)
        if hypot(center.x-point.x,center.y-point.y) <= 12 { symmetryDrag = (false,ruler) }
        else if hypot(handle.x-point.x,handle.y-point.y) <= 12 { symmetryDrag = (true,ruler) }
    }

    private func moveSymmetryHandle(to view: CGPoint) {
        guard var drag = symmetryDrag else { return }
        let point = documentPoint(view)
        if drag.rotating {
            let offset = CGPoint(x:point.x-drag.ruler.center.x,y:point.y-drag.ruler.center.y)
            guard hypot(offset.x,offset.y)>0.01 else { return }
            drag.ruler.angle = atan2(offset.y,offset.x)
        } else {
            drag.ruler.center = CGPoint(x:max(-65536,min(65536,point.x)),y:max(-65536,min(65536,point.y)))
        }
        symmetryDrag = drag
        needsDisplay = true
    }

    private func drawSymmetry(in context: CGContext) {
        guard let ruler = symmetryDrag?.ruler ?? painting.symmetry else { return }
        let page = paper
        let center = viewPoint(ruler.center)
        let extent = hypot(page.width,page.height) + hypot(center.x-page.midX,center.y-page.midY)
        let flip = workspace.mirrored ? -1.0 : 1.0
        let color = NSColor.systemOrange
        context.saveGState()
        context.clip(to:page)
        context.setStrokeColor(color.withAlphaComponent(workspace.snapAssistants && workspace.snapSymmetry ? 0.65 : 0.28).cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase:0,lengths:[5,4])
        for angle in ruler.axisAngles {
            let dx = flip*cos(angle)*extent, dy = sin(angle)*extent
            let start = ruler.lineSymmetry ? CGPoint(x:center.x-dx,y:center.y-dy) : center
            context.move(to:start)
            context.addLine(to:CGPoint(x:center.x+dx,y:center.y+dy))
        }
        context.strokePath()
        context.restoreGState()
        if workspace.editSymmetry {
            let handle = symmetryHandle(for:ruler)
            context.saveGState()
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.4)
            context.move(to:center)
            context.addLine(to:handle)
            context.strokePath()
            for (index,point) in [center,handle].enumerated() {
                let rect = CGRect(x:point.x-6,y:point.y-6,width:12,height:12)
                context.setFillColor((index == 0 ? color : .white).cgColor)
                context.fillEllipse(in:rect)
                context.strokeEllipse(in:rect)
            }
            context.restoreGState()
        }
    }

    func setGeometricRuler(_ kind: GeometricRuler.Kind?) {
        commitStroke()
        if let kind {
            workspace.showGeometricRuler = true
            workspace.useGeometricRuler = true
            workspace.editGeometricRuler = true
            workspace.editPerspective = false
            workspace.editSymmetry = false
            let ruler = GeometricRuler(kind:kind,width:Double(painting.width),height:Double(painting.height))
            painting.setGeometricRuler(ruler,action:"Add " + kind.rawValue)
        } else {
            workspace.editGeometricRuler = false
            painting.setGeometricRuler(nil,action:"Remove Geometric Ruler")
        }
        needsDisplay = true
    }

    private func beginGeometricEdit(at point: CGPoint) {
        guard let ruler = painting.geometricRuler,
              let index = ruler.points.firstIndex(where:{
                  let view = viewPoint($0)
                  return hypot(point.x-view.x,point.y-view.y) <= 12
              }) else { return }
        geometricDrag = (index,ruler)
    }

    private func moveGeometricHandle(to point: CGPoint) {
        guard var drag = geometricDrag else { return }
        drag.ruler.moveHandle(drag.index,to:documentPoint(point))
        geometricDrag = drag
        needsDisplay = true
    }

    private func drawGeometricRuler(in context: CGContext) {
        guard let ruler = geometricDrag?.ruler ?? painting.geometricRuler else { return }
        let width = painting.width, height = painting.height
        if geometricGuides?.ruler != ruler || geometricGuides?.width != width || geometricGuides?.height != height {
            geometricGuides = (ruler,width,height,ruler.guides(width:Double(width),height:Double(height)))
        }
        let page = paper
        let color = NSColor.systemMint
        func draw(_ constraint: RulerConstraint) {
            switch constraint {
            case let .line(origin,axis):
                let span = hypot(Double(width),Double(height))+hypot(origin.x-Double(width)/2,origin.y-Double(height)/2)
                context.move(to:viewPoint(CGPoint(x:origin.x-span*axis.dx,y:origin.y-span*axis.dy)))
                context.addLine(to:viewPoint(CGPoint(x:origin.x+span*axis.dx,y:origin.y+span*axis.dy)))
            case let .circle(origin,distance):
                let center = viewPoint(origin), radius = zoom*distance
                context.addEllipse(in:CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius))
            case .path(let points):
                context.addLines(between:points.map(viewPoint))
            }
            context.strokePath()
        }
        context.saveGState()
        context.clip(to:page)
        context.setLineWidth(1)
        context.setStrokeColor(color.withAlphaComponent(workspace.useGeometricRuler && workspace.snapAssistants ? 0.64 : 0.25).cgColor)
        for guide in geometricGuides?.guides ?? [] { draw(guide) }
        if let constraint = geometricStroke?.constraint {
            context.setStrokeColor(NSColor.systemPink.cgColor)
            context.setLineWidth(1.5)
            draw(constraint)
        }
        context.restoreGState()
        if workspace.editGeometricRuler {
            let handles = ruler.points.map(viewPoint)
            context.saveGState()
            context.setLineWidth(1.2)
            context.setStrokeColor(color.cgColor)
            if ruler.kind == .bezier {
                context.move(to:handles[0]); context.addLine(to:handles[1])
                context.move(to:handles[2]); context.addLine(to:handles[3])
            } else if ruler.kind == .ellipse {
                context.move(to:handles[1]); context.addLine(to:handles[0]); context.addLine(to:handles[2])
            }
            context.strokePath()
            for point in handles {
                let rect = CGRect(x:point.x-6,y:point.y-6,width:12,height:12)
                context.setFillColor(NSColor.white.cgColor)
                context.fillEllipse(in:rect)
                context.strokeEllipse(in:rect)
            }
            context.restoreGState()
        }
    }

    private func beginGuide(at view: CGPoint) -> Bool {
        if workspace.rulers, view.x < rulerWidth || view.y < rulerWidth {
            if !workspace.lockGuides, view.x >= rulerWidth || view.y >= rulerWidth {
                // Drag from the horizontal ruler to create a horizontal guide.
                let vertical = view.x < rulerWidth
                guideDrag = CanvasGuide(vertical: vertical, position: 0)
                guideOriginal = painting.guides
                workspace.showGuides = true
                updateGuide(at: view)
            }
            return true
        }
        guard workspace.showGuides, !workspace.lockGuides else { return false }
        let point = documentPoint(view)
        guard let guide = painting.guides.first(where: {
            abs((($0.vertical ? point.x : point.y) - $0.position) * zoom) <= 4
        }) else { return false }
        guideDrag = guide
        guideOriginal = painting.guides
        return true
    }

    private func updateGuide(at view: CGPoint) {
        guard var guide = guideDrag else { return }
        let point = documentPoint(view)
        guide.position = (guide.vertical ? point.x : point.y).rounded()
        guideDrag = guide
        needsDisplay = true
    }

    private func endGuide(at view: CGPoint) {
        if let guide = guideDrag, var all = guideOriginal {
            let existed = all.contains { $0.id == guide.id }
            all.removeAll { $0.id == guide.id }
            if figureContains(view, guide: guide) {
                all.append(guide)
                painting.setGuides(all, action: existed ? "Move Guide" : "Add Guide")
            } else if existed { painting.setGuides(all, action: "Remove Guide") }
        }
        guideDrag = nil
        guideOriginal = nil
        needsDisplay = true
    }

    private func figureContains(_ view: CGPoint, guide: CanvasGuide) -> Bool {
        let axis = guide.vertical ? view.x : view.y
        return axis > (workspace.rulers ? rulerWidth : 0) &&
            (0...Double(guide.vertical ? painting.width : painting.height)).contains(guide.position)
    }

    private func beginMove(at view: CGPoint) {
        let point = documentPoint(view)
        let current = painting.movableLayers
        if current.isEmpty || !current.contains(where: { painting.contentBounds($0)?.contains(point) == true }) {
            let rows = painting.rows(collapsed: [])
            if let hit = rows.first(where: { row in
                row.layer.kind != .group && painting.editable(row.layer) && painting.contentBounds(row.layer)?.contains(point) == true
            }) { painting.select(hit.layer) }
        }
        let items = painting.movableLayers.compactMap { layer in painting.contentBounds(layer).map { (layer, $0) } }
        guard let first = items.first else { return }
        moving = items.map { ($0.0, $0.0.offset) }
        movingBounds = items.dropFirst().reduce(first.1) { $0.union($1.1) }
        moveStart = point
        let selected = Set(items.map { $0.0.id })
        snapTargets = painting.layers.compactMap { layer in
            guard !selected.contains(layer.id), !painting.ancestorIDs(layer).contains(where: selected.contains),
                  layer.kind != .group, layer.visible else { return nil }
            return painting.contentBounds(layer).map { ($0, layer.id) }
        }
    }

    private func updateMove(at view: CGPoint, snap: Bool) {
        guard let bounds = movingBounds else { return }
        let point = documentPoint(view)
        var dx = Double((point.x - moveStart.x).rounded()), dy = Double((point.y - moveStart.y).rounded())
        smartX = nil; smartY = nil
        if snap && workspace.snap {
            let moved = bounds.offsetBy(dx: dx, dy: dy)
            (dx, smartX) = snapped(moved, offset: dx, vertical: true)
            (dy, smartY) = snapped(moved, offset: dy, vertical: false)
        }
        for (layer, offset) in moving { layer.offset = CGPoint(x: offset.x + dx, y: offset.y + dy) }
        painting.redraw()
    }

    private func snapped(_ rect: CGRect, offset: Double, vertical: Bool) -> (Double, Double?) {
        func anchors(_ bounds: CGRect) -> [Double] {
            vertical ? [bounds.minX, bounds.midX, bounds.maxX] : [bounds.minY, bounds.midY, bounds.maxY]
        }
        var targets = anchors(CGRect(x: 0, y: 0, width: painting.width, height: painting.height))
        if workspace.snapArtwork { targets += snapTargets.flatMap { anchors($0.0) } }
        if workspace.snapGuides { targets += painting.guides.filter { $0.vertical == vertical }.map(\.position) }
        let edges = anchors(rect)
        if workspace.snapGrid {
            let spacing = workspace.gridSpacing / Double(workspace.gridSubdivisions)
            targets += edges.map { ($0 / spacing).rounded() * spacing }
        }
        var best = 6 / zoom
        var adjusted = offset
        var guide: Double?
        for edge in edges {
            for target in targets where abs(target - edge) <= best {
                best = abs(target - edge)
                adjusted = (offset + target - edge).rounded()
                guide = target
            }
        }
        return (adjusted, guide)
    }

    private func endMove() {
        painting.applyOffsets(moving.map { ($0.0, $0.0.offset) }, before: moving.map(\.1), action: "Move Layers")
        moving.removeAll()
        movingBounds = nil
        smartX = nil; smartY = nil
        needsDisplay = true
    }

    private func addPenPoint(at view: CGPoint, closeOnStart: Bool) {
        if let layer = painting.activeLayer, layer.kind == .vector, painting.editable(layer) {
            if penLayer !== layer { finishPath(closed: false); penLayer = layer }
        } else {
            finishPath(closed: false)
            painting.addLayer(kind: .vector)
            penLayer = painting.activeLayer
        }
        guard let layer = penLayer else { return }
        let point = localPoint(view, layer: layer)
        if let first = penNodes.first, penNodes.count > 2,
           hypot(point.x - first.point.x, point.y - first.point.y) * zoom <= 7 {
            finishPath(closed: true)
        } else if closeOnStart && penNodes.count > 1 {
            finishPath(closed: false)
        } else {
            penNodes.append(VectorNode(point: point))
            needsDisplay = true
        }
    }

    private func updatePenHandle(at view: CGPoint) {
        guard let layer = penLayer, let last = penNodes.indices.last else { return }
        let p = localPoint(view, layer: layer)
        let anchor = penNodes[last].point
        guard hypot(p.x - anchor.x, p.y - anchor.y) * zoom >= 2 else { return }
        penNodes[last].outgoing = p
        penNodes[last].incoming = CGPoint(x: 2 * anchor.x - p.x, y: 2 * anchor.y - p.y)
        needsDisplay = true
    }

    func finishPath(closed: Bool) {
        if let layer = penLayer, penNodes.count > 1 {
            let hex = UInt32(workspace.pigment.hex, radix: 16) ?? 0
            let path = VectorPath(nodes: penNodes, closed: closed, stroke: hex, width: max(1, workspace.activeDiameter))
            painting.change(layer, \.paths, layer.paths + [path], action: "Draw Vector Path")
        }
        penNodes.removeAll()
        penLayer = nil
        needsDisplay = true
    }

    private func localPoint(_ view: CGPoint, layer: PaintLayer) -> CGPoint {
        let offset = painting.absoluteOffset(layer)
        let point = documentPoint(view)
        return CGPoint(x: point.x - offset.x, y: point.y - offset.y)
    }

    private func beginNodeEdit(at view: CGPoint) {
        guard let layer = painting.activeLayer, layer.kind == .vector, painting.editable(layer) else { return }
        let point = localPoint(view, layer: layer)
        var best = 7 / zoom
        for (path, vector) in layer.paths.enumerated() {
            for (index, node) in vector.nodes.enumerated() {
                for (part, position) in [(NodePart.anchor, Optional(node.point)), (.outgoing, node.outgoing), (.incoming, node.incoming)] {
                    guard let position else { continue }
                    let distance = hypot(position.x - point.x, position.y - point.y)
                    if distance < best {
                        best = distance
                        editingNode = (layer, path, index, part, layer.paths)
                    }
                }
            }
        }
    }

    private func updateNode(at view: CGPoint) {
        guard let edit = editingNode else { return }
        let point = localPoint(view, layer: edit.layer)
        var node = edit.before[edit.path].nodes[edit.node]
        switch edit.part {
        case .anchor:
            let dx = point.x - node.point.x, dy = point.y - node.point.y
            node.incoming = node.incoming.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            node.outgoing = node.outgoing.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            node.point = point
        case .incoming: node.incoming = point
        case .outgoing: node.outgoing = point
        }
        edit.layer.paths[edit.path].nodes[edit.node] = node
        painting.redraw()
    }

    private func endNodeEdit() {
        guard let edit = editingNode else { return }
        painting.change(edit.layer, \.paths, edit.layer.paths, previous: edit.before, action: "Edit Vector Node")
        editingNode = nil
    }

    override func keyUp(with event: NSEvent) {
        if workspace.shortcuts.matches(.temporaryHand, event: event) || (space && event.keyCode == 49) { space = false; updateCursor() }
        else { super.keyUp(with: event) }
    }

    override func resignFirstResponder() -> Bool {
        space = false
        dragging = false
        commitStroke()
        return super.resignFirstResponder()
    }
}
