# Switches a VM between specialisations with switch-to-configuration (the
# same path autoUpgrade, deploy-rs and nixos-rebuild take) and checks the
# btrfs snapshots taken by the dots.preSwitchSnapshot pre-switch check.
# Discovered by Snowfall Lib as checks.<system>.pre-switch-snapshot.
{ testers, ... }:
testers.runNixOSTest {
  name = "pre-switch-snapshot";
  meta.platforms = [ "x86_64-linux" ];

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ ../../modules/nixos/pre-switch-snapshot ];
      system.switch.enable = true;
      virtualisation.emptyDiskImages = [ 512 ];
      environment.systemPackages = [ pkgs.btrfs-progs ];

      dots.preSwitchSnapshot = {
        enable = true;
        subvolume = "/persist";
        keep = 2;
      };

      # Distinct systems to switch between.
      specialisation = {
        a.configuration.environment.etc."generation".text = "a";
        b.configuration.environment.etc."generation".text = "b";
        c.configuration.environment.etc."generation".text = "c";
      };
    };

  testScript = ''
    def switch(target, action="test"):
        path = "/run/booted-system" + (f"/specialisation/{target}" if target else "")
        return f"{path}/bin/switch-to-configuration {action}"

    def snapshots():
        out = machine.succeed("ls /persist/.snapshots 2>/dev/null || true").split()
        return sorted(out)

    machine.wait_for_unit("multi-user.target")
    machine.succeed(
        "mkfs.btrfs -q /dev/vdb",
        "mkdir -p /persist && mount /dev/vdb /persist",
        "echo important > /persist/data",
    )

    with subtest("switching to a new system takes a read-only snapshot"):
        machine.succeed(switch("a"))
        snaps = snapshots()
        assert len(snaps) == 1, snaps
        machine.succeed(f"grep -q important /persist/.snapshots/{snaps[0]}/data")
        machine.succeed(f"btrfs property get -ts /persist/.snapshots/{snaps[0]} ro | grep -q true")

    with subtest("switching to the running system is skipped"):
        machine.succeed(switch("a"))
        assert len(snapshots()) == 1, snapshots()

    with subtest("dry-activate is skipped"):
        machine.succeed(switch("b", "dry-activate"))
        assert len(snapshots()) == 1, snapshots()

    with subtest("back-to-back switches do not collide; only `keep` are kept"):
        machine.succeed(switch("b"), switch("c"))
        snaps = snapshots()
        assert len(snaps) == 2, snaps

    with subtest("a failed snapshot aborts the switch"):
        current = machine.succeed("readlink -f /run/current-system").strip()
        machine.succeed("umount /persist")
        machine.fail(switch(None))
        assert machine.succeed("readlink -f /run/current-system").strip() == current
        machine.succeed("cat /etc/generation | grep -q c")
  '';
}
