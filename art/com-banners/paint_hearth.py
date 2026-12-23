from finish import *

s = Shot("hearth")
fire, w, sun = s.group("fire"), s.group("warm"), s.group("sun")
amb = s.c[..., :3] - fire - w - sun


def look(k, j):
    return s.grade(amb * 1.1 + sun * 1.5 + w * 1.5 * j + fire * k, 1.25, 1.12, "2a1744", 0.30, 0.36)


s.a[:] = 1
fl = np.where(s.yy > 122, 0, np.pi * 0).astype(np.float32)
s.finish(look(1, 1), look(0.55, 0.85), flow=fl, fs=0.6, jit=0.045, rough=1.2)
