import AppKit
private typealias Pixel = AankaRGBA
private let clearTile = [Pixel](repeating:Pixel(),count:tileSize*tileSize)

func tileAddress(_ x: Int, _ y: Int) -> (key: TileKey, index: Int) {
    let tx = x >> 6, ty = y >> 6
    return (TileKey(x: tx, y: ty), ((y - ty * tileSize) * tileSize + x - tx * tileSize) * 4)
}

struct TileCompositor {
    let painting: Painting
    let key: TileKey
    var exporting = false
    var referenceLayers: Set<UUID>? = nil

    private func included(_ layer: PaintLayer) -> Bool {
        layer.visible && !(exporting && layer.draftLayer) && (referenceLayers?.contains(layer.id) ?? true)
    }

    func render() -> Tile? {
        let roots = painting.children(of: nil).filter(included)
        if roots.count == 1, let layer = roots.first, layer.kind == .raster,
           layer.opacity == 1, layer.offset == .zero, layer.mask == nil, layer.vectorMask == nil, !layer.clipped,
           layer.blend != .dissolve, let tile = layer.tiles[key],
           (tile.words != nil) == (painting.depth == 16) { return tile }
        var pixels = clearTile
        stack(roots, parentOrigin: .zero, over: &pixels)
        return encode(pixels, dropEmpty:true)
    }

    func rasterized(_ layer: PaintLayer, origin: CGPoint = .zero) -> Tile? {
        guard let pixels = content(layer, origin: origin) else { return nil }
        return encode(pixels, dropEmpty:false)
    }

    private func encode(_ pixels: [Pixel],dropEmpty: Bool) -> Tile? {
        var tile = Tile(depth:painting.depth)
        let wide = painting.depth == 16
        let any = wide
            ? tile.words?.withUnsafeMutableBytes { aanka_encode_tile(pixels,pixels.count,$0.baseAddress,true) } ?? false
            : tile.bytes.withUnsafeMutableBytes { aanka_encode_tile(pixels,pixels.count,$0.baseAddress,false) }
        return any || !dropEmpty ? tile : nil
    }

    private func stack(_ layers: [PaintLayer], parentOrigin: CGPoint, over result: inout [Pixel]) {
        var base: [Float]?
        for layer in layers {
            if exporting && layer.draftLayer || referenceLayers?.contains(layer.id) == false { continue }
            guard layer.visible, layer.opacity > 0 else {
                if !layer.clipped { base = nil }
                continue
            }
            if layer.clipped && base == nil { continue }
            let origin = CGPoint(x: parentOrigin.x + layer.offset.x, y: parentOrigin.y + layer.offset.y)
            let opacity = Float(layer.opacity)
            let mask = coverage(layer,origin:origin)
            let clipping = layer.clipped ? base : nil
            if let adjustment = layer.adjustment, layer.kind == .adjustment {
                let lookup = adjustment.lookup
                let correctionMask = clipping.map { values in
                    mask.map { zip($0,values).map(*) } ?? values
                } ?? mask
                withOptionalFloats(correctionMask) {
                    aanka_adjust_tile(&result,clearTile.count,$0,opacity,adjustment.engineValue,lookup,lookup.count)
                }
                continue
            }
            if layer.kind == .group && layer.blend == .pass {
                let children = painting.children(of:layer.id)
                let before = result
                stack(children,parentOrigin:origin,over:&result)
                withOptionalFloats(mask) { mask in
                    withOptionalFloats(clipping) { clipping in
                        aanka_mix_group(before,&result,clearTile.count,mask,clipping,opacity)
                    }
                }
                if !layer.clipped {
                    var isolated = clearTile
                    stack(children,parentOrigin:origin,over:&isolated)
                    var alpha = Array(repeating:Float(0),count:clearTile.count)
                    withOptionalFloats(mask) { aanka_tile_alpha(isolated,&alpha,clearTile.count,$0,opacity) }
                    base = alpha
                }
                continue
            }
            guard let source = content(layer,origin:origin) else {
                if !layer.clipped { base = nil }
                continue
            }
            withOptionalFloats(mask) { mask in
                withOptionalFloats(clipping) { clipping in
                    let x = Int32(key.x*tileSize), y = Int32(key.y*tileSize)
                    let mode = layer.blend.engineValue
                    if layer.clipped {
                        aanka_composite_tile(source,&result,tileSize,tileSize,mask,clipping,nil,opacity,mode,x,y)
                    } else {
                        var alpha = Array(repeating:Float(0),count:clearTile.count)
                        aanka_composite_tile(source,&result,tileSize,tileSize,mask,nil,&alpha,opacity,mode,x,y)
                        base = alpha
                    }
                }
            }
        }
    }

    private func coverage(_ layer: PaintLayer,origin: CGPoint) -> [Float]? {
        guard layer.maskEnabled else { return nil }
        let vector = vectorCoverage(layer,origin:origin)
        guard vector != nil || layer.mask != nil else { return nil }
        return clearTile.indices.map { mask(layer,origin:origin,index:$0,vector:vector) }
    }

    private func localCoordinate(_ origin: CGPoint, _ index: Int) -> (Int, Int) {
        (key.x * tileSize + index % tileSize - Int(origin.x.rounded()),
         key.y * tileSize + index / tileSize - Int(origin.y.rounded()))
    }

    private func mask(_ layer: PaintLayer, origin: CGPoint, index: Int, vector: Data?) -> Float {
        guard layer.maskEnabled else { return 1 }
        let vectorAlpha = vector.map { Float($0[index])/255 } ?? 1
        guard let mask = layer.mask else { return vectorAlpha }
        let (x, y) = localCoordinate(origin, index)
        let address = tileAddress(x, y)
        return vectorAlpha * Float(mask[address.key]?.channel(address.index + 3) ?? layer.maskDefault) / 65535
    }

    func vectorCoverage(_ layer: PaintLayer,origin: CGPoint) -> Data? {
        guard layer.maskEnabled,let shape = layer.vectorMaskShape else { return nil }
        let length = tileSize*tileSize
        if !shape.boundingBoxOfPath.offsetBy(dx:origin.x,dy:origin.y).intersects(key.rect) {
            return Data(repeating:0,count:length)
        }
        return macPathCoverage(shape,x:origin.x-key.rect.minX,y:key.rect.maxY-origin.y)
    }

    private func content(_ layer: PaintLayer, origin: CGPoint) -> [Pixel]? {
        if layer.kind == .adjustment { return nil }
        if let fill = layer.fill,layer.kind == .fill { return fillPixels(fill,origin:origin) }
        if layer.kind == .group {
            var result = clearTile
            stack(painting.children(of: layer.id), parentOrigin: origin, over: &result)
            return result
        }
        if layer.kind == .vector || layer.kind == .text { return vectorPixels(layer, origin: origin) }
        let x = key.x * tileSize - Int(origin.x.rounded())
        let y = key.y * tileSize - Int(origin.y.rounded())
        let first = tileAddress(x, y).key
        let last = tileAddress(x + tileSize - 1, y + tileSize - 1).key
        var result: [Pixel]?
        for row in first.y...last.y {
            for column in first.x...last.x {
                guard let tile = layer.tiles[TileKey(x: column, y: row)] else { continue }
                if result == nil { result = clearTile }
                let left = max(x, column * tileSize), top = max(y, row * tileSize)
                let right = min(x + tileSize, (column + 1) * tileSize)
                let bottom = min(y + tileSize, (row + 1) * tileSize)
                for sy in top..<bottom {
                    for sx in left..<right {
                        let index = ((sy - row * tileSize) * tileSize + sx - column * tileSize) * 4
                        let alpha = tile.channel(index + 3)
                        if alpha == 0 { continue }
                        result?[(sy - y) * tileSize + sx - x] = Pixel(r:Float(tile.channel(index))/65535,g:Float(tile.channel(index+1))/65535,
                            b:Float(tile.channel(index+2))/65535,a:Float(alpha)/65535)
                    }
                }
            }
        }
        return result
    }

    private func fillPixels(_ fill: LayerFill,origin: CGPoint) -> [Pixel]? {
        let area = CGRect(x:origin.x,y:origin.y,width:CGFloat(painting.width),height:CGFloat(painting.height))
        guard area.intersects(key.rect) else { return nil }
        let gradient = fill.gradient(in:area,space:painting.colorSpace)
        var pixels = clearTile
        aanka_render_gradient(gradient,Int32(key.x*tileSize),Int32(key.y*tileSize),tileSize,tileSize,&pixels)
        if !area.contains(key.rect) {
            for index in pixels.indices {
                let point = CGPoint(x:key.rect.minX+Double(index%tileSize)+0.5,
                                    y:key.rect.minY+Double(index/tileSize)+0.5)
                if !area.contains(point) { pixels[index] = Pixel() }
            }
        }
        return pixels
    }

    private func vectorPixels(_ layer: PaintLayer, origin: CGPoint) -> [Pixel]? {
        let relevant = layer.paths.filter {
            $0.nodes.count > 1 && key.rect.intersects($0.shape.boundingBoxOfPath
                .insetBy(dx: -$0.width, dy: -$0.width).offsetBy(dx: origin.x, dy: origin.y))
        }
        let depth = painting.depth
        let bitmapInfo = depth == 16 ? rasterInfo.union(.byteOrder16Little) : rasterInfo
        let lettering = layer.letteringLayout.flatMap {
            key.rect.intersects($0.bounds.offsetBy(dx:origin.x,dy:origin.y)) ? $0 : nil
        }
        guard !relevant.isEmpty || lettering != nil, let context = CGContext(data: nil, width: tileSize, height: tileSize,
            bitsPerComponent: depth, bytesPerRow: tileSize * (depth / 2), space: painting.colorSpace,
            bitmapInfo: bitmapInfo.rawValue), let bytes = context.data else { return nil }
        context.translateBy(x: origin.x - key.rect.minX, y: key.rect.maxY - origin.y)
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for path in relevant {
            if let fill = path.fill {
                context.setFillColor(Pigment(fill).color.cgColor)
                context.addPath(path.shape)
                context.fillPath()
            }
            if path.width > 0 {
                context.setStrokeColor(Pigment(path.stroke).color.cgColor)
                context.setLineWidth(path.width)
                context.addPath(path.shape)
                context.strokePath()
            }
        }
        lettering?.draw(in:context)
        if depth == 16 {
            let words = bytes.assumingMemoryBound(to: UInt16.self)
            return clearTile.indices.map { index in
                let i = index * 4
                return Pixel(r:Float(words[i])/65535,g:Float(words[i+1])/65535,b:Float(words[i+2])/65535,a:Float(words[i+3])/65535)
            }
        }
        let channels = bytes.assumingMemoryBound(to: UInt8.self)
        return clearTile.indices.map { index in
            let i = index * 4
            return Pixel(r:Float(channels[i])/255,g:Float(channels[i+1])/255,b:Float(channels[i+2])/255,a:Float(channels[i+3])/255)
        }
    }
}

func brushComposite(_ source: SIMD4<Float>, onto backdrop: SIMD4<Float>, mode: LayerBlend) -> SIMD4<Float> {
    let result = aanka_composite_pixel(Pixel(r:source.x,g:source.y,b:source.z,a:source.w),
        Pixel(r:backdrop.x,g:backdrop.y,b:backdrop.z,a:backdrop.w),mode.engineValue)
    return SIMD4(result.r,result.g,result.b,result.a)
}

private func withOptionalFloats<T>(_ values: [Float]?,_ body: (UnsafePointer<Float>?) -> T) -> T {
    if let values { return values.withUnsafeBufferPointer { body($0.baseAddress) } }
    return body(nil)
}

func macPathCoverage(_ path: CGPath,x: CGFloat,y: CGFloat) -> Data? {
    var data = Data(count:tileSize*tileSize)
    let drew = data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
        aanka_mac_path_coverage(path,buffer.bindMemory(to:UInt8.self).baseAddress,tileSize,tileSize,x,y)
    }
    return drew ? data : nil
}

private extension LayerBlend {
    var engineValue: Int32 {
        switch self {
        case .normal: AANKA_NORMAL
        case .dissolve: AANKA_DISSOLVE
        case .pass: AANKA_PASSTHROUGH
        case .darken: AANKA_DARKEN
        case .multiply: AANKA_MULTIPLY
        case .colorBurn: AANKA_COLOR_BURN
        case .linearBurn: AANKA_LINEAR_BURN
        case .darker: AANKA_DARKER
        case .lighten: AANKA_LIGHTEN
        case .screen: AANKA_SCREEN
        case .colorDodge: AANKA_COLOR_DODGE
        case .linearDodge: AANKA_LINEAR_DODGE
        case .lighter: AANKA_LIGHTER
        case .overlay: AANKA_OVERLAY
        case .softLight: AANKA_SOFT_LIGHT
        case .hardLight: AANKA_HARD_LIGHT
        case .vividLight: AANKA_VIVID_LIGHT
        case .linearLight: AANKA_LINEAR_LIGHT
        case .pinLight: AANKA_PIN_LIGHT
        case .hardMix: AANKA_HARD_MIX
        case .difference: AANKA_DIFFERENCE
        case .exclusion: AANKA_EXCLUSION
        case .subtract: AANKA_SUBTRACT
        case .divide: AANKA_DIVIDE
        case .hue: AANKA_HUE
        case .saturation: AANKA_SATURATION
        case .color: AANKA_COLOR
        case .luminosity: AANKA_LUMINOSITY
        }
    }
}
