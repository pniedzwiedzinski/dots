{
  config,
  lib,
  ...
}:
let
  cfg = config.dots.grafana;
in
{
  options.dots.grafana = {
    enable = lib.mkEnableOption "Grafana monitoring dashboard";
  };

  config = lib.mkIf cfg.enable {
    services.grafana = {
      enable = true;
      settings = {
        # NixOS 26.05 removed the default secret_key. Keep Grafana's previous
        # built-in (publicly known) default so secrets already encrypted in
        # the database stay readable; there is no official rotation path.
        security.secret_key = "SW2YcwTIb9zpOOhoPsMm";

        server = {
          http_addr = "0.0.0.0";
          http_port = 3000;
          domain = "grafana.srv3.niedzwiedzinski.cyou";
        };
      };

      provision = {
        enable = true;
        dashboards.settings.providers = [
          {
            name = "Homelab Dashboards";
            options.path = "/etc/grafana/dashboards";
          }
        ];
        datasources.settings.datasources = [
          {
            name = "Prometheus";
            type = "prometheus";
            access = "proxy";
            url = "http://127.0.0.1:9090";
            isDefault = true;
            uid = "prometheus-default";
          }
        ];

        alerting = {
          rules.settings.groups = [
            {
              name = "Homelab Alerts";
              orgId = 1;
              folder = "Infrastructure";
              interval = "1m";
              rules = [
                {
                  uid = "systemd_failed";
                  title = "Systemd Unit Failed";
                  condition = "A";
                  data = [
                    {
                      refId = "A";
                      queryType = "";
                      relativeTimeRange = {
                        from = 600;
                        to = 0;
                      };
                      datasourceUid = "prometheus-default";
                      model = {
                        expr = "node_systemd_unit_state{state=\"failed\"} == 1";
                        refId = "A";
                        intervalMs = 1000;
                        maxDataPoints = 43200;
                      };
                    }
                  ];
                  noDataState = "NoData";
                  execErrState = "Error";
                  for = "5m";
                  annotations = {
                    summary = "Systemd unit failed on {{ $labels.instance }}";
                    description = "Unit {{ $labels.name }} is in failed state.";
                  };
                }
                {
                  uid = "borg_backup_stale";
                  title = "Borg Backup Stale or Failed";
                  condition = "A";
                  data = [
                    {
                      refId = "A";
                      queryType = "";
                      relativeTimeRange = {
                        from = 600;
                        to = 0;
                      };
                      datasourceUid = "prometheus-default";
                      model = {
                        expr = "(time() - backup_last_success_time{job=\"backup_borg\"}) > 86400 or job_executed_successful{job=\"backup_borg\"} == 0";
                        refId = "A";
                        intervalMs = 1000;
                        maxDataPoints = 43200;
                      };
                    }
                  ];
                  noDataState = "Alerting";
                  execErrState = "Error";
                  for = "5m";
                  annotations = {
                    summary = "Borg backup failed or is stale on {{ $labels.instance }}";
                    description = "The borg backup hasn't run successfully in over 24 hours or the last run failed.";
                  };
                }
              ];
            }
          ];
        };
      };
    };

    environment.etc."grafana/dashboards/homelab.json".source = ./dashboards/homelab.json;
  };
}
