import numpy as np, numba as nb


@nb.njit(cache=True)
def _h(i, j, s):
    n = (i * 374761393 + j * 668265263 + s * 1274126177) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return (n ^ (n >> 16)) & 0xFFFFFFFF


@nb.njit(cache=True, parallel=True)
def perlin(x, y, s):
    out = np.empty(x.shape, np.float64)
    fx = x.ravel()
    fy = y.ravel()
    o = out.ravel()
    for k in nb.prange(fx.size):
        a = fx[k]
        b = fy[k]
        i = int(np.floor(a))
        j = int(np.floor(b))
        u = a - i
        v = b - j

        def g(ii, jj, du, dv):
            t = _h(ii, jj, s) / 4294967296.0 * 6.283185307
            return np.cos(t) * du + np.sin(t) * dv

        su = u * u * u * (u * (u * 6 - 15) + 10)
        sv = v * v * v * (v * (v * 6 - 15) + 10)
        p = g(i, j, u, v) * (1 - su) + g(i + 1, j, u - 1, v) * su
        q = g(i, j + 1, u, v - 1) * (1 - su) + g(i + 1, j + 1, u - 1, v - 1) * su
        o[k] = (p * (1 - sv) + q * sv) * 1.5
    return o.reshape(x.shape)


def fbm(x, y, s=1, o=5, g=0.5, l=2.03):
    x = np.ascontiguousarray(x, dtype=float)
    y = np.ascontiguousarray(y, dtype=float)
    r = np.zeros(x.shape)
    a = 1
    t = 0
    for k in range(o):
        r += a * perlin(x, y, s + k * 17)
        t += a
        a *= g
        x = x * l + 3.1
        y = y * l + 1.7
    return r / t


def ridged(x, y, s=1, o=6, g=0.5, l=2.07):
    x = np.ascontiguousarray(x, dtype=float)
    y = np.ascontiguousarray(y, dtype=float)
    r = np.zeros(x.shape)
    a = 1
    t = 0
    w = np.ones(x.shape)
    for k in range(o):
        n = 1 - np.abs(perlin(x, y, s + k * 13)) * 1.6
        n = np.clip(n, 0, 1) ** 2 * w
        w = np.clip(n * 1.6, 0, 1)
        r += a * n
        t += a
        a *= g
        x = x * l + 5.2
        y = y * l + 1.3
    return r / t


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
