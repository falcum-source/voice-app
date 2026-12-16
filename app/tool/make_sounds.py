# Destinova's notification sounds: clean, rounded "bloop" tones (FM body, light overtones, pitch settle, small-room echo).
# Run: python3 app/tool/make_sounds.py app/assets/sounds (needs numpy). Makes the usual set and the seasonal ones (winter_, christmas_).
import sys, wave
import numpy as np

R = 48000

def note(f, dur=0.5, decay=0.16, bright=1.2, sub=0.0, bend=0.03, ratio=1.0):
    t = np.arange(int(R * dur)) / R
    # pitch starts a touch high and settles: a soft "bloop"
    freq = f * (1 + bend * np.exp(-t / 0.012))
    phase = 2 * np.pi * np.cumsum(freq) / R
    index = bright * np.exp(-t / 0.03)  # bright attack, clean tail
    body = np.sin(phase + index * np.sin(phase * ratio))
    # an octave and two octaves up, dying fast: clarity and a crisp start instead of boom
    air = 0.35 * np.sin(2 * phase) * np.exp(-t / (decay * 0.5)) + 0.1 * np.sin(4 * phase) * np.exp(-t / 0.05)
    low = sub * np.sin(phase) * np.exp(-t / (decay * 0.6))  # (sub: extra fundamental, not an octave down)
    env = np.minimum(1, t / 0.003) * np.exp(-t / decay)
    return (body + air + low) * env

def onepole(x, cutoff):
    a = np.exp(-2 * np.pi * cutoff / R)
    y = np.empty_like(x); acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y

def lowpass(x, cutoff):  # two poles: smooth top end without muffling the body
    return onepole(onepole(x, cutoff), cutoff)

def highpass(x, cutoff):  # two poles: takes out the boom under the notes
    x = x - onepole(x, cutoff)
    return x - onepole(x, cutoff)

def room(x, wet=0.12):
    # a few clean early reflections (a small room), no long diffuse tail: that tail was the hiss after the sound
    taps = [(0.017, 0.55), (0.029, 0.45), (0.043, 0.35), (0.061, 0.25), (0.083, 0.16), (0.11, 0.09)]
    pad = np.concatenate([x, np.zeros(int(R * 0.12))])
    r = np.zeros_like(pad)
    for d, g in taps:
        n = int(R * d); r[n:] += g * pad[:len(pad) - n]
    r = lowpass(r, 5000)
    return pad + wet * r

def chime(notes, gap, wet=0.12, tail=None, shimmer=0, **kw):
    # a step can be several notes struck together: (C4, G4)
    parts = [sum(note(g, **kw) for g in (f if isinstance(f, tuple) else (f,))) for f in notes]
    n = int(R * gap * (len(notes) - 1)) + len(parts[0])
    out = np.zeros(n)
    for k, p in enumerate(parts):
        o = int(R * gap * k)
        out[o:o + len(p)] += p
    if shimmer:  # a soft bell an octave and a fifth up, for the seasonal sets
        for k, f in enumerate(notes):
            b = note(f * 3, decay=0.2, bright=0.6, bend=0, ratio=kw.get('ratio', 1.0)) * shimmer
            o = int(R * gap * k)
            if o + len(b) > len(out): out = np.concatenate([out, np.zeros(o + len(b) - len(out))])
            out[o:o + len(b)] += b
    out = highpass(out, 260)
    out = lowpass(out, 9000 if not shimmer else 11000)
    out = room(out, wet)
    # end where it has died away (-50 dB), with a smooth fade: no lingering tail
    keep = np.nonzero(np.abs(out) > 0.003 * np.abs(out).max())[0][-1] + 1
    out = out[:keep]
    f = min(int(R * 0.08), keep // 3); out[-f:] *= np.cos(np.linspace(0, np.pi / 2, f)) ** 2
    out = out / np.sqrt((out ** 2).mean()) * 0.075  # a bit quieter than the old sounds' 0.085: these are brighter
    return out / max(1, np.abs(out).max() / 0.6)

def ringtone(notes, gap, times=2, apart=0.62, rest=1.1, **kw):
    # the phrase a few times, then a rest: the file is played in a loop while a call rings
    one = chime(notes, gap, **kw)
    out = np.zeros(int(R * (apart * (times - 1) + rest)) + len(one))
    for k in range(times):
        o = int(R * apart * k); out[o:o + len(one)] += one
    return out / max(1, np.abs(out).max() / 0.6)

def save(path, x):
    w = wave.open(path, 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(R)
    w.writeframes(np.round(x * 32767).astype('<i2').tobytes()); w.close()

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

# On speakers the mic waits out its own opening sound. Keep the notes and the
# smooth fade, but remove the room echo and the long ring (118–194 ms total).
def short_chime(name, notes, ratio=1.0):
    sound = chime(notes, 0.038, dur=0.08, decay=0.025, wet=0, bright=1, ratio=ratio)
    save(f'{out}/short_{name}.wav', sound)

short_chime('join', [C4, G4])
short_chime('winter_join', [D4, A4, D5], ratio=3.5)
short_chime('christmas_join', [C4, E4, G4, C5], ratio=2)
short_chime('unmute', [A3, E4])
short_chime('undeafen', [A3, E4, A4])

save(f'{out}/message.wav', chime([G4, C5], 0.06, decay=0.12, bright=1.2))
save(f'{out}/ping.wav', chime([E4, A4, E5], 0.075, decay=0.14, bright=1.5))

# Winter: glassy and cold (ice-like overtones), a longer, airier echo.
ice = dict(ratio=3.5, bright=1.1, decay=0.2, wet=0.18, shimmer=0.25)
save(f'{out}/winter_join.wav', chime([D4, A4, D5], 0.1, **ice))
save(f'{out}/winter_leave.wav', chime([D5, A4, D4], 0.1, **ice))
save(f'{out}/winter_message.wav', chime([A4, E5], 0.07, **{**ice, 'decay': 0.15}))
save(f'{out}/winter_ping.wav', chime([E4, B4, E5, B4], 0.07, **{**ice, 'decay': 0.15}))

# Christmas: warm church-bell tone (octave overtones) with a little sparkle on top.
bell = dict(ratio=2.0, bright=1.4, decay=0.22, wet=0.16, shimmer=0.35)
save(f'{out}/christmas_join.wav', chime([C4, E4, G4, C5], 0.08, **bell))
save(f'{out}/christmas_leave.wav', chime([C5, G4, E4, C4], 0.08, **bell))
save(f'{out}/christmas_message.wav', chime([G4, C5], 0.07, **{**bell, 'decay': 0.16}))
save(f'{out}/christmas_ping.wav', chime([E4, G4, C5, E5], 0.06, **{**bell, 'decay': 0.16}))

# Streams (same for every theme): a quick rising run when a stream starts, falling when it ends; a light, high
# two-note tick when someone starts or stops watching yours.
A5 = 880
save(f'{out}/stream_start.wav', chime([C4, E4, G4, C5], 0.055, decay=0.13))
save(f'{out}/stream_end.wav', chime([C5, G4, E4, C4], 0.055, decay=0.13))
save(f'{out}/viewer_join.wav', chime([E5, A5], 0.05, decay=0.09, bright=0.8))
save(f'{out}/viewer_leave.wav', chime([A5, E5], 0.05, decay=0.09, bright=0.8))

# Someone's calling you (same for every theme): two notes together, low then a step up, twice over, in the same low
# register as the join chime so it's as deep and full as the rest; then a rest. Looped until you answer or decline.
save(f'{out}/ring.wav', ringtone([(C4, G4), (E4, C5), (C4, G4), (E4, C5)], 0.13, apart=0.72, dur=0.7, decay=0.2, bright=1.3))
