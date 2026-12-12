{inputs, ...}: {
  flake = {
    modules.nixos.llama = {
      pkgs,
      lib,
      config,
      ...
    }: {
      imports = [inputs.sops-nix.nixosModules.sops];

      sops.secrets = {
        "caddy.env" = {
          sopsFile = ./secrets.yaml;
          group = "caddy";
          mode = "440";
        };
        "hermes-agent.env".sopsFile = ./secrets.yaml;
        "searx.env".sopsFile = ./secrets.yaml;
      };

      environment.systemPackages = with pkgs; [llama-cpp hermes-desktop strata radiance];

      security.pam.loginLimits = [
        {
          domain = "*";
          type = "-";
          item = "memlock";
          value = "unlimited";
        }
      ];

      systemd.tmpfiles.rules = [
        "d /var/lib/hermes/.hermes 0750 10000 10000 -"
        "d /var/lib/camofox/.camofox 0750 10000 10000 -"
      ];

      virtualisation.oci-containers.containers = {
        hermes-agent = {
          image = "docker.io/nousresearch/hermes-agent:v1.0.0";
          autoStart = true;
          extraOptions = ["--network=host"];
          volumes = [
            "/var/lib/hermes/.hermes:/opt/data"
          ];
          environment = {
            HERMES_DASHBOARD = "1";
            HERMES_DASHBOARD_PUBLIC_URL = "https://hermes.seigra.net";
            HERMES_DASHBOARD_SESSION_TOKEN = "insecure";
            CAMOFOX_URL = "http://localhost:9377";
            SEARXNG_URL = "https://search.seigra.net";
          };
          environmentFiles = [config.sops.secrets."hermes-agent.env".path];
          cmd = ["gateway" "run"];
        };

        camofox = {
          image = "ghcr.io/jo-inc/camofox-browser:1.19.0";
          autoStart = true;
          ports = [
            "127.0.0.1:9377:9377"
            "127.0.0.1:6080:6080"
          ];
          volumes = [
            "/var/lib/camofox/.camofox:/root/.camofox"
          ];
          environment = {
            ENABLE_VNC = "1";
            VNC_BIND = "0.0.0.0";
          };
        };
      };

      services = {
        llama-swap = {
          port = 8080;
          enable = true;
          validateConfigFile = false;
          settings = let
            llama-server = hf-repo: settings:
              toString [
                (lib.getExe' pkgs.llama-cpp "llama-server")
                (lib.cli.toCommandLine (optionName: {
                    option = "--${optionName}";
                    sep = " ";
                    explicitBool = false;
                  }) ({
                      inherit hf-repo;
                      port = "\${PORT}";
                      no-ui = true;
                      n-gpu-layers = "all";
                      no-mmproj-offload = true;
                      override-tensor = "per_layer_token_embd=CPU,token_embd.weight=CPU";
                      fit-target = "512";
                      cache-type-k = "q8_0";
                      cache-type-v = "q8_0";
                      spec-type = "ngram-mod";
                    }
                    // settings))
              ];
            strata = family: model: settings: let
              installArgs = toString [
                (lib.cli.toCommandLine
                  (optionName: {
                    option = "--${optionName}";
                    sep = " ";
                    explicitBool = false;
                  }) {inherit family model;})
              ];
              userArgs = builtins.toJSON (lib.strings.splitString " " (toString (lib.cli.toCommandLine
                (optionName: {
                  option = "--${optionName}";
                  sep = " ";
                  explicitBool = false;
                })
                settings)));
            in
              toString [
                (pkgs.writeShellScript "strata.sh" ''
                  configFile=/var/cache/llama-swap/.local/share/strata/install/${lib.toLower "strata-${family}-${model}.json"}
                  ${lib.getExe pkgs.strata} install ${installArgs} --port $1 --no-start --yes
                  ${lib.getExe pkgs.jq} '.user_args = ${userArgs}' $configFile | ${lib.getExe' pkgs.moreutils "sponge"} $configFile
                  ${lib.getExe pkgs.strata} serve --config $configFile
                '')
                "\${PORT}"
              ];
            radiance = name: model: settings: let
              config = pkgs.writeText "radiance.json" (builtins.toJSON {
                memory = {
                  gpu-headroom-mib = 0;
                  host-headroom-mib = 0;
                  queue-reserve = 1;
                };
                server = {
                  allow-host = "llama.seigra.net";
                  host = "127.0.0.1";
                };
                models = {
                  "${name}" =
                    {
                      inherit model;
                      max-num-seqs = 1;
                      kv-cache-dtype = "i8";
                      ngram-placement = "disk";
                      vision-tower-placement = "ram";
                    }
                    // settings;
                };
              });
            in
              toString [
                (pkgs.writeShellScript "radiance.sh" ''
                  ${lib.getExe pkgs.radiance} --config <(${lib.getExe pkgs.jq} ".server.port = $1" ${config})
                '')
                "\${PORT}"
              ];
          in {
            store.path = "/var/cache/llama-swap/metrics.db";
            healthCheckTimeout = 900;
            models = {
              "qwen/qwen4-35b-a3b" = {
                cmd = radiance "qwen/qwen4-35b-a3b" "/opt/models/qwen4-35b-a3b-iq4r-v4-df2.rad" {
                  placement = "expert_tiered";
                  max-model-len = 524288; # 512k
                  host-pool-mib = 32768;
                  max-num-seqs = 2;
                };
              };
              "thinkingmachines/inkling-2-mini" = {
                cmd = radiance "thinkingmachines/inkling-2-mini" "/opt/models/inkling-2-mini-iq4r-v4.rad" {
                  placement = "expert_tiered";
                  max-model-len = 524288; # 512k
                  host-pool-mib = 32768;
                  max-num-seqs = 2;
                };
              };
              "qwen/qwen3.8-27b" = {
                cmd = radiance "qwen/qwen3.8-27b" "/opt/models/qwen3.8-27b-iq3r-v4.rad" {
                  max-model-len = 114688; # 112k
                  max-num-seqs = 2;
                  kv-cache-dtype = "i4r";
                  state-cache-dtype = "f16";
                };
              };
              "liquid/lfm-3-1.7b" = {
                cmd = radiance "liquid/lfm-3-1.7b" "/opt/models/lfm3-1.7b-iq8r.rad" {
                  max-num-seqs = 16;
                  vision-tower-placement = "vram";
                  default-max-tokens = 2097152;
                  max-model-len = 262144;
                };
              };
            };
          };
        };

        open-webui = {
          enable = true;
          port = 8081;
        };

        searx = {
          enable = true;
          settings = {
            server.port = 8082;
            search.formats = ["html" "json"];
            engines = [
              {
                name = "brave";
                disabled = true;
              }
            ];
          };
          environmentFile = config.sops.secrets."searx.env".path;
        };

        caddy = {
          enable = true;
          package = with pkgs;
            caddy.withPlugins {
              plugins = ["github.com/caddy-dns/cloudflare@v0.2.4"];
              hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
            };
          environmentFile = "/run/secrets/caddy.env";
          globalConfig = ''
            acme_dns cloudflare {env.CF_API_TOKEN}
          '';
          virtualHosts = {
            "llama.seigra.net".extraConfig = ''
              reverse_proxy http://localhost:8080
              tls {
                propagation_timeout -1
                propagation_delay 10s
              }
            '';
            "chat.seigra.net".extraConfig = ''
              reverse_proxy http://localhost:${toString config.services.open-webui.port}
              tls {
                propagation_timeout -1
                propagation_delay 10s
              }
            '';
            "search.seigra.net".extraConfig = ''
              reverse_proxy http://localhost:${toString config.services.searx.settings.server.port}
              tls {
                propagation_timeout -1
                propagation_delay 10s
              }
            '';
            "hermes.seigra.net".extraConfig = ''
              reverse_proxy http://localhost:9120
              tls {
                propagation_timeout -1
                propagation_delay 10s
              }
              request_header X-Hermes-Session-Token insecure
            '';
          };
        };
      };

      users.users.llama-swap = {
        group = "llama-swap";
        isSystemUser = true;
      };
      users.groups.llama-swap = {};

      systemd.services = {
        llama-swap = {
          path = with pkgs; [rocmPackages.rocm-smi bash coreutils];
          environment = {
            LD_LIBRARY_PATH = lib.makeLibraryPath (with pkgs; [
              rocmPackages.rocm-smi
              libdrm
            ]);
            HOME = "/var/cache/llama-swap";
            STRATA_ALLOWED_HOSTS = "llama.seigra.net";
          };
          serviceConfig = {
            User = "llama-swap";
            Group = "llama-swap";
            DynamicUser = lib.mkForce false;
          };
        };

        donsetch = {
          description = "donsetch - Web fetch, search, and crawl for AI agents.";
          documentation = ["https://github.com/dondai44423/donsetch"];
          wantedBy = ["multi-user.target"];
          after = ["network.target"];
          serviceConfig = {
            Type = "simple";
            ExecStart = lib.escapeShellArgs [
              (lib.getExe pkgs.mcp-proxy)
              "--port"
              "8765"
              "--"
              (lib.getExe pkgs.donsetch)
              "mcp"
            ];
            Restart = "on-failure";
            RestartSec = "5s";
            User = "donsetch";
            DynamicUser = true;
            PrivateDevices = false;
            WorkingDirectory = "/var/lib/donsetch";
            StateDirectory = "donsetch";
          };
          path = with pkgs; [xvfb];
          environment = {
            HOME = "/var/lib/donsetch";
            DONSETCH_SEARCH__SEARXNG_URL = "https://search.seigra.net";
          };
        };
      };

      networking = {
        firewall.allowedTCPPorts = [80 443];
        hosts = let
          hosts = builtins.attrNames config.services.caddy.virtualHosts;
        in {
          "127.0.0.1" = hosts;
          "::1" = hosts;
        };
      };
    };
  };
}
