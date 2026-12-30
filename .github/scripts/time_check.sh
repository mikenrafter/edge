#!/usr/bin/env bash
# Bash time writes to stderr and preserves the command's exit status.
if (( $# < 2 )); then
  echo 'usage: time_check.sh LABEL COMMAND [ARG ...]' >&2
  exit 2
fi
TIMEFORMAT="[static] $1 wall=%3Rs"
shift
time "$@"
