#!/bin/sh
set -eu
moon test --target native --enable-coverage
moon coverage analyze -- -f full_summary > /tmp/moonforward-summary
cat /tmp/moonforward-summary
awk -F '[: /]+' '
/^[^/]+\.mbt: / { hit += $2; lines += $3; protocol += $3 }
/^tcp\/[^/]+\.mbt: / { hit += $3; lines += $4; tcp += $4 }
END {
  if (!protocol || !tcp) exit 1
  printf "Protocol + TCP: %d/%d (%.2f%%)\n", hit, lines, 100 * hit / lines
  if (hit * 100 < 95 * lines) exit 1
}' /tmp/moonforward-summary
