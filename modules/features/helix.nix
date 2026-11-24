{ self, inputs, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      packages.myHelix = inputs.wrapper-modules.wrappers.helix.wrap {
        inherit pkgs;

        # Same servers as nixvim. Rust toolchain still comes from devShells.
        runtimePkgs = with pkgs; [
          nixd
          rust-analyzer
          csharp-ls
          sqls
          ols
          basedpyright
        ];

        settings = {
          theme = "default";
          editor = {
            line-number = "relative";
            cursorline = true;
            lsp.display-inlay-hints = true;
            cursor-shape.insert = "bar";
          };
        };

        # Only where Helix's defaults differ from the nixvim choices.
        languages = {
          language-server = {
            csharp-ls.command = "csharp-ls";
            sqls.command = "sqls";
          };
          language = [
            {
              name = "nix";
              language-servers = [ "nixd" ];
            }
            {
              name = "c-sharp";
              language-servers = [ "csharp-ls" ];
            }
            {
              name = "sql";
              language-servers = [ "sqls" ];
            }
            {
              name = "python";
              language-servers = [ "basedpyright" ];
            }
          ];
        };
      };
    };

  flake.nixosModules.helix =
    { pkgs, ... }:
    {
      environment.systemPackages = [ self.packages.${pkgs.stdenv.hostPlatform.system}.myHelix ];
    };
}
