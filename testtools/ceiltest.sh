#!/bin/bash
# usage: ceiltest.sh fall|grab [shot.png]  - sends the robot on a tour (rbcmd tour), waits until it drives upside down
# along the top edge, optional screenshot of the top strip, then either drops it (rbcmd fall: timing from the event log)
# or grabs it with the mouse at its body centre and drags it down (checks mode=held).
ACT=${1:-fall}; SHOT=$2
cd "$(dirname "$0")"
DBG=$TMPDIR/duckbuddy-debug.txt; LOG=$TMPDIR/duckbuddy-events.log
parse() { head -1 $DBG | sed -E 's/mode=([a-zA-Z]+) x=([-0-9.]+) feetY=([-0-9.]+) rot=([-0-9.]+).*/\1 \2 \3 \4/'; }
./rbcmd tour
for i in $(seq 1 500); do
  read M X F R <<<"$(parse)"
  if [ "$M" = tour ] && awk "BEGIN{exit !($F<40 && ($R>3.05||$R<-3.05) && $X>400 && $X<1240)}"; then break; fi
  sleep 0.1
done
echo "on top: mode=$M x=$X feetY=$F rot=$R"
[ "$M" != tour ] && { echo "not on top, abort"; exit 1; }
[ -n "$SHOT" ] && screencapture -x -R 0,0,1637,140 "$SHOT"
N0=$(wc -l < $LOG)
if [ "$ACT" = fall ]; then
  ./rbtrace 2.5 > /tmp/ceil_trace.txt &
  sleep 0.1; ./rbcmd fall; wait
  tail -n +$((N0+1)) $LOG | grep -E "drop landed|top guard|sound land"
  echo "panel Y: start $(head -1 /tmp/ceil_trace.txt | cut -d' ' -f3) min $(awk '{print $3}' /tmp/ceil_trace.txt | sort -n | head -1) end $(tail -1 /tmp/ceil_trace.txt | cut -d' ' -f3)"
else
  # live panel position (rbtrace) -> body centre and speed; wait for it with the cursor a bit ahead, then press
  ./rbtrace 0.2 > /tmp/ceil_pos.txt
  read T1 PX1 PY1 <<<"$(head -1 /tmp/ceil_pos.txt)"; read T2 PX2 PY2 <<<"$(tail -1 /tmp/ceil_pos.txt)"
  VX=$(awk "BEGIN{d=$T2-$T1; print (d>0.05)?($PX2-$PX1)/d:0}")
  LEAD=$(awk "BEGIN{print ($VX>0)?60:(($VX<0)?-60:0)}")
  CX=$((PX2+65+LEAD)); CY=$((PY2+65))
  echo "body centre now $((PX2+65)),$CY speed ${VX%.*} pt/s -> cursor waits at $CX,$CY"
  if [ "$CY" -lt 40 ] || [ "$CY" -gt 140 ] || [ "$CX" -lt 300 ] || [ "$CX" -gt 1340 ]; then echo "unexpected position, no click"; exit 1; fi
  cliclick m:$CX,$CY
  WAIT=$(awk "BEGIN{v=($VX<0)?-$VX:$VX; print (v>20)?(60/v-0.05):0.1}")
  sleep $WAIT
  cliclick -e 20 dd:$CX,$CY dm:$CX,$((CY+15)) dm:$CX,$((CY+60)) dm:$CX,300 dm:$CX,450 w:300
  sleep 0.2; echo "while dragging: $(head -1 $DBG | cut -c1-70)"
  cliclick du:$CX,450 m:1500,600
  sleep 2.5; echo "after release: $(head -1 $DBG | cut -c1-70)"
  tail -n +$((N0+1)) $LOG | grep -E "drop landed|top guard"
fi
