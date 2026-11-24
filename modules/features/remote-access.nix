{ config, ... }:
let
  # The NixOS module below has its own `config`, which shadows this one.
  inherit (config.mark1) user;
in
{
  # SSH in from anywhere over Tailscale; nothing is port-forwarded on the router.
  flake.nixosModules.remoteAccess =
    { config, ... }:
    {
      services.tailscale.enable = true;

      services.openssh = {
        enable = true;
        # Port 22 stays closed on the LAN/WAN firewall; tailscale0 is trusted below.
        openFirewall = false;
        settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
        };
      };

      networking.firewall = {
        trustedInterfaces = [ "tailscale0" ];
        # Lets Tailscale make direct peer connections instead of relaying.
        allowedUDPPorts = [ config.services.tailscale.port ];
      };

      # Contents of each client's ~/.ssh/id_ed25519.pub. Remove borrowed machines' keys after use.
      users.users.${user}.openssh.authorizedKeys.keys = [ ];

      # Never sleep, so the machine stays reachable while away.
      systemd.targets = {
        sleep.enable = false;
        suspend.enable = false;
        hibernate.enable = false;
        hybrid-sleep.enable = false;
      };
    };
}
