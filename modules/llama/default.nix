{inputs, ...}: {
  flake = {
    modules.nixos.llama = {
      pkgs,
      lib,
      config,
      ...
    }: {
      imports = [
        inputs.sops-nix.nixosModules.sops
        inputs.firecrawl-nix.nixosModules.default
        inputs.self.nixosModules.foxbridge
      ];

      sops.secrets = {
        "caddy.env" = {
          sopsFile = ./secrets.yaml;
          group = "caddy";
          mode = "440";
        };
        "hermes-agent.env".sopsFile = ./secrets.yaml;
      };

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
        "d /var/cache/llama-swap/radiance 0750 llama-swap llama-swap -"
      ];

      virtualisation.oci-containers.containers = {
        hermes-agent = {
          image = "docker.io/nousresearch/hermes-agent:v1.0.6";
          autoStart = true;
          extraOptions = ["--network=host"];
          volumes = [
            "/var/lib/hermes/.hermes:/var/lib/hermes/.hermes"
            "/var/run/docker.sock:/var/run/docker.sock"
          ];
          environment = {
            HERMES_HOME = "/var/lib/hermes/.hermes";
            HERMES_WRITE_SAFE_ROOT = "/var/lib/hermes/.hermes";
            HERMES_DASHBOARD = "1";
            HERMES_DASHBOARD_PUBLIC_URL = "https://hermes.seigra.net";
            HERMES_DASHBOARD_SESSION_TOKEN = "insecure";
            BROWSER_CDP_URL = "http://localhost:9222";
            FIRECRAWL_API_URL = "http://localhost:3002";
          };
          environmentFiles = [config.sops.secrets."hermes-agent.env".path];
          cmd = ["gateway" "run"];
        };
      };

      services = {
        foxbridge = {
          enable = true;
          camoufox.package = pkgs.camoufox-bin;
        };

        llama-swap = {
          port = 8080;
          enable = true;
          validateConfigFile = false;
          settings = let
            # Helper to launch llama-server in llama-swap with specified settings + opinionated defaults
            mkLlama = name: settings: capabilities: let
              safeName = lib.strings.replaceStrings ["/" ":"] ["_" "_"] name;
            in {
              ${name} = {
                cmd = toString [
                  (lib.getExe pkgs.podman)
                  "run"
                  "--name"
                  "llama-${safeName}"
                  "--rm"
                  "--device"
                  "/dev/kfd"
                  "--device"
                  "/dev/dri"
                  "--group-add"
                  config.users.groups.render.gid
                  "--group-add"
                  config.users.groups.video.gid
                  "--security-opt"
                  "seccomp=unconfined"
                  "--init"
                  "--ulimit"
                  "memlock=-1"
                  "-v"
                  "/opt/models:/opt/models:ro"
                  "-p"
                  "127.0.0.1:\${PORT}:8080"
                  "ghcr.io/ggml-org/llama.cpp:server-rocm-b13499"
                  (lib.cli.toCommandLine (optionName: {
                      option = "--${optionName}";
                      sep = " ";
                      explicitBool = false;
                    }) ({
                        no-ui = true;
                        n-gpu-layers = "all";
                        no-mmproj-offload = true;
                        override-tensor = "per_layer_token_embd=CPU,token_embd.weight=CPU";
                        fit-target = "512";
                        cache-type-k = "q8_0";
                        cache-type-v = "q8_0";
                        spec-type = "ngram-mod";
                        load-mode = "none";
                      }
                      // settings))
                ];
                cmdStop = toString [
                  (lib.getExe pkgs.podman)
                  "stop"
                  "llama-${safeName}"
                ];
                inherit capabilities;
              };
            };
            # Helper to launch radiance
            mkRadiance = name: settings: capabilities: let
              radianceName = lib.strings.replaceString ":" "_" name;
              safeName = lib.strings.replaceString "/" "_" radianceName;
              radianceConfig = pkgs.writeText "radiance.json" (builtins.toJSON {
                memory = {
                  host-headroom-mib = 0;
                  queue-reserve = 1;
                };
                server = {
                  allow-host = "llama.seigra.net";
                  host = "0.0.0.0";
                  port = "8000";
                  capabilities-cache = "/cache/capabilities.cache";
                };
                models = {
                  "${radianceName}" =
                    {
                      max-num-seqs = 1;
                      kv-cache-dtype = "i8";
                      ngram-placement = "disk";
                      vision-tower-placement = "ram";
                      prefix-cache-mib = "16384";
                      prefix-cache-ttl = "0";
                      prefix-cache-save = "/cache/${safeName}_prefix.cache";
                      expert-stats = "/cache/${safeName}_expert.stats";
                    }
                    // settings;
                };
              });
            in {
              ${name} = {
                cmd = toString [
                  (lib.getExe pkgs.podman)
                  "run"
                  "--name"
                  "radiance-${safeName}"
                  "--rm"
                  "--device"
                  "/dev/kfd"
                  "--device"
                  "/dev/dri"
                  "--group-add"
                  config.users.groups.render.gid
                  "--group-add"
                  config.users.groups.video.gid
                  "--security-opt"
                  "seccomp=unconfined"
                  "--init"
                  "--ulimit"
                  "memlock=-1"
                  "-v"
                  "/opt/models:/opt/models:ro"
                  "-v"
                  "/var/cache/llama-swap/radiance:/cache"
                  "-v"
                  "${radianceConfig}:/etc/radiance/radiance.yaml:ro"
                  "-p"
                  "127.0.0.1:\${PORT}:8000"
                  "docker.io/stilldeadcode/radiance:2.11.0"
                  "--config"
                  "/etc/radiance/radiance.yaml"
                ];
                cmdStop = toString [
                  (lib.getExe pkgs.podman)
                  "stop"
                  "radiance-${safeName}"
                ];
                useModelName = radianceName;
                capabilities = {context = settings.max-model-len;} // capabilities;
              };
            };
          in {
            store.path = "/var/cache/llama-swap/metrics.db";
            healthCheckTimeout = 900;
            upstream = {
              ignorePaths = [
                "^\\/history"
              ];
            };
            models =
              mkRadiance "qwen/qwen4-35b-a3b" {
                model = "/opt/models/qwen4-35b-a3b-iq4r-v4-df2.rad";
                placement = "expert_tiered";
                max-model-len = 1048576; # 1M
                host-pool-mib = 16384;
                max-num-seqs = 8;
                kv-cache-dtype = "i6r";
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "high" "xhigh"];
              }
              // mkRadiance "qwen/qwen4-35b-a3b:uncensored" {
                model = "/opt/models/qwen4-35b-a3b-uncensored-iq4r-v4-df2.rad";
                placement = "expert_tiered";
                max-model-len = 1048576; # 1M
                host-pool-mib = 16384;
                max-num-seqs = 8;
                kv-cache-dtype = "i6r";
                prefix-cache-save = "/cache/qwen_qwen4-35b-a3b_prefix.cache";
                expert-stats = "/cache/qwen_qwen4-35b-a3b_expert.stats";
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "high" "xhigh"];
              }
              // mkRadiance "thinkingmachines/inkling-2-mini" {
                model = "/opt/models/inkling-2-mini-iq4r-v4.rad";
                placement = "expert_tiered";
                max-model-len = 1048576; # 1M
                host-pool-mib = 16384;
                max-num-seqs = 8;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["minimal" "low" "medium" "high" "xhigh"];
              }
              // mkRadiance "qwen/qwen3.8-27b" {
                model = "/opt/models/qwen3.8-27b-iq3r-s-v4.rad";
                max-model-len = 131072; # 128k
                max-num-seqs = 2;
                kv-cache-dtype = "i4r";
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "medium" "xhigh"];
              }
              // mkRadiance "liquid/lfm-3-1.7b" {
                model = "/opt/models/lfm3-1.7b-iq8r.rad";
                vision-tower-placement = "vram";
                max-model-len = 262144; # 256k
                default-max-tokens = 2097152;
                max-num-seqs = 16;
              } {
                "in" = ["text"];
                out = ["text"];
                tools = true;
                reasoning = true;
              }
              // mkLlama "meta/muse-glimmer-1.5" {
                model = "/opt/models/Muse-Glimmer-1.5-30B-UD-IQ2_XS.gguf";
                model-draft = "/opt/models/dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf";
                spec-type = "draft-dflash2,ngram-mod";
                fit-target = 3072;
              } {}
              // mkLlama "mistralai/mistral-5-flash" {
                model = "/opt/models/NemoChonk-Nano-95B-A7B-Preview-UD-Q4_K_XL-00001-of-00002.gguf";
                cpu-moe = true;
              } {};
          };
        };

        open-webui = {
          enable = true;
          port = 8081;
        };

        firecrawl.enable = true;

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

      users = {
        users.llama-swap = {
          group = "llama-swap";
          isSystemUser = true;
        };
        groups = {
          llama-swap = {};
          podman.members = ["llama-swap"];
        };
      };

      systemd.services = {
        llama-swap = {
          path = with pkgs; [rocmPackages.rocm-smi bash coreutils];
          environment = {
            LD_LIBRARY_PATH = lib.makeLibraryPath (with pkgs; [
              rocmPackages.rocm-smi
              libdrm
            ]);
            HOME = "/var/cache/llama-swap";
            CONTAINER_HOST = "unix:///run/podman/podman.sock";
          };
          serviceConfig = {
            User = "llama-swap";
            Group = "llama-swap";
            DynamicUser = lib.mkForce false;
            LimitMEMLOCK = "infinity";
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
