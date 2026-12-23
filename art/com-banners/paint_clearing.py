from finish import *

s = Shot("clearing")
H, W, px = s.H, s.W, s.px
sky = ramp(s.yy / 92, hexs("3b4a9a", "6a68b8", "b47eb8", "ec989c", "ffc096"))
l, a = cumulus(
    (H, W), px, [(300, 98, 300, 96), (120, 98, 200, 70), (480, 98, 190, 52), (560, 100, 120, 30)], (-0.55, -0.6, 0.5), 4
)
sky = over(sky, ramp(posterize(l, 7), hexs("7a62ac", "a876b2", "d488a6", "f0a094", "ffc294", "ffdcb0", "fff0d2")), a)
l, a = cumulus((H, W), px, [(745, 102, 260, 104), (900, 102, 220, 82), (650, 102, 110, 34)], (-0.65, -0.5, 0.5), 9)
sky = over(sky, ramp(posterize(l, 7), hexs("3a5ea8", "5484c8", "7fb0e2", "b4d6f0", "e6e4ea", "ffecd0", "fff8e8")), a)
sky = over(sky, hexs("fff0e4")[0], streaks((H, W), px, 18, 3, y=(5, 70), width=(0.6, 2.4)) * 0.75)
sun, w = s.group("sun"), s.group("warm")
amb = s.c[..., :3] - sun - w


def look(k):
    return over(
        sky,
        s.fog(s.grade(amb * 0.95 + sun * 1.15 + w * k, 1.0, 1.26), 105, 480, ("a48cc6", "8f9dd8", "6f8fd0"), (30, 90)),
        s.a,
    )


s.finish(look(1), look(0.6))
