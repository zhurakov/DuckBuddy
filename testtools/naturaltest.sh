#!/bin/bash
# usage: naturaltest.sh <near_seconds> <far_seconds>
# phase 1: "normal" cursor movement wandering 120..350 pt around the robot (anchor re-read every ~20 s, short pauses)
# phase 2: cursor parked far from the robot and still. Counts chase invites / starts per phase from the event log.
NEAR=${1:-180}; FAR=${2:-150}
LOG=$TMPDIR/duckbuddy-events.log
python3 - "$NEAR" "$FAR" "$LOG" <<'PY'
import subprocess, time, random, math, sys
near, far, log = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
W, H = 1637, 1024
def body():
    px, py = map(int, subprocess.check_output(['/tmp/p']).split()); return px + 65, py + 65
def mv(x, y):
    x = max(5, min(W - 5, int(x))); y = max(40, min(H - 10, int(y)))
    subprocess.run(['cliclick', 'm:%d,%d' % (x, y)])
def nlines(): return sum(1 for _ in open(log))
def events(n0):
    L = open(log).read().splitlines()[n0:]
    return [l for l in L if 'chase' in l]
random.seed(7)
n0 = nlines(); t0 = time.time(); anchor = body(); ta = t0
ang = random.uniform(0, 6.28); r = 220; cx, cy = anchor
print('phase near: %ds, robot body %s' % (near, anchor), flush=True)
while time.time() - t0 < near:
    if time.time() - ta > 20: anchor = body(); ta = time.time()
    if random.random() < 0.02:                          # short pause, like a reading user
        time.sleep(random.uniform(0.5, 2.0)); continue
    ang += random.uniform(-0.5, 0.5); r = max(120, min(350, r + random.uniform(-30, 30)))
    tx, ty = anchor[0] + r * math.cos(ang), anchor[1] - abs(r * math.sin(ang)) * 0.9 - 40
    bx, by = body()
    if math.hypot(tx - bx, ty - by) < 90: ty -= 120        # never hover right over the robot
    for k in range(1, 5):                               # smooth step
        mv(cx + (tx - cx) * k / 4, cy + (ty - cy) * k / 4); time.sleep(0.03)
    cx, cy = tx, ty
nearEv = events(n0)
bx, by = body(); fx = 60 if bx > W / 2 else W - 60; fy = 60
mv(fx, fy); time.sleep(1.0)
n1 = nlines(); t1 = time.time()
print('phase far/still: %ds, cursor parked at %d,%d (robot %d,%d)' % (far, fx, fy, bx, by), flush=True)
time.sleep(far)
farEv = events(n1)
for name, ev in (('NEAR', nearEv), ('FAR', farEv)):
    print('== %s: invites=%d starts=%d (curious %d, invite-approach %d, by itself %d) caught=%d ignored=%d' % (name,
        sum('chase invite' in l and 'ignored' not in l for l in ev), sum('chase start' in l for l in ev), sum('curious' in l and 'start' in l for l in ev),
        sum('start (invite:' in l for l in ev), sum('by itself' in l for l in ev), sum('chase caught' in l for l in ev), sum('ignored' in l for l in ev)))
    for l in ev: print('   ', l)
PY
