import SwiftUI

struct BrushSettingsPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var target = DynamicTarget.size
    @State private var motionOpen = false
    @State private var textureOpen = false
    @State private var dynamicsOpen = false
    @State private var mediaOpen = true

    private var profile: Binding<BrushProfile> { $workspace.brushProfile }

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Text(workspace.brushTitle).font(.system(size:11,weight:.semibold)).lineLimit(1)
                    Spacer()
                    Button("Reset") { workspace.resetBrushProfile() }.buttonStyle(.borderless)
                }
                BrushSampleView(sample:workspace.liveBrushSample)
                    .frame(maxWidth:.infinity).frame(height:52)
                    .background(
                        LinearGradient(stops:[.init(color:Color(red:0.77,green:0.74,blue:0.69),location:0),
                            .init(color:Color(red:0.77,green:0.74,blue:0.69),location:0.53),
                            .init(color:Color(red:0.33,green:0.33,blue:0.35),location:0.53),
                            .init(color:Color(red:0.33,green:0.33,blue:0.35),location:1)],
                            startPoint:.leading,endPoint:.trailing)
                    )
                    .overlay(Rectangle().strokeBorder(.white.opacity(0.12)))
                    .accessibilityLabel("Live brush stroke preview")
                HStack(spacing:4) {
                    ForEach([DynamicTarget.size,.opacity,.rotation],id:\.self) { parameter in
                        Button(parameter == .rotation ? "Angle Curve" : parameter.rawValue) {
                            target = parameter
                            dynamicsOpen = true
                            DispatchQueue.main.async { scroll.scrollTo("brush-curves",anchor:.top) }
                        }.font(.system(size:9))
                    }
                }
                slider("Brush Size", Binding(get:{ workspace.activeDiameter },set:{ workspace.activeDiameter = $0 }),
                       range:1...300, caption:"\(Int(workspace.activeDiameter.rounded())) px", step:1)
                slider("Opacity", $workspace.opacity, range:0.01...1)
                Picker("Edge", selection:Binding(get:{ workspace.brushProfile.edge ?? .standard },
                                                  set:{ workspace.brushProfile.edge = $0 })) {
                    ForEach(BrushEdge.allCases) { Text($0.rawValue).tag($0) }
                }.accessibilityLabel("Anti-aliasing")
                Picker("Engine", selection: Binding(get:{ workspace.brushProfile.engine }, set:{ engine in
                    var design = workspace.brushProfile
                    let standard = BrushProfile.standard(engine)
                    design.engine = engine; design.buildUp = standard.buildUp
                    if engine != .pixel {
                        design.hardness = standard.hardness
                        design.flow = standard.flow
                    }
                    if engine == .watercolor || engine == .impasto {
                        design.wetness = standard.wetness
                        design.spacing = standard.spacing
                        design.roundness = standard.roundness
                        if design.grain == .none {
                            design.grain = standard.grain
                            design.grainStrength = standard.grainStrength
                        }
                    }
                    workspace.brushProfile = design
                })) {
                    ForEach(StrokeEngine.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Paint Blend", selection:Binding(get:{ workspace.brushProfile.paintBlend ?? .normal },
                                                       set:{ workspace.brushProfile.paintBlend = $0 })) {
                    ForEach(LayerBlend.allCases.filter { $0 != .pass && $0 != .dissolve },id:\.self) { Text($0.rawValue).tag($0) }
                }
                slider("Flow", profile.flow)
                slider("Amount of Paint", profile.amount)
                slider("Density of Paint", profile.density)
                slider("Dab Opacity Cap", profile.dabCap)
                slider("Hardness", profile.hardness)
                if workspace.brushProfile.engine != .smudge && workspace.brushProfile.engine != .airbrush {
                    Toggle("Build Up Paint", isOn: profile.buildUp).toggleStyle(.checkbox)
                }

                Toggle("Continuous Spacing",isOn:Binding(get:{ workspace.brushProfile.fillsStrokeGaps },
                    set:{ workspace.brushProfile.continuousSpacing = $0 })).toggleStyle(.checkbox)
                    .help("Keep dabs close on narrow or lightly pressed strokes")
                Divider()
                DisclosureGroup("Motion and Stabilization", isExpanded:$motionOpen) {
                    VStack(alignment:.leading,spacing:6) {
                        Picker("Position Filter", selection:profile.stabilizer) {
                            ForEach(StabilizerKind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        slider("Stabilization Strength", $workspace.smoothing)
                        slider("Pressure Smoothing", profile.pressureSmoothing)
                        slider("Spacing", profile.spacing, range:0...1.5, caption:workspace.brushProfile.spacing == 0 ? "Auto" : nil)
                        slider("Tip Angle", profile.angle, range:-180...180, degree:true)
                        slider("Roundness", profile.roundness, range:0.08...1)
                        slider("Scatter", profile.scatter)
                        slider("Start Taper", Binding(get:{ workspace.brushProfile.startTaper ?? 0 },
                                                      set:{ workspace.brushProfile.startTaper = $0 }))
                        slider("End Taper", Binding(get:{ workspace.brushProfile.endTaper ?? 0 },
                                                    set:{ workspace.brushProfile.endTaper = $0 }))
                    }.padding(.top,6)
                }
                Divider()
                DisclosureGroup("Texture and Dual Tip", isExpanded:$textureOpen) {
                    VStack(alignment:.leading,spacing:6) {
                        Picker("Texture", selection:profile.grain) {
                            ForEach(BrushTexture.allCases) { Text($0.rawValue).tag($0) }
                        }
                        if workspace.brushProfile.grain != .none {
                            Picker("Grain Blend", selection:Binding(get:{ workspace.brushProfile.grainMode ?? .multiply },
                                                                    set:{ workspace.brushProfile.grainMode = $0 })) {
                                ForEach(AlphaCombine.allCases) { Text($0.rawValue).tag($0) }
                            }
                            slider("Grain Strength", profile.grainStrength)
                            slider("Grain Scale", profile.grainScale, range:0.2...5)
                        }
                        Picker("Secondary Tip", selection:profile.dual) {
                            ForEach(DualTip.allCases.filter { $0 != .sampled || workspace.brushProfile.dualBitmap != nil }) { Text($0.rawValue).tag($0) }
                        }
                        if workspace.brushProfile.dual != .none {
                            Picker("Combine", selection:profile.dualMode) {
                                ForEach(AlphaCombine.allCases) { Text($0.rawValue).tag($0) }
                            }
                            slider("Secondary Size", profile.dualSize, range:0.1...1.5)
                            slider("Secondary Spacing", profile.dualSpacing, range:0.1...4)
                            slider("Secondary Scatter", profile.dualScatter)
                            slider("Secondary Angle", profile.dualAngle, range:-180...180, degree:true)
                        }
                    }.padding(.top,6)
                }
                Divider()
                DisclosureGroup("Dynamics Curves", isExpanded:$dynamicsOpen) {
                    dynamicsControls
                }.id("brush-curves")
                mediaSection
            }.padding(9)
        }.font(.system(size:10)).controlSize(.small)
        }
    }

    private var dynamicsControls: some View {
        let control = Binding(get:{ workspace.brushProfile.control(target) }, set:{ workspace.brushProfile.setControl(target,$0) })
        return VStack(alignment:.leading,spacing:6) {
            Picker("Parameter", selection:$target) {
                ForEach(DynamicTarget.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("Input", selection:control.input) {
                ForEach(BrushInput.allCases) { Text($0.rawValue).tag($0) }
            }
            if control.wrappedValue.input != .off {
                CurveTrack(curve:control.curve).frame(height:73)
                slider("Minimum", control.minimum)
                slider("Maximum", control.maximum)
                slider("Jitter", control.jitter)
                Button("Reset Curve") { control.wrappedValue.curve = TransferCurve() }.buttonStyle(.borderless)
            }
        }.padding(.top,6)
    }

    @ViewBuilder private var mediaSection: some View {
        let kind = workspace.brushProfile.engine
        switch kind {
        case .smudge, .watercolor, .impasto, .bristle, .hatching, .spray:
            Divider()
            DisclosureGroup(kind.rawValue,isExpanded:$mediaOpen) {
                VStack(alignment:.leading,spacing:6) {
                    if kind == .smudge {
                        Picker("Pickup", selection:profile.smudgeMode) { ForEach(SmudgeMode.allCases) { Text($0.rawValue).tag($0) } }
                        Toggle("Sample Merged Layers", isOn:profile.sampleMerged).toggleStyle(.checkbox)
                        slider("Smudge Length", profile.smudgeLength)
                        slider("Foreground Color Rate", profile.colorRate)
                    } else if kind == .watercolor {
                        slider("Water",water(\.water))
                        slider("Pigment Load",water(\.pigment))
                        slider("Granulation",water(\.granulation))
                        slider("Edge Darkening",water(\.edgeDarkening))
                    } else if kind == .impasto {
                        slider("Paint Thickness",impasto(\.thickness))
                        slider("Color Pickup",impasto(\.pickup))
                        slider("Bristle Ridges",impasto(\.ridges))
                        slider("Light Angle",impasto(\.lightAngle),range:-180...180,degree:true)
                    } else if kind == .spray {
                        slider("Particles", profile.sprayRate)
                    } else {
                        slider(kind == .bristle ? "Bristle Density" : "Line Density", profile.mediaDensity)
                        if kind == .hatching { slider("Hatch Angle", profile.hatchAngle, range:-180...180,degree:true) }
                    }
                }.padding(.top,6)
            }
        default: EmptyView()
        }
    }

    private func water(_ key: WritableKeyPath<WaterMedia,Double>) -> Binding<Double> {
        Binding(get:{ workspace.brushProfile.waterSettings[keyPath:key] },set:{
            var settings = workspace.brushProfile.waterSettings
            settings[keyPath:key] = $0
            workspace.brushProfile.waterMedia = settings
        })
    }

    private func impasto(_ key: WritableKeyPath<ImpastoMedia,Double>) -> Binding<Double> {
        Binding(get:{ workspace.brushProfile.impastoSettings[keyPath:key] },set:{
            var settings = workspace.brushProfile.impastoSettings
            settings[keyPath:key] = $0
            workspace.brushProfile.impastoMedia = settings
        })
    }

    private func slider(_ label: String, _ binding: Binding<Double>, range: ClosedRange<Double> = 0...1,
                        degree: Bool = false, caption: String? = nil, step: Double? = nil) -> some View {
        HStack(spacing: 5) {
            Text(label).lineLimit(1).frame(minWidth:79,maxWidth:110,alignment:.leading)
            Slider(value:binding,in:range,step:step ?? (degree ? 1 : 0.01)).accessibilityLabel(label)
            let value = Int((binding.wrappedValue * (degree ? 1 : 100)).rounded())
            Text(caption ?? (degree ? "\(value)°" : "\(value)%"))
                .monospacedDigit().frame(width:35,alignment:.trailing)
        }
    }
}

private struct CurveTrack: View {
    @Binding var curve: TransferCurve
    @State private var dragged: Int?

    var body: some View {
        GeometryReader { proxy in
            let width = max(1,proxy.size.width-12), height = max(1,proxy.size.height-10)
            let graph = Color(red:0.11,green:0.11,blue:0.13)
            ZStack(alignment:.topLeading) {
                graph
                Path { path in
                    for i in 0...4 {
                        let x = 6+width*CGFloat(i)/4
                        let y = 5+height*CGFloat(i)/4
                        path.move(to:CGPoint(x:x,y:5)); path.addLine(to:CGPoint(x:x,y:height+5))
                        path.move(to:CGPoint(x:6,y:y)); path.addLine(to:CGPoint(x:width+6,y:y))
                    }
                }.stroke(Color.white.opacity(0.12),lineWidth:0.5)
                Path { path in
                    for i in 0...40 {
                        let f = Double(i)/40
                        let p = CGPoint(x:6+width*f,y:5+height*(1-curve.value(f)))
                        if i == 0 { path.move(to:p) } else { path.addLine(to:p) }
                    }
                }.stroke(Color.orange,lineWidth:1.3)
                ForEach(0..<5,id:\.self) { i in
                    let value = curve.values.count == 5 ? curve.values[i] : Double(i)*0.25
                    Circle().fill(dragged == i ? .white : .orange).frame(width:7,height:7)
                        .position(x:6+width*Double(i)/4,y:5+height*(1-value))
                        .accessibilityLabel("Curve point \(i+1)")
                        .accessibilityValue("\(Int(value*100)) percent")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: set(i,value+0.05)
                            case .decrement: set(i,value-0.05)
                            @unknown default: break
                            }
                        }
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { gesture in
                    let i = dragged ?? min(4,max(0,Int(((gesture.startLocation.x-6)/width*4).rounded())))
                    dragged = i
                    set(i,1-(gesture.location.y-5)/height)
                }.onEnded { _ in dragged = nil })
        }
    }

    private func set(_ index: Int, _ value: Double) {
        if curve.values.count != 5 { curve = TransferCurve() }
        curve.values[index] = brushUnit(value)
    }
}
