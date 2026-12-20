{withSystem, ...}: {
  flake.overlays.overrides = final: prev:
    withSystem prev.stdenv.hostPlatform.system (_: let
      mkWrappedAppWithFlags = name: pkg: flags: (
        final.symlinkJoin {
          inherit name;
          paths = [pkg];
          buildInputs = [final.makeWrapper];
          postBuild = ''
            wrapProgram $out/bin/${name} --add-flags "${flags}"
          '';
        }
      );
    in {
      catppuccin-gtk = prev.catppuccin-gtk.override {
        variant = "mocha";
        accents = ["lavender"];
      };
      discord = prev.discord.override {
        withOpenASAR = true;
        withVencord = true;
      };
      heroic = mkWrappedAppWithFlags "heroic" prev.heroic "--disable-gpu";
      signal-desktop = mkWrappedAppWithFlags "signal-desktop" prev.signal-desktop "--disable-gpu";
    });
}
