import AppKit
import WebKit

struct SVGSource {
    let data: Data
    let width: Int
    let height: Int

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 16 * 1024 * 1024 else { throw DrawingFileError.tooLarge }
        let inspection = SVGInspection()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = inspection
        guard parser.parse(), inspection.svg else { throw DrawingFileError.image }
        width = inspection.width
        height = inspection.height
    }
}

private final class SVGInspection: NSObject, XMLParserDelegate {
    var svg = false
    var width = 1024
    var height = 1024
    private var foundRoot = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard !foundRoot else { return }
        foundRoot = true
        svg = elementName == "svg" && (namespaceURI == "http://www.w3.org/2000/svg" || namespaceURI?.isEmpty != false)
        if !svg { parser.abortParsing(); return }
        let box = attributes["viewBox"]?.split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Double($0) }
        func dimension(_ size: String?, _ fallback: Double?) -> Int {
            let raw = size?.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)
            let number = raw.flatMap(Double.init) ?? fallback ?? 1024
            guard number.isFinite else { return 1024 }
            return Int(min(8192, max(1, number.rounded())))
        }
        width = dimension(attributes["width"], box?.count == 4 ? box?[2] : nil)
        height = dimension(attributes["height"], box?.count == 4 ? box?[3] : nil)
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        parser.abortParsing()
    }
}

final class SVGRasterizer: NSObject, WKNavigationDelegate {
    private let source: SVGSource
    private let width: Int
    private let height: Int
    private var web: WKWebView?
    private var finish: ((Result<CGImage, Error>) -> Void)?
    private var white: CGImage?

    init(source: SVGSource, width: Int, height: Int) {
        self.source = source
        self.width = width
        self.height = height
    }

    func render(_ result: @escaping (Result<CGImage, Error>) -> Void) {
        finish = result
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: height), configuration: config)
        web.navigationDelegate = self
        self.web = web
        load(background: "white")
    }

    private func load(background: String) {
        let svg = source.data.base64EncodedString()
        web?.loadHTMLString("""
            <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
            <style>html,body{margin:0;overflow:hidden;background:\(background)}img{display:block;width:100vw;height:100vh;object-fit:fill}</style>
            <img alt="" src="data:image/svg+xml;base64,\(svg)">
            """, baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme
        decisionHandler(scheme == "about" || scheme == "data" || scheme == nil ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
        webView.createPDF(configuration: configuration) { [weak self] result in
            guard let self else { return }
            do {
                let data = try result.get()
                let image = try self.renderPDF(data, background: self.white == nil ? 1 : 0)
                if let white = self.white {
                    let result = try self.restoreTransparency(white: white, black: image)
                    self.complete(.success(result))
                } else {
                    self.white = image
                    self.load(background: "black")
                }
            } catch { self.complete(.failure(error)) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { complete(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        complete(.failure(error))
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { complete(.failure(DrawingFileError.image)) }

    private func complete(_ result: Result<CGImage, Error>) {
        let handler = finish
        finish = nil
        web = nil
        white = nil
        handler?(result)
    }

    private func context() -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: paintSpace, bitmapInfo: rasterInfo.rawValue)
    }

    private func renderPDF(_ bytes: Data, background: CGFloat) throws -> CGImage {
        guard let provider = CGDataProvider(data: bytes as CFData), let pdf = CGPDFDocument(provider),
              let page = pdf.page(at: 1), let context = context() else { throw DrawingFileError.image }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: background, alpha: 1))
        context.fill(bounds)
        context.concatenate(page.getDrawingTransform(.mediaBox, rect: bounds, rotate: 0, preserveAspectRatio: false))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw DrawingFileError.image }
        return image
    }

    private func restoreTransparency(white: CGImage, black: CGImage) throws -> CGImage {
        guard let ctx = context(), let destination = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw DrawingFileError.image }
        // The difference between the two backgrounds is the transparent fraction.
        let lightData = white.dataProvider?.data
        let darkData = black.dataProvider?.data
        guard let lightData, let darkData, let whiteBytes = CFDataGetBytePtr(lightData),
              let blackBytes = CFDataGetBytePtr(darkData) else { throw DrawingFileError.image }
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            let trans = (Int(whiteBytes[i]) - Int(blackBytes[i]) +
                         Int(whiteBytes[i + 1]) - Int(blackBytes[i + 1]) +
                         Int(whiteBytes[i + 2]) - Int(blackBytes[i + 2]) + 1) / 3
            let alpha = UInt8(clamping: 255 - trans)
            for c in 0..<3 { destination[i + c] = min(alpha, blackBytes[i + c]) }
            destination[i + 3] = alpha
        }
        guard let image = ctx.makeImage() else { throw DrawingFileError.image }
        return image
    }
}

enum SVGWriter {
    static func write(_ drawing: Painting, to url: URL) throws {
        var lines = [#"<svg xmlns="http://www.w3.org/2000/svg""# +
            " width=\"\(drawing.width)\" height=\"\(drawing.height)\" viewBox=\"0 0 \(drawing.width) \(drawing.height)\">"]
        func number(_ value: Double) -> String {
            String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        func point(_ value: CGPoint) -> String { "\(number(value.x)) \(number(value.y))" }
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                 .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        func commands(_ path: VectorPath) -> String {
            guard let first = path.nodes.first?.point, path.nodes.count > 1 else { return "" }
            var segments = ["M \(point(first))"]
            var pairs = Array(zip(path.nodes,path.nodes.dropFirst()))
            if path.closed { pairs.append((path.nodes.last!,path.nodes.first!)) }
            for (from,to) in pairs {
                if from.outgoing != nil || to.incoming != nil {
                    segments.append("C \(point(from.outgoing ?? from.point)) \(point(to.incoming ?? to.point)) \(point(to.point))")
                } else { segments.append("L \(point(to.point))") }
            }
            if path.closed { segments.append("Z") }
            return segments.joined(separator:" ")
        }
        func visit(_ parent: UUID?, indent: String) {
            for layer in drawing.children(of: parent) {
                if layer.draftLayer || (layer.kind != .vector && layer.kind != .group) { continue }
                let offset = point(layer.offset)
                var clip = ""
                if layer.maskEnabled,let paths = layer.vectorMask {
                    let id = "clip-"+layer.id.uuidString
                    let data = paths.map(commands).joined(separator:" ")
                    lines.append("\(indent)<defs><clipPath id=\"\(id)\"><path d=\"\(data)\" clip-rule=\"evenodd\"/></clipPath></defs>")
                    clip = " clip-path=\"url(#\(id))\""
                }
                lines.append("\(indent)<g aria-label=\"\(escape(layer.name))\" transform=\"translate(\(offset))\" opacity=\"\(number(layer.opacity))\"\(layer.visible ? "" : " display=\"none\"")\(clip)>")
                for path in layer.paths {
                    let data = commands(path)
                    guard !data.isEmpty else { continue }
                    let fill = path.fill.map { "#" + Pigment($0).hex } ?? "none"
                    let stroke = path.width > 0 ? "#" + Pigment(path.stroke).hex : "none"
                    lines.append("\(indent)  <path d=\"\(data)\" fill=\"\(fill)\" stroke=\"\(stroke)\" stroke-width=\"\(number(path.width))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>")
                }
                if layer.kind == .group { visit(layer.id, indent: indent + "  ") }
                lines.append("\(indent)</g>")
            }
        }
        visit(nil, indent: "  ")
        lines.append("</svg>")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
