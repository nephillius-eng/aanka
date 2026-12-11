# Aanka Development and Release Guide

## Project map

| Responsibility | Source |
| --- | --- |
| App lifecycle, file menus, import and export | `Sources/App.swift`, `Sources/main.swift` |
| Workspace, docks, and controls | `Sources/Studio.swift`, `Sources/Docking.swift`, `Sources/StudioValueTrack.swift` |
| Pen input and stroke lifecycle | `Sources/Canvas.swift`, `Sources/TabletInput.swift`, `Sources/Paint.swift` |
| Brush engines, textures, settings, and preview | `Sources/BrushEngine.swift`, `Sources/BrushGrain.swift`, `Sources/BrushSettingsPanel.swift`, `Sources/BrushPreview.swift`, `Sources/StudioPresets.swift`, `Sources/LiveMedia.swift` |
| ABR and SUT import | `Sources/BrushLibrary.swift`, `Sources/SUTBrush.swift`, `Sources/CSPMaterial.swift` |
| Layers, clipping, masks, and drawing tools | `Sources/Layers.swift`, `Sources/LayerOptions.swift`, `Sources/Compositor.swift`, `Sources/CanvasPaintTool.swift`, `Sources/Selection.swift` |
| Save, layered exchange, and multi-page books | `Sources/Files.swift`, `Sources/PSD.swift`, `Sources/SVG.swift`, `Sources/PageBook.swift`, `Codec/psd_bridge.py` |
| Automated checks | `Sources/SelfTest.swift` |

## Development workflow

1. Reproduce the issue against the current release or a known Git commit. Record the document, layer or brush type, macOS version, device, and steps that affect the result.
2. Follow the normal entry point from the menu, canvas gesture, or file picker into the engine. Preserve behavior for existing documents and presets. Route editable properties through the existing native save and undo paths.
3. Build an isolated preview by passing an absolute app path to `build.sh`. Preview builds may use a separate bundle identifier so they can coexist with the installed release.
4. Run the applicable automated checks and try the actual user workflow. Use a copy of a drawing when testing a change that touches saved art. Check the panel at the narrow dock width when changing controls.
5. Record behavioral changes, remaining limits, actual fixture results, and hardware checks in the version’s release notes. Commit the source and notes together.

## Build on the Mac

Install the Xcode command-line tools and use an Apple Silicon Mac. The Swift sources are compiled directly with `xcrun swiftc`. The app targets macOS 13. The full build’s PSD helper uses the bundled Apple Silicon Python runtime on macOS 15 or later. `prepare-psd-runtime.sh` downloads and verifies pinned dependencies when no prepared runtime exists. Build caches and the unpacked runtime live under the adjacent `work` directory.

From the repository root, run:

```sh
./build.sh
../outputs/"Aanka 0.8.0.app"/Contents/MacOS/Aanka --self-test
```

The default output name follows `CFBundleShortVersionString` in `Info.plist`. An absolute output path is accepted as the first argument. Set `AANKA_SKIP_PSD_RUNTIME=1` for a Swift-only diagnostic build without the layered PSD runtime.

## Verify a candidate

```sh
app="../outputs/Aanka 0.8.0.app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/Aanka" --self-test
"$app/Contents/MacOS/Aanka" --self-test --fixtures /absolute/path/to/fixtures
```

The fixture directory may contain PSD and ABR files and the existing Aanka/SVG fixtures. `--sut-fixtures /absolute/path/to/directory` additionally checks the known local `details.sut`, `lineart.sut`, and `sketches.sut` regression files if the operator has access. Keep private drawings, user-exported brush packs, and device input logs outside version control and published assets.

Launch the signed app. Check the brush preview, curve editing, transparency and clipping, save/reopen, and undo in representative drawings. For tablet changes, draw a slow and fast stroke with pressure and tilt on a physical tablet, then check eraser-tip switching and pen lift. Record any check that remains pending.

## Publish and archive

1. Set the marketing version and increment the build number in `Info.plist`. Update the README version and release notes. Build and test a fresh app bundle.
2. Package the app with `ditto -c -k --sequesterRsrc --keepParent`. Run `unzip -tq`, then extract into a temporary directory and verify the extracted app signature. Produce a SHA-256 checksum for the ZIP.
3. Commit the release metadata, then create a version tag and publish the ZIP and checksum on the private GitHub release. Verify the release attachment digest and link.
4. Place the current ZIP, checksum, and source snapshot in Drive’s **Current Release** folder. Place past releases and previews in **Previous Builds** and development notes in **Documentation**.
5. Before removing a local historical copy, compare its archive size and SHA-256 with Drive metadata. Keep a manifest mapping original names to Drive files. Retain the current app, source checkout, build tools, fixtures and active working documents on the build Mac.

The Drive archive is a restorable copy of build artifacts. Git remains the source of truth for code and technical documentation.

## Build history

| Version | Work |
| --- | --- |
| 0.1–0.3 | Native drawing foundation, desktop docks, layers and file exchange, then expanded layer tools and palette work. See the archived compatibility and release notes for details. |
| 0.4–0.4.1 | Brush previews, brush settings, and tablet checks. Perspective, symmetry, fisheye, geometric ruler, and lettering work followed as previews. |
| 0.5–0.6 | Color workflow, precise scaling, multi-page books, and live watercolor and impasto. |
| 0.7.0 | Consolidates the tool workspace, brush-engine, and Studio previews into a stable-numbered release. Adds native SUT import, a rebuilt brush editor, stronger stabilization, grain and curve controls, and layer roles and masks. |
| 0.8.0 | Ships the C++ raster backend, batched brush dabs, six adjustment types, generated fill layers, and crash recovery for drawings and books. |
