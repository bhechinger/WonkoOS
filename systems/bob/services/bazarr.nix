{ config, ... }:

{
  services.bazarr.enable = true;

  sops.secrets.bazarr-htpasswd = {
    sopsFile = ../secrets/bazarr.sops;
    format = "yaml";
    key = "htpasswd";
    group = config.services.nginx.group;
    mode = "0440";
    restartUnits = [ "nginx.service" ];
  };

  systemd.services.bazarr = {
    environment.DYNACONF_GENERAL__IP = "127.0.0.1";
    unitConfig.RequiresMountsFor = [ "/nfs/Plex" ];
  };
}
