#!/usr/bin/env python3
"""Builds the Whale Island card's two small fonts (lib/ui/whale_island/).

The card sets its room names, verses and footer in a serif. A whole CJK serif
is ~20 MB, but the card only ever shows a few hundred characters: the room
names, the verses and a handful of fixed words, all in the ARB parts and the
DNA enum. This keeps just those (plus printable ASCII for handles and dates)
from Noto Serif SC, at two weights, and the Latin of Cormorant Garamond's
medium italic for the rooms' English names. A character missing from the
subset is not lost: Flutter draws it from the system font.

Both are SIL OFL 1.1 (see THIRD_PARTY_NOTICES.md and
lib/ui/settings/font_licenses.dart). Rerun after changing the card's copy:

  python3 app/tool/make_whale_island_fonts.py \
      --serif NotoSerifSC-VF.ttf \
      --italic cormorant-garamond-latin-500-italic.woff

The serif is the variable Noto Serif SC (Windows ships it as
C:/Windows/Fonts/NotoSerifSC-VF.ttf; also on Google Fonts). The italic is
@fontsource/cormorant-garamond's latin 500 italic (or Google Fonts'
CormorantGaramond-Italic[wght].ttf, instanced here at 500).
"""

import argparse
import json
import re
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

APP = Path(__file__).resolve().parent.parent
FONTS = APP / 'assets' / 'fonts'

# ARB keys whose text the card sets in the serif.
_KEYS = re.compile(r'^(whaleIslandCard.*|whaleIslandNumberedTitle|whaleIslandDaysTogether|whaleIslandPosterUnlitHint)$')
# Punctuation the card or a translation may use around those.
_EXTRA = '·，。、；：！？—…“”‘’《》「」（）★✦'


def _card_text() -> str:
    text = []
    for lang in ('zh', 'en'):
        arb = json.loads((APP / 'lib' / 'l10n' / 'parts' / f'hub_{lang}.arb').read_text(encoding='utf-8'))
        text += [v for k, v in arb.items() if _KEYS.match(k) and isinstance(v, str)]
    dna = (APP / 'lib' / 'whale_island' / 'whale_island_dna.dart').read_text(encoding='utf-8')
    themes = dna[dna.index('enum WhaleIslandTheme') : dna.index('enum WhaleIslandLayout')]
    text += re.findall(r"\('[a-z_]+', '([^']+)'", themes)
    return ''.join(text)


def _subset(font: TTFont, chars: str, out: Path) -> None:
    options = subset.Options()
    options.layout_features = ['kern', 'liga', 'palt', 'vert', 'locl']
    options.name_IDs = ['*']
    options.notdef_outline = True
    options.hinting = False
    sub = subset.Subsetter(options)
    sub.populate(text=chars)
    sub.subset(font)
    font.save(out)
    print(f'{out.relative_to(APP)}: {len(font.getGlyphOrder())} glyphs, {out.stat().st_size // 1024} KB')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--serif', required=True, help='variable Noto Serif SC (.ttf)')
    parser.add_argument('--italic', required=True, help='Cormorant Garamond italic (.woff/.ttf)')
    args = parser.parse_args()

    ascii_chars = ''.join(chr(c) for c in range(0x20, 0x7F))
    serif_chars = ''.join(sorted(set(_card_text() + ascii_chars + _EXTRA) - {'\n'}))
    for name, weight in (('Regular', 400), ('SemiBold', 600)):
        font = instancer.instantiateVariableFont(TTFont(args.serif), {'wght': weight})
        _subset(font, serif_chars, FONTS / f'WhaleIslandSerif-{name}.ttf')

    italic = TTFont(args.italic)
    italic.flavor = None
    if 'fvar' in italic:
        italic = instancer.instantiateVariableFont(italic, {'wght': 500})
    _subset(italic, ascii_chars + '·—–’‘“”…&', FONTS / 'WhaleIslandItalic.ttf')


if __name__ == '__main__':
    main()
