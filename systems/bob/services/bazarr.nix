{
  config,
  lib,
  pkgs,
  ...
}:

{
  services.bazarr = {
    enable = true;

    # Backport the Nixpkgs update that fixes TVSubtitles until stable catches up.
    package = lib.mkIf (lib.versionOlder pkgs.bazarr.version "1.6.3") (
      (pkgs.bazarr.override {
        buildNpmPackage =
          args:
          pkgs.buildNpmPackage (
            args
            // {
              npmDepsHash = "sha256-4ilueICseCNoGqJMKhIv6PN827DddiN+Ct4BLxFY+MQ=";
            }
          );
      }).overrideAttrs
        (finalAttrs: {
          version = "1.6.3";
          src = pkgs.fetchFromGitHub {
            owner = "morpheus65535";
            repo = "bazarr";
            tag = "v${finalAttrs.version}";
            hash = "sha256-faD+Ps6FD+LrC2UkPwrnKhv3Puo9SA6vZ3pApre8ieM=";
          };
          patches = [ ];
        })
    );
  };

  sops.secrets = {
    bazarr-htpasswd = {
      sopsFile = ../secrets/bazarr.sops;
      format = "yaml";
      key = "htpasswd";
      group = config.services.nginx.group;
      mode = "0440";
      restartUnits = [ "nginx.service" ];
    };
    bazarr-password = {
      sopsFile = ../secrets/bazarr.sops;
      format = "yaml";
      key = "password";
      mode = "0400";
    };
  };

  systemd.services.bazarr = {
    environment.DYNACONF_GENERAL__ALLOWED_HOSTS = builtins.toJSON [ "bazarr.4amlunch.net" ];
    environment.DYNACONF_GENERAL__IP = "127.0.0.1";
    unitConfig.RequiresMountsFor = [ "/nfs/Plex" ];
  };
}
