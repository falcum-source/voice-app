from finish import *

s = Shot("santa")
H, W, px = s.H, s.W, s.px
xx, yy = s.xx, s.yy
MX, MY, MR = 612, 57, 45
sky = ramp(yy / 125, hexs("0e1a4c", "16296a", "25458a", "3f6ba6", "7ba0c4"))
mr = np.hypot(xx - MX, yy - MY)
sky = over(sky, hexs("ffffff")[0], stars((H, W), px, 170, 4, 80) * 0.8)
sky = over(sky, hexs("a8c6e8")[0], np.exp(-np.clip(mr - MR, 0, None) / 52) * 0.55)


def bank(l, seed, cols, k=1.0):
    global sky
    # lit by the moon: towards it brighter
    L, a = cumulus((H, W), px, l, (-0.1, -0.75, 0.5), seed, 3.0)
    near = np.exp(-mr / 230)
    L = np.clip(L * 0.8 + near * 0.5 - 0.12, 0, 1)
    sky = over(sky, ramp(posterize(L, 8), hexs(*cols)), a * k)


bank(
    [(80, 120, 300, 70), (330, 122, 170, 34), (960, 120, 300, 84), (800, 122, 150, 40)],
    31,
    ("1c2f6e", "2a4688", "42689f", "6c94bc", "a8c6d8", "e4ecec"),
)
mo = smooth(MR + 0.5, MR - 0.5, mr)
f = fbm(xx / 15, yy / 15, 6, 5)
f2 = fbm(xx / 6 + 4, yy / 6, 9, 4)
md = ramp(
    np.clip(0.62 + 0.55 * f + 0.16 * f2 - 0.10 * (mr / MR) ** 3, 0, 1),
    hexs("c4c0a8", "d8d4b8", "ece6c8", "f8f2d8", "fffae6"),
)
sky = over(sky, md, mo)
bank(
    [(420, 126, 190, 40), (700, 128, 220, 46), (560, 128, 130, 22), (215, 126, 200, 44), (1000, 128, 160, 50)],
    37,
    ("24397a", "35549a", "5580b4", "86aecb", "c0d8e0", "f2f2e6"),
    0.97,
)
v = streaks((H, W), px, 26, 8, y=(12, 96), length=(80, 230), tilt=-0.10, width=(1.2, 5))
sky = over(sky, hexs("b8d0e4")[0], v * (0.32 + 0.25 * np.exp(-mr / 150)))
sun, w = s.group("sun"), s.group("warm")
amb = s.c[..., :3] - sun - w


def look(k):
    return over(
        sky,
        s.fog(
            s.grade(amb * 1.1 + sun * 1.1 + w * k, 1.05, 1.25, "141f56", 0.28),
            150,
            420,
            ("6a90bc", "5a80b4"),
            (80, 125),
            0.75,
        ),
        s.a,
    )


s.finish(look(1), look(0.6), sky=-0.12, jit=0.05, rough=1.4)
