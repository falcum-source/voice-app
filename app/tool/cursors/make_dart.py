"""Writes lib/ui/cursor_art.dart from sprites.py. Run from app/: python3 tool/cursors/make_dart.py
(preview.py draws every cursor into preview.png, to look at them first.)"""
import os, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import sprites

out = ['// Made by tool/cursors/make_dart.py from tool/cursors/sprites.py: change the art there, not here.', '',
       "part of 'cursors.dart';", '',
       'const _art = <String, _CursorArt>{']
for tid, t in sprites.THEMES.items():
    used = set()
    kinds = []
    for k in sprites.KINDS:
        e = sprites.entry(tid, k)
        hx, hy = e['hot']
        frames = []
        for i in range(len(e['frames'])):
            g, _ = sprites.render(tid, k, i)
            used.update(c for row in g for c in row if c != '.')
            rows = ''.join(f"\n          '{r}'," for r in g)
            frames.append(f"\n        [{rows}\n        ],")
        timing = f", ms: {e['ms']}, seq: {e['seq']}" if len(e['frames']) > 1 else ''
        kinds.append(f"      '{k}': _Sprite({hx}, {hy}, [{''.join(frames)}\n      ]{timing}),")
    cols = ', '.join(f"'{c}': 0xFF{t['colors'][c][1:].upper()}" for c in sorted(used))
    out.append(f"  '{tid}': _CursorArt(")
    out.append(f"    '{t['name']}',")
    out.append(f"    {{{cols}}},")
    out.append('    {')
    out.extend(kinds)
    out.append('    },')
    tint = ', '.join(f"'{c}': {float(v)}" for c, v in t['tint'].items())
    out.append(f'    {{{tint}}},')
    out.append('  ),')
out.append('};')
open(os.path.join(here, '..', '..', 'lib', 'ui', 'cursor_art.dart'), 'w').write('\n'.join(out) + '\n')
