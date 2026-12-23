import sys, time, json
from bl import *
import os

OUT = os.getcwd() + "/"


class Parts:
    """Boxes, cylinders and so on gathered in one mesh."""

    def __init__(s, mats):
        s.m = mats
        s.V = []
        s.F = []
        s.M = []
        s.T = []
        s.n = 0
        s.r = np.random.default_rng(3)

    def add(s, v, f, m, t=None):
        v = np.asarray(v, float)
        f = np.asarray(f)
        f = np.concatenate([f, f[:, 2:3]], 1) if f.shape[1] == 3 else f
        s.V.append(v)
        s.F.append(f + s.n)
        s.M.append(np.full(len(f), m))
        s.T.append(np.full(len(v), s.r.uniform(-1, 1)) if t is None else t)
        s.n += len(v)

    def box(s, c, d, m, rz=0, rx=0, ry=0, jit=0):
        v = np.array([[x, y, z] for x in (-0.5, 0.5) for y in (-0.5, 0.5) for z in (-0.5, 0.5)]) * d
        v += s.r.normal(0, 1, v.shape) * jit
        for a, (i, j) in ((rx, (1, 2)), (ry, (2, 0)), (rz, (0, 1))):
            if a:
                ca, sa = math.cos(a), math.sin(a)
                p = v[:, i] * ca - v[:, j] * sa
                q = v[:, i] * sa + v[:, j] * ca
                v[:, i] = p
                v[:, j] = q
        s.add(v + np.array(c), [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]], m)

    def tube(s, p, q, r0, m, r1=None, k=10):
        p = np.array(p, float)
        q = np.array(q, float)
        d = (q - p) / np.linalg.norm(q - p)
        a = np.cross(d, [0, 0, 1.0] if abs(d[2]) < 0.9 else [1.0, 0, 0])
        a /= np.linalg.norm(a)
        b = np.cross(d, a)
        r1 = r0 if r1 is None else r1
        t = np.linspace(0, 2 * np.pi, k, endpoint=False)
        c = np.cos(t)[:, None] * a + np.sin(t)[:, None] * b
        v = np.concatenate([p + c * r0, q + c * r1, [p], [q]])
        i = np.arange(k)
        j = (i + 1) % k
        s.add(
            v,
            np.concatenate(
                [
                    np.stack([i, j, j + k, i + k], 1),
                    np.stack([j, i, np.full(k, 2 * k), np.full(k, 2 * k)], 1),
                    np.stack([i + k, j + k, np.full(k, 2 * k + 1), np.full(k, 2 * k + 1)], 1),
                ]
            ),
            m,
        )

    def ball(s, c, d, m, rough=0, sub=2):
        v, f = ico(sub)
        s.add(v * (1 + rough * s.r.normal(size=(len(v), 1))) * np.array(d) + np.array(c), f, m)

    def slab(s, o, u, w, thick, m, n=(26, 18), seed=1, rough=0.35):
        """Snow lying on the parallelogram from [o] along [u] and [w]."""
        o, u, w = (np.array(x, float) for x in (o, u, w))
        N = np.cross(u, w)
        N /= np.linalg.norm(N)
        N = N if N[2] > 0 else -N
        a, b = np.meshgrid(np.linspace(0, 1, n[0]), np.linspace(0, 1, n[1]))
        lu, lw = np.linalg.norm(u), np.linalg.norm(w)
        e = np.minimum(np.minimum(a, 1 - a) * lu, np.minimum(b, 1 - b) * lw) / thick
        h = np.sqrt(np.clip(e * 1.6, 0, 1)) * (
            1 + rough * fbm(a * lu * 1.4 / thick * 0.25 + seed, b * lw * 1.4 / thick * 0.25, seed, 4)
        )
        wob = 0.35 * thick * fbm(a * lu * 1.1 + seed * 3, b * lw * 1.1, seed + 4, 3)
        P = o + a[..., None] * u + b[..., None] * w + N * (h * thick)[..., None] + (w / lw) * wob[..., None]
        i = np.arange(a.size).reshape(a.shape)
        s.add(
            P.reshape(-1, 3),
            np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4),
            m,
            np.zeros(a.size),
        )

    def spray(s, c, L, m, seed_dir=None, n=1, w=0.2):
        for _ in range(n):
            d = s.r.normal(size=3) if seed_dir is None else np.array(seed_dir) + s.r.normal(0, 0.5, 3)
            d /= np.linalg.norm(d)
            a = np.cross(d, s.r.normal(size=3))
            a /= np.linalg.norm(a)
            l = L * s.r.uniform(0.6, 1.2)
            c0 = np.array(c)
            s.add([c0, c0 + d * l * 0.5 + a * l * w, c0 + d * l, c0 + d * l * 0.5 - a * l * w], [[0, 1, 2, 3]], m)

    def done(s, name, smoothed=False):
        return mesh(
            name,
            np.concatenate(s.V),
            np.concatenate(s.F),
            s.m,
            np.concatenate(s.M),
            smoothed,
            {"tone": np.concatenate(s.T)},
        )


class Set:
    def __init__(s, height, horizon, hfov=60, snow=(0.80, 0.85, 0.95), needles=(0.105, 0.115, 0.05), seed=5):
        s.a = sys.argv
        s.PX = float(s.a[1]) if len(s.a) > 1 else 1.5
        s.SP = int(s.a[2]) if len(s.a) > 2 else 32
        s.t = time.time()
        s.sc = reset()
        s.r = np.random.default_rng(seed)
        s.v = View(height, hfov, horizon)
        s.args = (height, hfov, horizon)
        s.points = []
        s.nd = diffuse("needles", needles, tone=0.5)
        s.tr = diffuse("trunk", (0.22, 0.09, 0.05), tone=0.4)
        s.sn = diffuse("snow", snow)
        s.far = diffuse("far", (0.05, 0.075, 0.08), tone=0.4)
        m = [s.nd, s.tr, s.sn]
        s.needles = needles
        s.grow(m)
        s.rc = capped("rock", (0.07, 0.07, 0.1), snow, 0.5, 0.65, 0.8, 0.4)
        s.pk = capped("peaks", (0.13, 0.14, 0.2), (0.86, 0.86, 0.93), 0.52, 0.72, 0.012, 0.35)
        s.fire = diffuse("window", (1, 0.6, 0.2), emit=(1, 0.52, 0.16), strength=5)
        s.iron = diffuse("iron", (0.012, 0.012, 0.02))
        s.wood = diffuse("wood", (0.20, 0.095, 0.05), tone=0.35)
        s.dark = diffuse("darkwood", (0.07, 0.035, 0.028), tone=0.3)
        s.stone = diffuse("stone", (0.14, 0.13, 0.16), tone=0.4)

    def grow(s, m):
        s.firs = [
            conifer(10 + i, m, spread=a, snow=w, mound=q, bare=b, levels=l, dead=d)
            for i, (a, w, q, b, l, d) in enumerate(
                [
                    (0.25, 0.22, 0.12, 0.16, 17, 4),
                    (0.21, 0.16, 0.05, 0.22, 18, 6),
                    (0.27, 0.34, 0.2, 0.07, 16, 0),
                    (0.23, 0.1, 0, 0.34, 13, 9),
                ]
            )
        ]
        s.white = [
            conifer(20 + i, m, spread=a, snow=0.8, mound=0.4, bare=b, levels=l)
            for i, (a, b, l) in enumerate([(0.27, 0.08, 16), (0.24, 0.12, 17)])
        ]
        s.small = [
            conifer(30 + i, m, spread=0.26, snow=0.85, mound=0.35, bare=0.04, levels=12, fine=0.7) for i in range(3)
        ]
        s.farm = [
            conifer(40 + i, [s.far, s.tr, s.sn], spread=0.21, snow=0.3, bare=0.05, levels=13, fine=0.45)
            for i in range(4)
        ]

    def land(s, V, ds, mat=None):
        s.V = V
        ground_by_view("ground", s.v, V, mat or s.sn, ds)

    def gz(s, u, d):
        return float(s.v.z(s.V(np.array([[float(u)]]), np.array([[float(d)]])), d)[0, 0])

    def at(s, u, d, up=0):
        return (s.v.x(u, d), d, s.gz(u, d) + up)

    def tree(s, me, u, d, hu, turn=0):
        h = s.v.size(hu, d)
        obj(me, s.at(u, d, -h * 0.012), (0, 0, turn), h / 10)

    def wood_far(s, n, near, deep, sizes=(26, 48), skip=None, u=(-20, 1060)):
        for k in range(n):
            d = near + deep * s.r.random() ** 1.3
            x = s.r.uniform(*u)
            if skip and skip(x, d):
                continue
            s.tree(s.farm[k % 4], x, d, s.r.uniform(*sizes) * 150 / (d + 50), k)

    def shrubs(s, n, ranges, d=(36, 95), h=(16, 44)):
        for k in range(n):
            a = ranges[k % len(ranges)]
            q = s.r.uniform(*d)
            s.tree(s.small[k % 3], s.r.uniform(*a), q, s.r.uniform(*h) * 60 / q, k)

    def rocks(s, l):
        for k, (u, d, z) in enumerate(l):
            obj(rock(k + 1, s.rc), s.at(u, d), (0, 0, k * 1.3), z)

    def mark(s, p, kind=0, behind=False):
        s.points.append(
            [round(p[0] / p[1] / s.v.k + W / 2, 1), round(s.v.hz - (p[2] - s.v.h) / p[1] / s.v.k, 1), kind, int(behind)]
        )

    def shoot(s, name, groups=("sun", "warm"), bounces=4):
        json.dump(s.points, open(OUT + name + ".json", "w"))
        camera(s.sc, *s.args)
        render(s.sc, OUT + name + ".exr", s.PX, s.SP, groups, bounces)
        print(name, "done", round(time.time() - s.t, 1))


def house(s, w=5, d=4, h=2.6, rise=2.2, wall=None, seed=1, chimney=True, beams=True, floors=1, lit=0.8):
    """A timbered house, its front towards us (−y); gable to the front."""
    wall = wall or diffuse("wall%d" % seed, (0.42, 0.30, 0.22), tone=0.1)
    r = np.random.default_rng(seed)
    p = Parts([wall, s.dark, s.sn, s.fire, s.stone, s.wood])
    H = h * floors
    p.box((0, 0, H / 2), (w, d, H), 0)
    y = -d / 2
    p.add(
        [[-w / 2, y, H], [w / 2, y, H], [0, y, H + rise], [-w / 2, -y, H], [w / 2, -y, H], [0, -y, H + rise]],
        [[0, 1, 2, 2], [3, 5, 4, 4]],
        0,
    )
    if beams:
        for x in np.linspace(-w / 2, w / 2, 5):
            p.box((x, y - 0.03, H / 2), (0.16, 0.12, H), 1)
        for z in [0.08] + [h * (f + 1) for f in range(floors)]:
            p.box((0, y - 0.03, z), (w + 0.1, 0.13, 0.17), 1)
        p.box((0, y - 0.03, H + rise * 0.45), (w * 0.52, 0.12, 0.14), 1)
        p.box((0, y - 0.03, H + rise * 0.5), (0.14, 0.12, rise * 0.95), 1)
        for sx in (-1, 1):
            p.box((sx * w * 0.37, y - 0.04, h * 0.5), (0.12, 0.1, h * 0.95), 1, ry=sx * 0.5)
    for f in range(floors):
        for k, x in enumerate((-w * 0.25, w * 0.25) if w < 6 else (-w * 0.34, 0, w * 0.34)):
            if f == 0 and k == 1:
                p.box((x, y - 0.06, h * 0.4), (w * 0.17, 0.08, h * 0.76), 5)
                continue
            on = r.random() < lit
            p.box((x, y - 0.05, h * (f + 0.55)), (w * 0.19, 0.08, h * 0.42), 3 if on else 1)
            p.box((x, y - 0.1, h * (f + 0.55)), (0.06, 0.05, h * 0.42), 1)
            p.box((x, y - 0.1, h * (f + 0.55)), (w * 0.19, 0.05, 0.06), 1)
            p.slab(
                (x - w * 0.12, y - 0.22, h * (f + 0.55) - h * 0.21),
                (w * 0.24, 0, 0),
                (0, 0.2, 0),
                0.09,
                2,
                (8, 4),
                seed,
            )
    p.box((0, y - 0.05, H + rise * 0.3), (w * 0.14, 0.08, rise * 0.3), 3)
    p.box((0, y - 0.1, H + rise * 0.3), (0.05, 0.05, rise * 0.3), 1)
    o = 0.45
    k = o / w * 2 * rise
    for sx in (-1, 1):
        a = np.array([sx * (w / 2 + o), y - o, H - k])
        b = np.array([0, y - o, H + rise + 0.05])
        p.add(
            [
                a,
                b,
                b + [0, d + 2 * o, 0],
                a + [0, d + 2 * o, 0],
                a + [0, 0, -0.16],
                b + [0, 0, -0.16],
                b + [0, d + 2 * o, -0.16],
                a + [0, d + 2 * o, -0.16],
            ],
            [[0, 1, 2, 3], [4, 5, 1, 0], [7, 6, 5, 4], [3, 2, 6, 7]],
            1,
        )
        p.slab(a, (0, d + 2 * o, 0), (b - a) * 1.02, 0.42, 2, (20, 18), seed + sx, 0.45)
    if chimney:
        p.box((w * 0.26, 0.3, H + rise * 0.85), (0.6, 0.6, rise * 1.1), 4)
        p.slab((w * 0.26 - 0.36, -0.06, H + rise * 1.4), (0.72, 0, 0), (0, 0.72, 0), 0.2, 2, (8, 8), seed)
    return p.done("house%d" % seed)


def lantern(s):
    p = Parts([s.iron, s.fire])
    for k in range(7):
        a = k / 7 * 2 * np.pi
        p.tube((0.17 * np.cos(a), 0.17 * np.sin(a), 0), (0.15 * np.cos(a), 0.15 * np.sin(a), 0.62), 0.014, 0, k=5)
    for z in (0.02, 0.62):
        for k in range(12):
            a, b = k / 12 * 2 * np.pi, (k + 1) / 12 * 2 * np.pi
            p.tube((0.17 * np.cos(a), 0.17 * np.sin(a), z), (0.17 * np.cos(b), 0.17 * np.sin(b), z), 0.018, 0, k=5)
    p.ball((0, 0, 0.2), (0.075, 0.075, 0.2), 1)
    return p.done("lantern")
