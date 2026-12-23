from finish import *

s = Shot("lake")
H, W, px = s.H, s.W, s.px
sky = ramp(s.yy / 92, hexs("0a1034", "0c1a48", "10305c", "164c68", "246a70"))
sky = sky + stars((H, W), px, 330, 5, 84)[..., None] * hexs("eef6ff")[0] * 0.95
au = [s.group(f"au{k}") for k in range(3)]
sun, warm = s.group("sun"), s.group("warm")
amb = s.c[..., :3] - sun - warm - sum(au)
# Beyond everything there's only the light of the sky: it goes on top of the stars.
far = np.where(s.z > 8000, 1, 0).astype(np.float32)
a = s.a * (1 - far)


def look(on, k):
    light = sum(w * g for w, g in zip(on, au))
    f = s.grade(
        (amb + sun + light * 2.1 + warm * k) * np.where(a > 0, 1, 0)[..., None], 1.05, 1.2, navy="0c2450", cold=0.28
    )
    glow = light * (a < 0.999)[..., None] / np.maximum(1 - a, 0.05)[..., None]
    air = srgb(np.clip(glow, 0, None) * 0.62)
    green = np.clip(light.sum(-1), 0, 1)
    f = s.fog(f, 150, 2600, ("23607c", "265a7c", "204a72"), (30, 100), 0.6, 0.55)
    return over(np.clip(sky + air * (1 - sky * 0.4), 0, 1), f, a)


low = look((0, 0, 0), 0.95)
three = [look([1.0 * (j == k) for j in range(3)], 0.95) for k in range(3)]
guide = np.clip(low + sum(t - low for t in three) / 2, 0, 1)
k = px / 3
fl = np.where((s.z < 1e4) & (s.yy > 82), 0.0, np.where(s.z < 8000, 0.2, np.pi / 2 - 0.12))
o = paint(
    np.concatenate([low, *three, guide], -1).astype(np.float32),
    tuple(max(0.8, q * k) for q in (20, 11, 6.5, 3.8, 2.3, 1.4)),
    (9, 9, 8, 7, 5, 4),
    (0, 0.03, 0.035, 0.05, 0.075, 0.11),
    (fl.astype(np.float32), np.full((H, W), 0.85, np.float32)),
    jit=0.04,
    rough=1.2,
)
save("lake_a.png", o[..., :3])
for j in range(3):
    save(f"lake_{j}.png", o[..., 3 + 3 * j : 6 + 3 * j])
