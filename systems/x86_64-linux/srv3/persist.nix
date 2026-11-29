{ ... }:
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

  # Reset / to the blank snapshot on every boot (systemd stage 1). This
  # replaces the scripted-initrd postDeviceCommands removed in NixOS 26.11;
  # disko's partition label is the same partition as the former /dev/sda3.
  dots.btrfsRootRollback = {
    enable = true;
    device = "/dev/disk/by-partlabel/disk-main-root";
  };
}
