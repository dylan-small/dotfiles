#!/usr/bin/env python3
"""Derive a full desktop palette from a few seed colors (themes/themes.toml).

Color math is done in OKLCH (perceptually uniform: equal steps in L look
equally different, and hue/chroma can be changed without shifting perceived
lightness). Every text/foreground color is checked against the surface it is
drawn on using WCAG 2 contrast ratios and nudged in lightness until it passes.

Usage:
  palette.py --list                 list theme names
  palette.py THEME                  print `key = value` lines (for load_theme.sh)
  palette.py THEME --format gtk     print GTK @define-color lines (waybar/wofi)
  palette.py --preview [THEME...]   show swatches in a truecolor terminal
"""

import math
import sys
import tomllib
from pathlib import Path

THEMES_FILE = Path(__file__).resolve().parent.parent / "themes" / "themes.toml"

# ─────────────────────────────── color spaces ───────────────────────────────

def hex_to_rgb(s):
    s = s.strip().lstrip("#")
    if s.startswith("rgba("):
        s = s[5:-1]
    return tuple(int(s[i:i + 2], 16) / 255 for i in (0, 2, 4))


def _lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _delin(c):
    return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def rgb_to_oklch(rgb):
    r, g, b = (_lin(c) for c in rgb)
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l, m, s = (math.copysign(abs(x) ** (1 / 3), x) for x in (l, m, s))
    L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return (L, math.hypot(a, bb), math.degrees(math.atan2(bb, a)) % 360)


def _oklch_to_linear(L, C, H):
    a, b = C * math.cos(math.radians(H)), C * math.sin(math.radians(H))
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)


def oklch_to_rgb(L, C, H):
    """OKLCH -> sRGB, gamut-mapped by reducing chroma (keeps L and H)."""
    L = min(max(L, 0.0), 1.0)
    lo, hi = 0.0, C
    rgb = _oklch_to_linear(L, C, H)
    if any(c < -1e-4 or c > 1 + 1e-4 for c in rgb):
        for _ in range(24):                       # binary search max chroma
            mid = (lo + hi) / 2
            if any(c < -1e-4 or c > 1 + 1e-4 for c in _oklch_to_linear(L, mid, H)):
                hi = mid
            else:
                lo = mid
        rgb = _oklch_to_linear(L, lo, H)
    return tuple(min(max(_delin(min(max(c, 0), 1)), 0), 1) for c in rgb)


class Color:
    def __init__(self, L, C, H):
        self.L, self.C, self.H = L, C, H % 360

    @classmethod
    def parse(cls, s):
        return cls(*rgb_to_oklch(hex_to_rgb(s)))

    @property
    def rgb(self):
        return oklch_to_rgb(self.L, self.C, self.H)

    def with_(self, L=None, C=None, H=None):
        return Color(self.L if L is None else L, self.C if C is None else C,
                     self.H if H is None else H)

    def hex(self):
        return "#" + "".join(f"{round(c * 255):02x}" for c in self.rgb)

    def rgba(self, alpha=1.0):
        return f"rgba({self.hex()[1:]}{round(alpha * 255):02x})"

    def luminance(self):
        r, g, b = (_lin(c) for c in self.rgb)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((a.luminance(), b.luminance()), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def ensure_contrast(fg, bg, ratio):
    """Raise (on dark bg) or lower fg's OKLCH lightness until contrast >= ratio."""
    step = 0.005 if bg.L < 0.5 else -0.005
    c = fg
    while contrast(c, bg) < ratio and 0.0 < c.L < 1.0:
        c = c.with_(L=c.L + step)
    return c


def mix(a, b, t):
    """Interpolate in OKLab (t=0 -> a, t=1 -> b)."""
    def lab(c):
        return c.L, c.C * math.cos(math.radians(c.H)), c.C * math.sin(math.radians(c.H))
    (l1, a1, b1), (l2, a2, b2) = lab(a), lab(b)
    L, A, B = l1 + (l2 - l1) * t, a1 + (a2 - a1) * t, b1 + (b2 - b1) * t
    return Color(L, math.hypot(A, B), math.degrees(math.atan2(B, A)))


def hue_toward(h, target, amount):
    """Rotate hue h toward target by `amount` of the shortest arc, capped at
    100*amount degrees (15 deg at the default 0.15) so e.g. red never turns pink."""
    d = ((target - h + 180) % 360) - 180          # shortest arc
    return (h + math.copysign(min(abs(d) * amount, 100 * amount), d)) % 360


def best_on(bg, *candidates):
    return max(candidates, key=lambda c: contrast(c, bg))

# ──────────────────────────────── derivation ────────────────────────────────

# Canonical hues (OKLCH) for semantic + ANSI colors before harmonizing
HUES = {"red": 25, "yellow": 75, "green": 145, "cyan": 200, "blue": 255, "magenta": 330}


def derive(seed):
    harmony = float(seed.get("harmony", 0.15))
    bg = Color.parse(seed["bg"])
    pri = Color.parse(seed["primary"])
    sec = Color.parse(seed["secondary"])
    acc = Color.parse(seed["accent"])
    txt = Color.parse(seed["text"])

    # Light themes step *darker* for raised surfaces and use dark text;
    # everything else below is written in terms of this direction.
    light = bg.L > 0.5
    up = -1 if light else 1

    # Neutral ramp: same hue as bg. Gray seeds stay truly gray (no tint).
    tint_c = 0.0 if bg.C < 0.006 else min(max(bg.C, 0.012), 0.05)
    surface = bg.with_(L=bg.L + up * 0.035, C=tint_c)
    surface_bright = bg.with_(L=bg.L + up * 0.08, C=tint_c * 1.1)

    # Text ramp, contrast measured against the surface it sits on
    text = ensure_contrast(txt, surface, 7.0)                     # AAA body
    tb_L = min(text.L - 0.08, 0.15) if light else max(text.L + 0.08, 0.92)
    text_bright = ensure_contrast(text.with_(L=tb_L, C=text.C * 0.6), surface, 12)
    text_alt = ensure_contrast(mix(text, surface, 0.30), surface, 4.5)   # AA secondary
    text_muted = ensure_contrast(mix(text, surface, 0.55), surface, 3.0)  # hints/disabled

    # Accents must read as UI elements/icons on the bar & surfaces (>= 4.5:1)
    primary = ensure_contrast(pri, surface, 4.5)
    secondary = ensure_contrast(sec, surface, 3.0)
    accent = ensure_contrast(acc, surface, 3.0)

    # Semantic colors: canonical hue nudged toward primary, lightness and
    # chroma matched to the theme so they look like they belong to it.
    sem_L = min(max(primary.L, 0.40), 0.52) if light else min(max(primary.L, 0.68), 0.80)
    sem_C = min(max(primary.C, 0.09), 0.17)

    def semantic(hue_name, L, C, min_sep=30):
        # error must always read as "red": barely harmonize it
        amt = min(harmony, 0.08) if hue_name == "red" else harmony
        h = hue_toward(HUES[hue_name], pri.H, amt)
        if pri.C > 0.08:
            # if the theme's primary is already this hue (green theme + success,
            # pink theme + error), rotate away so status colors never read as
            # "just another accent"
            d = ((h - pri.H + 180) % 360) - 180
            if abs(d) < min_sep:
                # red themes: error always moves toward orange, never toward pink
                sign = 1 if hue_name == "red" else math.copysign(1, d or 1)
                h = (pri.H + sign * min_sep) % 360
                C = min(C + 0.03, 0.2)
        return ensure_contrast(Color(L, C, h), surface, 4.5)

    # error: always a strong, saturated red (pastel reds don't read as alarming)
    # (min_sep 18: in red themes error becomes red-orange, still clear of amber warning)
    error = semantic("red", L=0.52 if light else 0.70, C=0.19, min_sep=18)
    # yellows go muddy when dark; on light themes they must go dark to be readable
    warning = semantic("yellow", L=0.58 if light else max(sem_L, 0.80), C=sem_C)
    success = semantic("green", L=sem_L, C=sem_C)

    out = {
        "background": bg.rgba(0.50),
        "background_alt": bg.rgba(),
        "surface": surface.rgba(),
        "surface_bright": surface_bright.rgba(),
        "foreground": text.rgba(),
        "text": text.rgba(),
        "text_alt": text_alt.rgba(),
        "text_muted": text_muted.rgba(),
        "text_bright": text_bright.rgba(),
        "primary": primary.rgba(),
        "secondary": secondary.rgba(),
        "accent": accent.rgba(),
        "gradient_end": secondary.rgba(),
        "error": error.rgba(),
        "warning": warning.rgba(),
        "success": success.rgba(),
        "info": primary.rgba(),
        "border_active": primary.rgba(),
        "border_inactive": surface_bright.rgba(),
        # Optional placement slots. They default to the usual colors; a theme can
        # override them in [name.override] to drop accents into specific spots.
        "border_start": primary.rgba(),        # focused window border gradient
        "border_end": secondary.rgba(),
        "ws_indicator": primary.rgba(),        # underline on workspaces with windows
        "ws_active_start": primary.rgba(),     # active workspace pill gradient
        "ws_active_end": secondary.rgba(),
        "power": primary.rgba(),               # power button icon
        "hover": primary.rgba(),               # hover tint (bar, workspaces, dock, menus)
        "ws_glow": primary.rgba(),             # glow around the active workspace pill
        "highlight": primary.rgba(),           # tooltip/menu borders, dock focus line, terminal cursor
        "shadow": "rgba(00000040)" if light else "rgba(000000cc)",
        "waybar_bg": bg.rgba(0.80),
        "waybar_border": mix(surface_bright, primary, 0.35).rgba(),
        "waybar_text": text.rgba(),
        # text on top of the primary->secondary active-workspace gradient
        "ws_active_text": best_on(mix(primary, secondary, 0.5), text_bright, bg).rgba(),
        "on_primary": best_on(primary, text_bright, bg).rgba(),
        "opacity_active": str(seed.get("opacity_active", "1.0")),
        "opacity_inactive": str(seed.get("opacity_inactive", "0.95")),
    }

    # Terminal: harmonized ANSI colors, all readable (>= 4.5:1) on the bg
    kbg = bg
    out.update({
        "kitty_bg": kbg.hex(),
        "kitty_fg": text.hex(),
        "kitty_sel_bg": primary.hex(),
        "kitty_sel_fg": best_on(primary, text_bright, bg).hex(),
        # ANSI "black"/"white" keep their meaning in every theme: TUIs (btop,
        # nmtui, ...) draw panels in color0 and bright text in color15, so
        # light themes need a *dark* color0 and a *light* color15 too.
        "kitty_color0": (text_bright if light else surface_bright).hex(),
        "kitty_color8": ensure_contrast(text_muted, kbg, 3.0).hex(),
        "kitty_color7": (surface_bright if light else text_alt).hex(),
        "kitty_color15": (bg.with_(L=min(bg.L + 0.02, 1.0)) if light else text_bright).hex(),
    })
    ansi_C = min(max(primary.C, 0.10), 0.15)
    for n, name in ((1, "red"), (2, "green"), (3, "yellow"), (4, "blue"), (5, "magenta"), (6, "cyan")):
        h = hue_toward(HUES[name], pri.H, harmony)
        base_L = (0.55 if name == "yellow" else 0.48) if light else (0.78 if name == "yellow" else 0.70)
        normal = ensure_contrast(Color(base_L, ansi_C, h), kbg, 4.5)
        bright = ensure_contrast(Color(normal.L + up * 0.08, ansi_C * 0.85, h), kbg, 6.0)
        out[f"kitty_color{n}"] = normal.hex()
        out[f"kitty_color{n + 8}"] = bright.hex()

    for k, v in seed.get("override", {}).items():
        out[k] = Color.parse(v).rgba() if not k.startswith("kitty_") else Color.parse(v).hex()
    return out

# ──────────────────────────────────── cli ───────────────────────────────────

def load():
    with open(THEMES_FILE, "rb") as f:
        return tomllib.load(f)


def gtk(pal):
    lines = ["/* Auto-generated by hypr/scripts/palette.py - DO NOT EDIT */"]
    for k, v in pal.items():
        if v.startswith("rgba("):
            h = v[5:-1]
            r, g, b, a = (int(h[i:i + 2], 16) for i in (0, 2, 4, 6))
            col = f"#{h[:6]}" if a == 255 else f"rgba({r}, {g}, {b}, {a / 255:.2f})"
            lines.append(f"@define-color {k} {col};")
        elif v.startswith("#"):
            lines.append(f"@define-color {k} {v};")
    return "\n".join(lines)


def preview(name, pal):
    def sw(v, label=""):
        r, g, b = (round(c * 255) for c in hex_to_rgb(v[5:-1] if v.startswith("rgba(") else v))
        return f"\x1b[48;2;{r};{g};{b}m  {label:<2}\x1b[0m"
    bgc = Color.parse(pal["surface"])
    keys = ["background_alt", "surface", "surface_bright", "text_muted", "text_alt", "text",
            "text_bright", "primary", "secondary", "accent", "error", "warning", "success"]
    print(f"{name:<11}", "".join(sw(pal[k]) for k in keys), "  ",
          "".join(sw(pal[f"kitty_color{i}"]) for i in range(16)))
    worst = min(contrast(Color.parse(pal[k]), bgc) for k in ("text", "primary", "error", "warning", "success"))
    print(f"{'':11} min contrast vs surface: {worst:.1f}:1")


def main(argv):
    themes = load()
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    if argv[0] == "--list":
        print("\n".join(themes))
        return 0
    if argv[0] == "--preview":
        for name in argv[1:] or themes:
            preview(name, derive(themes[name]))
        return 0
    name = argv[0]
    if name not in themes:
        print(f"Unknown theme '{name}'. Available: {' '.join(themes)}", file=sys.stderr)
        return 1
    pal = derive(themes[name])
    if "--format" in argv and argv[argv.index("--format") + 1] == "gtk":
        print(gtk(pal))
    else:
        print("\n".join(f"{k} = {v}" for k, v in pal.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
