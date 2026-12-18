{
  services.bazarr.enable = true;

  systemd.services.bazarr = {
    environment.DYNACONF_GENERAL__IP = "127.0.0.1";
    unitConfig.RequiresMountsFor = [ "/nfs/Plex" ];
  };
}
