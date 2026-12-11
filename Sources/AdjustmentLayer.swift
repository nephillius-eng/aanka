import SwiftUI

enum AdjustmentKind: String, Codable, CaseIterable, Identifiable {
    case brightnessContrast = "Brightness and Contrast"
    case levels = "Levels"
    case hueSaturation = "Hue and Saturation"
    case grayscale = "Grayscale"
    case invert = "Invert"
    case curves = "Curves"

    var id: Self { self }

    var engineValue: Int32 {
        switch self {
        case .brightnessContrast: AANKA_ADJUST_BRIGHTNESS_CONTRAST
        case .levels: AANKA_ADJUST_LEVELS
        case .hueSaturation: AANKA_ADJUST_HUE_SATURATION
        case .grayscale: AANKA_ADJUST_GRAYSCALE
        case .invert: AANKA_ADJUST_INVERT
        case .curves: AANKA_ADJUST_CURVE
        }
    }
}

struct LayerAdjustment: Codable, Equatable {
    var kind: AdjustmentKind
    var first = 0.0
    var second = 0.0
    var third = 0.0
    var curve = TransferCurve()

    init(_ kind: AdjustmentKind) {
        self.kind = kind
        if kind == .levels { second = 1; third = 1 }
    }

    var valid: Bool {
        guard [first,second,third].allSatisfy(\.isFinite),
              curve.points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return false }
        switch kind {
        case .brightnessContrast: return (-1...1).contains(first) && (-1...1).contains(second)
        case .levels: return (0...1).contains(first) && (0...1).contains(second) && second-first >= 0.001 && (0.1...5).contains(third)
        case .hueSaturation: return [first,second,third].allSatisfy { (-1...1).contains($0) }
        case .grayscale, .invert, .curves: return true
        }
    }

    var engineValue: AankaAdjustment {
        AankaAdjustment(kind:kind.engineValue,first:Float(first),second:Float(second),third:Float(third))
    }

    var lookup: [Float] {
        kind == .curves ? (0...255).map { Float(curve.value(Double($0)/255)) } : []
    }
}

extension Painting {
    func addAdjustment(_ kind: AdjustmentKind) {
        let layer = PaintLayer(kind.rawValue,kind:.adjustment)
        layer.adjustment = LayerAdjustment(kind)
        addLayer(layer,kind:.adjustment)
    }

    func flattenedForExchange() throws -> Painting {
        guard let image = flattenedImage(exporting:true) else { throw DrawingFileError.image }
        let layer = try DrawingFiles.rasterize(image,name:"Rendered Artwork",width:width,height:height,
                                               depth:depth,space:colorSpace)
        let copy = Painting()
        copy.reset(width:width,height:height,layers:[layer],url:nil,clean:true,depth:depth,profile:profile)
        return copy
    }
}

struct AdjustmentEditor: View {
    @Binding var settings: LayerAdjustment

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            switch settings.kind {
            case .brightnessContrast:
                parameter("Brightness",value:$settings.first,range:-1...1)
                parameter("Contrast",value:$settings.second,range:-1...1)
            case .levels:
                parameter("Black",value:$settings.first,range:0...max(0.001,settings.second-0.002))
                parameter("White",value:$settings.second,range:min(0.999,settings.first+0.002)...1)
                parameter("Gamma",value:$settings.third,range:0.1...5,scale:1)
            case .hueSaturation:
                parameter("Hue",value:$settings.first,range:-0.5...0.5,scale:360)
                parameter("Saturation",value:$settings.second,range:-1...1)
                parameter("Value",value:$settings.third,range:-1...1)
            case .curves:
                Picker("Curve",selection:Binding(get:{
                    CurvePreset.allCases.first { $0.curve == settings.curve }
                },set:{ preset in
                    if let preset { settings.curve = preset.curve }
                })) {
                    Text("Custom").tag(nil as CurvePreset?)
                    ForEach(CurvePreset.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }
                parameter("Shadows",value:curveValue(1),range:0...1)
                parameter("Midtones",value:curveValue(2),range:0...1)
                parameter("Highlights",value:curveValue(3),range:0...1)
            case .invert, .grayscale:
                Text("Use layer opacity and the mask to control the effect.").foregroundStyle(.secondary)
            }
        }.font(.system(size:11)).padding(10).frame(width:270)
    }

    private func curveValue(_ index: Int) -> Binding<Double> {
        Binding(get:{
            settings.curve.value(Double(index)/4)
        },set:{ value in
            var values = (0...4).map { settings.curve.value(Double($0)/4) }
            values[index] = value
            settings.curve = TransferCurve(values:values)
        })
    }

    private func parameter(_ label: String,value: Binding<Double>,range: ClosedRange<Double>,scale: Double = 100) -> some View {
        HStack {
            Text(label).frame(width:74,alignment:.leading)
            StudioValueTrack(label:label,value:value,range:range,step:1/scale)
            StudioNumberField(label:label,value:Binding(get:{ value.wrappedValue*scale },set:{
                if $0.isFinite { value.wrappedValue = min(range.upperBound,max(range.lowerBound,$0/scale)) }
            }))
        }
    }
}

final class AdjustmentDraft: ObservableObject {
    @Published var settings: LayerAdjustment
    init(_ settings: LayerAdjustment) { self.settings = settings }
}

struct AdjustmentDraftView: View {
    @ObservedObject var draft: AdjustmentDraft
    var body: some View { AdjustmentEditor(settings:$draft.settings) }
}
