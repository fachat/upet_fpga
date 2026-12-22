#!/usr/bin/env python3
"""Check the TMDS words received by tb_hdmi (dec.txt) against an independent
model of the DVI 1.0 encoder, fed with the source pixels (src.txt).

Checks: exact word sequence (incl. running disparity), that every data word
decodes back to its pixel, control tokens carry hsync/vsync on channel 0,
and that the running disparity stays bounded (DC balance)."""
import sys, os

d = sys.argv[1] if len(sys.argv) > 1 else 'out'

CTRL = {(0, 0): 0b1101010100, (0, 1): 0b0010101011, (1, 0): 0b0101010100, (1, 1): 0b1010101011}
CTRL_INV = {v: k for k, v in CTRL.items()}

class Enc:
    def __init__(self):
        self.cnt = 0
    def enc(self, de, c1, c0, d):
        if not de:
            self.cnt = 0
            return CTRL[(c1, c0)]
        bits = [(d >> i) & 1 for i in range(8)]
        n1 = sum(bits)
        qm = [bits[0]]
        if n1 > 4 or (n1 == 4 and bits[0] == 0):
            for i in range(1, 8): qm.append(1 - (qm[i-1] ^ bits[i]))
            qm.append(0)
        else:
            for i in range(1, 8): qm.append(qm[i-1] ^ bits[i])
            qm.append(1)
        n1q = sum(qm[:8]); n0q = 8 - n1q
        if self.cnt == 0 or n1q == n0q:
            q9 = 1 - qm[8]
            low = qm[:8] if qm[8] else [1 - x for x in qm[:8]]
            self.cnt += (n1q - n0q) if qm[8] else (n0q - n1q)
        elif (self.cnt > 0 and n1q > n0q) or (self.cnt < 0 and n0q > n1q):
            q9 = 1
            low = [1 - x for x in qm[:8]]
            self.cnt += 2 * qm[8] + (n0q - n1q)
        else:
            q9 = 0
            low = qm[:8]
            self.cnt += -2 * (1 - qm[8]) + (n1q - n0q)
        word = low + [qm[8], q9]
        return sum(b << i for i, b in enumerate(word))

def decode(w):
    if w in CTRL_INV:
        return ('ctl',) + CTRL_INV[w]
    bits = [(w >> i) & 1 for i in range(10)]
    if bits[9]:
        bits[:8] = [1 - x for x in bits[:8]]
    d = [bits[0]]
    for i in range(1, 8):
        d.append(bits[i] ^ bits[i-1] if bits[8] else 1 - (bits[i] ^ bits[i-1]))
    return ('dat', sum(b << i for i, b in enumerate(d)))

src = [tuple(int(x) for x in l.split()) for l in open(os.path.join(d, 'src.txt')) if l.strip()]
dec = [tuple(int(x) for x in l.split()) for l in open(os.path.join(d, 'dec.txt')) if l.strip()]
encs = [Enc(), Enc(), Enc()]
exp = []
for de, hs, vs, r, g, b in src:
    exp.append((encs[0].enc(de, vs, hs, b), encs[1].enc(de, 0, 0, g), encs[2].enc(de, 0, 0, r)))

# the receiver also sees reset/idle words before the first source pixel;
# find where the source sequence starts in dec (first 40 words must match)
start = None
for off in range(len(dec) - 40):
    if dec[off:off + 40] == exp[:40]:
        start = off
        break
if start is None:
    print('FAIL: source sequence not found in received words')
    print(' first received:', dec[:12]); print(' first expected:', exp[:12])
    sys.exit(1)
n = min(len(exp), len(dec) - start)
bad = [i for i in range(n) if dec[start + i] != exp[i]]
# decode check, independent of the encoder model
dbad = 0
for i in range(n):
    de, hs, vs, r, g, b = src[i]
    d0, d1, d2 = (decode(w) for w in dec[start + i])
    if de:
        if (d0, d1, d2) != (('dat', b), ('dat', g), ('dat', r)): dbad += 1
    else:
        if d0 != ('ctl', vs, hs) or d1 != ('ctl', 0, 0) or d2 != ('ctl', 0, 0): dbad += 1
# DC balance on the received stream
worst = 0
for ch in range(3):
    run = 0
    for i in range(n):
        w = dec[start + i][ch]
        ones = bin(w).count('1')
        run = 0 if w in CTRL_INV else run + ones - (10 - ones)
        worst = max(worst, abs(run))
print('pixels sent %d, words received %d, compared %d (from word %d)' % (len(src), len(dec), n, start))
print('word mismatches vs model: %d, decode errors: %d, max |running disparity|: %d' % (len(bad), dbad, worst))
if bad:
    for i in bad[:5]: print(' pixel', i, 'got', dec[start + i], 'expected', exp[i])
ok = not bad and dbad == 0 and n == len(src) and worst <= 18
print('PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
