import AppKit
import SwiftUI

enum StudioPanel: String, Codable, CaseIterable, Identifiable {
    case brushes = "Brush Presets", color = "Color", layers = "Layers"
    case navigator = "Navigator", history = "History", brushSettings = "Brush Settings"
    var id: Self { self }
}

enum DockZone: String, Codable, CaseIterable {
    case leading = "Left Dock", trailing = "Right Dock", lowerRight = "Lower Right Dock", lowerLeft = "Lower Left Dock"
    case upper = "Top Dock", lower = "Bottom Dock", floating = "Float Panel", hidden = "Hide Panel"
    var isDock: Bool { self != .floating && self != .hidden }
}

struct DockConfiguration: Codable {
    var zones: [StudioPanel: DockZone]
    var order: [StudioPanel]
    var selected: [DockZone: StudioPanel]
    var dimensions: [DockZone: Double]?

    static let standard = DockConfiguration(
        zones: [.brushes: .leading, .color: .leading, .layers: .trailing,
                .navigator: .lowerRight, .history: .lowerRight, .brushSettings: .lowerLeft],
        order: StudioPanel.allCases, selected: [.leading: .brushes, .trailing: .layers, .lowerRight: .navigator],
        dimensions: nil
    )
}

final class DockLayout: ObservableObject {
    @Published var configuration: DockConfiguration {
        didSet { persist(configuration, key: "aanka.workspace.layout") }
    }

    private var windows: [StudioPanel: NSPanel] = [:]
    private let preferences = UserDefaults.standard
    var makeContent: ((StudioPanel) -> AnyView)?

    init() {
        if let data = UserDefaults.standard.data(forKey: "aanka.workspace.layout"),
           let saved = try? JSONDecoder().decode(DockConfiguration.self, from: data) {
            var layout = saved
            let new = StudioPanel.allCases.filter { !layout.order.contains($0) }
            layout.order.append(contentsOf: new)
            for panel in new { layout.zones[panel] = DockConfiguration.standard.zones[panel] }
            configuration = layout
        } else {
            configuration = .standard
        }
    }

    func panels(_ zone: DockZone) -> [StudioPanel] {
        configuration.order.filter { configuration.zones[$0] == zone }
    }

    func active(_ zone: DockZone) -> StudioPanel? {
        let available = panels(zone)
        if let selected = configuration.selected[zone], available.contains(selected) { return selected }
        return available.first
    }

    func pick(_ panel: StudioPanel, at zone: DockZone) {
        configuration.selected[zone] = panel
    }

    func move(_ panel: StudioPanel, to zone: DockZone, before target: StudioPanel? = nil) {
        let oldZone = configuration.zones[panel]
        if zone != .floating { windows.removeValue(forKey: panel)?.orderOut(nil) }
        configuration.zones[panel] = zone
        if !configuration.order.contains(panel) { configuration.order.append(panel) }
        if let target, target != panel {
            var ordered = configuration.order.filter { $0 != panel }
            if let index = ordered.firstIndex(of: target) { ordered.insert(panel, at: index) }
            configuration.order = ordered
        }
        if zone.isDock { pick(panel, at: zone) }
        if zone == .floating { showFloating(panel) }
        if let oldZone, oldZone != zone, configuration.selected[oldZone] == panel {
            configuration.selected[oldZone] = panels(oldZone).first
        }
    }

    func reveal(_ panel: StudioPanel) {
        let zone = configuration.zones[panel] ?? .hidden
        if zone == .hidden { move(panel, to: DockConfiguration.standard.zones[panel] ?? .trailing) }
        else if zone == .floating { showFloating(panel) }
        else { pick(panel, at: zone) }
    }

    func reset() { apply(.standard) }
    func restore() { panels(.floating).forEach(showFloating) }

    func savePreset() { persist(configuration, key: "aanka.workspace.saved") }

    func usePreset() {
        guard let data = preferences.data(forKey: "aanka.workspace.saved"),
              let saved = try? JSONDecoder().decode(DockConfiguration.self, from: data) else { return }
        apply(saved)
    }

    private func apply(_ configuration: DockConfiguration) {
        for window in windows.values { window.orderOut(nil) }
        windows.removeAll()
        self.configuration = configuration
        restore()
    }

    func dimension(_ zone: DockZone, fallback: Double) -> Double {
        configuration.dimensions?[zone] ?? fallback
    }

    func saveDimension(_ zone: DockZone, _ size: Double) {
        var values = configuration.dimensions ?? [:]
        values[zone] = size
        configuration.dimensions = values
    }

    private func showFloating(_ panel: StudioPanel) {
        if let window = windows[panel] { window.makeKeyAndOrderFront(nil); return }
        guard let content = makeContent?(panel) else { return }
        let window = NSPanel(contentRect: CGRect(x: 160, y: 160, width: 316, height: 365),
                             styleMask: [.titled, .closable, .resizable, .utilityWindow],
                             backing: .buffered, defer: false)
        window.title = panel.rawValue
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = true
        window.minSize = CGSize(width: 210, height: 170)
        window.contentViewController = NSHostingController(rootView: content)
        window.setFrameAutosaveName("Aanka.Float." + panel.rawValue)
        windows[panel] = window
        window.makeKeyAndOrderFront(nil)
    }

    private func persist(_ value: DockConfiguration, key: String) {
        if let data = try? JSONEncoder().encode(value) { preferences.set(data, forKey: key) }
    }
}

struct DockDragGrip: NSViewRepresentable {
    let panel: StudioPanel
    let undock: () -> Void

    func makeNSView(context: Context) -> DockGripView { DockGripView() }

    func updateNSView(_ view: DockGripView, context: Context) {
        view.panel = panel
        view.undock = undock
    }

    final class DockGripView: NSView, NSDraggingSource {
        var panel = StudioPanel.layers
        var undock: (() -> Void)?
        private var initial: CGPoint?

        override func draw(_ dirtyRect: NSRect) {
            NSColor(white: 0.47, alpha: 1).setFill()
            for y in [bounds.midY - 3, bounds.midY, bounds.midY + 3] {
                NSBezierPath(ovalIn: CGRect(x: bounds.midX - 0.8, y: y, width: 1.6, height: 1.6)).fill()
            }
        }

        override func mouseDown(with event: NSEvent) { initial = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let initial, hypot(event.locationInWindow.x - initial.x, event.locationInWindow.y - initial.y) > 3 else { return }
            self.initial = nil
            let pasteboard = NSPasteboardItem()
            pasteboard.setString("aanka.panel." + panel.rawValue, forType: .string)
            let item = NSDraggingItem(pasteboardWriter: pasteboard)
            let caption = NSImage(size: CGSize(width: 100, height: 24), flipped: false) { rect in
                NSColor(white: 0.18, alpha: 0.95).setFill()
                rect.fill()
                (self.panel.rawValue as NSString).draw(at: CGPoint(x: 6, y: 5), withAttributes: [
                    .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 10, weight: .semibold)
                ])
                return true
            }
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(CGRect(origin: CGPoint(x: point.x - 6, y: point.y - 12), size: caption.size), contents: caption)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .copy : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            guard operation.isEmpty, !NSApp.windows.contains(where: { $0.isVisible && $0.frame.contains(screenPoint) }) else { return }
            DispatchQueue.main.async { [undock] in undock?() }
        }
    }
}
