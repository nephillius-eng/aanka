"""Bridge between Aanka's bounded tile store and the bundled PhotoshopAPI codec."""

import json
import sys
from pathlib import Path

import numpy as np
import photoshopapi as psd

BLENDS = dict(zip(
    ("pass", "norm", "diss", "dark", "mul ", "idiv", "lbrn", "dkCl",
     "lite", "scrn", "div ", "lddg", "lgCl", "over", "sLit", "hLit",
     "vLit", "lLit", "pLit", "hMix", "diff", "smud", "fsub", "fdiv",
     "hue ", "sat ", "colr", "lum "),
    ("passthrough", "normal", "dissolve", "darken", "multiply", "colorburn",
     "linearburn", "darkercolor", "lighten", "screen", "colordodge",
     "lineardodge", "lightercolor", "overlay", "softlight", "hardlight",
     "vividlight", "linearlight", "pinlight", "hardmix", "difference",
     "exclusion", "subtract", "divide", "hue", "saturation", "color", "luminosity"),
))
BLEND_KEYS = {name: key for key, name in BLENDS.items()}
MAX_PIXELS = 128 * 1024 * 1024


def checked_shape(width, height):
    if not 0 <= width <= 8192 or not 0 <= height <= 8192:
        raise ValueError("A PSD layer exceeds Aanka's supported dimensions.")
    return height, width


def read_document(source, scratch):
    document = psd.LayeredFile.read(source)
    depth = int(type(document).__name__.split("_")[1].replace("bit", ""))
    if depth not in (8, 16):
        raise ValueError("Aanka supports 8-bit and 16-bit RGB Photoshop drawings.")
    dtype = np.dtype("u1" if depth == 8 else "<u2")
    image_class = getattr(psd, f"ImageLayer_{depth}bit")
    group_class = getattr(psd, f"GroupLayer_{depth}bit")
    warnings = set()
    layers = []
    visited = 0
    pixels = 0

    def scan(items, parent=-1, level=0):
        nonlocal visited, pixels
        if level > 30:
            raise ValueError("The PSD contains too many nested groups.")
        for layer in reversed(items):
            visited += 1
            if visited > 512:
                raise ValueError("The PSD exceeds Aanka's layer limit.")
            kind = "group" if isinstance(layer, group_class) else "raster"
            if type(layer) not in (image_class, group_class):
                warnings.add(f"{layer.name}: {type(layer).__name__.split('_')[0]} requires conversion.")
                continue
            index = len(layers)
            height, width = checked_shape(layer.width, layer.height)
            if kind == "group":
                width = height = 0
            x = round(layer.center_x - width / 2) if kind == "raster" else 0
            y = round(layer.center_y - height / 2) if kind == "raster" else 0
            blend = BLEND_KEYS.get(layer.blend_mode.name)
            if blend is None:
                warnings.add(f"{layer.name}: unsupported blend mode {layer.blend_mode.name}.")
            row = {"name": layer.name, "kind": kind, "parent": parent,
                   "x": x, "y": y, "width": width, "height": height,
                   "visible": bool(layer.is_visible), "locked": bool(layer.is_locked),
                   "clipped": bool(layer.clipping_mask), "opacity": float(layer.opacity),
                   "blend": blend or "norm", "label": layer.display_color.name}
            layers.append(row)
            if width > 0 and height > 0:
                pixels += width * height
                if pixels > MAX_PIXELS:
                    raise ValueError("The PSD exceeds Aanka's decoded pixel limit.")
                values = np.empty((height, width, 4), dtype=dtype)
                for channel, key in enumerate((0, 1, 2, -1)):
                    try:
                        if key == -1 and key not in layer.channel_indices():
                            values[:, :, channel] = np.iinfo(dtype).max
                        else:
                            values[:, :, channel] = np.asarray(layer.get_channel_by_index(key)).reshape(height, width)
                    except (IndexError, KeyError, RuntimeError, ValueError):
                        if key != -1:
                            raise
                        values[:, :, channel] = np.iinfo(dtype).max
                values.tofile(scratch / f"{index}.rgba")
            if layer.has_mask():
                mask_h, mask_w = checked_shape(layer.mask_width(), layer.mask_height())
                position = layer.mask_position
                relative = bool(layer.mask_relative_to_layer)
                if layer.mask_density not in (None, 255) or layer.mask_feather not in (None, 0.0):
                    warnings.add(f"{layer.name}: Photoshop mask density or feather requires conversion.")
                row["mask"] = {"x": round(position.x - mask_w / 2) - x,
                               "y": round(position.y - mask_h / 2) - y,
                               "width": mask_w, "height": mask_h,
                               "enabled": not layer.mask_disabled,
                               "relative": relative, "default": int(layer.mask_default_color)}
                if mask_w and mask_h:
                    pixels += mask_w * mask_h
                    if pixels > MAX_PIXELS:
                        raise ValueError("The PSD exceeds Aanka's decoded pixel limit.")
                    np.asarray(layer.mask, dtype=dtype).tofile(scratch / f"{index}.mask")
            if kind == "group":
                scan(layer.layers, index, level + 1)

    scan(document.layers)
    if len(document.icc):
        np.asarray(document.icc, dtype=np.uint8).tofile(scratch / "profile.icc")
    manifest = {"width": document.width, "height": document.height, "depth": depth,
                "layers": layers, "warnings": sorted(warnings)}
    (scratch / "layers.json").write_text(json.dumps(manifest), encoding="utf-8")


def geometry_point(x, y):
    return psd.geometry.Point2D(float(x), float(y))


def write_document(target, scratch):
    payload = json.loads((scratch / "layers.json").read_text(encoding="utf-8"))
    width, height, depth = (payload[key] for key in ("width", "height", "depth"))
    dtype = np.dtype("u1" if depth == 8 else "<u2")
    layer_file = getattr(psd, f"LayeredFile_{depth}bit")
    image_class = getattr(psd, f"ImageLayer_{depth}bit")
    group_class = getattr(psd, f"GroupLayer_{depth}bit")
    document = layer_file(psd.enum.ColorMode.rgb, width, height)
    profile = scratch / "profile.icc"
    if profile.exists():
        document.icc = np.fromfile(profile, dtype=np.uint8)
    rows = payload["layers"]
    children = {}
    for index, row in enumerate(rows):
        children.setdefault(row["parent"], []).append(index)

    def attach(parent, parent_layer):
        for index in reversed(children.get(parent, [])):
            row = rows[index]
            x, y, w, h = (row[key] for key in ("x", "y", "width", "height"))
            blend = getattr(psd.enum.BlendMode, BLENDS[row["blend"]])
            if row["kind"] == "group":
                layer = group_class(row["name"], blend_mode=blend)
            else:
                if not w or not h:
                    values = np.zeros((h, w, 4), dtype=dtype)
                else:
                    values = np.fromfile(scratch / f"{index}.rgba", dtype=dtype).reshape(h, w, 4)
                channels = {key: np.ascontiguousarray(values[:, :, channel]) for channel, key in enumerate((0, 1, 2, -1))}
                layer = image_class(channels, row["name"], width=w, height=h, blend_mode=blend,
                                    compression=psd.enum.Compression.zipprediction)
            if parent_layer is not None:
                parent_layer.add_layer(document, layer)
            else:
                document.add_layer(layer)
            if row["kind"] != "group":
                layer.center_x = x + w / 2
                layer.center_y = y + h / 2
            layer.opacity = row["opacity"]
            layer.fill = 1.0
            layer.is_visible = row["visible"]
            layer.is_locked = row["locked"]
            layer.clipping_mask = row["clipped"]
            layer.display_color = getattr(psd.enum.LayerColor, row["label"], psd.enum.LayerColor.none)
            if mask := row.get("mask"):
                mw, mh = mask["width"], mask["height"]
                if mw and mh:
                    values = np.fromfile(scratch / f"{index}.mask", dtype=dtype).reshape(mh, mw)
                else:
                    values = np.empty((mh, mw), dtype=dtype)
                layer.mask = values
                layer.mask_position = geometry_point(x + mask["x"] + mw / 2, y + mask["y"] + mh / 2)
                layer.mask_default_color = mask["default"]
                layer.mask_disabled = not mask["enabled"]
                layer.mask_relative_to_layer = mask["relative"]
            if row["kind"] == "group":
                attach(index, layer)

    attach(-1, None)
    document.write(target)


def main():
    operation, path, scratch = sys.argv[1:]
    if operation == "read":
        read_document(Path(path), Path(scratch))
    elif operation == "write":
        write_document(Path(path), Path(scratch))
    else:
        raise ValueError("Unknown PSD operation.")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
