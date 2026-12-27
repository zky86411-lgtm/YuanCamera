#!/usr/bin/env python3
"""Generate 4 color-science 33x33x33 .cube 3D LUTs for YuanCamera (源)."""

import math
from pathlib import Path

SIZE = 33
OUT_DIR = Path(__file__).resolve().parent.parent / "Resources" / "LUTs"


def clamp01(x: float) -> float:
    return 0.0 if x < 0.0 else (1.0 if x > 1.0 else x)


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = clamp01((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def luma(r: float, g: float, b: float) -> float:
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def apply_saturation(r: float, g: float, b: float, sat: float):
    y = luma(r, g, b)
    return (
        y + (r - y) * sat,
        y + (g - y) * sat,
        y + (b - y) * sat,
    )


def filmic_curve(x: float, toe: float, shoulder: float, contrast: float) -> float:
    """Smooth filmic S-curve with gentle shadow toe and creamy highlight shoulder."""
    x = clamp01(x)
    # Pivot contrast slightly below mid-gray for quiet richness
    pivot = 0.44
    if x < pivot:
        y = pivot * math.pow(max(x / pivot, 0.0), 1.0 + contrast)
    else:
        y = 1.0 - (1.0 - pivot) * math.pow(max((1.0 - x) / (1.0 - pivot), 0.0), 1.0 + contrast * 0.92)
    # Soft toe compression / lift
    y = y + toe * (1.0 - smoothstep(0.0, 0.35, x)) * (0.18 - y * 0.5)
    # Soft highlight rolloff shoulder
    sh = smoothstep(0.62, 1.0, x)
    y = y * (1.0 - shoulder * sh * 0.22) + (1.0 - (1.0 - y) * (1.0 - shoulder * 0.05)) * (shoulder * sh * 0.22)
    return clamp01(y)


def hue_weight(r: float, g: float, b: float, target_deg: float, width_deg: float) -> float:
    mx = max(r, g, b)
    mn = min(r, g, b)
    diff = mx - mn
    if diff < 1e-5:
        return 0.0
    if mx == r:
        h = (60.0 * ((g - b) / diff) + 360.0) % 360.0
    elif mx == g:
        h = 60.0 * ((b - r) / diff) + 120.0
    else:
        h = 60.0 * ((r - g) / diff) + 240.0
    dist = abs(h - target_deg)
    dist = min(dist, 360.0 - dist)
    chroma = diff / max(mx, 1e-5)
    return max(0.0, 1.0 - dist / width_deg) * smoothstep(0.04, 0.25, chroma)


def quiet_warm(r: float, g: float, b: float):
    """Ricoh GR quiet warm positive film: calm greens, warm highlights, anchored shadows."""
    # Mild organic contrast with creamy shoulder
    r = filmic_curve(r, toe=-0.04, shoulder=0.38, contrast=0.14)
    g = filmic_curve(g, toe=-0.03, shoulder=0.34, contrast=0.12)
    b = filmic_curve(b, toe=-0.05, shoulder=0.44, contrast=0.16)

    y = luma(r, g, b)
    # Calm foliage greens (avoid digital neon green)
    gw = hue_weight(r, g, b, 118.0, 48.0)
    r += gw * 0.022
    g -= gw * 0.030
    b -= gw * 0.015

    # Warm amber highlights, very gentle cool-neutral deep shadows
    hi = smoothstep(0.45, 0.95, y)
    lo = 1.0 - smoothstep(0.0, 0.35, y)
    r += hi * 0.028 - lo * 0.004
    g += hi * 0.010 + lo * 0.002
    b -= hi * 0.030 - lo * 0.008

    # Restrain global saturation slightly for quiet realism
    r, g, b = apply_saturation(r, g, b, 0.90)

    # Gentle shadow fade to keep blacks velvety instead of harsh
    r = 0.010 + r * 0.982
    g = 0.010 + g * 0.980
    b = 0.012 + b * 0.972
    return (clamp01(r), clamp01(g), clamp01(b))


def real_neg(r: float, g: float, b: float):
    """Ricoh GR restrained negative film: softer contrast, subtle cyan-green shadow mood."""
    r = filmic_curve(r, toe=0.06, shoulder=0.50, contrast=0.04)
    g = filmic_curve(g, toe=0.07, shoulder=0.46, contrast=0.03)
    b = filmic_curve(b, toe=0.09, shoulder=0.44, contrast=0.02)

    y = luma(r, g, b)
    lo = 1.0 - smoothstep(0.0, 0.45, y)
    hi = smoothstep(0.50, 0.98, y)

    # Quiet cyan-green shadow undertone + soft cream highlights
    r -= lo * 0.018 - hi * 0.016
    g += lo * 0.008 + hi * 0.006
    b += lo * 0.016 - hi * 0.018

    # Tame harsh reds and blues on street signs
    bw = hue_weight(r, g, b, 215.0, 50.0)
    r -= bw * 0.008
    g += bw * 0.012
    b -= bw * 0.018

    r, g, b = apply_saturation(r, g, b, 0.80)

    # Lifted analog matte black floor
    r = 0.024 + r * 0.956
    g = 0.028 + g * 0.952
    b = 0.030 + b * 0.946
    return (clamp01(r), clamp01(g), clamp01(b))


def warm_portrait(r: float, g: float, b: float):
    """Atmospheric warm portrait: luminous protected skin tones, soft creamy highlights."""
    r = filmic_curve(r, toe=0.05, shoulder=0.56, contrast=0.06)
    g = filmic_curve(g, toe=0.04, shoulder=0.52, contrast=0.05)
    b = filmic_curve(b, toe=0.03, shoulder=0.58, contrast=0.07)

    y = luma(r, g, b)
    # Protect Asian skin tones (around 22-38 deg hue): keep luminous, rosy-neutral, not muddy yellow
    skin = hue_weight(r, g, b, 28.0, 26.0)
    r += skin * 0.026
    g += skin * 0.008
    b -= skin * 0.008

    # Cozy golden mid-high ambience
    mid = math.sin(clamp01(y) * math.pi)
    hi = smoothstep(0.55, 1.0, y)
    r += mid * 0.018 + hi * 0.020
    g += mid * 0.008 + hi * 0.008
    b -= mid * 0.018 + hi * 0.022

    # Gentle desaturation outside skin
    sat = 0.86 + skin * 0.08
    r, g, b = apply_saturation(r, g, b, sat)

    r = 0.018 + r * 0.968
    g = 0.015 + g * 0.966
    b = 0.014 + b * 0.958
    return (clamp01(r), clamp01(g), clamp01(b))


def quiet_mono(r: float, g: float, b: float):
    """Quiet silver-print B&W with classic orange-filter luminance weighting."""
    lum = clamp01(0.42 * r + 0.46 * g + 0.12 * b)
    # Rich silver-gelatin tonal curve
    lum = filmic_curve(lum, toe=-0.06, shoulder=0.32, contrast=0.34)
    # Tiny warm silver paper tint
    rr = 0.012 + lum * 0.980
    gg = 0.011 + lum * 0.976
    bb = 0.010 + lum * 0.962
    return (clamp01(rr), clamp01(gg), clamp01(bb))


def write_cube(filename: str, title: str, transform):
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUT_DIR / filename
    lines = [
        f'TITLE "{title}"',
        f"LUT_3D_SIZE {SIZE}",
        "DOMAIN_MIN 0.0 0.0 0.0",
        "DOMAIN_MAX 1.0 1.0 1.0",
        "",
    ]
    denom = float(SIZE - 1)
    # Standard Adobe .cube ordering: R varies fastest, G middle, B slowest.
    for bi in range(SIZE):
        b = bi / denom
        for gi in range(SIZE):
            g = gi / denom
            for ri in range(SIZE):
                r = ri / denom
                or_, og, ob = transform(r, g, b)
                lines.append(f"{or_:.6f} {og:.6f} {ob:.6f}")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"Wrote {path} ({SIZE**3} entries, {path.stat().st_size:,} bytes)")


def main():
    write_cube("QuietWarm.cube", "Quiet Warm", quiet_warm)
    write_cube("RealNeg.cube", "Real Neg", real_neg)
    write_cube("WarmPortrait.cube", "Warm Portrait", warm_portrait)
    write_cube("QuietMono.cube", "Quiet Mono", quiet_mono)


if __name__ == "__main__":
    main()
