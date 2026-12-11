# Aanka C++ engine migration

The macOS preview uses a C++20 engine with a C interface. The installed Aanka 0.7.0 release remains a separate app. The preview opens existing drawings and books and stores adjustments as editable native layers. Documents with adjustment layers require the preview or a later build that understands those layers.

## Source map

| Area | Implementation |
| --- | --- |
| Premultiplied 8/16-bit tile output, blend math, masked and clipped layers, pass-through groups | `Engine/Compositor.cpp` |
| Position and pressure filtering, sample timing, pen-lift response | `Engine/Stabilizer.cpp` |
| Four-connected color flood and disconnected Color Range | `Engine/Selection.cpp` |
| Linear/radial gradients and alpha-locked pixel painting | `Engine/RasterPaint.cpp` |
| Projective and mesh transform geometry | `Engine/Transform.cpp` |
| Brightness/Contrast, Levels, Hue/Saturation, Grayscale, Invert, Curves | `Engine/Adjustments.cpp` |
| AppKit and Core Graphics boundary for path mask rasterization | `Platform/macOS/AankaBridge.mm` |
| Layer tree, editing, undo, native file I/O and existing tools | Swift host in `Sources` |

The portable engine takes premultiplied color and explicit coverage buffers. It has no AppKit or Swift dependency. The Swift host owns the editable document and resolves layer order, masks, and undo before passing tile data to C++. For color selection the host supplies source tiles as requested. The C++ engine keeps tile match states, so it can select a region without copying a full 16-bit document into a second image.

## Build and verify

From the Aanka repository directory:

```sh
cmake -S Engine -B ../work/aanka-engine-cmake -DCMAKE_BUILD_TYPE=Release
cmake --build ../work/aanka-engine-cmake
ctest --test-dir ../work/aanka-engine-cmake --output-on-failure
./build.sh "$(pwd)/../outputs/Aanka C++ Engine Preview.app"
"../outputs/Aanka C++ Engine Preview.app/Contents/MacOS/Aanka" --self-test
```

The macOS build compiles the C++ and Objective-C++ sources with Xcode’s Clang and links the objects into the app. The app self-test exercises the same engine through layers, masks, brush input, drawing tools, and native-file handling. Pass `--fixtures` for ABR and PSD checks and `--sut-fixtures` for the three known local Clip Studio Paint presets.

## Use and exchange adjustments

Choose **Layer → Add Adjustment** or the half-filled circle in the Layers dock. Edit the adjustment from the layer’s controls. Opacity and raster or vector masks control where the correction applies. Undo, reopen, and duplicate preserve editable correction settings in Aanka projects. PNG uses the rendered result. A PSD export containing adjustments offers a flattened copy to retain the rendered appearance. SVG path export reports omitted color adjustments.

## Remaining ports

The brush engines still place dabs through the Swift stroke pipeline. The viewport, document graph, transform editor, text and vector editing, brush import, native persistence, and PSD bridge remain in the existing host. The next ports should move dab evaluation and transform resampling into the tested boundary, then move the rest of transform resampling and separate the document model from the UI. Animation, comic production, 3D paint, and extended interchange each require their own data models and verification. Java would be part of an Android platform build.
