#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h}"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$project_dir/Info.plist")"
display_name="$(/usr/libexec/PlistBuddy -c 'Print CFBundleDisplayName' "$project_dir/Info.plist")"
app_bundle="${1:-${project_dir:h}/outputs/${display_name} ${version}.app}"
build_dir="${AANKA_BUILD_DIR:-${project_dir:h}/work/aanka-build}"
mkdir -p "$build_dir" "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
sdk="$(xcrun --show-sdk-path)"
target=arm64-apple-macos13.0
engine_build="$(mktemp -d "$build_dir/engine.XXXXXXXX")"
trap 'rm -rf "$engine_build"' EXIT
objects=()
for source in "$project_dir"/Engine/*.cpp "$project_dir"/Platform/macOS/*.mm; do
    object="$engine_build/${source:t:r}.${source:e}.o"
    xcrun clang++ -std=c++20 -O3 -ffp-contract=off -Wall -Wextra \
        -target "$target" -isysroot "$sdk" -I "$project_dir/Engine/include" -c "$source" -o "$object"
    objects+=("$object")
done
xcrun swiftc -O -j 4 -swift-version 5 -target "$target" -sdk "$sdk" \
    -import-objc-header "$project_dir/Platform/macOS/AankaBridge.h" -lc++ -larchive \
    -module-cache-path "$build_dir/modules" "$project_dir"/Sources/*.swift "${objects[@]}" \
    -o "$app_bundle/Contents/MacOS/Aanka"
cp "$project_dir/Info.plist" "$app_bundle/Contents/Info.plist"
if [[ -f "$project_dir/Resources/Aanka.icns" ]]; then
    cp "$project_dir/Resources/Aanka.icns" "$app_bundle/Contents/Resources/Aanka.icns"
fi
runtime="${AANKA_PSD_RUNTIME:-${project_dir:h}/work/psd-runtime/python}"
if [[ "${AANKA_SKIP_PSD_RUNTIME:-0}" != 1 ]]; then
    if [[ ! -f "${runtime:h}/.ready" ]]; then "$project_dir/prepare-psd-runtime.sh"; fi
    psd_dir="$app_bundle/Contents/Resources/PSD"
    mkdir -p "$psd_dir/Python"
    cp "$project_dir/Codec/psd_bridge.py" "$psd_dir/psd_bridge.py"
    if [[ ! -f "$psd_dir/Python/.aanka-runtime" ]]; then
        /usr/bin/rsync -a --exclude=__pycache__ --exclude=pip --exclude='pip-*' \
            --exclude=include --exclude=share --exclude=config-3.14-darwin \
            --exclude='*.a' --exclude='*.pyc' --exclude=tests --exclude=test \
            "$runtime/" "$psd_dir/Python/"
        for binary in "$psd_dir/Python/bin/python3.14" "$psd_dir"/Python/**/*.(so|dylib)(.N); do
            codesign --force --sign - "$binary" 2>/dev/null
        done
        touch "$psd_dir/Python/.aanka-runtime"
    fi
fi
codesign --force --sign - "$app_bundle"
codesign --verify --strict "$app_bundle"
