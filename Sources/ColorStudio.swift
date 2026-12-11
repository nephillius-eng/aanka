import AppKit
import SwiftUI

struct StudioColor: Equatable {
    var hue: Double
    var saturation: Double
    var value: Double

    init(hue: Double,saturation: Double,value: Double) {
        self.hue = hue.isFinite ? hue - floor(hue) : 0
        self.saturation = brushUnit(saturation)
        self.value = brushUnit(value)
    }

    init(_ pigment: Pigment, retainedHue: Double = 0) {
        let r = Double(pigment.red)/255, g = Double(pigment.green)/255, b = Double(pigment.blue)/255
        let high = max(r,g,b), low = min(r,g,b), delta = high-low
        var h = retainedHue
        if delta > 0 {
            if high == r { h = (g-b)/delta/6 }
            else if high == g { h = ((b-r)/delta+2)/6 }
            else { h = ((r-g)/delta+4)/6 }
        }
        self.init(hue:h,saturation:high == 0 ? 0 : delta/high,value:high)
    }

    var channels: [Double] {
        let chroma = value*saturation
        let angle = hue*6
        let x = chroma*(1-abs(angle.truncatingRemainder(dividingBy:2)-1))
        let parts: [Double]
        switch Int(angle) {
        case 0: parts = [chroma,x,0]
        case 1: parts = [x,chroma,0]
        case 2: parts = [0,chroma,x]
        case 3: parts = [0,x,chroma]
        case 4: parts = [x,0,chroma]
        default: parts = [chroma,0,x]
        }
        return parts.map { $0 + value - chroma }
    }

    var pigment: Pigment { Self.rgb(channels) }

    static func rgb(_ channels: [Double]) -> Pigment {
        let bytes = channels.map { UInt32((brushUnit($0)*255).rounded()) }
        return Pigment((bytes[0]<<16) | (bytes[1]<<8) | bytes[2])
    }

    var lightness: Double { value*(1-saturation/2) }
    var hslSaturation: Double {
        let complement = min(lightness,1-lightness)
        return complement > 0 ? brushUnit((value-lightness)/complement) : 0
    }

    static func hsl(hue: Double,saturation: Double,lightness: Double) -> Self {
        let l = brushUnit(lightness), s = brushUnit(saturation)
        let v = l+s*min(l,1-l)
        return Self(hue:hue,saturation:v > 0 ? 2*(1-l/v) : 0,value:v)
    }

    static func parseHex(_ input: String) -> Pigment? {
        let value = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard digits.count == 6, let bits = UInt32(digits,radix:16) else { return nil }
        return Pigment(bits)
    }

    static func ringHue(x: Double,y: Double) -> Double {
        let turn = atan2(y,x)/(2 * .pi)
        return turn-floor(turn)
    }
}

enum ColorBook {
    static let defaults: [UInt32] = [0x292421,0x67616A,0xB0A3AA,0xEBDBCF,0xFFFFFF,0xF68971,0xB34E59,
                                      0xE7AD53,0x868D57,0x60A294,0x537DAB,0x8E73B6,0xD48FAC,0x633F39]
    static func read(_ name: String) -> [Pigment]? {
        UserDefaults.standard.stringArray(forKey:"aanka.colors."+name)?.compactMap(StudioColor.parseHex)
    }
    static func write(_ colors: [Pigment],_ name: String) {
        UserDefaults.standard.set(colors.map(\.hex),forKey:"aanka.colors."+name)
    }
    static func inserting(_ color: Pigment, into recent: [Pigment]) -> [Pigment] {
        Array(([color] + recent.filter { $0 != color }).prefix(16))
    }
}

struct StudioColorPanel: View {
    private enum Model: String, CaseIterable { case hsv = "HSV", rgb = "RGB", hsl = "HSL" }
    @ObservedObject var workspace: Workspace
    let actions: AankaDelegate
    private enum NameAction: Equatable { case create, rename, swatch(UUID,Int) }
    @State private var nameAction: NameAction?
    @State private var proposedName = ""
    @State private var selection = StudioColor(Pigment(0x292421))
    @State private var background = false
    @State private var model = Model.hsv
    @State private var hex = ""
    @State private var hslEdgeSaturation = 0.0
    private let accent = Color(red:1,green:0.53,blue:0.40)

    private var active: Pigment { background ? workspace.alternate : workspace.pigment }
    private var hslSaturation: Double {
        (0...1).contains(selection.lightness) && (selection.lightness == 0 || selection.lightness == 1)
            ? hslEdgeSaturation : selection.hslSaturation
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:6) {
                    channelSwatch(workspace.pigment,editingBackground:false)
                    channelSwatch(workspace.alternate,editingBackground:true)
                    Button { workspace.swapColors() } label: { Image(systemName:"arrow.left.arrow.right") }
                        .help("Swap foreground and background").accessibilityLabel("Swap colors")
                    Spacer(minLength:0)
                    TextField("Hex",text:$hex).font(.system(size:11,design:.monospaced))
                        .textFieldStyle(.roundedBorder).frame(width:72).onSubmit {
                            if let pigment = StudioColor.parseHex(hex) { set(StudioColor(pigment,retainedHue:selection.hue)) }
                            else { hex = active.hex; NSSound.beep() }
                        }
                }
                wheel.aspectRatio(1,contentMode:.fit).frame(maxWidth:202).frame(maxWidth:.infinity)
                Picker("Color channels",selection:$model) {
                    ForEach(Model.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                ForEach(0..<3) { index in channel(index) }

                if !workspace.recentColors.isEmpty {
                    Text("Recent Colors").font(.system(size:10,weight:.semibold))
                    swatches(workspace.recentColors.map { ColorPalette.Swatch($0) })
                }
                HStack(spacing:5) {
                    Picker("Palette",selection:Binding(get:{ workspace.activePalette.id },set:workspace.selectPalette)) {
                        ForEach(workspace.colorPalettes) { Text($0.name).tag($0.id) }
                    }.labelsHidden().help("Choose a swatch palette")
                    Button { workspace.addSwatch(active) } label: { Image(systemName:"plus") }
                        .help("Save active color").accessibilityLabel("Save active color")
                    Menu {
                        Button("New Palette…") { proposedName = ""; nameAction = .create }
                        Button("Rename Palette…") { proposedName = workspace.activePalette.name; nameAction = .rename }
                        Divider()
                        Button("Import Palette…") { actions.importPalette() }
                        Menu("Export Palette") {
                            ForEach(PaletteFormat.allCases,id:\.self) { format in
                                Button(format.title) { actions.exportPalette(format) }
                            }
                        }.disabled(workspace.activePalette.swatches.isEmpty)
                    } label: { Image(systemName:"ellipsis") }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Manage Palettes")
                }
                let palette = workspace.activePalette
                swatches(palette.swatches,paletteID:palette.id)
            }.padding(10)
        }
        .controlSize(.small)
        .onAppear { refresh() }
        .onChange(of:active) { _ in refresh() }
        .onChange(of:background) { _ in refresh() }
        .alert("Palette Name",isPresented:Binding(get:{ nameAction != nil },set:{ if !$0 { nameAction = nil } })) {
            TextField("Name",text:$proposedName)
            Button("Save") { saveName() }
            Button("Cancel",role:.cancel) {}
        }
    }

    private func refresh() {
        if selection.pigment != active { selection = StudioColor(active,retainedHue:selection.hue) }
        hex = active.hex
    }

    private func set(_ color: StudioColor) {
        selection = color
        let pigment = color.pigment
        if background { if workspace.alternate != pigment { workspace.alternate = pigment } }
        else if workspace.pigment != pigment { workspace.pigment = pigment }
        hex = pigment.hex
    }

    private func channelSwatch(_ paint: Pigment,editingBackground: Bool) -> some View {
        Button { background = editingBackground } label: {
            Rectangle().fill(Color(nsColor:paint.color)).frame(width:23,height:20)
                .overlay(Rectangle().strokeBorder(background == editingBackground ? accent : .secondary,
                                                  lineWidth:background == editingBackground ? 2 : 1))
        }.buttonStyle(.plain)
            .accessibilityLabel(editingBackground ? "Edit background color" : "Edit foreground color")
    }

    private var wheel: some View {
        GeometryReader { layout in
            let size = min(layout.size.width,layout.size.height)
            let center = size/2
            let line = size*0.105
            let radius = center-line/2-3
            let square = size*0.515
            let phase = selection.hue*2 * .pi
            let pure = Color(hue:selection.hue,saturation:1,brightness:1)
            let hues = (0...12).map { Color(hue:Double($0)/12,saturation:1,brightness:1) }
            ZStack {
                Circle().strokeBorder(AngularGradient(colors:hues,center:.center),lineWidth:line)
                    .padding(3)
                Circle().strokeBorder(.white,lineWidth:1.5).background(.black.opacity(0.35),in:Circle())
                    .frame(width:13,height:13)
                    .position(x:center+radius*cos(phase),y:center+radius*sin(phase)).allowsHitTesting(false)
                Rectangle()
                    .fill(LinearGradient(colors:[.white,pure],startPoint:.leading,endPoint:.trailing))
                    .overlay(LinearGradient(colors:[.clear,.black],startPoint:.top,endPoint:.bottom))
                    .overlay {
                        Circle().strokeBorder(.white,lineWidth:1.5)
                            .background(.black.opacity(0.2),in:Circle()).frame(width:11,height:11)
                            .position(x:selection.saturation*square,y:(1-selection.value)*square)
                    }
                    .frame(width:square,height:square).allowsHitTesting(false)
            }.frame(width:size,height:size).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { event in
                    updateWheel(event,center:center,square:square,radius:radius,line:line)
                })
                .accessibilityHidden(true)
        }
    }

    private func updateWheel(_ event: DragGesture.Value,center: Double,square: Double,radius: Double,line: Double) {
        let start = event.startLocation
        let offset = center-square/2
        let inner = CGRect(x:offset,y:offset,width:square,height:square)
        if inner.insetBy(dx:-2,dy:-2).contains(start) {
            set(StudioColor(hue:selection.hue,saturation:(event.location.x-offset)/square,
                            value:1-(event.location.y-offset)/square))
        } else if abs(hypot(start.x-center,start.y-center)-radius) <= line/2+5 {
            let x = event.location.x-center, y = event.location.y-center
            if hypot(x,y)>0.01 {
                set(StudioColor(hue:StudioColor.ringHue(x:x,y:y),saturation:selection.saturation,value:selection.value))
            }
        }
    }

    private func channel(_ index: Int) -> some View {
        let labels = model == .rgb ? ["Red","Green","Blue"] :
            model == .hsv ? ["Hue","Saturation","Value"] : ["Hue","Saturation","Lightness"]
        let upper = model == .rgb ? 255.0 : index == 0 ? 359.0 : 100.0
        let value = Binding<Double>(get: {
            if model == .rgb { return (selection.channels[index]*255).rounded() }
            let values = model == .hsv ? [selection.hue*360,selection.saturation*100,selection.value*100]
                : [selection.hue*360,hslSaturation*100,selection.lightness*100]
            return min(upper,values[index].rounded())
        },set: { next in
            if model == .rgb {
                var values = selection.channels
                values[index] = next/255
                set(StudioColor(StudioColor.rgb(values),retainedHue:selection.hue))
            } else if model == .hsv {
                var values = [selection.hue,selection.saturation,selection.value]
                values[index] = next/(index == 0 ? 360 : 100)
                set(StudioColor(hue:values[0],saturation:values[1],value:values[2]))
            } else {
                var values = [selection.hue,hslSaturation,selection.lightness]
                values[index] = next/(index == 0 ? 360 : 100)
                hslEdgeSaturation = values[1]
                set(StudioColor.hsl(hue:values[0],saturation:values[1],lightness:values[2]))
            }
        })
        return HStack(spacing:5) {
            Text(labels[index]).font(.system(size:10)).frame(width:52,alignment:.leading)
            Slider(value:value,in:0...upper,step:1).labelsHidden().accessibilityLabel(labels[index])
            Text(String(Int(value.wrappedValue))).font(.system(size:10,design:.monospaced))
                .frame(width:26,alignment:.trailing)
        }
    }

    private func saveName() {
        let value = proposedName.trimmingCharacters(in:.whitespacesAndNewlines)
        switch nameAction {
        case .create:
            if !value.isEmpty { actions.createPalette(value) }
        case .rename:
            workspace.renamePalette(value)
        case .swatch(let id,let index):
            workspace.changeSwatch(index,in:id,name:value)
        case nil: break
        }
        nameAction = nil
    }

    private func swatches(_ entries: [ColorPalette.Swatch],paletteID: UUID? = nil) -> some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:8),spacing:3) {
            ForEach(entries.indices,id:\.self) { index in
                let swatch = entries[index]
                if let pigment = swatch.pigment {
                    let title = swatch.name.isEmpty ? "#"+swatch.hex : swatch.name+"  #"+swatch.hex
                    Button { set(StudioColor(pigment,retainedHue:selection.hue)) } label: {
                        Rectangle().fill(Color(nsColor:pigment.color)).frame(height:17)
                            .overlay(Rectangle().strokeBorder(pigment == active ? accent : .white.opacity(0.2)))
                    }.buttonStyle(.plain).help(title).accessibilityLabel(title)
                        .contextMenu {
                            if let paletteID {
                                Button("Name Swatch…") {
                                    proposedName = swatch.name
                                    nameAction = .swatch(paletteID,index)
                                }
                                Button("Remove Swatch") { workspace.changeSwatch(index,in:paletteID,name:nil) }
                            }
                        }
                }
            }
        }
    }
}
