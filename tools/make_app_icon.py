#!/usr/bin/env python3
"""Generate the iOS app icon from the source artwork.

Source: docs/assets/app-icon-source.jpeg (2048x2048, artwork drawn as a
rounded rect on a white canvas).

iOS app icons must be fully opaque squares: the system applies its own corner
mask, and transparent corners would render as black. So instead of punching
transparency into the white corners, the four corners are replaced by a smooth
continuation of the surrounding background gradient (fit per corner), giving a
full-bleed 1024x1024 opaque PNG.

Usage: python3 tools/make_app_icon.py
"""

from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "docs/assets/app-icon-source.jpeg"
OUT_DIR = ROOT / "AppleHealthToNotion/Resources/Assets.xcassets/AppIcon.appiconset"
OUT_NAME = "AppIcon-1024.png"
ICON_SIZE = 1024
WHITE_THRESHOLD = 235  # min channel value for a pixel to count as white
DILATE_PX = 4  # swallow the antialiased white -> background edge
HALO_DELTA = 6.0  # gray levels away from the fitted background treated as JPEG halo
FEATHER_PX = 28.0  # width of the blend from the replaced region into real pixels


def white_corner_mask(rgb: np.ndarray) -> np.ndarray:
    """Mask of near-white pixels connected to the image corners."""
    near_white = np.all(rgb >= WHITE_THRESHOLD, axis=2)

    seed = np.zeros_like(near_white)
    edge = 8
    seed[:edge, :edge] = True
    seed[:edge, -edge:] = True
    seed[-edge:, :edge] = True
    seed[-edge:, -edge:] = True

    labels, _ = ndimage.label(near_white)
    keep = np.unique(labels[seed & near_white])
    mask = np.isin(labels, keep[keep > 0])

    # Grow the mask so the antialiased rim is replaced too.
    return ndimage.binary_dilation(mask, ndimage.generate_binary_structure(2, 2), DILATE_PX)


def quadratic_design(xs: np.ndarray, ys: np.ndarray) -> np.ndarray:
    return np.stack(
        [np.ones_like(xs), xs, ys, xs * xs, xs * ys, ys * ys],
        axis=-1,
    )


def fit_corner(
    rgb: np.ndarray, corner_mask: np.ndarray, radius: int = 40
) -> tuple[np.ndarray, tuple[int, int, int, int], np.ndarray, np.ndarray]:
    """Fit a quadratic to the background around one corner.

    Returns (coefficients, window, design(y, x), local mask).
    """
    ys, xs = np.nonzero(corner_mask)
    y0, y1 = ys.min(), ys.max()
    x0, x1 = xs.min(), xs.max()

    # Sample window: the masked corner plus a band of real background around it.
    sy0, sy1 = max(0, y0 - radius), min(rgb.shape[0], y1 + radius)
    sx0, sx1 = max(0, x0 - radius), min(rgb.shape[1], x1 + radius)

    local = corner_mask[sy0:sy1, sx0:sx1]
    yy, xx = np.mgrid[sy0:sy1, sx0:sx1]
    scale = float(radius)
    cy, cx = (sy0 + sy1) / 2.0, (sx0 + sx1) / 2.0

    def design(y: np.ndarray, x: np.ndarray) -> np.ndarray:
        return quadratic_design((x - cx) / scale, (y - cy) / scale)

    known = ~local
    a_known = design(yy[known], xx[known])
    targets = rgb[sy0:sy1, sx0:sx1][known]
    coef, *_ = np.linalg.lstsq(a_known, targets.astype(np.float32), rcond=None)
    return coef, (sy0, sy1, sx0, sx1), design, local


def replace_corner(cleaned: np.ndarray, mask: np.ndarray) -> np.ndarray:
    """Replace one corner region, including the JPEG ringing halo around the arc."""
    out = cleaned.copy()
    coef, (sy0, sy1, sx0, sx1), design, local = fit_corner(cleaned, mask)
    yy, xx = np.mgrid[sy0:sy1, sx0:sx1]

    fitted = design(yy, xx) @ coef
    residual = cleaned[sy0:sy1, sx0:sx1].astype(np.float32) - fitted

    # Only ringing next to the removed white area belongs to the background;
    # anything further inside the artwork is left alone.
    near_mask = ndimage.binary_dilation(local, iterations=12)
    halo = near_mask & ~local & (np.abs(residual).max(axis=2) > HALO_DELTA)
    target = local | halo

    if halo.any():
        known = ~target
        coef, *_ = np.linalg.lstsq(
            design(yy[known], xx[known]),
            cleaned[sy0:sy1, sx0:sx1][known].astype(np.float32),
            rcond=None,
        )
        fitted = design(yy, xx) @ coef

    patch = out[sy0:sy1, sx0:sx1]

    # Feather the fill into the untouched background so no seam is visible at
    # the boundary of the replaced region.
    dist = ndimage.distance_transform_edt(~target)
    alpha = np.clip(1.0 - dist / FEATHER_PX, 0.0, 1.0)[..., None]
    alpha = alpha * alpha * (3.0 - 2.0 * alpha)  # smoothstep
    blended = alpha * fitted + (1.0 - alpha) * patch.astype(np.float32)

    out[sy0:sy1, sx0:sx1] = np.clip(blended, 0, 255).astype(np.uint8)
    return out


def main() -> None:
    src = Image.open(SOURCE).convert("RGB")
    rgb = np.asarray(src)

    mask = white_corner_mask(rgb)
    print(f"corner pixels replaced: {mask.sum()} ({mask.mean() * 100:.2f}%)")

    cleaned = rgb
    labels, count = ndimage.label(mask)
    for label in range(1, count + 1):
        cleaned = replace_corner(cleaned, labels == label)

    cleaned = np.clip(cleaned, 0, 255).astype(np.uint8)

    icon = Image.fromarray(cleaned, mode="RGB").resize(
        (ICON_SIZE, ICON_SIZE), Image.LANCZOS
    )

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out_path = OUT_DIR / OUT_NAME
    icon.save(out_path, format="PNG", optimize=True)
    print(f"wrote {out_path.relative_to(ROOT)} ({icon.size[0]}x{icon.size[1]}, RGB)")


if __name__ == "__main__":
    main()
