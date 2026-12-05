"""Générateur de l'identité visuelle TRADE PRO.

Une seule géométrie produit toutes les déclinaisons (SVG vectoriels purs, sans
image intégrée ni police requise), puis leurs exports PNG rendus par Chrome
sans interface (transparence conservée) et les icônes Android.

Usage : python tool/branding/trade_pro.py <police Montserrat variable .ttf>
La police (SIL Open Font License) sert uniquement à convertir le nom
« TRADE PRO » en tracés : elle n'est ni versionnée ni embarquée.
"""

from __future__ import annotations

import pathlib
import subprocess
import sys
import tempfile

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "branding" / "trade_pro"
APP_RES = ROOT / "android" / "app" / "src" / "main" / "res"
# Les ressources Android sont d'abord produites ici (validation), puis
# copiées dans APP_RES uniquement avec --integrer.
RES = OUT / "android" / "res"
CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"

# Palette officielle.
NAVY = "#172B4D"
GREEN = "#176B4D"
TURQUOISE = "#28A7A0"
GREEN_LIGHT = "#E5F3EB"
WHITE = "#FFFFFF"

# Rôles de couleur par déclinaison : lettres, flèche, barres, TRADE, PRO.
VARIANTS = {
    # Fond clair : bleu nuit dominant, croissance en vert, accent turquoise.
    "couleur": dict(letters=NAVY, arrow=GREEN, bars=TURQUOISE, trade=NAVY, pro=GREEN),
    # Fond sombre (bleu nuit, vert profond) : blanc + accents clairs.
    "claire": dict(letters=WHITE, arrow=TURQUOISE, bars=GREEN_LIGHT, trade=WHITE, pro=TURQUOISE),
    # Monochromes : une seule encre, les découpes gardent la lisibilité.
    "mono-sombre": dict(letters=NAVY, arrow=NAVY, bars=NAVY, trade=NAVY, pro=NAVY),
    "mono-claire": dict(letters=WHITE, arrow=WHITE, bars=WHITE, trade=WHITE, pro=WHITE),
}

# --------------------------------------------------------------------------
# Symbole TP (repère 512 × 512). T et P partagent le fût ; la panse du P
# contient trois barres de croissance ; une flèche ascendante en sort par le
# haut à droite, détourée par un masque (aucun contour coloré requis).
# --------------------------------------------------------------------------
SYMBOL_BOX = (56.0, 76.0, 460.0, 424.0)  # x0, y0, x1, y1 du dessin
ARROW_SHAFT = "M270,236 C310,228 362,190 402,126"
ARROW_HEAD = "430.6,80.2 430.8,144.0 373.2,108.0"


def symbol(colors: dict, uid: str, compact: bool = False) -> tuple[str, str]:
    """Retourne (defs, groupe) du symbole dans le repère 512.

    compact : version pour les très petites tailles (16 à 24 px) : sans
    barres, flèche plus épaisse, pour que la silhouette reste nette.
    """
    shaft = 34 if compact else 24
    gap = 66 if compact else 54
    defs = f"""
    <mask id="cut-{uid}" maskUnits="userSpaceOnUse" x="0" y="0" width="512" height="512">
      <rect width="512" height="512" fill="#fff"/>
      <path d="{ARROW_SHAFT}" fill="none" stroke="#000" stroke-width="{gap}" stroke-linecap="round"/>
      <polygon points="{ARROW_HEAD}" fill="#000" stroke="#000" stroke-width="30" stroke-linejoin="round"/>
    </mask>"""
    bars = "" if compact else f"""<g fill="{colors['bars']}">
      <rect x="268" y="262" width="24" height="24" rx="3"/>
      <rect x="302" y="244" width="24" height="42" rx="3"/>
      <rect x="336" y="220" width="24" height="66" rx="3"/>
    </g>"""
    group = f"""
    <g mask="url(#cut-{uid})" fill="{colors['letters']}">
      <rect x="56" y="96" width="180" height="56"/>
      <rect x="176" y="96" width="60" height="328"/>
      <path fill-rule="evenodd" d="M236,96 H330 A130,130 0 0 1 330,356 H236 Z M236,152 H330 A74,74 0 0 1 330,300 H236 Z"/>
    </g>
    {bars}
    <path d="{ARROW_SHAFT}" fill="none" stroke="{colors['arrow']}" stroke-width="{shaft}" stroke-linecap="round"/>
    <polygon points="{ARROW_HEAD}" fill="{colors['arrow']}" stroke="{colors['arrow']}" stroke-width="6" stroke-linejoin="round"/>"""
    return defs, group


# --------------------------------------------------------------------------
# Nom « TRADE PRO » : Montserrat ExtraBold converti en tracés.
# --------------------------------------------------------------------------
class Wordmark:
    TRACKING = 0.06  # espacement des lettres, en em

    def __init__(self, font_path: str):
        font = TTFont(font_path)
        self.font = instancer.instantiateVariableFont(font, {"wght": 800})
        self.glyphs = self.font.getGlyphSet()
        self.cmap = self.font.getBestCmap()
        self.upm = self.font["head"].unitsPerEm
        # Hauteur des capitales (référence de mise en page).
        self.cap = self.font["OS/2"].sCapHeight

    def path(self, text: str, x: float, baseline: float, cap_height: float) -> tuple[str, float]:
        """Tracé du texte dont les capitales mesurent cap_height ; retourne (d, largeur)."""
        scale = cap_height / self.cap
        pen = SVGPathPen(self.glyphs, ntos=lambda v: f"{v:.2f}".rstrip("0").rstrip("."))
        cursor = x
        for index, char in enumerate(text):
            name = self.cmap[ord(char)]
            glyph = self.glyphs[name]
            transform = (scale, 0, 0, -scale, cursor, baseline)
            glyph.draw(TransformPen(pen, transform))
            cursor += glyph.width * scale
            if index < len(text) - 1:
                cursor += self.TRACKING * self.upm * scale
        return pen.getCommands(), cursor - x

    def width(self, text: str, cap_height: float) -> float:
        return self.path(text, 0, 0, cap_height)[1]

    def ink(self, text: str, cap_height: float) -> tuple[float, float]:
        """Débord réel de l'encre (gauche, droite) par rapport à l'avance."""
        scale = cap_height / self.cap
        pen = BoundsPen(self.glyphs)
        cursor = 0.0
        for index, char in enumerate(text):
            glyph = self.glyphs[self.cmap[ord(char)]]
            glyph.draw(TransformPen(pen, (scale, 0, 0, -scale, cursor, 0)))
            cursor += glyph.width * scale
            if index < len(text) - 1:
                cursor += self.TRACKING * self.upm * scale
        x0, _, x1, _ = pen.bounds
        return x0, x1


def place_symbol(height: float, x: float, y: float) -> str:
    """Transformation plaçant le dessin du symbole (SYMBOL_BOX) à (x, y)."""
    x0, y0, x1, y1 = SYMBOL_BOX
    s = height / (y1 - y0)
    return f"translate({x - x0 * s:.3f},{y - y0 * s:.3f}) scale({s:.5f})"


def symbol_size(height: float) -> float:
    x0, y0, x1, y1 = SYMBOL_BOX
    return (x1 - x0) * height / (y1 - y0)


def svg_doc(width: float, height: float, body: str, background: str | None = None) -> str:
    bg = f'\n  <rect width="{width:g}" height="{height:g}" fill="{background}"/>' if background else ""
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:g} {height:g}" '
        f'width="{width:g}" height="{height:g}">'
        f"<title>TRADE PRO</title>{bg}\n{body}\n</svg>\n"
    )


def lockup(word: Wordmark, kind: str, colors: dict, uid: str) -> tuple[str, float, float]:
    """Logo avec nom. kind : horizontal | vertical | principal."""
    defs, group = symbol(colors, uid)
    sym_h = 348.0
    sym_w = symbol_size(sym_h)
    pad = 24.0
    if kind == "horizontal":
        cap = sym_h * 0.34
        gap = sym_h * 0.16
        tx = pad + sym_w + gap
        ink0, _ = word.ink("TRADE PRO", cap)
        tx -= ink0
        baseline = pad + sym_h / 2 + cap / 2
        trade, w1 = word.path("TRADE", tx, baseline, cap)
        space = word.width(" ", cap) + Wordmark.TRACKING * word.upm * cap / word.cap
        pro, w2 = word.path("PRO", tx + w1 + space, baseline, cap)
        _, ink1 = word.ink("TRADE PRO", cap)
        width = pad + sym_w + gap + (ink1 - ink0) + pad
        height = pad * 2 + sym_h
        sx, sy = pad, pad
    elif kind == "principal":
        # Symbole à gauche, nom sur deux lignes (compact, carré-ish).
        cap = sym_h * 0.33
        line_gap = cap * 0.42
        gap = sym_h * 0.13
        i0, i1 = word.ink("TRADE", cap)
        tx = pad + sym_w + gap - i0
        total = cap * 2 + line_gap
        top = pad + (sym_h - total) / 2
        trade, _ = word.path("TRADE", tx, top + cap, cap)
        pro, _ = word.path("PRO", tx, top + cap * 2 + line_gap, cap)
        width = pad + sym_w + gap + (i1 - i0) + pad
        height = pad * 2 + sym_h
        sx, sy = pad, pad
    else:  # vertical
        cap = sym_h * 0.25
        gap = sym_h * 0.14
        i0, i1 = word.ink("TRADE PRO", cap)
        text_w = i1 - i0
        width = max(sym_w, text_w) + pad * 2
        sx = (width - sym_w) / 2
        sy = pad
        tx = (width - text_w) / 2 - i0
        baseline = sy + sym_h + gap + cap
        trade, w1 = word.path("TRADE", tx, baseline, cap)
        space = word.width(" ", cap) + Wordmark.TRACKING * word.upm * cap / word.cap
        pro, _ = word.path("PRO", tx + w1 + space, baseline, cap)
        height = baseline + pad
    body = (
        f"  <defs>{defs}\n  </defs>\n"
        f'  <g transform="{place_symbol(sym_h, sx, sy)}">{group}\n  </g>\n'
        f'  <path fill="{colors["trade"]}" d="{trade}"/>\n'
        f'  <path fill="{colors["pro"]}" d="{pro}"/>'
    )
    return body, width, height


def symbol_only(colors: dict, uid: str, size: float = 512.0, fill: float = 0.86,
                background: str | None = None, radius: float = 0.0,
                compact: bool = False) -> str:
    """Symbole seul, centré dans un carré ; fill = part occupée par sa largeur."""
    defs, group = symbol(colors, uid, compact)
    x0, y0, x1, y1 = SYMBOL_BOX
    w, h = x1 - x0, y1 - y0
    s = size * fill / max(w, h)
    tx = (size - w * s) / 2 - x0 * s
    ty = (size - h * s) / 2 - y0 * s
    bg = ""
    if background:
        bg = f'  <rect width="{size:g}" height="{size:g}" rx="{radius:g}" fill="{background}"/>\n'
    body = (
        f"  <defs>{defs}\n  </defs>\n{bg}"
        f'  <g transform="translate({tx:.3f},{ty:.3f}) scale({s:.5f})">{group}\n  </g>'
    )
    return svg_doc(size, size, body)


def render(svg_path: pathlib.Path, png_path: pathlib.Path, width: int, height: int) -> None:
    """Rend un SVG en PNG transparent avec Chrome sans interface."""
    with tempfile.TemporaryDirectory() as tmp:
        html = pathlib.Path(tmp) / "page.html"
        html.write_text(
            "<!doctype html><html><body style='margin:0;background:transparent'>"
            f"<img src='{svg_path.as_uri()}' style='display:block;width:{width}px;height:{height}px'>"
            "</body></html>",
            encoding="utf-8",
        )
        png_path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            [CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
             "--default-background-color=00000000", f"--window-size={width},{height}",
             f"--user-data-dir={tmp}\\profile",
             f"--screenshot={png_path}", html.as_uri()],
            check=True, capture_output=True, timeout=120,
        )


def write(path: pathlib.Path, text: str) -> pathlib.Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")
    return path


def main(font_path: str) -> None:
    word = Wordmark(font_path)
    svg_dir, png_dir = OUT / "svg", OUT / "png"

    # 1. Logos avec nom, pour chaque déclinaison de couleur (transparents).
    for kind in ("principal", "horizontal", "vertical"):
        for variant, colors in VARIANTS.items():
            body, w, h = lockup(word, kind, colors, f"{kind}-{variant}")
            svg = write(svg_dir / f"trade_pro_{kind}_{variant}.svg", svg_doc(w, h, body))
            target_w = 2400 if kind != "vertical" else 1600
            render(svg, png_dir / f"trade_pro_{kind}_{variant}.png", target_w, round(target_w * h / w))

    # 2. Symbole seul (transparent).
    for variant, colors in VARIANTS.items():
        svg = write(svg_dir / f"trade_pro_symbole_{variant}.svg",
                    symbol_only(colors, f"sym-{variant}", fill=0.92))
        render(svg, png_dir / f"trade_pro_symbole_{variant}.png", 1024, 1024)

    # 2 bis. Symbole compact pour les très petites tailles (16-24 px).
    for variant in ("couleur", "claire"):
        svg = write(svg_dir / f"trade_pro_symbole_compact_{variant}.svg",
                    symbol_only(VARIANTS[variant], f"compact-{variant}", fill=0.92, compact=True))
        render(svg, png_dir / f"trade_pro_symbole_compact_{variant}.png", 256, 256)

    # 3. Icône carrée de l'application (fond bleu nuit, symbole clair).
    icon_colors = VARIANTS["claire"]
    svg = write(svg_dir / "trade_pro_icone.svg",
                symbol_only(icon_colors, "icon", fill=0.66, background=NAVY))
    render(svg, png_dir / "trade_pro_icone_1024.png", 1024, 1024)
    svg_round = write(svg_dir / "trade_pro_icone_arrondie.svg",
                      symbol_only(icon_colors, "iconr", fill=0.62, background=NAVY, radius=112))
    render(svg_round, png_dir / "trade_pro_icone_arrondie_1024.png", 1024, 1024)

    # 4. Icônes Android.
    densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    # Couche avant de l'icône adaptative (108 dp, zone sûre : cercle de 66 dp).
    # Le symbole (diagonale ≈ 1,32 × sa largeur) tient dans le cercle sûr.
    fg = write(OUT / "android" / "ic_launcher_foreground.svg",
               symbol_only(icon_colors, "fg", fill=0.44))
    mono = write(OUT / "android" / "ic_launcher_monochrome.svg",
                 symbol_only(VARIANTS["mono-claire"], "mono", fill=0.44))
    legacy = write(OUT / "android" / "ic_launcher_legacy.svg",
                   symbol_only(icon_colors, "legacy", fill=0.64, background=NAVY, radius=96))
    splash = write(OUT / "android" / "splash_logo.svg",
                   symbol_only(icon_colors, "splash", fill=0.9))
    for name, factor in densities.items():
        folder = RES / f"mipmap-{name}"
        render(fg, folder / "ic_launcher_foreground.png", round(108 * factor), round(108 * factor))
        render(mono, folder / "ic_launcher_monochrome.png", round(108 * factor), round(108 * factor))
        render(legacy, folder / "ic_launcher.png", round(48 * factor), round(48 * factor))
        render(splash, RES / f"drawable-{name}" / "splash_logo.png", round(120 * factor), round(120 * factor))

    print("ok")


def integrate() -> None:
    """Copie les ressources Android validées dans le projet Android."""
    import shutil

    for source in RES.rglob("*.png"):
        target = APP_RES / source.relative_to(RES)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        print("copié", target.relative_to(ROOT))


if __name__ == "__main__":
    if "--integrer" in sys.argv:
        integrate()
    else:
        main(sys.argv[1])
