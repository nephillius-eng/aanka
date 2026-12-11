import AppKit

enum SelectionTool: String, CaseIterable, Identifiable {
    case rectangle = "Rectangle", ellipse = "Ellipse", lasso = "Lasso", polygon = "Polygonal Lasso"
    case magnetic = "Magnetic Lasso", wand = "Magic Wand", color = "Color Range"
    var id: Self { self }
}

enum SelectionMode: String, CaseIterable, Identifiable {
    case replace = "New", add = "Add", subtract = "Subtract", intersect = "Intersect", xor = "XOR"
    var id: Self { self }

    func coverage(_ a: UInt8, _ b: UInt8) -> UInt8 {
        switch self {
        case .replace: b
        case .add: max(a, b)
        case .subtract: UInt8(max(0, Int(a) - Int(b)))
        case .intersect: min(a, b)
        case .xor: UInt8(abs(Int(a) - Int(b)))
        }
    }

    func using(_ modifiers: NSEvent.ModifierFlags) -> Self {
        if modifiers.contains([.shift, .option]) { return .intersect }
        if modifiers.contains(.shift) { return .add }
        if modifiers.contains(.option) { return .subtract }
        return self
    }
}

enum SelectionRefinement: String, CaseIterable {
    case grow = "Grow", shrink = "Shrink", feather = "Feather", smooth = "Smooth"
}

struct SelectionMask: Equatable, Codable {
    static let count = tileSize * tileSize
    let width: Int
    let height: Int
    var defaultCoverage: UInt8 = 0
    private(set) var tiles: [TileKey: Data] = [:]

    var canvas: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    func coverage(_ x: Int, _ y: Int) -> UInt8 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        let address = tileAddress(x, y)
        return tiles[address.key]?[address.index / 4] ?? defaultCoverage
    }

    var isEmpty: Bool {
        if defaultCoverage == 0 { return tiles.isEmpty }
        let fullTileCount = ((width + 63) / 64) * ((height + 63) / 64)
        guard tiles.count == fullTileCount else { return false }
        return bounds == nil
    }

    var bounds: CGRect? {
        if defaultCoverage != 0 && tiles.isEmpty { return canvas }
        let keys = defaultCoverage == 0 ? Array(tiles.keys) : Self.keys(in: canvas)
        var result = CGRect.null
        for key in keys {
            let area = key.rect.intersection(canvas)
            guard !area.isNull else { continue }
            guard let pixels = tiles[key] else {
                if defaultCoverage != 0 { result = result.union(area) }
                continue
            }
            var left = tileSize, right = -1, top = tileSize, bottom = -1
            for y in 0..<Int(area.height) {
                for x in 0..<Int(area.width) where pixels[y * tileSize + x] != 0 {
                    left = min(left, x); right = max(right, x)
                    top = min(top, y); bottom = max(bottom, y)
                }
            }
            if right >= left {
                result = result.union(CGRect(x: key.x * tileSize + left, y: key.y * tileSize + top,
                                             width: right - left + 1, height: bottom - top + 1))
            }
        }
        return result.isNull ? nil : result
    }

    static func keys(in rect: CGRect) -> [TileKey] {
        guard !rect.isNull, !rect.isEmpty else { return [] }
        let rect = rect.integral
        let a = tileAddress(Int(rect.minX), Int(rect.minY)).key
        let b = tileAddress(Int(rect.maxX) - 1, Int(rect.maxY) - 1).key
        return (a.y...b.y).flatMap { row in (a.x...b.x).map { TileKey(x: $0, y: row) } }
    }

    mutating func store(_ pixels: Data, at key: TileKey) {
        tiles[key] = pixels.allSatisfy { $0 == defaultCoverage } ? nil : pixels
    }

    func validated(width: Int, height: Int) -> Bool {
        self.width == width && self.height == height && tiles.count <= 16384 &&
        tiles.allSatisfy { $0.value.count == Self.count && (0...127).contains($0.key.x) &&
            (0...127).contains($0.key.y) && canvas.intersects($0.key.rect) }
    }

    func merged(with other: SelectionMask, mode: SelectionMode) -> SelectionMask {
        if mode == .replace { return other }
        precondition(other.width == width && other.height == height)
        var result = SelectionMask(width: width, height: height,
                                   defaultCoverage: mode.coverage(defaultCoverage, other.defaultCoverage))
        for key in Set(tiles.keys).union(other.tiles.keys) {
            let a = tiles[key], b = other.tiles[key]
            let values = (0..<Self.count).map { mode.coverage(a?[$0] ?? defaultCoverage, b?[$0] ?? other.defaultCoverage) }
            result.store(Data(values), at: key)
        }
        return result
    }

    func inverted() -> SelectionMask {
        var result = SelectionMask(width: width, height: height, defaultCoverage: 255 - defaultCoverage)
        for (key, tile) in tiles { result.store(Data(tile.map { 255 - $0 }), at: key) }
        return result
    }

    static func shape(_ path: CGPath, width: Int, height: Int) -> SelectionMask {
        var result = SelectionMask(width: width, height: height)
        let bounds = path.boundingBoxOfPath.insetBy(dx: -1, dy: -1).intersection(result.canvas)
        for key in keys(in: bounds) {
            guard let context = CGContext(data: nil, width: tileSize, height: tileSize,
                bitsPerComponent: 8, bytesPerRow: tileSize, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue), let bytes = context.data else { continue }
            context.translateBy(x: -key.rect.minX, y: key.rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            result.store(Data(bytes: bytes, count: count), at: key)
        }
        return result
    }

    func outlineSegments() -> [CGPoint] {
        let scope = (bounds ?? .null).insetBy(dx: -1, dy: -1).intersection(canvas)
        guard !scope.isNull && !scope.isEmpty else { return [] }
        if tiles.isEmpty && defaultCoverage > 0 {
            return [CGPoint(x: 0,y: 0), CGPoint(x: width,y: 0), CGPoint(x: width,y: 0), CGPoint(x: width,y: height),
                    CGPoint(x: width,y: height), CGPoint(x: 0,y: height), CGPoint(x: 0,y: height), CGPoint(x: 0,y: 0)]
        }
        let rect = scope.integral
        let left = Int(rect.minX), right = Int(rect.maxX), top = Int(rect.minY), bottom = Int(rect.maxY)
        var result: [CGPoint] = []
        // Merge adjacent edges in each scanline to keep the overlay cheap at high zoom.
        for y in top...bottom {
            var start: Int?
            for x in left...right {
                let edge = x < right && ((coverage(x,y) >= 128) != (coverage(x,y-1) >= 128))
                if edge, start == nil { start = x }
                if !edge, let first = start {
                    result.append(CGPoint(x: first,y: y)); result.append(CGPoint(x: x,y: y)); start = nil
                }
            }
        }
        for x in left...right {
            var start: Int?
            for y in top...bottom {
                let edge = y < bottom && ((coverage(x,y) >= 128) != (coverage(x-1,y) >= 128))
                if edge, start == nil { start = y }
                if !edge, let first = start {
                    result.append(CGPoint(x: x,y: first)); result.append(CGPoint(x: x,y: y)); start = nil
                }
            }
        }
        return result
    }

    func refined(_ action: SelectionRefinement, radius: Int) -> SelectionMask {
        let radius = max(1, min(128, radius))
        let expand = Double(radius * (action == .smooth ? 2 : 1))
        let bounds = (defaultCoverage == 0 ? self.bounds ?? .null : canvas)
            .insetBy(dx: -expand, dy: -expand).intersection(canvas)
        guard !bounds.isNull, !bounds.isEmpty else { return self }

        func filter(_ source: SelectionMask, horizontal: Bool, operation: SelectionRefinement) -> SelectionMask {
            let box = bounds.integral
            let lineStart = horizontal ? Int(box.minY) : Int(box.minX)
            let lineEnd = horizontal ? Int(box.maxY) : Int(box.maxX)
            let sampleStart = horizontal ? Int(box.minX) : Int(box.minY)
            let sampleEnd = horizontal ? Int(box.maxX) : Int(box.maxY)
            var output: [TileKey: Data] = [:]
            let initialTile = Data(repeating: source.defaultCoverage, count: Self.count)
            for line in lineStart..<lineEnd {
                func value(_ pos: Int) -> Int { Int(horizontal ? source.coverage(pos, line) : source.coverage(line, pos)) }
                var queue = [Int](repeating: 0, count: sampleEnd - sampleStart + 2 * radius + 1)
                var positions = queue
                var head = 0, tail = 0, sum = 0
                for p in (sampleStart - radius)..<(sampleEnd + radius) {
                    let v = value(p)
                    sum += v
                    if p > sampleStart + radius { sum -= value(p - 2 * radius - 1) }
                    if operation != .feather {
                        if head < tail, positions[head] < p - 2 * radius { head += 1 }
                        while tail > head && (operation == .grow ? queue[tail - 1] <= v : queue[tail - 1] >= v) { tail -= 1 }
                        queue[tail] = v; positions[tail] = p; tail += 1
                    }
                    let target = p - radius
                    guard target >= sampleStart else { continue }
                    let result = operation == .feather ? (sum + radius) / (2 * radius + 1) : queue[head]
                    let address = horizontal ? tileAddress(target, line) : tileAddress(line, target)
                    if result != Int(source.defaultCoverage) {
                        output[address.key, default: initialTile][address.index / 4] = UInt8(result)
                    }
                }
            }
            var mask = SelectionMask(width: width, height: height, defaultCoverage: source.defaultCoverage)
            for (key, tile) in output { mask.store(tile, at: key) }
            return mask
        }
        if action == .smooth {
            let blurred = filter(filter(self, horizontal: true, operation: .feather), horizontal: false, operation: .feather)
            var mask = SelectionMask(width: width, height: height, defaultCoverage: defaultCoverage)
            for (key, tile) in blurred.tiles { mask.store(Data(tile.map { $0 >= 128 ? 255 : 0 }), at: key) }
            return mask
        }
        return filter(filter(self, horizontal: true, operation: action), horizontal: false, operation: action)
    }
}

struct SelectionChannel: Equatable, Codable, Identifiable {
    var id = UUID()
    let name: String
    let mask: SelectionMask
}

extension Painting {
    func setSelection(_ mask: SelectionMask?, action: String) {
        let old = selection
        guard mask != old else { return }
        let last = lastSelection
        let nextLast = old ?? last
        selection = mask; lastSelection = nextLast
        selectionDidChange?()
        record(action, undo: { [weak self] in
            self?.selection = old; self?.lastSelection = last; self?.selectionDidChange?()
        }, redo: { [weak self] in
            self?.selection = mask; self?.lastSelection = nextLast; self?.selectionDidChange?()
        }, documentChange: false)
    }

    func saveSelectionChannel(_ name: String) {
        guard let selection, !selection.isEmpty else { return }
        let old = selectionChannels
        let updated = old + [SelectionChannel(name: name, mask: selection)]
        selectionChannels = updated
        record("Save Selection Channel", undo: { [weak self] in self?.selectionChannels = old },
               redo: { [weak self] in self?.selectionChannels = updated })
    }

    func removeSelectionChannel(_ id: UUID) {
        let old = selectionChannels
        let updated = old.filter { $0.id != id }
        guard updated != old else { return }
        selectionChannels = updated
        record("Delete Selection Channel", undo: { [weak self] in self?.selectionChannels = old },
               redo: { [weak self] in self?.selectionChannels = updated })
    }

    func selectionFromColor(at point: CGPoint, tolerance: Double, contiguous: Bool, merged: Bool, references: Bool = false) -> SelectionMask? {
        let x = Int(floor(point.x)), y = Int(floor(point.y))
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let layer = activeLayer
        let chosen = references ? referenceCompositeIDs : nil
        if chosen?.isEmpty == true { return nil }
        let composite = merged || references
        let origin = layer.map(absoluteOffset) ?? .zero
        var cached: [TileKey: Tile] = [:]
        var blank: Set<TileKey> = []
        func sample(_ x: Int, _ y: Int) -> SIMD4<Int32> {
            let address = tileAddress(composite ? x : x - Int(origin.x.rounded()),
                                      composite ? y : y - Int(origin.y.rounded()))
            if blank.contains(address.key) { return .zero }
            if cached[address.key] == nil {
                if let chosen {
                    cached[address.key] = TileCompositor(painting:self,key:address.key,referenceLayers:chosen).render()
                } else { cached[address.key] = composite ? renderedTile(address.key) : layer?.tiles[address.key] }
            }
            guard let tile = cached[address.key] else { blank.insert(address.key); return .zero }
            return SIMD4(Int32(tile.channel(address.index)), Int32(tile.channel(address.index + 1)),
                         Int32(tile.channel(address.index + 2)), Int32(tile.channel(address.index + 3)))
        }
        let reference = sample(x, y)
        let threshold = Int32((min(1, max(0, tolerance)) * 65535).rounded())
        func matches(_ x: Int, _ y: Int) -> Bool {
            let difference = sample(x, y) &- reference
            return max(max(abs(difference.x), abs(difference.y)), max(abs(difference.z), abs(difference.w))) <= threshold
        }
        var written: [TileKey: Data] = [:]
        let zero = Data(repeating: 0, count: SelectionMask.count)
        func mark(_ x: Int, _ y: Int) {
            let address = tileAddress(x, y)
            written[address.key, default: zero][address.index / 4] = 255
        }
        if contiguous {
            var visited = Data(repeating: 0, count: width * height)
            var pending = [y * width + x]
            while let index = pending.popLast() {
                let px = index % width, py = index / width
                if visited[index] != 0 || !matches(px, py) { visited[index] = 1; continue }
                var left = px, right = px
                while left > 0, visited[py * width + left - 1] == 0, matches(left - 1, py) { left -= 1 }
                while right + 1 < width, visited[py * width + right + 1] == 0, matches(right + 1, py) { right += 1 }
                for column in left...right {
                    visited[py * width + column] = 1
                    mark(column, py)
                    if py > 0, visited[(py - 1) * width + column] == 0,
                       column == left || visited[(py - 1) * width + column - 1] != 0 || !matches(column - 1, py - 1) {
                        pending.append((py - 1) * width + column)
                    }
                    if py + 1 < height && visited[(py + 1) * width + column] == 0,
                       column == left || visited[(py + 1) * width + column - 1] != 0 ||
                           !matches(column - 1, py + 1) {
                        pending.append((py + 1) * width + column)
                    }
                }
            }
        } else {
            for row in 0..<height {
                for column in 0..<width where matches(column, row) { mark(column, row) }
            }
        }
        var result = SelectionMask(width: width, height: height)
        for (key, tile) in written { result.store(tile, at: key) }
        return result
    }

    func deleteSelectedPixels() {
        guard let selection, let layer = activeLayer, editable(layer), !layer.alphaLocked,layer.kind == .raster,
              let region = selection.bounds else { return }
        let origin = absoluteOffset(layer)
        let affected = layer.tiles.keys.filter { $0.rect.offsetBy(dx: origin.x, dy: origin.y).intersects(region) }
        var previous: [TileKey: Tile] = [:], updated: [TileKey: Tile] = [:]
        for key in affected {
            guard let prior = layer.tiles[key] else { continue }
            var tile = prior
            for y in 0..<tileSize {
                for x in 0..<tileSize {
                    let amount = Int(selection.coverage(key.x * tileSize + x + Int(origin.x.rounded()),
                                                        key.y * tileSize + y + Int(origin.y.rounded())))
                    if amount == 0 { continue }
                    let index = (y * tileSize + x) * 4
                    let remainder = 255 - amount
                    let value = (0..<4).map { UInt16((Int(prior.channel(index + $0)) * remainder + 127) / 255) }
                    tile.put(SIMD4(value[0], value[1], value[2], value[3]), at: index)
                }
            }
            previous[key] = prior
            if tile.hasAlpha { updated[key] = tile }
        }
        guard !previous.isEmpty else { return }
        func apply(_ tiles: [TileKey: Tile], in painting: Painting?) {
            for key in affected { layer.tiles[key] = tiles[key] }
            painting?.redraw()
        }
        apply(updated, in: self)
        record("Clear Selected Pixels", undo: { [weak self] in apply(previous, in: self) },
               redo: { [weak self] in apply(updated, in: self) })
    }
}

struct QuickSelectionStroke {
    var mask: SelectionMask
    let radius: Double
    let opacity: Double
    let target: UInt8
    var previous: CGPoint?

    mutating func move(to point: CGPoint) {
        let start = previous ?? point
        let distance = hypot(point.x - start.x, point.y - start.y)
        let steps = max(1, Int(ceil(distance / max(0.75, radius / 3))))
        for index in 1...steps {
            let t = Double(index) / Double(steps)
            dab(CGPoint(x: start.x + (point.x-start.x)*t, y: start.y + (point.y-start.y)*t))
        }
        previous = point
    }

    private mutating func dab(_ point: CGPoint) {
        let area = CGRect(x: point.x-radius-1, y: point.y-radius-1, width: 2*radius+2, height: 2*radius+2)
            .integral.intersection(mask.canvas)
        for key in SelectionMask.keys(in: area) {
            let box = key.rect.intersection(area)
            var data = mask.tiles[key] ?? Data(repeating: mask.defaultCoverage, count: SelectionMask.count)
            for y in Int(box.minY)..<Int(box.maxY) {
                for x in Int(box.minX)..<Int(box.maxX) {
                    let edge = min(1,max(0,radius+0.5-hypot(Double(x)+0.5-point.x,Double(y)+0.5-point.y))) * opacity
                    let i = (y - key.y*tileSize)*tileSize + x-key.x*tileSize
                    let value = Double(data[i]) + (Double(target)-Double(data[i]))*edge
                    data[i] = UInt8(clamping: Int(value.rounded()))
                }
            }
            mask.store(data, at: key)
        }
    }
}
