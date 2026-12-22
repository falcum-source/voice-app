# Candidate sounds for Destinova COM: every moment in three styles, for the owner to pick from.
#   soft      warm electric-piano notes, close to the app's own chimes
#   tactical  clicks, metal and radio beeps, like a shooter's menu
#   arena     synth stabs, sweeps and hits, like an esports broadcast
# Run: python3 app/tool/make_com_sounds.py <output folder> (needs numpy). Writes <event>_<style>.wav, 48 kHz stereo.
# With --app it writes only the ones the owner picked (PICKED), as the app's com_<cue>.mp3 (needs ffmpeg):
#   python3 app/tool/make_com_sounds.py --app app/assets/sounds
import subprocess, sys, tempfile, wave, zlib
from multiprocessing import Pool
from pathlib import Path
import numpy as np

R = 48000
STYLES = ('soft', 'tactical', 'arena')
rng = np.random.default_rng(7)
SEMI = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}


def hz(name):  # 'F#4'
    return 440 * 2 ** ((SEMI[name[0]] + ('#' in name) - ('b' in name) + 12 * (int(name[-1]) + 1) - 69) / 12)


def up(notes, steps):  # 'D4 A4' moved up by semitones
    names = ('C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B')
    def one(n):
        k = SEMI[n[0]] + ('#' in n) + 12 * int(n[-1]) + steps
        return names[k % 12] + str(k // 12)
    return ' '.join('+'.join(one(m) for m in n.split('+')) for n in notes.split())


def T(dur):
    return np.arange(int(R * dur)) / R


def shape(x, low=0, high=0, order=2):  # smooth low cut / high cut
    n = len(x) + 2048
    f = np.fft.rfftfreq(n, 1 / R) + 1e-9
    g = np.ones_like(f)
    if low: g /= np.sqrt(1 + (low / f) ** (2 * order))
    if high: g /= np.sqrt(1 + (f / high) ** (2 * order))
    return np.fft.irfft(np.fft.rfft(x, n) * g, n)[:len(x)]


def ends(x, a=.002, r=.012):  # no clicks at either end
    x = x.copy(); n, m = max(1, int(R * a)), min(len(x), max(1, int(R * r)))
    x[:n] *= np.linspace(0, 1, n) ** 2; x[-m:] *= np.linspace(1, 0, m) ** 2
    return x


# ---------- instruments ----------

def keys(n, dec=.3, br=1.1, dur=None):  # electric piano: FM body, a felt knock, two strings slightly apart
    f = hz(n); t = T(dur or min(2.4, dec * 5)); out = 0
    for d in (-.0012, .0012):
        p = 2 * np.pi * f * (1 + d) * t
        out = out + np.sin(p + br * np.exp(-t / (.25 * dec)) * np.sin(p))
    out = out * .5 + .16 * np.sin(2 * np.pi * f * 4 * t) * np.exp(-t / .035)
    knock = shape(rng.standard_normal(len(t)), 500, 2200) * np.exp(-t / .006) * .5
    return ends((out * np.exp(-t / dec) + knock) * np.minimum(1, t / .004), .001, .05)


def wood(n, dec=.09):  # marimba bar: a short, round tick
    f = hz(n); t = T(dec * 6)
    return ends(np.sin(2 * np.pi * f * t) * np.exp(-t / dec) + .3 * np.sin(2 * np.pi * f * 3.93 * t) * np.exp(-t / (dec * .25)), .001, .03)


def pad(notes, dur, attack=.15):
    t = T(dur); out = 0
    for n in notes:
        for d in (-.003, 0, .003):
            p = 2 * np.pi * hz(n) * (1 + d) * t + rng.uniform(0, 6)
            out = out + np.sin(p) + .22 * np.sin(2 * p) + .08 * np.sin(3 * p)
    return out / len(notes) / 3 * np.minimum(1, t / attack) * np.cos(np.clip((t - dur * .45) / (dur * .55), 0, 1) * np.pi / 2) ** 2


def mech(size=1.0, dec=.009, hard=1.0):  # a small metal part snapping into place
    t = T(.12); out = shape(rng.standard_normal(len(t)), 1200, 9000) * np.exp(-t / .0016) * hard
    for f, g in ((430, .55), (1130, .8), (1870, .9), (2960, .7), (4310, .45), (6150, .25)):
        out = out + g * np.sin(2 * np.pi * f / size * t + rng.uniform(0, 6)) * np.exp(-t / (dec * (1.6 if f < 1200 else 1)))
    return ends(out, .0003, .03)


def bolt():  # two-part slide and lock
    a, b = mech(1.25, .008), mech(.95, .013)
    out = np.zeros(int(R * .09) + len(b)); out[:len(a)] += .6 * a
    t = T(.075); s = shape(rng.standard_normal(len(t)), 1800, 7000) * np.sin(np.pi * t / .075) ** 2 * .22
    o = int(R * .018); out[o:o + len(s)] += s
    out[int(R * .09):] += b
    return out


def beep(n, dur=.07, edge=.003):  # clean radio beep
    t = T(dur); p = 2 * np.pi * hz(n) * t
    return ends(np.sin(p) + .28 * np.sin(3 * p) + .1 * np.sin(5 * p), edge, edge * 4)


def ping(n, dec=.35, br=.5):  # struck steel
    f = hz(n); t = T(dec * 5); out = np.sin(2 * np.pi * f * t) * np.exp(-t / dec)
    for r, g, d in ((2.756, .5, .45), (5.404, .3, .2), (8.93, .14, .1)):
        out = out + g * br * 2 * np.sin(2 * np.pi * f * r * t) * np.exp(-t / (dec * d))
    return ends(out, .0008, .05)


def thump(f0=170, f1=62, dec=.12, drive=1.6):  # low hit; the drive keeps it audible on phone speakers
    t = T(dec * 5); f = f1 + (f0 - f1) * np.exp(-t / .028)
    x = np.sin(2 * np.pi * np.cumsum(f) / R) * np.exp(-t / dec)
    return ends(np.tanh(drive * x) / np.tanh(drive), .001, .05) * .62


def stab(n, dec=.25, open_=6000, shut=500, close=.09, dur=None, voices=5, wide=.006, attack=.004):  # saw synth whose tone closes as it fades
    f = hz(n); t = T(dur or dec * 4.5); cut = shut + (open_ - shut) * np.exp(-t / close); L = np.zeros_like(t); Rr = np.zeros_like(t)
    amps = [(k, (1 / k) / np.sqrt(1 + (k * f / cut) ** 6)) for k in range(1, int(min(48, 14000 / f)) + 1)]
    for v in range(voices):
        d = (v / (voices - 1) * 2 - 1) if voices > 1 else 0
        p0 = rng.uniform(0, 2 * np.pi); p = 2 * np.pi * f * (1 + d * wide) * t + p0
        x = sum(a * np.sin(k * p) for k, a in amps)
        L += x * (.5 - .32 * d); Rr += x * (.5 + .32 * d)
    e = np.minimum(1, t / attack) * np.exp(-t / dec) / voices ** .6
    return np.stack([ends(L * e, .001, .05), ends(Rr * e, .001, .05)])


def sweep(f0, f1, dur, peak=.8, width=.45):  # airy noise moving from f0 to f1, loudest at `peak` of the way
    n = 1024; hop = 256; total = int(R * dur); x = rng.standard_normal(total + 2 * n); out = np.zeros(total + 2 * n)
    f = np.fft.rfftfreq(n, 1 / R) + 1; w = np.hanning(n)
    for o in range(0, total + n, hop):
        q = min(1, o / total); c = f0 * (f1 / f0) ** q
        out[o:o + n] += np.fft.irfft(np.fft.rfft(x[o:o + n] * w) * np.exp(-(np.log(f / c) / width) ** 2)) * w
    t = np.arange(total) / total
    e = np.where(t < peak, (t / peak) ** 2, np.cos((t - peak) / (1 - peak + 1e-9) * np.pi / 2) ** 2)
    y = out[n // 2:n // 2 + total] * e
    return y / (np.abs(y).max() + 1e-9)


def hit(dec=.3):  # broadcast impact: low hit, crack and a bit of air
    t = T(dec * 4)
    crack = shape(rng.standard_normal(len(t)), 300, 5200) * np.exp(-t / .045) * 1.1
    th = thump(230, 72, dec * .45, 2.4); out = crack
    out[:len(th)] += th * .6
    return ends(out, .001, .08)


def glitch(dur=.12, step=.012):  # a broken signal: a harsh tone that jumps in pitch and drops out
    t = T(dur); out = np.zeros_like(t); n = int(R * step)
    for o in range(0, len(t), n):
        if rng.random() < .25: continue
        k = t[o:o + n]; f = 180 * 2 ** rng.uniform(0, 4.2)
        out[o:o + n] = np.sign(np.sin(2 * np.pi * f * k)) * .6 + rng.uniform(-1, 1, len(k)) * .3
    return ends(shape(out, 300, 7000), .001, .01)


def glass(dur=1.1, pieces=46):  # something shattering, its pieces landing
    out = np.zeros(int(R * (dur + .5)))
    for i in range(pieces):
        at = 0 if i < 8 else dur * rng.random() ** 2.2; dec = rng.uniform(.015, .09) * (1 - .4 * at / dur)
        t = T(dec * 5); f = rng.uniform(2200, 9500); o = int(R * at)
        out[o:o + len(t)] += (np.sin(2 * np.pi * f * t) + .5 * np.sin(2 * np.pi * f * 1.53 * t)) * np.exp(-t / dec) * rng.uniform(.3, 1) * (1 - .75 * at / dur)
    t = T(.12); out[:len(t)] += shape(rng.standard_normal(len(t)), 2500, 11000) * np.exp(-t / .022) * 2.2
    return ends(out / np.abs(out).max(), .0005, .05)


# ---------- mixing ----------

def ir(rt, bright):
    n = int(R * rt * 1.3); pre = int(R * .011); t = np.arange(n) / R; out = np.zeros((2, n + pre))
    for c in range(2):
        x = shape(rng.standard_normal(n), 260, bright, 1) * 10 ** (-3 * t / rt)
        out[c, pre:] = x / np.sqrt((x ** 2).sum())
    return out


# The app's cue (ComCue in lib/com.dart): the moment and the style the owner chose, Dec 22, 2026. The moments not here
# stay silent, the owner's choice too.
PICKED = {
    'mode': ('mode', 'arena'), 'searching': ('searching', 'arena'), 'leaving': ('leaving', 'arena'),
    'queueEnded': ('queue_ended', 'arena'), 'found': ('found', 'arena'), 'youAccept': ('you_accept', 'arena'),
    'playerAccept': ('player_accept', 'arena'), 'cancelled': ('cancelled', 'arena'), 'accepted': ('accepted', 'arena'),
    'closed': ('closed', 'tactical'), 'cheater': ('cheater', 'arena'), 'win': ('win', 'arena'), 'loss': ('loss', 'arena'), 'missed': ('missed', 'arena'),
    'rankUp': ('rank_up', 'arena'), 'rankDown': ('rank_down', 'arena'), 'invite': ('invite', 'arena'),
    'partyJoin': ('party_join', 'arena'), 'partyLeave': ('party_leave', 'arena'), 'levelUp': ('level_up', 'arena'),
    'rewardClaimed': ('reward_claimed', 'arena'), 'reportSent': ('report_sent', 'arena'),
    **{f'xp{i}': (f'xp_{i}', 'arena') for i in range(1, 6)},
}

LEVEL = {'tick': .06, 'small': .1, 'normal': .165, 'alert': .235, 'finale': .235}  # loudness of the loudest 60 ms
LONGEST = {'tick': .35, 'small': .75, 'normal': 1.5, 'alert': 1.9, 'finale': 3}  # seconds, faded out over the last 40%


def mix(parts, wet, rt, bright, level, air):
    """parts: (seconds, sound, gain[, pan -1..1])"""
    length = max(int(R * p[0]) + np.shape(p[1])[-1] for p in parts)
    dry = np.zeros((2, length))
    for p in parts:
        at, x, g = int(R * p[0]), p[1], p[2]; pan = p[3] if len(p) > 3 else 0
        if x.ndim == 1: x = np.stack([x, x])
        dry[0, at:at + x.shape[1]] += x[0] * g * np.sqrt((1 - pan) / 2 * 1.0) * 1.414
        dry[1, at:at + x.shape[1]] += x[1] * g * np.sqrt((1 + pan) / 2 * 1.0) * 1.414
    h = ir(rt, bright); n = length + h.shape[1]; size = 1 << (n - 1).bit_length()
    out = np.zeros((2, n))
    for c in range(2):
        out[c, :length] = dry[c]
        out[c] += wet * np.fft.irfft(np.fft.rfft(dry[c], size) * np.fft.rfft(h[c], size), size)[:n]
        out[c] = shape(out[c], 70, 14500)
        out[c] += air * shape(out[c], 1500, order=1)  # a little more presence
    # Judge loudness roughly as the ear does: without the lows a phone or headset barely plays.
    ear = np.stack([shape(c, 330) for c in out]); k = int(R * .06)
    power = np.convolve((ear ** 2).mean(0), np.ones(k) / k)[:n]
    out *= LEVEL[level] / np.sqrt(power.max())
    top = np.abs(out).max()
    if top > .6: out = np.tanh(out / top * 1.25) / np.tanh(1.25) * min(top, .86)
    loud = np.nonzero(np.abs(out).max(0) > np.abs(out).max() * .006)[0]
    longest = int(R * LONGEST[level]); cut = loud[-1] + 1 - max(0, loud[0] - 48) > longest
    out = out[:, max(0, loud[0] - 48):loud[-1] + 1][:, :longest]
    f = int(longest * .4) if cut else min(int(R * .07), out.shape[1] // 3); out[:, -f:] *= np.cos(np.linspace(0, np.pi / 2, f)) ** 2
    return out


def seq(make, notes, gap, gain=1.0, at=0.0, grow=0.0):
    out = []
    for i, n in enumerate(notes.split()):
        for m in n.split('+'):  # D4+A4: together
            out.append((at + i * gap, make(m), gain * (1 + grow * i)))
    return out


# ---------- the sounds ----------
K = lambda dec=.3, br=1.1: (lambda n: keys(n, dec, br))
W = lambda dec=.09: (lambda n: wood(n, dec))
B = lambda dur=.07: (lambda n: beep(n, dur))
P = lambda dec=.3, br=.5: (lambda n: ping(n, dec, br))
S = lambda dec=.25, op=6000, **k: (lambda n: stab(n, dec, op, **k))

SOFT = {
 'searching':     ('small', lambda: seq(K(.45), 'D4 A4', .16, .8) + [(0, pad(['D3', 'A3'], .9), .25), (.32, keys('E5', .5, .7), .35)]),
 'leaving':       ('small', lambda: seq(K(.35), 'A4 D4', .14, .8) + [(0, pad(['D3'], .6, .05), .2)]),
 'queue_ended':   ('normal', lambda: seq(K(.4), 'A4 G4 D4', .19, .75) + [(.38, pad(['D3', 'G3'], .8), .22)]),
 'mode':          ('tick', lambda: [(0, wood('D5', .05), 1)]),
 'found':         ('alert', lambda: seq(K(.4, 1.6), 'D4 A4 D5 F#5', .1, .8, 0, .08) + seq(K(.55, 1.6), 'A5+D5', .1, .8, .46) + seq(K(.7, 1.4), 'A5+D5+F#5', .1, .75, .72) + [(0, pad(['D3', 'A3', 'F#4'], 1.7, .3), .4)]),
 'you_accept':    ('normal', lambda: seq(K(.35, 1.3), 'D5+F#5 A5', .07, .8) + [(0, thump(150, 90, .06), .35)]),
 'player_accept': ('tick', lambda: [(0, wood('A5', .06), 1), (.0, keys('A4', .1, .5), .35)]),
 'countdown':     ('small', lambda: [(0, wood('D5', .07), 1), (0, wood('D4', .07), .5)]),
 'cancelled':     ('normal', lambda: seq(K(.4), 'F4+A4 E4+G4', .2, .7) + [(.4, keys('D4', .6, .8), .8)]),
 'accepted':      ('normal', lambda: seq(K(.5, 1.3), 'D4+A4 E4+B4 F#4+D5', .11, .6, 0, .12) + [(.22, pad(['D4', 'F#4', 'A4'], 1.1, .08), .35)]),
 'map_vote':      ('small', lambda: seq(W(.1), 'F#4 A4', .06, 1) + [(.06, keys('A4', .2, .7), .4)]),
 'map_picked':    ('normal', lambda: seq(W(.07), 'D5 E5 D5 E5', .055, .5) + seq(K(.55, 1.3), 'D4+A4+F#5', .1, .65, .27)),
 'room_ready':    ('alert', lambda: seq(K(.35, 1.5), 'A4 D5', .11, .9) + seq(K(.35, 1.5), 'A4 D5 A5', .11, .9, .36) + [(.3, pad(['D3', 'A3'], 1.1, .2), .35)]),
 'player_joined': ('tick', lambda: seq(W(.07), 'E5 A5', .05, 1)),
 'join_warning':  ('alert', lambda: seq(K(.2, 1.7), 'A4+D5 A4+D5', .17, .8) + seq(K(.4, 1.7), 'Bb4+Eb5', .1, .8, .34)),
 'close_vote':    ('small', lambda: seq(W(.1), 'A4 F#4', .08, 1) + [(.08, keys('F#4', .2, .6), .4)]),
 'closed':        ('normal', lambda: seq(K(.45), 'D4+A4 D4+G4', .22, .7) + [(0, pad(['D3'], .9, .1), .25)]),
 # A cheater was banned: a scan closes in, locks on at 1.0 and the ban lands at 1.35 (RecapScene in lib/ui/com_recap_motion.dart).
 'cheater':       ('finale', lambda: [(at, keys('A4', .12, 1.4), .5 + .3 * at) for at in (0, .3, .55, .75, .89)] + seq(K(.16, 1.7), 'D5+Eb5 D5+Eb5', .08, .7, 1.0) + [(1.35, thump(170, 55, .25), 1), (1.35, wood('D4', .12), .8)] + seq(K(.8, 1.6), 'D4+A3+D5', .1, .7, 1.35) + seq(K(.7, 1.3), 'F#4+A4 A4+D5', .16, .5, 1.85) + [(1.8, pad(['D3', 'A3', 'F#4'], 1.2, .1), .4)]),
 'win':           ('finale', lambda: seq(K(.35, 1.5), 'D4 F#4 A4 D5', .085, .7, 0, .1) + seq(K(.4, 1.5), 'E5+G4+B4', .1, .6, .4) + seq(K(1.0, 1.6), 'F#5+A4+D5+D4', .1, .6, .62) + [(.62, keys('A5', .9, .9), .45), (.55, pad(['D3', 'A3', 'D4', 'F#4'], 2.0, .1), .5)]),
 'loss':          ('finale', lambda: seq(K(.6, .9), 'A4+D4 F4 E4', .22, .7) + seq(K(1.0, .8), 'D4+A3', .1, .75, .7) + [(.2, pad(['D3', 'F3', 'A3'], 1.8, .4), .4)]),
 'missed':        ('normal', lambda: seq(K(.35), 'F4 F4', .16, .8) + seq(K(.7), 'C4+Eb4', .1, .7, .34)),
 'rank_up':       ('finale', lambda: seq(K(.3, 1.6), 'D4 E4 F#4 A4 B4 D5 E5', .055, .6, 0, .05) + seq(K(.9, 1.6), 'F#5+A5+D5', .1, .6, .42) + seq(W(.12), 'D6 F#6 A6', .07, .25, .5) + [(.3, pad(['D3', 'A3', 'F#4'], 1.8, .15), .45)]),
 'rank_down':     ('normal', lambda: seq(K(.4, .9), 'D5 B4 A4', .13, .7) + seq(K(.8, .8), 'E4+B3', .1, .7, .4)),
 'invite':        ('alert', lambda: seq(K(.3, 1.3), 'F#5 A4', .12, .85) + seq(K(.55, 1.3), 'D5+F#5', .1, .75, .26) + [(.0, pad(['D4', 'A4'], 1.0, .1), .25)]),
 'invite_sent':   ('small', lambda: seq(K(.2, .9), 'A4 E5', .055, .8)),
 'party_join':    ('normal', lambda: seq(K(.35), 'A4 D5 F#5', .075, .75)),
 'party_leave':   ('small', lambda: seq(K(.35), 'F#5 D5 A4', .075, .75)),
 'mission_done':  ('normal', lambda: seq(K(.3, 1.4), 'A4 E5', .08, .8) + seq(K(.6, 1.4), 'C#5+A5', .1, .7, .18) + seq(W(.12), 'E6', .1, .3, .24)),
 'reward_claimed':('normal', lambda: seq(W(.13), 'D5 F#5 A5 D6 F#6', .05, .6) + seq(K(.7, 1.3), 'D4+A4+F#5', .1, .55, .26)),
 'level_up':      ('finale', lambda: seq(K(.3, 1.5), 'G4+D4 A4+E4 B4+F#4', .13, .65) + seq(K(.9, 1.6), 'D5+A4+F#5', .1, .65, .42) + [(.36, pad(['D3', 'A3', 'D4'], 1.6, .1), .45), (.55, wood('A6', .15), .2)]),
 'card_equipped': ('small', lambda: seq(W(.09), 'D5 A5', .07, .8) + [(.07, keys('D5', .3, .8), .45)]),
 'report_sent':   ('small', lambda: seq(K(.3, .9), 'D4 E4 A4', .08, .75)),
}

TACTICAL = {
 'searching':     ('small', lambda: [(0, mech(1.1), .7), (.07, ping('A4', .5, .25), .8), (.45, ping('A4', .4, .2), .28, .5), (.07, sweep(500, 2600, .45, .3), .25)]),
 'leaving':       ('small', lambda: [(0, ping('A4', .2, .25), .6), (.09, ping('E4', .3, .25), .7), (.2, mech(1.35), .7), (0, sweep(2600, 500, .28, .3), .25)]),
 'queue_ended':   ('normal', lambda: seq(B(.09), 'E5 E5', .15, .5) + [(.33, beep('A4', .24), .6), (.6, mech(1.4), .5)]),
 'mode':          ('tick', lambda: [(0, mech(.9, .006), 1)]),
 'found':         ('alert', lambda: [(0, bolt(), 1), (.16, thump(190, 70, .14), .9), (.16, ping('D5', .5, .6), .7)] + seq(B(.075), 'A5 A5 D6', .115, .45, .42) + [(.86, bolt(), .8), (.95, ping('A5', .55, .5), .55), (.95, thump(190, 70, .16), .8)]),
 'you_accept':    ('normal', lambda: [(0, bolt(), 1), (.09, thump(170, 80, .08), .7), (.1, beep('D6', .08), .32)]),
 'player_accept': ('tick', lambda: [(0, mech(1.0, .007), 1), (.012, beep('A5', .035), .3)]),
 'countdown':     ('small', lambda: [(0, beep('A5', .05), .7), (0, mech(1.2, .006), .5)]),
 'cancelled':     ('normal', lambda: [(0, beep('F5', .1), .6), (.13, beep('B4', .2), .65), (.36, bolt(), .7), (0, thump(140, 60, .1), .5)]),
 'accepted':      ('normal', lambda: [(0, mech(1.2), .7), (.075, mech(1.05), .85), (.15, mech(.9), 1), (.2, thump(200, 72, .15), .9), (.2, ping('A4', .6, .5), .6), (.2, ping('E5', .6, .4), .4)]),
 'map_vote':      ('small', lambda: [(0, mech(1.3, .012), 1), (.0, thump(220, 110, .05), .8)]),
 'map_picked':    ('normal', lambda: [(i * .05, mech(1.3 - i * .06, .005), .35 + i * .06, (-1) ** i * .3) for i in range(6)] + [(.34, bolt(), 1), (.43, thump(190, 65, .16), .9), (.43, ping('D5', .5, .5), .5)]),
 'room_ready':    ('alert', lambda: seq(B(.06), 'D5 D5 D5', .09, .55) + [(.32, beep('A5', .22), .6), (.3, thump(200, 70, .18), .8), (.3, bolt(), .7), (.0, sweep(400, 3500, .32, .95), .4)]),
 'player_joined': ('tick', lambda: [(0, mech(1.15, .006), .8), (.05, mech(.85, .006), 1)]),
 'join_warning':  ('alert', lambda: seq(B(.1), 'A5 E5 A5 E5', .125, .7) + [(0, thump(160, 70, .12), .6), (.25, thump(160, 70, .12), .6)]),
 'close_vote':    ('small', lambda: [(0, mech(1.5, .014), 1), (.06, beep('E5', .05), .35)]),
 'closed':        ('normal', lambda: [(0, bolt(), .8), (.12, beep('A4', .16), .5), (.1, thump(120, 50, .22), .9), (.1, sweep(3000, 250, .5, .1), .4)]),
 'cheater':       ('finale', lambda: [(at, beep('A5', .045), .3 + .25 * at) for at in (0, .3, .55, .75, .89)] + seq(B(.05), 'D6 D6', .08, .6, 1.0) + [(1.0, mech(.9), .6), (.35, sweep(300, 4200, 1.0, .97), .4), (1.35, thump(200, 48, .4), 1.2), (1.35, bolt(), 1), (1.35, glass(.9), .4), (1.44, mech(1.5, .02), .9)] + seq(P(.9, .4), 'D5 F#5+A5', .15, .4, 1.85)),
 'win':           ('finale', lambda: [(0, thump(220, 65, .2), 1), (0, bolt(), .7), (.0, ping('D5', .5, .5), .6), (.17, ping('F#5', .5, .5), .6), (.34, ping('A5', .5, .5), .6), (.56, thump(220, 65, .28), 1), (.56, mech(1.1), .7)] + seq(P(1.0, .4), 'D5+A5+D6', .1, .5, .56) + [(.3, sweep(600, 6000, .28, .95), .35)]),
 'loss':          ('finale', lambda: [(0, thump(120, 45, .3), 1), (0, ping('D5', .6, .3), .55), (.24, ping('Bb4', .6, .3), .55), (.5, ping('G4', .9, .3), .7), (.5, thump(110, 42, .35), .9), (.05, sweep(2200, 200, 1.1, .1), .35)]),
 'missed':        ('normal', lambda: seq(B(.13), 'E5 E5', .2, .55) + [(.42, beep('Bb4', .34), .6), (.42, thump(120, 50, .2), .8)]),
 'rank_up':       ('finale', lambda: [(i * .07, mech(1.4 - i * .1, .008), .5) for i in range(6)] + seq(P(.4, .4), 'D5 A5', .21, .5) + [(.46, thump(230, 65, .3), 1), (.46, bolt(), .6)] + seq(P(1.1, .45), 'F#5+A5+D6', .1, .5, .55)),
 'rank_down':     ('normal', lambda: [(i * .09, mech(.9 + i * .16, .01), .7) for i in range(4)] + seq(P(.4, .3), 'A5 E5', .18, .45) + [(.4, ping('B4', .7, .3), .7), (.4, thump(120, 50, .22), .9)]),
 'invite':        ('alert', lambda: [(0, sweep(1500, 5000, .09, .5), .5)] + seq(B(.065), 'D5 A5', .085, .55, .05) + seq(B(.065), 'D5 A5', .085, .55, .33) + [(.05, mech(1), .5), (.33, mech(1), .5), (.5, mech(1.3), .5)]),
 'invite_sent':   ('small', lambda: [(0, mech(1, .007), .8), (.03, sweep(900, 5200, .16, .5), .55), (.13, beep('A5', .04), .3)]),
 'party_join':    ('normal', lambda: [(0, bolt(), .9)] + seq(B(.055), 'A4 E5', .075, .5, .12)),
 'party_leave':   ('small', lambda: seq(B(.055), 'E5 A4', .075, .5) + [(.16, mech(1.5, .012), .8)]),
 'mission_done':  ('normal', lambda: [(0, mech(1.1), .8), (.09, mech(.85), .9), (.12, ping('A5', .5, .5), .7), (.12, thump(200, 80, .09), .6), (.24, ping('E6', .5, .3), .35)]),
 'reward_claimed':('normal', lambda: [(0, bolt(), 1), (.12, sweep(700, 6500, .22, .9), .5), (.33, thump(210, 70, .16), .9)] + seq(P(.7, .5), 'D5+A5', .1, .55, .33)),
 'level_up':      ('finale', lambda: seq(B(.06), 'A4 D5 E5', .085, .5) + [(.27, bolt(), .8), (.36, thump(220, 65, .25), 1)] + seq(P(.9, .5), 'A5+D5+E6', .1, .5, .36)),
 'card_equipped': ('small', lambda: [(0, sweep(1200, 4200, .1, .6), .5), (.085, mech(1.05, .013), 1), (.085, ping('D6', .2, .2), .22)]),
 'report_sent':   ('small', lambda: [(0, mech(1.3, .01), .9), (.1, beep('E5', .05), .4), (.17, beep('E5', .05), .4)]),
}

ARENA = {
 'searching':     ('small', lambda: [(0, sweep(300, 3200, .4, .85), .5)] + seq(S(.22, 3500), 'D4 A4', .15, .7, .12) + [(.27, stab('D3', .35, 1800), .6)]),
 'leaving':       ('small', lambda: seq(S(.2, 3200), 'A4 D4', .13, .75) + [(.02, sweep(3000, 280, .42, .15), .45)]),
 'queue_ended':   ('normal', lambda: seq(S(.22, 2600), 'A4 G4', .16, .65) + [(.32, stab('D4', .5, 1800), .75), (.32, stab('D3', .5, 1200), .6), (.3, sweep(1800, 200, .6, .1), .35)]),
 'mode':          ('tick', lambda: [(0, stab('D5', .035, 5000), 1), (0, thump(240, 140, .02), .3)]),
 'found':         ('alert', lambda: [(0, sweep(250, 5200, .42, .97), .75), (.42, hit(.35), 1)] + seq(S(.3, 8000), 'D4+A4+D5', .1, .5, .42) + seq(S(.14, 7000), 'A4+D5 A4+D5', .12, .5, .74) + seq(S(.55, 9000, close=.2), 'D5+F#5+A5+D4', .1, .45, .98) + [(.98, hit(.3), .8)]),
 'you_accept':    ('normal', lambda: seq(S(.16, 8000), 'D5 A5', .06, .7) + [(0, thump(200, 80, .09), .8), (.05, sweep(2500, 8000, .2, .2), .25)]),
 'player_accept': ('tick', lambda: [(0, stab('A5', .06, 7000, voices=3), 1), (0, thump(260, 150, .025), .35)]),
 'countdown':     ('small', lambda: [(0, stab('D5', .08, 5500), .8), (0, stab('D4', .08, 3000), .6), (0, thump(180, 80, .05), .6)]),
 'cancelled':     ('normal', lambda: seq(S(.18, 4500), 'F4+A4 E4+G4', .15, .6) + [(.3, stab('D4', .5, 2200), .7), (.3, stab('D3', .5, 1500), .6), (.28, sweep(2600, 200, .6, .08), .45)]),
 'accepted':      ('normal', lambda: seq(S(.16, 6500), 'D4+A4 E4+B4', .11, .55) + seq(S(.55, 8500, close=.18), 'F#4+D5+A5', .1, .55, .24) + [(.24, hit(.28), .75), (.0, sweep(500, 4500, .25, .95), .35)]),
 'map_vote':      ('small', lambda: [(0, stab('F#4', .12, 6000), .7), (.05, stab('A4', .16, 7000), .8), (0, thump(190, 90, .06), .6)]),
 'map_picked':    ('normal', lambda: [(i * .055, stab('A5' if i % 2 else 'D5', .04, 5000, voices=3), .3 + .06 * i, (-1) ** i * .5) for i in range(6)] + seq(S(.5, 8000, close=.16), 'D4+A4+D5', .1, .55, .35) + [(.35, hit(.3), .9)]),
 'room_ready':    ('alert', lambda: seq(S(.1, 7500), 'D5+D4 D5+D4 D5+D4', .1, .6) + seq(S(.55, 9000, close=.22), 'A5+A4+D5', .1, .55, .34) + [(.34, hit(.32), .9), (0, sweep(300, 4200, .34, .97), .45)]),
 'player_joined': ('tick', lambda: seq(S(.05, 6000, voices=3), 'E5 A5', .045, .9)),
 'join_warning':  ('alert', lambda: seq(S(.11, 8000), 'Eb5+A4 D5+A4 Eb5+A4 D5+A4', .125, .65) + [(0, thump(170, 60, .16), .8), (.25, thump(170, 60, .16), .8)]),
 'close_vote':    ('small', lambda: [(0, stab('A4', .12, 4500), .8), (.06, stab('F#4', .16, 3500), .8), (0, thump(170, 80, .06), .5)]),
 'closed':        ('normal', lambda: seq(S(.6, 2600, close=.25), 'D4+A3', .1, .7) + [(0, hit(.3), .7), (.02, sweep(3500, 160, .9, .05), .5)]),
 'cheater':       ('finale', lambda: [(at, stab('A5', .05, 7000, voices=3), .6 + .4 * at, (-1) ** i * .5) for i, at in enumerate((0, .3, .55, .75, .89))]
    + [(.18, glitch(.09), .34, -.6), (.44, glitch(.1), .4, .6), (.68, glitch(.08), .44, -.4), (.82, glitch(.12), .48, .4)] + seq(S(.07, 9000, voices=3), 'D6+Eb6 D6+Eb6', .08, .8, 1.0)
    + [(.3, sweep(220, 7500, 1.05, .97), .65), (1.16, glitch(.17, .008), .3), (1.35, hit(.6), 1.5), (1.35, thump(120, 40, .5, 2.6), 1.1), (1.35, bolt(), .8), (1.35, glass(1.2), .85)]
    + seq(S(.7, 5000, shut=260, close=.2, dur=1.6), 'D3+A3+D4', .1, .55, 1.35) + seq(S(.75, 9500, close=.3, dur=1.6), 'F#4+A4 A4+D5+F#5', .14, .42, 1.88)),
 'win':           ('finale', lambda: [(0, hit(.35), .9)] + seq(S(.2, 7500), 'D4+A4 D4+A4', .13, .55) + seq(S(.25, 8000), 'G4+B4+D5', .1, .5, .3) + seq(S(.25, 8500), 'A4+C#5+E5', .1, .5, .52) + [(.45, sweep(400, 6500, .3, .97), .5), (.76, hit(.45), 1)] + seq(S(1.0, 9500, close=.45, dur=2.6), 'D4+A4+D5+F#5+A5', .1, .5, .76)),
 'loss':          ('finale', lambda: [(0, hit(.4), .7)] + seq(S(.5, 3000, close=.2), 'D4+A4 C4+G4', .3, .6) + seq(S(1.1, 2400, close=.4, dur=2.4), 'Bb3+F4+D4', .1, .6, .62) + [(.6, sweep(1600, 140, 1.4, .1), .4)]),
 'missed':        ('normal', lambda: seq(S(.16, 3500), 'F4+B4 F4+B4', .17, .6) + seq(S(.6, 2200, close=.2), 'E4+Bb3', .1, .65, .36) + [(.36, hit(.25), .6)]),
 'rank_up':       ('finale', lambda: [(0, sweep(250, 7500, .62, .97), .6)] + seq(S(.13, 6500), 'D4 F#4 A4 D5 F#5 A5', .095, .5, 0, .1) + [(.62, hit(.45), 1)] + seq(S(1.0, 10000, close=.45, dur=2.5), 'D4+A4+D5+F#5+D6', .1, .45, .62)),
 'rank_down':     ('normal', lambda: seq(S(.2, 4500), 'A5 F#5 D5', .12, .6) + seq(S(.8, 2200, close=.3), 'B3+F#4', .1, .65, .38) + [(.36, sweep(2600, 170, .9, .06), .45)]),
 'invite':        ('small', lambda: seq(S(.1, 4200, voices=3), 'A4 D5', .09, .7)),
 'invite_sent':   ('small', lambda: [(0, stab('A4', .1, 6000), .7), (.02, sweep(700, 7000, .24, .55), .5), (.07, stab('E5', .13, 7000), .6)]),
 'party_join':    ('small', lambda: seq(S(.09, 6500), 'A4 D5', .06, .65) + seq(S(.16, 7500), 'F#5+A4', .1, .6, .12) + [(.12, thump(190, 80, .06), .5)]),
 'party_leave':   ('small', lambda: seq(S(.16, 4500), 'F#5 D5 A4', .08, .7) + [(.1, sweep(2800, 400, .35, .15), .3)]),
 'mission_done':  ('normal', lambda: seq(S(.13, 7500), 'A4 E5', .08, .6) + seq(S(.5, 9000, close=.18), 'A5+C#5+E5', .1, .5, .17) + [(.17, hit(.22), .55)]),
 'reward_claimed':('normal', lambda: [(0, sweep(400, 7500, .3, .97), .55)] + seq(S(.6, 9500, close=.25), 'D5+F#5+A5+D4', .1, .5, .3) + [(.3, hit(.32), .85)] + seq(S(.1, 9000, voices=3), 'D6 A5 D6', .09, .2, .42)),
 'level_up':      ('finale', lambda: seq(S(.18, 6500), 'G4+D4 A4+E4 B4+F#4', .13, .55) + seq(S(.85, 9500, close=.35), 'D5+A4+F#5+A5', .1, .5, .41) + [(.41, hit(.4), .95), (.05, sweep(400, 5500, .36, .97), .4)]),
 'card_equipped': ('small', lambda: [(0, sweep(900, 5500, .13, .8), .5), (.1, stab('D5', .16, 7500), .7), (.1, stab('A5', .16, 7500), .5), (.1, thump(200, 90, .07), .6)]),
 'report_sent':   ('small', lambda: seq(S(.12, 4500), 'D4 E4 A4', .075, .7)),
}
# Claiming mission XP. Each claim soon after the last plays the next one, a step up a major pentatonic.
for i, k in enumerate((0, 2, 4, 7, 9)):
    SOFT[f'xp_{i + 1}'] = ('normal', lambda k=k: seq(W(.1), up('D5 F#5 A5', k), .045, .6) + seq(K(.5, 1.4), up('D5+A5+D6', k), .1, .5, .135) + seq(W(.12), up('F#6 A6', k), .06, .25, .2))
    TACTICAL[f'xp_{i + 1}'] = ('normal', lambda k=k: [(0, mech(1.1), .8), (.05, mech(.9), .9), (.09, thump(210, 80, .09), .7)] + seq(P(.5, .5), up('D5+A5 D6', k), .08, .5, .09))
    # A click under the finger, three quick notes up, then a bright hit with coins ringing out over it.
    ARENA[f'xp_{i + 1}'] = ('normal', lambda k=k: [(0, mech(.9, .007), .45), (0, sweep(900, 8000, .15, .95), .3)]
        + seq(S(.07, 8000, voices=3), up('D5 F#5 A5', k), .045, .5, 0, .12)
        + seq(S(.34, 10000, close=.2), up('D5+A5+D6', k), .1, .42, .14) + [(.14, thump(230, 78, .1), .9)]
        + [(.14 + i * .055, ping(n, .22, .35), .3 - .05 * i, (-1) ** i * .45) for i, n in enumerate(up('D6 A6 D7', k).split())])
KITS = {'soft': (SOFT, .2, .75, 4200, .7), 'tactical': (TACTICAL, .13, .45, 5200, .3), 'arena': (ARENA, .2, .95, 6000, .5)}  # echo, its seconds and brightness, air


def render(event, style):
    global rng
    kit, wet, rt, bright, air = KITS[style]
    rng = np.random.default_rng(zlib.crc32(f'{event}/{style}'.encode()))  # the same file every run
    level, parts = kit[event]
    return mix(parts(), wet, rt, bright, level, air)


def write(job):
    out, event, style = job
    x = render(event, style)
    with wave.open(str(out / f'{event}_{style}.wav'), 'wb') as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(R)
        w.writeframes(np.round(x.T * 32767).astype('<i2').tobytes())


if __name__ == '__main__':
    app = sys.argv[1] == '--app'
    out = Path(sys.argv[-1]); out.mkdir(parents=True, exist_ok=True)
    assert SOFT.keys() == TACTICAL.keys() == ARENA.keys()
    with tempfile.TemporaryDirectory() as made, Pool() as pool:
        to = Path(made) if app else out
        pool.map(write, [(to, event, style) for event, style in PICKED.values()] if app else
                 [(to, event, style) for style in STYLES for event in SOFT])
        for cue, (event, style) in PICKED.items() if app else ():
            subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', str(to / f'{event}_{style}.wav'), '-b:a', '192k',
                            '-map_metadata', '-1', str(out / f'com_{cue}.mp3')], check=True)
