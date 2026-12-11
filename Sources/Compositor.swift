import AppKit
import simd

private typealias Pixel = SIMD4<Float>
private typealias RGB = SIMD3<Float>
private let clearTile = [Pixel](repeating: .zero, count: tileSize * tileSize)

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
        guard pixels.contains(where: { $0.w > 0 }) else { return nil }
        var tile = Tile(depth: painting.depth)
        for (index, pixel) in pixels.enumerated() where pixel.w > 0 {
            let scaled = simd_clamp(pixel, .zero, Pixel(repeating: 1)) * 65535 + Pixel(repeating: 0.5)
            tile.put(SIMD4<UInt16>(truncatingIfNeeded: SIMD4<Int32>(scaled)), at: index * 4)
        }
        return tile
    }

    func rasterized(_ layer: PaintLayer, origin: CGPoint = .zero) -> Tile? {
        guard let pixels = content(layer, origin: origin) else { return nil }
        var tile = Tile(depth: painting.depth)
        for (index, pixel) in pixels.enumerated() where pixel.w > 0 {
            let scaled = simd_clamp(pixel, .zero, Pixel(repeating: 1)) * 65535 + Pixel(repeating: 0.5)
            tile.put(SIMD4<UInt16>(truncatingIfNeeded: SIMD4<Int32>(scaled)), at: index * 4)
        }
        return tile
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
            let vector = vectorCoverage(layer,origin:origin)
            if layer.kind == .group && layer.blend == .pass {
                let children = painting.children(of: layer.id)
                let before = result
                stack(children, parentOrigin: origin, over: &result)
                for index in result.indices {
                    let factor = opacity * mask(layer, origin: origin, index: index,vector:vector) * (layer.clipped ? base?[index] ?? 0 : 1)
                    result[index] = before[index] + (result[index] - before[index]) * factor
                }
                if !layer.clipped { base = groupAlpha(children, layer: layer, origin: origin, opacity: opacity,vector:vector) }
                continue
            }
            guard let source = content(layer, origin: origin) else {
                if !layer.clipped { base = nil }
                continue
            }
            var newBase = layer.clipped ? [] : [Float](repeating: 0, count: source.count)
            for index in source.indices where source[index].w > 0 {
                let factor = opacity * mask(layer, origin: origin, index: index,vector:vector) * (layer.clipped ? base?[index] ?? 0 : 1)
                var pixel = source[index] * factor
                guard pixel.w > 0 else { continue }
                if layer.blend == .dissolve {
                    let x = key.x * tileSize + index % tileSize
                    let y = key.y * tileSize + index / tileSize
                    let hash = (x &* 73_856_093) ^ (y &* 19_349_663)
                    let fraction = Float((hash ^ (hash >> 12)) & 65535) / 65535
                    guard fraction < pixel.w || pixel.w == 1 else { continue }
                    pixel /= pixel.w
                }
                if !layer.clipped { newBase[index] = pixel.w }
                let backdrop = result[index]
                var blended = brushComposite(pixel, onto: backdrop, mode: layer.blend)
                if layer.clipped && blended.w > backdrop.w {
                    blended *= backdrop.w / blended.w
                }
                result[index] = blended
            }
            if !layer.clipped { base = newBase }
        }
    }

    private func groupAlpha(_ children: [PaintLayer], layer: PaintLayer, origin: CGPoint, opacity: Float, vector: Data?) -> [Float] {
        var isolated = clearTile
        stack(children, parentOrigin: origin, over: &isolated)
        return isolated.indices.map { isolated[$0].w * opacity * mask(layer, origin: origin, index: $0,vector:vector) }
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
        guard let context = CGContext(data:nil,width:tileSize,height:tileSize,bitsPerComponent:8,bytesPerRow:tileSize,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.translateBy(x:origin.x-key.rect.minX,y:key.rect.maxY-origin.y)
        context.scaleBy(x:1,y:-1)
        context.setFillColor(gray:1,alpha:1)
        context.addPath(shape)
        context.fillPath(using:.evenOdd)
        return Data(bytes:data,count:length)
    }

    private func content(_ layer: PaintLayer, origin: CGPoint) -> [Pixel]? {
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
                        result?[(sy - y) * tileSize + sx - x] = Pixel(Float(tile.channel(index)),
                            Float(tile.channel(index + 1)), Float(tile.channel(index + 2)), Float(alpha)) / 65535
                    }
                }
            }
        }
        return result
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
                return Pixel(Float(words[i]), Float(words[i + 1]), Float(words[i + 2]), Float(words[i + 3])) / 65535
            }
        }
        let channels = bytes.assumingMemoryBound(to: UInt8.self)
        return clearTile.indices.map { index in
            let i = index * 4
            return Pixel(Float(channels[i]), Float(channels[i + 1]), Float(channels[i + 2]), Float(channels[i + 3])) / 255
        }
    }
}

func brushComposite(_ source: SIMD4<Float>, onto backdrop: SIMD4<Float>, mode: LayerBlend) -> SIMD4<Float> {
    if mode == .normal || mode == .dissolve || mode == .pass || backdrop.w == 0 {
        return source + backdrop * (1 - source.w)
    }
    let s = RGB(source.x, source.y, source.z) / source.w
    let b = RGB(backdrop.x, backdrop.y, backdrop.z) / backdrop.w
    let mixed = blend(b, s, mode)
    let front = source * (1 - backdrop.w) + backdrop * (1 - source.w)
    return front + Pixel(mixed.x, mixed.y, mixed.z, 1) * (source.w * backdrop.w)
}

private func blend(_ b: RGB, _ s: RGB, _ mode: LayerBlend) -> RGB {
    switch mode {
    case .hue: return setLum(setSat(s, saturation(b)), luminance(b))
    case .saturation: return setLum(setSat(b, saturation(s)), luminance(b))
    case .color: return setLum(s, luminance(b))
    case .luminosity: return setLum(b, luminance(s))
    case .darker: return b.sum() <= s.sum() ? b : s
    case .lighter: return b.sum() >= s.sum() ? b : s
    default: return RGB(channel(b.x, s.x, mode), channel(b.y, s.y, mode), channel(b.z, s.z, mode))
    }
}

private func channel(_ b: Float, _ s: Float, _ mode: LayerBlend) -> Float {
    switch mode {
    case .darken: min(b, s)
    case .multiply: b * s
    case .colorBurn: b == 1 ? 1 : s == 0 ? 0 : 1 - min(1, (1 - b) / s)
    case .linearBurn: max(0, b + s - 1)
    case .lighten: max(b, s)
    case .screen: b + s - b * s
    case .colorDodge: b == 0 ? 0 : s == 1 ? 1 : min(1, b / (1 - s))
    case .linearDodge: min(1, b + s)
    case .overlay: channel(s, b, .hardLight)
    case .hardLight: s < 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s)
    case .softLight:
        s <= 0.5 ? b - (1 - 2 * s) * b * (1 - b) :
            b + (2 * s - 1) * ((b <= 0.25 ? ((16 * b - 12) * b + 4) * b : sqrt(b)) - b)
    case .vividLight: s <= 0.5 ? channel(b, 2 * s, .colorBurn) : channel(b, 2 * s - 1, .colorDodge)
    case .linearLight: min(1, max(0, b + 2 * s - 1))
    case .pinLight: s <= 0.5 ? min(b, 2 * s) : max(b, 2 * s - 1)
    case .hardMix: b + s >= 1 ? 1 : 0
    case .difference: abs(b - s)
    case .exclusion: b + s - 2 * b * s
    case .subtract: max(0, b - s)
    case .divide: s == 0 ? 1 : min(1, b / s)
    default: s
    }
}

private func luminance(_ v: RGB) -> Float { simd_dot(v, RGB(0.3, 0.59, 0.11)) }
private func saturation(_ v: RGB) -> Float { v.max() - v.min() }

private func setSat(_ value: RGB, _ target: Float) -> RGB {
    let range = saturation(value)
    return range > 0 ? (value - RGB(repeating: value.min())) * (target / range) : .zero
}

private func setLum(_ value: RGB, _ target: Float) -> RGB {
    var result = value + RGB(repeating: target - luminance(value))
    let lum = luminance(result)
    let minimum = result.min(), maximum = result.max()
    let center = RGB(repeating: lum)
    if minimum < 0 { result = center + (result - center) * (lum / (lum - minimum)) }
    if maximum > 1 { result = center + (result - center) * ((1 - lum) / (maximum - lum)) }
    return simd_clamp(result, .zero, RGB(repeating: 1))
}
