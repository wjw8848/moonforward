#!/bin/sh
# One event per frame so alerts can be handled individually.
set -eu
dest=${1:-127.0.0.1:24224}
printf '%s\n' '{"host":"worker-2","severity":"warn","disk_percent":91}' \
  '{"host":"worker-2","severity":"info","disk_percent":67}' |
  moonforward --mode=message "$dest" moonforward.disk
