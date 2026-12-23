import sys, cv2, json
from bl import load
from sky import *
from brush import paint


class Shot:
    def __init__(s, name):
        s.name = name
        s.d = load(name + ".exr")
        s.c = s.d["ViewLayer.Combined"]
        s.a = s.c[..., 3]
        s.H, s.W = s.a.shape
        s.px = s.H / 150
        s.z = s.d["ViewLayer.Depth.Z"]
        s.yy, s.xx = np.mgrid[0 : s.H, 0 : s.W] / s.px
        s.A = np.maximum(s.a, 1e-3)[..., None]

    def group(s, n):
        k = [k for k in s.d if n in k and "ombined" in k][0]
        return s.d[k][..., :3]

    def grade(s, lin, k=1.0, sat=1.2, navy="1a2f66", cold=0.22, lim=0.42):
        f = filmic(lin / s.A, k)
        g = f @ np.array([0.3, 0.59, 0.11], np.float32)
        f = g[..., None] + (f - g[..., None]) * sat
        sh = (1 - smooth(0, lim, g))[..., None] * cold
        return f * (1 - sh) + hexs(navy)[0] * sh

    def fog(s, f, near, dist, cols, at=(30, 90), most=0.9, peaks=0.35):
        q = np.clip(1 - np.exp(-np.clip(s.z - near, 0, None) / dist), 0, most) * (1 - peaks * smooth(1500, 4000, s.z))
        return over(f, ramp(np.clip((s.yy - at[0]) / (at[1] - at[0]), 0, 1), hexs(*cols)), q)

    def finish(
        s,
        full,
        low,
        slope=0.16,
        sky=-0.3,
        fs=0.85,
        rough=1.2,
        jit=0.04,
        radii=(20, 11, 6.5, 3.8, 2.3, 1.4),
        T=(0, 0.03, 0.035, 0.05, 0.075, 0.11),
        flow=None,
        out=None,
    ):
        """[full] with the lights up, [low] with them down; both painted by the same hand."""
        fl = flow if flow is not None else np.where(s.z < 1e4, np.where(s.xx < 560, slope, -slope), sky)
        k = s.px / 3
        o = paint(
            np.concatenate([low, full], -1),
            tuple(max(0.8, q * k) for q in radii),
            (9, 9, 8, 7, 5, 4),
            T,
            (fl.astype(np.float32), np.full((s.H, s.W), fs, np.float32)),
            jit=jit,
            rough=rough,
        )
        n = out or s.name
        save(n + "_a.png", o[..., :3])
        save(n + "_b.png", o[..., 3:])
        return o
