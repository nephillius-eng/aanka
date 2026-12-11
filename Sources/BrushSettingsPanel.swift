import SwiftUI
import UniformTypeIdentifiers

struct BrushSettingsPanel: View {
    @ObservedObject var workspace: Workspace
    @State private var target = DynamicTarget.size
    @State private var tipOpen = false
    @State private var motionOpen = false
    @State private var textureOpen = false
    @State private var dynamicsOpen = false
    @State private var mediaOpen = true
    @State private var textureError = false

    private var profile: Binding<BrushProfile> { $workspace.activeBrushProfile }

    var body: some View {
        ScrollViewReader { scroll in
        VStack(spacing:0) {
            HStack(spacing:0) {
                navButton("Tip","paintbrush.pointed",anchor:"brush-tip",scroll:scroll) { tipOpen = true }
                navButton("Motion","waveform.path",anchor:"brush-motion",scroll:scroll) { motionOpen = true }
                navButton("Grain","square.grid.3x3",anchor:"brush-grain",scroll:scroll) { textureOpen = true }
                navButton("Curves","point.topleft.down.to.point.bottomright.curvepath",anchor:"brush-curves",scroll:scroll) { dynamicsOpen = true }
            }.padding(.horizontal,4).padding(.vertical,3)
              .background(Color.white.opacity(0.055))
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(workspace.brushTitle).font(.system(size:11,weight:.semibold)).lineLimit(1)
                    Spacer()
                    Button("Reset") { workspace.resetBrushProfile() }.buttonStyle(.borderless)
                }
                BrushSampleView(sample:workspace.liveBrushSample)
                    .frame(maxWidth:.infinity).frame(height:34)
                    .background(previewPaper)
                    .overlay(Rectangle().strokeBorder(.white.opacity(0.12)))
                    .accessibilityLabel("Live brush stroke preview")
            }.padding(.horizontal,9).padding(.vertical,5)
            Rectangle().fill(.white.opacity(0.10)).frame(height:1)
            ScrollView {
                VStack(alignment:.leading,spacing:4) {
                    slider("Size", $workspace.activeDiameter, range:1...300, unit:"px", step:0.1,
                           curve:curveAction(.size,scroll))
                    slider("Opacity", $workspace.activeOpacity, range:0.01...1, curve:curveAction(.opacity,scroll))
                    slider("Stabilization", $workspace.activeSmoothing,unit:"", percentScale:true)
                        .disabled(workspace.activeBrushProfile.stabilizer == .none)
                        .help("Higher values smooth the position more and add more lag")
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
                    }.id("brush-tip")
                    Divider()
                    DisclosureGroup("Motion and Stabilization", isExpanded:$motionOpen) {
                        VStack(alignment:.leading,spacing:6) {
                            menu("Position Filter", selection:profile.stabilizer) {
                                ForEach(StabilizerKind.allCases) { Text($0.rawValue).tag($0) }
                            }
                            menu("Speed Response",selection:Binding(get:{ workspace.activeBrushProfile.stabilizerSpeed ?? .fixed },
                                set:{ workspace.activeBrushProfile.stabilizerSpeed = $0 })) {
                                ForEach(StabilizerSpeed.allCases) { Text($0.rawValue).tag($0) }
                            }.disabled(workspace.activeBrushProfile.stabilizer == .none)
                            Toggle("Catch Up on Pen Lift",isOn:Binding(get:{ workspace.activeBrushProfile.catchUpOnRelease != false },
                                set:{ workspace.activeBrushProfile.catchUpOnRelease = $0 })).toggleStyle(.checkbox)
                                .help("Finish at the pen position. Turn off to finish at the stabilized position.")
                            Toggle("Preserve Sharp Corners",isOn:Binding(get:{ workspace.activeBrushProfile.preserveCorners == true },
                                set:{ workspace.activeBrushProfile.preserveCorners = $0 })).toggleStyle(.checkbox)
                            if ![StrokeEngine.airbrush,.watercolor].contains(workspace.activeBrushProfile.engine) {
                                slider("Post Correction", Binding(get:{ workspace.activeBrushProfile.postCorrection ?? 0 },
                                    set:{ workspace.activeBrushProfile.postCorrection = $0 }))
                                    .help("Smooth the finished stroke when the pen is lifted")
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
                    }.id("brush-motion")
                    Divider()
                    DisclosureGroup("Texture and Dual Tip", isExpanded:$textureOpen) {
                        VStack(alignment:.leading,spacing:6) {
                            if workspace.activeBrushProfile.grainImage == nil {
                                menu("Texture", selection:profile.grain) {
                                    ForEach(BrushTexture.allCases) { Text($0.rawValue).tag($0) }
                                }
                            } else {
                                Label("Image Grain",systemImage:"photo").font(.system(size:10,weight:.semibold))
                            }
                            HStack {
                                Button(workspace.activeBrushProfile.grainImage == nil ? "Load Grain…" : "Replace Grain…") { loadGrain() }
                                if workspace.activeBrushProfile.grainImage != nil {
                                    Button("Clear Image") { workspace.activeBrushProfile.grainImage = nil }
                                }
                            }
                            if workspace.activeBrushProfile.hasGrain {
                                Toggle("Invert Grain",isOn:Binding(get:{ workspace.activeBrushProfile.grainInverted == true },
                                    set:{ workspace.activeBrushProfile.grainInverted = $0 })).toggleStyle(.checkbox)
                                menu("Grain Blend", selection:Binding(get:{ workspace.activeBrushProfile.grainMode ?? .multiply },
                                                                        set:{ workspace.activeBrushProfile.grainMode = $0 })) {
                                    ForEach(AlphaCombine.allCases) { Text($0.rawValue).tag($0) }
                                }
                                slider("Grain Strength", profile.grainStrength,curve:curveAction(.texture,scroll))
                                slider("Grain Scale", profile.grainScale, range:0.2...5)
                                slider("Grain Angle",Binding(get:{ workspace.activeBrushProfile.grainAngle ?? 0 },
                                    set:{ workspace.activeBrushProfile.grainAngle = $0 }),range:-180...180,degree:true)
                                slider("Brightness",Binding(get:{ workspace.activeBrushProfile.grainBrightness ?? 0 },
                                    set:{ workspace.activeBrushProfile.grainBrightness = $0 }),range:-1...1)
                                slider("Contrast",Binding(get:{ workspace.activeBrushProfile.grainContrast ?? 0 },
                                    set:{ workspace.activeBrushProfile.grainContrast = $0 }),range:-1...1)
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
                    }.id("brush-grain")
                    Divider()
                    DisclosureGroup("Dynamics Curves", isExpanded:$dynamicsOpen) {
                        dynamicsControls
                    }.id("brush-curves")
                }.padding(9)
            }
        }.font(.system(size:10)).controlSize(.small)
        }.alert("Couldn’t load grain image",isPresented:$textureError) { Button("OK",role:.cancel) {} }
    }

    private var previewPaper: Color {
        let color = workspace.pigment
        let brightness = 0.2126*Double(color.red)+0.7152*Double(color.green)+0.0722*Double(color.blue)
        return brightness < 139 ? Color(red:0.83,green:0.81,blue:0.77) : Color(red:0.18,green:0.18,blue:0.20)
    }

    private func navButton(_ title: String,_ image: String,anchor: String,scroll: ScrollViewProxy,
                           reveal: @escaping () -> Void) -> some View {
        Button {
            reveal()
            DispatchQueue.main.async { scroll.scrollTo(anchor,anchor:.top) }
        } label: {
            Label(title,systemImage:image).labelStyle(.titleOnly)
                .font(.system(size:10,weight:.medium)).frame(maxWidth:.infinity,minHeight:19)
        }.buttonStyle(.borderless).help(title + " controls")
    }

    private func loadGrain() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png,.jpeg,.tiff,UTType(filenameExtension:"layer",conformingTo:.data) ?? .data]
        panel.directoryURL = InstalledClipStudio.local?.catalog
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let image = try url.pathExtension.lowercased() == "layer" ?
                CSPMaterial.decode(Data(contentsOf:url,options:.mappedIfSafe),asGrain:true) : GrainImage.load(url)
            workspace.activeBrushProfile.grainImage = image
            if workspace.activeBrushProfile.grainStrength == 0 { workspace.activeBrushProfile.grainStrength = 0.5 }
        }
        catch { textureError = true }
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
            let active = control.wrappedValue.input != .off
            HStack(spacing:5) {
                Text("Output").foregroundStyle(.secondary)
                Spacer()
                Menu("Curve Presets") {
                    ForEach(CurvePreset.allCases) { preset in
                        Button(preset.rawValue) {
                            if !active { control.wrappedValue.input = .pressure }
                            control.wrappedValue.curve = preset.curve
                        }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            CurveTrack(curve:control.curve).id(target).disabled(!active).opacity(active ? 1 : 0.55)
            Text(active ? control.wrappedValue.input.rawValue : "Select an input or curve preset")
                .font(.system(size:9)).foregroundStyle(.secondary).frame(maxWidth:.infinity)
            slider("Minimum", control.minimum).disabled(!active)
            slider("Maximum", control.maximum).disabled(!active)
            slider("Jitter", control.jitter).disabled(!active)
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
            Picker(label,selection:selection,content:options).labelsHidden().frame(maxWidth:.infinity,alignment:.leading)
        }.frame(minHeight:19)
    }

    private func settingLabel(_ label: String) -> some View {
        Text(label).lineLimit(1).truncationMode(.tail)
            .frame(width:82,alignment:.leading).help(label)
    }

    private func slider(_ label: String, _ binding: Binding<Double>, range: ClosedRange<Double> = 0...1,
                        degree: Bool = false, unit: String? = nil, percentScale: Bool = false, step: Double? = nil,
                        curve: (() -> Void)? = nil) -> some View {
        let scale: Double = percentScale || (!degree && unit == nil) ? 100 : 1
        let suffix = unit ?? (degree ? "°" : "%")
        let number = Binding(get:{ binding.wrappedValue*scale },set:{ value in
            if value.isFinite {
                binding.wrappedValue = max(range.lowerBound,min(range.upperBound,value/scale))
            }
        })
        return HStack(spacing:4) {
            settingLabel(label)
            StudioValueTrack(label:label,value:binding,range:range,step:step ?? (degree ? 1 : 0.01))
            HStack(spacing:2) {
                StudioNumberField(label:label,value:number).help(suffix.isEmpty ? label : "\(label) (\(suffix))")
                Text(suffix).lineLimit(1).fixedSize().foregroundStyle(.secondary)
                    .frame(width:15,alignment:.leading).accessibilityHidden(true)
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
    @State private var selected = 0

    var body: some View {
        VStack(spacing:4) {
            GeometryReader { geometry in
                let width = max(1,geometry.size.width-14), height = max(1,geometry.size.height-14)
                let points = curve.points
                ZStack(alignment:.topLeading) {
                    Rectangle().fill(.black.opacity(0.28)).overlay(Rectangle().strokeBorder(.white.opacity(0.18)))
                    Path { path in
                        for i in 0...4 {
                            let x = 7+width*CGFloat(i)/4
                            let y = 7+height*CGFloat(i)/4
                            path.move(to:CGPoint(x:x,y:7)); path.addLine(to:CGPoint(x:x,y:height+7))
                            path.move(to:CGPoint(x:7,y:y)); path.addLine(to:CGPoint(x:width+7,y:y))
                        }
                    }.stroke(.white.opacity(0.17),lineWidth:0.5)
                    Path { path in
                        for i in 0...64 {
                            let x = Double(i)/64
                            let point = CGPoint(x:7+width*x,y:7+height*(1-curve.value(x)))
                            if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
                        }
                    }.stroke(.orange,lineWidth:1.5)
                    ForEach(points.indices,id:\.self) { i in
                        Circle().fill(selected == i ? .white : .orange).frame(width:7,height:7)
                            .position(x:7+width*points[i].x,y:7+height*(1-points[i].y))
                            .accessibilityLabel("Curve point \(i+1)")
                            .accessibilityValue("\(Int(points[i].y*100)) percent output")
                            .accessibilityAdjustableAction { direction in
                                selected = i
                                let delta = direction == .increment ? 0.05 : -0.05
                                update(i,x:points[i].x,y:points[i].y+delta)
                            }
                    }
                }.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { gesture in
                        let x = brushUnit((gesture.location.x-7)/width)
                        let y = brushUnit(1-(gesture.location.y-7)/height)
                        if let dragged { update(dragged,x:x,y:y); return }
                        let nearest = points.indices.min {
                            distance(to:points[$0],from:gesture.startLocation,width:width,height:height) <
                            distance(to:points[$1],from:gesture.startLocation,width:width,height:height)
                        } ?? 0
                        if distance(to:points[nearest],from:gesture.startLocation,width:width,height:height) < 11 {
                            selected = nearest
                            dragged = nearest
                        } else if points.count < 16, let next = points.firstIndex(where:{ $0.x > x }),
                                  next > 0, x-points[next-1].x>0.009, points[next].x-x>0.009 {
                            var edited = points
                            edited.insert(CurvePoint(x:x,y:y),at:next)
                            curve.customPoints = edited
                            selected = next
                            dragged = next
                        }
                    }.onEnded { _ in dragged = nil })
            }.frame(height:104)
            HStack(spacing:4) {
                pointField("In",keyPath:\.x)
                pointField("Out",keyPath:\.y)
                Spacer(minLength:0)
                Button { removePoint() } label: { Image(systemName:"minus.circle") }
                    .buttonStyle(.borderless).help("Remove selected point")
                    .disabled(selected == 0 || selected >= curve.points.count-1)
            }
        }.onChange(of:curve) { _ in selected = min(selected,curve.points.count-1) }
    }

    private func pointField(_ label: String,keyPath: KeyPath<CurvePoint,Double>) -> some View {
        let i = min(selected,curve.points.count-1)
        let input = keyPath == \CurvePoint.x
        let value = Binding(get:{ curve.points[i][keyPath:keyPath]*100 },set:{ number in
            guard number.isFinite else { return }
            let point = curve.points[i]
            update(i,x:input ? number/100 : point.x,y:input ? point.y : number/100)
        })
        return HStack(spacing:2) {
            Text(label).foregroundStyle(.secondary)
            StudioNumberField(label:label,value:value)
                .disabled(input && (i == 0 || i == curve.points.count-1))
        }
    }

    private func distance(to point: CurvePoint,from location: CGPoint,width: Double,height: Double) -> Double {
        hypot(7+width*point.x-location.x,7+height*(1-point.y)-location.y)
    }

    private func update(_ index: Int,x: Double,y: Double) {
        var points = curve.points
        guard points.indices.contains(index) else { return }
        if index > 0 && index < points.count-1 {
            points[index].x = max(points[index-1].x+0.008,min(points[index+1].x-0.008,x))
        }
        points[index].y = brushUnit(y)
        curve.customPoints = points
    }

    private func removePoint() {
        var points = curve.points
        guard selected > 0,selected < points.count-1 else { return }
        points.remove(at:selected)
        curve.customPoints = points
        selected -= 1
    }
}
