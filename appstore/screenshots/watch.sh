#!/usr/bin/env bash
# Logs the memory and CPU of the app in the simulator every 10 seconds. Above 3 GB it records what
# the app is doing and stops it, before it takes the whole machine down (an endless layout does).
# appstore/screenshots/watch.sh <folder for the recordings>
mkdir -p "$1"
while sleep 10; do
    echo "$(date +%T) load $(sysctl -n vm.loadavg), swap $(sysctl -n vm.swapusage)"
    # The three largest processes.
    ps -axmo rss=,%cpu=,comm= 2>/dev/null | head -3 | awk '{ printf "    %d MB, %s %%, %s\n", $1 / 1024, $2, $NF }'
    ps -axo pid=,rss=,%cpu=,command= | grep "AnimalGuide.app/AnimalGuide" | grep -v grep | while read -r pid rss cpu _; do
        echo "$(date +%T) app $pid: $((rss / 1024)) MB, $cpu % CPU"
        # What a busy app is doing.
        [ "${cpu%%.*}" -lt 90 ] || sample "$pid" 1 -file "$1/busy-$(date +%H%M%S).txt" >/dev/null 2>&1
        if [ "$rss" -gt 3145728 ]; then
            sample "$pid" 2 -file "$1/runaway-$pid.txt" >/dev/null 2>&1
            kill -9 "$pid"
            echo "$(date +%T) app $pid: stopped, too much memory"
        fi
    done
done
