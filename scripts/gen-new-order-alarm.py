#!/usr/bin/env python3
"""Genera il suono INSISTENTE della notifica "nuovo ordine" (canale Android `new_orders_v2`).

~10 s, mono, 22 050 Hz, PCM 16 bit: un "din-don" a campanello (Sol6 poi Do6, armoniche
inarmoniche con decadimento esponenziale, come una campana) ripetuto 8 volte a intervalli di
1,25 s, picco a -0,5 dBFS (il più forte possibile senza clipping: il volume lo decide il tablet).
Solo libreria standard, nessun download, nessun materiale con copyright, risultato
deterministico (stessi byte a ogni esecuzione).

Uso: python3 scripts/gen-new-order-alarm.py [percorso.wav]   (--help: questo testo)
Predefinito: apps/admin/android/app/src/main/res/raw/new_order_alarm.wav
(il nome deve restare `new_order_alarm`: è il `sound` di push_templates.ts e del canale
`new_orders_v2` in StaffApplication.kt; res/raw/keep.xml lo protegge dalla build di rilascio).
"""
import math
import os
import struct
import sys
import wave

RATE = 22050
PEAK = 0.94
REPEATS = 8
PERIOD = 1.25          # secondi fra l'inizio di un "din-don" e il successivo
TOTAL = REPEATS * PERIOD  # 10 s
# (frequenza Hz, inizio nel gruppo s, durata s)
STRIKES = [(1567.98, 0.00, 0.55), (1046.50, 0.30, 0.90)]
PARTIALS = [(1.0, 1.0, 5.0), (2.0, 0.55, 7.0), (2.76, 0.35, 9.0), (4.07, 0.15, 12.0)]  # (rapporto, ampiezza, decadimento)


def strike(t: float, freq: float, dur: float) -> float:
    if t < 0 or t > dur:
        return 0.0
    attack = min(1.0, t / 0.004)
    release = min(1.0, (dur - t) / 0.05)
    v = 0.0
    for ratio, amp, decay in PARTIALS:
        v += amp * math.exp(-decay * t) * math.sin(2 * math.pi * freq * ratio * t)
    return v * attack * release


def sample(t: float) -> float:
    local = t % PERIOD
    return sum(strike(local - start, f, dur) for f, start, dur in STRIKES)


def main() -> None:
    args = sys.argv[1:]
    if args and args[0] in ('-h', '--help'):
        print(__doc__.strip())
        return
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = args[0] if args else os.path.join(root, 'apps/admin/android/app/src/main/res/raw/new_order_alarm.wav')
    n = int(TOTAL * RATE)
    raw = [sample(i / RATE) for i in range(n)]
    peak = max(abs(x) for x in raw) or 1.0
    scale = PEAK * 32767 / peak
    frames = b''.join(struct.pack('<h', int(round(x * scale))) for x in raw)
    if os.path.dirname(out):
        os.makedirs(os.path.dirname(out), exist_ok=True)
    with wave.open(out, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(frames)
    print(out, n, 'campioni', f'{TOTAL:.1f} s')


if __name__ == '__main__':
    main()
