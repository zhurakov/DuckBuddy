#!/bin/bash
# usage: chasetest.sh <dx> <dy> [jerk]  - cursor starts at robot body + (dx,dy), opens an invitation (rbcmd invite),
# then sweeps fast toward the robot to stop at body + (dx/6, dy) (or flicks nearby with "jerk"), keeps wiggling, traces 6 s.
DX=$1; DY=$2; MODE=${3:-approach}
LOG=$TMPDIR/duckbuddy-events.log; DBG=$TMPDIR/duckbuddy-debug.txt
cd "$(dirname "$0")"
for k in $(seq 1 80); do grep -qE "mode=(idle|walk) .*surface=(w|ground|menubar)" $DBG && break; sleep 0.25; done
read PX PY < <(/tmp/p); CX=$((PX+65)); CY=$((PY+65))
[ $CX -gt 818 ] && DX=$(( DX<0 ? DX : -DX )) || DX=$(( DX>0 ? DX : -DX ))
SX=$((CX+DX)); SY=$((CY+DY)); [ $SY -lt 40 ] && SY=40; [ $SX -lt 5 ] && SX=5; [ $SX -gt 1630 ] && SX=1630
cliclick m:$SX,$SY; sleep 0.1; cliclick m:$((SX+3)),$SY
N0=$(wc -l < $LOG)
./rbcmd invite
for k in $(seq 1 40); do tail -n +$((N0+1)) $LOG | grep -q "chase invite" && break; sleep 0.1; done
read PX PY < <(/tmp/p); CX=$((PX+65)); CY=$((PY+65))
echo "robot body $CX,$CY  cursor start $SX,$SY  mode $MODE"
./rbtrace 7 > /tmp/chasetrace.txt &
if [ "$MODE" = jerk ]; then
  for i in 1 2 3 4 5 6; do cliclick m:$((SX+60)),$SY; sleep 0.02; cliclick m:$((SX-60)),$SY; sleep 0.02; done
  EX=$SX; EY=$SY
else
  EX=$((CX+DX/6)); EY=$((SY))
  for i in $(seq 1 12); do cliclick m:$((SX+(EX-SX)*i/12)),$((SY+(EY-SY)*i/12)); sleep 0.012; done
fi
# keep the cursor alive (tiny wiggle) so the chase does not time out as "still"
for i in $(seq 1 25); do cliclick m:$((EX+(i%2)*2)),$EY; sleep 0.2; done
wait
tail -n +$((N0+1)) $LOG | grep -E "chase|sound|motor"
python3 - <<PY
L=[l.split() for l in open('/tmp/chasetrace.txt')]
L=[(float(a),int(b),int(c)) for a,b,c in L]
if L:
    xs=[l[1] for l in L]; jumps=max([abs(xs[i]-xs[i-1]) for i in range(1,len(xs))] or [0])
    print("trace: x %d -> %d (min %d max %d), y %d -> %d, max x jump between samples %d, samples %d" % (xs[0], xs[-1], min(xs), max(xs), L[0][2], L[-1][2], jumps, len(L)))
    print("cursor end $EX,$EY  robot body end", xs[-1]+65, L[-1][2]+65)
PY
cat $DBG
