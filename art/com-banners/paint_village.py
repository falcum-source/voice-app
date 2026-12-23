from finish import *

s = Shot("village")
H, W, px = s.H, s.W, s.px
sky = ramp(s.yy / 80, hexs("1d2c6c", "34489a", "6a63ae", "c07fae", "f3a28f"))
sky = over(sky, hexs("ffffff")[0], stars((H, W), px, 130, 2, 44) * 0.8)
l, a = cumulus((H, W), px, [(300, 88, 230, 66), (120, 88, 170, 44), (480, 88, 120, 28)], (-0.6, -0.4, 0.6), 14)
sky = over(sky, ramp(posterize(l, 6), hexs("4a4a92", "7560a6", "a874ae", "dc8ca4", "f8b09a", "ffd6b0")), a)
l, a = cumulus((H, W), px, [(820, 88, 230, 74), (980, 88, 150, 50)], (-0.6, -0.4, 0.6), 19)
sky = over(sky, ramp(posterize(l, 6), hexs("3a4488", "5a5aa2", "8a6cac", "c484aa", "f2a89c", "ffd2b0")), a)
sky = over(sky, hexs("e8a8c0")[0], streaks((H, W), px, 18, 3, y=(4, 60), width=(0.8, 3)) * 0.5)
sun, w = s.group("sun"), s.group("warm")
amb = s.c[..., :3] - sun - w


def look(k):
    return over(
        sky,
        s.fog(s.grade(amb * 1.0 + sun * 1.1 + w * k, 1.0, 1.22), 130, 560, ("8c78bc", "7c84cc", "5c78c0"), (30, 85)),
        s.a,
    )


s.finish(look(1), look(0.6))
