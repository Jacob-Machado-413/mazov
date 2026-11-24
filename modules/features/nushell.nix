_: {
  flake.nixosModules.nushell = { pkgs, lib, ... }: {
    programs.nushell = {
      enable = true;

      #special starship nushell hack
      autoloads = [
        (pkgs.runCommand "starship-init.nu" { } ''
          mkdir -p $out/share/nushell/vendor/autoload
          ${lib.getExe pkgs.starship} init nu > $out/share/nushell/vendor/autoload/starship-init.nu
        '')

        (pkgs.writeTextDir "share/nushell/vendor/autoload/settings.nu" ''
          $env.config.show_banner = false
          $env.config.buffer_editor = "nvim"
          $env.config.history.file_format = "sqlite"
          $env.config.history.sync_on_enter = true
          $env.config.edit_mode = "helix"
          $env.config.cursor_shape.helix_insert = "line"
          $env.config.cursor_shape.helix_normal = "block"
          $env.config.cursor_shape.helix_select = "underscore"
          $env.PROMPT_INDICATOR_VI_INSERT = "> "
          $env.PROMPT_INDICATOR_VI_NORMAL = "$ "
        '')

        (pkgs.writeTextDir "share/nushell/vendor/autoload/aliases.nu" ''
          alias la = ls -a
          alias cmatrix = unimatrix --speed 96
        '')
      ];
    };

    # nushell is the default login shell;
    # bash stays available as fallback.
    environment.shells = [
      pkgs.nushell
      pkgs.bash
    ];
  };
}
