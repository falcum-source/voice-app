"""Spruces and pines that look grown: full crowns of drooping boughs round a dark heart, no two alike."""

from kit import *


def spruce(seed, mats, h=10, spread=0.2, bare=0.05, snow=0.0, full=1.0, fine=1.0, droop=0.55, lean=0.0, old=0.0):
    """[mats]: needles, trunk, snow. [spread]: how wide its foot is against its height; [bare]: how much of the trunk
    shows; [full]: how thick the boughs hang; [old]: how uneven it has grown."""
    r = np.random.default_rng(seed)
    V, F, M, T = [], [], [], []
    n = 0

    def add(v, f, m, t):
        nonlocal n
        V.append(v)
        F.append(f + n)
        M.append(np.full(len(f), m))
        T.append(t)
        n += len(v)

    # The trunk, down to its roots.
    k = 10
    zs = np.concatenate([[-0.06, 0, 0.012, 0.03], np.linspace(0.07, 0.99, 14)]) * h
    a = np.linspace(0, 2 * np.pi, k, endpoint=False)
    b0 = r.normal(0, 0.006 * h, 2)
    ring = lambda z: np.array([b0[0] * np.sin(z / h * 3) + lean * z, b0[1] * np.sin(z / h * 2.3)])
    wide = (
        lambda z: 0.0165
        * h
        * (1 - np.clip(z / h, 0, 1) * 0.95)
        * (1 + 0.9 * np.exp(-np.clip(z, 0, None) / (0.014 * h)))
    )
    tv = np.array(
        [[*(ring(z) + wide(z) * (1 + 0.12 * r.random()) * np.array([np.cos(b), np.sin(b)])), z] for z in zs for b in a]
    )
    i = np.arange(len(zs) * k).reshape(len(zs), k)
    add(
        tv,
        np.stack([i[:-1], np.roll(i[:-1], -1, 1), np.roll(i[1:], -1, 1), i[1:]], -1).reshape(-1, 4),
        1,
        r.uniform(-1, 1, len(tv)),
    )
    # How far the crown reaches at a height: widest a little above its foot, each side its own.
    ph = r.uniform(0, 6.28, 4)

    def reach(t, az):
        foot = 0.72 + 0.28 * smooth(0, 0.14, t)
        side = (
            1 + (0.09 + 0.16 * old) * np.sin(az * 2 + ph[0] + t * 5) + (0.06 + 0.12 * old) * np.sin(t * 23 + ph[1] + az)
        )
        return h * spread * ((1 - t) ** 0.8) * foot * side + 0.002 * h

    # The dark heart, so no sky shows through the crown.
    m, q = 26, 12
    th = np.linspace(0.0, 0.97, m)
    az = np.linspace(0, 2 * np.pi, q, endpoint=False)
    hv = []
    for t in th:
        z = h * (bare + (0.985 - bare) * t)
        for b in az:
            e = reach(t, b) * r.uniform(0.36, 0.56) * (1 - 0.55 * smooth(0.55, 0.95, t))
            hv.append([*(ring(z) + e * np.array([np.cos(b), np.sin(b)])), z - e * 0.35])
    j = np.arange(m * q).reshape(m, q)
    add(
        np.array(hv),
        np.stack([j[:-1], np.roll(j[:-1], -1, 1), np.roll(j[1:], -1, 1), j[1:]], -1).reshape(-1, 4),
        0,
        np.full(m * q, -1.5),
    )
    # Boughs: close together, each arching out and down with its tip lifted, hung with sprays on both sides.
    # They grow in rings, with a little air between one and the next.
    boughs = int(230 * full * (0.6 + 0.4 * fine))
    rings = int(21 + 4 * r.random())
    for b in range(boughs):
        t = ((b + r.random()) / boughs) ** 1.15
        t = np.clip(t + (np.round(t * rings) / rings - t) * 0.62, 0, 0.985)
        z = h * (bare + (0.985 - bare) * t)
        az = b * 2.39996 + r.uniform(-0.4, 0.4)
        L = reach(t, az) * r.uniform(0.72, 1.16) * (1 - (0.5 * old * r.random() ** 3))
        d = np.array([np.cos(az), np.sin(az)])
        c = np.array([-d[1], d[0]])
        rise = 0.9 * t**3 + 0.1
        fall = droop * (1.05 - 0.75 * t)
        o = ring(z)
        tone = r.uniform(-0.6, 0.6)
        white = r.random() < snow
        steps = max(3, int(L / (0.017 * h / fine)) + 1)
        for s in np.linspace(0.3, 1, steps):
            p = np.array([*(o + d * L * s), z + L * (rise * s - fall * s * s + 0.16 * s**5)])
            w = (0.34 * L + 0.02 * h * (1.1 - t)) * (1.05 - 0.72 * s)
            for side in (-1, 1, 0) if s > 0.93 else (-1, 1, -0.6, 0.6):
                ang = az + side * r.uniform(0.5, 1.15)
                e = np.array([np.cos(ang), np.sin(ang)])
                f = np.array([-e[1], e[0]])
                ln = (w if s <= 0.93 else 0.036 * h * (1.08 - t)) * r.uniform(0.7, 1.2)
                wd = max(0.0055 * h * (1.2 - t), ln * r.uniform(0.2, 0.3))
                hang = -(0.25 + 0.5 * r.random()) * (1 - 0.6 * t)
                g = p + np.array([0, 0, r.normal(0, 0.004 * h)])
                ps = np.array(
                    [
                        g,
                        [*(g[:2] + e * ln * 0.55 + f * wd), g[2] + hang * ln * 0.4 - wd * 0.45],
                        [*(g[:2] + e * ln), g[2] + hang * ln],
                        [*(g[:2] + e * ln * 0.55 - f * wd), g[2] + hang * ln * 0.4 - wd * 0.45],
                    ]
                )
                tt = tone + 0.5 * (s - 0.6) + r.uniform(-0.35, 0.35)
                add(ps, np.array([[0, 1, 2, 3]]), 0, np.array([tt - 0.3, tt, tt + 0.35, tt]))
                if white and s > 0.35 and r.random() < 0.85:
                    q2 = ps + np.array([0, 0, 0.0065 * h])
                    cc = q2.mean(0)
                    add(cc + (q2 - cc) * np.array([1.0, 1.0, 0.75]), np.array([[0, 1, 2, 3]]), 2, np.zeros(4))
    # Its leader, and the short shoots round it.
    for b in range(16):
        ang = b * 2.4
        e = np.array([np.cos(ang), np.sin(ang)])
        f = np.array([-e[1], e[0]])
        z = h * (0.925 + 0.0045 * b)
        g = np.array([*ring(z), z])
        ln = 0.03 * h * (1.05 - b / 17)
        q = [
            g,
            [*(g[:2] + e * ln * 0.55 + f * ln * 0.2), z + ln * 0.2],
            [*(g[:2] + e * ln), z + ln * 0.5],
            [*(g[:2] + e * ln * 0.55 - f * ln * 0.2), z + ln * 0.2],
        ]
        add(np.array(q), np.array([[0, 1, 2, 3]]), 0, np.full(4, 0.2))
    for ang in (0, 1.05, 2.1):
        e = np.array([np.cos(ang), np.sin(ang)]) * 0.0042 * h
        g = ring(h)
        q = [[*(g - e), 0.95 * h], [*(g + e), 0.95 * h], [*(g + e * 0.3), 1.03 * h], [*(g - e * 0.3), 1.03 * h]]
        add(np.array(q), np.array([[0, 1, 2, 3]]), 0, np.full(4, 0.2))
    return mesh(
        f"spruce{seed}",
        np.concatenate(V),
        np.concatenate(F),
        mats,
        np.concatenate(M),
        attrs={"tone": np.concatenate(T)},
    )


def earth(name, rock, rock2, top, top2, lo=0.55, hi=0.75, scale=1.0, amp=0.3, tall=0.35):
    """Bare rock in two colours, streaked down its face, with [top] and [top2] growing or lying where it's flat."""
    m, nt = node_mat(name)
    N, L = nt.nodes, nt.links
    out, b = N.new("ShaderNodeOutputMaterial"), N.new("ShaderNodeBsdfPrincipled")
    b.inputs["Roughness"].default_value = 1
    b.inputs["Specular IOR Level"].default_value = 0
    L.new(b.outputs[0], out.inputs[0])
    g = N.new("ShaderNodeNewGeometry")

    def noise(sc, stretch):
        q = N.new("ShaderNodeVectorMath")
        q.operation = "MULTIPLY"
        q.inputs[1].default_value = (1, 1, stretch)
        L.new(g.outputs["Position"], q.inputs[0])
        t = N.new("ShaderNodeTexNoise")
        t.inputs["Scale"].default_value = sc
        t.inputs["Detail"].default_value = 6
        L.new(q.outputs[0], t.inputs["Vector"])
        r = N.new("ShaderNodeMapRange")
        r.inputs["From Min"].default_value = 0.36
        r.inputs["From Max"].default_value = 0.64
        L.new(t.outputs[0], r.inputs[0])
        return r.outputs[0]

    def mix(f, p, q):
        x = N.new("ShaderNodeMix")
        x.data_type = "RGBA"
        c = [i for i in x.inputs if i.type == "RGBA"]
        for i, v in zip(c, (p, q)):
            if isinstance(v, tuple):
                i.default_value = (*v, 1)
            else:
                L.new(v, i)
        L.new(f, x.inputs[0])
        return [o for o in x.outputs if o.type == "RGBA"][0]

    s = N.new("ShaderNodeSeparateXYZ")
    L.new(g.outputs["Normal"], s.inputs[0])
    a = N.new("ShaderNodeMath")
    a.operation = "MULTIPLY_ADD"
    a.inputs[1].default_value = amp
    L.new(noise(scale * 2, 1), a.inputs[0])
    L.new(s.outputs[2], a.inputs[2])
    r = N.new("ShaderNodeMapRange")
    r.inputs["From Min"].default_value = lo + amp * 0.5
    r.inputs["From Max"].default_value = hi + amp * 0.5
    L.new(a.outputs[0], r.inputs[0])
    L.new(
        mix(r.outputs[0], mix(noise(scale, tall), rock, rock2), mix(noise(scale * 0.7, 1), top, top2)),
        b.inputs["Base Color"],
    )
    return m


def picture(name, image, strength=1.0):
    """What [image] (rows from the top, linear) shows, giving its light and hiding nothing behind it."""
    m, nt = node_mat(name)
    N, L = nt.nodes, nt.links
    h, w = image.shape[:2]
    im = bpy.data.images.new(name, w, h, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    im.pixels.foreach_set(np.concatenate([image, np.ones((h, w, 1))], -1)[::-1].astype(np.float32).ravel())
    t = N.new("ShaderNodeTexImage")
    t.image = im
    t.extension = "CLIP"
    e, c = N.new("ShaderNodeEmission"), N.new("ShaderNodeBsdfTransparent")
    e.inputs[1].default_value = strength
    a, o = N.new("ShaderNodeAddShader"), N.new("ShaderNodeOutputMaterial")
    L.new(t.outputs[0], e.inputs[0])
    L.new(e.outputs[0], a.inputs[0])
    L.new(c.outputs[0], a.inputs[1])
    L.new(a.outputs[0], o.inputs[0])
    return m


class Grove(Set):
    """A [Set] where the spruces grow, [snowy] of their boughs white. Its ground is laid in heights, not by eye."""

    def __init__(s, height, hz, needles=(0.075, 0.115, 0.05), far=(0.05, 0.085, 0.07), snowy=0.0, **k):
        s.snowy, s.farther = snowy, far
        super().__init__(height, 1 - hz / 150, needles=needles, **k)

    def grow(s, m):
        w = s.snowy
        s.far = diffuse("far", s.farther, tone=0.5)
        s.nd = diffuse("needles2", s.needles, tone=0.6)
        m = [s.nd, *m[1:]]
        s.firs = [
            spruce(100 + i, m, spread=a, bare=b, snow=min(1, w * q), old=o)
            for i, (a, b, q, o) in enumerate(
                [
                    (0.2, 0.05, 1, 0.2),
                    (0.235, 0.03, 1.3, 0),
                    (0.175, 0.09, 0.8, 0.3),
                    (0.21, 0.12, 0.9, 1),
                    (0.25, 0.02, 1.1, 0.4),
                ]
            )
        ]
        s.white = s.firs
        s.small = [
            spruce(130 + i, m, spread=0.25, bare=0.01, snow=min(1, w * 1.3), fine=0.7, full=0.7) for i in range(3)
        ]
        s.farm = [
            spruce(140 + i, [s.far, s.tr, s.sn], spread=0.18 + 0.02 * i, bare=0.02, snow=w * 0.7, fine=0.5, full=0.6)
            for i in range(4)
        ]

    def lay(s, Z, ds, mat=None):
        """The ground is [Z](x, y) high."""
        s.land(lambda u, d: s.v.hz + (s.v.h - Z(s.v.x(u, d), d)) / (s.v.k * d), ds, mat)

    def put(s, me, u, d, z, size=1, turn=0):
        return obj(me, (s.v.x(u, d), d, z), (0, 0, turn), size)


def tufts(mat, count=5, blades=26, high=0.3, wide=0.22):
    """Tufts of grass."""
    r = np.random.default_rng(4)
    out = []
    for k in range(count):
        V, F, T = [], [], []
        for b in range(blades):
            a = r.uniform(0, 6.28)
            o = np.array([*(np.array([np.cos(a), np.sin(a)]) * wide * r.random() ** 0.7), 0])
            l = high * r.uniform(0.5, 1.2)
            t = np.array([np.cos(a), np.sin(a), 0]) * l * r.uniform(0.1, 0.6)
            c = r.uniform(0, 3.14)
            w = np.array([np.cos(c), np.sin(c), 0]) * high * 0.045
            n = len(V)
            V += [
                o - w,
                o + w,
                o + t * 0.4 + w * 0.8 + [0, 0, l * 0.6],
                o + t + [0, 0, l],
                o + t * 0.4 - w * 0.8 + [0, 0, l * 0.6],
            ]
            F += [[n, n + 1, n + 2, n + 4], [n + 4, n + 2, n + 3, n + 3]]
            T += [-0.6, -0.6, 0.2, 0.9, 0.2]
        out.append(mesh(f"tuft{k}", V, F, [mat], attrs={"tone": T}))
    return out
