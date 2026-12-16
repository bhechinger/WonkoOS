{
  config,
  lib,
  pkgs,
  ...
}:

let
  smtpSecret = {
    sopsFile = ../secrets/grafana-smtp.sops;
    owner = "grafana";
    restartUnits = [ "grafana.service" ];
  };
  textfileDirectory = "/var/lib/node-exporter/textfile-collector";
  backupJobs = [
    {
      unit = "restic-backups-bob-services";
      name = "bob-services";
      hours = 3;
    }
    {
      unit = "restic-backups-minecraft";
      name = "minecraft";
      hours = 8;
    }
    {
      unit = "restic-copy-bob";
      name = "bob-b2-mirror";
      hours = 30;
    }
  ];
  contactPoint = "Bob email";
  notificationTiming = {
    group_wait = "1m";
    group_interval = "10m";
    repeat_interval = "12h";
  };
  notificationSettings = notificationTiming // {
    receiver = contactPoint;
    group_by = [
      "instance"
      "datasource_uid"
    ];
  };
  rules = import ./grafana-alert-rules.nix {
    inherit
      lib
      backupJobs
      textfileDirectory
      notificationSettings
      ;
  };
in
{
  sops.secrets = {
    grafana-smtp-user = smtpSecret;
    grafana-smtp-password = smtpSecret;
    grafana-alert-recipient = smtpSecret;
  };
  sops.templates.grafana-alert-environment = {
    content = ''
      GRAFANA_ALERT_EMAIL=${config.sops.placeholder.grafana-alert-recipient}
    '';
    restartUnits = [ "grafana.service" ];
  };

  services.grafana = {
    # A datasource outage should enter one notification group regardless of rule hold times.
    settings.feature_toggles.enable = "alertingIgnorePendingForNoDataAndError";
    settings.smtp = {
      enabled = true;
      host = "127.0.0.1:1025";
      user = "$__file{${config.sops.secrets.grafana-smtp-user.path}}";
      password = "$__file{${config.sops.secrets.grafana-smtp-password.path}}";
      from_address = "$__file{${config.sops.secrets.grafana-smtp-user.path}}";
      from_name = "Bob Grafana";
      startTLS_policy = "MandatoryStartTLS";
      skip_verify = false;
    };
    provision.alerting = {
      rules.settings.groups = [
        {
          orgId = 1;
          name = "Infrastructure";
          folder = "Observability";
          interval = "1m";
          inherit rules;
        }
      ];
      # Grafana uses the default receiver when it cannot evaluate a rule.
      policies.settings.policies = [
        (
          notificationTiming
          // {
            orgId = 1;
            receiver = contactPoint;
            group_by = [
              "alertname"
              "datasource_uid"
            ];
          }
        )
      ];
      contactPoints.settings.contactPoints = [
        {
          orgId = 1;
          name = contactPoint;
          receivers = [
            {
              uid = "bob-email";
              type = "email";
              disableResolveMessage = false;
              settings = {
                addresses = "$GRAFANA_ALERT_EMAIL";
                subject = ''
                  {{- $$stale := false -}}
                  {{- range .Alerts.Resolved -}}
                    {{- if and (ne (index .Labels "alertname") "DatasourceError") (eq (index .Annotations "grafana_state_reason") "MissingSeries" "NoData") -}}
                      {{- $$stale = true -}}
                    {{- end -}}
                  {{- end -}}
                  {{- if $$stale -}}[METRICS MISSING] {{ end -}}
                  {{ template "default.title" . -}}
                '';
              };
            }
          ];
        }
      ];
    };
  };

  services.prometheus.exporters.node.extraFlags = [
    "--collector.textfile.directory=${textfileDirectory}"
  ];

  systemd = {
    tmpfiles.rules = [
      "d ${textfileDirectory} 0755 root root -"
      "f ${textfileDirectory}/restic-monitoring-start.prom 0644 root root -"
    ];
    services =
      lib.listToAttrs (
        map (
          backup:
          lib.nameValuePair backup.unit {
            serviceConfig = {
              # A metrics write failure must not change the result of the backup.
              ExecStartPost = "-${lib.getExe' pkgs.coreutils "install"} -m 0644 /dev/null ${textfileDirectory}/restic-${backup.name}.prom";
              ReadWritePaths = [ "-${textfileDirectory}" ];
            };
          }
        ) backupJobs
      )
      // {
        grafana = {
          after = [ "protonmail-bridge.service" ];
          wants = [ "protonmail-bridge.service" ];
          environment.SSL_CERT_DIR = "%d:/etc/ssl/certs";
          serviceConfig = {
            EnvironmentFile = config.sops.templates.grafana-alert-environment.path;
            LoadCredential = "proton-bridge.pem:${./proton-bridge-ca.pem}";
          };
        };
      };
  };
}
