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
  recordBackup = pkgs.writeShellApplication {
    name = "record-backup-success";
    text = ''
      target="${textfileDirectory}/restic-$1.prom"
      tmp=$(mktemp "$target.XXXXXX")
      trap 'rm -f -- "$tmp"' EXIT
      printf 'bob_backup_last_success_timestamp_seconds{backup="%s"} %s\n' "$1" "$(date +%s)" > "$tmp"
      chmod 0644 "$tmp"
      mv -T -- "$tmp" "$target"
    '';
  };
  rules = import ./grafana-alert-rules.nix { inherit lib backupJobs textfileDirectory; };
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
          name = "Bob email";
          receivers = [
            {
              uid = "bob-email";
              type = "email";
              disableResolveMessage = false;
              settings.addresses = "$GRAFANA_ALERT_EMAIL";
            }
          ];
        }
      ];
      policies.settings.policies = [
        {
          orgId = 1;
          receiver = "Bob email";
          group_by = [ "instance" ];
          group_wait = "1m";
          group_interval = "10m";
          repeat_interval = "12h";
          routes = [
            {
              receiver = "Bob email";
              object_matchers = [
                [
                  "alertname"
                  "="
                  "DatasourceError"
                ]
              ];
              group_by = [ "datasource_uid" ];
              group_wait = "5m";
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
              ExecStartPost = "-${lib.getExe recordBackup} ${backup.name}";
              ReadWritePaths = [ textfileDirectory ];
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
            LoadCredential = "proton-bridge.pem:${config.services.paperless.settings.PAPERLESS_EMAIL_CERTIFICATE_LOCATION}";
          };
        };
      };
  };
}
