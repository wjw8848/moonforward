#!/bin/sh
# Batch job. Advance the caller's checkpoint only when this exits successfully.
set -eu
dest=${1:-127.0.0.1:24224}
file=${2:-orders.jsonl}
exec moonforward --mode=forward "$dest" moonforward.orders "$file"
