import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class AankaDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let workspace = Workspace()
    let docks = DockLayout()
    private var shortcutsWindow: NSWindow?
    private var tabletMonitor: Any?
    private weak var selectionMenu: NSMenu?
    private var rasterizer: SVGRasterizer?
    private let psdType = UTType(filenameExtension: "psd") ?? .image
    private let abrType = UTType(filenameExtension: "abr") ?? UTType(filenameExtension: "abr", conformingTo: .data) ?? .data
    private var painting: Painting { workspace.painting }
    private var window: NSWindow?
    private var pendingURL: URL?
    private var closing = false
    private lazy var recovery = try? RecoveryStore()
    private var recoveryTimer: Timer?
    private var recoveryStamp: RecoveryStamp?
    private var recoveryWriting = false

    private struct RecoveryStamp: Equatable {
        var revisions: [UUID]
        var pageIDs: [UUID]
        var pageNames: [String]
        var selected: UUID?
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1216, height: 828),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Aanka"
        window.minSize = CGSize(width: 820, height: 590)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = NSColor(srgbRed: 0.125, green: 0.122, blue: 0.139, alpha: 1)
        window.contentViewController = NSHostingController(rootView: StudioHost(workspace:workspace,docks:docks,actions:self))
        docks.makeContent = { [weak self] panel in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(StudioHost(workspace:self.workspace,docks:self.docks,actions:self,floating:panel))
        }
        self.window = window
        workspace.editLettering = { [weak self] in self?.placeOrEditText(at:$0) }
        tabletMonitor = NSEvent.addLocalMonitorForEvents(matching:[
            .tabletPoint, .tabletProximity, .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp
        ]) { [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow,
                  event.window == nil || event.window === window, let canvas = self.workspace.canvas else { return event }
            if event.type == .tabletProximity || (event.type != .tabletPoint && event.subtype == .tabletProximity) {
                canvas.tabletProximityChanged(event)
            } else if event.type == .tabletPoint {
                canvas.tabletPointReceived(event)
            }
            return event
        }
        configureMenu()
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            window.setContentSize(CGSize(width: max(830, min(1216, visible.width - 70)),
                                         height: max(590, min(828, visible.height - 98))))
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        docks.restore()
        if let pendingURL { open(pendingURL); self.pendingURL = nil }
        else {
            DispatchQueue.main.async { [weak self] in self?.offerRecovery(announceEmpty:false) }
        }
        recoveryTimer = Timer.scheduledTimer(withTimeInterval:30,repeats:true) { [weak self] _ in
            self?.checkpointRecovery()
        }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in self?.workspace.canvas?.fit() }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard let path = filenames.first else { return }
        let url = URL(fileURLWithPath: path)
        if window == nil { pendingURL = url }
        else { open(url) }
        sender.reply(toOpenOrPrint: .success)
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === window { workspace.canvas?.commitStroke() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let tabletMonitor { NSEvent.removeMonitor(tabletMonitor) }
        recoveryTimer?.invalidate()
        recovery?.finish()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        workspace.canvas?.commitStroke()
        closing = confirmReplacement()
        return closing
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if closing { return .terminateNow }
        workspace.canvas?.commitStroke()
        return confirmReplacement() ? .terminateNow : .terminateCancel
    }

    private func configureMenu() {
        let bar = NSMenu()
        NSApp.mainMenu = bar
        let application = menu("Aanka", in: bar)
        application.addItem(withTitle: "About Aanka", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "Quit Aanka", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = menu("File", in: bar)
        item("New Drawing…", #selector(newDrawing), command: .new, in: file)
        item("Open…", #selector(openDrawing), command: .open, in: file)
        item("Recover Last Session…", #selector(recoverLastSession), in:file)
        item("Start Book from Drawing", #selector(startBook), in: file)
        item("Add Blank Page", #selector(addPage), in: file)
        item("Import Drawing as Page…", #selector(importBookPage), in: file)
        item("Export Current Page…", #selector(exportCurrentPage), in: file)
        item("Import Image as Layer…", #selector(importImage), command: .importImage, in: file)
        item("Import Brushes…", #selector(importBrushes), command: .importBrush, in: file)
        item("Import Installed Clip Studio Brushes…", #selector(importInstalledClipStudioBrushes), in:file)
        file.addItem(.separator())
        item("Save", #selector(saveDrawing), command: .save, in: file)
        item("Save As…", #selector(saveAs), command: .saveAs, in: file)
        item("Export PNG…", #selector(exportPNG), command: .exportPNG, in: file)
        item("Export Photoshop PSD…", #selector(exportPSD), command: .exportPSD, in: file)
        item("Export SVG Paths…", #selector(exportSVG), command: .exportSVG, in: file)
        file.addItem(.separator())
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = menu("Edit", in: bar)
        item("Undo", #selector(undo), command: .undo, in: edit)
        item("Redo", #selector(redo), command: .redo, in: edit)
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")


        edit.addItem(.separator())
        item("Keyboard Shortcuts…", #selector(showShortcuts), in: edit)
        let layer = menu("Layer", in: bar)
        item("Add Raster Layer", #selector(addLayer), command: .addLayer, in: layer)
        item("Add Group", #selector(addGroup), command: .addGroup, in: layer)
        item("Add Vector Layer", #selector(addVectorLayer), in: layer)
        let correction = NSMenuItem(title:"Add Adjustment",action:nil,keyEquivalent:"")
        let correctionMenu = NSMenu(title:"Add Adjustment")
        for (index,kind) in AdjustmentKind.allCases.enumerated() {
            let item = NSMenuItem(title:kind.rawValue,action:#selector(addAdjustmentCommand(_:)),keyEquivalent:"")
            item.target = self
            item.tag = index
            correctionMenu.addItem(item)
        }
        correction.submenu = correctionMenu
        layer.addItem(correction)
        item("Edit Adjustment…", #selector(editAdjustmentCommand), in:layer)
        item("Add Fill Layer…", #selector(addFillLayer), in:layer)
        item("Edit Fill Layer…", #selector(editSelectedFillLayer), in:layer)
        item("Edit Text Layer…", #selector(editActiveText), in: layer)
        item("Rasterize Text Layer", #selector(rasterizeActiveText), in: layer)
        item("Duplicate Layer", #selector(duplicateLayer), in: layer)
        item("Delete Layer", #selector(deleteLayer), in: layer)

        let alignItem = NSMenuItem(title: "Align and Distribute", action: nil, keyEquivalent: "")
        let alignMenu = NSMenu(title: alignItem.title)
        for (index, action) in AlignmentAction.allCases.enumerated() {
            let item = alignMenu.addItem(withTitle: action.rawValue, action: #selector(alignFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        alignItem.submenu = alignMenu
        layer.addItem(alignItem)

        let selection = menu("Selection", in: bar)
        item("Select All", #selector(selectEntireCanvas), command: .selectAll, in: selection)
        item("Deselect", #selector(deselect), command: .deselect, in: selection)
        item("Reselect", #selector(reselect), command: .reselect, in: selection)
        item("Inverse Selection", #selector(inverseSelection), command: .inverseSelection, in: selection)
        selection.addItem(.separator())
        item("Free Transform", #selector(transformSelection), command: .transform, in: selection)
        item("Quick Mask", #selector(quickMask), in: selection)
        for (index, action) in SelectionRefinement.allCases.enumerated() {
            let item = selection.addItem(withTitle: action.rawValue + "…", action: #selector(refineSelection(_:)), keyEquivalent: "")
            item.target = self; item.tag = index
        }
        selection.addItem(.separator())
        item("Clear Pixels Inside Selection", #selector(clearSelectedPixels), in: selection)
        item("Save Selection to Channel…", #selector(saveSelection), in: selection)
        selection.addItem(NSMenuItem(title:"Load Selection Channel", action:nil,keyEquivalent:""))
        selection.addItem(NSMenuItem(title:"Delete Selection Channel", action:nil,keyEquivalent:""))
        self.selectionMenu = selection
        selection.delegate = self

        let view = menu("View", in: bar)
        item("Fit Canvas", #selector(fit), command: .fit, in: view)
        item("Actual Size", #selector(actualSize), command: .actual, in: view)
        item("Zoom In", #selector(zoomIn), command: .zoomIn, in: view)
        item("Zoom Out", #selector(zoomOut), command: .zoomOut, in: view)
        item("Mirror Canvas", #selector(mirror), command: .mirror, in: view)
        item("Show Rulers", #selector(toggleRulers), in: view)
        item("Show Guides", #selector(toggleGuides), in: view)
        item("Show Grid", #selector(toggleGrid), in: view)
        item("Enable Snapping", #selector(toggleSnap), in: view)
        item("Tablet Input Monitor", #selector(toggleTabletMonitor), in: view)
        view.addItem(.separator())
        view.addItem(withTitle: "Toggle Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        let windows = menu("Window", in: bar)
        NSApp.windowsMenu = windows
        for (index, panel) in StudioPanel.allCases.enumerated() {
            let item = windows.addItem(withTitle: panel.rawValue, action: #selector(revealPanel(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
        }
        windows.addItem(.separator())
        item("Save Workspace", #selector(saveWorkspace), in: windows)
        item("Load Saved Workspace", #selector(loadWorkspace), in: windows)
        item("Reset Workspace", #selector(resetWorkspace), in: windows)

    }

    @objc private func toggleTabletMonitor() {
        workspace.showTabletInput.toggle()
    }

    private func menu(_ title: String, in bar: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        bar.addItem(item)
        item.submenu = menu
        return menu
    }

    private func item(_ title: String, _ selector: Selector, key: String = "",
                      modifiers: NSEvent.ModifierFlags = .command, command: StudioCommand? = nil, in menu: NSMenu) {
        let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
        if let command { workspace.shortcuts.bindMenu(item, to: command) }
    }

    @objc func undo() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            editor.undoManager?.undo()
            return
        }
        workspace.canvas?.commitStroke()
        workspace.canvas?.discardTransform()
        painting.undo()
    }

    @objc func redo() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            editor.undoManager?.redo()
            return
        }
        workspace.canvas?.commitStroke()
        workspace.canvas?.discardTransform()
        painting.redo()
    }

    @objc private func selectEntireCanvas() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable { editor.selectAll(nil); return }
        workspace.canvas?.discardTransform()
        let all = SelectionMask(width:painting.width,height:painting.height,defaultCoverage:255)
        painting.setSelection(all, action:"Select All")
    }
    @objc func deselect() {
        workspace.canvas?.discardTransform()
        painting.setSelection(nil, action:"Deselect")
    }
    @objc private func reselect() {
        workspace.canvas?.discardTransform()
        if let selection = painting.lastSelection { painting.setSelection(selection, action:"Reselect") }
    }
    @objc private func inverseSelection() {
        workspace.canvas?.discardTransform()
        let mask = painting.selection ?? SelectionMask(width:painting.width,height:painting.height,defaultCoverage:255)
        painting.setSelection(mask.inverted(), action:"Inverse Selection")
    }
    @objc private func transformSelection() {
        workspace.transformMode = .free
        workspace.transformOutlineOnly = false
        workspace.canvas?.changeTool(.transform)
        window?.makeFirstResponder(workspace.canvas)
    }
    @objc private func quickMask() { workspace.canvas?.toggleQuickMask() }
    @objc private func clearSelectedPixels() {
        workspace.canvas?.discardTransform()
        painting.deleteSelectedPixels()
    }
    @objc private func refineSelection(_ item: NSMenuItem) {
        workspace.canvas?.discardTransform()
        guard let mask = painting.selection, SelectionRefinement.allCases.indices.contains(item.tag) else { return }
        let action = SelectionRefinement.allCases[item.tag]
        let alert = NSAlert()
        alert.messageText = action.rawValue + " Selection"
        alert.informativeText = "Radius in pixels"
        alert.addButton(withTitle:"Apply"); alert.addButton(withTitle:"Cancel")
        let field = NSTextField(string:"4")
        field.frame = CGRect(x:0,y:0,width:135,height:24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        painting.setSelection(mask.refined(action, radius: field.integerValue), action:action.rawValue + " Selection")
    }
    @objc private func saveSelection() {
        workspace.canvas?.discardTransform()
        guard painting.selectionChannels.count < 32, painting.selection?.isEmpty == false else { return }
        let alert = NSAlert()
        alert.messageText = "Save Selection Channel"
        alert.addButton(withTitle:"Save"); alert.addButton(withTitle:"Cancel")
        let field = NSTextField(string:"Selection \(painting.selectionChannels.count + 1)")
        field.frame = CGRect(x:0,y:0,width:195,height:24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if !name.isEmpty { painting.saveSelectionChannel(String(name.prefix(150))) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === selectionMenu else { return }
        for (name, action) in [("Load Selection Channel", #selector(loadSelectionChannel(_:))),
                               ("Delete Selection Channel", #selector(deleteSelectionChannel(_:)))] {
            let submenu = NSMenu(title:name)
            if painting.selectionChannels.isEmpty {
                let empty = NSMenuItem(title:"No Saved Channels",action:nil,keyEquivalent:"")
                empty.isEnabled = false
                submenu.addItem(empty)
            }
            for channel in painting.selectionChannels {
                let item = submenu.addItem(withTitle:channel.name,action:action,keyEquivalent:"")
                item.target = self; item.representedObject = channel.id
            }
            menu.item(withTitle:name)?.submenu = submenu
        }
    }
    @objc private func loadSelectionChannel(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, let channel = painting.selectionChannels.first(where:{ $0.id == id }) else { return }
        workspace.canvas?.discardTransform()
        painting.setSelection(channel.mask, action:"Load Selection Channel")
    }
    @objc private func deleteSelectionChannel(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { painting.removeSelectionChannel(id) }
    }

    @objc func addLayer() { workspace.canvas?.discardTransform(); workspace.canvas?.commitStroke(); painting.addLayer() }
    @objc func addGroup() { workspace.canvas?.discardTransform(); workspace.canvas?.commitStroke(); painting.addLayer(kind: .group) }
    private func placeOrEditText(at point: CGPoint) {
        if let layer = painting.layers.reversed().first(where:{
            $0.kind == .text && painting.editable($0) && (painting.contentBounds($0)?.contains(point) ?? false)
        }) {
            painting.select(layer)
            editActiveText()
            return
        }
        let editor = LetteringEditor()
        guard var value = editor.edit(nil,origin:point,defaultWidth:max(16,min(420,Double(painting.width)-point.x)),
                                      pigment:workspace.pigment) else { return }
        let title = value.content.split(whereSeparator:\.isNewline).first.map { String($0.prefix(36)) } ?? "Text"
        let layer = PaintLayer(title,kind:.text)
        painting.addLayer(layer,kind:.text,prepare:{ offset in
            value.origin = CGPoint(x:point.x-offset.x,y:point.y-offset.y)
            layer.lettering = value
        })
    }

    @objc func editActiveText() {
        guard let layer = painting.activeLayer, painting.editable(layer), let content = layer.lettering,
              let value = LetteringEditor().edit(content,origin:content.origin,defaultWidth:420,pigment:workspace.pigment)
        else { return }
        painting.change(layer,\.lettering,value,action:"Edit Text")
    }

    @objc func rasterizeActiveText() {
        guard let layer = painting.activeLayer, painting.editable(layer), layer.kind == .text else { return }
        do { try painting.rasterizeText(layer) }
        catch { present(error) }
    }

    @objc func addVectorLayer() { workspace.canvas?.discardTransform(); workspace.canvas?.commitStroke(); painting.addLayer(kind: .vector) }
    func align(_ action: AlignmentAction) { workspace.canvas?.commitStroke(); painting.align(action, target: workspace.alignmentTarget) }

    @objc private func alignFromMenu(_ sender: NSMenuItem) {
        if AlignmentAction.allCases.indices.contains(sender.tag) { align(AlignmentAction.allCases[sender.tag]) }
    }
    @objc private func toggleRulers() { workspace.rulers.toggle(); workspace.canvas?.needsDisplay = true }
    @objc private func toggleGuides() { workspace.showGuides.toggle(); workspace.canvas?.needsDisplay = true }
    @objc private func toggleGrid() { workspace.showGrid.toggle(); workspace.canvas?.needsDisplay = true }
    @objc private func toggleSnap() { workspace.snap.toggle() }
    @objc private func revealPanel(_ sender: NSMenuItem) {
        if StudioPanel.allCases.indices.contains(sender.tag) { docks.reveal(StudioPanel.allCases[sender.tag]) }
    }
    @objc private func saveWorkspace() { docks.savePreset() }
    @objc private func loadWorkspace() { docks.usePreset() }
    @objc private func resetWorkspace() { docks.reset() }
    @objc private func showShortcuts() {
        if let shortcutsWindow { shortcutsWindow.makeKeyAndOrderFront(nil); return }
        let panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 580, height: 510),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "Keyboard Shortcuts"
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: ShortcutEditor(registry: workspace.shortcuts))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        shortcutsWindow = panel
    }

    @objc private func addAdjustmentCommand(_ sender: NSMenuItem) {
        if AdjustmentKind.allCases.indices.contains(sender.tag) { addAdjustment(AdjustmentKind.allCases[sender.tag]) }
    }

    @objc private func editAdjustmentCommand() {
        if let layer = painting.activeLayer { editAdjustment(layer) }
    }

    func addAdjustment(_ kind: AdjustmentKind) {
        workspace.canvas?.discardTransform()
        workspace.canvas?.commitStroke()
        painting.addAdjustment(kind)
    }

    func editAdjustment(_ layer: PaintLayer) {
        guard let existing = layer.adjustment, painting.editable(layer) else { return }
        let draft = AdjustmentDraft(existing)
        let alert = NSAlert()
        alert.messageText = existing.kind.rawValue
        alert.addButton(withTitle:"Apply")
        alert.addButton(withTitle:"Cancel")
        let view = NSHostingView(rootView:AdjustmentDraftView(draft:draft))
        view.setFrameSize(view.fittingSize)
        alert.accessoryView = view
        guard alert.runModal() == .alertFirstButtonReturn, draft.settings.valid else { return }
        painting.change(layer,\.adjustment,draft.settings,action:"Edit Adjustment")
    }

    @objc func addFillLayer() {
        workspace.canvas?.discardTransform()
        workspace.canvas?.commitStroke()
        let foreground = UInt32(workspace.pigment.hex,radix:16) ?? 0
        let background = UInt32(workspace.alternate.hex,radix:16) ?? 0xFFFFFF
        let start = LayerFill(kind:.solid,foreground:foreground,background:background)
        guard let fill = chooseLayerFill(start,title:"Add Fill Layer") else { return }
        let layer = PaintLayer(fill.kind.rawValue,kind:.fill)
        layer.fill = fill
        painting.addLayer(layer,kind:.fill)
    }

    @objc private func editSelectedFillLayer() {
        if let layer = painting.activeLayer { editFillLayer(layer) }
    }

    func editFillLayer(_ layer: PaintLayer) {
        guard let fill = layer.fill,painting.editable(layer),
              let updated = chooseLayerFill(fill,title:"Edit Fill Layer") else { return }
        painting.change(layer,\.fill,updated,action:"Edit Fill Layer")
    }

    private func chooseLayerFill(_ fill: LayerFill,title: String) -> LayerFill? {
        let draft = FillDraft(fill)
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle:"Apply")
        alert.addButton(withTitle:"Cancel")
        let view = NSHostingView(rootView:FillEditor(draft:draft))
        view.setFrameSize(CGSize(width:270,height:127))
        alert.accessoryView = view
        let colors = NSColorPanel.shared
        let previous = colors.worksWhenModal
        colors.worksWhenModal = true
        defer { colors.worksWhenModal = previous }
        guard alert.runModal() == .alertFirstButtonReturn,draft.settings.valid else { return nil }
        return draft.settings
    }

    @objc private func duplicateLayer() { workspace.canvas?.discardTransform(); workspace.canvas?.commitStroke(); painting.duplicateLayer() }
    @objc private func deleteLayer() { workspace.canvas?.discardTransform(); workspace.canvas?.commitStroke(); painting.removeLayer() }
    @objc private func fit() { workspace.canvas?.fit() }
    @objc private func actualSize() { workspace.canvas?.setZoom(1) }
    @objc private func zoomIn() { workspace.canvas?.changeZoom(1.25) }
    @objc private func zoomOut() { workspace.canvas?.changeZoom(0.8) }
    @objc private func mirror() { workspace.mirror() }

    @objc func newDrawing() {
        let alert = NSAlert()
        alert.messageText = "New Drawing"
        alert.informativeText = "Choose a canvas size in pixels."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        let widthLabel = NSTextField(labelWithString: "Width")
        let heightLabel = NSTextField(labelWithString: "Height")
        let width = NSTextField(string: "1600")
        let height = NSTextField(string: "1100")
        width.frame.size.width = 96
        height.frame.size.width = 96
        let depth = NSPopUpButton(frame: .zero, pullsDown: false)
        depth.addItems(withTitles: ["8-bit RGB", "16-bit RGB"])
        let grid = NSGridView(views: [[widthLabel, width], [heightLabel, height], [NSTextField(labelWithString: "Color"), depth]])
        grid.columnSpacing = 12
        grid.rowSpacing = 8
        grid.frame = CGRect(x: 0, y: 0, width: 188, height: 92)
        alert.accessoryView = grid
        alert.window.initialFirstResponder = width
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard (1...DrawingFiles.maximumSide).contains(width.integerValue),
              (1...DrawingFiles.maximumSide).contains(height.integerValue)
        else { present(DrawingFileError.tooLarge); return }
        finishPageEditing()
        guard confirmReplacement() else { return }
        leaveBook()
        painting.reset(width: width.integerValue, height: height.integerValue,
                       layers: [PaintLayer("Layer 1")], url: nil, clean: true, depth: depth.indexOfSelectedItem == 1 ? 16 : 8)
    }

    @objc func openDrawing() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [DrawingFiles.projectType, BookFiles.type, psdType, .svg, .image]
        panel.message = "Open an Aanka drawing or an image."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    private func install(_ contents: DrawingContents, url: URL? = nil, clean: Bool = false) {
        finishPageEditing()
        guard confirmReplacement() else { return }
        leaveBook()
        painting.install(contents,url:url,clean:clean)
    }

    private func open(_ url: URL) {
        do {
            switch url.pathExtension.lowercased() {
            case "aankabook":
                let book = try BookFiles.load(url)
                finishPageEditing()
                guard confirmReplacement() else { return }
                workspace.pages = book.pages
                workspace.bookURL = url
                workspace.bookStructureChanged = false
                workspace.activePage = nil
                selectPage(book.pages.first(where:{ $0.id == book.selected })?.id ?? book.pages[0].id)
            case "aanka":
                install(try DrawingFiles.load(url), url: url, clean: true)
            case "psd":
                do {
                    let (drawing, warnings) = try PSDCodec.read(url)
                    if warnings.isEmpty { install(drawing) }
                    else { try openPSDComposite(url, details: warningText(warnings)) }
                } catch BinaryError.unsupported(let details) {
                    try openPSDComposite(url, details: details)
                }
            case "svg": try openSVG(url, intoDocument: false)
            default:
                let (layer, width, height, depth, profile) = try DrawingFiles.decodedImage(url)
                install(DrawingContents(width: width, height: height, layers: [layer], depth: depth, profile: profile))
            }
        } catch { present(error) }
    }

    private func openPSDComposite(_ url: URL, details: String) throws {
        guard confirm("Open a flattened PSD copy?", details: details +
                      "\n\nAanka can open the embedded composite if this file contains one.",
                      button: "Open Composite") else { return }
        let (layer, width, height, depth, profile) = try DrawingFiles.decodedImage(url)
        install(DrawingContents(width: width, height: height, layers: [layer], depth: depth, profile: profile))
    }

    @objc private func importImage() {
        workspace.canvas?.discardTransform()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.svg, .image]
        panel.message = "Place the image at the top-left of the canvas."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if url.pathExtension.lowercased() == "svg" { try openSVG(url, intoDocument: true); return }
            let (layer, _, _) = try DrawingFiles.imageLayer(url, maxWidth: painting.width, maxHeight: painting.height,
                                                          depth: painting.depth, colorSpace: painting.colorSpace)
            workspace.canvas?.commitStroke()
            painting.addLayer(layer)
        } catch { present(error) }
    }

    private func openSVG(_ url: URL, intoDocument: Bool) throws {
        guard rasterizer == nil else { return }
        let source = try SVGSource(url: url)
        let alert = NSAlert()
        alert.messageText = "Rasterize SVG"
        alert.informativeText = "Choose the output size in pixels. External resources are omitted."
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        let width = NSTextField(string: String(intoDocument ? painting.width : source.width))
        let height = NSTextField(string: String(intoDocument ? painting.height : source.height))
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Width"), width],
                                      [NSTextField(labelWithString: "Height"), height]])
        grid.columnSpacing = 12; grid.rowSpacing = 8
        grid.frame = CGRect(x: 0, y: 0, width: 182, height: 58)
        alert.accessoryView = grid
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let w = width.integerValue, h = height.integerValue
        guard (1...8192).contains(w), (1...8192).contains(h), w * h <= 16_777_216
        else { throw DrawingFileError.tooLarge }
        let renderer = SVGRasterizer(source: source, width: w, height: h)
        rasterizer = renderer
        let document = painting.revision
        renderer.render { [weak self] result in
            guard let self else { return }
            self.rasterizer = nil
            do {
                guard !intoDocument || self.painting.revision == document else {
                    throw BinaryError.unsupported("The drawing changed while Aanka rasterized the SVG. Import it again into the current drawing.")
                }
                let depth = intoDocument ? self.painting.depth : 8
                let space = intoDocument ? self.painting.colorSpace : paintSpace
                let raster = try DrawingFiles.rasterize(result.get(), name: url.deletingPathExtension().lastPathComponent,
                                                       width: w, height: h, depth: depth, space: space)
                if intoDocument { self.painting.addLayer(raster) }
                else { self.install(DrawingContents(width: w, height: h, layers: [raster])) }
            } catch { self.present(error) }
        }
    }

    @objc func importBrushes() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [abrType,UTType(filenameExtension:"sut",conformingTo:.data) ?? .data]
        panel.allowsMultipleSelection = true
        panel.message = "Import Photoshop ABR packs or Clip Studio Paint SUT brushes."
        guard panel.runModal() == .OK else { return }
        var imported: [ImportedBrush] = []
        var messages: [String] = []
        for url in panel.urls {
            let type = url.pathExtension.lowercased()
            guard type == "abr" || type == "sut" else { continue }
            do {
                let pack = try type == "abr" ? ABRReader.load(url) : SUTReader.load(url)
                imported += pack.brushes
                messages += pack.warnings.map { url.lastPathComponent + ": " + $0 }
            } catch { messages.append(url.lastPathComponent + ": " + error.localizedDescription) }
        }
        do {
            if !imported.isEmpty, !messages.isEmpty {
                let review = NSAlert()
                review.messageText = "Review Brush Import"
                review.informativeText = warningText(messages)
                review.addButton(withTitle:"Import \(imported.count) Brushes")
                review.addButton(withTitle:"Cancel")
                guard review.runModal() == .alertFirstButtonReturn else { return }
            }
            if !imported.isEmpty {
                let new = workspace.brushes + imported
                try BrushLibrary.save(new)
                workspace.brushes = new
                workspace.choose(imported[0])
                docks.reveal(.brushes)
            }
            if imported.isEmpty && !messages.isEmpty { report("No Brushes Imported",details:warningText(messages)) }
        } catch { present(error) }
    }

    @objc private func importInstalledClipStudioBrushes() {
        guard let installation = InstalledClipStudio.local else {
            report("Clip Studio Brush Library Unavailable",details:"Aanka could not find the installed Clip Studio Paint brush database.")
            return
        }
        do {
            let result = try installation.readBrushes()
            let incoming = BrushLibrary.newInstalledBrushes(result.brushes,existing:workspace.brushes)
            if !incoming.isEmpty {
                let library = workspace.brushes + incoming
                try BrushLibrary.save(library)
                workspace.brushes = library
                workspace.choose(incoming[0])
                docks.reveal(.brushes)
            }
            let summary = "Added \(incoming.count) brushes. \(result.brushes.count-incoming.count) were already in Aanka."
            let warnings = result.warnings.isEmpty ? "" : "\n\n" + warningText(result.warnings)
            report("Clip Studio Brush Import",details:summary + warnings)
        } catch { present(error) }
    }

    func editBrush(_ brush: ImportedBrush) {
        let alert = NSAlert()
        alert.messageText = "Brush Preset"
        alert.informativeText = brush.name
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let size = NSTextField(string: String(format: "%.0f", brush.diameter))
        let spacing = NSTextField(string: String(format: "%.0f", brush.spacing * 100))
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Size (px)"), size],
                                      [NSTextField(labelWithString: "Spacing (%)"), spacing]])
        grid.columnSpacing = 12; grid.rowSpacing = 8
        grid.frame = CGRect(x: 0, y: 0, width: 182, height: 58)
        alert.accessoryView = grid
        guard alert.runModal() == .alertFirstButtonReturn,
              let index = workspace.brushes.firstIndex(where: { $0.id == brush.id }) else { return }
        guard (1...300).contains(size.doubleValue), (1...500).contains(spacing.doubleValue) else {
            report("Invalid Preset Settings", details: "Enter a size from 1 to 300 pixels and spacing from 1 to 500 percent.")
            return
        }
        var styles = workspace.brushes
        styles[index].diameter = size.doubleValue
        styles[index].spacing = spacing.doubleValue / 100
        do {
            try BrushLibrary.save(styles)
            workspace.brushes = styles
            if workspace.imported?.id == brush.id { workspace.choose(styles[index]) }
        } catch { present(error) }
    }

    func removeBrush(_ brush: ImportedBrush) {
        let new = workspace.brushes.filter { $0.id != brush.id }
        do {
            try BrushLibrary.save(new)
            workspace.brushes = new
            if workspace.imported?.id == brush.id { workspace.choose(.ink) }
        } catch { present(error) }
    }

    @objc func exportPSD() {
        workspace.canvas?.discardTransform()
        workspace.canvas?.finishPath(closed: false)
        workspace.canvas?.commitStroke()
        if painting.layers.contains(where:{ $0.kind == .adjustment || $0.kind == .fill }) {
            guard confirm("Export a flattened PSD copy?",details:"This preserves rendered fills and adjustments in a single raster layer. Save an Aanka drawing to retain editable layers.",
                          button:"Export Flattened PSD"),
                  let url = exportLocation(type:psdType,extension:"psd") else { return }
            do { try PSDCodec.write(painting.flattenedForExchange(),to:url) }
            catch { present(error) }
            return
        }
        var warnings: [String] = []
        if painting.layers.contains(where:{ ($0.kind == .vector && !$0.paths.isEmpty) || $0.lettering != nil }) {
            warnings.append("Vector paths and text will be rasterized in the PSD copy.")
        }
        if painting.layers.contains(where:{ $0.vectorMask != nil }) {
            warnings.append("Editable vector masks will be exported as pixel masks.")
        }
        if painting.layers.contains(where:{ $0.draftLayer || $0.referenceLayer || $0.alphaLocked || $0.rulerScope != nil }) {
            warnings.append("Draft layers export hidden. Reference tags, alpha locks, and ruler assignments stay in the Aanka project.")
        }
        if !warnings.isEmpty && !confirm("Review PSD Export",details:warningText(warnings),button:"Export PSD") { return }
        guard let url = exportLocation(type: psdType, extension: "psd") else { return }
        do { try PSDCodec.write(painting, to: url) }
        catch { present(error) }
    }

    @objc func exportSVG() {
        workspace.canvas?.discardTransform()
        workspace.canvas?.finishPath(closed: false)
        guard painting.layers.contains(where: { $0.kind == .vector && !$0.paths.isEmpty }) else {
            report("No Vector Paths", details: "Create a path on a vector layer with the Pen tool before exporting SVG.")
            return
        }
        var warnings: [String] = []
        if painting.layers.contains(where: { $0.lettering != nil }) { warnings.append("Text layers will be omitted.") }
        if painting.layers.contains(where: { $0.kind == .adjustment || $0.kind == .fill }) {
            warnings.append("Live fills and color adjustments apply only to rendered exports.")
        }
        if painting.layers.contains(where: { $0.kind == .raster && !$0.tiles.isEmpty }) { warnings.append("Raster layers will be omitted.") }
        if painting.layers.contains(where: { $0.kind != .raster && ($0.mask != nil || $0.clipped || ($0.blend != .normal && $0.blend != .pass)) }) {
            warnings.append("Raster masks, clipping, and blend modes will be omitted.")
        }
        if !warnings.isEmpty && !confirm("Export vector paths only?", details: warningText(warnings), button: "Export SVG") { return }
        guard let url = exportLocation(type: .svg, extension: "svg") else { return }
        do { try SVGWriter.write(painting, to: url) }
        catch { present(error) }
    }

    func createPalette(_ name: String) {
        do { try workspace.addPalette(ColorPalette(name:name,swatches:[])) }
        catch { present(error) }
    }

    func importPalette() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = PaletteFormat.allCases.compactMap { UTType(filenameExtension:$0.rawValue) }
        guard panel.runModal() == .OK, let url = panel.url,
              let format = PaletteFormat(rawValue:url.pathExtension.lowercased()) else { return }
        do {
            let bytes = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard bytes <= 4*1024*1024 else { throw DrawingFileError.tooLarge }
            let result = try format.decode(Data(contentsOf:url),filename:url.deletingPathExtension().lastPathComponent)
            guard !result.palette.swatches.isEmpty else {
                throw BinaryError.unsupported("The palette contains no supported swatches.")
            }
            var warnings: [String] = []
            if result.omitted > 0 { warnings.append("\(result.omitted) unsupported entries will be omitted.") }
            if result.converted > 0 { warnings.append("\(result.converted) CMYK, Lab, or spot colors will become sRGB swatches.") }
            if result.flattenedGroups { warnings.append("Swatch groups will be combined into one palette.") }
            if !warnings.isEmpty && !confirm("Import Palette?",details:warningText(warnings),button:"Import") { return }
            try workspace.addPalette(result.palette)
        } catch { present(error) }
    }

    func exportPalette(_ format: PaletteFormat) {
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension:format.rawValue) { panel.allowedContentTypes = [type] }
        let palette = workspace.activePalette
        panel.nameFieldStringValue = palette.name.replacingOccurrences(of:"/",with:"-")+"."+format.rawValue
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try format.encode(palette).write(to:url,options:.atomic) }
        catch { present(error) }
    }

    private func exportLocation(type: UTType, extension suffix: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = painting.title + "." + suffix
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func warningText(_ messages: [String]) -> String {
        let displayed = messages.prefix(10).joined(separator: "\n")
        return messages.count <= 10 ? displayed : displayed + "\n\(messages.count - 10) more items."
    }

    private func confirm(_ title: String, details: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func report(_ title: String, details: String) {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = details
        alert.runModal()
    }

    private func finishPageEditing() {
        workspace.canvas?.finishPath(closed:false)
        workspace.canvas?.commitStroke()
        workspace.canvas?.discardTransform()
    }

    private func leaveBook() {
        guard !workspace.pages.isEmpty else { return }
        workspace.pages = []
        workspace.activePage = nil
        workspace.bookURL = nil
        workspace.bookStructureChanged = false
        workspace.painting = Painting()
    }

    @objc func startBook() {
        guard workspace.pages.isEmpty else { return }
        finishPageEditing()
        let page = BookPage(name:painting.url == nil ? "Page 1" : String(painting.title.prefix(128)),painting:painting)
        workspace.pages = [page]
        workspace.activePage = page.id
        workspace.bookStructureChanged = true
    }

    func selectPage(_ id: UUID) {
        guard id != workspace.activePage, let page = workspace.pages.first(where:{ $0.id == id }) else { return }
        finishPageEditing()
        workspace.activePage = id
        workspace.painting = page.painting
        workspace.quickMask = false
        workspace.editPerspective = false
        workspace.editSymmetry = false
        workspace.editGeometricRuler = false
        workspace.useGeometricRuler = painting.geometricRuler != nil
    }

    @objc func addPage() {
        guard workspace.pages.count < BookFiles.limit else { present(DrawingFileError.tooLarge); return }
        let source = painting
        let page = Painting()
        page.reset(width:source.width,height:source.height,layers:[PaintLayer("Layer 1")],url:nil,clean:true,
                   depth:source.depth,profile:source.profile)
        insertPage(BookPage(name:"Page \(workspace.pages.isEmpty ? 2 : workspace.pages.count+1)",painting:page))
    }

    @objc private func importBookPage() {
        guard workspace.pages.count < BookFiles.limit else { present(DrawingFileError.tooLarge); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [DrawingFiles.projectType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let page = Painting()
            page.install(try DrawingFiles.load(url),clean:true)
            insertPage(BookPage(name:String(url.deletingPathExtension().lastPathComponent.prefix(128)),painting:page))
        } catch { present(error) }
    }

    private func insertPage(_ page: BookPage) {
        startBook()
        let index = workspace.pages.firstIndex { $0.id == workspace.activePage }
        workspace.pages.insert(page,at:index.map { $0+1 } ?? workspace.pages.count)
        workspace.bookStructureChanged = true
        selectPage(page.id)
    }

    func renamePage() {
        guard let i = workspace.pages.firstIndex(where:{ $0.id == workspace.activePage }) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Page"
        alert.addButton(withTitle:"Rename"); alert.addButton(withTitle:"Cancel")
        let field = NSTextField(string:workspace.pages[i].name)
        field.frame.size.width = 240
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, name.utf16.count <= 256, name != workspace.pages[i].name else { return }
        workspace.pages[i].name = name
        workspace.bookStructureChanged = true
    }

    func movePage(_ direction: Int) {
        guard let index = workspace.pages.firstIndex(where:{ $0.id == workspace.activePage }),
              workspace.pages.indices.contains(index+direction) else { return }
        workspace.pages.swapAt(index,index+direction)
        workspace.bookStructureChanged = true
    }

    func removePage() {
        guard workspace.pages.count > 1, let index = workspace.pages.firstIndex(where:{ $0.id == workspace.activePage }),
              confirm("Remove this page?",details:"The page will be removed from the book.",button:"Remove") else { return }
        let next = workspace.pages[index == 0 ? 1 : index-1].id
        selectPage(next)
        workspace.pages.remove(at:index)
        workspace.bookStructureChanged = true
    }

    @objc func exportCurrentPage() {
        finishPageEditing()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [DrawingFiles.projectType]
        let name = workspace.pages.first(where:{ $0.id == workspace.activePage })?.name ?? painting.title
        panel.nameFieldStringValue = name.replacingOccurrences(of:"/",with:"-")+".aanka"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DrawingFiles.save(painting,to:url) }
        catch { present(error) }
    }

    private func saveBook(chooseLocation: Bool) -> Bool {
        var url = chooseLocation ? nil : workspace.bookURL
        if url == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [BookFiles.type]
            panel.nameFieldStringValue = (workspace.bookURL?.deletingPathExtension().lastPathComponent ?? "Untitled Book")+".aankabook"
            guard panel.runModal() == .OK else { return false }
            url = panel.url
        }
        guard let url else { return false }
        do {
            try BookFiles.save(workspace.pages,selected:workspace.activePage,to:url)
            workspace.pages.forEach { $0.painting.markPageSaved() }
            workspace.bookURL = url
            workspace.bookStructureChanged = false
            clearRecovery()
            return true
        } catch { present(error); return false }
    }

    @objc func saveDrawing() { _ = save(chooseLocation: false) }
    @objc private func saveAs() { _ = save(chooseLocation: true) }

    private func save(chooseLocation: Bool) -> Bool {
        finishPageEditing()
        if !workspace.pages.isEmpty { return saveBook(chooseLocation:chooseLocation) }
        var url = chooseLocation ? nil : painting.url
        if url == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [DrawingFiles.projectType]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = painting.title + ".aanka"
            guard panel.runModal() == .OK else { return false }
            url = panel.url
        }
        guard let url else { return false }
        do {
            try DrawingFiles.save(painting, to: url)
            painting.markSaved(url)
            clearRecovery()
            return true
        } catch {
            present(error)
            return false
        }
    }

    @objc func exportPNG() {
        workspace.canvas?.discardTransform()
        workspace.canvas?.commitStroke()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = painting.title + ".png"
        let white = NSButton(checkboxWithTitle: "Include white background", target: nil, action: nil)
        white.state = .on
        white.frame = CGRect(x: 10, y: 0, width: 220, height: 25)
        let footer = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 34))
        footer.addSubview(white)
        panel.accessoryView = footer
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DrawingFiles.png(painting, to: url, white: white.state == .on) }
        catch { present(error) }
    }

    @objc private func recoverLastSession() { offerRecovery(announceEmpty:true) }

    private var hasUnsavedWork: Bool {
        workspace.pages.isEmpty ? painting.modified :
            workspace.bookStructureChanged || workspace.pages.contains { $0.painting.modified }
    }

    private var currentRecoveryStamp: RecoveryStamp {
        let pages = workspace.pages
        return RecoveryStamp(revisions:pages.isEmpty ? [painting.revision] : pages.map { $0.painting.revision },
            pageIDs:pages.map(\.id),pageNames:pages.map(\.name),selected:workspace.activePage)
    }

    private func checkpointRecovery() {
        guard let recovery, !recoveryWriting, !closing, NSApp.modalWindow == nil else { return }
        guard hasUnsavedWork else {
            if recoveryStamp != nil { clearRecovery() }
            return
        }
        guard workspace.canvas?.isEditingForRecovery != true else { return }
        let stamp = currentRecoveryStamp
        guard recoveryStamp != stamp else { return }
        let snapshot: RecoverySnapshot = workspace.pages.isEmpty ? .drawing(painting.recoveryCopy()) :
            .book(workspace.pages.map { BookPage(id:$0.id,name:$0.name,painting:$0.painting.recoveryCopy()) },
                  selected:workspace.activePage)
        recoveryWriting = true
        recoveryStamp = stamp
        recovery.checkpoint(snapshot) { [weak self] saved in
            guard let self else { return }
            self.recoveryWriting = false
            if !saved && self.recoveryStamp == stamp { self.recoveryStamp = nil }
        }
    }

    private func clearRecovery() {
        recoveryStamp = nil
        recovery?.clear()
    }

    private func offerRecovery(announceEmpty: Bool) {
        guard let recovery, let candidate = recovery.latest() else {
            if announceEmpty { report("No Recoverable Session",details:"Aanka found no checkpoint from a closed session.") }
            return
        }
        let title = candidate.isBook ? "Recover Unsaved Book?" : "Recover Unsaved Drawing?"
        let date = candidate.modified.formatted(date:.abbreviated,time:.shortened)
        guard confirm(title,details:"Aanka found a checkpoint saved on \(date). It opens as an unsaved copy.",
                      button:"Recover") else { return }
        finishPageEditing()
        guard confirmReplacement() else { return }
        do {
            if candidate.isBook {
                let book = try BookFiles.load(candidate.url)
                try recovery.adopt(candidate)
                workspace.pages = book.pages
                workspace.bookURL = nil
                workspace.bookStructureChanged = true
                workspace.activePage = nil
                if let page = book.pages.first(where:{ $0.id == book.selected }) ?? book.pages.first {
                    selectPage(page.id)
                }
            } else {
                let drawing = try DrawingFiles.load(candidate.url)
                try recovery.adopt(candidate)
                leaveBook()
                painting.install(drawing,clean:false)
            }
            recoveryStamp = currentRecoveryStamp
        } catch { present(error) }
    }

    private func confirmReplacement() -> Bool {
        let isBook = !workspace.pages.isEmpty
        guard hasUnsavedWork else { return true }
        let title = isBook ? workspace.bookURL?.deletingPathExtension().lastPathComponent ?? "Untitled Book" : painting.title
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(title)”?"
        alert.informativeText = "Save the drawing to keep the changes you made."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(chooseLocation: false)
        case .alertThirdButtonReturn:
            clearRecovery()
            return true
        default: return false
        }
    }

    private func present(_ error: Error) { NSAlert(error: error).runModal() }
}

extension AankaDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(editSelectedFillLayer):
            return painting.activeLayer.map { $0.fill != nil && painting.editable($0) } ?? false
        case #selector(quickMask): menuItem.state = workspace.quickMask ? .on : .off; return true
        case #selector(deselect), #selector(refineSelection(_:)), #selector(clearSelectedPixels): return painting.selection != nil
        case #selector(saveSelection): return painting.selection?.isEmpty == false
        case #selector(reselect): return painting.lastSelection != nil
        case #selector(toggleGrid): menuItem.state = workspace.showGrid ? .on : .off; return true
        case #selector(toggleRulers): menuItem.state = workspace.rulers ? .on : .off; return true
        case #selector(toggleGuides): menuItem.state = workspace.showGuides ? .on : .off; return true
        case #selector(toggleSnap): menuItem.state = workspace.snap ? .on : .off; return true
        case #selector(undo):
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable { return true }
            return painting.canUndo
        case #selector(redo):
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable { return true }
            return painting.canRedo
        case #selector(deleteLayer): return painting.layers.count > 1
        case #selector(startBook): return workspace.pages.isEmpty
        case #selector(addPage), #selector(importBookPage): return workspace.pages.count < BookFiles.limit
        default: return true
        }
    }
}
