# Aanka Builders

Builders is a private macOS build on the `builders` branch. It uses a separate bundle identifier, preferences domain, and Application Support directory. Its document extensions match the stable app, and the stable app retains priority for opening those documents.

## C++ engine

- Tablet contact normalization, duplicate rejection, pressure and tilt readings, and contact timing
- Stroke resampling, pressure curves, input mapping, and dynamics response
- Brush shape coverage, grain, secondary tips, stroke opacity, and pixel blending
- Native drawing and book ZIP packaging, member size checks, and packed row decompression

The macOS host still owns the workspace, document objects, undo command integration, and JSON model encoding. The platform image and vector services and the layered exchange adapter still participate in file handling. File formats and saved settings retain their existing compatibility paths.

## Verification

The native tests passed in release and with address and undefined-behavior sanitizers. The macOS regression suite passed with real fixture files, including a legacy native drawing opened, saved, and reopened with identical layer IDs and pixel data. The suite also exercises book recovery, embedded profiles, transparent PNG, layered exchange, pressure and tilt sequences, brush previews, and the media engines. Physical tablet feel requires a hands-on check.
