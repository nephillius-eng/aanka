import SwiftUI
import UniformTypeIdentifiers

private let chrome = Color(red: 0.106, green: 0.108, blue: 0.115)
private let sidebar = Color(red: 0.151, green: 0.154, blue: 0.164)
private let raised = Color(red: 0.202, green: 0.209, blue: 0.222)
private let line = Color.white.opacity(0.085)
private let primaryInk = Color(red: 0.96, green: 0.93, blue: 0.91)
private let secondaryInk = Color(red: 0.69, green: 0.65, blue: 0.67)
private let accent = Color(red: 1, green: 0.53, blue: 0.40)

struct StudioHost: View {
    @ObservedObject var workspace: Workspace
    let docks: DockLayout
    let actions: AankaDelegate
    var floating: StudioPanel? = nil

    var body: some View {
        Studio(workspace:workspace,painting:workspace.painting,docks:docks,actions:actions,floating:floating)
    }
}

struct Studio: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var painting: Painting
    @ObservedObject var docks: DockLayout
    let actions: AankaDelegate
    var floating: StudioPanel? = nil
    @State private var collapsed: Set<UUID> = []
    @State private var search = ""
    @State private var brushFamily = BrushFamily.all
    @State private var closedBrushFolders: Set<String> = []
    @State private var navigatorImage: CGImage?
    @State private var renaming: PaintLayer?
    @State private var name = ""
    @State private var opacityStart: Double?

    var body: some View {
        Group {
            if let floating {
                VStack(spacing: 0) {
                    HStack(spacing: 3) {
                        DockDragGrip(panel: floating) {}.frame(width: 12, height: 19)
                        Text(floating.rawValue.uppercased()).font(.system(size: 10, weight: .semibold))
                        Spacer()
                        placementMenu(floating)
                    }.padding(.horizontal, 8).frame(height: 25).background(chrome)
                    panel(floating)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(sidebar)
            } else {
                VStack(spacing: 0) {
                    toolbar.background(chrome).zIndex(2)
                    rulerLine
                    toolOptions.background(sidebar).zIndex(2)
                    rulerLine
                    if !workspace.pages.isEmpty { pageStrip; rulerLine }
                    if docks.active(.upper) != nil {
                        dock(.upper).frame(height: docks.dimension(.upper, fallback: 145))
                        resize(.upper, vertical: true, fallback: 145, limits: 100...290)
                    }
                    HStack(spacing: 0) {
                        toolRail.zIndex(1)
                        divider
                        if docks.active(.leading) != nil || docks.active(.lowerLeft) != nil {
                            leftDock.frame(width: max(207,docks.dimension(.leading, fallback: 228))).zIndex(1)
                            resize(.leading, vertical: false, fallback: 228, limits: 207...325)
                        }
                        CanvasSurface(workspace: workspace)
                            .id(ObjectIdentifier(painting))
                            .frame(minWidth: 285, maxWidth: .infinity, maxHeight: .infinity).clipped()
                            .accessibilityLabel("Drawing canvas")
                            .overlay(alignment: .leading) { dockDropEdge(.leading, vertical: true) }
                            .overlay(alignment: .trailing) { dockDropEdge(.trailing, vertical: true) }
                            .overlay(alignment: .top) { dockDropEdge(.upper, vertical: false) }
                            .overlay(alignment: .bottom) { dockDropEdge(.lower, vertical: false) }
                        if docks.active(.trailing) != nil || docks.active(.lowerRight) != nil {
                            resize(.trailing, vertical: false, reversed: true, fallback: 306, limits: 255...425)
                            rightDock.frame(width: docks.dimension(.trailing, fallback: 306)).zIndex(1)
                        }
                    }.frame(maxHeight: .infinity).layoutPriority(1)
                    if docks.active(.lower) != nil {
                        resize(.lower, vertical: true, reversed: true, fallback: 145, limits: 105...275)
                        dock(.lower).frame(height: docks.dimension(.lower, fallback: 145))
                    }
                    rulerLine
                    if workspace.showTabletInput {
                        HStack {
                            TimelineView(.periodic(from:.now, by:0.1)) { _ in
                                Text(workspace.canvas?.tabletInput.summary ?? "Tablet input")
                                    .font(.system(size:11, design:.monospaced))
                                    .accessibilityIdentifier("Tablet input readings")
                            }
                            Spacer()
                            Button("Reset") { workspace.canvas?.resetTabletReadings() }
                                .buttonStyle(.borderless).help("Reset tablet readings")
                            icon("xmark", "Hide Tablet Input Monitor") { workspace.showTabletInput = false }
                        }.padding(.horizontal,10).frame(height:26).background(chrome)
                    }
                    statusBar.background(chrome).zIndex(1)
                }
            }
        }
        .background(chrome)
        .foregroundStyle(primaryInk)
        .preferredColorScheme(.dark)
        .tint(accent)
        .alert("Rename layer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Layer name", text: $name)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if let layer = renaming, !value.isEmpty {
                    painting.change(layer, \.name, value, action: "Rename Layer")
                }
                renaming = nil
            }
        }
    }

    private var documentName: String {
        guard !workspace.pages.isEmpty else { return painting.title }
        return workspace.bookURL?.deletingPathExtension().lastPathComponent ?? "Untitled Book"
    }

    private var documentChanged: Bool {
        if workspace.pages.isEmpty { return painting.modified }
        return workspace.bookStructureChanged || workspace.pages.contains { $0.painting.modified }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Image(systemName: "scribble.variable").font(.system(size: 15, weight: .medium)).foregroundStyle(accent)
            Text("aanka").font(.system(size: 19, weight: .semibold, design: .serif)).tracking(-0.5)
            divider.frame(height: 17).padding(.horizontal, 3)
            icon("doc", "New Drawing") { actions.newDrawing() }
            icon("folder", "Open") { actions.openDrawing() }
            icon("square.and.arrow.down", "Save") { actions.saveDrawing() }
            icon("arrow.uturn.backward", "Undo") { actions.undo() }.disabled(!painting.canUndo)
            icon("arrow.uturn.forward", "Redo") { actions.redo() }.disabled(!painting.canRedo)
            Spacer()
            Text(documentName).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if documentChanged { Circle().fill(accent).frame(width: 5, height: 5).accessibilityLabel("Unsaved changes") }
            Spacer()
            Menu("Export") {
                Button("PNG…") { actions.exportPNG() }
                Button("Photoshop PSD…") { actions.exportPSD() }
                Button("SVG Paths…") { actions.exportSVG() }
            }.menuStyle(.borderlessButton).fixedSize()
            Menu {
                ForEach(StudioPanel.allCases) { panel in Button(panel.rawValue) { docks.reveal(panel) } }
                Divider()
                Button("Save Workspace") { docks.savePreset() }
                Button("Load Saved Workspace") { docks.usePreset() }
                Button("Reset Workspace") { docks.reset() }
            } label: { Image(systemName: "sidebar.right") }.menuStyle(.borderlessButton).fixedSize().help("Workspace panels")
        }.padding(.horizontal, 10).frame(height: 35)
    }

    private var toolOptions: some View {
        HStack(spacing: 8) {
            Image(systemName: workspace.tool.icon).font(.system(size: 12)).foregroundStyle(accent)
            Text(workspace.tool.rawValue).font(.system(size: 11, weight: .semibold))
            divider.frame(height: 16)
            if workspace.tool == .brush || workspace.tool == .eraser {
                valueSlider("Size", value: Binding(get: { workspace.activeDiameter }, set: { workspace.activeDiameter = $0 }),
                            range: 1...300, step: 1, display: "\(Int(workspace.activeDiameter)) px").frame(maxWidth: 170)
                valueSlider("Opacity", value: $workspace.activeOpacity, range: 0.01...1, step: 0.01,
                            display: "\(Int((workspace.activeOpacity * 100).rounded()))%").frame(maxWidth: 155)
                valueSlider("Smoothing", value: $workspace.activeSmoothing, range: 0...1, step: 0.01,
                            display: "\(Int((workspace.activeSmoothing * 100).rounded()))%").frame(maxWidth: 155)
                Picker("Stabilizer", selection: $workspace.activeBrushProfile.stabilizer) {
                    ForEach(StabilizerKind.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize().help("Position stabilization")
                icon("slider.horizontal.3", "Brush Settings") { docks.reveal(.brushSettings) }
                if painting.perspective != nil || painting.symmetry != nil || painting.geometricRuler != nil {
                    Toggle("Snap to Assistants", isOn:$workspace.snapAssistants).toggleStyle(.checkbox).fixedSize()
                }
                if workspace.quickMask {
                    Button("Exit Quick Mask") { workspace.canvas?.toggleQuickMask() }
                } else if painting.paintingMask { Text("Layer Mask").foregroundStyle(accent) }
            } else if workspace.tool == .fill {
                valueSlider("Tolerance",value:$workspace.fillTolerance,range:0...1,step:0.01,
                            display:"\(Int(workspace.fillTolerance*100))%").frame(maxWidth:165)
                Picker("Fill Source",selection:$workspace.fillSource) {
                    ForEach(FillSource.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize().help("Choose which layers define fill boundaries")
                Toggle("Adjacent Only",isOn:$workspace.fillContiguous).toggleStyle(.checkbox).fixedSize()
                rasterPaintOpacity
            } else if workspace.tool == .gradient {
                Picker("Gradient",selection:$workspace.gradientKind) {
                    ForEach(GradientKind.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                Toggle("To Transparent",isOn:$workspace.gradientTransparent).toggleStyle(.checkbox).fixedSize()
                rasterPaintOpacity
            } else if workspace.tool == .figure {
                Picker("Figure",selection:$workspace.figureKind) {
                    ForEach(FigureKind.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                if workspace.figureKind != .line {
                    Toggle("Filled",isOn:$workspace.figureFilled).toggleStyle(.checkbox).fixedSize()
                }
                if workspace.figureKind == .line || !workspace.figureFilled {
                    valueSlider("Weight",value:$workspace.figureWeight,range:1...100,step:1,
                                display:"\(Int(workspace.figureWeight)) px").frame(maxWidth:155)
                }
                rasterPaintOpacity
            } else if workspace.tool == .picker {
                Picker("Sample",selection:$workspace.pickFromLayer) {
                    Text("All Visible Layers").tag(false)
                    Text("Current Layer").tag(true)
                }.fixedSize()
                Picker("Area",selection:$workspace.pickRadius) {
                    Text("Point").tag(0)
                    Text("3 × 3").tag(1)
                    Text("5 × 5").tag(2)
                    Text("11 × 11").tag(5)
                }.fixedSize()
            } else if workspace.tool == .text {
                Text("Click the canvas to add or edit text").foregroundStyle(secondaryInk)
                Button("Edit Selected Text") { actions.editActiveText() }
                    .disabled(painting.activeLayer?.lettering == nil)
            } else if workspace.tool == .select {
                selectionOptions
            } else if workspace.tool == .transform {
                transformOptions
            } else if workspace.tool == .move {
                Picker("Align to", selection: $workspace.alignmentTarget) {
                    ForEach(AlignmentTarget.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                ForEach(AlignmentAction.allCases) { action in
                    icon(action.icon, action.rawValue) { actions.align(action) }
                }
                Toggle("Snap", isOn: $workspace.snap).toggleStyle(.checkbox).fixedSize()
            } else if workspace.tool == .pen {
                Button("Finish Path") { workspace.canvas?.finishPath(closed: false) }
                Button("Close Path") { workspace.canvas?.finishPath(closed: true) }
            }
            Spacer(minLength: 0)
            if workspace.editPerspective && workspace.showAssistants && painting.perspective != nil {
                Button("Done Editing Ruler") { workspace.editPerspective = false }.fixedSize()
            }
            if workspace.editSymmetry && workspace.showSymmetry && painting.symmetry != nil {
                Button("Done Editing Symmetry") { workspace.editSymmetry = false }.fixedSize()
            }
            if workspace.editGeometricRuler && workspace.showGeometricRuler && painting.geometricRuler != nil {
                Button("Done Editing Geometry") { workspace.editGeometricRuler = false }.fixedSize()
            }
            perspectiveMenu
            symmetryMenu
            geometricMenu
            Menu {
                Toggle("Rulers", isOn: $workspace.rulers)
                Toggle("Guides", isOn: $workspace.showGuides)
                Toggle("Lock Guides", isOn: $workspace.lockGuides)
                Toggle("Grid", isOn: $workspace.showGrid)
                Toggle("Snap to Guides", isOn: $workspace.snapGuides)
                Toggle("Snap to Grid", isOn: $workspace.snapGrid)
                Toggle("Snap to Artwork", isOn: $workspace.snapArtwork)
                Menu("Grid Spacing") {
                    ForEach([16, 32, 64, 128, 256], id: \.self) { v in
                        Button("\(v) px") { workspace.gridSpacing = Double(v) }
                    }
                }
                Menu("Grid Subdivisions") {
                    ForEach([1, 2, 4, 8], id: \.self) { v in
                        Button("\(v)") { workspace.gridSubdivisions = v }
                    }
                }
            } label: { Image(systemName: "ruler") }.menuStyle(.borderlessButton).fixedSize().help("Rulers, guides and grid")
        }.font(.system(size: 11)).controlSize(.mini).padding(.horizontal, 9).frame(height: 32)
            .onChange(of: workspace.rulers) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of: workspace.showGuides) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of: workspace.showGrid) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of: workspace.gridSpacing) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of: workspace.gridSubdivisions) { _ in workspace.canvas?.needsDisplay = true }
    }

    private var perspectiveMenu: some View {
        Menu {
            ForEach(1...3, id:\.self) { count in
                Button("\(count)-Point Perspective") { workspace.canvas?.setPerspectiveCount(count) }
            }
            Button("Fisheye Perspective") { workspace.canvas?.addFisheye() }
            if let ruler = painting.perspective {
                Divider()
                Toggle("Show Perspective Ruler", isOn:$workspace.showAssistants)
                Toggle(ruler.fisheye == nil ? "Edit Vanishing Points" : "Edit Lens Center and Radius", isOn:$workspace.editPerspective)
                if let lens = ruler.fisheye {
                    Picker("Field of View",selection:Binding(get:{ lens.fieldOfView },set:{ workspace.canvas?.setFisheyeFieldOfView($0) })) {
                        ForEach([90,120,150,180,210],id:\.self) { value in Text("\(value)°").tag(Double(value)) }
                    }
                }
                Toggle("Snap to Assistants", isOn:$workspace.snapAssistants)
                Menu("Snap Strength") {
                    ForEach([0,25,50,75,100], id:\.self) { percent in
                        Button("\(percent)%") { workspace.assistantStrength = Double(percent) / 100 }
                    }
                }
                Button("Remove Perspective Ruler") { workspace.canvas?.setPerspectiveCount(0) }
            }
        } label: { Image(systemName:"perspective") }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Perspective Ruler").help("Perspective Ruler")
            .onChange(of:workspace.showAssistants) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.editPerspective) { enabled in
                if enabled { workspace.showAssistants = true; workspace.editSymmetry = false; workspace.editGeometricRuler = false }
                workspace.canvas?.needsDisplay = true
            }
    }

    private var symmetryMenu: some View {
        Menu {
            if let ruler = painting.symmetry {
                Picker("Axes", selection:Binding(get:{ ruler.axes },set:{ count in
                    var value = ruler; value.axes = count
                    workspace.canvas?.commitStroke()
                    painting.setSymmetry(value,action:"Set Symmetry Axes")
                })) {
                    ForEach(1...12,id:\.self) { Text("\($0)").tag($0) }
                }
                Toggle("Line Symmetry", isOn:Binding(get:{ ruler.lineSymmetry },set:{ enabled in
                    var value = ruler; value.lineSymmetry = enabled
                    workspace.canvas?.commitStroke()
                    painting.setSymmetry(value,action:"Change Symmetry Mode")
                }))
                Toggle("Apply Symmetry", isOn:$workspace.snapSymmetry)
                Toggle("Show Symmetry Ruler", isOn:$workspace.showSymmetry)
                Toggle("Edit Center and Angle", isOn:$workspace.editSymmetry)
                Divider()
                Button("Remove Symmetry Ruler") { workspace.canvas?.removeSymmetry() }
            } else {
                Button("Add Symmetry Ruler") { workspace.canvas?.addSymmetry() }
            }
        } label: { Image(systemName:"arrow.left.and.right.righttriangle.left.righttriangle.right") }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Symmetry Ruler").help("Symmetry Ruler")
            .onChange(of:workspace.showSymmetry) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.snapSymmetry) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.snapAssistants) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.editSymmetry) { enabled in
                if enabled { workspace.showSymmetry = true; workspace.editPerspective = false; workspace.editGeometricRuler = false }
                workspace.canvas?.needsDisplay = true
            }
    }

    private var geometricMenu: some View {
        Menu {
            ForEach(GeometricRuler.Kind.allCases,id:\.self) { kind in
                Button(kind.rawValue) { workspace.canvas?.setGeometricRuler(kind) }
            }
            if painting.geometricRuler != nil {
                Divider()
                Toggle("Show Geometric Ruler",isOn:$workspace.showGeometricRuler)
                Toggle("Use Geometric Ruler for Snapping",isOn:$workspace.useGeometricRuler)
                Toggle("Edit Ruler Handles",isOn:$workspace.editGeometricRuler)
                Menu("Snap Strength") {
                    ForEach([0,25,50,75,100],id:\.self) { percent in
                        Button("\(percent)%") { workspace.assistantStrength = Double(percent)/100 }
                    }
                }
                Button("Remove Geometric Ruler") { workspace.canvas?.setGeometricRuler(nil) }
            }
        } label: { Image(systemName:"point.3.connected.trianglepath.dotted") }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Geometric Rulers").help("Geometric Rulers")
            .onChange(of:workspace.showGeometricRuler) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.useGeometricRuler) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.snapAssistants) { _ in workspace.canvas?.needsDisplay = true }
            .onChange(of:workspace.editGeometricRuler) { enabled in
                if enabled {
                    workspace.showGeometricRuler = true
                    workspace.editPerspective = false
                    workspace.editSymmetry = false
                }
                workspace.canvas?.needsDisplay = true
            }
    }

    private var selectionOptions: some View {
        HStack(spacing: 6) {
            Picker("Selection tool", selection: Binding(get: { workspace.selectionTool }, set: {
                workspace.canvas?.setSelectionTool($0)
            })) {
                ForEach(SelectionTool.allCases) { Text($0.rawValue).tag($0) }
            }.labelsHidden().fixedSize()
            Picker("Combine mode", selection: $workspace.selectionMode) {
                ForEach(SelectionMode.allCases) { Text($0.rawValue).tag($0) }
            }.labelsHidden().fixedSize()
            if workspace.selectionTool == .wand || workspace.selectionTool == .color {
                valueSlider("Tolerance", value: $workspace.selectionTolerance, range: 0...1, step: 0.01,
                            display: "\(Int(workspace.selectionTolerance * 100))%").frame(maxWidth: 170)
                Toggle("Sample All Layers", isOn: $workspace.selectionMerged).toggleStyle(.checkbox).fixedSize()
            } else if [.rectangle,.ellipse].contains(workspace.selectionTool) {
                Toggle("1:1", isOn: $workspace.selectionSquare).toggleStyle(.checkbox).fixedSize()
                Toggle("Fixed Size", isOn: $workspace.selectionFixed).toggleStyle(.checkbox).fixedSize()
                if workspace.selectionFixed {
                    TextField("Width", value: $workspace.selectionWidth, format: .number).frame(width: 50)
                    Text("×")
                    TextField("Height", value: $workspace.selectionHeight, format: .number).frame(width: 50)
                }
            }
            Button("Deselect") { actions.deselect() }.disabled(painting.selection == nil)
        }
    }

    private var pageStrip: some View {
        HStack(spacing:5) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:3) {
                    ForEach(Array(workspace.pages.enumerated()),id:\.element.id) { index,page in
                        Button { actions.selectPage(page.id) } label: {
                            Text("\(index+1)  \(page.name)").lineLimit(1).padding(.horizontal,7).frame(height:22)
                                .background(page.id == workspace.activePage ? accent.opacity(0.18) : .clear)
                        }.buttonStyle(.plain).help(page.name)
                    }
                }
            }
            Button { actions.addPage() } label: { Image(systemName:"plus") }.help("Add page")
            Menu {
                Button("Rename Page…") { actions.renamePage() }
                Button("Move Page Left") { actions.movePage(-1) }
                Button("Move Page Right") { actions.movePage(1) }
                Button("Export Current Page…") { actions.exportCurrentPage() }
                Divider()
                Button("Remove Page…",role:.destructive) { actions.removePage() }
            } label: { Image(systemName:"ellipsis") }
            .menuStyle(.borderlessButton).fixedSize().help("Page commands")
        }.font(.system(size:11)).controlSize(.small).padding(.horizontal,8).frame(height:27).background(chrome)
    }

    private var transformOptions: some View {
        HStack(spacing: 6) {
            Picker("Transform type", selection: $workspace.transformMode) {
                ForEach(TransformMode.allCases) { Text($0.rawValue).tag($0) }
            }.labelsHidden().fixedSize().onChange(of: workspace.transformMode) { _ in workspace.canvas?.startTransform() }
            Toggle("Outline Only", isOn: $workspace.transformOutlineOnly).toggleStyle(.checkbox).fixedSize()
                .onChange(of: workspace.transformOutlineOnly) { _ in workspace.canvas?.startTransform() }
            if workspace.transformMode == .free {
                Button("Scale…") { workspace.canvas?.editTransformScale() }.disabled(!workspace.transformActive)
            }
            Button("Apply") { workspace.canvas?.applyTransform() }.disabled(!workspace.transformActive || workspace.transformError)
            Button("Cancel") { workspace.canvas?.discardTransform() }.disabled(!workspace.transformActive)
            if workspace.transformError { Text("Invalid transform").foregroundStyle(accent) }
            else if !workspace.transformActive { Text("Select raster content").foregroundStyle(secondaryInk) }
        }
    }

    private var rasterPaintOpacity: some View {
        valueSlider("Opacity",value:$workspace.paintToolOpacity,range:0.01...1,step:0.01,
                    display:"\(Int(workspace.paintToolOpacity*100))%").frame(maxWidth:150)
    }

    private var toolRail: some View {
        VStack(spacing: 2) {
            let groups: [[PaintTool]] = [[.brush,.eraser,.picker],[.fill,.gradient,.figure,.pen,.nodes,.text],
                                         [.select,.move,.transform,.hand]]
            ForEach(groups.indices,id:\.self) { index in
                if index > 0 { Rectangle().fill(line).frame(width:25,height:1).padding(.vertical,3) }
                ForEach(groups[index],id:\.self) { tool in
                    Button {
                        workspace.canvas?.changeTool(tool)
                        focusCanvas()
                    } label: {
                        Image(systemName:tool.icon).font(.system(size:14,weight:.medium))
                            .frame(width:29,height:25)
                            .background(workspace.tool == tool ? accent.opacity(0.17) : .clear)
                            .foregroundStyle(workspace.tool == tool ? accent : secondaryInk)
                    }.buttonStyle(.plain).help("\(tool.rawValue) (\(tool.shortcut))").accessibilityLabel(tool.rawValue)
                }
            }
            Rectangle().fill(line).frame(width: 28, height: 1).padding(.vertical, 4)
            Button {
                workspace.swapColors()
                focusCanvas()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: workspace.alternate.color)).offset(x: 5, y: 5)
                    RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: workspace.pigment.color))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(secondaryInk, lineWidth: 1))
                        .offset(x: -4, y: -4)
                }.frame(width: 20, height: 20).padding(7)
            }.buttonStyle(.plain).help("Swap colors (X)").accessibilityLabel("Swap colors")
            Spacer()
            icon("arrow.left.and.right.righttriangle.left.righttriangle.right", "Mirror canvas (M)", active: workspace.mirrored) {
                workspace.mirror()
                focusCanvas()
            }
        }.padding(.vertical, 6).frame(width: 38).background(chrome)
    }

    private var divider: some View { Rectangle().fill(line).frame(width: 1) }
    private var rulerLine: some View { Rectangle().fill(line).frame(height: 1) }

    private var leftDock: some View {
        VStack(spacing:0) {
            if docks.active(.leading) != nil { dock(.leading).layoutPriority(1) }
            if docks.active(.lowerLeft) != nil {
                if docks.active(.leading) != nil {
                    resize(.lowerLeft,vertical:true,reversed:true,fallback:303,limits:165...418)
                    dock(.lowerLeft).frame(height:docks.dimension(.lowerLeft,fallback:303))
                } else { dock(.lowerLeft).layoutPriority(1) }
            }
        }.background(sidebar)
    }

    private var rightDock: some View {
        VStack(spacing: 0) {
            if docks.active(.trailing) != nil { dock(.trailing).layoutPriority(1) }
            if docks.active(.lowerRight) != nil {
                if docks.active(.trailing) != nil {
                    resize(.lowerRight, vertical: true, reversed: true, fallback: 180, limits: 130...285)
                    dock(.lowerRight).frame(height: docks.dimension(.lowerRight, fallback: 180))
                } else { dock(.lowerRight).layoutPriority(1) }
            }
        }.background(sidebar)
    }

    private func resize(_ zone: DockZone, vertical: Bool, reversed: Bool = false,
                        fallback: Double, limits: ClosedRange<Double>) -> some View {
        DockResizer(vertical: vertical, reversed: reversed, value: docks.dimension(zone, fallback: fallback), limits: limits) {
            docks.saveDimension(zone, $0)
        }
    }

    private func dock(_ zone: DockZone) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 1) {
                if let active = docks.active(zone) {
                    DockDragGrip(panel: active) { docks.move(active, to: .floating) }.frame(width: 11, height: 22)
                }
                ForEach(docks.panels(zone)) { name in
                    Button {
                        docks.pick(name, at: zone)
                    } label: {
                        Text(name.rawValue.uppercased()).font(.system(size: 9, weight: .semibold))
                            .lineLimit(1).padding(.horizontal, 7).frame(height: 24)
                            .background(docks.active(zone) == name ? raised : chrome)
                            .foregroundStyle(docks.active(zone) == name ? primaryInk : secondaryInk)
                    }.buttonStyle(.plain)
                        .onDrag { NSItemProvider(object: ("aanka.panel." + name.rawValue) as NSString) }
                        .onDrop(of: [.plainText], isTargeted: nil) { providers in
                            dropPanel(providers, zone: zone, before: name)
                        }
                        .contextMenu { placementOptions(name) }
                }
                Spacer(minLength: 1)
                if let active = docks.active(zone) { placementMenu(active) }
            }.frame(height: 25).background(chrome)
            rulerLine
            if let active = docks.active(zone) { panel(active).id(active) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(sidebar)
            .onDrop(of: [.plainText], isTargeted: nil) { dropPanel($0, zone: zone) }
    }

    private func placementMenu(_ panel: StudioPanel) -> some View {
        Menu {
            placementOptions(panel)
        } label: { Image(systemName: "ellipsis").font(.system(size: 11)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 5)
            .accessibilityLabel("Dock \(panel.rawValue)")
    }

    @ViewBuilder private func placementOptions(_ panel: StudioPanel) -> some View {
        ForEach(DockZone.allCases, id: \.self) { zone in
            Button(zone.rawValue) { docks.move(panel, to: zone) }
        }
    }

    private func dockDropEdge(_ zone: DockZone, vertical: Bool) -> some View {
        Color.clear
            .frame(width: vertical ? 7 : nil, height: vertical ? nil : 7)
            .contentShape(Rectangle())
            .onDrop(of: [.plainText], isTargeted: nil) { dropPanel($0, zone: zone) }
    }

    private func dropPanel(_ providers: [NSItemProvider], zone: DockZone, before: StudioPanel? = nil) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let text = value as? String, text.hasPrefix("aanka.panel."),
                  let panel = StudioPanel(rawValue: String(text.dropFirst(12))) else { return }
            DispatchQueue.main.async { docks.move(panel, to: zone, before: before) }
        }
        return true
    }

    @ViewBuilder private func panel(_ active: StudioPanel) -> some View {
        switch active {
        case .brushes: brushPanel
        case .color: StudioColorPanel(workspace:workspace,actions:actions)
        case .layers: layersPanel.disabled(workspace.transformActive)
        case .navigator: navigatorPanel
        case .history: historyPanel
        case .brushSettings: BrushSettingsPanel(workspace: workspace)
        }
    }

    private var brushPanel: some View {
        let tips = BrushTip.allCases.filter { brushFamily.contains($0) &&
            (search.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(search)) }
        let engines = StrokeEngine.allCases.filter { brushFamily.contains($0) &&
            (search.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(search)) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing:5) {
                TextField("Search presets", text: $search).textFieldStyle(.roundedBorder).font(.system(size: 11))
                icon("square.and.arrow.down", "Import Brushes") { actions.importBrushes() }
                icon("slider.horizontal.3", "Brush Settings") { docks.reveal(.brushSettings) }
            }.padding(.horizontal, 7).padding(.top, 5)
            Picker("Brush family",selection:$brushFamily) {
                ForEach(BrushFamily.allCases) { Text($0.rawValue).tag($0) }
            }.labelsHidden().controlSize(.small).padding(.horizontal,7)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if !tips.isEmpty {
                        Text("AANKA DEFAULTS").font(.system(size: 9, weight: .semibold)).foregroundStyle(secondaryInk).padding(.top, 6)
                    }
                    ForEach(tips, id: \.self) { tip in
                        presetRow(tip.rawValue, sample: workspace.sample(for:tip), active: workspace.tool != .eraser && workspace.imported == nil && workspace.enginePreset == nil && workspace.tip == tip) {
                            workspace.choose(tip); focusCanvas()
                        }
                    }
                    let studio = StudioPresets.brushes.filter {
                        brushFamily.contains($0.design?.engine ?? .pixel) &&
                        (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
                    }
                    if !studio.isEmpty {
                        Text("AANKA STUDIO").font(.system(size:9,weight:.semibold)).foregroundStyle(secondaryInk).padding(.top,6)
                        ForEach(studio) { brush in
                            presetRow(brush.name,sample:workspace.sample(for:brush),
                                      active:workspace.tool != .eraser && workspace.imported?.id == brush.id) {
                                workspace.choose(brush)
                                focusCanvas()
                            }
                        }
                    }

                    if !engines.isEmpty {
                        Text("BRUSH ENGINES").font(.system(size: 9,weight:.semibold)).foregroundStyle(secondaryInk).padding(.top,8)
                    }
                    ForEach(engines) { engine in
                        presetRow(engine.rawValue, sample:workspace.sample(for:engine), active:engine == .eraser ? workspace.tool == .eraser : workspace.tool != .eraser && workspace.enginePreset == engine) {
                            workspace.choose(engine); focusCanvas()
                        }
                    }
                    ForEach(brushFamily == .all || brushFamily == .imported ? Set(workspace.brushes.map(\.pack)).sorted() : [], id: \.self) { pack in
                        let brushes = workspace.brushes.filter { $0.pack == pack && (search.isEmpty ||
                            $0.name.localizedCaseInsensitiveContains(search) || pack.localizedCaseInsensitiveContains(search)) }
                        if !brushes.isEmpty {
                            Button {
                                if closedBrushFolders.contains(pack) { closedBrushFolders.remove(pack) }
                                else { closedBrushFolders.insert(pack) }
                            } label: {
                                Label(pack,systemImage:closedBrushFolders.contains(pack) && search.isEmpty ? "chevron.right" : "chevron.down")
                                    .font(.system(size:10,weight:.semibold)).frame(maxWidth:.infinity,alignment:.leading)
                            }.buttonStyle(.plain).foregroundStyle(secondaryInk).padding(.top,6)
                        }
                        ForEach(closedBrushFolders.contains(pack) && search.isEmpty ? [] : brushes) { brush in
                            presetRow(brush.name, sample:workspace.sample(for:brush), active: workspace.tool != .eraser && workspace.imported?.id == brush.id) {
                                workspace.choose(brush); focusCanvas()
                            }.contextMenu {
                                Button("Edit Preset…") { actions.editBrush(brush) }
                                Button("Remove Preset") { actions.removeBrush(brush) }
                            }
                        }
                    }
                }.padding(.horizontal, 7)
            }
        }.frame(maxHeight: .infinity)
            .onChange(of:workspace.tool) { tool in
                if tool == .eraser { brushFamily = .erase }
                else if tool == .brush && brushFamily == .erase { brushFamily = .all }
            }
    }

    private func presetRow(_ title: String, sample: BrushSampleRequest, active: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                BrushSampleView(sample:sample)
                    .frame(width:78,height:24)
                    .background(Color.black.opacity(0.16))
                    .overlay(alignment:.bottom) { Rectangle().fill(line).frame(height:1) }
                Text(title).font(.system(size:10,weight:active ? .semibold : .regular)).lineLimit(1)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            .padding(.trailing,2)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(active ? accent.opacity(0.19) : .clear)
            .overlay(alignment:.leading) { Rectangle().fill(active ? accent : .clear).frame(width:2) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title)
    }

    private var layersPanel: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                panelTitle("Layers", icon: "square.3.layers.3d")
                Spacer()
                icon("plus", "Add Raster Layer") { actions.addLayer() }.frame(width: 20)
                Menu {
                    Button("Add Fill Layer…") { actions.addFillLayer() }
                    Divider()
                    ForEach(AdjustmentKind.allCases) { kind in
                        Button(kind.rawValue) { actions.addAdjustment(kind) }
                    }
                } label: { Image(systemName:"circle.lefthalf.filled") }
                    .menuStyle(.borderlessButton).fixedSize().help("Add Fill or Adjustment Layer")
                icon("folder.badge.plus", "Add Group") { actions.addGroup() }.frame(width: 20)
                icon("point.topleft.down.to.point.bottomright.curvepath", "Add Vector Layer") { actions.addVectorLayer() }.frame(width: 20)
                icon("rectangle.inset.filled", "Add Layer Mask") {
                    if let layer = painting.activeLayer { painting.addMask(layer) }
                }.frame(width: 20).disabled(painting.activeLayer?.mask != nil)
            }
            if let layer = painting.activeLayer {
                HStack(spacing:6) {
                    if layer.kind == .adjustment {
                        Button("Edit Adjustment…") { actions.editAdjustment(layer) }.disabled(!painting.editable(layer))
                    } else {
                        Picker("Blend mode",selection:Binding(get:{ layer.blend },set:{
                            painting.change(layer,\.blend,$0,action:"Set Blend Mode")
                        })) {
                            ForEach(LayerBlend.allCases.filter { $0 != .pass || layer.kind == .group },id:\.self) {
                                Text($0.rawValue).tag($0)
                            }
                        }.labelsHidden().frame(minWidth:80,maxWidth:.infinity)
                    }
                    StudioValueTrack(label:"Layer Opacity",
                        value:Binding(get:{ layer.opacity },set:{ painting.preview(layer,\.opacity,$0) }),
                        range:0...1,step:0.01) { editing in
                        if editing { opacityStart = layer.opacity }
                        else if let previous = opacityStart {
                            painting.change(layer,\.opacity,layer.opacity,previous:previous,action:"Set Layer Opacity")
                            opacityStart = nil
                        }
                    }.frame(minWidth:40,maxWidth:100).id(layer.id)
                    Text("\(Int((layer.opacity * 100).rounded()))%")
                        .font(.system(size:10,design:.monospaced)).frame(width:32,alignment:.trailing)
                }.controlSize(.mini)
                layerOptionsBar(layer)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    layerRows
                }
            }.frame(maxHeight: .infinity)
            HStack {
                icon("square.on.square", "Duplicate layer") { painting.duplicateLayer() }
                icon("chevron.up", "Move layer up") { painting.moveLayer(1) }.disabled(painting.selected == painting.layers.last?.id)
                icon("chevron.down", "Move layer down") { painting.moveLayer(-1) }.disabled(painting.selected == painting.layers.first?.id)
                Spacer()
                icon("trash", "Delete layer") { painting.removeLayer() }.disabled(painting.layers.count <= 1)
            }
        }.padding(.horizontal, 6).padding(.vertical, 5)
    }

    private var layerRows: some View {
        let rows = painting.rows(collapsed: collapsed)
        return ForEach(rows) { row in
            let layer = row.layer
            let selected = painting.selectedIDs.contains(layer.id)
            HStack(spacing: 3) {
                Rectangle().fill(labelColor(layer.label)).frame(width: 3)
                icon(layer.visible ? "eye" : "eye.slash", layer.visible ? "Hide \(layer.name)" : "Show \(layer.name)") {
                    painting.change(layer, \.visible, !layer.visible, action: "Set Layer Visibility")
                }.frame(width: 22)
                if row.indent > 0 { Color.clear.frame(width: CGFloat(min(row.indent, 7) * 7)) }
                if layer.kind == .group {
                    icon(collapsed.contains(layer.id) ? "chevron.right" : "chevron.down", "Toggle Group") {
                        if collapsed.contains(layer.id) { collapsed.remove(layer.id) } else { collapsed.insert(layer.id) }
                    }.frame(width: 15)
                }
                LayerThumbnail(painting: painting, layer: layer, mask: false, current: painting.selected == layer.id && !painting.paintingMask)
                    .onTapGesture { selectLayer(layer, rows) }
                    .accessibilityLabel("Content thumbnail")
                if layer.mask != nil {
                    LayerThumbnail(painting: painting, layer: layer, mask: true, current: painting.selected == layer.id && painting.paintingMask)
                        .onTapGesture { painting.select(layer, mask: true); focusCanvas() }
                        .accessibilityLabel("Mask thumbnail")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(layer.name).font(.system(size: 11, weight: selected ? .semibold : .regular)).lineLimit(1)
                    HStack(spacing: 4) {
                        Text("\(Int((layer.opacity * 100).rounded()))%  " + (layer.kind == .adjustment ? "Adjustment" : layer.blend.rawValue)).lineLimit(1)
                        if layer.kind == .adjustment {
                            Image(systemName:"circle.lefthalf.filled")
                        } else if layer.kind == .fill {
                            Image(systemName:"paintpalette")
                        } else if layer.kind != .raster {
                            Image(systemName: layer.kind == .group ? "folder" : layer.kind == .text ? "textformat" : "point.topleft.down.to.point.bottomright.curvepath")
                        }
                        if layer.clipped { Image(systemName:"arrow.turn.down.right").help("Clipped") }
                        if layer.alphaLocked { Image(systemName:"checkerboard.rectangle").help("Transparent pixels locked") }
                        if layer.draftLayer { Image(systemName:"pencil.line").help("Draft layer") }
                        if layer.referenceLayer { Image(systemName:"scope").help("Reference layer") }
                        if layer.vectorMask != nil { Image(systemName:"point.topleft.down.to.point.bottomright.curvepath").help("Vector mask").opacity(layer.maskEnabled ? 1 : 0.4) }
                        if layer.rulerScope != nil { Image(systemName:"ruler").help("Ruler owner") }
                        if painting.keyLayer == layer.id { Image(systemName: "key.fill").foregroundStyle(accent) }
                    }.font(.system(size: 9)).foregroundStyle(secondaryInk)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 3).contentShape(Rectangle())
                    .onTapGesture(count: 2) { rename(layer) }
                    .onTapGesture { selectLayer(layer, rows) }
                icon(layer.locked ? "lock.fill" : "lock.open", layer.locked ? "Unlock \(layer.name)" : "Lock \(layer.name)") {
                    painting.change(layer, \.locked, !layer.locked, action: "Set Layer Lock")
                }.frame(width: 19)
            }.frame(height: 44)
                .background(selected ? accent.opacity(0.23) : raised.opacity(0.42))
                .overlay(alignment:.bottom) { Rectangle().fill(line).frame(height:1).allowsHitTesting(false) }
                .onDrag { NSItemProvider(object: ("aanka.layer." + layer.id.uuidString) as NSString) }
                .onDrop(of: [.plainText], isTargeted: nil) { providers in
                    guard let provider = providers.first else { return false }
                    provider.loadObject(ofClass: NSString.self) { value, _ in
                        guard let text = value as? String, text.hasPrefix("aanka.layer."),
                              let source = UUID(uuidString: String(text.dropFirst(12))) else { return }
                        DispatchQueue.main.async { painting.dropLayer(source, on: layer, into: layer.kind == .group) }
                    }
                    return true
                }
                .contextMenu {
                    Button("Rename") { rename(layer) }
                    if layer.kind == .fill {
                        Button("Edit Fill…") { actions.editFillLayer(layer) }.disabled(!painting.editable(layer))
                    }
                    if layer.kind == .adjustment {
                        Button("Edit Adjustment…") { actions.editAdjustment(layer) }.disabled(!painting.editable(layer))
                    }
                    Button("Set as Key Layer") { painting.keyLayer = layer.id; workspace.alignmentTarget = .key }
                    Menu("Color Label") {
                        ForEach(LayerLabel.allCases, id: \.self) { label in
                            Button(label.rawValue.capitalized) { painting.change(layer, \.label, label, action: "Set Layer Label") }
                        }
                    }
                    layerFlags(layer)
                    Menu("Masks") { maskActions(layer) }
                    Menu("Rulers") { rulerActions(layer) }
                    if layer.kind == .raster {
                        Button("Convert Empty Layer to Vector") {
                            if painting.canConvertEmptyRaster(layer) {
                                painting.change(layer,\.kind,.vector,action:"Convert to Vector Layer")
                            }
                        }.disabled(!painting.canConvertEmptyRaster(layer))
                    }
                    Button("Move to Root") { painting.dropLayer(layer.id, on: nil, into: false) }.disabled(layer.parent == nil)
                    Button("Duplicate") { painting.select(layer); painting.duplicateLayer() }
                    Button("Delete", role: .destructive) {
                        if !selected { painting.select(layer) }; painting.removeLayer()
                    }.disabled(painting.layers.count <= 1)
                }
        }
    }

    private func layerOptionsBar(_ layer: PaintLayer) -> some View {
        HStack(spacing:3) {
            icon("arrow.turn.down.right","Clip to Layer Below",active:layer.clipped) {
                painting.change(layer,\.clipped,!layer.clipped,action:"Set Clipping Mask")
            }
            icon("checkerboard.rectangle","Lock Transparent Pixels",active:layer.alphaLocked) {
                painting.change(layer,\.alphaLocked,!layer.alphaLocked,action:"Set Alpha Lock")
            }.disabled(layer.kind != .raster)
            icon("pencil.line","Set Draft Layer",active:layer.draftLayer) {
                painting.change(layer,\.draftLayer,!layer.draftLayer,action:"Set Draft Layer")
            }
            icon("scope","Set Reference Layer",active:layer.referenceLayer) {
                painting.change(layer,\.referenceLayer,!layer.referenceLayer,action:"Set Reference Layer")
            }
            Spacer(minLength:0)
            Menu { maskActions(layer) } label: { Image(systemName:"rectangle.inset.filled") }
                .menuStyle(.borderlessButton).fixedSize().help("Mask Options")
            Menu { rulerActions(layer) } label: { Image(systemName:"ruler") }
                .menuStyle(.borderlessButton).fixedSize().help("Ruler Options")
        }.controlSize(.mini)
    }

    @ViewBuilder private func layerFlags(_ layer: PaintLayer) -> some View {
        Button(layer.clipped ? "Release Clipping Mask" : "Clip to Layer Below") {
            painting.change(layer,\.clipped,!layer.clipped,action:"Set Clipping Mask")
        }
        if layer.kind == .raster {
            Button(layer.alphaLocked ? "Unlock Transparent Pixels" : "Lock Transparent Pixels") {
                painting.change(layer,\.alphaLocked,!layer.alphaLocked,action:"Set Alpha Lock")
            }
        }
        Button(layer.draftLayer ? "Clear Draft Status" : "Set as Draft Layer") {
            painting.change(layer,\.draftLayer,!layer.draftLayer,action:"Set Draft Layer")
        }
        Button(layer.referenceLayer ? "Clear Reference Status" : "Set as Reference Layer") {
            painting.change(layer,\.referenceLayer,!layer.referenceLayer,action:"Set Reference Layer")
        }
    }

    @ViewBuilder private func maskActions(_ layer: PaintLayer) -> some View {
        if layer.mask == nil {
            Button("Add Alpha Mask") { painting.addMask(layer) }.disabled(!painting.editable(layer))
            Button("Alpha Mask from Selection") { painting.addSelectionMask(layer) }
                .disabled(painting.selection == nil || !painting.editable(layer))
        }
        if layer.mask != nil || layer.vectorMask != nil {
            Button(layer.maskEnabled ? "Disable Masks" : "Enable Masks") {
                painting.change(layer,\.maskEnabled,!layer.maskEnabled,action:"Toggle Layer Masks")
            }
        }
        let source = painting.layers.first { $0.id == painting.keyLayer && $0.id != layer.id && $0.kind == .vector }
        Button("Vector Mask from Key Layer") {
            if let source { painting.setVectorMask(layer,from:source) }
        }.disabled(source?.paths.contains(where:{ $0.closed }) != true || !painting.editable(layer))
        if layer.mask != nil {
            Button("Delete Alpha Mask") { painting.removeMask(layer) }.disabled(!painting.editable(layer))
        }
        if layer.vectorMask != nil {
            Button("Delete Vector Mask") { painting.change(layer,\.vectorMask,nil,action:"Delete Vector Mask") }
                .disabled(!painting.editable(layer))
        }
    }

    @ViewBuilder private func rulerActions(_ layer: PaintLayer) -> some View {
        Menu("Add Ruler on This Layer") {
            ForEach(GeometricRuler.Kind.allCases,id:\.self) { kind in
                Button(kind.rawValue) {
                    painting.select(layer)
                    workspace.canvas?.setGeometricRuler(kind)
                    painting.setRulerScope(.layer,on:layer)
                }
            }
        }
        Menu("Ruler Scope") {
            ForEach(LayerRulerScope.allCases) { scope in
                Button(scope.rawValue) { painting.setRulerScope(scope,on:layer) }
            }
        }.disabled(painting.geometricRuler == nil && painting.perspective == nil && painting.symmetry == nil)
        if layer.rulerScope != nil {
            Button(layer.rulerInsideMask ? "Allow Snapping Outside Mask" : "Snap Inside Mask Only") {
                painting.change(layer,\.rulerInsideMask,!layer.rulerInsideMask,action:"Set Ruler Mask Scope")
            }.disabled(layer.mask == nil && layer.vectorMask == nil)
            Button("Detach Ruler from Layer") { painting.setRulerScope(nil,on:layer) }
        }
    }

    private func selectLayer(_ layer: PaintLayer, _ rows: [LayerRow]) {
        painting.select(layer, modifiers: NSEvent.modifierFlags, displayed: rows.map(\.id))
        focusCanvas()
    }

    private func labelColor(_ label: LayerLabel) -> Color {
        switch label {
        case .none: .clear
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .violet: .purple
        case .gray: .gray
        }
    }

    private var navigatorPanel: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let space = proxy.size
                let scale = min(space.width / CGFloat(painting.width), space.height / CGFloat(painting.height))
                let size = CGSize(width: CGFloat(painting.width) * scale, height: CGFloat(painting.height) * scale)
                if let navigatorImage, scale > 0 {
                    let viewport = workspace.visibleArea.intersection(CGRect(x: 0, y: 0, width: painting.width, height: painting.height))
                    ZStack(alignment: .topLeading) {
                        Image(decorative: navigatorImage, scale: 1).resizable().frame(width: size.width, height: size.height)
                        if !viewport.isNull {
                            Rectangle().strokeBorder(accent, lineWidth: 1.5)
                                .frame(width: viewport.width * scale, height: viewport.height * scale)
                                .offset(x: viewport.minX * scale, y: viewport.minY * scale)
                        }
                    }.frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            workspace.canvas?.center(on: CGPoint(x: value.location.x / scale, y: value.location.y / scale))
                        })
                        .position(x: space.width / 2, y: space.height / 2)
                }
            }
            HStack {
                icon("minus", "Zoom Out") { workspace.canvas?.changeZoom(0.8) }
                Text("\(Int((workspace.zoom * 100).rounded()))%").font(.system(size: 10, design: .monospaced))
                icon("plus", "Zoom In") { workspace.canvas?.changeZoom(1.25) }
                Spacer()
                icon("arrow.up.left.and.arrow.down.right", "Fit Canvas") { workspace.canvas?.fit() }
            }
        }.padding(7).task(id: painting.contentVersion) { navigatorImage = painting.navigatorImage() }
    }

    private var historyPanel: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(Array(painting.historyNames.enumerated()), id: \.offset) { index, title in
                    Button {
                        workspace.canvas?.commitStroke()
                        painting.jumpHistory(to: index)
                    } label: {
                        HStack {
                            Image(systemName: index == painting.historyPosition ? "arrowtriangle.right.fill" : "clock")
                            Text(title)
                            Spacer()
                        }.font(.system(size: 11)).padding(5).frame(maxWidth: .infinity)
                         .background(index == painting.historyPosition ? accent.opacity(0.2) : .clear)
                         .foregroundStyle(index > painting.historyPosition ? secondaryInk.opacity(0.6) : primaryInk)
                    }.buttonStyle(.plain)
                }
            }.padding(5)
        }.frame(maxHeight: .infinity)
    }

    private var statusBar: some View {
        HStack(spacing: 9) {
            Text("\(painting.width) × \(painting.height) px   ·   RGB/\(painting.depth)")
            Circle().fill(secondaryInk.opacity(0.7)).frame(width: 3, height: 3)
            Text(workspace.tool == .brush ? workspace.brushTitle : workspace.tool.rawValue)
            Spacer()
            icon("minus", "Zoom out (⌘−)") { workspace.canvas?.changeZoom(0.8) }
            Menu {
                Button("Fit Canvas") { workspace.canvas?.fit() }
                ForEach([25, 50, 100, 200, 400], id: \.self) { value in
                    Button("\(value)%") { workspace.canvas?.setZoom(Double(value) / 100) }
                }
            } label: {
                Text("\(Int((workspace.zoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 40)
            }.menuStyle(.borderlessButton).fixedSize().help("Canvas zoom")
            icon("plus", "Zoom in (⌘+)") { workspace.canvas?.changeZoom(1.25) }
            icon("arrow.up.left.and.arrow.down.right", "Fit canvas (⌘0)") { workspace.canvas?.fit() }
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(secondaryInk)
            .padding(.horizontal, 10).frame(height: 25)
    }

    private func valueSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                             display: String, editing: @escaping (Bool) -> Void = { _ in }) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 59, alignment: .leading)
            StudioValueTrack(label:title,value:value,range:range,step:step,editing:editing)
            Text(display).monospacedDigit().frame(width: 43, alignment: .trailing).foregroundStyle(primaryInk)
        }.font(.system(size: 11)).foregroundStyle(secondaryInk).frame(height: 22)
    }

    private func panelTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.system(size: 12, weight: .semibold))
    }

    private func icon(_ symbol: String, _ label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? accent : secondaryInk)
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }.buttonStyle(CompactButton()).help(label).accessibilityLabel(label)
    }

    private func rename(_ layer: PaintLayer) { name = layer.name; renaming = layer }
    private func focusCanvas() { workspace.canvas?.window?.makeFirstResponder(workspace.canvas); workspace.canvas?.updateCursor() }


}

private struct CompactButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? 1 : 0.30)
            .background(configuration.isPressed ? raised : .clear)
    }
}

private struct LayerThumbnail: View {
    @ObservedObject var painting: Painting
    let layer: PaintLayer
    let mask: Bool
    let current: Bool
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 2).resizable().interpolation(.medium) }
            else { Rectangle().fill(raised) }
        }.frame(width: 40, height: 36)
            .overlay(Rectangle().strokeBorder(current ? accent : line, lineWidth: 1))
            .opacity(mask && !layer.maskEnabled ? 0.42 : 1)
            .task(id: painting.contentVersion) { image = painting.thumbnail(layer, mask: mask) }
    }
}

private struct DockResizer: View {
    let vertical: Bool
    let reversed: Bool
    let value: Double
    let limits: ClosedRange<Double>
    let update: (Double) -> Void
    @State private var start: Double?

    var body: some View {
        Rectangle().fill(line)
            .frame(width: vertical ? nil : 4, height: vertical ? 4 : nil)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set() }
                else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { event in
                    if start == nil { start = value }
                    let delta = vertical ? event.translation.height : event.translation.width
                    let size = (start ?? value) + (reversed ? -delta : delta)
                    update(min(limits.upperBound, max(limits.lowerBound, size)))
                }.onEnded { _ in start = nil })
    }
}
