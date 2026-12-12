{
  flake.modules.nixos.docker = {pkgs, ...}: {
    virtualisation.podman = {
      enable = true;
      autoPrune.enable = true;
      dockerSocket.enable = true;
      dockerCompat = true;
    };
    environment.systemPackages = with pkgs; [podman-compose];
    users.users.containers = {
      isSystemUser = true;
      autoSubUidGidRange = true;
      group = "containers";
    };
    users.groups.containers = {};
    users.users."matt".extraGroups = ["podman"];
    systemd.user.services.podman = {
      after = ["default.target"];
      wantedBy = ["default.target"];
    };
  };
}
