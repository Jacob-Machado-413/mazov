_: {
  flake.nixosModules.gnome = { pkgs, ... }: {
    services = {
      gnome.core-os-services.enable = true;
      gnome.core-apps.enable = true;
      # core-shell (gnome-shell/mutter/gnome-session) stays off - niri is primary
      gvfs.enable = true;
    };
    systemd.packages = [
      pkgs.xdg-user-dirs
      pkgs.xdg-user-dirs-gtk
    ];

    environment.gnome.excludePackages = with pkgs; [
      epiphany # gnome web
      gnome-music
      gnome-maps
      gnome-text-editor
      gnome-calendar
      gnome-contacts
      gnome-weather
      gnome-connections
      gnome-clocks
      simple-scan # gnome document scanner
      baobab # gnome disk usage analyzer
    ];

    environment.systemPackages = [ pkgs.disktree ];
  };
}
