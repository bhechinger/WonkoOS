{
  self,
  lib,
  pkgs,
}:
let
  config = self.nixosConfigurations.bob.config;
  names = [
    "pwppp"
    "gigglesomething"
    "wabba-weewa"
  ];
  profile = name: "/nix/var/nix/profiles/per-user/root/minecraft-${name}";
in
assert config.services.nginx.virtualHosts."minecraft.4amlunch.net".root == profile "site";
assert lib.all (
  name:
  config.systemd.services."minecraft-whitelist-${name}".script
  == "exec ${profile name}/apply-whitelist"
) names;
pkgs.runCommand "minecraft-deployments-test"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.gnumake
    ];
  }
  ''
    python ${./minecraft-deployments-test.py} ${../Makefile} \
      ${lib.concatMapStringsSep " " (
        name: "${name} ${config.system.build.minecraftDeployments.${name}}"
      ) names}
    touch "$out"
  ''
