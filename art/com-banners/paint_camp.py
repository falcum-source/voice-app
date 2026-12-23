from finish import *

s = Shot("camp")
H, W, px = s.H, s.W, s.px
sky = ramp(s.yy / 92, hexs("0c1440", "162361", "2c4186", "5570b0", "8c9ccc"))
# The Milky Way, rising to the right behind the camp.
a = -0.17
c0, s0 = np.cos(a), np.sin(a)
u, v = (s.xx - 590) * c0 + (s.yy - 27) * s0, -(s.xx - 590) * s0 + (s.yy - 27) * c0
v = v + 5 * fbm(u / 60, u * 0 + 2, 3, 3)
n = fbm(u / 34, v / 16, 7, 6)
band = np.exp(-((v / 19) ** 2)) * np.exp(-((u / 430) ** 2))
core = np.exp(-((v / 8.5) ** 2)) * np.exp(-((u / 360) ** 2))
rift = smooth(0.0, 0.42, fbm(u / 40 + 3, v / 9, 12, 6) + 0.16 - np.abs(v) / 40)
sky = over(sky, hexs("6a78c8")[0], np.clip(band * (0.52 + 0.75 * n), 0, 1) * 0.72)
sky = over(sky, hexs("c79ad6")[0], np.clip(core * (0.45 + 1.1 * fbm(u / 26 + 9, v / 11, 21, 5)), 0, 1) * 0.66)
sky = over(sky, hexs("ffe2d0")[0], np.clip(core * (0.30 + 1.35 * fbm(u / 18, v / 8, 33, 5)), 0, 1) * 0.72)
sky = over(sky, hexs("1c2360")[0], np.clip(rift * core, 0, 1) * 0.62)
r = np.random.default_rng(3)
dust = np.zeros((H, W), np.float32)
for _ in range(4200):
    p = r.uniform(-520, 480)
    q = r.normal(0, 10)
    x, y = 590 + p * c0 - q * s0, 27 + p * s0 + q * c0
    if 0 < x < 1040 and 0 < y < 92:
        cv2.circle(
            dust,
            (int(x * px * 16), int(y * px * 16)),
            int(r.uniform(0.10, 0.3) * px * 16),
            float(r.uniform(0.2, 0.95)) * np.exp(-((p / 420) ** 2)),
            -1,
            cv2.LINE_AA,
            4,
        )
sky = sky + (stars((H, W), px, 420, 5, 88) * 0.95 + dust * 0.75)[..., None] * hexs("fff4e4")[0]
low = np.exp(-(((s.xx - 602) / 90) ** 2 + ((s.yy - 92) / 26) ** 2))
sun, warm = s.group("sun"), s.group("warm")
amb = s.c[..., :3] - sun - warm


def look(k):
    f = s.grade(amb + sun * 1.05 + warm * k, 1.0, 1.24, navy="14265a", cold=0.3)
    f = s.fog(f, 98, 560, ("7f90c8", "5a72b4", "40589c"), (30, 100), 0.86, 0.45)
    return over(np.clip(sky, 0, 1) + low[..., None] * hexs("ff9a50")[0] * 0.10 * k, f, s.a)


s.finish(look(1.12), look(0.55))
