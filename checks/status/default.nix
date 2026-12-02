# Two status hosts (srv3, backup) running dots.status: checks that each one
# monitors the other, that health and backup reports pushed from srv3 reach
# both pages, and that a problem is alerted to ntfy by backup only (never by
# the affected host). ntfy is replaced by a local server that logs requests.
# Discovered by Snowfall Lib as checks.<system>.status.
{ testers, ... }:
let
  targets = {
    srv3 = {
      statusPage = true;
      services = [
        {
          name = "web";
          url = "http://srv3:8000";
        }
      ];
      backups = [ "backup" ];
      autoUpgrade = true;
    };
    backup.statusPage = true;
  };

  node =
    { pkgs, config, ... }:
    {
      imports = [ ../../modules/nixos/status ];
      dots.status = {
        enable = true;
        reporting.enable = true;
        inherit targets;
        ntfyUrl = "http://backup:9999";
        secretsFile = "${pkgs.writeText "status.env" ''
          GATUS_PUSH_TOKEN=test-token
          NTFY_TOPIC=from-${config.networking.hostName}
        ''}";
      };
      # Tests have no tailscale0; open the status port everywhere.
      networking.firewall.allowedTCPPorts = [
        8080
        8000
        9999
      ];
      environment.systemPackages = [ pkgs.jq ];
    };
in
testers.runNixOSTest {
  name = "status";
  meta.platforms = [ "x86_64-linux" ];

  nodes = {
    srv3 =
      { pkgs, lib, ... }:
      {
        imports = [ node ];
        networking.hostName = "srv3";
        # Fake autoUpgrade: optionally "creates" a new generation or fails.
        system.autoUpgrade = {
          enable = true;
          flake = "unused";
        };
        systemd.services.nixos-upgrade.script = lib.mkForce ''
          if [ -e /tmp/upgrade-fail ]; then exit 1; fi
          if [ -e /tmp/upgrade-new ]; then
            ln -sfn /run/current-system /nix/var/nix/profiles/system-999-link
            ln -sfn system-999-link /nix/var/nix/profiles/system
          fi
        '';
        systemd.services.web = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8000";
        };
      };
    backup =
      { pkgs, ... }:
      {
        imports = [ node ];
        networking.hostName = "backup";
        # Fake ntfy: log every POST body.
        systemd.services.fake-ntfy = {
          wantedBy = [ "multi-user.target" ];
          script = ''
            ${pkgs.python3}/bin/python3 - <<'EOF'
            from http.server import BaseHTTPRequestHandler, HTTPServer
            class H(BaseHTTPRequestHandler):
                def do_POST(self):
                    body = self.rfile.read(int(self.headers["Content-Length"]))
                    with open("/tmp/ntfy.log", "ab") as f:
                        f.write(body + b"\n")
                    self.send_response(200)
                    self.end_headers()
            HTTPServer(("0.0.0.0", 9999), H).serve_forever()
            EOF
          '';
        };
      };
  };

  testScript = ''
    def alerts():
        return int(backup.succeed("touch /tmp/ntfy.log && wc -l < /tmp/ntfy.log").strip())

    # ntfy alerts carry the endpoint name and a link to the status page, not
    # the error itself; wait for a new alert mentioning `text`.
    def wait_new_alert(before, text):
        backup.wait_until_succeeds(
            f"tail -n +{before + 1} /tmp/ntfy.log | grep -q '{text}'", timeout=120
        )

    # Per-endpoint API: the aggregated /statuses list is cached by Gatus.
    def wait_result(machine, key, success):
        expected = "true" if success else "false"
        machine.wait_until_succeeds(
            f"curl -fsS localhost:8080/api/v1/endpoints/{key}/statuses"
            f" | jq -e '.results[-1].success == {expected}'",
            timeout=60,
        )

    start_all()
    for m in (srv3, backup):
        m.wait_for_unit("gatus.service")
        m.wait_for_open_port(8080)
    srv3.wait_for_unit("web.service")
    backup.wait_for_unit("fake-ntfy.service")

    with subtest("each host checks the other and srv3's services"):
        for m in (srv3, backup):
            m.wait_until_succeeds("curl -fsS localhost:8080/api/v1/endpoints/hosts_srv3/statuses | jq -e '.results[-1].success'")
            m.wait_until_succeeds("curl -fsS localhost:8080/api/v1/endpoints/hosts_backup/statuses | jq -e '.results[-1].success'")
            m.wait_until_succeeds("curl -fsS localhost:8080/api/v1/endpoints/srv3_web/statuses | jq -e '.results[-1].success'")
            m.wait_until_succeeds("curl -fsS localhost:8080/api/v1/endpoints/status-pages_backup/statuses | jq -e '.results[-1].success'")

    with subtest("health reports reach both status pages"):
        srv3.succeed("systemctl start dots-status-check.service")
        for m in (srv3, backup):
            wait_result(m, "system_srv3", True)

    with subtest("a failed backup is shown on both pages and alerted once, by backup"):
        before = alerts()
        srv3.succeed("dots-status-push backups_srv3-backup false 'borg exited with 2'")
        for m in (srv3, backup):
            wait_result(m, "backups_srv3-backup", False)
        wait_new_alert(before, "srv3-backup")
        # Tapping the alert opens the alerting host's status page.
        backup.succeed("grep -q 'backup:8080' /tmp/ntfy.log")

    with subtest("a failed unit on srv3 is reported"):
        before = alerts()
        srv3.fail("systemd-run --unit=broken --wait false")
        srv3.succeed("systemctl start dots-status-check.service")
        for m in (srv3, backup):
            wait_result(m, "system_srv3", False)
        wait_new_alert(before, "srv3")
        # The reason is on the status page.
        backup.succeed(
            "curl -fsS localhost:8080/api/v1/endpoints/system_srv3/statuses"
            " | jq -e '.results[-1].errors[0] | contains(\"broken.service\")'"
        )

    with subtest("autoUpgrade runs are reported; new generations separately"):
        # Gatus answers 404 for a push endpoint that has no results yet.
        def generations(m):
            rc, out = m.execute(
                "curl -fsS localhost:8080/api/v1/endpoints/upgrades_srv3-new-generation/statuses"
                " | jq '.results | length'"
            )
            return int(out) if rc == 0 else 0
        # Test VMs boot without a system profile; create generation 1.
        srv3.succeed(
            "mkdir -p /nix/var/nix/profiles",
            "ln -sfn /run/current-system /nix/var/nix/profiles/system-1-link",
            "ln -sfn system-1-link /nix/var/nix/profiles/system",
        )
        srv3.succeed("systemctl start nixos-upgrade.service")
        for m in (srv3, backup):
            wait_result(m, "upgrades_srv3", True)
            assert generations(m) == 0
        srv3.succeed("touch /tmp/upgrade-new && systemctl start nixos-upgrade.service")
        for m in (srv3, backup):
            m.wait_until_succeeds(
                "curl -fsS localhost:8080/api/v1/endpoints/upgrades_srv3-new-generation/statuses"
                " | jq -e '.results | length == 1'"
            )
        srv3.succeed("rm /tmp/upgrade-new && systemctl start nixos-upgrade.service")
        assert generations(srv3) == 1
        before = alerts()
        srv3.succeed("touch /tmp/upgrade-fail")
        srv3.fail("systemctl start nixos-upgrade.service")
        for m in (srv3, backup):
            wait_result(m, "upgrades_srv3", False)
        wait_new_alert(before, "srv3")
        backup.succeed(
            "curl -fsS localhost:8080/api/v1/endpoints/upgrades_srv3/statuses"
            " | jq -e '.results[-1].errors[0] | contains(\"nixos-upgrade failed\")'"
        )

    with subtest("srv3 never alerts about itself"):
        backup.fail("grep -q from-srv3 /tmp/ntfy.log")

    with subtest("when srv3 goes down, backup alerts"):
        before = int(backup.succeed("wc -l < /tmp/ntfy.log"))
        srv3.crash()
        backup.wait_until_succeeds(f"tail -n +{before + 1} /tmp/ntfy.log | grep -q srv3", timeout=600)
        print(backup.succeed("cat /tmp/ntfy.log"))
  '';
}
