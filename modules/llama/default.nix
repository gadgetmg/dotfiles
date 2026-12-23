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
        "d /var/cache/llama-swap/strata/qwen_qwen3.8-flash 0750 llama-swap llama-swap -"
        "d /var/cache/llama-swap/strata/mistralai_mistral-5-nano 0750 llama-swap llama-swap -"
      ];

      virtualisation.oci-containers.containers = {
        hermes-agent = {
          image = "docker.io/nousresearch/hermes-agent:v1.0.8";
          autoStart = true;
          extraOptions = ["--network=host"];
          volumes = [
            "/var/lib/hermes/.hermes:/var/lib/hermes/.hermes"
            "/var/run/docker.sock:/var/run/docker.sock"
            "/var/lib/hermes/actual-data:/opt/data/actual-data"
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
          backend = "bidi";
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
                  "127.0.0.1:\${PORT}:9931"
                  "ghcr.io/stew675/llama-cpp-rdna-boosts:rocm-10.2-v20-6a72ead81-r587"
                  (lib.cli.toCommandLine (optionName: {
                      option = "--${optionName}";
                      sep = " ";
                      explicitBool = false;
                    }) ({
                        port = 9931;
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
                capabilities = {context = settings.ctx-size;} // capabilities;
              };
            };
            # Helper to launch Strata
            mkStrata = name: settings: capabilities: let
              safeName = lib.strings.replaceStrings ["/" ":"] ["_" "_"] name;
              envArgs = set:
                builtins.concatLists (
                  lib.mapAttrsToList (
                    name: value: let
                      key = lib.replaceStrings ["-" "."] ["_" "_"] (lib.toUpper name);
                    in ["-e" "${key}=${toString value}"]
                  )
                  set
                );
            in {
              ${name} = {
                cmd = toString [
                  (lib.getExe pkgs.podman)
                  "run"
                  "--name"
                  "strata-${safeName}"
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
                  "--ulimit"
                  "memlock=-1"
                  "--shm-size"
                  "2g"
                  "--stop-timeout"
                  "120"
                  "-v"
                  "/opt/models:/opt/models:ro"
                  "-v"
                  "/var/cache/llama-swap/strata/${safeName}:/data"
                  (envArgs (
                    {
                      model-path = "/opt/models";
                      api-key = "insecure";
                      vision = "cpu";
                    }
                    // settings
                  ))
                  "-p"
                  "127.0.0.1:\${PORT}:8080"
                  "ghcr.io/niko1221/strata:0.2.37-rocm-gfx120x"
                ];
                cmdStop = toString [
                  (lib.getExe pkgs.podman)
                  "stop"
                  "strata-${safeName}"
                ];
                disablePassthroughAuth = true;
                capabilities = {inherit (settings) context;} // capabilities;
              };
            };
            # Helper to launch radiance
            mkRadiance = name: settings: capabilities: let
              radianceName = lib.strings.replaceString ":" "_" name;
              safeName = lib.strings.replaceString "/" "_" radianceName;
              version = "2.12.1";
              ktqVersion = "0.7.4";
              ktqPlugin = pkgs.fetchzip {
                url = "https://codeberg.org/keptn42/radiance-ktq/releases/download/ktq-${version}-r${ktqVersion}/radiance-ktq-ktq-${version}-r${ktqVersion}-linux-x86_64-gfx1201.tar.gz";
                hash = "sha256-NFWtaMyNpD1lenEL4dmN4snRyNutaN75yrB+rKFNFrY=";
              };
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
                  "-e"
                  "RADIANCE_HOME=/plugins/ktq:/opt/radiance/share/radiance"
                  "-v"
                  "${ktqPlugin}:/plugins/ktq:ro"
                  "-v"
                  "/opt/models:/opt/models:ro"
                  "-v"
                  "/var/cache/llama-swap/radiance:/cache"
                  "-v"
                  "${radianceConfig}:/etc/radiance/radiance.yaml:ro"
                  "-p"
                  "127.0.0.1:\${PORT}:8000"
                  "docker.io/stilldeadcode/radiance:${version}"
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
            apiKeys = ["insecure"];
            models =
              mkRadiance "qwen/qwen4-35b-a3b" {
                model = "/opt/models/qwen4-35b-a3b-iq4r-v4-df2-1215.rad";
                placement = "expert_tiered";
                max-model-len = 1048576; # 1M
                host-pool-mib = 8448;
                max-num-seqs = 1;
                kv-resident = 1;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "high" "xhigh"];
              }
              // mkStrata "qwen/qwen3.8-flash" {
                family = "unsloth";
                model = "UD-Q2_K_XL";
                context = 1048576; # 1M
                drafting = "dflash2";
                parallel = 1;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["medium" "xhigh"];
              }
              // mkRadiance "thinkingmachines/inkling-2-mini" {
                model = "/opt/models/inkling-2-mini-iq4r-v4.rad";
                placement = "expert_tiered";
                max-model-len = 327680; # 320k
                host-pool-mib = 16384;
                max-num-seqs = 1;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["minimal" "low" "medium" "high" "xhigh"];
              }
              // mkRadiance "qwen/qwen3.8-27b" {
                model = "/opt/models/qwen3.8-27b-exl3-v3.1-2.50bpw.rad";
                max-model-len = 262144; # 256k
                max-num-seqs = 2;
                kv-cache-dtype = "i4r";
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["medium" "xhigh"];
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
                model = "/opt/models/Muse-Glimmer-1.5-30B-UD-Q2_K_XL.gguf";
                model-draft = "/opt/models/dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf";
                mmproj = "/opt/models/mmproj-Muse-Glimmer-1.5-30B-Q4_K_M.gguf";
                spec-type = "draft-dflash2,ngram-mod";
                ctx-size = 327680; # 320k
                cache-type-k = "q5_1";
                cache-type-v = "q5_1";
                cache-type-k-draft = "q5_1";
                cache-type-v-draft = "q5_1";
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "medium" "high" "xhigh"];
              }
              // mkStrata "mistralai/mistral-5-nano" {
                family = "nemochonk";
                model = "Ultra";
                context = 1048576; # 1M
                drafting = "dflash2";
                parallel = 1;
                kv = "q4_0";
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "high" "max"];
              };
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
              request_header X-Api-Key insecure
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
