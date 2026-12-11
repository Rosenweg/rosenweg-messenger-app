#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Eigene Toene der App (lib/plattform/toene.dart), selbst erzeugt wie die PWA
(rosenweg-messenger/pwa/app.js: beep, alarmSound, okChime) – keine fremden
Aufnahmen, gleiche Lizenz wie die App. Neu erzeugen: python3 erzeugen.py

  neu.wav    Nachricht in einem anderen Chat (beep: 880 Hz, 0,25 s)
  leise.wav  Nachricht im offenen Chat (kurz, leiser, 660 Hz)
  alarm.wav  Notfall in der offenen App (alarmSound: Rechteck 960/620 Hz, 4 Zyklen)
  ok.wav     Bestaetigung/Entwarnung (okChime: 660 -> 880 Hz, ausklingend)
"""
import math
import os
import struct
import wave

RATE = 22050
HIER = os.path.dirname(os.path.abspath(__file__))


def schreiben(name, proben):
    with wave.open(os.path.join(HIER, name), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b''.join(struct.pack('<h', int(max(-1.0, min(1.0, p)) * 32767)) for p in proben))


def huelle(i, n, an=0.005, ab=0.03):
    """Weich ein und aus (kein Knacken)."""
    t = i / RATE
    rest = (n - i) / RATE
    return min(1.0, t / an if an else 1.0, rest / ab if ab else 1.0)


def sinus(f, dauer, pegel, ab=0.04):
    n = int(RATE * dauer)
    return [pegel * huelle(i, n, ab=ab) * math.sin(2 * math.pi * f * i / RATE) for i in range(n)]


def neu():
    return sinus(880, 0.25, 0.35)


def leise():
    n = int(RATE * 0.12)
    return [0.18 * (1 - i / n) * huelle(i, n) * math.sin(2 * math.pi * 660 * i / RATE) for i in range(n)]


def alarm():
    proben = []
    for _ in range(4):
        for f in (960, 620):
            n = int(RATE * 0.18)
            for i in range(n):
                s = 1.0 if math.sin(2 * math.pi * f * i / RATE) >= 0 else -1.0
                proben.append(0.3 * huelle(i, n, an=0.002, ab=0.002) * s)
    return proben


def ok():
    n = int(RATE * 0.42)
    proben = []
    phase = 0.0
    for i in range(n):
        t = i / RATE
        f = 660 if t < 0.14 else 880
        phase += 2 * math.pi * f / RATE
        proben.append(0.35 * (1 - t / 0.42) * huelle(i, n, ab=0.01) * math.sin(phase))
    return proben


if __name__ == '__main__':
    schreiben('neu.wav', neu())
    schreiben('leise.wav', leise())
    schreiben('alarm.wav', alarm())
    schreiben('ok.wav', ok())
