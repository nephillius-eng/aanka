#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h}"
scratch="${project_dir:h}/work"
runtime="$scratch/psd-runtime/python"
wheelhouse="$scratch/psd-wheels"
archive="$scratch/aanka-python.tar.gz"
mkdir -p "$scratch" "$wheelhouse"
if [[ ! -f "$archive" ]]; then
    curl --fail --location --silent --show-error \
        'https://github.com/astral-sh/python-build-standalone/releases/download/20261208/cpython-3.14.11%2B20261208-aarch64-apple-darwin-install_only_stripped.tar.gz' \
        --output "$archive"
fi
verify() {
    local digest="$1" checked_file="$2" actual
    actual="$(shasum -a 256 "$checked_file" | cut -d ' ' -f 1)"
    [[ "$actual" == "$digest" ]] || { print -u2 "Checksum mismatch for $checked_file"; return 1; }
}
verify a69f847675d178c7569555ba9d5972eacbc35c537a9dae8cfe659aace7bff657 "$archive"
if [[ ! -x "$runtime/bin/python3.14" ]]; then
    mkdir -p "${runtime:h}"
    tar -xzf "$archive" -C "${runtime:h}"
fi
"$runtime/bin/python3.14" -I -m pip download --disable-pip-version-check --dest "$wheelhouse" \
    --only-binary=:all: photoshopapi==0.9.1 numpy==2.5.5
numpy="$wheelhouse/numpy-2.5.5-cp314-cp314-macosx_14_0_arm64.whl"
psd="$wheelhouse/photoshopapi-0.9.1-cp314-cp314-macosx_15_0_arm64.whl"
verify 229743571f901a082f031f511dc4f926b4b4a714075d98b1ff2af62d836365ac "$numpy"
verify 17649a53d65e6f6d3d0ed805b48a6f8db8b4d89e879f5a38cc27a12ca5908d26 "$psd"
"$runtime/bin/python3.14" -I -m pip install --disable-pip-version-check --no-index --no-deps "$numpy" "$psd"
touch "${runtime:h}/.ready"
