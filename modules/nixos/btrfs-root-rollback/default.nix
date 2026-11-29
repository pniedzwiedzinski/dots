{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dots.btrfsRootRollback;
  # systemd-escape --path for plain device paths (Snowfall does not pass the
  # NixOS `utils` argument to modules, so utils.escapeSystemdPath is unavailable).
  deviceUnit =
    lib.replaceStrings [ "-" "/" ] [ "\\x2d" "-" ] (lib.removePrefix "/" cfg.device) + ".device";
in
{
  options.dots.btrfsRootRollback = {
    enable = lib.mkEnableOption ''
      resetting the btrfs root subvolume to a blank snapshot on every boot
      (impermanence). The previous root is archived and archives older than
      `keepDays` are deleted. Runs in systemd stage 1 before / is mounted'';

    device = lib.mkOption {
      type = lib.types.strMatching "/dev/[A-Za-z0-9/_-]+";
      example = "/dev/disk/by-partlabel/disk-main-root";
      description = "Block device of the btrfs filesystem holding the root subvolume.";
    };

    rootSubvolume = lib.mkOption {
      type = lib.types.str;
      default = "root";
      description = "Subvolume mounted as /, recreated on every boot.";
    };

    blankSubvolume = lib.mkOption {
      type = lib.types.str;
      default = "root-blank";
      description = "Read-only snapshot of an empty root that / is reset to.";
    };

    keepDays = lib.mkOption {
      type = lib.types.ints.positive;
      default = 30;
      description = "Delete archived roots older than this many days.";
    };
  };

  config = lib.mkIf cfg.enable {
    boot.initrd.systemd = {
      initrdBin = with pkgs; [
        btrfs-progs
        findutils
      ];

      services.btrfs-root-rollback = {
        description = "Archive the old btrfs root and restore a blank one";
        wantedBy = [ "initrd.target" ];
        requires = [ deviceUnit ];
        after = [ deviceUnit ];
        before = [ "sysroot.mount" ];
        unitConfig.DefaultDependencies = "no";
        serviceConfig.Type = "oneshot";
        script = ''
          mkdir -p /mnt
          mount -t btrfs -o subvol=/ ${lib.escapeShellArg cfg.device} /mnt

          root=/mnt/${cfg.rootSubvolume}
          if [[ -e "$root" ]]; then
            echo "Archiving old root"
            mkdir -p /mnt/old_roots
            timestamp=$(date --date="@$(stat -c %Y "$root")" "+%Y-%m-%-d_%H:%M:%S")
            mv "$root" "/mnt/old_roots/$timestamp"
          fi

          echo "Restoring blank root subvolume"
          btrfs subvolume snapshot /mnt/${cfg.blankSubvolume} "$root"

          echo "Deleting archived roots older than ${toString cfg.keepDays} days"
          find /mnt/old_roots/ -mindepth 1 -maxdepth 1 -mtime +${toString cfg.keepDays} -print0 |
            while IFS= read -r -d "" old; do
              # Nested subvolumes (e.g. created by systemd-machined) first.
              btrfs subvolume list -o "$old" | cut -f9 -d' ' |
                while IFS= read -r subvolume; do
                  echo "Deleting /$subvolume subvolume"
                  btrfs subvolume delete "/mnt/$subvolume"
                done
              echo "Deleting $old"
              btrfs subvolume delete "$old"
            done

          umount /mnt
        '';
      };
    };
  };
}
