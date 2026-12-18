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
      severity ? null,
      duration,
      query,
      summary,
    }:
    {
      inherit uid title;
      condition = "B";
      for = duration;
      # Reset a pending hold when its measurements stop, even if other series remain.
      noDataState = if duration == "0s" then "KeepLast" else "OK";
      missing_series_evals_to_resolve = 1;
      execErrState = "Error";
      notification_settings = notificationSettings;
      labels = lib.optionalAttrs (severity != null) { inherit severity; };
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

  tierQuery =
    {
      signal,
      metric,
      warning,
      critical,
      warningMinutes ? 30,
      criticalMinutes ? 15,
      when ? "",
    }:
    let
      qualified = if when == "" then metric else "(${metric}) * on (instance) group_left() (${when})";
      measured = "(${qualified}) and on (instance) (${freshNodeScrapes})";
      held =
        threshold: minutes:
        let
          samples = toString (minutes + 1);
          above = "(${measured}) >= bool ${toString threshold}";
          history = "(${above})[${samples}m:1m]";
        in
        # A partial history can confirm a low reading but cannot confirm sustained pressure.
        ''
          ((sum_over_time(${history}) >= ${samples}) * (${above}) / ${samples})
          or ((min_over_time(${history}) == 0) and (${above}))
          or ((${above}) == 0)
        '';
      criticalState = held critical criticalMinutes;
      warningState = held warning warningMinutes;
      labelTier = expression: severity: threshold: minutes: ''
        label_replace(
          label_replace(${expression}, "severity", "${severity}", "instance", ".+"),
          "threshold", "${toString threshold}% for ${toString minutes} minutes", "instance", ".+"
        )
      '';
    in
    ''
      label_replace(
        ${labelTier criticalState "critical" critical criticalMinutes}
        or ${labelTier "(${warningState}) * (1 - (${criticalState}))" "warning" warning warningMinutes},
        "signal", "${signal}", "instance", ".+"
      )
    '';
  tierAlert =
    uid: title: metrics:
    alert {
      inherit uid title;
      # Keep both tier identities stable while only the higher active tier can fire.
      duration = "0s";
      query = lib.concatMapStringsSep "\nor " tierQuery metrics;
      summary = "{{ $labels.signal }} on {{ $labels.instance }} reached {{ $labels.threshold }}.";
    };
  pressureMetric = signal: query: {
    inherit signal;
    metric = "100 * ${query}";
    warning = 70;
    critical = 90;
    warningMinutes = 15;
    criticalMinutes = 10;
  };
  # Three scrape intervals allow for brief gaps without Prometheus's longer instant-query lookback.
  scrapeWindow = "45s";
  fresh = selector: "time() - timestamp(${selector}) < 45";
  freshRate = selector: "(rate(${selector}[5m]) and (${fresh selector}))";
  freshScrapes = selector: "${selector} == 1 and (${fresh selector})";
  freshNodeScrapes = freshScrapes ''up{job="node"}'';
  bobFresh = freshScrapes ''up{job="node",instance="bob"}'';
  sierraNode = ''job="node",instance="sierra"'';
  collectorHealthy = collector: ''
    (${bobFresh}) and on (instance) (node_scrape_collector_success{job="node",instance="bob",collector="${collector}"} == 1)
  '';
  unavailable = labels: selector: ''
    max by (${labels}) (
      (last_over_time(${selector}[${scrapeWindow}]) == bool 0)
      or absent_over_time(${selector}[${scrapeWindow}])
    )
  '';
  # Overlap minute evaluations by one scrape so remote-write batches can arrive late.
  scrapeUnavailable = selector: ''
    max by (instance) (
      (max_over_time(${selector}[75s]) == bool 0)
      or absent_over_time(${selector}[75s])
    )
  '';
  mountUsed = mount: ''
    100 * (1 - node_filesystem_avail_bytes{job="node",${mount},fstype!="rootfs"}
      / node_filesystem_size_bytes{job="node",${mount},fstype!="rootfs"})
  '';
  cpuBusy = ''
    100 * (1 - avg by (instance, job) (${freshRate ''node_cpu_seconds_total{job="node",mode="idle"}''}))
  '';
  cpuPressure = freshRate ''node_pressure_cpu_waiting_seconds_total{job="node"}'';
  memoryPressure = freshRate ''node_pressure_memory_waiting_seconds_total{job="node"}'';
  pressureQueries = [
    {
      resource = "I/O";
      query = freshRate ''node_pressure_io_waiting_seconds_total{job="node"}'';
    }
    {
      resource = "IRQ";
      query = freshRate ''node_pressure_irq_stalled_seconds_total{job="node"}'';
    }
  ];
  longRunningUnits = [
    "atticd"
    "avahi-daemon"
    "bazarr"
    "bind"
    "nginx"
    "cloudflared-tunnel"
    "jackett"
    "jellyfin"
    "loki"
    "matrix-synapse"
    "murmur"
    "nfs-idmapd"
    "nfs-mountd"
    "nfs-server"
    "nfsdcld"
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
    "rpc-statd"
    "rpcbind"
    "rtorrent"
    "sonarr"
    "sshd"
    "svc-router"
    "systemd-timesyncd"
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
  minecraftOnBob = query: ''
    label_replace(label_replace(${query}, "server", "$1", "instance", "(.+)"),
      "instance", "bob", "server", ".+")
  '';
  monitoredServices = lib.concatMapStringsSep "|" (name: "${name}[.]service") longRunningUnits;
  monitoredServiceState = ''node_systemd_unit_state{job="node",instance="bob",state="active",name=~"${monitoredServices}"}'';
  missingServiceState = lib.concatMapStringsSep " or " (
    name: "absent_over_time(${serviceState name}[${scrapeWindow}])"
  ) longRunningUnits;
  missingRequiredCollector =
    lib.concatMapStringsSep " or "
      (
        collector:
        ''(absent_over_time(node_scrape_collector_success{job="node",instance="bob",collector="${collector}"}[2m]) and on (instance) (${bobFresh}))''
      )
      [
        "systemd"
        "zfs"
      ];
  backupFileTime =
    name:
    ''node_textfile_mtime_seconds{job="node",instance="bob",file="${textfileDirectory}/restic-${name}.prom"}'';
  backupEpoch = backupFileTime "monitoring-start";
  backupStates = lib.concatMapStringsSep "\n  or " (backup: ''
    label_replace(
      (time() - (
        max by (instance) (${backupFileTime backup.name})
        or max by (instance) (${backupEpoch})
      )) > bool ${toString (backup.hours * 3600)},
      "backup", "${backup.name}", "instance", ".+"
    )
  '') backupJobs;
  zpoolOnline = ''node_zfs_zpool_state{job="node",instance="bob",zpool="zpool",state="online"}'';
  bobVar = ''instance="bob",mountpoint="/var"'';
  gpuTemperature = ''nvidia_smi_temperature_gpu{job="nvidia",instance="deepthought"}'';
in
[
  (alert {
    uid = "sierra-unreachable";
    title = "Sierra exporter unreachable";
    severity = "critical";
    duration = "5m";
    query = scrapeUnavailable "up{${sierraNode}}";
    summary = "Bob has lost contact with Sierra's node exporter.";
  })
  (alert {
    uid = "bob-node-metrics-missing";
    title = "Bob node metrics missing";
    severity = "critical";
    duration = "5m";
    query = scrapeUnavailable ''up{job="node",instance="bob"}'';
    summary = "Mimir has no fresh, successful node scrape from Bob.";
  })
  (alert {
    uid = "bob-var-low-space";
    title = "Bob /var has less than 10% available";
    severity = "critical";
    duration = "15m";
    query = ''
      ((${mountUsed bobVar}) > bool 90)
      and (${fresh ''node_filesystem_avail_bytes{job="node",${bobVar},fstype!="rootfs"}''})
      and on (instance) (${bobFresh})
    '';
    summary = "Bob /var has less than 10% of its filesystem space available.";
  })
  (alert {
    uid = "bob-zpool-unhealthy";
    title = "Bob ZFS pool is not online";
    severity = "critical";
    duration = "2m";
    query = ''
      (${unavailable "instance, zpool" zpoolOnline})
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
      (${unavailable "instance" backupEpoch}) and on (instance) (${bobFresh})
    '';
    summary = "Bob's node exporter cannot see the Restic monitoring marker.";
  })
  (alert {
    uid = "backup-stale";
    title = "Bob backup is stale";
    severity = "critical";
    duration = "1m";
    query = ''
      (${backupStates}) and on (instance) (${bobFresh})
    '';
    summary = "There has been no recorded success for {{ $labels.backup }} within its freshness window.";
  })
  (alert {
    uid = "node-collector-error";
    title = "Node exporter collector error";
    severity = "warning";
    duration = "5m";
    # These default collectors have no data on the indicated hosts.
    query = ''
      max by (instance, collector) (
        ((node_scrape_collector_success{job="node"} == bool 0)
        unless node_scrape_collector_success{job="node",instance=~"bob|deepthought",collector=~"bcachefs|bonding|fibrechannel|infiniband|ipvs|mdadm|rapl|tapestats"}
        unless node_scrape_collector_success{job="node",instance="deepthought",collector=~"nfs|nfsd"}
        unless node_scrape_collector_success{job="node",instance="sierra",collector="os"})
        or (${missingRequiredCollector})
      ) and on (instance) (${freshNodeScrapes})
    '';
    summary = "The {{ $labels.collector }} collector has failed on {{ $labels.instance }}.";
  })
  (alert {
    uid = "node-textfile-error";
    title = "Node exporter textfile error";
    severity = "warning";
    duration = "5m";
    query = ''(node_textfile_scrape_error{job="node"} > bool 0) and on (instance) (${freshNodeScrapes})'';
    summary = "Node exporter cannot read a textfile metric on {{ $labels.instance }}.";
  })
  (alert {
    uid = "minecraft-world-slow-ticks";
    title = "Minecraft world tick time is high";
    severity = "warning";
    duration = "10m";
    query = minecraftOnBob ''
      (histogram_quantile(0.95, sum by (instance, name, le) (
        ${freshRate ''mc_dimension_tick_seconds_bucket{job="minecraft"}''}
      )) >= bool 0.05)
      and on (instance, name) (sum by (instance, name) (
        ${freshRate ''mc_dimension_tick_seconds_bucket{job="minecraft",le="+Inf"}''}
      ) > 0)
      and on (instance) (${freshScrapes ''up{job="minecraft"}''})
    '';
    summary = "The p95 tick time for {{ $labels.name }} on {{ $labels.server }} is at least 50 ms.";
  })
  (alert {
    uid = "deepthought-gpu-temperature";
    title = "Deepthought GPU temperature is high";
    severity = "warning";
    duration = "10m";
    query = "(${gpuTemperature} >= bool 85) and (${fresh gpuTemperature})";
    summary = "A GPU on Deepthought has been at or above 85°C for 10 minutes.";
  })
  (alert {
    uid = "bob-service-inactive";
    title = "Bob service is inactive";
    severity = "critical";
    duration = "5m";
    query = ''
      max by (instance, name) (
        (last_over_time(${monitoredServiceState}[${scrapeWindow}]) == bool 0) or (${missingServiceState})
      )
      and on (instance) (${collectorHealthy "systemd"})
    '';
    summary = "The continuously running {{ $labels.name }} on Bob is inactive or missing.";
  })
  (alert {
    uid = "bob-service-flapping";
    title = "Bob service is repeatedly changing state";
    severity = "warning";
    duration = "2m";
    query = ''
      max by (instance, name) (changes(${monitoredServiceState}[10m]) >= bool 6)
      and on (instance) (${collectorHealthy "systemd"})
    '';
    summary = "{{ $labels.name }} changed between active and inactive at least six times in ten minutes.";
  })
  (alert {
    uid = "minecraft-scrape";
    title = "Minecraft server metrics missing";
    severity = "warning";
    duration = "5m";
    query = minecraftOnBob (
      lib.concatMapStringsSep "\nor "
        (instance: ''
          (${scrapeUnavailable ''up{job="minecraft",instance="${instance}"}''})
          and on () ((${serviceState "minecraft-server-${instance}"} == 1) and on (instance) (${collectorHealthy "systemd"}))
        '')
        [
          "pwppp"
          "gigglesomething"
        ]
    );
    summary = "The {{ $labels.server }} Minecraft service is active, but its metrics are unavailable.";
  })
  (tierAlert "node-cpu" "Node CPU or load pressure" [
    {
      signal = "CPU busy";
      metric = cpuBusy;
      warning = 85;
      critical = 95;
    }
    {
      signal = "Normalized system load";
      metric = ''
        100 * node_load1{job="node"} / on (instance, job)
          count by (instance, job) (node_cpu_seconds_total{job="node",mode="idle"})
      '';
      warning = 85;
      critical = 95;
    }
    (pressureMetric "CPU pressure" cpuPressure)
  ])
  (tierAlert "node-memory" "Node memory pressure" [
    (pressureMetric "Memory pressure" memoryPressure)
    {
      signal = "RAM used";
      metric = ''
        100 * clamp_min(1 - node_memory_MemAvailable_bytes{job="node"}
          / node_memory_MemTotal_bytes{job="node"}, 0)
        or 100 * (node_memory_active_bytes{${sierraNode}} + node_memory_wired_bytes{${sierraNode}})
          / node_memory_size_bytes{${sierraNode}}
      '';
      warning = 80;
      critical = 90;
      # Sierra reports active and wired FreeBSD pages instead of Linux memory and PSI.
      when = "${memoryPressure} >= bool 0.01 or up{${sierraNode}} == bool 1";
    }
    {
      signal = "Swap used";
      metric = ''
        100 * (1 - node_memory_SwapFree_bytes{job="node"}
          / (node_memory_SwapTotal_bytes{job="node"} > 0))
        or 100 * node_memory_swap_used_bytes{${sierraNode}}
          / (node_memory_swap_size_bytes{${sierraNode}} > 0)
      '';
      warning = 10;
      critical = 25;
      when = ''
        ${memoryPressure} >= bool 0.01
        or (${freshRate "node_memory_swap_in_bytes_total{${sierraNode}}"}
          + ${freshRate "node_memory_swap_out_bytes_total{${sierraNode}}"}) > bool 0
      '';
    }
  ])
  (tierAlert "node-rootfs" "Root filesystem used" [
    {
      signal = "Root filesystem used";
      metric = mountUsed ''mountpoint="/"'';
      warning = 80;
      critical = 90;
    }
  ])
]
++ map (
  pressure:
  let
    title = "Node ${pressure.resource} pressure";
  in
  tierAlert "node-pressure-${lib.toLower (lib.replaceStrings [ "/" ] [ "" ] pressure.resource)}" title
    [
      (pressureMetric title pressure.query)
    ]
) pressureQueries
