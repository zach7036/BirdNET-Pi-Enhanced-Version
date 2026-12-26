#!/usr/bin/env bash
# A stand-in for Wrennie's own program, for the "Switch back to Wrennie" tests: put where a real
# Wrennie's python is (<root>/current/venv/bin/python), it answers "-m wrennie.switch over|back" the
# way the real one does and changes nothing: all it leaves is "called", three folders up, saying
# what it was run with.
#
# Beside "called" the test may leave "ends": ok (the usual), or refused (it can't take over, and
# says why, as the real one does once it has put BirdNET-Pi Enhanced back).
set -uo pipefail

HERE="$(cd "$(dirname "$0")/../../.." && pwd)"
ENDS="$(cat "$HERE/ends" 2>/dev/null || echo ok)"

[[ ${1:-} == -m && ${2:-} == wrennie.switch ]] || { echo "stand-in Wrennie: unknown call: $*" >&2; exit 2; }
shift 2
{
  echo "uid=$(id -u)"
  echo "asked=$*"
} >> "$HERE/called"

case "${1:-}" in
  over)
    if [[ $ENDS == refused ]]; then
      echo "The microphone gave no sound, so BirdNET-Pi Enhanced was started again as it was." >&2
      exit 1
    fi
    echo "BirdNET-Pi Enhanced has stopped."
    echo "Wrennie has taken over from BirdNET-Pi Enhanced."
    ;;
  back)
    echo "BirdNET-Pi Enhanced runs as it did."
    ;;
  *)
    echo "stand-in Wrennie: unknown command: $*" >&2
    exit 2
    ;;
esac
