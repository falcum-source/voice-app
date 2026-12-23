from trees import *
from sky import hexs, stars

s = Grove(3.4, 80, needles=(0.055, 0.085, 0.075), far=(0.04, 0.065, 0.08), snowy=0.5)
R = np.random.default_rng(6)


def shore(u):
    """How far away the ice begins."""
    return (
        47
        + 9 * smooth(500, 60, u)
        + 10 * smooth(760, 1000, u)
        - 5 * smooth(360, 560, u) * smooth(860, 700, u)
        + 2.2 * np.sin(u * 0.021 + 1)
        + 1.1 * np.sin(u * 0.055)
    )


def Z(x, d):
    u = x / (s.v.k * d) + W / 2
    e = shore(u) - d + 1.0 * fbm(x * 0.35, d * 0.35, 4, 3)
    near = smooth(0, 9, e)
    g = 0.95 * near + 0.42 * fbm(x * 0.12, d * 0.08, 3, 5) * near + 0.10 * fbm(x * 0.6, d * 0.4, 5, 4) * near
    side = np.abs(u - 560) / 480
    g = (g + 1.9 * smooth(0.35, 1.1, side) * near) * (0.35 + 0.65 * smooth(27, 45, d))
    far = smooth(250, 330, d + 26 * fbm(x * 0.02, x * 0 + 3, 9, 4))
    return np.where(e > 0, g + 0.02, -0.35) + far * (0.9 + 5 * smooth(300, 700, d))


s.lay(Z, np.concatenate([np.linspace(18, 90, 500), np.linspace(91, 900, 260)]))
# The ice: dark and clear where the wind swept it, white where snow stayed, cracked right through.
m, nt = node_mat("ice")
N, L = nt.nodes, nt.links
o, b = N.new("ShaderNodeOutputMaterial"), N.new("ShaderNodeBsdfPrincipled")
L.new(b.outputs[0], o.inputs[0])
g = N.new("ShaderNodeNewGeometry")


def noise(scale, detail=6, stretch=(1, 1, 1)):
    q, t = N.new("ShaderNodeVectorMath"), N.new("ShaderNodeTexNoise")
    q.operation = "MULTIPLY"
    q.inputs[1].default_value = stretch
    t.inputs["Scale"].default_value = scale
    t.inputs["Detail"].default_value = detail
    L.new(g.outputs["Position"], q.inputs[0])
    L.new(q.outputs[0], t.inputs["Vector"])
    return t.outputs[0]


def between(v, lo, hi, to=(0, 1)):
    r = N.new("ShaderNodeMapRange")
    for k, x in (("From Min", lo), ("From Max", hi), ("To Min", to[0]), ("To Max", to[1])):
        r.inputs[k].default_value = x
    L.new(v, r.inputs[0])
    return r.outputs[0]


def most(p, q):
    r = N.new("ShaderNodeMath")
    r.operation = "MAXIMUM"
    L.new(p, r.inputs[0])
    L.new(q, r.inputs[1])
    return r.outputs[0]


def crack(scale, wide):
    v, q, a = N.new("ShaderNodeTexVoronoi"), N.new("ShaderNodeVectorMath"), N.new("ShaderNodeVectorMath")
    v.feature = "DISTANCE_TO_EDGE"
    v.inputs["Scale"].default_value = scale
    n = N.new("ShaderNodeTexNoise")
    n.inputs["Scale"].default_value = scale * 2.2
    n.inputs["Detail"].default_value = 5
    L.new(g.outputs["Position"], n.inputs["Vector"])
    q.operation = "SCALE"
    q.inputs["Scale"].default_value = 0.55 / scale
    L.new(n.outputs[1], q.inputs[0])
    a.operation = "ADD"
    L.new(g.outputs["Position"], a.inputs[0])
    L.new(q.outputs[0], a.inputs[1])
    L.new(a.outputs[0], v.inputs["Vector"])
    return between(v.outputs[0], wide, 0)


white = most(between(noise(0.16, 7, (0.45, 1, 1)), 0.56, 0.66), most(crack(0.11, 0.011), crack(0.33, 0.014)))
mx = N.new("ShaderNodeMix")
mx.data_type = "RGBA"
c = [i for i in mx.inputs if i.type == "RGBA"]
c[0].default_value = (0.012, 0.05, 0.075, 1)
c[1].default_value = (0.62, 0.74, 0.84, 1)
L.new(white, mx.inputs[0])
L.new([q for q in mx.outputs if q.type == "RGBA"][0], b.inputs["Base Color"])
L.new(between(white, 0, 1, (0.055, 0.75)), b.inputs["Roughness"])
L.new(between(white, 0, 1, (0.9, 0.1)), b.inputs["Specular IOR Level"])
b.inputs["IOR"].default_value = 1.6
x = s.v.x(np.array([-900.0, 1940.0]), 330)
obj(mesh("ice", [[x[0], 30, 0], [x[1], 30, 0], [x[1], 400, 0], [x[0], 400, 0]], [[0, 1, 2, 3]], [m]))
# The sky with its northern lights: three moments of them, each a light of its own, so the app can go from one to the
# next, on the snow and in the ice as well.
sh, sw, up = 660, 2080, 250
yy, xx = np.mgrid[0:sh, 0:sw]
px_ = sw / 1240
U, V = xx / px_ - 100, yy / px_ - up


def curtains(seed):
    """Folded curtains of light: a sharp foot, rays rising out of it."""
    out = np.zeros((sh, sw, 3), np.float32)
    for k, (base, amp, tall, strength) in enumerate([(56, 13, 74, 1.0), (40, 15, 92, 0.75), (64, 7, 42, 0.55)]):
        u = U[0]
        ph = seed * 2.1 + k * 1.7
        y = (
            base
            + amp * (np.sin(u * 0.0105 + ph) + 0.55 * np.sin(u * 0.023 - ph * 1.3 + k))
            + 5 * fbm(u * 0.02 + k * 9, u * 0 + seed * 0.35, 5 + k, 4)
        )
        ray = (
            0.5
            + 0.9 * fbm(u * 0.11 + k * 31, u * 0 + seed * 0.9, 11 + k, 4)
            + 0.16 * fbm(u * 0.42, u * 0 + seed * 1.7, 17 + k, 3)
        )
        on = smooth(-0.35, 0.30, fbm(u * 0.0065 + k * 13, u * 0 + seed * 0.55 + 7, 23 + k, 3))
        ray = np.clip(ray, 0.10, 1.5) * on
        h = tall * (0.65 + 0.6 * np.clip(fbm(u * 0.05 + 40 * k, u * 0 + seed, 29 + k, 4) + 0.5, 0, 1.3))
        t = (y[None] - V) / h[None]
        g = np.where(t > 0, np.exp(-t * 2.6) * smooth(0, 0.05, t), np.exp(t * 26) * 0.0)
        a = (g * ray[None] * strength)[..., None]
        q = np.clip(t, 0, 1)[..., None]
        green, teal, violet = np.array([0.05, 1.0, 0.30]), np.array([0.04, 0.60, 0.50]), np.array([0.42, 0.13, 0.75])
        out += a * (green * (1 - q) ** 2 + 2 * teal * q * (1 - q) + 1.5 * violet * q**2)
    return out


FAR = 9000.0
xs = s.v.x(np.array([-100.0, 1140.0]), FAR)
zs = s.v.z(np.array([sh / px_ - up, -up]), FAR)
for k in range(3):
    e = FAR + 40 * k
    o_ = obj(
        mesh(f"sky{k}", [[xs[0], e, zs[0]], [xs[1], e, zs[0]], [xs[1], e, zs[1]], [xs[0], e, zs[1]]], [[0, 1, 2, 3]])
    )
    uv = o_.data.uv_layers.new()
    uv.data.foreach_set("uv", [0, 0, 1, 0, 1, 1, 0, 1])
    o_.data.materials.append(picture(f"aurora{k}", curtains(k * 1.0), 1.25))
    o_.lightgroup = f"au{k}"
# One who has been out for wood pulls the sledge home over the ice.
coat = diffuse("coat", (0.42, 0.075, 0.06), tone=0.1)
wool = diffuse("wool", (0.75, 0.62, 0.42), tone=0.2)
trous = diffuse("trous", (0.05, 0.07, 0.13), tone=0.1)
skin = diffuse("skin", (0.62, 0.36, 0.24))
bark = diffuse("bark", (0.20, 0.115, 0.07), tone=0.5)
cut = diffuse("cut", (0.60, 0.42, 0.24), tone=0.15)
p = Parts([coat, wool, trous, skin, s.dark, s.wood, bark, cut, s.iron, s.fire])
lean = 0.18
p.tube((-0.42, 0.12, 0.10), (-0.12, 0.11, 0.55), 0.115, 2, 0.13)
p.tube((-0.12, 0.11, 0.55), (0.02, 0.10, 0.98), 0.13, 2, 0.17)
p.tube((0.36, -0.12, 0.10), (0.24, -0.12, 0.56), 0.115, 2, 0.13)
p.tube((0.24, -0.12, 0.56), (0.02, -0.10, 0.98), 0.13, 2, 0.17)
p.ball((-0.38, 0.12, 0.08), (0.20, 0.10, 0.10), 4)
p.ball((0.44, -0.12, 0.08), (0.20, 0.10, 0.10), 4)
n, k_ = 36, 22
a, b_ = np.meshgrid(np.linspace(0, 2 * np.pi, n), np.linspace(0, 1, k_))
w = np.interp(b_, [0, 0.12, 0.45, 0.8, 0.93, 1], [0.37, 0.36, 0.29, 0.30, 0.20, 0.12]) * (
    1 + 0.04 * np.sin(a * 5 + b_ * 3) * (1 - b_)
)
i = np.arange(n * k_).reshape(k_, n)
p.add(
    np.stack([lean * b_ * 1.2 + w * np.cos(a) * 0.86, w * np.sin(a), 0.74 + 0.86 * b_], -1).reshape(-1, 3),
    np.stack([i[:-1, :-1], i[:-1, 1:], i[1:, 1:], i[1:, :-1]], -1).reshape(-1, 4),
    0,
    np.zeros(n * k_),
)
for q in (-1, 1):
    sh_ = (0.18, q * 0.27, 1.44)
    el = (0.02, q * 0.38, 1.12) if q < 0 else (0.42, q * 0.34, 1.20)
    ha = (-0.24, q * 0.30, 0.98) if q < 0 else (0.60, q * 0.22, 1.42)
    p.tube(sh_, el, 0.115, 0, 0.10)
    p.tube(el, ha, 0.10, 0, 0.085)
    p.ball(ha, (0.09, 0.08, 0.09), 1)
hd = np.array([0.30, 0, 1.80])
p.tube((0.20, 0, 1.52), (0.24, 0, 1.68), 0.19, 1, 0.17, 16)
p.ball(hd, (0.20, 0.18, 0.21), 3, 0, 3)
p.ball(hd + [0.19, 0, -0.02], (0.04, 0.03, 0.04), 3)
p.ball(hd + [-0.035, 0, 0.07], (0.225, 0.21, 0.20), 1, 0.012, 3)
p.ball(hd + [-0.06, 0, 0.30], (0.085, 0.085, 0.08), 0, 0.08, 2)
# Its lantern, held up in front.
p.tube((0.60, 0.22, 1.42), (0.62, 0.22, 1.28), 0.012, 8, k=5)
p.ball((0.62, 0.22, 1.12), (0.075, 0.075, 0.10), 9)
for z in (1.00, 1.25):
    p.tube((0.62, 0.22, z), (0.62, 0.22, z + 0.03), 0.11, 8, k=10)
for t in np.linspace(0, 6.283, 6)[:-1]:
    p.tube(
        (0.62 + 0.10 * np.cos(t), 0.22 + 0.10 * np.sin(t), 1.0),
        (0.62 + 0.10 * np.cos(t), 0.22 + 0.10 * np.sin(t), 1.27),
        0.008,
        8,
        k=4,
    )
# The sledge.
for y in (-0.36, 0.36):
    p.tube((-3.95, y, 0.05), (-2.05, y, 0.05), 0.035, 5)
    T = np.linspace(0, 1.9, 9)
    q = [(-2.05 + 0.34 * np.sin(t), y, 0.05 + 0.34 * (1 - np.cos(t))) for t in T]
    for u, v in zip(q[:-1], q[1:]):
        p.tube(u, v, 0.035, 5, k=6)
    for x in (-3.7, -3.0, -2.3):
        p.tube((x, y, 0.05), (x, y, 0.34), 0.03, 5, k=6)
    p.tube((-1.74, y, 0.36), (-0.24, -0.30, 0.98), 0.014, 1, k=5)
for x in np.linspace(-3.85, -2.1, 8):
    p.box((x, 0, 0.36), (0.17, 0.86, 0.04), 5)
for z, ys in ((0.50, (-0.30, -0.06, 0.18, 0.36)), (0.70, (-0.18, 0.06, 0.28)), (0.89, (-0.06, 0.16))):
    for y in ys:
        l = R.uniform(1.4, 1.75)
        x = -3.0 + R.normal(0, 0.05)
        p.tube((x - l / 2, y, z), (x + l / 2, y, z), 0.118, 6, k=12)
        p.tube((x + l / 2, y, z), (x + l / 2 + 0.012, y, z), 0.10, 7, k=12)
        p.tube((x - l / 2 - 0.012, y, z), (x - l / 2, y, z), 0.10, 7, k=12)
for x in (-3.45, -2.6):
    p.tube((x, -0.44, 0.40), (x, -0.02, 1.03), 0.016, 1, k=5)
    p.tube((x, -0.02, 1.03), (x, 0.44, 0.40), 0.016, 1, k=5)
D1 = 61.0
size = 1.72
X1 = s.v.x(622, D1)
obj(p.done("walker"), (X1, D1, 0.0), (0, 0, -0.16), size)
lx, ly = X1 + 0.62 * size, D1 - 0.1
lamp((1, 0.52, 0.18), 190, (lx + 0.1, ly - 0.5, 1.95), 0.12, "warm")
lamp((1, 0.52, 0.18), 60, (X1 - 2.6 * size, D1 - 2.4, 1.9), 0.4, "warm")
s.mark((lx, ly, 1.12 * size), 7)
for k, (i, u, d, h) in enumerate(
    [
        (4, 28, 42, 172),
        (0, 98, 47, 138),
        (2, 156, 43, 156),
        (1, 220, 48, 112),
        (3, 282, 45, 124),
        (0, 338, 48, 84),
        (2, 388, 45, 92),
        (1, 1016, 44, 168),
        (0, 956, 50, 136),
        (4, 902, 47, 122),
        (3, 846, 50, 92),
        (2, 802, 47, 74),
        (1, 440, 43.5, 58),
    ]
):
    s.tree(s.firs[i], u, d, h, k * 1.7)
for k in range(30):
    u = R.uniform(-10, 440) if k % 2 else R.uniform(780, 1050)
    d = shore(u) - R.uniform(1.5, 10)
    s.tree(s.small[k % 3], u, d, R.uniform(12, 34), k)
s.rocks([(118, 38, 0.6), (404, 40, 0.4), (742, 41, 0.45), (872, 40, 0.7), (980, 38, 0.5), (500, 41, 0.3)])
for k in range(2600):
    u, d = R.uniform(-60, 1100), 285 + 330 * R.random() ** 1.4
    s.tree(s.farm[k % 4], u, d, R.uniform(20, 36) * 290 / d, k)
for x, y, w, dp, h, q in [
    (-650, 2300, 1300, 900, 200, 9),
    (330, 2500, 1300, 900, 215, 21),
    (1350, 2400, 1400, 900, 205, 12),
    (-1650, 2500, 1300, 900, 180, 4),
    (-150, 3300, 2000, 900, 150, 6),
]:
    ridge(f"m{q}", x, y, w, dp, h, q, s.pk)
for k, (az, e) in enumerate(((150, 0.42), (205, 0.42), (178, 0.42))):
    sun((0.06, 1, 0.42), e, az, 34, 50, f"au{k}")
sun((0.50, 0.66, 1), 1.9, -62, 26, 3, "sun")
world((0.03, 0.07, 0.20), (0.06, 0.12, 0.24), 0.55)
s.sc.cycles.transparent_max_bounces = 12
s.shoot("lake", ("sun", "warm", "au0", "au1", "au2"), 5)
