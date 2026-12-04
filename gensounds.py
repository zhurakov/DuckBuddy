#!/usr/bin/env python3
"""Original rubber-duck squeeze-toy synthesis for DuckBuddy.
44.1 kHz mono 16-bit WAV. No third-party samples.
"""
import os, wave
import numpy as np

SR = 44100
OUT = os.environ.get("DUCK_SOUND_OUT", os.path.join(os.path.dirname(os.path.abspath(__file__)), "sounds"))
os.makedirs(OUT, exist_ok=True)

def tvec(dur):
    return np.arange(max(1, int(round(SR * dur)))) / SR

def write(name, x, peak=0.62):
    x = np.asarray(x, dtype=np.float64)
    # tiny fade to avoid clicks
    n = min(32, len(x) // 8)
    if n:
        x[:n] *= np.linspace(0, 1, n)
        x[-n:] *= np.linspace(1, 0, n)
    m = np.max(np.abs(x)) + 1e-12
    x = x / m * peak
    # 8 ms tail already in x; keep peak moderate
    d = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    path = os.path.join(OUT, name)
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes(d.tobytes())
    return path

def one_pole_lp(x, fc):
    a = np.exp(-2 * np.pi * fc / SR)
    y = np.zeros_like(x)
    s = 0.0
    k = 1 - a
    for i, v in enumerate(x):
        s = k * v + a * s
        y[i] = s
    return y

def one_pole_hp(x, fc):
    return x - one_pole_lp(x, fc)

def biquad_bp(x, f, q):
    """RBJ band-pass (constant skirt), time-varying f (array or scalar)."""
    x = np.asarray(x, dtype=np.float64)
    f = np.full_like(x, float(f)) if np.isscalar(f) else np.asarray(f, dtype=np.float64)
    y = np.zeros_like(x)
    x1 = x2 = y1 = y2 = 0.0
    last = -1.0
    b0 = b1 = b2 = a0 = a1 = a2 = 0.0
    for i, v in enumerate(x):
        fi = float(f[i])
        if abs(fi - last) > 0.5:
            w = 2 * np.pi * max(40.0, fi) / SR
            alpha = np.sin(w) / (2 * q)
            cosw = np.cos(w)
            b0 = alpha
            b1 = 0.0
            b2 = -alpha
            a0 = 1 + alpha
            a1 = -2 * cosw
            a2 = 1 - alpha
            last = fi
        yn = (b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0
        y[i] = yn
        x2, x1 = x1, v
        y2, y1 = y1, yn
    return y

def freq_from_breakpoints(t, pts):
    """pts: list of (time_frac or abs time, hz). times in seconds if > 1? we'll use seconds."""
    xs = np.array([p[0] for p in pts], dtype=np.float64)
    ys = np.array([p[1] for p in pts], dtype=np.float64)
    return np.interp(t, xs, ys)

def env_adsr(t, a=0.006, d=0.05, s=0.65, r=0.08):
    dur = t[-1] if len(t) else 0
    e = np.zeros_like(t)
    for i, ti in enumerate(t):
        if ti < a:
            e[i] = 0 if a <= 0 else (ti / a) ** 0.7
        elif ti < a + d:
            e[i] = 1 - (1 - s) * ((ti - a) / max(d, 1e-6))
        elif ti < max(a, dur - r):
            e[i] = s
        else:
            u = (dur - ti) / max(r, 1e-6)
            e[i] = s * max(0, u) ** 1.4
    return e

def reed(freq, brightness=0.7, pulse=0.28, flutter=0.0, rng=None):
    """Reedy pulse oscillator with optional flutter (fractional FM)."""
    freq = np.asarray(freq, dtype=np.float64)
    if flutter and rng is not None:
        # slow unsteady air, ~12-18 Hz, plus a little noise
        tt = np.arange(len(freq)) / SR
        wob = 0.012 * np.sin(2 * np.pi * 14 * tt + rng.uniform(0, 6))
        wob += 0.008 * np.sin(2 * np.pi * 7.5 * tt)
        freq = freq * (1 + flutter * wob)
    ph = np.cumsum(freq) / SR  # cycles
    # pulse / narrow square via Fourier-ish odd+even harmonics, pulse-width feel
    # phase in radians
    w = 2 * np.pi * ph
    # duty-cycle pulse reconstructed from a few harmonics (avoids aliasing a bit)
    sig = np.zeros_like(freq)
    # classic cheap-whistle: strong 1,2,3 + weaker upper
    harms = [
        (1, 1.0),
        (2, 0.55 * brightness),
        (3, 0.38 * brightness),
        (4, 0.18 * brightness),
        (5, 0.12 * brightness),
        (6, 0.07 * brightness),
    ]
    # pulse-width: shift even harmonics phase a bit
    pw = pulse
    for n, amp in harms:
        if amp == 0:
            continue
        # sinc envelope for pulse spectrum
        if n > 1:
            amp *= abs(np.sinc(n * pw))
        sig += amp * np.sin(n * w)
    # soft grit of a plastic reed
    sig = np.tanh(1.6 * sig)
    return sig

def air_noise(n, rng, lo=600, hi=4500):
    x = rng.standard_normal(n)
    x = one_pole_lp(x, hi)
    x = one_pole_hp(x, lo)
    return x

def rubber_quack(
    dur=0.22,
    f_start=900,
    f_peak=1850,
    f_end=1100,
    peak_at=0.35,
    formant=1650,
    formant2=2800,
    q=3.2,
    brightness=0.75,
    air=0.18,
    flutter=0.8,
    body=0.35,
    seed=1,
    peak=0.62,
):
    """One squeeze of a rubber-duck squeaker: pitch rises with pressure, then falls on release."""
    rng = np.random.default_rng(seed)
    t = tvec(dur)
    # pitch contour: ease to peak, then fall (squeeze then release)
    t_peak = dur * peak_at
    # smoothstep-ish
    f = np.empty_like(t)
    for i, ti in enumerate(t):
        if ti <= t_peak:
            u = ti / max(t_peak, 1e-6)
            u = u * u * (3 - 2 * u)
            f[i] = f_start + (f_peak - f_start) * u
        else:
            u = (ti - t_peak) / max(dur - t_peak, 1e-6)
            u = 1 - (1 - u) ** 1.6
            f[i] = f_peak + (f_end - f_peak) * u
    osc = reed(f, brightness=brightness, pulse=0.26, flutter=flutter, rng=rng)
    # cavity / reed formants follow pitch a little
    f1 = formant * (0.85 + 0.15 * (f / max(f_peak, 1)))
    f2 = formant2 * (0.9 + 0.1 * (f / max(f_peak, 1)))
    tone = 0.72 * biquad_bp(osc, f1, q) + 0.38 * biquad_bp(osc, f2, q * 0.7)
    # a bit of the raw reed, low-passed — body of the bulb
    tone += body * one_pole_lp(osc, 2400)
    nz = air_noise(len(t), rng) * air * env_adsr(t, a=0.004, d=0.03, s=0.5, r=0.06)
    # air is louder at the squeeze peak
    air_env = np.clip((f - min(f_start, f_end)) / (abs(f_peak - min(f_start, f_end)) + 1), 0, 1)
    sig = tone + nz * (0.4 + 0.6 * air_env)
    # amplitude: fast attack, fat middle, rubbery decay
    e = env_adsr(t, a=0.007, d=0.05, s=0.72, r=max(0.05, dur * 0.32))
    # slight "wah" from the squeeze
    e *= 0.88 + 0.12 * np.sin(2 * np.pi * (2.2 / dur) * t)
    sig = one_pole_lp(sig * e, 6200)
    return sig

def concat_gap(*parts, gap=0.04):
    z = np.zeros(int(SR * gap))
    out = parts[0]
    for p in parts[1:]:
        out = np.concatenate([out, z, p])
    return out

def land_bonk(dur=0.28, seed=9, soft=False):
    """Soft rubber 'bonk' plus a tiny flex squeak — a duck landing, not a metal thud."""
    rng = np.random.default_rng(seed)
    t = tvec(dur)
    # damped low rubber bounce
    f_th = np.linspace(210 if not soft else 190, 70, len(t))
    thump = np.sin(2 * np.pi * np.cumsum(f_th) / SR)
    thump *= np.exp(-t / (0.055 if not soft else 0.07))
    # mid "poink" of the hollow body
    f_pk = np.linspace(540, 220, len(t))
    poink = np.sin(2 * np.pi * np.cumsum(f_pk) / SR)
    poink *= np.exp(-t / 0.028) * np.clip(t / 0.004, 0, 1)
    # very short flex squeak (reed flicker), quiet
    t_sq = 0.09
    nsq = int(SR * t_sq)
    fs = np.linspace(1600, 900, nsq)
    sq = reed(fs, brightness=0.45, pulse=0.3, flutter=0.4, rng=rng)
    sq = biquad_bp(sq, np.linspace(1800, 1100, nsq), 3.0)
    sq *= np.linspace(0, 1, min(80, nsq)).tolist() + [1] * (nsq - min(80, nsq))
    sq *= np.exp(-np.arange(nsq) / SR / 0.035)
    squeak = np.zeros_like(t)
    delay = int(SR * 0.012)
    end = min(len(t), delay + nsq)
    squeak[delay:end] = sq[: end - delay]
    # soft padded noise of rubber on a hard edge
    bump = one_pole_lp(rng.standard_normal(len(t)), 900)
    bump = one_pole_hp(bump, 80)
    bump *= np.exp(-t / 0.018) * 0.35
    sig = 1.0 * thump + 0.55 * poink + 0.22 * squeak + bump
    sig *= env_adsr(t, a=0.0015, d=0.04, s=0.45, r=0.10)
    sig = one_pole_lp(sig, 4200)
    return sig

# ---- click quacks: several distinct squeeze-toy voices ----
# 1 classic rising squeak-quack
q1 = rubber_quack(dur=0.23, f_start=880, f_peak=1920, f_end=1080, peak_at=0.34,
                  formant=1550, formant2=2700, brightness=0.8, air=0.16, seed=11, body=0.32)
# 2 lower, fatter "kwaak"
q2 = rubber_quack(dur=0.28, f_start=620, f_peak=1480, f_end=720, peak_at=0.30,
                  formant=1200, formant2=2300, brightness=0.7, air=0.14, q=2.8, seed=22, body=0.45)
# 3 short high wheek
q3 = rubber_quack(dur=0.15, f_start=1200, f_peak=2400, f_end=1500, peak_at=0.40,
                  formant=2000, formant2=3300, brightness=0.85, air=0.12, q=3.6, seed=33, body=0.22)
# 4 double squeeze (squeak-squeak)
qa = rubber_quack(dur=0.13, f_start=950, f_peak=1800, f_end=1200, peak_at=0.42,
                  formant=1600, formant2=2750, brightness=0.78, air=0.14, seed=44, body=0.28)
qb = rubber_quack(dur=0.16, f_start=800, f_peak=1680, f_end=900, peak_at=0.36,
                  formant=1500, formant2=2600, brightness=0.74, air=0.14, seed=45, body=0.30)
q4 = concat_gap(qa * 0.92, qb, gap=0.035)
# 5 longer descending quack (release-heavy)
q5 = rubber_quack(dur=0.30, f_start=1100, f_peak=1750, f_end=580, peak_at=0.22,
                  formant=1400, formant2=2500, brightness=0.72, air=0.17, q=3.0, seed=55, body=0.38)

write("quack1.wav", q1, 0.60)
write("quack2.wav", q2, 0.62)
write("quack3.wav", q3, 0.55)
write("quack4.wav", q4, 0.58)
write("quack5.wav", q5, 0.60)

# ---- drag / squeeze squeaks (shorter, tighter) ----
s1 = rubber_quack(dur=0.12, f_start=1300, f_peak=2300, f_end=1600, peak_at=0.45,
                  formant=1900, formant2=3200, brightness=0.82, air=0.12, flutter=0.6, seed=71, body=0.2)
s2 = rubber_quack(dur=0.15, f_start=1000, f_peak=2000, f_end=1250, peak_at=0.38,
                  formant=1700, formant2=3000, brightness=0.78, air=0.13, flutter=0.7, seed=72, body=0.25)
write("squeak1.wav", s1, 0.48)
write("squeak2.wav", s2, 0.50)

# ---- landing: soft rubber bonk + little flex squeak ----
write("land.wav", land_bonk(0.26, seed=81, soft=False), 0.52)
# a slightly softer alternate is not used in-game; keep one land, volume scaled in code

print("wrote", sorted(os.listdir(OUT)))
for fn in sorted(os.listdir(OUT)):
    p = os.path.join(OUT, fn)
    with wave.open(p) as w:
        n = w.getnframes()
        print(f"  {fn:14s} {n/SR:.3f}s  {os.path.getsize(p)} bytes")
