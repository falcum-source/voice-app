"""Draws every cursor (every frame of the moving ones, one row each) into preview.png."""
import os, sys
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sprites
S = 6; SIZE = sprites.SIZE; cell = SIZE * S + 12
rows = []
for t in sprites.THEMES:
    n = max(len(sprites.entry(t, k)['frames']) for k in sprites.KINDS)
    for f in range(n):
        rows.append((t, f))
kinds = sprites.KINDS
img = Image.new('RGB', (cell * len(kinds) + 10, cell * len(rows) + 10), '#3a3f4b')
d = ImageDraw.Draw(img)
for ri, (t, f) in enumerate(rows):
    for ki, k in enumerate(kinds):
        if f >= len(sprites.entry(t, k)['frames']):
            continue
        g, hot = sprites.render(t, k, f)
        ox = 10 + ki * cell; oy = 10 + ri * cell
        d.rectangle([ox - 2, oy - 2, ox + SIZE * S + 1, oy + SIZE * S + 1], fill='#2b2f38' if (ri + ki) % 2 else '#e8e8ee')
        cols = sprites.THEMES[t]['colors']
        for y, row in enumerate(g):
            for x, c in enumerate(row):
                if c != '.':
                    d.rectangle([ox + x * S, oy + y * S, ox + x * S + S - 1, oy + y * S + S - 1], fill=cols.get(c, '#ff00ff'))
img.save(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'preview.png'))
