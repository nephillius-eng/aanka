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
        let w = 80, h = 72
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: paintSpace, bitmapInfo: rasterInfo.rawValue) else { return nil }
        for y in stride(from:0,to:h,by:12) {
            for x in stride(from:0,to:w,by:12) {
                let level = ((x+y)/12).isMultiple(of:2) ? 0.28 : 0.36
                ctx.setFillColor(CGColor(gray:level,alpha:1))
                ctx.fill(CGRect(x:x,y:y,width:12,height:12))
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
            if let fill = layer.fill, layer.kind == .fill {
                let area = CGRect(origin:position,size:CGSize(width:width,height:height))
                let colors = fill.gradient(in:area,space:paintSpace)
                let foreground = CGColor(red:CGFloat(colors.foreground.r),green:CGFloat(colors.foreground.g),
                                         blue:CGFloat(colors.foreground.b),alpha:CGFloat(colors.foreground.a))
                let background = fill.transparent ? foreground.copy(alpha:0) ?? CGColor(gray:0,alpha:0) :
                    CGColor(red:CGFloat(colors.background.r),green:CGFloat(colors.background.g),
                            blue:CGFloat(colors.background.b),alpha:CGFloat(colors.background.a))
                ctx.saveGState()
                ctx.clip(to:area)
                if fill.kind == .solid {
                    ctx.setFillColor(foreground)
                    ctx.fill(area)
                } else if let gradient = CGGradient(colorsSpace:paintSpace,colors:[foreground,background] as CFArray,
                                                   locations:[0,1]) {
                    let start = CGPoint(x:colors.start.x,y:colors.start.y), end = CGPoint(x:colors.end.x,y:colors.end.y)
                    if colors.radial {
                        ctx.drawRadialGradient(gradient,startCenter:start,startRadius:0,endCenter:start,
                            endRadius:hypot(end.x-start.x,end.y-start.y),options:[.drawsAfterEndLocation])
                    } else {
                        ctx.drawLinearGradient(gradient,start:start,end:end,options:[.drawsAfterEndLocation,.drawsBeforeStartLocation])
                    }
                }
                ctx.restoreGState()
                return
            }
            if let lettering = layer.letteringLayout {
                ctx.saveGState()
                ctx.translateBy(x:position.x,y:position.y)
                lettering.draw(in:ctx)
                ctx.restoreGState()
                return
            }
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
