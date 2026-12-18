#!/usr/bin/env python3
"""Genera il suono della notifica "nuovo ordine" dell'app Android dei tablet.

Arpeggio ascendente di 3 note (Do6 - Mi6 - Sol6, l'ultima tenuta), ~1,2 s, mono, 22 050 Hz,
PCM 16 bit, volume alto ma senza clipping. Solo libreria standard, nessun download,
risultato deterministico (stessi byte a ogni esecuzione).

Uso: python3 scripts/gen-new-order-sound.py [percorso.wav]   (--help: questo testo)
Predefinito: apps/admin/android/app/src/main/res/raw/new_order.wav
(il nome deve restare `new_order`: era il `sound` del canale `new_orders` (v1); dal canale `new_orders_v2` si usa gen-new-order-alarm.py).
"""
import math
import os
import struct
import sys
import wave

RATE = 22050
PEAK = 0.89  # ~ -1 dBFS
# (frequenza Hz, inizio s, durata s)
NOTES = [(1046.50, 0.00, 0.30), (1318.51, 0.27, 0.30), (1567.98, 0.54, 0.66)]
TOTAL = 1.20


def envelope(t: float, dur: float) -> float:
    attack, release = 0.008, 0.12
    if t < 0 or t > dur:
        return 0.0
    if t < attack:
        return t / attack
    if t > dur - release:
        return max(0.0, (dur - t) / release)
    return 1.0 - 0.25 * (t - attack) / dur  # leggero calo, suono "campanello"


def sample(t: float) -> float:
    v = 0.0
    for freq, start, dur in NOTES:
        local = t - start
        e = envelope(local, dur)
        if e == 0.0:
            continue
        # fondamentale + armoniche: timbro brillante, si sente anche in una cucina rumorosa
        v += e * (math.sin(2 * math.pi * freq * local)
                  + 0.45 * math.sin(2 * math.pi * 2 * freq * local)
                  + 0.20 * math.sin(2 * math.pi * 3 * freq * local))
    return v


def main() -> None:
    args = sys.argv[1:]
    if args and args[0] in ('-h', '--help'):
        print(__doc__.strip())
        return
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    # Un argomento è il percorso di uscita solo se non è un'opzione (non inizia con "--").
    out = args[0] if args and not args[0].startswith('--') else os.path.join(
        root, 'apps/admin/android/app/src/main/res/raw/new_order.wav')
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
    print(f'{out}: {n / RATE:.2f} s, {os.path.getsize(out)} byte')


if __name__ == '__main__':
    main()
