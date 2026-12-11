import AppKit

if CommandLine.arguments.contains("--self-test") {
    do {
        try runSelfTest()
        let fixtures = CommandLine.arguments.firstIndex(of: "--fixtures").flatMap { index in
            CommandLine.arguments.indices.contains(index + 1) ? URL(fileURLWithPath: CommandLine.arguments[index + 1]) : nil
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
