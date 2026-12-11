import AppKit

if CommandLine.arguments.contains("--check-installed-clip-studio") || CommandLine.arguments.contains("--import-installed-clip-studio") {
    do {
        guard let installation = InstalledClipStudio.local else { throw BinaryError.unsupported("No installed brush library") }
        let result = try installation.readBrushes()
        let save = CommandLine.arguments.contains("--import-installed-clip-studio")
        let existing = save ? BrushLibrary.load() : []
        let incoming = BrushLibrary.newInstalledBrushes(result.brushes,existing:existing)
        if save && !incoming.isEmpty { try BrushLibrary.save(existing + incoming) }
        print("Readable: \(result.brushes.count). With sampled tips: \(result.brushes.filter { $0.usesProceduralTip != true }.count). With grain: \(result.brushes.filter { $0.design?.grainImage != nil }.count). Added: \(save ? incoming.count : 0).")
        for warning in result.warnings { print(warning) }
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
} else if CommandLine.arguments.contains("--self-test") {
    do {
        try runSelfTest()
        let fixtures = CommandLine.arguments.firstIndex(of: "--fixtures").flatMap { index in
            CommandLine.arguments.indices.contains(index + 1) ? URL(fileURLWithPath: CommandLine.arguments[index + 1]) : nil
        }
        if let fixtures {
            try runLegacyNativeArchiveCheck(fixtures:fixtures)
        }
        try runStudioChecks(fixtures: fixtures)
        try runSelectionAndTransformChecks()
        try runBrushEngineChecks()
        try runTabletInputChecks()
        try runPerspectiveChecks()
        try runFisheyeChecks()
        try runGeometricRulerChecks()
        try runLetteringChecks()
        try runColorToolChecks()
        try runDesktopWorkflowChecks()
        try runLiveMediaChecks()
        try runCompactToolChecks()
        try runBrushSpacingAndDensityChecks()
        try runStudioCorrectionChecks()
        try runNativeEngineIntegrationChecks()
        try runFillAndRecoveryChecks()
        try runPigmentAndOpacityChecks()
        if let index = CommandLine.arguments.firstIndex(of:"--sut-fixtures"),
           CommandLine.arguments.indices.contains(index+1) {
            try runSUTChecks(fixtures:URL(fileURLWithPath:CommandLine.arguments[index+1]))
        }
        try runSymmetryChecks()
        print("Aanka self-test passed")
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
} else {
    let app = NSApplication.shared
    let delegate = AankaDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
