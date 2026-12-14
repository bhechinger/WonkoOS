{
  lib,
  backupJobs,
  textfileDirectory,
  notificationSettings,
}:

let
  alert =
    {
      uid,
      title,
      severity,
      duration,
      query,
      summary,
      labels ? { },
    }:
    {
      inherit uid title;
      condition = "B";
      for = duration;
      noDataState = "KeepLast";
      execErrState = "Error";
      notification_settings = notificationSettings;
      labels = labels // {
        inherit severity;
      };
      annotations.summary = summary;
      data = [
        {
          refId = "A";
          datasourceUid = "mimir";
          relativeTimeRange = {
            from = 600;
            to = 0;
          };
          model = {
            refId = "A";
            datasource = {
              uid = "mimir";
              type = "prometheus";
            };
            expr = query;
            instant = true;
            range = false;
          };
        }
        {
          refId = "B";
          datasourceUid = "__expr__";
          relativeTimeRange = {
            from = 0;
            to = 0;
          };
          model = {
            refId = "B";
            datasource = {
              uid = "__expr__";
              type = "__expr__";
            };
            type = "math";
            expression = "$A > 0";
          };
        }
      ];
    };

  tiers =
    {
      uid,
      title,
      metric,
      warning,
      critical,
      warningFor ? "30m",
      criticalFor ? "15m",
      unit ? "%",
      when ? "",
    }:
    let
      measured =
        if when == "" then
          metric
        else
          ''
            ((${metric}) and on (instance) (${when})) or (${metric}) * 0
          '';
    in
    [
      (alert {
        uid = "${uid}-warning";
        title = "${title} warning";
        severity = "warning";
        duration = warningFor;
        query = "(${measured}) >= bool ${toString warning}";
        summary = "${title} is at least ${toString warning}${unit}.";
      })
      (alert {
        uid = "${uid}-critical";
        title = "${title} critical";
        severity = "critical";
        duration = criticalFor;
        query = "(${measured}) >= bool ${toString critical}";
        summary = "${title} is at least ${toString critical}${unit}.";
      })
    ];

  nodeUp = ''up{job="node",instance="bob"}'';
  bobFresh = "${nodeUp} == 1 and (time() - timestamp(${nodeUp}) < 60)";
  collectorHealthy = collector: ''
    (${bobFresh}) and on (instance) (node_scrape_collector_success{job="node",instance="bob",collector="${collector}"} == 1)
  '';
  # Look for both unsuccessful and missing samples over the same window.
  unavailable = labels: selector: window: ''
    max by (${labels}) (
      (max_over_time(${selector}[${window}]) == bool 0)
      or absent_over_time(${selector}[${window}])
    )
  '';
  mountUsed = mount: ''
    100 * (1 - node_filesystem_avail_bytes{job="node",${mount},fstype!="rootfs"}
      / node_filesystem_size_bytes{job="node",${mount},fstype!="rootfs"})
  '';
  cpuBusy = ''
    100 * (1 - avg by (instance, job) (rate(node_cpu_seconds_total{job="node",mode="idle"}[5m])))
  '';
  cpuPressure = ''rate(node_pressure_cpu_waiting_seconds_total{job="node"}[5m])'';
  memoryPressure = ''rate(node_pressure_memory_waiting_seconds_total{job="node"}[5m])'';
  pressureQueries = [
    {
      resource = "CPU";
      query = cpuPressure;
    }
    {
      resource = "Memory";
      query = memoryPressure;
    }
    {
      resource = "I/O";
      query = ''rate(node_pressure_io_waiting_seconds_total{job="node"}[5m])'';
    }
    {
      resource = "IRQ";
      query = ''rate(node_pressure_irq_stalled_seconds_total{job="node"}[5m])'';
    }
  ];
  longRunningUnits = [
    "atticd"
    "bind"
    "nginx"
    "cloudflared-tunnel"
    "jackett"
    "jellyfin"
    "loki"
    "matrix-synapse"
    "murmur"
    "nfs-server"
    "omnigraph"
    "paperless-consumer"
    "paperless-scheduler"
    "paperless-task-queue"
    "paperless-web"
    "phpfpm-rutorrent"
    "playit"
    "plex"
    "postfix"
    "postgresql"
    "protonmail-bridge"
    "redis-paperless"
    "restic-b2-gateway"
    "restic-gateway"
    "rtorrent"
    "sonarr"
    "sshd"
    "svc-router"
    "tailscaled"
    "tandoor-recipes"
    "tempo"
    "unifi"
    "zerotierone"
    "zfs-zed"
    "mc-router"
    "minecraft-server-pwppp"
    "minecraft-server-gigglesomething"
    "minecraft-server-wabba-weewa"
  ];
  serviceState =
    name: ''node_systemd_unit_state{job="node",instance="bob",state="active",name="${name}.service"}'';
  backupEpoch = ''node_textfile_mtime_seconds{job="node",instance="bob",file="${textfileDirectory}/restic-monitoring-start.prom"}'';
  zpoolOnline = ''node_zfs_zpool_state{job="node",instance="bob",zpool="zpool",state="online"}'';
in
[
  (alert {
    uid = "sierra-unreachable";
    title = "Sierra exporter unreachable";
    severity = "critical";
    duration = "0s";
    query = unavailable "instance" ''up{job="node",instance="sierra"}'' "5m";
    summary = "Bob has lost contact with Sierra's node exporter.";
  })
  (alert {
    uid = "bob-node-metrics-missing";
    title = "Bob node metrics missing";
    severity = "critical";
    duration = "5m";
    query = "(sum(${bobFresh}) or vector(0)) == bool 0";
    labels.instance = "bob";
    summary = "Mimir has no fresh, successful node scrape from Bob.";
  })
  (alert {
    uid = "bob-var-low-space";
    title = "Bob /var has less than 10% available";
    severity = "critical";
    duration = "15m";
    query = "(${mountUsed ''instance="bob",mountpoint="/var"''}) > bool 90";
    summary = "Bob /var has less than 10% of its filesystem space available.";
  })
  (alert {
    uid = "bob-zpool-unhealthy";
    title = "Bob ZFS pool is not online";
    severity = "critical";
    duration = "0s";
    query = ''
      (${unavailable "instance, zpool" zpoolOnline "2m"})
      and on (instance) (${collectorHealthy "zfs"})
    '';
    summary = "Bob's zpool is out of the online state.";
  })
  (alert {
    uid = "backup-metrics-missing";
    title = "Bob backup monitoring metrics missing";
    severity = "warning";
    duration = "3m";
    query = ''
      (${unavailable "instance" backupEpoch "2m"}) and on (instance) (${bobFresh})
    '';
    summary = "Bob's node exporter cannot see the Restic monitoring marker.";
  })
  (alert {
    uid = "node-collector-error";
    title = "Node exporter collector error";
    severity = "warning";
    duration = "5m";
    # These default collectors have no data on the indicated hosts.
    query = ''
      (node_scrape_collector_success{job="node"} == bool 0)
      unless node_scrape_collector_success{job="node",instance=~"bob|deepthought",collector=~"bcachefs|bonding|fibrechannel|infiniband|ipvs|mdadm|rapl|tapestats"}
      unless node_scrape_collector_success{job="node",instance="deepthought",collector=~"nfs|nfsd"}
      unless node_scrape_collector_success{job="node",instance="sierra",collector="os"}
    '';
    summary = "The {{ $labels.collector }} collector has failed on {{ $labels.instance }}.";
  })
  (alert {
    uid = "node-textfile-error";
    title = "Node exporter textfile error";
    severity = "warning";
    duration = "5m";
    query = ''node_textfile_scrape_error{job="node"} > bool 0'';
    summary = "Node exporter cannot read a textfile metric on {{ $labels.instance }}.";
  })
  (alert {
    uid = "minecraft-world-slow-ticks";
    title = "Minecraft world tick time is high";
    severity = "warning";
    duration = "10m";
    query = ''
      histogram_quantile(0.95, sum by (instance, name, le) (
        rate(mc_dimension_tick_seconds_bucket{job="minecraft"}[5m])
      )) >= bool 0.05
    '';
    summary = "The p95 tick time for {{ $labels.name }} on {{ $labels.instance }} is at least 50 ms.";
  })
  (alert {
    uid = "deepthought-gpu-temperature";
    title = "Deepthought GPU temperature is high";
    severity = "warning";
    duration = "10m";
    query = ''nvidia_smi_temperature_gpu{job="nvidia",instance="deepthought"} >= bool 85'';
    summary = "A GPU on Deepthought has been at or above 85°C for 10 minutes.";
  })
]
++ map (
  name:
  alert {
    uid = "bob-${name}";
    title = "Bob ${name} service is inactive";
    severity = "critical";
    duration = "0s";
    query = ''
      (${unavailable "instance, name" (serviceState name) "5m"})
      and on (instance) (${collectorHealthy "systemd"})
    '';
    summary = "The continuously running ${name}.service on Bob is inactive or missing.";
  }
) longRunningUnits
++
  map
    (
      instance:
      alert {
        uid = "minecraft-${instance}-scrape";
        title = "Minecraft metrics missing for ${instance}";
        severity = "warning";
        duration = "0s";
        query = ''
          (${unavailable "instance" ''up{job="minecraft",instance="${instance}"}'' "5m"})
          * on () group_left() (${serviceState "minecraft-server-${instance}"} and on (instance) (${collectorHealthy "systemd"}))
        '';
        summary = "The ${instance} Minecraft service is active, but its metrics are unavailable.";
      }
    )
    [
      "pwppp"
      "gigglesomething"
    ]
++ map (
  backup:
  alert {
    uid = "backup-${backup.name}-stale";
    title = "Backup ${backup.name} is stale";
    severity = "critical";
    duration = "1m";
    query = ''
      (time() - (
        max by (instance) (bob_backup_last_success_timestamp_seconds{job="node",instance="bob",backup="${backup.name}"})
        or max by (instance) (${backupEpoch})
      )) > bool ${toString (backup.hours * 3600)}
    '';
    summary = "There has been no recorded success for ${backup.name} in ${toString backup.hours} hours.";
  }
) backupJobs
++ lib.concatMap (
  pressure:
  tiers {
    uid = "node-pressure-${lib.toLower (lib.replaceStrings [ "/" ] [ "" ] pressure.resource)}";
    title = "Node ${pressure.resource} pressure";
    metric = "100 * ${pressure.query}";
    warning = 70;
    critical = 90;
    warningFor = "15m";
    criticalFor = "10m";
  }
) pressureQueries
++ lib.concatMap tiers [
  {
    uid = "node-cpu-busy";
    title = "Node CPU busy";
    metric = cpuBusy;
    warning = 85;
    critical = 95;
  }
  {
    uid = "node-load";
    title = "Node normalized system load";
    metric = ''
      100 * node_load1{job="node"} / on (instance, job)
        count by (instance, job) (node_cpu_seconds_total{job="node",mode="idle"})
    '';
    warning = 85;
    critical = 95;
    when = "(${cpuBusy}) >= 85 or (${cpuPressure}) >= 0.7";
  }
  {
    uid = "node-ram";
    title = "Node RAM used";
    metric = ''
      100 * clamp_min(1 - node_memory_MemAvailable_bytes{job="node"}
        / node_memory_MemTotal_bytes{job="node"}, 0)
    '';
    warning = 80;
    critical = 90;
    when = "${memoryPressure} >= 0.01";
  }
  {
    uid = "node-swap";
    title = "Node swap used";
    metric = ''
      100 * (1 - node_memory_SwapFree_bytes{job="node"}
        / (node_memory_SwapTotal_bytes{job="node"} > 0))
    '';
    warning = 10;
    critical = 25;
    when = "${memoryPressure} >= 0.01";
  }
  {
    uid = "node-rootfs";
    title = "Root filesystem used";
    metric = mountUsed ''mountpoint="/"'';
    warning = 80;
    critical = 90;
  }
]
