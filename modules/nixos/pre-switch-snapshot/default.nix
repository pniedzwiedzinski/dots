{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dots.preSwitchSnapshot;

  # Receives the new system path and the switch-to-configuration action.
  snapshotScript = pkgs.writeShellApplication {
    name = "pre-switch-snapshot";
    runtimeInputs = with pkgs; [
      btrfs-progs
      coreutils
      findutils
    ];
    text = ''
      new_system="$1"
      action="$2"
      subvolume=${lib.escapeShellArg cfg.subvolume}
      snapshot_dir=${lib.escapeShellArg cfg.snapshotDir}
      keep=${toString cfg.keep}

      case "$action" in
        switch | boot | test) ;;
        *) exit 0 ;;
      esac

      # First installation (nixos-install): there is no running system yet.
      if [[ ! -e /run/current-system ]]; then
        echo "pre-switch-snapshot: no current system, skipping"
        exit 0
      fi

      # autoUpgrade runs every night; only snapshot when something changes.
      if [[ "$(readlink -f "$new_system")" == "$(readlink -f /run/current-system)" ]]; then
        echo "pre-switch-snapshot: configuration unchanged, skipping"
        exit 0
      fi

      mkdir -p "$snapshot_dir"
      # Millisecond precision: back-to-back switches must not collide.
      name="$(date -u +%Y%m%dT%H%M%S.%3NZ)-$action"
      echo "pre-switch-snapshot: creating $snapshot_dir/$name"
      btrfs subvolume snapshot -r "$subvolume" "$snapshot_dir/$name"

      # Names start with a UTC timestamp, so lexical order is chronological.
      mapfile -t snapshots < <(find "$snapshot_dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
      excess=$((''${#snapshots[@]} - keep))
      for ((i = 0; i < excess; i++)); do
        echo "pre-switch-snapshot: deleting old ''${snapshots[i]}"
        btrfs subvolume delete "$snapshot_dir/''${snapshots[i]}"
      done
    '';
  };
in
{
  options.dots.preSwitchSnapshot = {
    enable = lib.mkEnableOption ''
      a read-only btrfs snapshot of persistent data before every configuration
      change (autoUpgrade, deploy-rs, nixos-rebuild). If the snapshot cannot be
      taken, the switch is aborted. Restore by stopping the affected services
      and copying data back from the snapshot. Set NIXOS_NO_CHECK=1 to bypass
      in an emergency'';

    subvolume = lib.mkOption {
      type = lib.types.str;
      default = "/persist";
      description = ''
        Mount point of the btrfs subvolume to snapshot. Nested subvolumes
        (e.g. Docker's btrfs storage driver layers) are not included.
      '';
    };

    snapshotDir = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.subvolume}/.snapshots";
      defaultText = lib.literalExpression ''"''${config.dots.preSwitchSnapshot.subvolume}/.snapshots"'';
      description = ''
        Directory for the snapshots. Must be on the same btrfs filesystem as
        the subvolume. Snapshots kept inside the subvolume are themselves
        nested subvolumes, so later snapshots do not contain them.
      '';
    };

    keep = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = ''
        Number of snapshots to keep. Data deleted from the subvolume keeps
        using disk space until the last snapshot containing it is removed.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    system.preSwitchChecks.preSwitchSnapshot = ''
      ${lib.getExe snapshotScript} "$1" "$2"
    '';
  };
}
