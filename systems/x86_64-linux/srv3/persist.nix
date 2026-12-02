{ lib, ... }:
{
  fileSystems."/persist" = {
    device = "/dev/disk/by-label/data";
    fsType = "btrfs";
    options = [
      "subvol=data"
      "compress=zstd"
      "noatime"
    ];
    neededForBoot = true;
  };

  users.mutableUsers = false;
  systemd.tmpfiles.rules = [ "d /var/lib/systemd/pstore 0755 root root 14d" ];

  environment.persistence = {
    "/persist" = {
      hideMounts = true;
      directories = [
        {
          directory = "/var/lib/nixos";
          user = "root";
          group = "root";
          mode = "0755";
        }
        {
          directory = "/var/lib/tailscale";
          user = "root";
          group = "root";
          mode = "0700";
        }
        {
          directory = "/var/log";
          user = "root";
          group = "root";
          mode = "0755";
        }
        {
          directory = "/var/lib/systemd";
          user = "root";
          group = "root";
          mode = "0755";
        }
        {
          directory = "/var/lib/acme";
          user = "acme";
          group = "acme";
          mode = "0755";
        }
        {
          directory = "/var/lib/grafana";
          user = "grafana";
          group = "grafana";
          mode = "0700";
        }
        {
          directory = "/var/lib/prometheus2";
          user = "prometheus";
          group = "prometheus";
          mode = "0700";
        }
        {
          directory = "/var/lib/pushgateway";
          user = "pushgateway";
          group = "pushgateway";
          mode = "0700";
        }
        "/srv"
        "/var/lib/docker"
      ];
      files = [
        "/etc/adjtime"
        "/etc/machine-id"
        "/etc/ssh/ssh_host_ed25519_key"
        "/etc/ssh/ssh_host_ed25519_key.pub"
        "/etc/ssh/ssh_host_rsa_key"
        "/etc/ssh/ssh_host_rsa_key.pub"
      ];
    };
  };

  # NixOS 26.05 enables systemd in stage 1 by default, which does not support
  # postDeviceCommands. Keep the scripted initrd so the root rollback below
  # behaves exactly as before; migrating it to boot.initrd.systemd.services
  # needs a separate, tested change (a broken initrd leaves srv3 unbootable).
  boot.initrd.systemd.enable = false;

  boot.initrd.postDeviceCommands = lib.mkAfter ''
    mkdir /mnt
    mount -o subvol=/ /dev/disk/by-label/nixos /mnt

    echo "Archive old root"
    if [[ -e /mnt/root ]]; then
      mkdir -p /mnt/old_roots
      timestamp=$(date --date="@$(stat -c %Y /mnt/root)" "+%Y-%m-%-d_%H:%M:%S")
      mv /mnt/root "/mnt/old_roots/$timestamp"
    fi

    echo "Restoring blank /root subvolume"
    btrfs subvolume snapshot /mnt/root-blank /mnt/root

    echo "Deleting old roots"
    for i in $(find /mnt/old_roots/ -maxdepth 1 -mtime +30); do
      btrfs subvolume list -o "$i" | cut -f9 -d' ' |
      while read subvolume; do
        echo "Deleting /$subvolume subvolume"
        btrfs subvolume delete "/mnt/$subvolume"
      done &&
      echo "Deleting /root subvolume" &&
      btrfs subvolume delete "$i"
    done

    umount /mnt
  '';
}
