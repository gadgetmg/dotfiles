{inputs, ...}: {
  flake = {
    modules.nixos.llama = {
      pkgs,
      lib,
      config,
      ...
    }: let
      # Helpers to run container-based engines
      containerName = name: lib.strings.replaceStrings ["/" ":"] ["_" "_"] name;
      containerRun = name: runtimeArgs: image: engineArgs:
        toString [
          (lib.getExe pkgs.podman)
          "run"
          (lib.cli.toCommandLine (optionName: {
              option = "--${optionName}";
              sep = " ";
              explicitBool = false;
            }) ({
                name = containerName name;
                rm = true;
                device = ["/dev/kfd" "/dev/dri"];
                group-add = with config.users.groups; [render.gid video.gid];
                security-opt = "seccomp=unconfined";
                ulimit = "memlock=-1";
              }
              // runtimeArgs))
          image
          engineArgs
        ];
      containerStop = name: toString [(lib.getExe pkgs.podman) "stop" (containerName name)];

      # Helper to launch llama-server in llama-swap with specified settings + opinionated defaults
      mkLlama = name: settings: capabilities: let
        version = "rocm-10.2-v20-9c6a37dab-r639";
      in {
        ${name} = {
          cmd =
            containerRun name {
              publish = "127.0.0.1:\${PORT}:9931";
              volume = "/opt/models:/opt/models:ro";
              env = ["GGML_CUDA_OPTIONAL_ALLOC_MIN_FREE_MIB=256" "GGML_CUDA_DISABLE_GRAPHS=1"];
            }
            "ghcr.io/stew675/llama-cpp-rdna-boosts:${version}"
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
                  fit-target = 256;
                  cache-type-k = "q8_0";
                  cache-type-v = "q8_0";
                  cache-type-k-draft = "q8_0";
                  cache-type-v-draft = "q8_0";
                  spec-type = "ngram-mod";
                  load-mode = "none";
                  ubatch-size = 2048;
                }
                // settings));
          cmdStop = containerStop name;
          capabilities = {context = settings.ctx-size or 0;} // capabilities;
        };
      };

      # Helper to launch Strata
      mkStrata = name: settings: capabilities: let
        version = "0.2.44";
      in {
        ${name} = {
          cmd =
            containerRun name {
              publish = "127.0.0.1:\${PORT}:8080";
              shm-size = "2g";
              stop-timeout = 120;
              volume = [
                "/opt/models:/opt/models:ro"
                "/var/cache/llama-swap/strata/${containerName name}:/data"
              ];
              env = lib.mapAttrsToList (name: value: "${lib.strings.toUpper (builtins.replaceStrings ["-"] ["_"] name)}=${toString value}") (
                {
                  model-path = "/opt/models";
                  api-key = "insecure";
                  vision = "cpu";
                  STRATA_ROUTE_TAIL_SKIP = 0;
                  STRATA_ROUTE_PRIOR = 0;
                  STRATA_ROUTE_RESIDENT = 0;
                  STRATA_SELECT_WMMA = 0;
                  STRATA_MMQ_KQ = 0;
                  STRATA_HC_Q8 = 0;
                }
                // settings
              );
            }
            "ghcr.io/niko1221/strata:${version}-rocm-gfx120x"
            "";
          cmdStop = containerStop name;
          disablePassthroughAuth = true;
          capabilities = {inherit (settings) context;} // capabilities;
        };
      };

      # Helper to launch radiance
      mkRadiance = name: settings: capabilities: let
        version = "2.13.0";
        ktqVersion = "0.7.8";
        ktqPlugin = pkgs.fetchzip {
          url = "https://git.radiance.stilldeadco.de/ktquant/radiance-ktq//releases/download/ktq-${version}-r${ktqVersion}/radiance-ktq-ktq-${version}-r${ktqVersion}-linux-x86_64-gfx1201.tar.gz";
          hash = "sha256-3GnKp7d+6XjOHD/lksoZ4aX04ACWWnlQLyj6VyKLiPA=";
        };
        radianceConfig = pkgs.writeText "radiance.json" (builtins.toJSON {
          memory = {
            gpu-headroom-mib = 0;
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
            "${name}" =
              {
                kv-cache-dtype = "i8";
                ngram-placement = "disk";
                max-num-batched-tokens = 2048;
                prefix-cache-mib = 8192;
                prefix-cache-ttl = 0;
                prefix-cache-save = "/cache/${containerName name}_prefix.cache";
                expert-stats = "/cache/${containerName name}_expert.stats";
              }
              // settings;
          };
        });
      in {
        ${name} = {
          cmd =
            containerRun name {
              publish = "127.0.0.1:\${PORT}:8000";
              volume = [
                "${ktqPlugin}:/plugins/ktq:ro"
                "/opt/models:/opt/models:ro"
                "/var/cache/llama-swap/radiance:/cache"
                "${radianceConfig}:/etc/radiance/radiance.yaml:ro"
              ];
              env = ["RADIANCE_HOME=/plugins/ktq:/opt/radiance/share/radiance" "RADIANCE_CPU_TAIL=1"];
            }
            "docker.io/stilldeadcode/radiance:${version}"
            "--config /etc/radiance/radiance.yaml";
          cmdStop = containerStop name;
          capabilities = {context = settings.max-model-len;} // capabilities;
        };
      };
    in {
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
        "d /var/cache/llama-swap/radiance 0750 65532 65532 -"
        "d /var/cache/llama-swap/strata/qwen_qwen3.8-flash 0750 llama-swap llama-swap -"
        "d /var/cache/llama-swap/strata/mistralai_mistral-5-nano 0750 llama-swap llama-swap -"
        "d /var/cache/llama-swap/strata/meta_muse-glimmer-1.5 0750 llama-swap llama-swap -"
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
          settings = {
            store.path = "/var/cache/llama-swap/metrics.db";
            healthCheckTimeout = 900;
            captureBuffer = 0;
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
                vision-tower-placement = "ram";
                max-model-len = 1048576; # 1M
                host-pool-mib = 8448;
                max-num-seqs = 1;
                kv-resident = 1;
                num-speculative-tokens = 3;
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
                vision-tower-placement = "ram";
                max-model-len = 327680; # 320k
                host-pool-mib = 16384;
                max-num-seqs = 1;
                num-speculative-tokens = 3;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["minimal" "low" "medium" "high" "xhigh"];
              }
              // mkRadiance "qwen/qwen3.8-27b" {
                model = "/opt/models/qwen3.8-27b-exl3-v3.1-2.50bpw.rad";
                vision-tower-placement = "ram";
                max-model-len = 262144; # 256k
                max-num-seqs = 3;
                kv-cache-dtype = "i4r";
                max-num-batched-tokens = 512;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["medium" "xhigh"];
              }
              // mkRadiance "liquid/lfm-3-1.7b" {
                model = "/opt/models/lfm3-1.7b-iq8r.rad";
                max-model-len = 262144; # 256k
                max-num-seqs = 16;
              } {
                "in" = ["text"];
                out = ["text"];
                tools = true;
                reasoning = true;
                context = 262144;
              }
              // mkLlama "meta/muse-glimmer-1.5" {
                model = "/opt/models/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf";
                model-draft = "/opt/models/dflash-Muse-Glimmer-1.5-30B-Q4_K.gguf";
                mmproj = "/opt/models/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf";
                kv-window = "auto";
                spec-type = "draft-dflash2,ngram-mod";
                spec-draft-n-max = 15;
                ctx-size = 1048576;
                fit-target = 3072;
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
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
                reasoning_efforts = ["low" "high" "max"];
              }
              // mkRadiance "nvidia/nemotron-3.5-bolt" {
                model = "/opt/models/nemotron-3.5-bolt-e4b-exl3-4.07bpw.rad";
                max-model-len = 262144; # 256k
                max-num-seqs = 8;
              } {
                "in" = ["text" "image"];
                out = ["text"];
                tools = true;
                reasoning = true;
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
        firecrawl-playwright.serviceConfig.KillSignal = "SIGINT";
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
