{
  flake.modules.nixos.netbird = {config, ...}: {
    services.netbird.clients.default = {
      name = "netbird";
      port = 51820;
      interface = "wt0";
      hardened = false;
      ui.enable = true;
    };
    networking.firewall = {
      allowedUDPPorts = [
        config.services.netbird.clients.default.port
      ];
    };
    systemd.network.wait-online.enable = false;
    boot.initrd.systemd.network.wait-online.enable = false;
  };
}
