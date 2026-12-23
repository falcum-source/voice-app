"""Brings the finished pictures into the app: the picture with its lamps low, the light they add (half as big), the
strips of flames and reindeer, and where the lights stand."""

import sys, os, json, cv2, numpy as np
from PIL import Image

OUT = sys.argv[1]
names = {
    "village": "christmas-village",
    "santa": "santa-flight",
    "hearth": "christmas-hearth",
    "clearing": "christmas-fir",
    "cabin": "christmas-cabin",
    "bridge": "rope-bridge",
    "spring": "hot-spring",
    "camp": "starry-camp",
    "lake": "aurora-lake",
}
# What the pictures' lights are, when it isn't their lamps: the northern lights, three moments of them.
lights = {"lake": [("0", ""), ("1", "-2"), ("2", "-3")]}


def webp(im, to, q):
    Image.fromarray(im).save(f"{OUT}/{to}.webp", quality=q, method=6)


for n, to in names.items():
    if not os.path.exists(n + "_a.png"):
        continue
    a = cv2.imread(n + "_a.png")[..., ::-1].astype(np.int16)
    webp(a.astype(np.uint8), to, 82)
    for k, end in lights.get(n, [("b", "")]):
        b = cv2.imread(f"{n}_{k}.png")[..., ::-1].astype(np.int16)
        w, h = a.shape[1] // 2, a.shape[0] // 2
        d = cv2.resize(np.clip(b - a, 0, 255).astype(np.uint8), (w, h), interpolation=cv2.INTER_AREA)
        webp(d, f"{to}-light{end}", 70)
for n, to in (("fire", "flames"), ("deer", "reindeer"), ("sleigh", "sleigh")):
    if os.path.exists(n + ".png"):
        webp(cv2.cvtColor(cv2.imread(n + ".png", -1), cv2.COLOR_BGRA2RGBA), to, 84)
# Only the Christmas ones have many; the lanterns of the others are written down in com_banners_painted.dart.
if len(sys.argv) > 2:
    t = open(sys.argv[2]).read()
    mark = "// Where the lights stand"
    t = t[: t.index(mark)].rstrip() + "\n\n" if mark in t else t.rstrip() + "\n\n"
    t += (
        mark
        + " in the pictures: a kind below 5 is a bulb in that colour, 6 a candle, 7 a lantern, 8 a lamp post and 9 the star\n// on the tree. Written by art/com-banners/export.py.\n"
    )
    for n, d in (
        ("village", "_villageLights"),
        ("hearth", "_hearthLights"),
        ("clearing", "_firLights"),
        ("cabin", "_cabinLights"),
    ):
        p = [q for q in json.load(open(n + ".json")) if q[2] < 10 and 0 < q[0] < 1040 and -4 < q[1] < 152]
        row, rows = "", []
        for x, y, k, _ in p:
            s = f"({x}, {y}, {k}),"
            if len(row) + len(s) > 114:
                rows.append(row.rstrip())
                row = ""
            row += s + " "
        rows.append(row.rstrip())
        t += f"const {d} = <(double, double, int)>[\n" + "".join(f"  {r}\n" for r in rows) + "];\n"
    open(sys.argv[2], "w").write(t)
