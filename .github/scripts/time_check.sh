#!/usr/bin/env bash
# Bash time writes to stderr and preserves the command's exit status.
if (( $# < 2 )); then
  echo 'usage: time_check.sh LABEL COMMAND [ARG ...]' >&2
  exit 2
fi
TIMEFORMAT="[static] $1 wall=%3Rs"
if [[ $1 == borders ]]; then
  TIMEFORMAT+=" cpus=$(getconf _NPROCESSORS_ONLN) worker=${BORDER_WORKER_TYPE:-unspecified}"
fi
shift
time "$@"
