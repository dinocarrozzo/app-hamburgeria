#!/usr/bin/env python3
"""Genera i suoni della notifica "nuovo ordine" dello staff.

PREDEFINITO: `new_order_alarm_v4.wav` (canale Android `new_orders_v4`, decisions §29), SIRENA CONTINUA:
~45 s, mono, 22 050 Hz, PCM 16 bit (~2 MB). Due toni che si alternano ogni 0,25 s, 2 400 Hz e
3 000 Hz (la banda in cui l'orecchio è più sensibile e che attraversa il rumore di un locale),
senza alcun silenzio: ogni tono è sostenuto (decadimento lieve, attacco di 2 ms e rilascio di 4 ms
solo per evitare i "click") e arriva fino al tono successivo. Ogni tono ha fondamentale + armoniche
(x2, x3, x4 solo se sotto i 10 kHz, per non produrre aliasing a 22,05 kHz) + una parziale
inarmonica da campana. Poi l'onda è "riempita" con una saturazione dolce (tanh), calcolata a
88 200 Hz (4x) e riportata a 22 050 Hz con un filtro passa-basso (così le armoniche della
saturazione non ripiegano nella banda udibile), e normalizzata a -1 dBFS (picco 0,891 del fondo
scala: nessun clipping). Il segnale è periodico (0,5 s = un tono alto + uno basso): si calcola un
solo periodo in modo circolare e lo si ripete 90 volte (45,0 s), con 10 ms di dissolvenza in coda.
Il suono finisce con la durata del file; la ripetizione fino all'accettazione la fa il server con i
rinvii di sicurezza (`unseen_reminder_seconds`, consigliato 45).

Con `--v3` genera invece il suono del canale `new_orders_v3` (~4 s, 44 100 Hz, otto colpi di
campanello, decisions §28): serve solo a riprodurre il file già nel pacchetto (byte per byte).

Il volume reale lo decide il tablet (volume sveglia al massimo, vedi README).
Solo libreria standard, nessun download, nessun materiale con copyright, risultato
deterministico (stessi byte a ogni esecuzione).

Uso: python3 scripts/gen-new-order-alarm.py [--v3] [percorso.wav]   (--help: questo testo)
Predefinito: apps/admin/android/app/src/main/res/raw/new_order_alarm_v4.wav (v3: ..._v3.wav).
I nomi devono restare `new_order_alarm_v4`/`_v3`: sono il `sound` di push_templates.ts e dei canali
in StaffApplication.kt; res/raw/keep.xml li protegge dalla build di rilascio. I vecchi suoni
(new_order.wav, new_order_alarm.wav, new_order_alarm_v3.wav) NON si toccano: sono già sui tablet.
"""
import math
import os
import struct
import sys
import wave

RATE = 44100
PEAK = 10 ** (-1 / 20)      # -1 dBFS = 0,891
DRIVE = 2.2                 # saturazione dolce: più alto = onda più piena
REPEATS = 8
PERIOD = 0.5                # secondi fra un colpo e il successivo
TOTAL = REPEATS * PERIOD    # 4 s
STRIKE_DUR = 0.46           # ogni colpo si spegne prima del successivo
FREQS = [2400.0, 3000.0]    # alternati
# (rapporto, ampiezza, decadimento 1/s)
PARTIALS = [(1.0, 1.0, 5.0), (2.0, 0.6, 6.0), (3.0, 0.45, 7.0), (4.0, 0.3, 8.0), (2.76, 0.35, 9.0)]


def strike(t: float, freq: float) -> float:
    if t < 0 or t > STRIKE_DUR:
        return 0.0
    attack = min(1.0, t / 0.002)
    release = min(1.0, (STRIKE_DUR - t) / 0.03)
    v = 0.0
    for ratio, amp, decay in PARTIALS:
        v += amp * math.exp(-decay * t) * math.sin(2 * math.pi * freq * ratio * t)
    return v * attack * release


def sample(t: float) -> float:
    k = int(t / PERIOD)
    return strike(t - k * PERIOD, FREQS[k % len(FREQS)])


def render() -> list:
    n = int(TOTAL * RATE)
    raw = [sample(i / RATE) for i in range(n)]
    peak = max(abs(x) for x in raw) or 1.0
    full = [math.tanh(DRIVE * x / peak) for x in raw]   # onda piena, |x| < 1
    peak2 = max(abs(x) for x in full) or 1.0
    return [int(round(x / peak2 * PEAK * 32767)) for x in full]


# ---------------------------------------------------------------------------
# v4: sirena continua a due toni (decisions §29)
# ---------------------------------------------------------------------------
RATE_V4 = 22050
OVERSAMPLE = 4
TONE_DUR = 0.25                  # secondi per tono
CYCLE = 2 * TONE_DUR             # un tono alto + uno basso = 0,5 s
CYCLES_V4 = 90                   # 90 x 0,5 s = 45,0 s
TAIL_FADE = 0.010                # dissolvenza finale
MAX_PARTIAL_HZ = 10000.0         # niente armoniche vicine a Nyquist (11 025 Hz)
FIR_TAPS = 8 * OVERSAMPLE + 1    # passa-basso per la decimazione (finestra di Blackman)
FIR_CUTOFF = 10000.0             # Hz
# (rapporto, ampiezza, decadimento 1/s); decadimenti lievi: il tono resta pieno fino al successivo
PARTIALS_V4 = [(1.0, 1.0, 1.5), (2.0, 0.6, 2.0), (3.0, 0.45, 2.5), (4.0, 0.3, 3.0), (2.76, 0.3, 4.0)]


def tone_v4(t: float, freq: float) -> float:
    attack = min(1.0, t / 0.002)
    release = min(1.0, (TONE_DUR - t) / 0.004)
    v = 0.0
    for ratio, amp, decay in PARTIALS_V4:
        f = freq * ratio
        if f < MAX_PARTIAL_HZ:
            v += amp * math.exp(-decay * t) * math.sin(2 * math.pi * f * t)
    return v * attack * release


def render_cycle_v4() -> list:
    """Un periodo (0,5 s) a 22 050 Hz, in interi 16 bit con picco -1 dBFS."""
    rate_hi = RATE_V4 * OVERSAMPLE
    n_hi = int(round(CYCLE * rate_hi))
    half = n_hi // 2
    raw = [tone_v4((i % half) / rate_hi, FREQS[0] if i < half else FREQS[1]) for i in range(n_hi)]
    peak = max(abs(x) for x in raw) or 1.0
    full = [math.tanh(DRIVE * x / peak) for x in raw]
    # passa-basso (sinc finestrata, guadagno 1 in continua) e decimazione, indici circolari
    mid = FIR_TAPS // 2
    fc = FIR_CUTOFF / rate_hi
    taps = []
    for k in range(FIR_TAPS):
        x = k - mid
        sinc = 2 * fc if x == 0 else math.sin(2 * math.pi * fc * x) / (math.pi * x)
        win = 0.42 - 0.5 * math.cos(2 * math.pi * k / (FIR_TAPS - 1)) + 0.08 * math.cos(4 * math.pi * k / (FIR_TAPS - 1))
        taps.append(sinc * win)
    gain = sum(taps)
    taps = [c / gain for c in taps]
    out = []
    for j in range(n_hi // OVERSAMPLE):
        c = j * OVERSAMPLE
        out.append(sum(taps[k] * full[(c + k - mid) % n_hi] for k in range(FIR_TAPS)))
    peak2 = max(abs(x) for x in out) or 1.0
    return [x / peak2 * PEAK for x in out]


def render_v4() -> list:
    cyc = render_cycle_v4()
    pcm = [int(round(x * 32767)) for x in cyc] * CYCLES_V4
    fade = int(TAIL_FADE * RATE_V4)
    for i in range(fade):
        pcm[len(pcm) - 1 - i] = int(round(pcm[len(pcm) - 1 - i] * i / fade))
    return pcm


def main() -> None:
    args = sys.argv[1:]
    if args and args[0] in ('-h', '--help'):
        print(__doc__.strip())
        return
    v3 = bool(args) and args[0] == '--v3'
    if v3:
        args = args[1:]
    rate = RATE if v3 else RATE_V4
    name = 'new_order_alarm_v3.wav' if v3 else 'new_order_alarm_v4.wav'
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = args[0] if args else os.path.join(root, 'apps/admin/android/app/src/main/res/raw', name)
    pcm = render() if v3 else render_v4()
    assert max(abs(x) for x in pcm) <= 32767 * PEAK + 1, 'clipping'
    if os.path.dirname(out):
        os.makedirs(os.path.dirname(out), exist_ok=True)
    with wave.open(out, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b''.join(struct.pack('<h', x) for x in pcm))
    pk = max(abs(x) for x in pcm)
    rms = math.sqrt(sum(x * x for x in pcm) / len(pcm))
    print(out, len(pcm), 'campioni', f'{len(pcm) / rate:.1f} s', f'picco {20 * math.log10(pk / 32768):.2f} dBFS', f'RMS {20 * math.log10(rms / 32768):.1f} dBFS')


if __name__ == '__main__':
    main()
