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
  notificationSettings = {
    receiver = contactPoint;
    group_by = [
      "instance"
      "datasource_uid"
    ];
    group_wait = "1m";
    group_interval = "10m";
    repeat_interval = "12h";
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
                subject = ''{{ template "bob.email.subject" . }}'';
              };
            }
          ];
        }
      ];
      templates.settings.templates = [
        {
          orgID = 1;
          name = "Bob email subject";
          template = ''
            {{- define "bob.email.subject" -}}
              {{- $stale := false -}}
              {{- range .Alerts.Resolved -}}
                {{- if eq (index .Annotations "grafana_state_reason") "MissingSeries" -}}
                  {{- $stale = true -}}
                {{- end -}}
              {{- end -}}
              {{- if and (eq .Status "resolved") $stale -}}
                [METRICS MISSING] {{ .CommonLabels.alertname }}
              {{- else -}}
                {{ template "default.title" . }}
              {{- end -}}
            {{- end -}}
          '';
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
