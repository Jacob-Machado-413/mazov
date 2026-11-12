# compress/decompress helpers from omarchy's default/bash/fns/compression
_: {
  flake.nixosModules.compression = { pkgs, ... }: {
    programs.bash = {
      shellAliases.decompress = "tar -xzf";
      interactiveShellInit = ''
        compress() { tar -czf "''${1%/}.tar.gz" "''${1%/}"; }
      '';
    };

    programs.nushell.autoloads = [
      (pkgs.writeTextDir "share/nushell/vendor/autoload/compression.nu" ''
        # string, not path: a path arg expands to absolute and tar would archive the full tree
        def compress [target: string] {
          let target = ($target | str trim --right --char '/')
          ^tar -czf $"($target).tar.gz" $target
        }
        alias decompress = ^tar -xzf
      '')
    ];
  };
}
