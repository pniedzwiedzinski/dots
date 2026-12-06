# Homelab status pages and alerts with Gatus.
#
# Every srv host reports its own health (failed units, full disks, ZFS,
# problems other modules write to `problemsDir`),
# autoUpgrade runs (and whether they produced a new generation) and backup
# results to all status hosts; status hosts (dots.status.enable) also
# check every host and srv3's web services. Each problem is alerted to ntfy by
# exactly one status host, never by the host that is affected, so an outage of
# srv3 is reported by backup and vice versa.
#
# Secrets (not in the repo), one file per host at `secretsFile`:
#   GATUS_PUSH_TOKEN=<random string, the same on every srv host>
#   NTFY_TOPIC=<random ntfy.sh topic, only needed on status hosts>
{
  config,
  lib,
  pkgs,
  inputs ? { },
  ...
}:
let
  cfg = config.dots.status;
  hostName = config.networking.hostName;
  port = 8080;

  # Defaults derived from the flake: every srv host, its Traefik services and
  # borg jobs. New services and hosts are monitored without extra config.
  flakeHosts = lib.filterAttrs (_: h: h.config.srv.enable or false) (
    inputs.self.nixosConfigurations or { }
  );
  defaultTargets = lib.mapAttrs (name: h: {
    statusPage = h.config.dots.status.enable;
    services = lib.optionals h.config.dots.traefik.enable (
      map (s: {
        inherit (s) name;
        url = "http://${s.name}.${name}.${h.config.dots.traefik.domain}";
      }) h.config.dots.traefik.services
    );
    backups = lib.attrNames h.config.services.borgbackup.jobs;
    autoUpgrade = h.config.system.autoUpgrade.enable;
  }) flakeHosts;

  statusHosts = lib.sort lib.lessThan (
    lib.attrNames (lib.filterAttrs (_: t: t.statusPage) cfg.targets)
  );
  # The status host that alerts about `target`: never the target itself.
  alerter = target: lib.findFirst (h: h != target) null statusHosts;
  alertsFor = target: extra: lib.optional (alerter target == hostName) ({ type = "ntfy"; } // extra);

  check =
    {
      group,
      name,
      url,
      target,
      conditions,
    }:
    {
      inherit
        group
        name
        url
        conditions
        ;
      interval = "1m";
      alerts = alertsFor target { };
    };

  push =
    {
      group,
      name,
      target,
      heartbeat,
    }:
    {
      inherit group name;
      token = "\${GATUS_PUSH_TOKEN}";
      heartbeat.interval = heartbeat;
      # A reported failure is alerted immediately, not after 3 reports.
      alerts = alertsFor target { failure-threshold = 1; };
    };

  endpoints = lib.concatLists (
    lib.mapAttrsToList (
      host: t:
      [
        (check {
          group = "hosts";
          name = host;
          url = "icmp://${host}";
          target = host;
          conditions = [ "[CONNECTED] == true" ];
        })
      ]
      ++ lib.optional t.statusPage (check {
        group = "status-pages";
        name = host;
        url = "http://${host}:${toString port}/health";
        target = host;
        conditions = [ "[STATUS] == 200" ];
      })
      ++ map (
        s:
        check {
          group = host;
          inherit (s) name url;
          target = host;
          # Up if it answers at all; redirects and login pages are fine.
          conditions = [ "[STATUS] < 500" ];
        }
      ) t.services
    ) cfg.targets
  );

  externalEndpoints = lib.concatLists (
    lib.mapAttrsToList (
      host: t:
      [
        (push {
          group = "system";
          name = host;
          target = host;
          heartbeat = "15m";
        })
      ]
      ++ map (
        job:
        push {
          group = "backups";
          name = "${host}-${job}";
          target = host;
          heartbeat = "26h";
        }
      ) t.backups
      ++ lib.optionals t.autoUpgrade [
        # Every autoUpgrade run; alerts on failure or when it stops running.
        (push {
          group = "upgrades";
          name = host;
          target = host;
          heartbeat = "26h";
        })
        # Only runs that activated a new generation (no heartbeat, no alerts).
        {
          group = "upgrades";
          name = "${host}-new-generation";
          token = "\${GATUS_PUSH_TOKEN}";
        }
      ]
    ) cfg.targets
  );

  # Hooks around nixos-upgrade.service (system.autoUpgrade).
  profile = "/nix/var/nix/profiles/system";
  upgradeStateFile = "/run/dots-status-upgrade-before";
  upgradeBefore = pkgs.writeShellScript "dots-status-upgrade-before" ''
    # Never fail the upgrade because of reporting.
    ${pkgs.coreutils}/bin/readlink ${profile} > ${upgradeStateFile} || true
  '';
  upgradeReport = pkgs.writeShellApplication {
    name = "dots-status-upgrade-report";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      before=$(cat ${upgradeStateFile} 2>/dev/null || true)
      after=$(readlink ${profile} || true)

      # SERVICE_RESULT and EXIT_STATUS are set by systemd for ExecStopPost.
      if [[ "''${SERVICE_RESULT:-}" == success ]]; then
        ${lib.getExe pushScript} upgrades_${hostName} true || true
      else
        ${lib.getExe pushScript} upgrades_${hostName} false           "nixos-upgrade failed: ''${SERVICE_RESULT:-unknown} (exit ''${EXIT_STATUS:-?})" || true
      fi

      if [[ -n "$before" && "$before" != "$after" ]]; then
        echo "new generation: $after"
        ${lib.getExe pushScript} upgrades_${hostName}-new-generation true || true
      fi
    '';
  };

  # dots-status-push <group>_<name> <true|false> [message]
  pushScript = pkgs.writeShellApplication {
    name = "dots-status-push";
    runtimeInputs = [ pkgs.curl ];
    text = ''
      key="$1"
      success="$2"
      message="''${3:-}"

      if [[ ! -r ${lib.escapeShellArg cfg.secretsFile} ]]; then
        echo "dots-status-push: ${cfg.secretsFile} is missing" >&2
        exit 1
      fi
      # shellcheck disable=SC1091
      source ${lib.escapeShellArg cfg.secretsFile}

      rc=0
      for host in ${lib.escapeShellArgs statusHosts}; do
        if ! curl -fsS --max-time 10 -X POST \
          -H "Authorization: Bearer $GATUS_PUSH_TOKEN" \
          --get --data-urlencode "success=$success" --data-urlencode "error=$message" \
          "http://$host:${toString port}/api/v1/endpoints/$key/external"; then
          echo "dots-status-push: could not report $key to $host" >&2
          rc=1
        fi
      done
      exit "$rc"
    '';
  };

  systemCheck = pkgs.writeShellApplication {
    name = "dots-status-check";
    runtimeInputs =
      with pkgs;
      [
        coreutils
        gawk
        systemd
      ]
      ++ lib.optional config.boot.zfs.enabled config.boot.zfs.package;
    text = ''
      problems=()

      failed=$(systemctl list-units --state=failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')
      if [[ -n "$failed" ]]; then
        problems+=("failed units: $failed")
      fi

      while read -r used target; do
        if (( ''${used%\%} >= ${toString cfg.diskThreshold} )); then
          problems+=("disk $target $used full")
        fi
      done < <(df --output=pcent,target -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs | tail -n +2)

      # One problem per file, written by other services (e.g. fan-control).
      for file in ${cfg.problemsDir}/*; do
        [[ -f "$file" ]] && problems+=("$(head -n 1 "$file")")
      done

      ${lib.optionalString config.boot.zfs.enabled ''
        while read -r pool health; do
          if [[ "$health" != ONLINE ]]; then
            problems+=("zpool $pool $health")
          fi
        done < <(zpool list -H -o name,health)
      ''}

      if (( ''${#problems[@]} == 0 )); then
        exec ${lib.getExe pushScript} system_${hostName} true
      fi
      message=$(IFS=';'; echo "''${problems[*]}")
      echo "$message" >&2
      exec ${lib.getExe pushScript} system_${hostName} false "$message"
    '';
  };
in
{
  options.dots.status = {
    enable = lib.mkEnableOption "the Gatus status page on this host";

    reporting.enable = lib.mkEnableOption "reporting this host's health to the status hosts";

    problemsDir = lib.mkOption {
      type = lib.types.str;
      default = "/run/dots-status/problems";
      description = ''
        Directory where other services report problems: each file holds a
        one-line message and is included in the host's health report while
        it exists.
      '';
    };

    secretsFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/secrets/status.env";
      description = "Env file with GATUS_PUSH_TOKEN (and NTFY_TOPIC on status hosts).";
    };

    url = lib.mkOption {
      type = lib.types.str;
      default = "http://${hostName}:${toString port}";
      defaultText = lib.literalExpression ''"http://''${config.networking.hostName}:8080"'';
      description = ''
        Address of this status page, opened when tapping an alert (ntfy does
        not show the error itself; the page does).
      '';
    };

    ntfyUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://ntfy.sh";
      description = "ntfy server for alerts.";
    };

    diskThreshold = lib.mkOption {
      type = lib.types.ints.between 1 100;
      default = 90;
      description = "Report a problem when a filesystem is at least this full (percent).";
    };

    targets = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            statusPage = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            services = lib.mkOption {
              type = lib.types.listOf (lib.types.attrsOf lib.types.str);
              default = [ ];
              description = "Web services: { name, url }.";
            };
            backups = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Borg job names that report their result.";
            };
            autoUpgrade = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Whether the host runs system.autoUpgrade and reports it.";
            };
          };
        }
      );
      default = defaultTargets;
      defaultText = lib.literalMD "every host of this flake with `srv.enable`";
      description = "Hosts to monitor, keyed by Tailscale host name.";
    };

    pushCommand = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = lib.getExe pushScript;
      description = "dots-status-push <group>_<name> <true|false> [message]";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      services.gatus = {
        enable = true;
        environmentFile = cfg.secretsFile;
        settings = {
          web.port = port;
          ui.title = "Status: ${hostName}";
          storage = {
            type = "sqlite";
            path = "/var/lib/gatus/data.db";
          };
          alerting.ntfy = {
            url = cfg.ntfyUrl;
            topic = "\${NTFY_TOPIC}";
            click = cfg.url;
            priority = 4;
            default-alert = {
              failure-threshold = 3;
              success-threshold = 2;
              send-on-resolved = true;
            };
          };
          inherit endpoints;
          external-endpoints = externalEndpoints;
        };
      };

      networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ port ];
    })

    (lib.mkIf cfg.reporting.enable {
      environment.systemPackages = [ pushScript ];

      systemd.services.dots-status-check = {
        description = "Report host health to the status pages";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe systemCheck;
        };
      };

      systemd.services.nixos-upgrade.serviceConfig = lib.mkIf config.system.autoUpgrade.enable {
        ExecStartPre = [ upgradeBefore ];
        ExecStopPost = [ (lib.getExe upgradeReport) ];
      };

      systemd.timers.dots-status-check = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2m";
          OnUnitActiveSec = "5m";
        };
      };
    })
  ];
}
