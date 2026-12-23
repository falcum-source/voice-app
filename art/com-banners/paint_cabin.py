from finish import *

s = Shot("cabin")
H, W, px = s.H, s.W, s.px
xx, yy = s.xx, s.yy


def veil(sx, sy, seed, o=7):
    wx = fbm(xx / sx + 7, yy / sy, seed + 1, 4) * 0.9
    wy = fbm(xx / sx, yy / sy + 9, seed + 2, 4) * 0.9
    return fbm(xx / sx + wx, yy / sy + wy, seed, o, 0.55)


sky = ramp(yy / 105, hexs("152f63", "1a4170", "1f5a7c", "2c7a92", "6fa3a8"))
sky = over(sky, hexs("ffffff")[0], stars((H, W), px, 60, 4, 60) * 0.5)
n = fbm(xx / 210 + 1.3 * fbm(xx / 160, yy / 70, 5, 3) * 0.35, yy / 46 + 0.35 * fbm(xx / 90, yy / 60, 6, 3), 3, 6, 0.52)
e = int(4 * px)
lit = np.clip(0.52 + (n - np.roll(np.roll(n, e, 1), e, 0)) * 3.2, 0, 1)
al = smooth(-0.05, 0.5, n) * 0.62 * (1 - 0.35 * yy / 105)
sky = over(sky, ramp(posterize(lit, 6), hexs("24506e", "37698a", "5a8ea2", "86b2b8", "b6d2cc", "dfe4d6")), al)
l, a = cumulus(
    (H, W), px, [(840, 108, 300, 84), (700, 112, 150, 44), (1010, 108, 160, 60)], (-0.7, -0.6, 0.45), 21, 3.4
)
sky = over(sky, ramp(posterize(l, 7), hexs("355f7a", "4a7a8c", "6c98a2", "94b7b6", "c0d4ca", "ece8d4")), a * 0.94)
l, a = cumulus((H, W), px, [(250, 112, 260, 60), (430, 112, 130, 40)], (-0.6, -0.6, 0.5), 25, 3.4)
sky = over(sky, ramp(posterize(l, 7), hexs("2c5672", "3f7086", "5d8e9c", "86adb0", "b4ccc6", "e2e2d2")), a * 0.9)
mr = np.hypot(xx - 420, yy - 30)
moon = smooth(10.6, 10, mr)
md = 0.82 + 0.16 * fbm(xx / 5, yy / 5, 6, 4)
sky = over(sky, hexs("9fc4d0")[0], np.exp(-mr / 26) * 0.5)
sky = over(sky, hexs("dfe6dc")[0] * md[..., None], moon)
sun, w = s.group("sun"), s.group("warm")
amb = s.c[..., :3] - sun - w


def look(k):
    return over(
        sky,
        s.fog(
            s.grade(amb * 1.05 + sun * 1.0 + w * k, 1.05, 1.3, "221f56", 0.26),
            75,
            260,
            ("4b6f94", "56769e"),
            (60, 100),
            0.6,
        ),
        s.a,
    )


s.finish(look(1), look(0.6), slope=0.12, sky=-0.35, jit=0.055, rough=1.5)
