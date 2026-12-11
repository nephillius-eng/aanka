import AppKit

struct CanvasGuide: Equatable, Codable, Identifiable {
    var id = UUID()
    var vertical: Bool
    var position: Double
}

struct VectorPath: Equatable, Codable, Identifiable {
    var id = UUID()
    var nodes: [VectorNode]
    var closed = false
    var stroke: UInt32 = 0x292421
    var fill: UInt32?
    var width = 3.0

    var shape: CGPath {
        let shape = CGMutablePath()
        guard let first = nodes.first else { return shape }
        shape.move(to: first.point)
        func segment(_ a: VectorNode, _ b: VectorNode) {
            if a.outgoing != nil || b.incoming != nil {
                shape.addCurve(to: b.point, control1: a.outgoing ?? a.point, control2: b.incoming ?? b.point)
            } else { shape.addLine(to: b.point) }
        }
        for (a, b) in zip(nodes, nodes.dropFirst()) { segment(a, b) }
        if closed && nodes.count > 1 {
            segment(nodes[nodes.count - 1], first)
            shape.closeSubpath()
        }
        return shape
    }
}

struct VectorNode: Equatable, Codable {
    var point: CGPoint
    var incoming: CGPoint?
    var outgoing: CGPoint?
}

enum AlignmentTarget: String, CaseIterable, Identifiable {
    case selection = "Selection", canvas = "Canvas", key = "Key Layer"
    var id: Self { self }
}

enum AlignmentAction: String, CaseIterable, Identifiable {
    case left = "Align Left", centerX = "Align Horizontal Centers", right = "Align Right"
    case top = "Align Top", centerY = "Align Vertical Centers", bottom = "Align Bottom"
    case gapX = "Distribute Horizontal Spacing", gapY = "Distribute Vertical Spacing"
    var id: Self { self }

    var horizontal: Bool { self == .left || self == .centerX || self == .right || self == .gapX }
    var distributing: Bool { self == .gapX || self == .gapY }

    var icon: String {
        switch self {
        case .left: "align.horizontal.left"
        case .centerX: "align.horizontal.center"
        case .right: "align.horizontal.right"
        case .top: "align.vertical.top"
        case .centerY: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        case .gapX: "distribute.horizontal.center"
        case .gapY: "distribute.vertical.center"
        }
    }
}

struct LayerRow: Identifiable {
    let layer: PaintLayer
    let indent: Int
    var id: UUID { layer.id }
}

extension Painting {
    var activeLayer: PaintLayer? { layers.first { $0.id == selected } }
    var selectedIDs: Set<UUID> { additional.union(selected.map { [$0] } ?? []) }

    func children(of parent: UUID?) -> [PaintLayer] { layers.filter { $0.parent == parent } }

    func ancestorIDs(_ layer: PaintLayer) -> [UUID] {
        var current = layer.parent
        var result: [UUID] = []
        while let id = current, let ancestor = layers.first(where: { $0.id == id }), !result.contains(id) {
            result.append(id)
            current = ancestor.parent
        }
        return result
    }

    func absoluteOffset(_ layer: PaintLayer) -> CGPoint {
        ancestorIDs(layer).reduce(layer.offset) { value, id in
            let offset = layers.first { $0.id == id }?.offset ?? .zero
            return CGPoint(x: value.x + offset.x, y: value.y + offset.y)
        }
    }

    func editable(_ layer: PaintLayer) -> Bool {
        guard layer.visible, !layer.locked else { return false }
        let ancestors = Set(ancestorIDs(layer))
        return !layers.contains { ancestors.contains($0.id) && ($0.locked || !$0.visible) }
    }

    func rows(collapsed: Set<UUID>) -> [LayerRow] {
        func rows(_ parent: UUID?, indent: Int) -> [LayerRow] {
            children(of: parent).reversed().flatMap { layer in
                let row = LayerRow(layer: layer, indent: indent)
                guard layer.kind == .group, !collapsed.contains(layer.id) else { return [row] }
                return [row] + rows(layer.id, indent: indent + 1)
            }
        }
        return rows(nil, indent: 0)
    }

    func select(_ layer: PaintLayer, modifiers: NSEvent.ModifierFlags = [], displayed: [UUID] = [], mask: Bool = false) {
        if modifiers.contains(.shift), let selected,
           let first = displayed.firstIndex(of: selected), let last = displayed.firstIndex(of: layer.id) {
            additional.formUnion(displayed[min(first, last)...max(first, last)])
        } else if modifiers.contains(.command) {
            if selected == layer.id, let next = displayed.first(where: { additional.contains($0) }) ?? additional.first {
                selected = next
                additional.remove(next)
            } else if selected != layer.id {
                if additional.contains(layer.id) { additional.remove(layer.id) }
                else if selected == nil { selected = layer.id }
                else { additional.insert(layer.id) }
            }
        } else {
            selected = layer.id
            additional.removeAll()
        }
        paintingMask = selected == layer.id && mask && layer.mask != nil
        if rulerOwner != nil { redrawOverlay() }
    }

    private func editTree(_ name: String, _ edit: () -> Void) {
        let old = layers
        let parents = old.map { ($0, $0.parent, $0.offset) }
        let primary = selected
        let marked = additional
        let oldKey = keyLayer
        edit()
        let new = layers
        let newParents = new.map { ($0, $0.parent, $0.offset) }
        let newPrimary = selected
        let newMarked = additional
        let newKey = keyLayer
        func restore(_ painting: Painting, _ rows: [PaintLayer], _ structure: [(PaintLayer, UUID?, CGPoint)],
                     _ selected: UUID?, _ additional: Set<UUID>, _ key: UUID?) {
            for (layer, parent, offset) in structure { layer.parent = parent; layer.offset = offset }
            painting.layers = rows
            painting.selected = selected
            painting.additional = additional
            painting.keyLayer = key
            painting.paintingMask = false
            painting.redraw()
        }
        paintingMask = false
        redraw()
        record(name, undo: { [weak self] in
            if let self { restore(self, old, parents, primary, marked, oldKey) }
        }, redo: { [weak self] in
            if let self { restore(self, new, newParents, newPrimary, newMarked, newKey) }
        })
    }

    func addLayer(_ supplied: PaintLayer? = nil, kind: LayerKind = .raster, prepare: ((CGPoint) -> Void)? = nil) {
        var number = 1
        let prefix = kind == .group ? "Group" : kind == .vector ? "Vector" : kind == .text ? "Text" : kind == .adjustment ? "Adjustment" : kind == .fill ? "Fill Layer" : "Layer"
        while layers.contains(where: { $0.name == "\(prefix) \(number)" }) { number += 1 }
        let layer = supplied ?? PaintLayer("\(prefix) \(number)", kind: kind)
        let active = activeLayer
        let group = active.flatMap { $0.kind == .group && editable($0) ? $0 : nil }
        layer.parent = group?.id ?? active?.parent
        if let parent = layer.parent, let target = layers.first(where: { $0.id == parent }), !editable(target) {
            layer.parent = nil
        }
        editTree("Add \(prefix)") {
            let index = group == nil && layer.parent == active?.parent
                ? layers.firstIndex { $0.id == selected }.map { $0 + 1 } : nil
            layers.insert(layer, at: index ?? layers.count)
            prepare?(absoluteOffset(layer))
            selected = layer.id
            additional.removeAll()
        }
    }

    func duplicateLayer() {
        guard let activeLayer else { return }
        editTree("Duplicate Layer") {
            func copies(_ layer: PaintLayer, parent: UUID?, first: Bool) -> [PaintLayer] {
                let copy = layer.duplicate(parent: parent, rename: first)
                return [copy] + children(of: layer.id).flatMap { copies($0, parent: copy.id, first: false) }
            }
            let copies = copies(activeLayer, parent: activeLayer.parent, first: true)
            let index = layers.firstIndex { $0.id == activeLayer.id }!
            layers.insert(contentsOf: copies, at: index + 1)
            selected = copies.first?.id
            additional.removeAll()
        }
    }

    func removeLayer() {
        let ids = selectedIDs
        let removed = layers.filter { ids.contains($0.id) || ancestorIDs($0).contains(where: ids.contains) }
        let delete = Set(removed.map(\.id))
        guard !delete.isEmpty, delete.count < layers.count, !removed.contains(where: \.locked) else { return }
        editTree(delete.count == 1 ? "Delete Layer" : "Delete Layers") {
            layers.removeAll { delete.contains($0.id) }
            selected = layers.last?.id
            additional.removeAll()
            if let keyLayer, delete.contains(keyLayer) { self.keyLayer = nil }
        }
    }

    func moveLayer(_ delta: Int) {
        guard let activeLayer, editable(activeLayer) else { return }
        let siblings = children(of: activeLayer.parent)
        guard let index = siblings.firstIndex(where: { $0.id == activeLayer.id }),
              siblings.indices.contains(index + delta),
              let a = layers.firstIndex(where: { $0.id == activeLayer.id }),
              let b = layers.firstIndex(where: { $0.id == siblings[index + delta].id }) else { return }
        editTree("Reorder Layers") { layers.swapAt(a, b) }
    }

    func dropLayer(_ dragged: UUID, on target: PaintLayer?, into group: Bool) {
        let ids = selectedIDs.contains(dragged) ? selectedIDs : [dragged]
        let roots = layers.filter { ids.contains($0.id) && !ancestorIDs($0).contains(where: ids.contains) }
        guard !roots.isEmpty, roots.allSatisfy(editable) else { return }
        let parent = group ? target?.id : target?.parent
        if let target, ids.contains(target.id) || ancestorIDs(target).contains(where: ids.contains) { return }
        if let parent, let group = layers.first(where: { $0.id == parent }), !editable(group) { return }
        let absolute = roots.map(absoluteOffset)
        let parentOffset = layers.first { $0.id == parent }.map(absoluteOffset) ?? .zero
        let rootIDs = Set(roots.map(\.id))
        editTree("Reorder Layers") {
            layers.removeAll { rootIDs.contains($0.id) }
            let index = group ? layers.count : target.flatMap { target in layers.firstIndex { $0.id == target.id } }.map { $0 + 1 }
            for (layer, position) in zip(roots, absolute) {
                layer.parent = parent
                layer.offset = CGPoint(x: position.x - parentOffset.x, y: position.y - parentOffset.y)
            }
            layers.insert(contentsOf: roots, at: index ?? layers.count)
        }
    }

    func addMask(_ layer: PaintLayer) {
        guard layer.mask == nil, editable(layer) else { return }
        layer.mask = [:]
        select(layer, mask: true)
        redraw()
        record("Add Layer Mask", undo: { [weak self] in
            layer.mask = nil
            self?.paintingMask = false
            self?.redraw()
        }, redo: { [weak self] in
            layer.mask = [:]
            self?.redraw()
        })
    }

    func removeMask(_ layer: PaintLayer) {
        guard let mask = layer.mask, editable(layer) else { return }
        layer.mask = nil
        if selected == layer.id { paintingMask = false }
        redraw()
        record("Delete Layer Mask", undo: { [weak self] in layer.mask = mask; self?.redraw() },
               redo: { [weak self] in layer.mask = nil; self?.paintingMask = false; self?.redraw() })
    }

    func setGuides(_ values: [CanvasGuide], action: String) {
        let previous = guides
        guard previous != values else { return }
        guides = values
        redraw()
        record(action, undo: { [weak self] in self?.guides = previous; self?.redraw() },
               redo: { [weak self] in self?.guides = values; self?.redraw() })
    }

    func contentBounds(_ layer: PaintLayer) -> CGRect? {
        let offset = absoluteOffset(layer)
        if layer.kind == .group {
            return children(of: layer.id).filter(\.visible).compactMap(contentBounds).reduce(nil) { bounds, child in
                bounds.map { $0.union(child) } ?? child
            }
        }
        if layer.kind == .text { return layer.letteringLayout?.bounds.offsetBy(dx:offset.x,dy:offset.y) }
        if layer.kind == .fill { return CGRect(x:offset.x,y:offset.y,width:CGFloat(width),height:CGFloat(height)) }
        if layer.kind == .vector {
            return layer.paths.filter { $0.nodes.count > 1 }.map {
                $0.shape.boundingBoxOfPath.insetBy(dx: -$0.width / 2, dy: -$0.width / 2)
                    .offsetBy(dx: offset.x, dy: offset.y)
            }.reduce(nil) { bounds, path in bounds.map { $0.union(path) } ?? path }
        }
        var minimumX = Int.max, maximumX = Int.min
        var minimumY = Int.max, maximumY = Int.min
        for (key, tile) in layer.tiles {
            let mask = layer.maskEnabled ? layer.mask?[key] : nil
            if mask == nil && layer.mask != nil && layer.maskEnabled && layer.maskDefault == 0 { continue }
            for y in 0..<tileSize {
                for x in 0..<tileSize {
                    let index = (y * tileSize + x) * 4 + 3
                    guard tile.channel(index) != 0, mask?.channel(index) != 0 else { continue }
                    minimumX = min(minimumX, key.x * tileSize + x)
                    maximumX = max(maximumX, key.x * tileSize + x)
                    minimumY = min(minimumY, key.y * tileSize + y)
                    maximumY = max(maximumY, key.y * tileSize + y)
                }
            }
        }
        guard minimumX <= maximumX else { return nil }
        return CGRect(x: offset.x + Double(minimumX), y: offset.y + Double(minimumY),
                      width: Double(maximumX - minimumX + 1), height: Double(maximumY - minimumY + 1))
    }

    var movableLayers: [PaintLayer] {
        let ids = selectedIDs
        return layers.filter { ids.contains($0.id) && editable($0) && !ancestorIDs($0).contains(where: ids.contains) }
    }

    func applyOffsets(_ items: [(PaintLayer, CGPoint)], before: [CGPoint], action: String) {
        guard items.map(\.1) != before else { return }
        func apply(_ values: [(PaintLayer, CGPoint)], in painting: Painting?) {
            for (layer, position) in values { layer.offset = position }
            painting?.redraw()
        }
        apply(items, in: self)
        let old = zip(items.map(\.0), before).map { ($0, $1) }
        record(action, undo: { [weak self] in apply(old, in: self) },
               redo: { [weak self] in apply(items, in: self) })
    }

    func align(_ action: AlignmentAction, target: AlignmentTarget) {
        let measured = movableLayers.compactMap { layer in contentBounds(layer).map { (layer, $0) } }
        guard let first = measured.first,
              measured.count >= (action.distributing ? 3 : target == .canvas ? 1 : 2) else { return }
        let selection = measured.dropFirst().reduce(first.1) { $0.union($1.1) }
        let key = keyLayer.flatMap { id in measured.first { $0.0.id == id } }
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let horizontal = action.horizontal
        let low: (CGRect) -> Double = { horizontal ? $0.minX : $0.minY }
        let high: (CGRect) -> Double = { horizontal ? $0.maxX : $0.maxY }
        var delta: [UUID: Double] = [:]

        if action.distributing {
            if target == .key && key == nil { return }
            let sorted = measured.sorted { low($0.1) < low($1.1) }
            let range = target == .canvas ? canvas : selection
            let span = sorted.reduce(0) { $0 + high($1.1) - low($1.1) }
            let gap = (high(range) - low(range) - span) / Double(sorted.count - 1)
            var next = low(range)
            for (layer, bounds) in sorted {
                delta[layer.id] = next - low(bounds)
                next += high(bounds) - low(bounds) + gap
            }
            if target == .selection {
                let right = sorted.last!
                delta[right.0.id] = 0
                delta[sorted[0].0.id] = 0
            }
            if target == .key, let key, let anchor = delta[key.0.id] {
                for id in delta.keys { delta[id, default: 0] -= anchor }
            }
        } else {
            guard target != .key || key != nil else { return }
            let reference = target == .canvas ? canvas : target == .key ? key!.1 : selection
            func edge(_ r: CGRect) -> Double {
                switch action {
                case .left, .top: low(r)
                case .right, .bottom: high(r)
                default: (low(r) + high(r)) / 2
                }
            }
            for (layer, bounds) in measured { delta[layer.id] = edge(reference) - edge(bounds) }
        }

        let items = measured.map { layer, _ in
            let move = (delta[layer.id] ?? 0).rounded()
            return (layer, CGPoint(x: layer.offset.x + (horizontal ? move : 0),
                                   y: layer.offset.y + (horizontal ? 0 : move)))
        }
        applyOffsets(items, before: items.map { $0.0.offset }, action: action.rawValue)
    }
}
