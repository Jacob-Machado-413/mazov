_: {
  flake.nixosModules.bat = { pkgs, ... }: {
    environment.systemPackages = [ pkgs.bat ];

    programs.bash.shellAliases.cat = "bat";
    programs.nushell.autoloads = [
      (pkgs.writeTextDir "share/nushell/vendor/autoload/bat.nu" ''
        alias cat = bat
      '')
    ];
  };
}
