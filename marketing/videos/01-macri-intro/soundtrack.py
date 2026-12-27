"""Original music and effects for the intro, made in code, under the voice. Writes sound.wav (48 kHz stereo)."""
import wave
import os, sys
from pathlib import Path
import numpy as np
from scipy.signal import butter, resample_poly, sosfilt
here, R, LEN = Path(__file__).parent, 48000, 131.6
# SHORT=2 makes the sound of Short 2: the parts of the full video, in clip time.
SHORT = int(os.environ.get("SHORT", 0))
parts = [[0, LEN, LEN]]
if SHORT:
    sys.path.insert(0, str(here / "shorts"))
    from make import CLIPS
    parts = CLIPS[SHORT]
    LEN = sum(b - a for a, b, _ in parts)
def clip_time(x):
    s = 0
    for a, b, _ in parts:
        if a <= x < b: return s + x - a
        s += b - a
def full_time(u):
    s = 0
    for a, b, _ in parts:
        if u < s + b - a: return a + u - s
        s += b - a
    return parts[-1][1]
N = int(R * LEN)
rng = np.random.default_rng(7)
music, fx = np.zeros((N, 2)), np.zeros((N, 2))
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
def put(bus, t, x, gain, pan=0.0):
    i = int(t * R)
    x = x[:max(0, N - i)]
    bus[i:i + len(x), 0] += x * gain * np.cos((pan + 1) * np.pi / 4)
    bus[i:i + len(x), 1] += x * gain * np.sin((pan + 1) * np.pi / 4)
def band(x, lo, hi):
    return sosfilt(butter(2, [lo, hi], "band", fs=R, output="sos"), x)
T = lambda s: np.arange(int(s * R)) / R
def pad(m, s):
    t = T(s)
    x = sum(np.sin(2 * np.pi * hz(m) * d * t + k) + .3 * np.sin(4 * np.pi * hz(m) * d * t) for k, d in enumerate((.997, 1, 1.003)))
    return x * np.minimum(1, t / .5) * np.minimum(1, (s - t) / .6)
def pluck(m):
    t = T(.9)
    return (np.sin(2 * np.pi * hz(m) * t) + .35 * np.sin(4 * np.pi * hz(m) * t) * np.exp(-9 * t)) * np.exp(-5.5 * t) * np.minimum(1, t / .004)
def kick():
    t = T(.28)
    return np.sin(2 * np.pi * (48 * t + 5.5 * (1 - np.exp(-24 * t)))) * np.exp(-13 * t)
def hat():
    t = T(.06)
    return band(rng.standard_normal(len(t)), 6500, 14000) * np.exp(-70 * t)
BEAT = 60 / 104
BAR = 4 * BEAT
chords = [(50, 57, 62, 66, 69), (47, 54, 59, 62, 66), (43, 50, 55, 59, 66), (45, 52, 57, 61, 64)]
dark = [(47, 54, 59, 62, 66), (43, 50, 55, 59, 62)]
START = clip_time(12.35) or 0  # the logo lands here
for k in range(3 if START else 0):  # the problem: only a low, uneasy pad
    for m in dark[k % 2]:
        put(music, k * 4.1, pad(m, 4.6), .022, (m % 5 - 2) / 4)
bar, t = 0, START
while t < LEN - 1:
    c = chords[bar % 4]
    quiet = 107.8 < full_time(t) < 115.2  # privacy: no beat
    last = t > LEN - 3
    for m in c:
        put(music, t, pad(m, min(BAR + .5, LEN - t)), .018, (m % 5 - 2) / 4)
    put(music, t, pad(c[0] - 12, min(BAR, LEN - t)), .03)
    for s in range(8):
        at = t + s * BEAT / 2
        if at > LEN - 2.2: break
        put(music, at, pluck(c[1 + (s * 3 + bar) % 4] + 12), .035 if quiet else .05, .5 * (-1) ** s)
        if not quiet and not last:
            if s % 2 == 0: put(music, at, kick(), .16 if s % 4 == 0 else .09)
            else: put(music, at, hat(), .05, .3)
    t += BAR; bar += 1
def whoosh(s=.55):
    t = T(s); x = rng.standard_normal(len(t))
    return (band(x, 300, 1400) * (1 - t / s) + band(x, 1500, 6000) * t / s) * np.sin(np.pi * t / s) ** 2
def pop(m=79):
    t = T(.16)
    return np.sin(2 * np.pi * hz(m) * t * (1 + .5 * np.exp(-40 * t))) * np.exp(-26 * t)
def click():
    t = T(.03)
    return band(rng.standard_normal(len(t)), 1800, 7000) * np.exp(-220 * t)
def thud():
    t = T(.5)
    return np.sin(2 * np.pi * (52 * t + 3 * (1 - np.exp(-18 * t)))) * np.exp(-7 * t)
def bell(m):
    t = T(1.8)
    return (np.sin(2 * np.pi * hz(m) * t) + .5 * np.sin(2 * np.pi * hz(m) * 2.01 * t) * np.exp(-3 * t)) * np.exp(-2.6 * t)
def effect(x, sound, gain, pan=0.0):
    u = clip_time(x)
    if u is not None: put(fx, u, sound, gain, pan)
joins = np.cumsum([b - a for a, b, _ in parts])[:-1]
for u in joins: put(fx, max(0, u - .15), whoosh(), .10)
for x in (11.7, 19.55, 30.45, 39.9, 44.9, 51.0, 63.05, 65.9, 72.7, 77.05, 85.8, 94.7, 100.4, 107.8, 112.3, 115.7): effect(x, whoosh(), .10, rng.uniform(-.4, .4))
for x in (42.95, 128.35): effect(x, whoosh(.8), .12)
for x in (5.7, 22.75, 23.95, 24.95, 26.35, 27.45, 28.75, 34.85, 35.35, 36.75, 37.1, 37.45, 42.35, 45.9, 48.15, 64.6, 73.65, 75.35, 84.8, 85.15, 96.2, 99.3, 125.2, 127.05): effect(x, click(), .5)
for i, x in enumerate((3.55, 17.0, 17.9, 19.25, 29.3, 29.42, 29.54, 29.66, 31.75, 33.05, 58.5, 58.8, 68.45, 69.5, 70.25, 71.5, 79.6, 80.3, 87.65, 88.6, 89.7, 90.95, 92.4, 93.45, 94.15, 94.6, 104.2, 117.0, 118.5, 122.45, 126.1)): effect(x, pop(74 + (i * 5) % 12), .09)
for x in (6.5, 9.4): effect(x, thud(), .32)
for x, m in ((13.55, 78), (13.63, 81), (103.05, 78), (103.13, 83), (128.8, 74), (128.88, 78), (128.96, 81)): effect(x, bell(m), .06)
with wave.open(str(here / "voice.wav")) as v:
    voice = np.frombuffer(v.readframes(v.getnframes()), np.int16) / 32768
    voice = resample_poly(voice, 160, 147) if v.getframerate() == 44100 else resample_poly(voice, R, v.getframerate())
full = np.zeros(N)
for a, b, _ in parts:
    if a > 129.2: continue  # the closing card has no words
    piece = voice[int(a * R):int(b * R)].copy()
    edge = R // 100
    piece[:edge] *= np.linspace(0, 1, edge); piece[-edge:] *= np.linspace(1, 0, edge)
    i = int(clip_time(a) * R); piece = piece[:N - i]
    full[i:i + len(piece)] += piece
# The music steps back while somebody speaks: 40 ms down, 400 ms up.
step = R // 100
level = np.array([np.sqrt((full[i:i + step] ** 2).mean()) for i in range(0, N, step)])
env, e = [], 0.0
for l in level:
    k = min(1, l / .03); e += (k - e) * (.25 if k > e else .025); env.append(e)
duck = 1 - .6 * np.interp(np.arange(N), np.arange(len(env)) * step, env)[:, None]
fade = np.interp(np.arange(N) / R, [0, 1, LEN - 1.8, LEN], [0, 1, 1, 0])[:, None]
speech = np.repeat(full[:, None], 2, 1)
bed = (music * duck + fx * (1 - .35 * (1 - duck) / .6)) * fade
mix = speech + bed
mix *= .9 / np.abs(mix).max()
db = lambda x: 20 * np.log10(np.sqrt((x ** 2).mean()) + 1e-9)
talk = np.repeat(np.interp(np.arange(N), np.arange(len(env)) * step, env) > .7, 2).reshape(-1, 2)
print(f"voice {db(speech[talk]):.1f} dB, music and effects under it {db(bed[talk]):.1f} dB, music alone {db(bed[~talk]):.1f} dB")
with wave.open(str(here / (f"shorts/sound-{SHORT}.wav" if SHORT else "sound.wav")), "wb") as o:
    o.setnchannels(2); o.setsampwidth(2); o.setframerate(R); o.writeframes((mix * 32767).astype(np.int16).tobytes())
