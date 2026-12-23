import bpy, numpy as np, math, os, OpenEXR
from noise import fbm, ridged, smooth, perlin

W, H = 1040, 150


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    return sc


def mesh(name, v, f, mats=(), mi=None, smoothed=False, attrs=None):
    v = np.asarray(v, np.float32)
    f = np.asarray(f, np.int32)
    me = bpy.data.meshes.new(name)
    tri = (f[:, 2] == f[:, 3]) if f.shape[1] == 4 else np.ones(len(f), bool)
    cnt = np.where(tri, 3, 4).astype(np.int32)
    keep = np.ones(f.shape, bool)
    if f.shape[1] == 4:
        keep[tri, 3] = False
    li = f[keep]
    me.vertices.add(len(v))
    me.vertices.foreach_set("co", v.ravel())
    me.loops.add(len(li))
    me.loops.foreach_set("vertex_index", li)
    me.polygons.add(len(f))
    me.polygons.foreach_set("loop_start", np.concatenate([[0], np.cumsum(cnt)[:-1]]).astype(np.int32))
    if mi is not None:
        me.polygons.foreach_set("material_index", np.asarray(mi, np.int32))
    for m in mats:
        me.materials.append(m)
    if attrs:
        for k, a in attrs.items():
            at = me.attributes.new(k, "FLOAT", "POINT")
            at.data.foreach_set("value", np.asarray(a, np.float32))
    me.update()
    me.validate()
    if smoothed:
        me.polygons.foreach_set("use_smooth", np.ones(len(me.polygons), bool))
    return me


def obj(me, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), name=None):
    o = bpy.data.objects.new(name or me.name, me)
    o.location = loc
    o.rotation_euler = rot
    o.scale = (scale,) * 3 if np.isscalar(scale) else scale
    bpy.context.scene.collection.objects.link(o)
    return o


def node_mat(name):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    return m, nt


def diffuse(name, col, rough=1, tone=0.0, emit=None, strength=0, gloss=0):
    """[tone]: how much each point's 'tone' (−1..1) shifts it."""
    m, nt = node_mat(name)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    b = nt.nodes.new("ShaderNodeBsdfPrincipled")
    b.inputs["Roughness"].default_value = 1 - gloss * 0.8 if gloss else 1
    b.inputs["Specular IOR Level"].default_value = 0.5 if gloss else 0
    b.inputs["Base Color"].default_value = (*col, 1)
    nt.links.new(b.outputs[0], out.inputs[0])
    if tone:
        a = nt.nodes.new("ShaderNodeAttribute")
        a.attribute_name = "tone"
        mu = nt.nodes.new("ShaderNodeMath")
        mu.operation = "MULTIPLY_ADD"
        mu.inputs[1].default_value = tone
        mu.inputs[2].default_value = 1
        nt.links.new(a.outputs["Fac"], mu.inputs[0])
        mx = nt.nodes.new("ShaderNodeVectorMath")
        mx.operation = "SCALE"
        mx.inputs[0].default_value = col
        nt.links.new(mu.outputs[0], mx.inputs["Scale"])
        nt.links.new(mx.outputs[0], b.inputs["Base Color"])
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = strength
    return m


def capped(name, rock, snow, lo=0.55, hi=0.75, scale=0.3, amp=0.35):
    """Rock with snow wherever it's flat enough."""
    m, nt = node_mat(name)
    N = nt.nodes
    L = nt.links
    out = N.new("ShaderNodeOutputMaterial")
    b = N.new("ShaderNodeBsdfPrincipled")
    b.inputs["Roughness"].default_value = 1
    b.inputs["Specular IOR Level"].default_value = 0
    L.new(b.outputs[0], out.inputs[0])
    g = N.new("ShaderNodeNewGeometry")
    s = N.new("ShaderNodeSeparateXYZ")
    L.new(g.outputs["Normal"], s.inputs[0])
    t = N.new("ShaderNodeTexNoise")
    t.inputs["Scale"].default_value = scale
    t.inputs["Detail"].default_value = 6
    L.new(g.outputs["Position"], t.inputs["Vector"])
    a = N.new("ShaderNodeMath")
    a.operation = "MULTIPLY_ADD"
    a.inputs[1].default_value = amp
    L.new(t.outputs[0], a.inputs[0])
    L.new(s.outputs[2], a.inputs[2])
    r = N.new("ShaderNodeMapRange")
    r.inputs["From Min"].default_value = lo + amp * 0.5
    r.inputs["From Max"].default_value = hi + amp * 0.5
    L.new(a.outputs[0], r.inputs[0])
    mx = N.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    c = [i for i in mx.inputs if i.type == "RGBA"]
    c[0].default_value = (*rock, 1)
    c[1].default_value = (*snow, 1)
    L.new(r.outputs[0], mx.inputs[0])
    L.new([o for o in mx.outputs if o.type == "RGBA"][0], b.inputs["Base Color"])
    return m


def grid(name, xs, ys, zf, mat, shade=True):
    X, Y = np.meshgrid(xs, ys)
    Z = zf(X, Y)
    n, m = X.shape
    v = np.stack([X, Y, Z], -1).reshape(-1, 3)
    i = np.arange(n * m).reshape(n, m)
    f = np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4)
    return obj(mesh(name, v, f, [mat], smoothed=shade))


def ico(sub=2):
    import bmesh

    b = bmesh.new()
    bmesh.ops.create_icosphere(b, subdivisions=sub, radius=1)
    v = np.array([p.co[:] for p in b.verts])
    f = np.array([[q.index for q in p.verts] for p in b.faces])
    b.free()
    return v, f


def rock(seed, mat, rough=0.35, flat=0.7):
    v, f = ico(4)
    n = fbm(v[:, 0] * 1.3 + seed * 7 + v[:, 2], v[:, 1] * 1.3 - v[:, 2] * 0.8, seed, 5)
    n2 = np.abs(fbm(v[:, 0] * 2 + v[:, 2] * 1.5 + seed, v[:, 1] * 2 + 3, seed + 5, 4))
    v = v * (1 + rough * n + rough * 0.6 * n2)[:, None]
    v[:, 2] *= flat
    return mesh(f"rock{seed}", v, f, [mat], smoothed=False)


def conifer(
    seed, mats, h=10, spread=0.2, levels=19, bare=0.1, snow=0.35, droop=0.5, ragged=0.55, mound=0.0, fine=1.0, dead=0
):
    """mats: needles, trunk, snow. Boughs in uneven tiers, each a drooping branch hung with sprays."""
    r = np.random.default_rng(seed)
    V = []
    F = []
    M = []
    T = []
    n = 0

    def add(v, f, m, t):
        nonlocal n
        V.append(v)
        F.append(f + n)
        M.append(np.full(len(f), m))
        T.append(t)
        n += len(v)

    k = 9
    zs = np.linspace(-0.05 * h, h * 0.985, 16)
    a = np.linspace(0, 2 * np.pi, k, endpoint=False)
    bend = r.normal(0, 0.007 * h, (2,))
    ring = lambda z: (bend[0] * np.sin(z / h * 3), bend[1] * np.sin(z / h * 2.3))
    w0 = 0.0175 * h
    tv = np.array(
        [
            [
                ring(z)[0] + w0 * (1 - z / h * 0.94) * (1 + 0.16 * r.random()) * np.cos(b),
                ring(z)[1] + w0 * (1 - z / h * 0.94) * np.sin(b),
                z,
            ]
            for z in zs
            for b in a
        ]
    )
    i = np.arange(len(zs) * k).reshape(len(zs), k)
    add(
        tv,
        np.stack([i[:-1], np.roll(i[:-1], -1, 1), np.roll(i[1:], -1, 1), i[1:]], -1).reshape(-1, 4),
        1,
        r.uniform(-1, 1, len(tv)),
    )

    def stick(p, q, w):
        p = np.array(p)
        q = np.array(q)
        d = q - p
        s = np.cross(d, [0, 0, 1.0])
        s = s / (np.linalg.norm(s) + 1e-9)
        u = np.cross(s, d)
        u = u / (np.linalg.norm(u) + 1e-9)
        v = np.array([p + s * w, p + u * w, p - s * w, q + s * w * 0.4, q + u * w * 0.4, q - s * w * 0.4])
        add(v, np.array([[0, 1, 4, 3], [1, 2, 5, 4], [2, 0, 3, 5]]), 1, r.uniform(-1, 1, 6))

    for _ in range(dead):
        z = h * r.uniform(0.05, bare + 0.12)
        az = r.uniform(0, 2 * np.pi)
        L = h * r.uniform(0.05, 0.13)
        x0, y0 = ring(z)
        m = np.array([x0 + np.cos(az) * L * 0.55, y0 + np.sin(az) * L * 0.55, z - 0.05 * L])
        stick([x0, y0, z], m, 0.0035 * h)
        stick(
            m,
            m + np.array([np.cos(az + 0.3) * L * 0.5, np.sin(az + 0.3) * L * 0.5, L * r.uniform(-0.1, 0.25)]),
            0.002 * h,
        )
    iv, iF = ico(1)
    iF = np.concatenate([iF, iF[:, 2:3]], 1)
    for l in range(levels + 3):
        t = (l + r.uniform(-0.25, 0.25)) / levels
        t = min(max(t, 0), 1.0)
        z = h * (bare + (0.985 - bare) * t**0.9)
        R = spread * h * ((1 - t) ** 0.78) * r.uniform(0.78, 1.12) + 0.016 * h
        nb = max(3, int(round(4 + 3.4 * (1 - t))))
        for b in range(nb):
            az = l * 2.39996 + b * 2 * np.pi / nb + r.uniform(-0.3, 0.3)
            if r.random() < 0.1 * ragged * (1 - t):
                continue
            Lb = R * (1 - ragged * r.random() ** 1.5 * 0.85)
            d = np.array([np.cos(az), np.sin(az)])
            up = 0.75 * t * t + 0.04 - 0.12 * (1 - t)
            dr = droop * (0.4 + 0.5 * (1 - t))
            x0, y0 = ring(z)
            has = r.random() < snow
            tone = r.uniform(-1, 1)
            zz = z + r.normal(0, 0.008 * h)
            m = max(3, int(Lb / (0.0125 * h / fine)) + 2)
            for s in np.linspace(0.08, 1, m):
                p = np.array([x0 + d[0] * Lb * s, y0 + d[1] * Lb * s, zz + Lb * (up * s - dr * s * s)])
                fan = (0.36 * Lb + 0.022 * h) * (1 - 0.7 * s**1.5)
                for side in ((-1, 1) if s < 0.95 else (-0.35, 0, 0.35)):
                    for rep in range(3 if s < 0.95 else 1):
                        ang = az + side * r.uniform(0.45, 1.25)
                        ln = (fan if s < 0.95 else 0.045 * h) * r.uniform(0.55, 1.15)
                        wd = max(0.0045 * h, ln * r.uniform(0.13, 0.22))
                        e = np.array([np.cos(ang), np.sin(ang)])
                        c = np.array([-e[1], e[0]])
                        hang = -(0.18 + 0.62 * r.random()) * (1 - 0.55 * t)
                        q = p + np.array([0, 0, r.normal(0, 0.005 * h)])
                        ps = np.array(
                            [
                                [q[0], q[1], q[2]],
                                [
                                    q[0] + e[0] * ln * 0.5 + c[0] * wd,
                                    q[1] + e[1] * ln * 0.5 + c[1] * wd,
                                    q[2] + hang * ln * 0.38 - wd * 0.5,
                                ],
                                [q[0] + e[0] * ln, q[1] + e[1] * ln, q[2] + hang * ln],
                                [
                                    q[0] + e[0] * ln * 0.5 - c[0] * wd,
                                    q[1] + e[1] * ln * 0.5 - c[1] * wd,
                                    q[2] + hang * ln * 0.38 - wd * 0.5,
                                ],
                            ]
                        )
                        add(ps, np.array([[0, 1, 2, 3]]), 0, np.full(4, tone * 0.55 + r.uniform(-0.45, 0.45)))
                        if has and rep == 0 and Lb > 0.03 * h and s > 0.2 and r.random() < 0.8:
                            q2 = ps.copy()
                            cc = q2.mean(0)
                            q2 = cc + (q2 - cc) * np.array([1.05, 1.05, 0.8])
                            q2[:, 2] += 0.008 * h
                            q2[1, :2] += c * wd * 0.8
                            q2[3, :2] -= c * wd * 0.8
                            add(q2, np.array([[0, 1, 2, 3]]), 2, np.zeros(4))
                if mound and has and s > 0.2 and r.random() < mound:
                    rr = (0.009 * h + 0.06 * Lb) * r.uniform(0.7, 1.3)
                    mv = iv * rr * np.array([1.4, 1.4, 0.5]) * (1 + 0.2 * r.normal(size=(len(iv), 1)))
                    mv += p + np.array([0, 0, 0.01 * h])
                    add(mv, iF, 2, np.zeros(len(iv)))
    return mesh(
        f"fir{seed}", np.concatenate(V), np.concatenate(F), mats, np.concatenate(M), attrs={"tone": np.concatenate(T)}
    )


def ground_by_view(name, view, V, mat, ds, us=np.linspace(-90, 1130, 760)):
    """A ground whose height on the picture is [V](u, d) at each distance."""
    U, D = np.meshgrid(us, ds)
    X = view.x(U, D)
    Z = view.z(V(U, D), D)
    n, m = U.shape
    i = np.arange(n * m).reshape(n, m)
    f = np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4)
    return obj(mesh(name, np.stack([X, D, Z], -1).reshape(-1, 3), f, [mat], smoothed=True))


def ridge(name, x, y, w, dp, hgt, seed, mat, n=260, sharp=1.0, scale=1.6):
    """A mountain [w] wide and [dp] deep round (x, y)."""
    u = np.linspace(-1, 1, n)
    X, Y = np.meshgrid(u, u)
    wx = X + 0.16 * fbm(X * 2, Y * 2, seed + 3, 4)
    wy = Y + 0.16 * fbm(X * 2 + 9, Y * 2, seed + 4, 4)
    e = np.clip(1 - np.sqrt((wx * 1.02) ** 2 + (wy * 1.02) ** 2), 0, 1)
    r = ridged(wx * scale + seed * 3.3, wy * scale + seed, seed, 7, 0.52)
    Z = hgt * (e ** (0.95 * sharp)) * (0.42 + 0.95 * r) * smooth(0, 0.12, e)
    Z += hgt * 0.02 * fbm(X * 30, Y * 30, seed, 3) * e
    v = np.stack([x + X * w / 2, y + Y * dp / 2, Z], -1).reshape(-1, 3)
    i = np.arange(n * n).reshape(n, n)
    f = np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4)
    return obj(mesh(name, v, f, [mat], smoothed=False))


def camera(sc, height=2.2, hfov=60, horizon=0.4, y=0, pitch=0):
    c = bpy.data.cameras.new("cam")
    o = bpy.data.objects.new("cam", c)
    sc.collection.objects.link(o)
    o.location = (0, y, height)
    o.rotation_euler = (math.pi / 2 + pitch, 0, 0)
    c.sensor_fit = "HORIZONTAL"
    c.angle = math.radians(hfov)
    c.shift_y = (0.5 - horizon) * H / W
    c.clip_end = 20000
    sc.camera = o
    return o


class View:
    """From banner units to the place at a distance, for putting things where they should show."""

    def __init__(s, height=2.2, hfov=60, horizon=0.4):
        s.h = height
        s.k = 2 * math.tan(math.radians(hfov) / 2) / W
        s.hz = H * (1 - horizon)

    def x(s, u, d):
        return (u - W / 2) * s.k * d

    def z(s, v, d):
        return s.h + (s.hz - v) * s.k * d

    def size(s, n, d):
        return n * s.k * d


def sun(col, strength, az, el, angle=1.5, group=None):
    l = bpy.data.lights.new("sun", "SUN")
    l.color = col
    l.energy = strength
    l.angle = math.radians(angle)
    o = bpy.data.objects.new("sun", l)
    bpy.context.scene.collection.objects.link(o)
    o.rotation_euler = (math.pi / 2 - math.radians(el), 0, math.radians(az))
    if group:
        o.lightgroup = group
    return o


def lamp(col, power, loc, r=0.1, group=None, shadow=True):
    l = bpy.data.lights.new("lamp", "POINT")
    l.color = col
    l.energy = power
    l.shadow_soft_size = r
    o = bpy.data.objects.new("lamp", l)
    bpy.context.scene.collection.objects.link(o)
    o.location = loc
    if group:
        o.lightgroup = group
    return o


def world(top, low, strength=1):
    w = bpy.data.worlds.new("w")
    bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    nt.nodes.clear()
    N = nt.nodes
    L = nt.links
    o = N.new("ShaderNodeOutputWorld")
    b = N.new("ShaderNodeBackground")
    g = N.new("ShaderNodeTexCoord")
    s = N.new("ShaderNodeSeparateXYZ")
    r = N.new("ShaderNodeValToRGB")
    r.color_ramp.elements[0].color = (*low, 1)
    r.color_ramp.elements[0].position = 0.0
    r.color_ramp.elements[1].color = (*top, 1)
    r.color_ramp.elements[1].position = 0.7
    L.new(g.outputs["Generated"], s.inputs[0])
    L.new(s.outputs[2], r.inputs[0])
    L.new(r.outputs[0], b.inputs[0])
    b.inputs[1].default_value = strength
    L.new(b.outputs[0], o.inputs[0])


def render(sc, path, px=1.0, samples=48, groups=(), bounces=4):
    sc.render.resolution_x = int(W * px)
    sc.render.resolution_y = int(H * px)
    sc.render.film_transparent = True
    c = sc.cycles
    c.samples = samples
    c.use_adaptive_sampling = True
    c.use_denoising = True
    c.max_bounces = bounces
    c.sample_clamp_indirect = 4
    c.transparent_max_bounces = 4
    vl = sc.view_layers[0]
    vl.use_pass_z = True
    vl.use_pass_normal = True
    for g in groups:
        vl.lightgroups.add(name=g)
    s = sc.render.image_settings
    try:
        s.media_type = "MULTI_LAYER_IMAGE"
    except Exception:
        pass
    s.file_format = "OPEN_EXR_MULTILAYER"
    s.color_depth = "32"
    sc.render.filepath = path
    sc.view_settings.view_transform = "Raw"
    bpy.ops.render.render(write_still=True)


def load(path):
    f = OpenEXR.File(path)
    out = {}
    for p in f.parts:
        for k, ch in p.channels.items():
            out[k] = ch.pixels
    return out
