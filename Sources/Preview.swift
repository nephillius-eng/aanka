import AppKit

extension Painting {
    func navigatorImage() -> CGImage? {
        let scale = min(1, 280 / Double(max(width, height)))
        let w = max(1, Int(Double(width) * scale))
        let h = max(1, Int(Double(height) * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: paintSpace, bitmapInfo: rasterInfo.rawValue) else { return nil }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: Double(h))
        ctx.scaleBy(x: Double(w) / Double(width), y: -Double(h) / Double(height))
        for y in 0...(height - 1) / tileSize {
            for x in 0...(width - 1) / tileSize {
                let key = TileKey(x: x, y: y)
                if let image = image(for: key) { previewDraw(image, rect: key.rect, into: ctx) }
            }
        }
        return ctx.makeImage()
    }

    func thumbnail(_ layer: PaintLayer, mask isMask: Bool) -> CGImage? {
        let w = 96, h = 128
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: paintSpace, bitmapInfo: rasterInfo.rawValue) else { return nil }
        for y in 0..<8 {
            for x in 0..<6 {
                let level = (x + y).isMultiple(of: 2) ? 0.28 : 0.36
                ctx.setFillColor(CGColor(gray: level, alpha: 1))
                ctx.fill(CGRect(x: x * 16, y: y * 16, width: 16, height: 16))
            }
        }
        ctx.translateBy(x: 0, y: Double(h))
        ctx.scaleBy(x: 1, y: -1)
        let background = CGRect(x: 0, y: 0, width: w, height: h)
        if isMask {
            guard let mask = layer.mask else { return nil }
            ctx.setFillColor(CGColor(gray: CGFloat(layer.maskDefault) / 65535, alpha: 1))
            ctx.fill(background)
            let bounds = mask.keys.map(\.rect).reduce(CGRect.null) { $0.union($1) }
            if bounds.isNull { return ctx.makeImage() }
            fitPreview(bounds, to: background, in: ctx)
            for (key, tile) in mask {
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(key.rect)
                if let image = invertedMask(tile).image() { previewDraw(image, rect: key.rect, into: ctx) }
            }
            return ctx.makeImage()
        }
        guard let bounds = contentBounds(layer) else { return ctx.makeImage() }
        fitPreview(bounds.insetBy(dx: -1, dy: -1), to: background, in: ctx)
        func draw(_ layer: PaintLayer) {
            if layer.kind == .group {
                for child in children(of: layer.id) where child.visible { draw(child) }
                return
            }
            let position = absoluteOffset(layer)
            if layer.kind == .vector {
                ctx.saveGState()
                ctx.translateBy(x: position.x, y: position.y)
                for path in layer.paths {
                    if let fill = path.fill {
                        ctx.setFillColor(Pigment(fill).color.cgColor)
                        ctx.addPath(path.shape)
                        ctx.fillPath()
                    }
                    if path.width > 0 {
                        ctx.setStrokeColor(Pigment(path.stroke).color.cgColor)
                        ctx.setLineWidth(path.width)
                        ctx.addPath(path.shape)
                        ctx.strokePath()
                    }
                }
                ctx.restoreGState()
                return
            }
            for (key, tile) in layer.tiles {
                if let image = tile.image(in: colorSpace) {
                    previewDraw(image, rect: key.rect.offsetBy(dx: position.x, dy: position.y), into: ctx)
                }
            }
        }
        draw(layer)
        return ctx.makeImage()
    }
}

private func fitPreview(_ source: CGRect, to rect: CGRect, in context: CGContext) {
    let scale = min(rect.width / max(1, source.width), rect.height / max(1, source.height))
    context.translateBy(x: rect.midX - source.midX * scale, y: rect.midY - source.midY * scale)
    context.scaleBy(x: scale, y: scale)
}

private func previewDraw(_ image: CGImage, rect: CGRect, into context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
}

private func invertedMask(_ mask: Tile) -> Tile {
    var tile = Tile()
    for i in stride(from: 3, to: tileByteCount, by: 4) { tile.bytes[i] = 255 - UInt8(mask.channel(i) >> 8) }
    return tile
}
