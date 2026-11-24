{
  self,
  inputs,
  config,
  ...
}:
let
  cursor = {
    theme = "Bibata-Modern-Ice";
    size = 20;
  };
in
{
  flake.nixosModules.niri = { pkgs, lib, ... }: {
    programs.niri = {
      enable = true;
      package = self.packages.${pkgs.stdenv.hostPlatform.system}.myNiri;
    };

    # niri only exports the cursor to its own children; XWayland apps (Steam,
    # Proton games) launched from noctalia's systemd service read these.
    environment.sessionVariables = {
      XCURSOR_THEME = cursor.theme;
      XCURSOR_SIZE = toString cursor.size;
    };
    environment.systemPackages = [
      pkgs.bibata-cursors
      pkgs.adwaita-icon-theme
    ];

    # niri has no sticky windows; Zen's PiP is dragged along to whichever
    # workspace becomes active on its own monitor.
    systemd.user.services.niri-pip-follow = {
      description = "Keep Zen's Picture-in-Picture window on the active workspace";
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      wantedBy = [ "graphical-session.target" ];
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = 2;
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "niri-pip-follow";
            runtimeInputs = [
              pkgs.niri
              pkgs.jq
            ];
            text = ''
              niri msg -j event-stream \
                | jq --unbuffered -r 'select(.WorkspaceActivated.focused == true) | .WorkspaceActivated.id' \
                | while read -r ws_id; do
                    pip=$(niri msg -j windows | jq -r \
                      '[.[] | select(.app_id == "zen-beta" and .title == "Picture-in-Picture")][0] // empty | "\(.id) \(.workspace_id)"')
                    [ -n "$pip" ] || continue
                    read -r pip_id pip_ws <<<"$pip"
                    [ "$pip_ws" != "$ws_id" ] || continue

                    # Index references resolve on the focused monitor, so only
                    # follow switches on the monitor the PiP already lives on.
                    target=$(niri msg -j workspaces | jq -r --argjson ws "$ws_id" --argjson pw "$pip_ws" \
                      '(map(select(.id == $pw))[0].output) as $out
                       | map(select(.id == $ws and .output == $out))[0].idx // empty')
                    [ -n "$target" ] || continue

                    niri msg action move-window-to-workspace --window-id "$pip_id" --focus false "$target"
                  done
            '';
          }
        );
      };
    };
  };

  perSystem =
    { pkgs, lib, ... }:
    let
      noctaliaExe = lib.getExe inputs.noctalia.packages.${pkgs.stdenv.hostPlatform.system}.default;
      ghosttyExe = lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.myGhostty;

      noctalia = cmd: "${noctaliaExe} msg ${cmd}";
      inTerminal = cmd: "${ghosttyExe} -e ${cmd}";

      # Ported from omarchy: SUPER+1..9,0 focuses workspace 1..10;
      workspaceBinds = lib.listToAttrs (
        lib.concatMap (
          n:
          let
            key = if n == 10 then "0" else toString n;
          in
          [
            {
              name = "Mod+${key}";
              value.focus-workspace = n;
            }
            {
              name = "Mod+Shift+${key}";
              value.move-window-to-workspace = n;
            }
          ]
        ) (lib.range 1 10)
      );

      #mimicing omarchy/hyprland 'scratchpad' with a named workspace. its 80% as good
      appsWorkspace = "apps";
      mkAppWorkspaceToggle =
        {
          appId,
          spawnCmd,
          extraInputs ? [ ],
        }:
        pkgs.writeShellApplication {
          name = "niri-toggle-${appId}";
          runtimeInputs = [
            pkgs.niri
            pkgs.jq
          ]
          ++ extraInputs;
          text = ''
            app_id="${appId}"
            ws_name="${appsWorkspace}"

            current_app_id=$(niri msg -j windows | jq -r '.[] | select(.is_focused) | .app_id // empty')
            if [ "$current_app_id" = "$app_id" ]; then
              niri msg action focus-workspace-previous
              exit 0
            fi

            target_id=$(niri msg -j windows | jq -r --arg id "$app_id" '[.[] | select(.app_id == $id)] | .[0].id // empty')
            if [ -n "$target_id" ]; then
              niri msg action focus-window --id "$target_id"
            else
              ${spawnCmd} &
              niri msg action focus-workspace "$ws_name"
            fi
          '';
        };

      obsidianToggle = mkAppWorkspaceToggle {
        appId = "md.obsidian.Obsidian";
        spawnCmd = lib.getExe pkgs.obsidian;
        extraInputs = [ pkgs.obsidian ];
      };

      vesktopToggle = mkAppWorkspaceToggle {
        appId = "vesktop";
        spawnCmd = lib.getExe pkgs.vesktop;
        extraInputs = [ pkgs.vesktop ];
      };

      # Own app-id so the toggle can tell it apart from other ghostty windows
      claudeAppId = "ghostty.claude";
      claudeToggle = mkAppWorkspaceToggle {
        appId = claudeAppId;
        spawnCmd = "${ghosttyExe} --class=${claudeAppId} -e ${lib.getExe pkgs.claude-code}";
      };

      # New windows open full-width; halve the focused column, then halve the
      # new terminal once niri focuses it.
      splitTerminal = pkgs.writeShellApplication {
        name = "niri-split-terminal";
        runtimeInputs = [
          pkgs.niri
          pkgs.jq
        ];
        text = ''
          before=$(niri msg -j focused-window | jq -r '.id // empty')
          niri msg action set-column-width 50%
          ${ghosttyExe} &

          for _ in $(seq 50); do
            now=$(niri msg -j focused-window | jq -r '.id // empty')
            if [ -n "$now" ] && [ "$now" != "$before" ]; then
              niri msg action set-column-width 50%
              exit 0
            fi
            sleep 0.1
          done
        '';
      };

      # niri only resizes by fixed steps; this snaps the focused window to the
      # nearest power-of-two fraction of the output and moves one step from there.
      scaleWindow = pkgs.writeShellApplication {
        name = "niri-scale-window";
        runtimeInputs = [
          pkgs.niri
          pkgs.jq
        ];
        text = ''
          axis=$1 # width or height
          step=$2 # -1 halves, 1 doubles
          case $axis in
            width) idx=0 action=set-column-width ;;
            height) idx=1 action=set-window-height ;;
            *) exit 1 ;;
          esac

          tile=$(niri msg -j focused-window | jq -r --argjson i "$idx" '.layout.tile_size[$i] // empty')
          [ -n "$tile" ] || exit 0
          out=$(niri msg -j focused-output | jq -r --arg a "$axis" '.logical[$a]')

          pct=$(jq -nr --argjson t "$tile" --argjson o "$out" --argjson s "$step" \
            '(($t / $o) | log2 | round) + $s | [., -3] | max | [., 0] | min | pow(2; .) * 100')
          niri msg action "$action" "$pct%"
        '';
      };

      coreBinds = {
        "Mod+Return".spawn-sh = ghosttyExe;
        "Mod+Shift+Return".spawn-sh = lib.getExe splitTerminal;
        "Mod+Q".close-window = [ ];

        "Print".spawn-sh = noctalia "screenshot-region";
        "Mod+O".spawn-sh = lib.getExe obsidianToggle;
        "Mod+Shift+O".spawn-sh = lib.getExe vesktopToggle;
        "Mod+Grave".spawn-sh = lib.getExe claudeToggle;
        "Mod+Space".spawn-sh = noctalia "panel-toggle launcher";
        "Mod+F".fullscreen-window = [ ];

        # Focus window/column (omarchy: SUPER + arrows)
        "Mod+Left".focus-column-left = [ ];
        "Mod+Right".focus-column-right = [ ];
        "Mod+Up".focus-window-up = [ ];
        "Mod+Down".focus-window-down = [ ];

        # Move/swap window/column (omarchy: SUPER+SHIFT + arrows)
        "Mod+Shift+Left".move-column-left = [ ];
        "Mod+Shift+Right".move-column-right = [ ];
        "Mod+Shift+Up".move-window-up = [ ];
        "Mod+Shift+Down".move-window-down = [ ];

        # Workspace cycling (omarchy: SUPER+TAB / SUPER+SHIFT+TAB / SUPER+CTRL+TAB)
        "Mod+Tab".focus-workspace-down = [ ];
        "Mod+Shift+Tab".focus-workspace-up = [ ];
        "Mod+Ctrl+Tab".focus-workspace-previous = [ ];

        # Halve/double focused column width (omarchy: SUPER+MINUS shrinks, SUPER+EQUAL grows)
        "Mod+Minus".spawn-sh = "${lib.getExe scaleWindow} width -1";
        "Mod+Equal".spawn-sh = "${lib.getExe scaleWindow} width 1";

        # Same pair with SHIFT resizes vertically (omarchy: SUPER+SHIFT+MINUS/EQUAL)
        "Mod+Shift+Minus".spawn-sh = "${lib.getExe scaleWindow} height -1";
        "Mod+Shift+Equal".spawn-sh = "${lib.getExe scaleWindow} height 1";

        # Scroll across the row of columns (omarchy: SUPER + scroll)
        "Mod+WheelScrollDown".focus-column-right = [ ];
        "Mod+WheelScrollUp".focus-column-left = [ ];
      };

      windowBinds = {
        "Mod+T".toggle-window-floating = [ ];
        "Mod+Alt+F".maximize-column = [ ];
        "Mod+Ctrl+F".toggle-windowed-fullscreen = [ ];

        # niri's tabbed columns stand in for omarchy's window groups.
        "Mod+G".toggle-column-tabbed-display = [ ];
        "Mod+Alt+Left".consume-or-expel-window-left = [ ];
        "Mod+Alt+Right".consume-or-expel-window-right = [ ];

        # noctalia's window-switcher stays unbound; it suits umbriel, not niri.
        "Alt+Tab".toggle-overview = [ ];
        "Ctrl+Alt+Tab".focus-monitor-next = [ ];
        "Ctrl+Alt+Shift+Tab".focus-monitor-previous = [ ];
        "Mod+Alt+Shift+Left".move-workspace-to-monitor-left = [ ];
        "Mod+Alt+Shift+Right".move-workspace-to-monitor-right = [ ];

        # niri's own capture, kept for shots without annotation.
        "Ctrl+Print".screenshot-screen = [ ];
        "Alt+Print".screenshot-window = [ ];
      };

      systemBinds = {
        "Mod+Ctrl+V".spawn-sh = noctalia "panel-toggle clipboard";
        "Mod+Ctrl+E".spawn-sh = noctalia "panel-toggle launcher /emo";
        "Mod+Ctrl+L".spawn-sh = noctalia "session lock";
        "Mod+Escape".spawn-sh = noctalia "panel-toggle session";
        "Mod+Shift+Space".spawn-sh = noctalia "bar-toggle";

        "Mod+Ctrl+A".spawn-sh = noctalia "panel-open control-center audio";
        "Mod+Ctrl+B".spawn-sh = noctalia "panel-open control-center bluetooth";
        "Mod+Ctrl+W".spawn-sh = noctalia "panel-open control-center network";
        "Mod+Ctrl+D".spawn-sh = noctalia "panel-open control-center monitor";

        "Mod+Ctrl+N".spawn-sh = noctalia "nightlight-toggle";
        "Mod+Ctrl+I".spawn-sh = noctalia "caffeine-toggle";
        "Mod+Ctrl+Space".spawn-sh = noctalia "wallpaper-next";

        "Mod+Comma".spawn-sh = noctalia "notification-clear-active";
        "Mod+Shift+Comma".spawn-sh = noctalia "notification-clear-history";
        "Mod+Alt+Comma".spawn-sh = noctalia "notification-invoke-latest";
        "Mod+Ctrl+Comma".spawn-sh = noctalia "notification-dnd-toggle";
      };

      appBinds = {
        "Mod+Shift+B".spawn-sh = lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.myZen;
        "Mod+Shift+N".spawn-sh = lib.getExe pkgs.vscode;
        "Mod+Shift+F".spawn-sh = lib.getExe pkgs.nautilus;
        "Mod+Ctrl+T".spawn-sh = inTerminal (lib.getExe pkgs.btop);
        "Mod+Shift+M".spawn-sh = inTerminal (lib.getExe pkgs.spotify-player);
        "Mod+Shift+Ctrl+A".spawn-sh = inTerminal (lib.getExe pkgs.claude-code);
        "XF86Calculator".spawn-sh = lib.getExe pkgs.gnome-calculator;
      };

      mediaActions = {
        "XF86AudioRaiseVolume".spawn-sh = noctalia "volume-up";
        "XF86AudioLowerVolume".spawn-sh = noctalia "volume-down";
        "XF86AudioMute".spawn-sh = noctalia "volume-mute";

        #MY keyboard does not actually have these, but keep.
        "XF86AudioMicMute".spawn-sh = noctalia "mic-mute";
        "XF86AudioPlay".spawn-sh = noctalia "media toggle";
        "XF86AudioNext".spawn-sh = noctalia "media next";
        "XF86AudioPrev".spawn-sh = noctalia "media previous";
        "XF86MonBrightnessUp".spawn-sh = noctalia "brightness-up";
        "XF86MonBrightnessDown".spawn-sh = noctalia "brightness-down";
      };

      lockedBinds = lib.mapAttrs (_: action: _: {
        props.allow-when-locked = true;
        content = action;
      }) mediaActions;

      plainBinds = coreBinds // workspaceBinds // windowBinds // systemBinds // appBinds // mediaActions;

      # shortcut label overrides
      bindLabelOverrides = {
        "Mod+Return" = "open a terminal";
        "Mod+Shift+Return" = "split with a new terminal";
        "Mod+Minus" = "halve column width";
        "Mod+Equal" = "double column width";
        "Mod+Shift+Minus" = "halve window height";
        "Mod+Shift+Equal" = "double window height";
        "Mod+O" = "toggle obsidian";
        "Mod+Shift+O" = "toggle vesktop";
        "Mod+Grave" = "toggle claude";
        "Mod+Space" = "open launcher";
        "Mod+Shift+B" = "browser";
        "Mod+Shift+N" = "editor";
        "Mod+Shift+F" = "file manager";
      };

      # Store paths swamp the cheat sheet; only the program name is useful.
      stripStorePaths =
        cmd:
        lib.concatStringsSep " " (
          map (tok: if lib.hasPrefix builtins.storeDir tok then baseNameOf tok else tok) (
            lib.splitString " " cmd
          )
        );

      formatBindValue =
        v:
        if v == [ ] then
          ""
        else if builtins.isString v then
          " (${v})"
        else if builtins.isInt v then
          " (${toString v})"
        else
          "";

      describeBind =
        key: actionAttrs:
        let
          actionName = builtins.head (builtins.attrNames actionAttrs);
          actionValue = actionAttrs.${actionName};
        in
        bindLabelOverrides.${key} or (
          if actionName == "spawn-sh" then
            stripStorePaths actionValue
          else
            "${lib.replaceStrings [ "-" ] [ " " ] actionName}${formatBindValue actionValue}"
        );

      hotkeyListText = lib.concatLines (
        lib.mapAttrsToList (key: actionAttrs: "${key}: ${describeBind key actionAttrs}") plainBinds
      );

      # Pinned to 0.8.1: 0.8.2 breaks Steam's dropdown/context menus.
      xwaylandSatellite = pkgs.xwayland-satellite.overrideAttrs (
        finalAttrs: _: {
          version = "0.8.1";
          src = pkgs.fetchFromGitHub {
            owner = "Supreeeme";
            repo = "xwayland-satellite";
            tag = "v${finalAttrs.version}";
            hash = "sha256-BUE41HjLIGPjq3U8VXPjf8asH8GaMI7FYdgrIHKFMXA=";
          };
          cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
            inherit (finalAttrs) pname version src;
            hash = "sha256-16L6gsvze+m7XCJlOA1lsPNELE3D364ef2FTdkh0rVY=";
          };
        }
      );

      showHotkeys = pkgs.writeShellApplication {
        name = "niri-show-hotkeys";
        runtimeInputs = [ inputs.noctalia.packages.${pkgs.stdenv.hostPlatform.system}.default ];
        text = ''
          cat <<'EOF' | noctalia dmenu --prompt "Keybindings" >/dev/null
          ${hotkeyListText}
          EOF
        '';
      };
    in
    {
      packages.myNiri = inputs.wrapper-modules.wrappers.niri.wrap {
        inherit pkgs;
        settings = {
          xwayland-satellite.path = lib.getExe xwaylandSatellite;

          screenshot-path = "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png";

          # Ask CSD-capable apps (mostly GTK) to drop their own titlebar/chrome
          prefer-no-csd = true;

          input = {
            keyboard.xkb.layout = "us";
            # Caps Lock becomes Compose (Multi_key), feeding the sequences in ~/.XCompose;
            keyboard.xkb.options = "compose:caps,shift:both_capslock";

            focus-follows-mouse = _: {
              props = {
                max-scroll-amount = "0%";
              };
            };
          };

          #Alt+Tab covers it instead, i hated this feature
          gestures.hot-corners.off = _: { };

          cursor.xcursor-size = cursor.size;
          cursor.xcursor-theme = cursor.theme;

          layout.gaps = 4;
          layout.default-column-width.proportion = 1.0;

          outputs = lib.mapAttrs (_: pos: { position = _: { props = pos; }; }) config.mark1.monitors;

          workspaces."${appsWorkspace}".open-on-output = config.mark1.appsMonitor;

          window-rules = [
            {
              # No matches = applies to every window
              matches = [ ];
              geometry-corner-radius = 0;
              clip-to-geometry = true;
            }
            {
              matches = [ { app-id = "^md\\.obsidian\\.Obsidian$"; } ];
              open-on-workspace = appsWorkspace;
            }
            {
              # Vesktop's .desktop entry lists StartupWMClass=Vesktop
              matches = [ { app-id = "^[Vv]esktop$"; } ];
              open-on-workspace = appsWorkspace;
            }
            {
              matches = [ { app-id = "^ghostty\\.claude$"; } ];
              open-on-workspace = appsWorkspace;
            }
            {
              matches = [ { app-id = "^org\\.gnome\\.Calculator$"; } ];
              open-floating = true;
              default-column-width.fixed = 400;
              default-window-height.fixed = 600;
            }
            {
              # Transparent Zen:
              matches = [ { app-id = "^zen-beta$"; } ];
              draw-border-with-background = false;
              background-effect.blur = true;
            }
            {
              # Zen's PiP player sets this exact title.
              matches = [
                {
                  app-id = "^zen-beta$";
                  title = "^Picture-in-Picture$";
                }
              ];
              open-floating = true;
              default-column-width.fixed = 800;
              default-window-height.fixed = 450;
            }
          ];

          binds =
            plainBinds
            // lockedBinds
            // {
              "Mod+K".spawn-sh = lib.getExe showHotkeys;
            };
        };
      };
    };
}
