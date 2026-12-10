# Destinova's notification sounds: warm, rounded "bloop" tones (FM body + sub, pitch settle, soft room echo).
# Run: python3 app/tool/make_sounds.py app/assets/sounds (needs numpy). Makes the usual set and the seasonal ones (winter_, christmas_).
import sys, wave
import numpy as np

R = 44100

def note(f, dur=0.45, decay=0.16, bright=1.6, sub=0.35, bend=0.06, ratio=1.0):
    t = np.arange(int(R * dur)) / R
    # pitch starts a little high and settles: the "bloop" that gives it body
    freq = f * (1 + bend * np.exp(-t / 0.012))
    phase = 2 * np.pi * np.cumsum(freq) / R
    index = bright * np.exp(-t / 0.035)  # bright attack, mellow tail
    body = np.sin(phase + index * np.sin(phase * ratio))
    low = sub * np.sin(phase / 2) * np.exp(-t / (decay * 0.6))
    env = np.minimum(1, t / 0.004) * np.exp(-t / decay)
    return (body + low) * env

def lowpass(x, cutoff):
    a = np.exp(-2 * np.pi * cutoff / R)
    y = np.empty_like(x); acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y

def comb(x, d, g):
    y = x.copy()
    for s in range(d, len(y), d):
        e = min(s + d, len(y))
        y[s:e] += g * y[s - d:e - d]
    return y

def allpass(x, d, g):
    y = np.zeros_like(x)
    xp = np.concatenate([np.zeros(d), x]);
    for s in range(0, len(x), d):
        e = min(s + d, len(x))
        prev = y[s - d:e - d] if s >= d else np.zeros(e - s)
        y[s:e] = -g * x[s:e] + xp[s:e] + g * prev
    return y

def room(x, wet=0.18, gain=0.72):
    pad = np.concatenate([x, np.zeros(int(R * 0.35))])
    r = sum(comb(pad, d, gain) for d in (1116, 1188, 1277, 1356)) / 4
    r = allpass(allpass(r, 556, 0.5), 225, 0.5)
    r = lowpass(r, 3000)
    return pad * (1 - wet) + r * wet

def chime(notes, gap, wet=0.18, tail=0.72, shimmer=0, **kw):
    parts = [note(f, **kw) for f in notes]
    n = int(R * gap * (len(notes) - 1)) + len(parts[0])
    out = np.zeros(n)
    for k, p in enumerate(parts):
        o = int(R * gap * k)
        out[o:o + len(p)] += p
    if shimmer:  # a soft bell an octave and a fifth up, for the seasonal sets
        for k, f in enumerate(notes):
            b = note(f * 3, decay=0.22, bright=0.6, sub=0, bend=0, ratio=kw.get('ratio', 1.0)) * shimmer
            o = int(R * gap * k)
            if o + len(b) > len(out): out = np.concatenate([out, np.zeros(o + len(b) - len(out))])
            out[o:o + len(b)] += b
    out = lowpass(out, 2600 if not shimmer else 4000)
    out = np.tanh(out * 1.3) / np.tanh(1.3)  # a little warmth
    out = room(out, wet, tail)
    # trim silence, short fade
    keep = np.nonzero(np.abs(out) > 0.002 * np.abs(out).max())[0][-1] + 1
    out = out[:keep]
    f = int(R * 0.03); out[-f:] *= np.linspace(1, 0, f)
    out = out / np.sqrt((out ** 2).mean()) * 0.11  # about as loud as the old sounds
    return out / max(1, np.abs(out).max() / 0.9)

def save(path, x):
    w = wave.open(path, 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(R)
    w.writeframes((x * 32767).astype('<i2').tobytes()); w.close()

# notes (Hz)
A3, C4, D4, E4, G4, A4, C5, D5, E5 = 220, 261.6, 293.7, 329.6, 392, 440, 523.3, 587.3, 659.3
F4, B4, F5, G5 = 349.2, 493.9, 698.5, 784
out = sys.argv[1]
save(f'{out}/join.wav', chime([C4, G4], 0.09))
save(f'{out}/leave.wav', chime([G4, C4], 0.09))
save(f'{out}/mute.wav', chime([E4, A3], 0.065, decay=0.12))
save(f'{out}/unmute.wav', chime([A3, E4], 0.065, decay=0.12))
save(f'{out}/deafen.wav', chime([A4, E4, A3], 0.07, decay=0.12))
save(f'{out}/undeafen.wav', chime([A3, E4, A4], 0.07, decay=0.12))
save(f'{out}/message.wav', chime([G4, C5], 0.06, decay=0.12, bright=1.2, sub=0.5))
save(f'{out}/ping.wav', chime([E4, A4, E5], 0.075, decay=0.14, bright=1.8))

# Winter: glassy and cold (ice-like overtones), a longer, airier echo.
ice = dict(ratio=3.5, bright=1.1, decay=0.2, wet=0.28, tail=0.8, shimmer=0.25)
save(f'{out}/winter_join.wav', chime([D4, A4, D5], 0.1, **ice))
save(f'{out}/winter_leave.wav', chime([D5, A4, D4], 0.1, **ice))
save(f'{out}/winter_message.wav', chime([A4, E5], 0.07, **{**ice, 'decay': 0.15}))
save(f'{out}/winter_ping.wav', chime([E4, B4, E5, B4], 0.07, **{**ice, 'decay': 0.15}))

# Christmas: warm church-bell tone (octave overtones) with a little sparkle on top.
bell = dict(ratio=2.0, bright=1.4, decay=0.22, sub=0.45, wet=0.24, tail=0.78, shimmer=0.35)
save(f'{out}/christmas_join.wav', chime([C4, E4, G4, C5], 0.08, **bell))
save(f'{out}/christmas_leave.wav', chime([C5, G4, E4, C4], 0.08, **bell))
save(f'{out}/christmas_message.wav', chime([G4, C5], 0.07, **{**bell, 'decay': 0.16}))
save(f'{out}/christmas_ping.wav', chime([E4, G4, C5, E5], 0.06, **{**bell, 'decay': 0.16}))
