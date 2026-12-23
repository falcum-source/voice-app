from finish import *

s = Shot("spring")
H, W, px = s.H, s.W, s.px
sky = ramp(s.yy / 84, hexs("2c3f86", "5c5fae", "a677b4", "e992a0", "ffc09c"))
l, a = cumulus(
    (H, W), px, [(400, 88, 190, 46), (500, 88, 130, 34), (300, 86, 170, 34), (120, 84, 230, 46)], (-0.6, -0.5, 0.5), 6
)
sky = over(sky, ramp(posterize(l, 7), hexs("6c62aa", "9a72b0", "cc84a8", "ee9c9c", "ffbc9a", "ffd8b4", "ffeeda")), a)
l, a = cumulus((H, W), px, [(910, 88, 230, 52), (1020, 88, 180, 40), (780, 88, 130, 28)], (-0.6, -0.5, 0.5), 9)
sky = over(sky, ramp(posterize(l, 7), hexs("645fa8", "9270b0", "c582aa", "ea9a9e", "ffb898", "ffd4b0", "ffecd6")), a)
sky = over(sky, hexs("ffc8bc")[0], streaks((H, W), px, 26, 5, y=(6, 60), tilt=-0.10, width=(0.6, 2.6)) * 0.62)
sun, warm, pool = s.group("sun"), s.group("warm"), s.group("pool")
amb = s.c[..., :3] - sun - warm - pool


def look(k):
    f = s.grade(amb * 0.95 + sun * 1.05 + pool + warm * k, 1.0, 1.24)
    f = s.fog(f, 95, 520, ("d49ab8", "a69ad0", "7f92cc"), (30, 95), 0.8, 0.5)
    return over(sky, f, s.a)


s.finish(look(1.05), look(0.6))
