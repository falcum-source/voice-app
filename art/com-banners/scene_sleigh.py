from kit import *
import math

N = 16
FW, FH = 42, 38
PXS = 3.0
which = sys.argv[1]
sc = reset()
fur = diffuse("fur", (0.17, 0.085, 0.045))
pale = diffuse("pale", (0.55, 0.42, 0.30))
dark = diffuse("d", (0.03, 0.02, 0.02))
red = diffuse("red", (0.62, 0.02, 0.02))
gold = diffuse("gold", (0.9, 0.5, 0.1))
nose = diffuse("nose", (1, 0.1, 0.05), emit=(1, 0.06, 0.03), strength=4)
white = diffuse("white", (0.85, 0.82, 0.8))
skin = diffuse("skin", (0.7, 0.36, 0.24))
sack = diffuse("sack", (0.28, 0.15, 0.07))
blue = diffuse("blue", (0.06, 0.14, 0.45))
green = diffuse("green", (0.04, 0.22, 0.10))
black = diffuse("black", (0.02, 0.02, 0.03))
sun((0.72, 0.82, 1), 5.5, 200, 38, 4)
sun((0.55, 0.65, 1), 1.1, -20, 25, 10)
world((0.12, 0.18, 0.42), (0.20, 0.22, 0.42), 0.9)
lamp((1, 0.6, 0.25), 26, (-2.2, -1.6, 0.2), 0.3)
c = bpy.data.cameras.new("c")
o = bpy.data.objects.new("c", c)
sc.collection.objects.link(o)
c.type = "ORTHO"
o.rotation_euler = (math.pi / 2, 0, 0)
sc.camera = o


def shoot(path, w, h, scale):
    c.ortho_scale = scale
    r = sc.render
    r.resolution_x = int(w * PXS * 2)
    r.resolution_y = int(h * PXS * 2)
    r.film_transparent = True
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.view_settings.view_transform = "Raw"
    im = r.image_settings
    try:
        im.media_type = "IMAGE"
    except Exception:
        pass
    im.file_format = "OPEN_EXR"
    im.color_mode = "RGBA"
    im.color_depth = "32"
    r.filepath = path
    bpy.ops.render.render(write_still=True)


if which == "deer":
    for f in range(N):
        t = f / N * 2 * np.pi
        p = Parts([fur, pale, dark, red, gold, nose])
        pit = 0.10 * math.sin(t + 0.6)

        def R(x, z):
            return (x * math.cos(pit) - z * math.sin(pit), x * math.sin(pit) + z * math.cos(pit))

        def P(x, y, z):
            a, b = R(x, z)
            return np.array([a, y, b])

        def ball(x, y, z, d, m):
            p.ball(P(x, y, z), d, m, 0, 3)

        ball(0, 0, 0, (0.56, 0.21, 0.25), 0)
        ball(0.34, 0, 0.05, (0.27, 0.2, 0.27), 0)
        ball(-0.40, 0, 0.03, (0.27, 0.21, 0.26), 0)
        ball(-0.68, 0, 0.14, (0.12, 0.06, 0.08), 1)

        def leg(x, y, z, a, k, up, lo):
            # up from the straight down by [a], bent at the knee by [k]
            q = P(x, y, z)
            m = q + np.array([math.sin(a) * up, 0, -math.cos(a) * up])
            e = m + np.array([math.sin(a + k) * lo, 0, -math.cos(a + k) * lo])
            p.tube(q, m, 0.085, 0, 0.05, 9)
            p.ball(m, (0.052, 0.05, 0.052), 0)
            p.tube(m, e, 0.045, 0, 0.03, 8)
            p.ball(e, (0.045, 0.035, 0.04), 2)

        for y, h in ((0.1, 0), (-0.1, 0.45)):
            a = 0.55 + 0.85 * math.sin(t + h)
            leg(0.36, y, -0.12, a, -0.25 - 1.1 * max(0, math.cos(t + h)), 0.44, 0.46)
            b = -0.45 + 0.80 * math.sin(t + h + 2.7)
            leg(-0.42, y, -0.08, b, -0.15 - 0.75 * max(0, -math.cos(t + h + 2.7)), 0.46, 0.50)
        n = P(0.40, 0, 0.16)
        hd = P(0.86, 0, 0.62) + np.array([0, 0, 0.03 * math.sin(t + 1)])
        p.tube(n, hd, 0.17, 0, 0.10, 12)
        p.ball(hd + [0.08, 0, 0.01], (0.17, 0.09, 0.10), 0, 0, 3)
        p.ball(hd + [0.22, 0, -0.04], (0.09, 0.06, 0.062), 1, 0, 3)
        p.ball(hd + [0.31, 0, -0.03], (0.035, 0.035, 0.03), 2)
        p.ball(hd + [0.13, -0.085, 0.045], (0.018, 0.012, 0.02), 2)
        for y in (-1, 1):
            p.ball(hd + [-0.06, y * 0.13, 0.07], (0.05, 0.10, 0.04), 0)
            q = hd + [-0.01, y * 0.05, 0.09]
            r1 = q + [-0.16, y * 0.10, 0.26]
            r2 = r1 + [0.02, y * 0.08, 0.30]
            p.tube(q, r1, 0.022, 1, 0.02, 7)
            p.tube(r1, r2, 0.02, 1, 0.009, 7)
            for a0, b0, e, d in (
                (q, r1, 0.4, (0.17, 0.05, 0.12)),
                (r1, r2, 0.15, (0.18, 0.04, 0.12)),
                (r1, r2, 0.6, (0.14, 0.03, 0.12)),
                (r1, r2, 0.1, (-0.14, 0.03, 0.10)),
            ):
                g = a0 + (b0 - a0) * e
                p.tube(g, g + np.array([d[0], y * d[1], d[2]]), 0.015, 1, 0.006, 6)
        for k in range(16):
            a = k / 16 * 2 * np.pi
            b = a + 2 * np.pi / 16
            p.tube(
                P(0.17 + 0.02, 0.225 * math.cos(a), 0.02 + 0.275 * math.sin(a)),
                P(0.17 + 0.02, 0.225 * math.cos(b), 0.02 + 0.275 * math.sin(b)),
                0.022,
                3,
                k=6,
            )
        for k in range(12):
            a = k / 12 * 2 * np.pi
            b = a + 2 * np.pi / 12
            p.tube(
                P(0.50 + 0.06 * math.sin(a), 0.17 * math.cos(a), 0.28 + 0.18 * math.sin(a)),
                P(0.50 + 0.06 * math.sin(b), 0.17 * math.cos(b), 0.28 + 0.18 * math.sin(b)),
                0.022,
                3,
                k=6,
            )
        p.ball(P(0.56, -0.15, 0.12), (0.05, 0.04, 0.05), 4)
        ob = obj(p.done("d", True))
        o.location = (0.08, -8, 0.12)
        shoot(OUT + f"deer{f:02d}.exr", FW, FH, 2.75)
        bpy.data.objects.remove(ob)
else:
    p = Parts([red, gold, white, skin, sack, blue, green, black])
    prof = [
        (-1.35, 1.05),
        (-1.42, 0.62),
        (-1.2, 0.25),
        (-0.75, 0.05),
        (0.4, 0.02),
        (0.95, 0.12),
        (1.28, 0.42),
        (1.34, 0.86),
        (1.12, 0.82),
        (1.0, 0.55),
        (0.72, 0.42),
        (0.2, 0.44),
        (-0.05, 0.62),
        (-0.35, 0.66),
        (-0.9, 0.72),
    ]
    n = len(prof)
    fr = [[x, -0.48, z] for x, z in prof]
    bk = [[x, 0.48, z] for x, z in prof]
    cen = [[-0.2, -0.50, 0.34], [-0.2, 0.5, 0.34]]
    F = (
        [[i, (i + 1) % n, 2 * n, 2 * n] for i in range(n)]
        + [[(i + 1) % n + n, i + n, 2 * n + 1, 2 * n + 1] for i in range(n)]
        + [[i, i + n, (i + 1) % n + n, (i + 1) % n] for i in range(n)]
    )
    p.add(fr + bk + cen, F, 0)
    for y in (-0.5, 0.5):
        for i in range(n):
            a, b = prof[i], prof[(i + 1) % n]
            p.tube((a[0], y, a[1]), (b[0], y, b[1]), 0.035, 1, k=8)
        run = [
            (-1.5, -0.32),
            (-1.0, -0.36),
            (0, -0.36),
            (1.0, -0.34),
            (1.45, -0.20),
            (1.66, 0.06),
            (1.60, 0.30),
            (1.42, 0.32),
        ]
        for a, b in zip(run, run[1:]):
            p.tube((a[0], y * 0.8, a[1]), (b[0], y * 0.8, b[1]), 0.035, 1, k=8)
        for x in (-0.8, 0, 0.75):
            p.tube((x, y * 0.8, -0.35), (x * 0.95, y * 0.85, 0.08), 0.028, 1, k=7)
    p.box((-0.12, -0.51, 0.33), (1.3, 0.02, 0.035), 1)
    p.box((-0.12, -0.51, 0.21), (1.0, 0.02, 0.025), 1)
    # Santa, the reins in his hands
    p.ball((0.12, 0, 0.92), (0.36, 0.34, 0.42), 0, 0, 3)
    p.ball((0.14, 0, 0.60), (0.38, 0.36, 0.12), 2, 0, 2)
    p.box((0.14, 0, 0.80), (0.76, 0.72, 0.08), 7)
    p.ball((0.20, 0, 1.42), (0.19, 0.18, 0.20), 3, 0, 3)
    p.ball((0.27, 0, 1.26), (0.20, 0.19, 0.24), 2, 0.03, 3)
    p.ball((0.40, -0.03, 1.42), (0.035, 0.035, 0.035), 3)
    p.ball((0.17, 0, 1.55), (0.23, 0.22, 0.075), 2, 0.02, 3)
    p.tube((0.16, 0, 1.56), (-0.02, 0, 1.86), 0.19, 0, 0.09, 14)
    p.tube((-0.02, 0, 1.86), (-0.26, 0, 1.80), 0.09, 0, 0.04, 10)
    p.ball((-0.30, 0, 1.77), (0.075, 0.075, 0.075), 2)
    for y in (-0.28, 0.24):
        p.tube((0.10, y, 1.12), (0.42, y * 1.1, 0.96), 0.115, 0, 0.10, 10)
        p.tube((0.42, y * 1.1, 0.96), (0.78, y * 0.7, 1.04), 0.10, 0, 0.085, 10)
        p.ball((0.80, y * 0.7, 1.05), (0.085, 0.08, 0.08), 7)
        p.tube((0.68, y * 0.8, 1.01), (0.74, y * 0.75, 1.03), 0.11, 2, 0.11, 10)
    p.ball((-0.66, 0.02, 1.02), (0.42, 0.40, 0.50), 4, 0.02, 3)
    p.tube((-0.60, 0.02, 1.40), (-0.54, 0.02, 1.62), 0.16, 4, 0.24, 12)
    for x, z, w, h, m, k in (
        (-0.86, 1.52, 0.26, 0.26, 5, 1),
        (-0.42, 1.62, 0.24, 0.30, 6, 0),
        (-0.62, 1.74, 0.22, 0.2, 2, 0),
        (-1.08, 1.30, 0.24, 0.24, 6, 1),
    ):
        p.box((x, -0.05, z), (w, w, h), m, ry=0.2)
        p.box((x, -0.05, z), (w * 0.2, w * 1.04, h * 1.03), k, ry=0.2)
    p.tube((1.22, -0.3, 0.86), (1.22, -0.3, 1.10), 0.02, 1, k=6)
    obj(p.done("sleigh", False))
    lamp((1, 0.55, 0.2), 40, (1.2, -1.0, 1.1), 0.1)
    o.location = (0.02, -8, 0.74)
    shoot(OUT + "sleigh.exr", 50, 42, 3.3)
