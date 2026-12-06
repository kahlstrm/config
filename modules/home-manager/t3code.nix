{
  config,
  lib,
  pkgs,
  ...
}:
let
  jq = lib.getExe pkgs.jq;
  home = config.home.homeDirectory;
in
{
  # The desktop app's server reads these at start, so a running app picks them up after a restart.
  home.activation.t3Settings = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    import ../../lib/t3-settings.nix {
      inherit lib jq home;
      settings = import ../../lib/t3-settings-defaults.nix;
    }
  );

  home.activation.t3ClientSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    import ../../lib/t3-settings.nix {
      inherit lib jq home;
      filename = "client-settings.json";
      # T3 reads legacy {"settings": {...}} wrappers from .settings and writes the flat object back.
      unwrapKey = "settings";
      settings = {
        confirmTerminalClose = false;
      };
    }
  );

  # T3 watches keybindings.json and hot-reloads edits; keep cmd+d on macOS while freeing Ctrl+D on Linux.
  home.activation.t3Keybindings = lib.hm.dag.entryAfter [ "writeBoundary" ] (
    import ../../lib/t3-keybindings.nix {
      inherit lib jq home;
      keybindings = [
        {
          key = "cmd+d";
          command = "terminal.split";
          when = "terminalFocus && isMac";
        }
        {
          key = "ctrl+alt+d";
          command = "terminal.split";
          when = "terminalFocus && !isMac";
        }
        {
          key = "cmd+shift+d";
          command = "terminal.splitVertical";
          when = "terminalFocus && isMac";
        }
        {
          key = "ctrl+alt+shift+d";
          command = "terminal.splitVertical";
          when = "terminalFocus && !isMac";
        }
        # No Linux rule: Ctrl+W stays delete-word in the shell. Omitting the command entirely would let T3 re-add mod+w.
        {
          key = "cmd+w";
          command = "terminal.close";
          when = "terminalFocus && isMac";
        }
      ];
    }
  );
}
