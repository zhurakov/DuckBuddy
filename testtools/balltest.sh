#!/bin/bash
# usage: balltest.sh <dx> [secs] [dy]  - clicks the Beachball ball at (centre+dx, centre+dy), parks the cursor far away,
# traces robot + ball for <secs> (default 10), prints the ball/robot event log and a short analysis.
DX=${1:-0}; SECS=${2:-10}; DY=${3:-5}
cd "$(dirname "$0")"
LOG=$TMPDIR/duckbuddy-events.log; DBG=$TMPDIR/duckbuddy-debug.txt
read X Y < <(./bbwin | awk '/layer 21/{print $8,$9}')
[ -z "$X" ] && { echo "no ball window"; exit 1; }
CX=$(( ${X%.*} + 100 )); CY=$(( ${Y%.*} + 105 ))
N0=$(wc -l < $LOG)
./rbtrace $SECS > /tmp/rb_robot.txt &
./bbtrace $SECS > /tmp/rb_ball.txt &
sleep 0.4
echo "ball centre $CX,$CY  click $((CX+DX)),$((CY+DY))"
cliclick c:$((CX+DX)),$((CY+DY)) m:1500,200
wait
tail -n +$((N0+1)) $LOG | grep -vE "^[0-9.]+ (sound|motor)" | cut -c1-170
python3 - <<PY
def load(f):
    out=[]
    for l in open(f):
        a=l.split()
        if len(a)==3: out.append((float(a[0]),float(a[1]),float(a[2])))
    return out
R=load('/tmp/rb_robot.txt'); B=load('/tmp/rb_ball.txt')
if not R or not B: print("no trace", len(R), len(B)); raise SystemExit
def at(L,t):
    v=L[0]
    for s in L:
        if s[0]<=t: v=s
        else: break
    return v
# robot body centre x = panel X + 65 ; feet ~ panel Y + 65 + 40 ; ball centre = win + (100,105), bottom = centre + 72
gaps=[]; rev=0; lastd=0; px=None
for i in range(0, int(R[-1][0]*100)):
    t=i/100; r=at(R,t); b=at(B,t)
    rx=r[1]+65; bx=b[1]+100; by=b[2]+105
    low = by+72 > r[2]+105-85
    if low: gaps.append((abs(rx-bx), t))
    if px is not None and abs(rx-px)>0.5:
        d=1 if rx>px else -1
        if lastd and d!=lastd: rev+=1
        lastd=d
    if px is None or abs(rx-px)>0.5: px=rx
r=R[-1]; b=B[-1]
print("robot x %.0f -> %.0f, ball x %.0f -> %.0f, final |robot-ball| %.0f (target 120), closest while ball low %.0f at %.2fs, direction reversals %d, robot samples %d ball samples %d" %
      (R[0][1]+65, r[1]+65, B[0][1]+100, b[1]+100, abs(r[1]+65-b[1]-100), min(gaps)[0] if gaps else -1, min(gaps)[1] if gaps else -1, rev, len(R), len(B)))
PY
tail -1 $DBG | cut -c1-260
