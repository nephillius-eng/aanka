import Foundation

enum StudioPresets {
    static let brushes: [ImportedBrush] = [
        make(1,"Needle Pen",.pixel,5) { p in
            p.startTaper = 0.15; p.endTaper = 0.23; p.pressureSmoothing = 0.16
            p.setControl(.size,DynamicControl(input:.pressure,minimum:0.12,curve:CurvePreset.firm.curve))
        },
        make(2,"Flexible Nib",.pixel,19) { p in
            p.pressureSmoothing = 0.27; p.postCorrection = 0.34; p.preserveCorners = true; p.catchUpOnRelease = false
            p.setControl(.size,DynamicControl(input:.pressure,minimum:0.09,curve:CurvePreset.smooth.curve))
        },
        make(3,"Chisel Nib",.pixel,22) { p in
            p.angle = -40; p.roundness = 0.24; p.spacingFollowsTip = true
            p.setControl(.size,DynamicControl(input:.pressure,minimum:0.53))
        },
        make(4,"Carbon Sketch",.pixel,17) { p in
            p.grain = .paper; p.grainStrength = 0.85; p.grainScale = 0.88
            p.hardness = 0.56; p.flow = 0.56; p.roundness = 0.64
            p.setControl(.opacity,DynamicControl(input:.pressure,minimum:0.15,curve:CurvePreset.firm.curve))
        },
        make(5,"Wax Pencil",.pixel,25) { p in
            p.grain = .paper; p.grainStrength = 0.92; p.grainScale = 1.69
            p.hardness = 0.7; p.dabDensity = 0.62; p.roundness = 0.74
            p.setControl(.roundness,DynamicControl(input:.tilt,minimum:0.56,curve:CurvePreset.inverse.curve))
        },
        make(6,"Canvas Rake",.bristle,41) { p in
            p.grain = .canvas; p.grainStrength = 0.53; p.mediaDensity = 0.24
            p.roundness = 0.44; p.spacingFollowsTip = true
        },
        make(7,"Opaque Flat",.bristle,31) { p in
            p.hardness = 0.95; p.roundness = 0.32; p.mediaDensity = 0.8
            p.spacing = 0.075; p.stabilizer = .exponential
        },
        make(8,"Granulating Wash",.watercolor,68) { p in
            p.grain = .paper; p.grainScale = 1.82; p.grainStrength = 0.46
            p.waterMedia = WaterMedia(water:0.64,pigment:0.34,granulation:0.96,edgeDarkening:0.31)
        },
        make(9,"Wet Edge",.watercolor,46) { p in
            p.grain = .paper; p.grainScale = 1.15
            p.waterMedia = WaterMedia(water:0.82,pigment:0.4,granulation:0.31,edgeDarkening:0.88)
        },
        make(10,"Loaded Filbert",.impasto,42) { p in
            p.grain = .canvas; p.grainStrength = 0.26; p.roundness = 0.66
            p.impastoMedia = ImpastoMedia(thickness:0.86,pickup:0.1,ridges:0.8,lightAngle:-40)
        },
        make(11,"Soft Mixer",.smudge,52) { p in
            p.smudgeMode = .dull; p.smudgePickupRadius = 0.82; p.smudgePreserveAlpha = true; p.flow = 0.66
        },
        make(12,"Edge Pull",.smudge,24) { p in
            p.smudgeMode = .smear; p.smudgePickupRadius = 0.23; p.smudgeLength = 0.84
        },
        make(13,"Fine Stipple",.spray,38) { p in
            p.sprayRate = 0.81; p.flow = 0.58; p.grain = .stipple; p.grainStrength = 0.62
        },
        make(14,"Dust Spray",.spray,83) { p in
            p.flow = 0.39; p.sprayRate = 0.31; p.scatterFollowsStroke = true
            p.setControl(.scatterY,DynamicControl(input:.pressure,minimum:0.34,maximum:0.72))
        }
    ]

    private static func make(_ index: Int,_ name: String,_ engine: StrokeEngine,_ size: Double,
                             configure: (inout BrushProfile) -> Void) -> ImportedBrush {
        var profile = BrushProfile.standard(engine)
        profile.quickSettings = BrushQuickSettings(diameter:size,opacity:1,smoothing:0.24)
        configure(&profile)
        let suffix = String(format:"%012d",index)
        let id = UUID(uuidString:"75B965A8-8636-4EB8-9DB4-"+suffix)!
        return ImportedBrush(id:id,name:name,pack:"Aanka Studio",diameter:size,spacing:0.16,angle:0,
            design:profile,usesProceduralTip:true,width:1,height:1,samples:[UInt16.max])
    }
}
