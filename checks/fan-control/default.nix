# Runs the fan-control script against a fake /sys/class/hwmon (no hardware
# needed): off by default, full speed when hot, hysteresis, re-asserting
# manual mode, the problem file for dots.status, and handing the fan back to
# the firmware when stopped or killed.
# Discovered by Snowfall Lib as checks.<system>.fan-control.
{
  coreutils,
  runCommand,
  writeShellApplication,
  ...
}:
let
  fanControl = writeShellApplication {
    name = "fan-control";
    runtimeInputs = [ coreutils ];
    text = builtins.readFile ../../modules/nixos/fan-control/fan-control.sh;
  };
in
runCommand "fan-control-test" { } ''
  set -euo pipefail
  export HWMON_ROOT=$PWD/hwmon STATE_DIR=$PWD/state PROBLEM_FILE=$PWD/problems/fan
  export FAN_CHIP=nct FAN_CHANNEL=2 FAN_HIGH=80 FAN_LOW=65 FAN_INTERVAL=1
  mkdir -p hwmon/hwmon0 hwmon/hwmon1 hwmon/hwmon3 problems
  echo acpitz > hwmon/hwmon0/name
  echo coretemp > hwmon/hwmon1/name
  echo nct6798 > hwmon/hwmon3/name
  chip=hwmon/hwmon3
  temp() { echo 40000 > hwmon/hwmon1/temp1_input; echo "$1"000 > hwmon/hwmon1/temp2_input; }
  expect() { [[ "$(cat "$1")" == "$2" ]] || { echo "FAIL: $1 is $(cat "$1"), expected $2"; exit 1; }; }
  fc() { ${fanControl}/bin/fan-control "$@"; }
  # Background runs call the binary directly, so $! is its PID (not a
  # subshell's) and signals reach the script itself.

  # Firmware state: smart fan mode, spinning at 60%.
  echo 5 > $chip/pwm2_enable; echo 153 > $chip/pwm2

  echo "== cool CPU: manual mode, fan off"
  temp 50; fc once
  expect $chip/pwm2_enable 1; expect $chip/pwm2 0
  [[ ! -e problems/fan ]]

  echo "== hot (hottest core counts): full speed, problem reported"
  temp 82; fc once
  expect $chip/pwm2 255
  grep -q "fan on: CPU 82" problems/fan

  echo "== hysteresis: stays on at 70, off at 64"
  temp 70; fc once; expect $chip/pwm2 255
  temp 64; fc once; expect $chip/pwm2 0
  [[ ! -e problems/fan ]]

  echo "== firmware switched back to auto: manual mode re-asserted"
  echo 5 > $chip/pwm2_enable; fc once
  expect $chip/pwm2_enable 1; expect $chip/pwm2 0

  echo "== stopping the service hands the fan back to the firmware"
  echo 5 > $chip/pwm2_enable
  ${fanControl}/bin/fan-control run & pid=$!
  for _ in $(seq 50); do [[ "$(cat $chip/pwm2_enable)" == 1 ]] && break; sleep 0.1; done
  expect $chip/pwm2_enable 1
  kill -TERM $pid; wait $pid || true
  expect $chip/pwm2_enable 5

  echo "== after SIGKILL, ExecStopPost (restore) does the same"
  ${fanControl}/bin/fan-control run & pid=$!
  for _ in $(seq 50); do [[ "$(cat $chip/pwm2_enable)" == 1 ]] && break; sleep 0.1; done
  kill -KILL $pid; wait $pid || true
  expect $chip/pwm2_enable 1
  fc restore
  expect $chip/pwm2_enable 5

  echo "== a missing chip is an error"
  if FAN_CHIP=it87 fc once; then echo "FAIL: expected an error"; exit 1; fi

  echo "all fan-control checks passed"
  touch $out
''
