import SwiftUI

struct BrushSettingsPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var target = DynamicTarget.size
    @State private var tipOpen = false
    @State private var motionOpen = false
    @State private var textureOpen = false
    @State private var dynamicsOpen = false
    @State private var mediaOpen = true

    private var profile: Binding<BrushProfile> { $workspace.activeBrushProfile }

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(workspace.brushTitle).font(.system(size:11,weight:.semibold)).lineLimit(1)
                    Spacer()
                    Button("Reset") { workspace.resetBrushProfile() }.buttonStyle(.borderless)
                }
                BrushSampleView(sample:workspace.liveBrushSample)
                    .frame(maxWidth:.infinity).frame(height:43)
                    .background(
                        LinearGradient(stops:[.init(color:Color(red:0.77,green:0.74,blue:0.69),location:0),
                            .init(color:Color(red:0.77,green:0.74,blue:0.69),location:0.53),
                            .init(color:Color(red:0.33,green:0.33,blue:0.35),location:0.53),
                            .init(color:Color(red:0.33,green:0.33,blue:0.35),location:1)],
                            startPoint:.leading,endPoint:.trailing)
                    )
                    .overlay(Rectangle().strokeBorder(.white.opacity(0.12)))
                    .accessibilityLabel("Live brush stroke preview")
                slider("Size", $workspace.activeDiameter, range:1...300, unit:"px", step:0.1,
                       curve:curveAction(.size,scroll))
                slider("Opacity", $workspace.activeOpacity, range:0.01...1, curve:curveAction(.opacity,scroll))
                slider("Stabilization", $workspace.activeSmoothing)
                menu("Anti-aliasing", selection:Binding(get:{ workspace.activeBrushProfile.edge ?? .standard },
                                                  set:{ workspace.activeBrushProfile.edge = $0 })) {
                    ForEach(BrushEdge.allCases) { Text($0.rawValue).tag($0) }
                }
                if workspace.tool != .eraser {
                    menu("Engine", selection: Binding(get:{ workspace.activeBrushProfile.engine }, set:{ engine in
                        var design = workspace.activeBrushProfile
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
                        workspace.activeBrushProfile = design
                    })) {
                        ForEach(StrokeEngine.allCases.filter { $0 != .eraser }) { Text($0.rawValue).tag($0) }
                    }
                }
                if workspace.tool != .eraser {
                    menu("Paint Blend", selection:Binding(get:{ workspace.activeBrushProfile.paintBlend ?? .normal },
                                                           set:{ workspace.activeBrushProfile.paintBlend = $0 })) {
                        ForEach(LayerBlend.allCases.filter { $0 != .pass && $0 != .dissolve },id:\.self) { Text($0.rawValue).tag($0) }
                    }
                }
                slider("Flow", profile.flow, curve:curveAction(.flow,scroll))
                slider("Tip Angle", profile.angle, range:-180...180, degree:true, curve:curveAction(.rotation,scroll))
                mediaSection
                Divider()
                DisclosureGroup("Tip and Paint",isExpanded:$tipOpen) {
                    VStack(alignment:.leading,spacing:4) {
                        slider("Hardness", profile.hardness)
                        slider("Roundness", profile.roundness, range:0.08...1,curve:curveAction(.roundness,scroll))
                        slider("Tip Density", Binding(get:{ workspace.activeBrushProfile.dabDensity ?? 1 },
                                                       set:{ workspace.activeBrushProfile.dabDensity = $0 }),
                               curve:curveAction(.dabDensity,scroll))
                        slider("Dab Opacity Cap", profile.dabCap)
                        if workspace.activeBrushProfile.supportsDensityCompensation {
                            Toggle("Density by Spacing",isOn:Binding(get:{ workspace.activeBrushProfile.compensateDabDensity == true },
                                set:{ workspace.activeBrushProfile.compensateDabDensity = $0 })).toggleStyle(.checkbox)
                                .help("Reduce buildup from tightly spaced dabs and balance it at wider spacing")
                        }
                        if workspace.tool != .eraser {
                            slider("Amount of Paint", profile.amount)
                            slider("Paint Density", profile.density)
                            if workspace.activeBrushProfile.engine != .smudge && workspace.activeBrushProfile.engine != .airbrush {
                                Toggle("Build Up Paint", isOn:profile.buildUp).toggleStyle(.checkbox)
                            }
                        }
                    }.padding(.top,4)
                }
                Divider()
                DisclosureGroup("Motion and Stabilization", isExpanded:$motionOpen) {
                    VStack(alignment:.leading,spacing:6) {
                        menu("Position Filter", selection:profile.stabilizer) {
                            ForEach(StabilizerKind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        slider("Pressure Smoothing", profile.pressureSmoothing)
                        slider("Spacing", profile.spacing, range:0...1.5,curve:curveAction(.spacing,scroll))
                            .help("Use 0 for the preset’s spacing. The curve scales spacing from 10% to 200%.")
                        Toggle("Fit Spacing to Tip",isOn:Binding(get:{ workspace.activeBrushProfile.spacingFollowsTip == true },
                            set:{ workspace.activeBrushProfile.spacingFollowsTip = $0 })).toggleStyle(.checkbox)
                            .help("Space angled or narrow tips according to their width along the stroke")
                        Toggle("Continuous Spacing",isOn:Binding(get:{ workspace.activeBrushProfile.fillsStrokeGaps },
                            set:{ workspace.activeBrushProfile.continuousSpacing = $0 })).toggleStyle(.checkbox)
                            .help("Keep dabs close on narrow or lightly pressed strokes")
                        slider("Scatter", profile.scatter)
                        Toggle("Follow Stroke Direction",isOn:Binding(get:{ workspace.activeBrushProfile.scatterFollowsStroke == true },
                            set:{ workspace.activeBrushProfile.scatterFollowsStroke = $0 })).toggleStyle(.checkbox)
                            .help("Use Scatter X along the stroke and Scatter Y across it")
                        slider("Start Taper", Binding(get:{ workspace.activeBrushProfile.startTaper ?? 0 },
                                                      set:{ workspace.activeBrushProfile.startTaper = $0 }))
                        slider("End Taper", Binding(get:{ workspace.activeBrushProfile.endTaper ?? 0 },
                                                    set:{ workspace.activeBrushProfile.endTaper = $0 }))
                    }.padding(.top,6)
                }
                Divider()
                DisclosureGroup("Texture and Dual Tip", isExpanded:$textureOpen) {
                    VStack(alignment:.leading,spacing:6) {
                        menu("Texture", selection:profile.grain) {
                            ForEach(BrushTexture.allCases) { Text($0.rawValue).tag($0) }
                        }
                        if workspace.activeBrushProfile.grain != .none {
                            menu("Grain Blend", selection:Binding(get:{ workspace.activeBrushProfile.grainMode ?? .multiply },
                                                                    set:{ workspace.activeBrushProfile.grainMode = $0 })) {
                                ForEach(AlphaCombine.allCases) { Text($0.rawValue).tag($0) }
                            }
                            slider("Grain Strength", profile.grainStrength)
                            slider("Grain Scale", profile.grainScale, range:0.2...5)
                        }
                        menu("Secondary Tip", selection:profile.dual) {
                            ForEach(DualTip.allCases.filter { $0 != .sampled || workspace.activeBrushProfile.dualBitmap != nil }) { Text($0.rawValue).tag($0) }
                        }
                        if workspace.activeBrushProfile.dual != .none {
                            menu("Combine", selection:profile.dualMode) {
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
            }.padding(9)
        }.font(.system(size:10)).controlSize(.small)
        }
    }

    private var dynamicsControls: some View {
        let control = Binding(get:{ workspace.activeBrushProfile.control(target) }, set:{ workspace.activeBrushProfile.setControl(target,$0) })
        return VStack(alignment:.leading,spacing:6) {
            menu("Parameter", selection:$target) {
                ForEach(DynamicTarget.allCases) { Text($0.rawValue).tag($0) }
            }
            menu("Input", selection:control.input) {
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
        let kind = workspace.activeBrushProfile.engine
        switch kind {
        case .smudge, .watercolor, .impasto, .bristle, .hatching, .spray:
            Divider()
            DisclosureGroup(kind.rawValue,isExpanded:$mediaOpen) {
                VStack(alignment:.leading,spacing:6) {
                    if kind == .smudge {
                        menu("Pickup", selection:profile.smudgeMode) { ForEach(SmudgeMode.allCases) { Text($0.rawValue).tag($0) } }
                        Toggle("Sample Merged Layers", isOn:profile.sampleMerged).toggleStyle(.checkbox)
                        slider("Smudge Length", profile.smudgeLength)
                        slider("Pickup Radius", Binding(get:{ workspace.activeBrushProfile.pickupRadius },
                                                         set:{ workspace.activeBrushProfile.smudgePickupRadius = $0 }),range:0.1...1.5)
                        Toggle("Preserve Layer Alpha",isOn:Binding(get:{ workspace.activeBrushProfile.smudgePreserveAlpha == true },
                            set:{ workspace.activeBrushProfile.smudgePreserveAlpha = $0 })).toggleStyle(.checkbox)
                            .help("Mix colors without extending the existing paint into transparent pixels")
                        slider("Color Rate", profile.colorRate)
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
        Binding(get:{ workspace.activeBrushProfile.waterSettings[keyPath:key] },set:{
            var settings = workspace.activeBrushProfile.waterSettings
            settings[keyPath:key] = $0
            workspace.activeBrushProfile.waterMedia = settings
        })
    }

    private func impasto(_ key: WritableKeyPath<ImpastoMedia,Double>) -> Binding<Double> {
        Binding(get:{ workspace.activeBrushProfile.impastoSettings[keyPath:key] },set:{
            var settings = workspace.activeBrushProfile.impastoSettings
            settings[keyPath:key] = $0
            workspace.activeBrushProfile.impastoMedia = settings
        })
    }

    private func curveAction(_ parameter: DynamicTarget,_ scroll: ScrollViewProxy) -> () -> Void {
        {
            target = parameter
            dynamicsOpen = true
            DispatchQueue.main.async { scroll.scrollTo("brush-curves",anchor:.top) }
        }
    }

    private func menu<Value: Hashable, Options: View>(_ label: String, selection: Binding<Value>,
                                                     @ViewBuilder options: () -> Options) -> some View {
        HStack(spacing:4) {
            settingLabel(label)
            Picker(label,selection:selection,content:options).labelsHidden().frame(maxWidth:.infinity)
        }.frame(minHeight:19)
    }

    private func settingLabel(_ label: String) -> some View {
        Text(label).lineLimit(1).truncationMode(.tail)
            .frame(width:82,alignment:.leading).help(label)
    }

    private func slider(_ label: String, _ binding: Binding<Double>, range: ClosedRange<Double> = 0...1,
                        degree: Bool = false, unit: String? = nil, step: Double? = nil,
                        curve: (() -> Void)? = nil) -> some View {
        let scale: Double = degree || unit != nil ? 1 : 100
        let suffix = unit ?? (degree ? "°" : "%")
        let number = Binding(get:{ binding.wrappedValue*scale },set:{ value in
            if value.isFinite {
                binding.wrappedValue = max(range.lowerBound,min(range.upperBound,value/scale))
            }
        })
        return HStack(spacing:4) {
            settingLabel(label)
            Slider(value:binding,in:range,step:step ?? (degree ? 1 : 0.01)).accessibilityLabel(label)
                .frame(minWidth:20)
            HStack(spacing:2) {
                TextField(label,value:number,format:.number.precision(.fractionLength(0...1)))
                    .labelsHidden().multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
                    .monospacedDigit().frame(width:35).help("\(label) (\(suffix))")
                Text(suffix).foregroundStyle(.secondary).frame(width:11,alignment:.leading).accessibilityHidden(true)
            }
            if let curve {
                Button(action:curve) { Image(systemName:"point.topleft.down.to.point.bottomright.curvepath") }
                    .buttonStyle(.borderless).frame(width:16,height:18)
                    .help("\(label) dynamics").accessibilityLabel("\(label) dynamics")
            } else {
                Color.clear.frame(width:16,height:18).accessibilityHidden(true)
            }
        }.frame(minHeight:20)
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
