# Boots a VM with systemd stage 1 and the btrfs-root-rollback module pointed
# at a second disk, then checks that a reboot archives the old root, restores
# the blank one and prunes old archives (including nested subvolumes).
# Discovered by Snowfall Lib as checks.<system>.btrfs-root-rollback.
{ testers, ... }:
testers.runNixOSTest {
  name = "btrfs-root-rollback";
  meta.platforms = [ "x86_64-linux" ];

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ ../../modules/nixos/btrfs-root-rollback ];
      boot.initrd.supportedFilesystems = [ "btrfs" ];
      virtualisation.emptyDiskImages = [ 512 ];
      environment.systemPackages = [ pkgs.btrfs-progs ];

      dots.btrfsRootRollback = {
        enable = true;
        device = "/dev/vdb";
      };
    };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    # First boot: the disk was empty, so the rollback failed without
    # blocking the boot (the real root is not on this disk).
    machine.succeed(
      "mkfs.btrfs -q /dev/vdb",
      "mkdir -p /mnt && mount -o subvol=/ /dev/vdb /mnt",
      "btrfs subvolume create /mnt/root",
      "btrfs subvolume snapshot -r /mnt/root /mnt/root-blank",
      "echo stale > /mnt/root/marker",
      "mkdir /mnt/old_roots",
      "btrfs subvolume create /mnt/old_roots/ancient",
      "btrfs subvolume create /mnt/old_roots/ancient/nested",
      "touch -d '40 days ago' /mnt/old_roots/ancient",
      "btrfs subvolume create /mnt/old_roots/recent",
      "umount /mnt",
    )

    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")

    machine.succeed("journalctl -b | grep 'Restoring blank root subvolume'")
    machine.succeed("mount -o subvol=/ /dev/vdb /mnt")
    # Fresh, writable root without the old content.
    machine.fail("test -e /mnt/root/marker")
    machine.succeed("touch /mnt/root/writable")
    # The previous root was archived with its content.
    machine.succeed("grep -q stale /mnt/old_roots/*/marker")
    # Archives older than keepDays are gone, recent ones are kept.
    machine.fail("test -e /mnt/old_roots/ancient")
    machine.succeed("test -e /mnt/old_roots/recent")
  '';
}
