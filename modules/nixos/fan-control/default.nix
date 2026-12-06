{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dots.fanControl;

  fanControl = pkgs.writeShellApplication {
    name = "fan-control";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./fan-control.sh;
  };

  environment = {
    FAN_CHIP = cfg.chip;
    FAN_CHANNEL = toString cfg.channel;
    FAN_HIGH = toString cfg.highTemp;
    FAN_LOW = toString cfg.lowTemp;
    FAN_INTERVAL = toString cfg.interval;
    STATE_DIR = "/run/fan-control";
    PROBLEM_FILE = "${config.dots.status.problemsDir}/fan";
  };
in
{
  options.dots.fanControl = {
    enable = lib.mkEnableOption ''
      software control of one case fan, independent of BIOS settings: the
      fan is kept off and runs at full speed only while the CPU is hot. If
      the service stops, the fan goes back to firmware control'';

    driver = lib.mkOption {
      type = lib.types.str;
      default = "nct6775";
      description = "Kernel module of the motherboard's hardware monitoring chip.";
    };

    chip = lib.mkOption {
      type = lib.types.str;
      default = "nct";
      description = ''
        Prefix of the chip's hwmon name (/sys/class/hwmon/hwmonN/name).
        hwmonN numbers can change between boots, so the chip is found by name.
      '';
    };

    channel = lib.mkOption {
      type = lib.types.ints.between 1 10;
      description = "PWM channel the fan is connected to (pwmN of the chip).";
    };

    highTemp = lib.mkOption {
      type = lib.types.ints.between 40 100;
      default = 80;
      description = "Turn the fan on when the hottest CPU sensor reaches this (°C).";
    };

    lowTemp = lib.mkOption {
      type = lib.types.ints.between 30 95;
      default = 65;
      description = "Turn the fan off again at or below this temperature (°C).";
    };

    interval = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15;
      description = "Seconds between temperature checks.";
    };

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = fanControl;
      description = "The control script (for tests).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.lowTemp < cfg.highTemp;
        message = "dots.fanControl.lowTemp must be lower than highTemp.";
      }
    ];

    boot.kernelModules = [
      "coretemp"
      cfg.driver
    ];

    systemd.services.fan-control = {
      description = "Keep the case fan off unless the CPU is hot";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-modules-load.service" ];
      inherit environment;
      serviceConfig = {
        ExecStart = "${lib.getExe fanControl} run";
        # Also after a crash or SIGKILL: never leave the fan off unattended.
        ExecStopPost = "${lib.getExe fanControl} restore";
        Restart = "always";
        RestartSec = 10;
      };
      # Give up after repeated failures (e.g. chip not found), so the unit
      # shows up as failed in the status reports instead of looping silently.
      unitConfig = {
        StartLimitIntervalSec = 300;
        StartLimitBurst = 5;
      };
    };
  };
}
