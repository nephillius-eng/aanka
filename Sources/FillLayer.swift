import SwiftUI
import AppKit

enum LayerFillKind: String, CaseIterable, Codable, Identifiable {
    case solid = "Solid Color", linear = "Linear Gradient", radial = "Radial Gradient"
    var id: Self { self }
}

struct LayerFill: Codable, Equatable {
    var kind: LayerFillKind
    var foreground: UInt32
    var background: UInt32
    var transparent = false
    var angle = 0.0

    var valid: Bool {
        foreground <= 0xFFFFFF && background <= 0xFFFFFF && (-180...180).contains(angle)
    }

    func gradient(in area: CGRect,space: CGColorSpace) -> AankaGradient {
        let center = AankaPoint(x:area.midX,y:area.midY)
        let radians = angle * .pi/180
        let x = cos(radians), y = sin(radians)
        let reach = (abs(x)*area.width + abs(y)*area.height)*0.5
        let first = rgb(foreground,in:space)
        let last = transparent ? AankaRGBA() : rgb(background,in:space)
        switch kind {
        case .solid:
            return AankaGradient(start:center,end:center,foreground:first,background:first,radial:false)
        case .linear:
            let start = AankaPoint(x:center.x-x*reach,y:center.y-y*reach)
            let end = AankaPoint(x:center.x+x*reach,y:center.y+y*reach)
            return AankaGradient(start:start,end:end,foreground:first,background:last,radial:false)
        case .radial:
            let end = AankaPoint(x:center.x+min(area.width,area.height)*0.5,y:center.y)
            return AankaGradient(start:center,end:end,foreground:first,background:last,radial:true)
        }
    }

    private func rgb(_ value: UInt32,in space: CGColorSpace) -> AankaRGBA {
        let pigment = Pigment(value)
        let components = pigment.color.cgColor.converted(to:space,intent:.defaultIntent,options:nil)?.components
            ?? [Double(pigment.red)/255,Double(pigment.green)/255,Double(pigment.blue)/255,1]
        return AankaRGBA(r:Float(components[0]),g:Float(components[1]),b:Float(components[2]),a:1)
    }
}

final class FillDraft: ObservableObject {
    @Published var settings: LayerFill
    init(_ settings: LayerFill) { self.settings = settings }
}

struct FillEditor: View {
    @ObservedObject var draft: FillDraft
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Picker("Fill",selection:$draft.settings.kind) {
                ForEach(LayerFillKind.allCases) { Text($0.rawValue).tag($0) }
            }
            ColorPicker(draft.settings.kind == .solid ? "Color" : "Start Color",
                        selection:color(\.foreground),supportsOpacity:false)
            if draft.settings.kind != .solid {
                Toggle("Fade to Transparent",isOn:$draft.settings.transparent).toggleStyle(.checkbox)
                if !draft.settings.transparent {
                    ColorPicker("End Color",selection:color(\.background),supportsOpacity:false)
                }
            }
            if draft.settings.kind == .linear {
                HStack {
                    Text("Angle")
                    StudioValueTrack(label:"Angle",value:$draft.settings.angle,range:-180...180,step:1)
                    StudioNumberField(label:"Angle",value:Binding(get:{ draft.settings.angle },set:{
                        if $0.isFinite { draft.settings.angle = min(180,max(-180,$0)) }
                    }))
                }
            }
        }.font(.system(size:11)).padding(10).frame(width:270)
    }

    private func color(_ property: WritableKeyPath<LayerFill,UInt32>) -> Binding<Color> {
        Binding(get:{
            Color(nsColor:Pigment(draft.settings[keyPath:property]).color)
        },set:{ choice in
            guard let rgb = NSColor(choice).usingColorSpace(.sRGB) else { return }
            let r = UInt32((brushUnit(rgb.redComponent)*255).rounded())
            let g = UInt32((brushUnit(rgb.greenComponent)*255).rounded())
            let b = UInt32((brushUnit(rgb.blueComponent)*255).rounded())
            draft.settings[keyPath:property] = (r<<16)|(g<<8)|b
        })
    }
}
