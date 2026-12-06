# Keeps one hwmon PWM fan off and turns it to full speed only when the CPU
# gets hot (a fallback for a passively cooled machine). Configuration comes
# from the environment (set by the NixOS module):
#   FAN_CHIP      hwmon chip name prefix, e.g. "nct" (matches nct6798)
#   FAN_CHANNEL   PWM channel number of the fan (pwmN)
#   FAN_HIGH      turn the fan on at or above this CPU temperature (°C)
#   FAN_LOW       turn it off again at or below this temperature (°C)
#   FAN_INTERVAL  seconds between checks
#   HWMON_ROOT    /sys/class/hwmon (overridable for tests)
#   STATE_DIR     runtime state (saved BIOS mode), e.g. /run/fan-control
#   PROBLEM_FILE  written while the fan runs, removed otherwise; picked up
#                 by the status reporting (dots.status)
#
# Usage: fan-control [run|once|restore]
#   run      (default) loop forever; restore BIOS control on exit
#   once     a single check (used by tests)
#   restore  give the fan back to the BIOS/firmware mode saved at start

hwmon_root="${HWMON_ROOT:-/sys/class/hwmon}"
state_dir="${STATE_DIR:-/run/fan-control}"
problem_file="${PROBLEM_FILE:-}"

log() {
  echo "fan-control: $*"
}

find_hwmon() {
  local dir name
  for dir in "$hwmon_root"/hwmon*; do
    [[ -r "$dir/name" ]] || continue
    name=$(< "$dir/name")
    if [[ "$name" == "$1"* ]]; then
      echo "$dir"
      return 0
    fi
  done
  return 1
}

chip=$(find_hwmon "$FAN_CHIP") || {
  log "no hwmon chip named $FAN_CHIP* (is its kernel module loaded?)"
  exit 1
}
cpu=$(find_hwmon coretemp) || {
  log "no coretemp hwmon (is the coretemp module loaded?)"
  exit 1
}
pwm="$chip/pwm$FAN_CHANNEL"
enable="$chip/pwm${FAN_CHANNEL}_enable"
[[ -w "$pwm" && -w "$enable" ]] || {
  log "$pwm or $enable is not writable"
  exit 1
}

restore() {
  if [[ -r "$state_dir/bios-mode" ]]; then
    cat "$state_dir/bios-mode" > "$enable"
    log "fan control returned to the firmware (mode $(< "$state_dir/bios-mode"))"
  fi
  [[ -z "$problem_file" ]] || rm -f "$problem_file"
}

# Hottest CPU sensor in °C (package and cores).
cpu_temp() {
  local max=0 value file
  for file in "$cpu"/temp*_input; do
    value=$(($(< "$file") / 1000))
    ((value > max)) && max=$value
  done
  echo "$max"
}

check() {
  local temp current
  temp=$(cpu_temp)
  # Re-assert manual mode: firmware or a resume may switch it back.
  [[ "$(< "$enable")" == 1 ]] || echo 1 > "$enable"
  current=$(< "$pwm")

  if ((current == 0 && temp >= FAN_HIGH)); then
    echo 255 > "$pwm"
    log "CPU at ${temp}°C (>= ${FAN_HIGH}°C): fan ON"
  elif ((current > 0 && temp <= FAN_LOW)); then
    echo 0 > "$pwm"
    log "CPU at ${temp}°C (<= ${FAN_LOW}°C): fan OFF"
  elif ((current > 0 && current < 255)); then
    # Neither off nor full speed (e.g. left by the firmware): decide now.
    if ((temp >= FAN_HIGH)); then echo 255 > "$pwm"; else echo 0 > "$pwm"; fi
  fi

  if [[ -n "$problem_file" ]]; then
    if (($(< "$pwm") > 0)); then
      echo "fan on: CPU ${temp}°C" > "$problem_file"
    else
      rm -f "$problem_file"
    fi
  fi
}

case "${1:-run}" in
  restore)
    restore
    ;;
  once)
    check
    ;;
  run)
    mkdir -p "$state_dir"
    # Remember the firmware mode once per boot, before taking control.
    [[ -e "$state_dir/bios-mode" ]] || cat "$enable" > "$state_dir/bios-mode"
    [[ -z "$problem_file" ]] || mkdir -p "$(dirname "$problem_file")"
    trap restore EXIT
    trap 'exit 0' TERM INT
    log "controlling $pwm (off, full speed at ${FAN_HIGH}°C, off again at ${FAN_LOW}°C)"
    while true; do
      check
      sleep "$FAN_INTERVAL" &
      wait $!
    done
    ;;
  *)
    log "usage: fan-control [run|once|restore]"
    exit 2
    ;;
esac
