from finish import *

s = Shot("bridge")
H, W, px = s.H, s.W, s.px
sky = ramp(s.yy / 74, hexs("3d87a8", "6fb0b8", "a9ccb8", "eedfae", "ffe3a8"))
glow = np.exp(-(((s.xx - 700) / 210) ** 2 + ((s.yy - 62) / 46) ** 2))
sky = over(sky, hexs("fff0c4")[0], glow * 0.75)
l, a = cumulus(
    (H, W),
    px,
    [(520, 76, 190, 58), (640, 78, 170, 46), (420, 78, 160, 40), (300, 74, 240, 60), (90, 76, 240, 54)],
    (0.6, -0.5, 0.45),
    4,
)
sky = over(
    sky, ramp(posterize(l, 7), hexs("7fa9a8", "a3c1b2", "cdd2b4", "f0dcb2", "ffeac4", "fff4dc", "fffaf0")), a * 0.96
)
l, a = cumulus((H, W), px, [(850, 78, 230, 62), (1000, 78, 200, 50), (760, 78, 120, 34)], (-0.5, -0.6, 0.45), 9)
sky = over(
    sky, ramp(posterize(l, 7), hexs("86aeb0", "abc6b8", "d4d6b8", "f4deb4", "ffecc8", "fff6e0", "fffaf0")), a * 0.96
)
sky = over(sky, hexs("fffbe8")[0], streaks((H, W), px, 14, 3, y=(4, 40), tilt=-0.12, width=(0.6, 2.2)) * 0.5)
sun = s.group("sun")
amb = s.c[..., :3] - sun


def look(k):
    f = s.grade(amb * 1.05 + sun * k, 1.0, 1.24, navy="123c4a", cold=0.22)
    f = s.fog(f, 50, 420, ("ffeec4", "e6e2bc", "b9d2c0"), (50, 120), 0.8, 0.5)
    # Mist lies in the gorge, thicker the deeper.
    deep = smooth(92, 150, s.yy) * smooth(80, 190, s.z) * 0.62
    return over(sky, over(f, hexs("e4efdc")[0], deep), s.a)


s.finish(look(1.22), look(0.86))
