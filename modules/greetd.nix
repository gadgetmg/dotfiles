{
  flake.modules.nixos.greetd = {
    config,
    pkgs,
    lib,
    ...
  }: {
    services.displayManager.regreet = {
      enable = true;
      settings = {
        GTK.application_prefer_dark_theme = true;
        widget.clock.format = "%I:%M%p";
      };
      theme = {
        name = "catppuccin-mocha-lavender-standard";
        package = with pkgs; catppuccin-gtk;
      };
      font = {
        name = "Noto Sans";
        package = with pkgs; noto-fonts;
      };
      iconTheme = {
        name = "Papirus-Dark";
        package = with pkgs; papirus-icon-theme;
      };
    };

    services.greetd = {
      enable = true;
      settings = {
        default_session = let
          greetd-sway-config = pkgs.writeText "greetd-sway-config" ''
            output 'HP Inc. HP E243d CNC103241L' disable
            input type:pointer {
                accel_profile flat
                pointer_accel 0
            }
            seat * hide_cursor when-typing enable
            exec ${lib.getExe (with pkgs; swayidle)} -w \
              timeout 30 'swaymsg "output * power off"' resume 'swaymsg "output * power on"' \
              idlehint 30
            exec ${lib.getExe config.services.displayManager.regreet.package}; swaymsg exit
          '';
        in {
          command = "${(with pkgs; dbus)}/bin/dbus-run-session ${lib.getExe (with pkgs; sway)} -c ${greetd-sway-config}";
        };
      };
    };
    systemd.services.greetd.environment = {
      WLR_RENDERER = "pixman";
    };

    programs.gnupg.agent = {
      enable = true;
      settings = {
        allow-preset-passphrase = "";
        no-allow-external-cache = "";
        default-cache-ttl = 31536000;
        max-cache-ttl = 31536000;
      };
    };
    security.pam.services = let
      gnupg_config = {
        enable = true;
        noAutostart = true;
        storeOnly = true;
      };
    in {
      greetd.gnupg = gnupg_config;
      login.gnupg = gnupg_config;
    };
  };
}
