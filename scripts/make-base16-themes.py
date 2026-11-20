#!/usr/bin/env python3
"""Generate utheme's Base16 / Base24 themes from tinted-theming/schemes.

    scripts/make-base16-themes.py [path/to/schemes-checkout]

Without a path it downloads the pinned commit below. It rewrites every theme folder in
Sources/UThemeKit/Resources/themes whose utheme.toml says `collection = "Base16"` or
`collection = "Base24"` (and no other folder), plus the generated part of CREDITS.md.
Running it twice gives the same bytes.

Upstream: https://github.com/tinted-theming/schemes (MIT, Copyright (c) 2022 Tinted
Theming). Each scheme credits its own author, copied into the theme's utheme.toml.

Mapping (Base16 styling guide, https://github.com/tinted-theming/home/blob/main/styling.md;
Base24 adds base10-17, https://github.com/tinted-theming/base24/blob/main/styling.md), to
Omarchy's colors.toml keys:

    mode               variant ("dark" / "light")
    accent             base0D  (blue: what Base16 uses for functions / UI accents)
    selection          base02  (selection background)
    muted              base03  (comments, bright black)
    background         base00
    lighter_background base01  (status bars, line highlight)
    dark_background    base10  (Base24); Base16 light: base01; Base16 dark: Omarchy
                       derives it (25% black). Omarchy's darkening suits a dark
                       background but turns a light one muddy grey, so light schemes
                       take the scheme's own next tone.
    darker_background  base11  (Base24); Base16 light: base02; Base16 dark: derived
    foreground         base05
    dark_foreground    base04  (muted text: status bars)
    bright_foreground  base07, only when it reads at least as well as base05 against
                       base00 (some light schemes leave base07 as a near-background
                       tone, which would hide the cursor); otherwise Omarchy derives it
                       from the foreground
    red      base08    yellow base0A    orange base09    green  base0B
    cyan     base0C    blue   base0D    magenta base0E   brown  base0F
    bright_red base12  bright_yellow base13  bright_green base14
    bright_cyan base15 bright_blue base16    bright_magenta base17   (Base24 only;
                       for Base16 Omarchy derives brights, mixing 20% white)

light_foreground is left to Omarchy (it falls back to the foreground). The ANSI colours
then follow Omarchy's rules (color0 = background, color8 = muted, color15 =
bright_foreground, ...), exactly as for any Omarchy theme.

Which schemes are generated:
  * every Base16 and Base24 scheme, except
  * schemes that duplicate a hand-made (curated) or Omarchy theme bundled with utheme
    (DUPLICATES below, plus any slug that is already a non-generated theme folder),
  * Base24 schemes by FredHappyface: automated ports of iTerm2-Color-Schemes whose
    individual origins (and licences) vary; we only take schemes whose provenance is
    the scheme's own author;
  * schemes that are hard to read: foreground on background under 4.5:1, or under
    4.0:1 on the dark_background panel (utheme's own ThemeCheck / ScenePalette limits);
  * when a slug exists as both Base16 and Base24, the Base24 one (it has real bright
    colours).
Light/dark schemes that differ only by a -light/-dark/-day/-night suffix share a
`family`, so Auto mode can pair them.
"""

import io
import os
import re
import sys
import tarfile
import tempfile
import urllib.request

UPSTREAM = "https://github.com/tinted-theming/schemes"
COMMIT = "1bd5ad4c2c554c9c8e288b56deab2364ac8dada0"  # 2026-11-16
LICENSE_LINE = "MIT (tinted-theming/schemes, Copyright (c) 2022 Tinted Theming)"

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
THEMES = os.path.join(ROOT, "Sources", "UThemeKit", "Resources", "themes")
CREDITS = os.path.join(ROOT, "CREDITS.md")
GENERATED = ("Base16", "Base24")

# Base16/Base24 slugs that are the same theme as a bundled curated or Omarchy one.
DUPLICATES = {
    # Catppuccin (catppuccin, catppuccin-latte, catppuccin-frappe, catppuccin-macchiato)
    "catppuccin-mocha", "catppuccin-latte", "catppuccin-frappe", "catppuccin-macchiato",
    # Rosé Pine (rose-pine = Dawn, rose-pine-main, rose-pine-moon)
    "rose-pine", "rose-pine-dawn", "rose-pine-moon",
    # Tokyo Night (tokyo-night, -storm, -moon, -day); the "terminal" schemes are the same palettes
    "tokyo-night-dark", "tokyo-night-light", "tokyo-night-moon", "tokyo-night-storm",
    "tokyo-night-terminal-dark", "tokyo-night-terminal-light", "tokyo-night-terminal-storm",
    # Kanagawa (kanagawa, kanagawa-dragon, kanagawa-lotus)
    "kanagawa", "kanagawa-dragon",
    # Everforest medium (everforest, everforest-light)
    "everforest", "everforest-dark-medium", "everforest-light-medium",
    # Gruvbox Material medium (gruvbox, gruvbox-material-light)
    "gruvbox-material-dark-medium", "gruvbox-material-light-medium",
    # Nord, Flexoki
    "nord", "flexoki-dark", "flexoki-light",
    # Nightfox family
    "nightfox", "dayfox", "dawnfox", "duskfox", "nordfox", "terafox", "carbonfox",
    # Solarized, Dracula / Alucard, One, GitHub (Primer), Ayu
    "solarized-dark", "solarized-light", "dracula", "alucard",
    "onedark", "one-dark", "one-light",
    "github", "github-dark", "github-dark-dimmed", "primer-dark", "primer-dark-dimmed", "primer-light",
    "ayu-dark", "ayu-light", "ayu-mirage",
    # Others with a curated version
    "vesper", "oxocarbon-dark", "zenbones", "spaceduck",
}
SKIP_AUTHORS = ("FredHappyface",)

ORDER = [
    ["mode"],
    ["accent", "selection", "muted"],
    ["background", "dark_background", "darker_background", "lighter_background"],
    ["foreground", "dark_foreground", "light_foreground", "bright_foreground"],
    ["red", "yellow", "orange", "green", "cyan", "blue", "magenta", "brown"],
    ["bright_red", "bright_yellow", "bright_green", "bright_cyan", "bright_blue", "bright_magenta"],
]
BASE16_MAP = {
    "accent": "base0D", "selection": "base02", "muted": "base03",
    "background": "base00", "lighter_background": "base01",
    "foreground": "base05", "dark_foreground": "base04",
    "red": "base08", "orange": "base09", "yellow": "base0A", "green": "base0B",
    "cyan": "base0C", "blue": "base0D", "magenta": "base0E", "brown": "base0F",
}
BASE24_MAP = {
    "dark_background": "base10", "darker_background": "base11",
    "bright_red": "base12", "bright_yellow": "base13", "bright_green": "base14",
    "bright_cyan": "base15", "bright_blue": "base16", "bright_magenta": "base17",
}
# Characters a theme name may use (utheme's ShareCode.isSafeName): letters, digits,
# spaces and -_.,&+!?()'#
NAME_PUNCT = set(" -_.,&+!?()'#")


def fetch(dest):
    url = f"{UPSTREAM}/archive/{COMMIT}.tar.gz"
    print(f"downloading {url}", file=sys.stderr)
    data = urllib.request.urlopen(url).read()
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(dest, filter="data")
    return os.path.join(dest, f"schemes-{COMMIT}")


def unquote(v):
    v = v.strip()
    if v[:1] in "\"'":
        q = v[0]
        end = v.find(q, 1)
        return v[1:end] if end > 0 else v[1:]
    return v.split(" #")[0].strip()


def parse_scheme(text):
    """The schemes are flat YAML: top-level `key: value` plus a `palette:` map."""
    out, palette, in_palette = {}, {}, False
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        m = re.match(r"^(\s*)([A-Za-z0-9_]+):\s*(.*)$", line)
        if not m:
            continue
        indent, key, value = m.groups()
        if not indent:
            in_palette = key == "palette"
            if not in_palette:
                out[key] = unquote(value)
        elif in_palette:
            palette[key] = unquote(value)
    out["palette"] = palette
    return out


def hexcolor(v):
    v = v.strip().lower()
    if not v.startswith("#"):
        v = "#" + v
    if not re.fullmatch(r"#[0-9a-f]{6}", v):
        raise ValueError(f"bad colour {v!r}")
    return v


def luminance(h):
    def ch(c):
        c = c / 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (int(h[i:i + 2], 16) for i in (1, 3, 5))
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)


def contrast(a, b):
    la, lb = luminance(a), luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def safe_name(name):
    name = "".join(c if (c.isalnum() or c in NAME_PUNCT) else " " for c in name)
    name = " ".join(name.split())
    while len(name.encode()) > 64:
        name = name[:-1].rstrip()
    return name


def toml_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def palette_values(scheme, system):
    p = {k: hexcolor(v) for k, v in scheme["palette"].items()}
    vals = {"mode": "light" if scheme.get("variant", "dark").lower() == "light" else "dark"}
    for key, base in BASE16_MAP.items():
        vals[key] = p[base]
    if system == "base24":
        for key, base in BASE24_MAP.items():
            vals[key] = p[base]
    elif vals["mode"] == "light":
        vals["dark_background"], vals["darker_background"] = p["base01"], p["base02"]
    if contrast(p["base07"], p["base00"]) >= contrast(p["base05"], p["base00"]):
        vals["bright_foreground"] = p["base07"]
    return vals


def readable(vals):
    bg, fg = vals["background"], vals["foreground"]
    surface = vals.get("dark_background") or omarchy_mix(bg, "#000000", 0.25)
    return contrast(fg, bg) >= 4.5 and contrast(fg, surface) >= 4.0


def omarchy_mix(a, b, t):
    """Omarchy's mix_color (Palette.omarchyMix) for well-formed colours."""
    x = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    y = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join("%02x" % int(p * (1 - t) + q * t + 0.5) for p, q in zip(x, y))


def render(vals):
    groups = [[f'{k} = "{vals[k]}"' for k in g if k in vals] for g in ORDER]
    return "\n\n".join("\n".join(g) for g in groups if g) + "\n"


def family_key(slug):
    return re.sub(r"-(light|dark|day|night)$", "", slug)


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else fetch(tempfile.mkdtemp(prefix="schemes-"))

    # Folders this script owns, and the ids it must not take.
    owned, taken = set(), set()
    for d in sorted(os.listdir(THEMES)):
        meta = os.path.join(THEMES, d, "utheme.toml")
        text = open(meta, encoding="utf-8").read() if os.path.exists(meta) else ""
        m = re.search(r'^collection = "([^"]*)"', text, re.M)
        (owned if m and m.group(1) in GENERATED else taken).add(d)

    schemes = {}  # slug -> (system, scheme)
    skipped = []
    for system in ("base16", "base24"):
        folder = os.path.join(src, system)
        for f in sorted(os.listdir(folder)):
            if not f.endswith((".yaml", ".yml")):
                continue
            slug = re.sub(r"(\.yml)?\.ya?ml$", "", f)
            s = parse_scheme(open(os.path.join(folder, f), encoding="utf-8").read())
            if any(a in s.get("author", "") for a in SKIP_AUTHORS):
                skipped.append((system, slug, "iTerm2-Color-Schemes port"))
                continue
            if slug in DUPLICATES or slug in taken:
                skipped.append((system, slug, "duplicates a bundled theme"))
                continue
            if not readable(palette_values(s, system)):
                skipped.append((system, slug, "hard to read"))
                continue
            schemes[slug] = (system, s)  # base24 is read second, so it wins

    for d in owned:
        p = os.path.join(THEMES, d)
        for f in os.listdir(p):
            os.remove(os.path.join(p, f))
        os.rmdir(p)

    modes = {}
    for slug, (system, s) in schemes.items():
        modes.setdefault(family_key(slug), set()).add(s.get("variant", "dark").lower())

    credits = []
    for slug, (system, s) in sorted(schemes.items()):
        collection = "Base24" if system == "base24" else "Base16"
        name = safe_name(s["name"])
        author = " ".join(s.get("author", "").split()) or "unknown"
        url = f"{UPSTREAM}/blob/{COMMIT}/{system}/{slug}.yaml"
        if not os.path.exists(os.path.join(src, system, f"{slug}.yaml")):
            url = f"{UPSTREAM}/blob/{COMMIT}/{system}/{slug}.yml"
        lines = [
            f"name = {toml_str(name)}",
        ]
        fam = family_key(slug)
        if len(modes.get(fam, ())) > 1:
            lines.append(f"family = {toml_str('base16-' + fam)}")
        lines += [
            f"collection = {toml_str(collection)}",
            f"author = {toml_str(author)}",
            f"license = {toml_str(LICENSE_LINE)}",
            f"source = {toml_str(url)}",
            f"tags = [{toml_str(collection.lower())}]",
            "",
            f"# Generated by scripts/make-base16-themes.py from the {collection} scheme",
            f"# \"{slug}\". Edit the script, not this file.",
        ]
        d = os.path.join(THEMES, slug)
        os.makedirs(d)
        with open(os.path.join(d, "colors.toml"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(render(palette_values(s, system)))
        with open(os.path.join(d, "utheme.toml"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write("\n".join(lines) + "\n")
        credits.append(f"| {name} | `{slug}` | {collection} | {author.replace('|', '/')} | [{system}/{slug}]({url}) |")

    # The generated part of CREDITS.md, between the markers.
    begin, end = "<!-- base16:begin -->", "<!-- base16:end -->"
    text = open(CREDITS, encoding="utf-8").read()
    head, rest = text.split(begin, 1)
    _, tail = rest.split(end, 1)
    b16 = sum(1 for _, (sy, _) in schemes.items() if sy == "base16")
    body = [
        begin,
        f"Generated by `scripts/make-base16-themes.py` from [tinted-theming/schemes]({UPSTREAM}) "
        f"at commit `{COMMIT[:12]}`: {b16} Base16 and {len(schemes) - b16} Base24 themes. "
        "Licence for all of them: MIT, Copyright (c) 2022 Tinted Theming; each scheme's "
        "author is credited below as upstream lists them.",
        "",
        "| Theme | id | Collection | Author | Upstream file |",
        "|---|---|---|---|---|",
        *credits,
        "",
        f"Not generated ({len(skipped)}): schemes that duplicate a bundled theme, schemes "
        "whose text is hard to read (foreground contrast under 4.5:1), and the Base24 ports "
        "of iTerm2-Color-Schemes by FredHappyface (mixed origins).",
        end,
    ]
    with open(CREDITS, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(head + "\n".join(body) + tail)
    print(f"{len(schemes)} themes ({b16} Base16, {len(schemes) - b16} Base24), {len(skipped)} skipped", file=sys.stderr)


if __name__ == "__main__":
    main()
