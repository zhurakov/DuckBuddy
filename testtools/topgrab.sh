#!/bin/bash
# usage: topgrab.sh [shot.png] - waits until the robot drives upside down along the top edge (RB_TOUR=1 helps),
# optionally takes a screenshot of the top strip, then grabs it at its body centre (computed from x/feetY/rot)
# and drags it down to y=500; reports whether it was caught (mode=held / drop afterwards).
DBG=$TMPDIR/duckbuddy-debug.txt; LOG=$TMPDIR/duckbuddy-events.log
for i in $(seq 1 600); do
  L=$(head -1 $DBG)
  read M X F R <<<"$(echo "$L" | sed -E 's/mode=([a-zA-Z]+) x=([-0-9.]+) feetY=([-0-9.]+) rot=([-0-9.]+).*/\1 \2 \3 \4/')"
  if [ "$M" = tour ] && awk "BEGIN{exit !($F<40 && ($R>3.0||$R<-3.0) && $X>300 && $X<1300)}"; then break; fi
  sleep 0.1
done
echo "found: $L" | cut -c1-90
[ -n "$1" ] && screencapture -x -R 0,0,1637,160 "$1"
L=$(head -1 $DBG); read M X F R <<<"$(echo "$L" | sed -E 's/mode=([a-zA-Z]+) x=([-0-9.]+) feetY=([-0-9.]+) rot=([-0-9.]+).*/\1 \2 \3 \4/')"
read CX CY <<<"$(awk "BEGIN{printf \"%d %d\", $X+sin($R)*40, $F-cos($R)*40}")"
echo "body centre $CX,$CY (mode $M rot $R)"
if [ "$CY" -lt 35 ] || [ "$CY" -gt 200 ] || [ "$CX" -lt 50 ] || [ "$CX" -gt 1590 ]; then echo "unexpected position, no click"; exit 1; fi
N0=$(wc -l < $LOG)
cliclick -e 20 dd:$CX,$CY dm:$CX,$((CY+20)) dm:$CX,$((CY+60)) dm:$CX,300 dm:$CX,500 w:400
sleep 0.3; echo "while dragging: $(head -1 $DBG | cut -c1-60)"
cliclick du:$CX,500 m:1500,600
sleep 2; echo "after release: $(head -1 $DBG | cut -c1-70)"
tail -n +$((N0+1)) $LOG | grep -E "sound beep|top guard" | head -3
