import AppKit

enum FillSource: String, CaseIterable, Identifiable {
    case visible = "All Visible Layers", layer = "Current Layer", reference = "Reference Layers"
    var id: Self { self }
}

enum FigureKind: String, CaseIterable, Identifiable {
    case line = "Line", rectangle = "Rectangle", ellipse = "Ellipse"
    var id: Self { self }

    func shape(from a: CGPoint,to b: CGPoint,width: Double,filled: Bool) -> CGPath {
        let path = CGMutablePath()
        let box = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
        switch self {
        case .line: path.move(to:a); path.addLine(to:b)
        case .rectangle: path.addRect(box)
        case .ellipse: path.addEllipse(in:box)
        }
        return filled && self != .line ? path :
            path.copy(strokingWithWidth:width,lineCap:.round,lineJoin:.round,miterLimit:2)
    }
}

enum GradientKind: String, CaseIterable, Identifiable {
    case linear = "Linear", radial = "Radial"
    var id: Self { self }


}

extension Painting {
    func fill(_ region: SelectionMask,color: Pigment,opacity: Double) {
        let value = toolColor(color)
        applyPaint(region:region,opacity:opacity,action:"Fill") { _,_ in value }
    }

    func paintFigure(_ kind: FigureKind,from start: CGPoint,to end: CGPoint,weight: Double,filled: Bool,
                     color: Pigment,opacity: Double) {
        let path = kind.shape(from:start,to:end,width:weight,filled:filled)
        let area = SelectionMask.shape(path,width:width,height:height)
        let value = toolColor(color)
        applyPaint(region:area,opacity:opacity,action:kind.rawValue) { _,_ in value }
    }

    func paintGradient(_ kind: GradientKind,from start: CGPoint,to end: CGPoint,foreground: Pigment,
                       background: Pigment?,opacity: Double) {
        let gradient = AankaGradient(start:AankaPoint(x:start.x,y:start.y),end:AankaPoint(x:end.x,y:end.y),
            foreground:toolColor(foreground),background:background.map(toolColor) ?? AankaRGBA(),radial:kind == .radial)
        applyPaint(region:nil,opacity:opacity,action:"Gradient") { x,y in
            aanka_gradient_sample(gradient,Double(x)+0.5,Double(y)+0.5)
        }
    }

    private func toolColor(_ pigment: Pigment) -> AankaRGBA {
        let color = pigment.color.cgColor
        let channels = color.converted(to:colorSpace,intent:.defaultIntent,options:nil)?.components
            ?? [Double(pigment.red)/255,Double(pigment.green)/255,Double(pigment.blue)/255,1]
        return AankaRGBA(r:Float(channels[0]),g:Float(channels[1]),b:Float(channels[2]),a:1)
    }

    private func applyPaint(region: SelectionMask?,opacity: Double,action: String,
                            source: (Int,Int) -> AankaRGBA) {
        guard let layer = activeLayer, layer.kind == .raster, editable(layer), !paintingMask, opacity > 0 else { return }
        let canvas = CGRect(x:0,y:0,width:width,height:height)
        var area = canvas
        if let region {
            guard let bounds = region.bounds else { return }
            area = area.intersection(bounds)
        }
        if let selection {
            guard let bounds = selection.bounds else { return }
            area = area.intersection(bounds)
        }
        guard !area.isNull, !area.isEmpty else { return }
        let before = layer.tiles
        var result = before
        let origin = absoluteOffset(layer)
        let dx = Int(origin.x.rounded()), dy = Int(origin.y.rounded())
        let local = area.offsetBy(dx:-Double(dx),dy:-Double(dy)).integral
        var changed = false
        for key in SelectionMask.keys(in:local) {
            let box = key.rect.intersection(local)
            var tile = result[key] ?? Tile(depth:depth)
            var dirty = false
            for y in Int(box.minY)..<Int(box.maxY) {
                for x in Int(box.minX)..<Int(box.maxX) {
                    let docX = x+dx, docY = y+dy
                    let inside = Float(region?.coverage(docX,docY) ?? 255)/255
                    let selected = Float(selection?.coverage(docX,docY) ?? 255)/255
                    let amount = inside*selected*Float(brushUnit(opacity))
                    guard amount > 0 else { continue }
                    let i = ((y-key.y*tileSize)*tileSize+x-key.x*tileSize)*4
                    let under = AankaRGBA16(r:tile.channel(i),g:tile.channel(i+1),b:tile.channel(i+2),a:tile.channel(i+3))
                    let output = aanka_paint_pixel(under,source(docX,docY),amount,layer.alphaLocked)
                    if output.r != under.r || output.g != under.g || output.b != under.b || output.a != under.a {
                        tile.put(SIMD4(output.r,output.g,output.b,output.a),at:i)
                        dirty = true
                    }
                }
            }
            if dirty { result[key] = tile; changed = true }
        }
        guard changed else { return }
        let after = result
        layer.tiles = after
        redraw()
        record(action,undo:{ [weak self] in layer.tiles = before; self?.redraw() },
               redo:{ [weak self] in layer.tiles = after; self?.redraw() })
    }
}
