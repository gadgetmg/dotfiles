{
  flake.nixosModules.foxbridge = {
    config,
    lib,
    pkgs,
    ...
  }: let
    inherit (lib) mkEnableOption mkOption types;
    cfg = config.services.foxbridge;
  in {
    options.services.foxbridge = {
      enable = mkEnableOption "the Foxbridge + Camoufox browser runtime";

      package = mkOption {
        type = types.package;
        default = pkgs.foxbridge;
        defaultText = lib.literalExpression "pkgs.foxbridge";
        description = "The Foxbridge CDP proxy package to run.";
      };

      camoufoxPackage = mkOption {
        type = types.package;
        default = pkgs.camoufox;
        defaultText = lib.literalExpression "pkgs.camoufox";
        description = "The Camoufox (anti-detect Firefox) package Foxbridge launches.";
      };

      user = mkOption {
        type = types.str;
        default = "foxbridge";
        description = "System user running the browser runtime.";
      };

      group = mkOption {
        type = types.str;
        default = "foxbridge";
        description = "System group of the runtime user.";
      };

      port = mkOption {
        type = types.port;
        default = 9222;
        description = "TCP port Foxbridge serves the CDP WebSocket endpoint.";
      };

      stateDir = mkOption {
        type = types.path;
        default = "/var/lib/foxbridge";
        description = "Persistent home dir for the browser (Camoufox profile/cache).";
      };

      backend = mkOption {
        type = types.str;
        default = "juggler";
        description = "Backend foxbridge uses to communicate with Camoufox.";
      };

      camoufox = {
        humanize = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Enable Camoufox `humanize` (natural mouse trajectories and delays),
            delivered as CAMOU_CONFIG_1='{"humanize":true}' — the env-var config
            channel Camoufox reads (small config fits a single 32767-byte chunk).
          '';
        };
      };
    };
    config = lib.mkIf cfg.enable {
      users.groups.${cfg.group} = {};
      users.users.${cfg.user} = {
        inherit (cfg) group;
        isSystemUser = true;
        extraGroups = ["render" "video"];
        # Foxbridge launches Camoufox as a child; it needs no shell login.
        shell = "${pkgs.bash}/bin/bash";
        home = "/var/empty";
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.stateDir} 0700 ${cfg.user} ${cfg.group} - -"
      ];

      systemd.services.foxbridge = {
        description = "Foxbridge CDP compatibility layer for Camoufox";
        documentation = ["https://github.com/VulpineOS/foxbridge"];
        wantedBy = ["multi-user.target"];
        after = ["network-online.target"];
        wants = ["network-online.target"];

        serviceConfig = {
          Type = "simple";
          User = cfg.user;
          Group = cfg.group;
          WorkingDirectory = cfg.stateDir;

          ExecStart = "${lib.getExe cfg.package} --port ${toString cfg.port} --backend ${cfg.backend} --binary ${lib.getExe cfg.camoufoxPackage} --headless";

          Environment =
            [
              "HOME=${cfg.stateDir}"
            ]
            ++ lib.optionals cfg.camoufox.humanize [
              "CAMOU_CONFIG_1=${builtins.toJSON {humanize = true;}}"
            ];

          Restart = "on-failure";
          RestartSec = 3;
          TimeoutStartSec = 60;
          KillMode = "mixed";
          GuessMainPID = true;

          # GPU acceleration: access to render node for EGL / WebRender and VA-API
          DevicePolicy = "closed";
          DeviceAllow = [
            "/dev/dri/renderD128 rw"
            "/dev/dri/card0 rw"
          ];
          PrivateDevices = false;

          AmbientCapabilities = "";
          CapabilityBoundingSet = "";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectProc = "invisible";
          ProtectSystem = "strict";
          ReadWritePaths = [cfg.stateDir];
          RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [
            "@system-service"
            "~@privileged"
          ];
        };
      };
    };
  };
}
