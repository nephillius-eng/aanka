import AppKit
import SwiftUI

enum StudioCommand: String, CaseIterable, Identifiable, Codable {
    case new, open, save, saveAs, importImage, importBrush, exportPNG, exportPSD, exportSVG
    case undo, redo, addLayer, addGroup, fit, actual, zoomIn, zoomOut, mirror
    case select, quickMask, transform, selectAll, deselect, inverseSelection, reselect
    case brush, eraser, picker, hand, move, pen, nodes, text, fill, gradient, figure, swap, resetColor, temporaryHand, sizeDown, sizeUp
    var id: Self { self }

    var title: String {
        switch self {
        case .new: "New Drawing"
        case .open: "Open Drawing"
        case .save: "Save"
        case .saveAs: "Save As"
        case .importImage: "Import Image as Layer"
        case .importBrush: "Import Photoshop Brushes"
        case .exportPNG: "Export PNG"
        case .exportPSD: "Export Photoshop PSD"
        case .exportSVG: "Export SVG Paths"
        case .undo: "Undo"
        case .redo: "Redo"
        case .addLayer: "Add Raster Layer"
        case .addGroup: "Add Group"
        case .fit: "Fit Canvas"
        case .actual: "Actual Size"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .mirror: "Mirror Canvas"
        case .select: "Selection Tool"
        case .quickMask: "Quick Mask"
        case .transform: "Transform"
        case .selectAll: "Select Entire Canvas"
        case .deselect: "Deselect"
        case .reselect: "Reselect"
        case .inverseSelection: "Inverse Selection"
        case .brush: "Brush Tool"
        case .eraser: "Eraser Tool"
        case .picker: "Eyedropper Tool"
        case .hand: "Hand Tool"
        case .move: "Move Tool"
        case .pen: "Pen Tool"
        case .nodes: "Edit Nodes"
        case .text: "Text Tool"
        case .fill: "Fill Tool"
        case .gradient: "Gradient Tool"
        case .figure: "Figure Tool"
        case .swap: "Swap Foreground and Background"
        case .resetColor: "Reset Colors"
        case .temporaryHand: "Temporary Hand"
        case .sizeDown: "Decrease Brush Size"
        case .sizeUp: "Increase Brush Size"
        }
    }

    var category: String {
        switch self {
        case .new, .open, .save, .saveAs, .importImage, .importBrush, .exportPNG, .exportPSD, .exportSVG: "File"
        case .undo, .redo: "Edit"
        case .addLayer, .addGroup: "Layer"
        case .fit, .actual, .zoomIn, .zoomOut, .mirror: "View"
        case .transform, .selectAll, .deselect, .reselect, .inverseSelection: "Selection"
        default: "Tools"
        }
    }

    var isCanvas: Bool { category == "Tools" || self == .mirror }

    var defaultKey: KeyBinding {
        let key: String
        let flags: NSEvent.ModifierFlags
        switch self {
        case .new: key = "n"; flags = .command
        case .open: key = "o"; flags = .command
        case .save: key = "s"; flags = .command
        case .saveAs: key = "s"; flags = [.command, .shift]
        case .exportPNG: key = "e"; flags = [.command, .shift]
        case .undo: key = "z"; flags = .command
        case .redo: key = "z"; flags = [.command, .shift]
        case .addLayer: key = "n"; flags = [.command, .shift]
        case .fit: key = "0"; flags = .command
        case .actual: key = "1"; flags = .command
        case .zoomIn: key = "="; flags = .command
        case .zoomOut: key = "-"; flags = .command
        case .mirror: key = "m"; flags = []
        case .select: key = "r"; flags = []
        case .quickMask: key = "q"; flags = []
        case .transform: key = "t"; flags = .command
        case .selectAll: key = "a"; flags = .command
        case .deselect: key = "d"; flags = .command
        case .reselect: key = "d"; flags = [.command,.shift]
        case .inverseSelection: key = "i"; flags = [.command,.shift]
        case .brush: key = "b"; flags = []
        case .eraser: key = "e"; flags = []
        case .picker: key = "i"; flags = []
        case .hand: key = "h"; flags = []
        case .move: key = "v"; flags = []
        case .pen: key = "p"; flags = []
        case .nodes: key = "a"; flags = []
        case .text: key = "t"; flags = []
        case .fill: key = "f"; flags = []
        case .gradient: key = "g"; flags = []
        case .figure: key = "u"; flags = []
        case .swap: key = "x"; flags = []
        case .resetColor: key = "d"; flags = []
        case .temporaryHand: key = " "; flags = []
        case .sizeDown: key = "["; flags = []
        case .sizeUp: key = "]"; flags = []
        default: key = ""; flags = []
        }
        return KeyBinding(key: key, flags: flags.rawValue)
    }
}

struct KeyBinding: Equatable, Codable {
    var key: String
    var flags: UInt

    init(key: String, flags: UInt) { self.key = key; self.flags = flags }

    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let characters = event.charactersIgnoringModifiers?.lowercased(), characters.count == 1,
              let scalar = characters.unicodeScalars.first,
              (scalar.value >= 32 && scalar.value < 127) || (0xF700...0xF746).contains(scalar.value) else { return nil }
        self.init(key: characters, flags: flags.rawValue)
    }

    var label: String {
        guard !key.isEmpty else { return "Unassigned" }
        let mask = NSEvent.ModifierFlags(rawValue: flags)
        let modifiers = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return modifiers.compactMap { mask.contains($0.0) ? $0.1 : nil }.joined() + (key == " " ? "Space" : key.uppercased())
    }
}

final class CommandRegistry: ObservableObject {
    @Published private var overrides: [StudioCommand: KeyBinding]
    private var items: [StudioCommand: NSMenuItem] = [:]

    init() {
        let data = UserDefaults.standard.data(forKey: "aanka.shortcuts")
        overrides = data.flatMap { try? JSONDecoder().decode([StudioCommand: KeyBinding].self, from: $0) } ?? [:]
    }

    subscript(_ command: StudioCommand) -> KeyBinding { overrides[command] ?? command.defaultKey }

    func bindMenu(_ item: NSMenuItem, to command: StudioCommand) {
        items[command] = item
        refresh()
    }

    private func refresh() {
        for (command, item) in items {
            let binding = self[command]
            item.keyEquivalent = command.isCanvas && binding.flags == 0 ? "" : binding.key
            item.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: binding.flags)
        }
    }

    func conflicts(_ command: StudioCommand, binding: KeyBinding) -> StudioCommand? {
        guard !binding.key.isEmpty else { return nil }
        return StudioCommand.allCases.first { $0 != command && self[$0] == binding }
    }

    func assign(_ command: StudioCommand, key: KeyBinding) {
        if let other = conflicts(command, binding: key) { overrides[other] = KeyBinding(key: "", flags: 0) }
        overrides[command] = key
        save()
    }

    func reset(_ command: StudioCommand) { assign(command, key: command.defaultKey) }
    func resetAll() { overrides.removeAll(); save() }

    func matches(_ command: StudioCommand, event: NSEvent) -> Bool {
        guard let key = KeyBinding(event) else { return false }
        return self[command] == key
    }

    func canvasCommand(for event: NSEvent) -> StudioCommand? {
        StudioCommand.allCases.first { $0.isCanvas && matches($0, event: event) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(overrides) { UserDefaults.standard.set(data, forKey: "aanka.shortcuts") }
        refresh()
    }
}

struct ShortcutEditor: View {
    @ObservedObject var registry: CommandRegistry
    @State private var query = ""
    @State private var recording: StudioCommand?
    @State private var pending: KeyBinding?
    @State private var conflict: StudioCommand?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search commands", text: $query).textFieldStyle(.roundedBorder)
            List {
                ForEach(["File", "Edit", "Layer", "Selection", "View", "Tools"], id: \.self) { group in
                    let commands = StudioCommand.allCases.filter { $0.category == group &&
                        (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
                    if !commands.isEmpty {
                        Section(group) {
                            ForEach(commands) { command in
                                HStack {
                                    Text(command.title)
                                    Spacer()
                                    if recording == command {
                                        ShortcutRecorder { key in capture(key, for: command) }.frame(width: 125, height: 19)
                                    } else {
                                        Button(registry[command].label) { recording = command }.frame(width: 125)
                                    }
                                    Button("Reset") { capture(command.defaultKey, for: command) }.disabled(registry[command] == command.defaultKey)
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Restore All Defaults") { registry.resetAll(); recording = nil }
                Spacer()
                if recording != nil { Button("Cancel Recording") { recording = nil } }
            }
        }.padding(11).frame(minWidth: 485, minHeight: 420)
            .alert("Replace existing shortcut?", isPresented: Binding(get: { conflict != nil }, set: {
                if !$0 { conflict = nil; pending = nil; recording = nil }
            })) {
                Button("Cancel", role: .cancel) { conflict = nil; pending = nil; recording = nil }
                Button("Replace") {
                    if let recording, let pending { registry.assign(recording, key: pending) }
                    conflict = nil; pending = nil; recording = nil
                }
            } message: {
                Text("This shortcut is assigned to \(conflict?.title ?? "another command").")
            }
    }

    private func capture(_ key: KeyBinding, for command: StudioCommand) {
        if let conflict = registry.conflicts(command, binding: key) {
            recording = command
            pending = key
            self.conflict = conflict
        } else {
            registry.assign(command, key: key)
            recording = nil
        }
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    let captured: (KeyBinding) -> Void

    func makeNSView(context: Context) -> RecordingField {
        let field = RecordingField()
        field.stringValue = "Press shortcut…"
        field.alignment = .center
        field.isBezeled = true
        field.isEditable = false
        field.captured = captured
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }

    func updateNSView(_ view: RecordingField, context: Context) { view.captured = captured }

    final class RecordingField: NSTextField {
        var captured: ((KeyBinding) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, let key = KeyBinding(event) else { return false }
            captured?(key)
            return true
        }
        override func keyDown(with event: NSEvent) {
            if let key = KeyBinding(event) { captured?(key) }
            else { super.keyDown(with: event) }
        }
    }
}
