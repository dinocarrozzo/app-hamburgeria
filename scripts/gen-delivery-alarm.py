#!/usr/bin/env python3
"""Genera i suoni dell'allarme «nuova consegna» dell'app rider (Fase 3, decisions §31.2 e §32).

1) `new_delivery_alarm_v1.wav` (canale Android `new_deliveries_v1`): SIRENA CONTINUA di 45,0 s, mono,
   22 050 Hz, PCM 16 bit (~1,98 MB). Tre toni che si alternano ogni 0,2 s, 1 800 -> 2 400 -> 3 000 Hz
   (salita a «scaletta», un periodo di 0,6 s): è DIVERSA dalla sirena dello staff (due toni, 2 400 e
   3 000 Hz ogni 0,25 s) così il rider non le confonde. Nessun silenzio: ogni tono è sostenuto
   (decadimento lieve, attacco di 2 ms e rilascio di 4 ms solo contro i «click») e arriva fino al
   successivo. Ogni tono ha fondamentale + armoniche (x2, x3, x4 solo se sotto i 10 kHz, per non
   produrre aliasing a 22,05 kHz) + una parziale inarmonica da campana. L'onda è «riempita» con una
   saturazione dolce (tanh) calcolata a 88 200 Hz (4x) e riportata a 22 050 Hz con un passa-basso
   (le armoniche della saturazione non ripiegano nella banda udibile) e normalizzata a -1 dBFS
   (picco 0,891 del fondo scala: nessun clipping). Il segnale è periodico: si calcola un solo
   periodo in modo circolare e lo si ripete 75 volte (45,0 s), con 10 ms di dissolvenza in coda.
   Il suono finisce con la durata del file; la ripetizione fino alla presa della consegna la fa il
   server con i rinvii (`unclaimed_reminder_seconds`, ripiego 40 s, minore della durata del suono).

2) `delivery_alert_inapp.wav` (asset dell'app, allarme con l'app aperta): lo stesso periodo ripetuto
   2 volte (1,2 s), SENZA dissolvenza, così in ciclo (audioplayers, ReleaseMode.loop) non fa click.

Il volume reale lo decide il telefono (volume sveglia, vedi README). Solo libreria standard, nessun
download, nessun materiale con copyright, risultato deterministico (stessi byte a ogni esecuzione).

Uso: python3 scripts/gen-delivery-alarm.py [--inapp] [percorso.wav]   (--help: questo testo)
Predefinito: apps/rider/android/app/src/main/res/raw/new_delivery_alarm_v1.wav
Con --inapp: apps/rider/assets/delivery_alert_inapp.wav
Il nome `new_delivery_alarm_v1` è il `sound` di push_templates.ts e del canale in RiderApplication.kt;
res/raw/keep.xml lo protegge dalla build di rilascio. Un suono diverso richiede un NUOVO id di
canale (v2) e il vecchio file resta nel pacchetto.
"""
import math
import os
import struct
import sys
import wave

RATE = 22050
OVERSAMPLE = 4
PEAK = 10 ** (-1 / 20)           # -1 dBFS = 0,891
DRIVE = 2.2                      # saturazione dolce: più alto = onda più piena
TONE_DUR = 0.2                   # secondi per tono
FREQS = [1800.0, 2400.0, 3000.0]
CYCLE = TONE_DUR * len(FREQS)    # 0,6 s
CYCLES = 75                      # 75 x 0,6 s = 45,0 s
INAPP_CYCLES = 2                 # 1,2 s
TAIL_FADE = 0.010                # dissolvenza finale (solo il file del canale)
MAX_PARTIAL_HZ = 10000.0         # niente armoniche vicine a Nyquist (11 025 Hz)
FIR_TAPS = 8 * OVERSAMPLE + 1    # passa-basso per la decimazione (finestra di Blackman)
FIR_CUTOFF = 10000.0             # Hz
# (rapporto, ampiezza, decadimento 1/s); decadimenti lievi: il tono resta pieno fino al successivo
PARTIALS = [(1.0, 1.0, 1.5), (2.0, 0.6, 2.0), (3.0, 0.45, 2.5), (4.0, 0.3, 3.0), (2.76, 0.3, 4.0)]


def tone(t: float, freq: float) -> float:
    attack = min(1.0, t / 0.002)
    release = min(1.0, (TONE_DUR - t) / 0.004)
    v = 0.0
    for ratio, amp, decay in PARTIALS:
        f = freq * ratio
        if f < MAX_PARTIAL_HZ:
            v += amp * math.exp(-decay * t) * math.sin(2 * math.pi * f * t)
    return v * attack * release


def render_cycle() -> list:
    """Un periodo (0,6 s) a 22 050 Hz, in numeri con picco -1 dBFS (indici circolari)."""
    rate_hi = RATE * OVERSAMPLE
    n_hi = int(round(CYCLE * rate_hi))
    seg = n_hi // len(FREQS)
    raw = [tone((i % seg) / rate_hi, FREQS[min(i // seg, len(FREQS) - 1)]) for i in range(n_hi)]
    peak = max(abs(x) for x in raw) or 1.0
    full = [math.tanh(DRIVE * x / peak) for x in raw]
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


def render(cycles: int, fade: bool) -> list:
    pcm = [int(round(x * 32767)) for x in render_cycle()] * cycles
    if fade:
        n = int(TAIL_FADE * RATE)
        for i in range(n):
            pcm[len(pcm) - 1 - i] = int(round(pcm[len(pcm) - 1 - i] * i / n))
    return pcm


def main() -> None:
    args = sys.argv[1:]
    if args and args[0] in ('-h', '--help'):
        print(__doc__.strip())
        return
    inapp = bool(args) and args[0] == '--inapp'
    if inapp:
        args = args[1:]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    default = ('apps/rider/assets/delivery_alert_inapp.wav' if inapp
               else 'apps/rider/android/app/src/main/res/raw/new_delivery_alarm_v1.wav')
    out = args[0] if args else os.path.join(root, default)
    pcm = render(INAPP_CYCLES, False) if inapp else render(CYCLES, True)
    assert max(abs(x) for x in pcm) <= 32767 * PEAK + 1, 'clipping'
    if os.path.dirname(out):
        os.makedirs(os.path.dirname(out), exist_ok=True)
    with wave.open(out, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b''.join(struct.pack('<h', x) for x in pcm))
    pk = max(abs(x) for x in pcm)
    rms = math.sqrt(sum(x * x for x in pcm) / len(pcm))
    print(out, len(pcm), 'campioni', f'{len(pcm) / RATE:.1f} s', f'picco {20 * math.log10(pk / 32768):.2f} dBFS', f'RMS {20 * math.log10(rms / 32768):.1f} dBFS')


if __name__ == '__main__':
    main()
