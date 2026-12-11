import AppKit

enum LayerRulerScope: String, CaseIterable, Identifiable, Codable {
    case layer = "This Layer", group = "This Group", document = "All Layers"
    var id: Self { self }
}

extension PaintLayer {
    var vectorMaskShape: CGPath? {
        guard let vectorMask else { return nil }
        let shape = CGMutablePath()
        for path in vectorMask { shape.addPath(path.shape) }
        return shape
    }

    func maskAlpha(x: Int,y: Int) -> UInt16 {
        guard maskEnabled else { return 65535 }
        let point = CGPoint(x:Double(x)+0.5,y:Double(y)+0.5)
        if let shape = vectorMaskShape, !shape.contains(point,using:.evenOdd) { return 0 }
        guard let mask else { return 65535 }
        let address = tileAddress(x,y)
        return mask[address.key]?.channel(address.index+3) ?? maskDefault
    }
}

extension Painting {
    var referenceCompositeIDs: Set<UUID> {
        let selected = Set(layers.filter(\.referenceLayer).map(\.id))
        var included = selected
        for layer in layers {
            let ancestors = ancestorIDs(layer)
            if selected.contains(layer.id) || ancestors.contains(where:selected.contains) {
                included.insert(layer.id)
                included.formUnion(ancestors)
            }
        }
        return included
    }

    var rulerOwner: PaintLayer? { layers.last { $0.rulerScope != nil } }

    func allowsRuler(on layer: PaintLayer? = nil,near point: CGPoint? = nil) -> Bool {
        guard let owner = rulerOwner, let scope = owner.rulerScope else { return true }
        guard owner.visible, !ancestorIDs(owner).contains(where:{ id in layers.contains { $0.id == id && !$0.visible } }) else { return false }
        let target = layer ?? activeLayer
        let permitted: Bool
        switch scope {
        case .document: permitted = true
        case .layer: permitted = target?.id == owner.id
        case .group:
            if owner.kind == .group {
                permitted = target.map { $0.id == owner.id || ancestorIDs($0).contains(owner.id) } ?? false
            } else if let parent = owner.parent {
                permitted = target.map { $0.id == parent || ancestorIDs($0).contains(parent) } ?? false
            } else {
                permitted = target?.parent == nil
            }
        }
        guard permitted else { return false }
        if owner.rulerInsideMask, let point {
            let origin = absoluteOffset(owner)
            return owner.maskAlpha(x:Int(floor(point.x-origin.x)),y:Int(floor(point.y-origin.y))) > 0
        }
        return true
    }

    func setRulerScope(_ scope: LayerRulerScope?, on layer: PaintLayer) {
        let prior = layers.compactMap { item in item.rulerScope.map { (item,$0) } }
        guard layer.rulerScope != scope || prior.count > 1 else { return }
        let next = scope.map { [(layer,$0)] } ?? []
        restoreRulerScopes(next)
        record("Set Ruler Scope",undo:{ [weak self] in self?.restoreRulerScopes(prior) },
               redo:{ [weak self] in self?.restoreRulerScopes(next) })
    }

    private func restoreRulerScopes(_ scopes: [(PaintLayer,LayerRulerScope)]) {
        objectWillChange.send()
        for item in layers { item.rulerScope = nil }
        for (item,setting) in scopes { item.rulerScope = setting }
        redrawOverlay()
    }

    func setVectorMask(_ layer: PaintLayer, from source: PaintLayer) {
        guard source.id != layer.id, editable(layer), source.kind == .vector else { return }
        let from = absoluteOffset(source), into = absoluteOffset(layer)
        func translate(_ point: CGPoint) -> CGPoint {
            CGPoint(x:point.x+from.x-into.x,y:point.y+from.y-into.y)
        }
        let paths = source.paths.filter { $0.closed && $0.nodes.count > 2 }.map { path in
            var copy = path
            copy.nodes = path.nodes.map { VectorNode(point:translate($0.point),
                incoming:$0.incoming.map(translate),outgoing:$0.outgoing.map(translate)) }
            return copy
        }
        guard !paths.isEmpty else { return }
        change(layer,\.vectorMask,paths,action:"Set Vector Mask")
    }

    func addSelectionMask(_ layer: PaintLayer) {
        guard layer.mask == nil,editable(layer),let selection,let bounds = selection.bounds else { return }
        let origin = absoluteOffset(layer)
        let dx = Int(origin.x.rounded()), dy = Int(origin.y.rounded())
        let local = bounds.offsetBy(dx:-Double(dx),dy:-Double(dy))
        var tiles: [TileKey:Tile] = [:]
        for key in SelectionMask.keys(in:local) {
            var tile = Tile(depth:depth)
            for row in 0..<tileSize {
                for column in 0..<tileSize {
                    let alpha = UInt16(selection.coverage(key.x*tileSize+column+dx,key.y*tileSize+row+dy))*257
                    if alpha > 0 { tile.put(SIMD4(0,0,0,alpha),at:(row*tileSize+column)*4) }
                }
            }
            if tile.hasAlpha { tiles[key] = tile }
        }
        let previous = layer.maskDefault, enabled = layer.maskEnabled
        layer.mask = tiles
        layer.maskDefault = 0
        layer.maskEnabled = true
        select(layer,mask:true)
        redraw()
        record("Mask from Selection",undo:{ [weak self] in
            layer.mask = nil
            layer.maskDefault = previous
            layer.maskEnabled = enabled
            self?.paintingMask = false
            self?.redraw()
        },redo:{ [weak self] in
            layer.mask = tiles
            layer.maskDefault = 0
            layer.maskEnabled = true
            self?.redraw()
        })
    }

    func rasterizedVectorMask(_ layer: PaintLayer) -> [TileKey:Tile]? {
        guard layer.maskEnabled,let shape = layer.vectorMaskShape else { return nil }
        let offset = absoluteOffset(layer)
        let area = CGRect(x:-offset.x,y:-offset.y,width:Double(width),height:Double(height))
        var result: [TileKey:Tile] = [:]
        for key in SelectionMask.keys(in:shape.boundingBoxOfPath.insetBy(dx:-1,dy:-1).intersection(area)) {
            guard let coverage = TileCompositor(painting:self,key:key).vectorCoverage(layer,origin:.zero) else { continue }
            var tile = Tile(depth:depth)
            for p in 0..<(tileSize*tileSize) where coverage[p] > 0 {
                let alpha = layer.mask == nil ? 65535 : layer.mask?[key]?.channel(p*4+3) ?? layer.maskDefault
                let combined = UInt16((UInt32(alpha)*UInt32(coverage[p])+127)/255)
                tile.put(SIMD4(0,0,0,combined),at:p*4)
            }
            if tile.hasAlpha { result[key] = tile }
        }
        return result
    }

    func canConvertEmptyRaster(_ layer: PaintLayer) -> Bool {
        editable(layer) && layer.kind == .raster && !layer.tiles.values.contains(where:\.hasAlpha)
    }
}
