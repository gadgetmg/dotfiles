{
  inputs,
  withSystem,
  ...
}: {
  flake.overlays.upstream = final: prev:
    withSystem prev.stdenv.hostPlatform.system ({
      inputs',
      system,
      ...
    }: let
      config = {
        inherit system;
        config = {
          allowUnfree = true;
          rocmSupport = true;
        };
      };
      trunk = import inputs.trunk config;
      unstable = import inputs.unstable config;
      inherit (final) fetchFromGitHub;
    in {
      inherit (unstable) opencode onedrive caido llama-cpp;
      inherit (trunk) llama-swap;
      zen = inputs'.zen-browser.packages.default;
      radiance = inputs'.radiance-nix.packages.default;
      foxbridge = prev.foxbridge.overrideAttrs (previousAttrs: rec {
        version = "7dee166";

        src = fetchFromGitHub {
          owner = "VulpineOS";
          repo = "foxbridge";
          rev = "${version}";
          hash = "sha256-DqG+3vGFSjErlx/RDRqOustr6f+M/Vx/0nHRc1soEcI=";
        };

        patches = [
          # void0x14 - fix: use WebSocket text frames for uncompressed CDP messages
          ./patches/foxbridge/0001-fix-use-TextMessage-for-uncompressed-CDP-frames.patch
          # void0x14 - fix: stop routing Runtime.evaluate to destroyed/stale execution contexts
          ./patches/foxbridge/0002-fix-clear-latestCtx-on-executionContextDestroyed-to-.patch
          ./patches/foxbridge/0003-fix-mainCtx-fallback-when-latestCtx-cleared-after-su.patch
          ./patches/foxbridge/0004-fix-normalizeRuntimeResult-infers-type-from-JSON-val.patch
          # void0x14 - fix: parse Juggler [{name,value}] headers in Network.requestWillBeSent
          ./patches/foxbridge/0005-fix-parse-Juggler-headers-as-name-value-array.patch
          # lgwacker - fix: request interception - honor Fetch.enable urlPatterns, no-op on Juggler
          ./patches/foxbridge/0006-fix-honor-Fetch.enable-urlPattern-patterns-auto-cont.patch
          ./patches/foxbridge/0007-fix-use-Network.-Juggler-domain-isIntercepted-real-p.patch
          ./patches/foxbridge/0008-fix-Fetch.enable-no-op-Juggler-never-delivers-interc.patch
          ./patches/foxbridge/0009-test-align-interception-tests-with-Juggler-Network.-.patch
          ./patches/foxbridge/0010-docs-update-event-translation-table-for-Juggler-inte.patch
          # lgwacker - fix: evaluate context-less Runtime.evaluate in the main frame
          ./patches/foxbridge/0011-fix-evaluate-context-less-Runtime.evaluate-in-the-ma.patch
          # lgwacker - feat: add --host flag to bind the CDP server off loopback
          ./patches/foxbridge/0012-feat-add-host-flag-to-bind-the-CDP-server-off-loopba.patch
          # shantanugoel - fix: expose flat page targets
          ./patches/foxbridge/0013-fix-expose-flat-page-targets.patch
          # shantanugoel - fix: bound browser shutdown
          ./patches/foxbridge/0014-fix-bound-browser-shutdown.patch
          # shantanugoel - fix: navigation lifecycle - resolve frame+context, keep main-frame cache fresh
          ./patches/foxbridge/0015-feat-add-SessionManager.SetFrameID-accessor.patch
          ./patches/foxbridge/0016-fix-resolve-frame-and-context-before-using-them.patch
          ./patches/foxbridge/0017-fix-keep-the-cached-main-frame-fresh.patch
          # abdoosh100 - feat: agent-browser 0.45 parity over Firefox BiDi
          ./patches/foxbridge/0018-feat-agent-browser-0.45-parity-over-Firefox-BiDi.patch
          ./patches/foxbridge/0019-fix-support-touch-input-and-getAllCookies-for-agent-.patch
          # fix: skip child browsing contexts in CDP target enumeration
          ./patches/foxbridge/0020-fix-skip-child-browsing-contexts-in-CDP-target-enume.patch
        ];
      });
    });
}
