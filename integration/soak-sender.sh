#!/bin/sh
set -eu

rounds=$1
per_round=$2
pause=$3
tmp=$(mktemp -d)
mkfifo "$tmp/input"

(
  round=0
  next=1
  while [ "$round" -lt "$rounds" ]; do
    awk -v first="$next" -v count="$per_round" '
    BEGIN {
      for (i = 0; i < count; i++) {
        printf "{\"id\":%d,\"message\":\"soak\"}\n", first + i
      }
    }'
    next=$((next + per_round))
    round=$((round + 1))
    if [ "$round" -lt "$rounds" ]; then sleep "$pause"; fi
  done
) > "$tmp/input" &
producer=$!

/work/_build/native/debug/build/cmd/moonforward/moonforward.exe \
  --mode=packed --batch-events=128 --queue-events=512 \
  forward-receiver:24224 moonforward.soak < "$tmp/input" > "$tmp/stats" &
sender=$!

while kill -0 "$sender" 2>/dev/null; do
  awk '/^VmRSS:/ && $2 > 0 {print $2}' "/proc/$sender/status" 2>/dev/null >> "$tmp/rss" || :
  sleep 0.2
done
wait "$sender"
wait "$producer"
printf 'STATS '
cat "$tmp/stats"
awk '
  NR == 1 { first = $1 }
  NR == 10 { tenth = $1 }
  $1 > peak { peak = $1 }
  { last = $1 }
  END {
    if (NR == 0) exit 1
    printf "RSS {\"samples\":%d,\"firstKiB\":%d,\"tenthKiB\":%d,\"peakKiB\":%d,\"lastKiB\":%d}\n", NR, first, tenth, peak, last
  }
' "$tmp/rss"
