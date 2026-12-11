import SwiftUI

struct StudioValueTrack: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var editing: (Bool) -> Void = { _ in }
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let fraction = brushUnit((value-range.lowerBound)/(range.upperBound-range.lowerBound))
            ZStack(alignment:.leading) {
                Rectangle().fill(Color.white.opacity(0.065))
                Rectangle().fill(Color.orange.opacity(dragging ? 0.62 : 0.36)).frame(width:geometry.size.width*fraction)
                Rectangle().fill(Color.orange.opacity(0.9)).frame(width:1)
                    .offset(x:max(0,geometry.size.width*fraction-1))
                Rectangle().strokeBorder(.white.opacity(0.15),lineWidth:1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged { gesture in
                if !dragging { dragging = true; editing(true) }
                let fraction = brushUnit(gesture.location.x/max(1,geometry.size.width))
                let mapped = range.lowerBound+fraction*(range.upperBound-range.lowerBound)
                assign(mapped)
            }.onEnded { _ in
                dragging = false
                editing(false)
            })
        }
        .frame(minWidth:20,idealHeight:14,maxHeight:14)
        .help("Drag to adjust \(label)")
        .accessibilityLabel(label)
        .accessibilityValue(Text(value.formatted(.number.precision(.fractionLength(0...2)))))
        .accessibilityAdjustableAction { direction in
            editing(true)
            if direction == .increment { assign(value+step) }
            if direction == .decrement { assign(value-step) }
            editing(false)
        }
    }

    private func assign(_ input: Double) {
        value = min(range.upperBound,max(range.lowerBound,(input/step).rounded()*step))
    }
}

struct StudioNumberField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        TextField(label,value:$value,format:.number.precision(.fractionLength(0...1)))
            .labelsHidden().textFieldStyle(.plain).monospacedDigit().multilineTextAlignment(.trailing)
            .padding(.horizontal,4).frame(width:36,height:17)
            .background(Color.black.opacity(0.26))
            .overlay(Rectangle().strokeBorder(.white.opacity(0.18),lineWidth:1).allowsHitTesting(false))
    }
}
