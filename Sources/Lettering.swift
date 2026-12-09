import AppKit
import CoreText

struct Lettering: Codable, Equatable {
    struct Run: Codable, Equatable {
        var start: Int
        var length: Int
        var font: String
        var size: Double
        var color: UInt32
        var tracking: Double
        var leading: Double
        var alignment: Int
    }

    static let textLimit = 16000
    var content: String
    var origin: CGPoint
    var wrapWidth: Double?
    var runs: [Run]

    var valid: Bool {
        let length = content.utf16.count
        guard length <= Self.textLimit, abs(origin.x) <= 65536, abs(origin.y) <= 65536,
              wrapWidth.map({ (16...8192).contains($0) }) ?? true, runs.count <= length else { return false }
        var position = 0
        for run in runs {
            guard run.start == position, run.length > 0, run.length <= length-position,
                  run.font.count <= 256, (1...512).contains(run.size), run.color <= 0xFFFFFF,
                  (-80...200).contains(run.tracking), (0...256).contains(run.leading),
                  NSTextAlignment(rawValue:run.alignment) != nil else { return false }
            position += run.length
        }
        return position == length
    }

    init(_ string: NSAttributedString, origin: CGPoint, wrapWidth: Double?, defaultColor: Pigment) {
        content = string.string
        self.origin = origin
        self.wrapWidth = wrapWidth
        var styles: [Run] = []
        string.enumerateAttributes(in:NSRange(location:0,length:string.length)) { attrs, range, _ in
            let font = attrs[.font] as? NSFont ?? .systemFont(ofSize:32)
            let color = (attrs[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
            let paragraph = attrs[.paragraphStyle] as? NSParagraphStyle
            func byte(_ value: Double) -> UInt32 { UInt32((brushUnit(value)*255).rounded()) }
            let rgb = color.map { byte($0.redComponent)<<16 | byte($0.greenComponent)<<8 | byte($0.blueComponent) }
            styles.append(Run(start:range.location,length:range.length,font:font.fontName,
                size:max(1,min(512,font.pointSize)),color:rgb ?? (UInt32(defaultColor.red)<<16 | UInt32(defaultColor.green)<<8 | UInt32(defaultColor.blue)),
                tracking:max(-80,min(200,(attrs[.kern] as? NSNumber)?.doubleValue ?? 0)),
                leading:max(0,min(256,paragraph?.lineSpacing ?? 0)),
                alignment:(paragraph?.alignment ?? .natural).rawValue))
        }
        runs = styles
    }

    func attributed() -> NSAttributedString {
        let attributed = NSMutableAttributedString(string:content)
        for run in runs {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = NSTextAlignment(rawValue:run.alignment) ?? .natural
            paragraph.lineSpacing = run.leading
            attributed.setAttributes([
                .font:NSFont(name:run.font,size:run.size) ?? .systemFont(ofSize:run.size),
                .foregroundColor:Pigment(run.color).color,
                .kern:NSNumber(value:run.tracking),
                .paragraphStyle:paragraph
            ],range:NSRange(location:run.start,length:run.length))
        }
        return attributed
    }
}

final class LetteringLayout {
    let bounds: CGRect
    private let frame: CTFrame

    init?(_ text: Lettering) {
        guard !text.content.isEmpty, text.valid else { return nil }
        let typesetter = CTFramesetterCreateWithAttributedString(text.attributed())
        let width = text.wrapWidth ?? 32768
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(typesetter,CFRange(),nil,
            CGSize(width:width,height:32768),nil)
        let padding = ceil((text.runs.map(\.size).max() ?? 32)*0.25)+2
        let area = CGSize(width:text.wrapWidth ?? max(1,ceil(measured.width)+padding),
                          height:max(1,ceil(measured.height)+padding))
        bounds = CGRect(origin:text.origin,size:area)
        frame = CTFramesetterCreateFrame(typesetter,CFRange(),
            CGPath(rect:CGRect(origin:.zero,size:area),transform:nil),nil)
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.translateBy(x:bounds.minX,y:bounds.maxY)
        context.scaleBy(x:1,y:-1)
        context.textMatrix = .identity
        CTFrameDraw(frame,context)
        context.restoreGState()
    }
}

final class LetteringEditor: NSObject {
    private let text = NSTextView()
    private let family = NSPopUpButton()
    private let size = NSTextField(string:"32")
    private let tracking = NSTextField(string:"0")
    private let leading = NSTextField(string:"0")
    private let color = NSTextField(string:"")
    private let bold = NSButton(checkboxWithTitle:"Bold",target:nil,action:nil)
    private let italic = NSButton(checkboxWithTitle:"Italic",target:nil,action:nil)
    private let alignment = NSPopUpButton()
    private let wrap = NSButton(checkboxWithTitle:"Wrap to width",target:nil,action:nil)
    private let width = NSTextField(string:"")

    func edit(_ existing: Lettering?,origin: CGPoint,defaultWidth: Double,pigment: Pigment) -> Lettering? {
        let alert = NSAlert()
        alert.messageText = existing == nil ? "Add Text" : "Edit Text"
        alert.informativeText = "Select text to format individual words. Use Apply Style to format the selection."
        alert.addButton(withTitle:existing == nil ? "Add Text" : "Apply")
        alert.addButton(withTitle:"Cancel")

        let first = existing?.runs.first
        let font = first.flatMap { NSFont(name:$0.font,size:$0.size) } ?? .systemFont(ofSize:32)
        let names = NSFontManager.shared.availableFontFamilies
        family.addItems(withTitles:names)
        if let name = font.familyName { family.selectItem(withTitle:name) }
        size.doubleValue = font.pointSize
        tracking.doubleValue = first?.tracking ?? 0
        leading.doubleValue = first?.leading ?? 0
        color.stringValue = first.map { Pigment($0.color).hex } ?? pigment.hex
        let traits = NSFontManager.shared.traits(of:font)
        bold.state = traits.contains(.boldFontMask) ? .on : .off
        italic.state = traits.contains(.italicFontMask) ? .on : .off
        alignment.addItems(withTitles:["Left","Center","Right","Justified","Natural"])
        let alignments: [NSTextAlignment] = [.left,.center,.right,.justified,.natural]
        alignment.selectItem(at:alignments.firstIndex { $0.rawValue == first?.alignment } ?? 4)
        wrap.state = (existing == nil || existing?.wrapWidth != nil) ? .on : .off
        width.doubleValue = existing?.wrapWidth ?? defaultWidth

        let scroll = NSScrollView(frame:CGRect(x:0,y:0,width:630,height:220))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant:630).isActive = true
        scroll.heightAnchor.constraint(equalToConstant:220).isActive = true
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        text.frame = scroll.bounds
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.isRichText = true
        text.importsGraphics = false
        text.allowsUndo = true
        text.textContainerInset = NSSize(width:10,height:12)
        text.textContainer?.widthTracksTextView = true
        text.font = font
        text.textColor = pigment.color
        if let existing { text.textStorage?.setAttributedString(existing.attributed()) }
        scroll.documentView = text

        func labeled(_ title: String,_ field: NSView,_ width: Double) -> NSStackView {
            field.widthAnchor.constraint(equalToConstant:width).isActive = true
            return NSStackView(views:[NSTextField(labelWithString:title),field])
        }
        let apply = NSButton(title:"Apply Style",target:self,action:#selector(applyStyle))
        let typography = NSStackView(views:[labeled("Font",family,165),labeled("Size",size,48),bold,italic,
                                             labeled("Hex color",color,72)])
        let paragraph = NSStackView(views:[labeled("Align",alignment,102),labeled("Tracking",tracking,43),
                                            labeled("Line spacing",leading,43),apply])
        let wrapping = NSStackView(views:[wrap,labeled("Pixels",width,58)])
        let stack = NSStackView(views:[typography,paragraph,wrapping,scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        let box = NSView(frame:CGRect(x:0,y:0,width:630,height:320))
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:box.leadingAnchor),
            stack.topAnchor.constraint(equalTo:box.topAnchor)
        ])
        alert.accessoryView = box
        alert.window.initialFirstResponder = text
        if existing == nil {
            text.typingAttributes = [.font:font,.foregroundColor:pigment.color]
        }
        guard alert.runModal() == .alertFirstButtonReturn,
              let storage = text.textStorage, storage.length <= Lettering.textLimit,
              !storage.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        let wrapWidth = wrap.state == .on ? max(16,min(8192,width.doubleValue)) : nil
        let result = Lettering(storage,origin:origin,wrapWidth:wrapWidth,defaultColor:pigment)
        return result.valid ? result : nil
    }

    @objc private func applyStyle() {
        let manager = NSFontManager.shared
        let fontSize = max(1,min(512,size.doubleValue))
        var trait: NSFontTraitMask = []
        if bold.state == .on { trait.insert(.boldFontMask) }
        if italic.state == .on { trait.insert(.italicFontMask) }
        let font = manager.font(withFamily:family.titleOfSelectedItem ?? "",traits:trait,
                                 weight:bold.state == .on ? 9 : 5,size:fontSize) ?? .systemFont(ofSize:fontSize)
        let value = color.stringValue.trimmingCharacters(in:CharacterSet(charactersIn:"# "))
        guard value.count == 6, let hex = UInt32(value,radix:16) else { NSSound.beep(); return }
        let style = NSMutableParagraphStyle()
        let alignments: [NSTextAlignment] = [.left,.center,.right,.justified,.natural]
        style.alignment = alignments[max(0,alignment.indexOfSelectedItem)]
        style.lineSpacing = max(0,min(256,leading.doubleValue))
        let span: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:Pigment(hex).color,
            .kern:NSNumber(value:max(-80,min(200,tracking.doubleValue)))]
        let selection = text.selectedRange()
        if selection.length > 0, let storage = text.textStorage,
           text.shouldChangeText(in:selection,replacementString:nil) {
            storage.beginEditing()
            storage.addAttributes(span,range:selection)
            storage.addAttribute(.paragraphStyle,value:style,range:(storage.string as NSString).paragraphRange(for:selection))
            storage.endEditing()
            text.didChangeText()
        }
        text.window?.makeFirstResponder(text)
        text.typingAttributes = span.merging([.paragraphStyle:style]) { _,new in new }
    }
}

extension Painting {
    func rasterizeText(_ layer: PaintLayer) throws {
        guard let text = layer.lettering, let layout = layer.letteringLayout,
              layer.kind == .text, editable(layer) else { return }
        let bounds = layout.bounds
        guard bounds.width <= 8192, bounds.height <= 8192 else { throw DrawingFileError.tooLarge }
        let keys = SelectionMask.keys(in:bounds)
        guard keys.count <= 10000 else { throw DrawingFileError.tooLarge }
        var tiles: [TileKey:Tile] = [:]
        for key in keys {
            if let tile = TileCompositor(painting:self,key:key).rasterized(layer), tile.hasAlpha { tiles[key] = tile }
        }
        let raster = tiles
        let earlier = layer.tiles
        func set(_ kind: LayerKind,_ lettering: Lettering?,_ tiles: [TileKey:Tile]) {
            layer.kind = kind
            layer.lettering = lettering
            layer.tiles = tiles
        }
        set(.raster,nil,raster)
        redraw()
        record("Rasterize Text",undo:{ [weak self] in
            set(.text,text,earlier)
            self?.redraw()
        },redo:{ [weak self] in
            set(.raster,nil,raster)
            self?.redraw()
        })
    }
}
