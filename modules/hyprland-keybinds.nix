# Single source of truth for Hyprland keybindings and Noctalia's `/keys` launcher guide.
# Returns `{ lua, guide }` so generated `~/.config/hypr/keybinds.lua` and the searchable
# cheat sheet cannot drift.
{ lib }:
let
  entries = [
    {
      display = "Super + 1..0";
      desc = "Switch to workspace 1..10";
      lua = ''
        for i = 1, 10 do
            local key = i % 10
            hl.bind(mod .. " + " .. key, hl.dsp.focus({ workspace = i }))
        end
      '';
    }
    {
      display = "Super + Shift + 1..0";
      desc = "Move window to workspace 1..10 and follow";
      lua = ''
        for i = 1, 10 do
            local key = i % 10
            hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i, follow = true }))
        end
      '';
    }
    {
      display = "Super + H / J / K / L";
      desc = "Focus window left / down / up / right";
      lua = ''
        for key, dir in pairs({ H = "left", J = "down", K = "up", L = "right" }) do
            hl.bind(mod .. " + " .. key, hl.dsp.focus({ direction = dir }))
        end
      '';
    }
    {
      display = "Super + Shift + H / J / K / L";
      desc = "Move window left / down / up / right";
      lua = ''
        for key, dir in pairs({ H = "left", J = "down", K = "up", L = "right" }) do
            hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ direction = dir }))
        end
      '';
    }
    {
      display = "Super + Tab";
      desc = "Switch to previous workspace";
      lua = ''hl.bind(mod .. " + Tab", hl.dsp.focus({ workspace = "previous" }))'';
    }
    {
      display = "Super + Shift + Tab";
      desc = "Move workspace to next display";
      lua = ''hl.bind(mod .. " + SHIFT + Tab", hl.dsp.workspace.move({ monitor = "+1" }))'';
    }
    {
      display = "Super + ` / Shift + `";
      desc = "Cycle windows on current workspace";
      lua = ''
        hl.bind(mod .. " + grave",         hl.dsp.window.cycle_next({ next = true }))
        hl.bind(mod .. " + SHIFT + grave", hl.dsp.window.cycle_next({ next = false }))
      '';
    }
    {
      display = "Super + /";
      desc = "Toggle split orientation";
      lua = ''hl.bind(mod .. " + slash", hl.dsp.layout("togglesplit"))'';
    }
    {
      display = "Super + Shift + / (?)";
      desc = "Open keybind guide (/keys)";
      lua = ''hl.bind(mod .. " + SHIFT + slash", hl.dsp.exec_cmd(ipc .. "panel-toggle launcher /keys"))'';
    }
    {
      display = "Super + - / =";
      desc = "Resize window narrower / wider";
      lua = ''
        hl.bind(mod .. " + minus", hl.dsp.window.resize({ x = -50, y = 0, relative = true }), { repeating = true })
        hl.bind(mod .. " + equal", hl.dsp.window.resize({ x = 50, y = 0, relative = true }),  { repeating = true })
      '';
    }
    {
      display = "Super + F / Shift + F";
      desc = "Fullscreen / maximized window";
      lua = ''
        hl.bind(mod .. " + F",         hl.dsp.window.fullscreen({ mode = "fullscreen" }))
        hl.bind(mod .. " + SHIFT + F", hl.dsp.window.fullscreen({ mode = "maximized" }))
      '';
    }
    {
      display = "Super + Shift + Space";
      desc = "Toggle floating window";
      lua = ''hl.bind(mod .. " + SHIFT + Space", hl.dsp.window.float({ action = "toggle" }))'';
    }
    {
      display = "Super + Q";
      desc = "Close active window";
      lua = ''hl.bind(mod .. " + Q", hl.dsp.window.close())'';
    }
    {
      display = "Super + Space";
      desc = "Toggle launcher";
      lua = ''hl.bind(mod .. " + Space", hl.dsp.exec_cmd(ipc .. "panel-toggle launcher"))'';
    }
    {
      display = "Super + Ctrl + Space";
      desc = "Switch keyboard layout (US / FI)";
      lua = ''hl.bind(mod .. " + CTRL + Space", hl.dsp.exec_cmd("hyprctl switchxkblayout all next"))'';
    }
    {
      display = "Super + S";
      desc = "Toggle Control Center";
      lua = ''hl.bind(mod .. " + S", hl.dsp.exec_cmd(ipc .. "panel-toggle control-center"))'';
    }
    {
      display = "Super + W";
      desc = "Open wallpaper picker";
      lua = ''hl.bind(mod .. " + W", hl.dsp.exec_cmd(ipc .. "panel-toggle wallpaper"))'';
    }
    {
      display = "Super + Shift + W";
      desc = "Next wallpaper in current theme";
      lua = ''hl.bind(mod .. " + SHIFT + W", hl.dsp.exec_cmd("wallpaper-cycle same-theme"))'';
    }
    {
      display = "Super + Alt + W";
      desc = "Switch to next wallpaper theme";
      lua = ''hl.bind(mod .. " + ALT + W", hl.dsp.exec_cmd("wallpaper-cycle next-theme"))'';
    }
    {
      display = "Super + Shift + R";
      desc = "Toggle screen recording";
      lua = ''hl.bind(mod .. " + SHIFT + R", hl.dsp.exec_cmd(ipc .. "plugin noctalia/screen_recorder:service all toggle"))'';
    }
    {
      display = "Super + T";
      desc = "Toggle Timer / Pomodoro panel";
      lua = ''hl.bind(mod .. " + T", hl.dsp.exec_cmd(ipc .. "panel-toggle noctalia/timer:panel"))'';
    }
    {
      display = "Super + C";
      desc = "Toggle World Clock panel";
      lua = ''hl.bind(mod .. " + C", hl.dsp.exec_cmd(ipc .. "panel-toggle noctalia/world_clock:panel"))'';
    }
    {
      display = "Super + ,";
      desc = "Toggle Noctalia Settings";
      lua = ''hl.bind(mod .. " + comma", hl.dsp.exec_cmd(ipc .. "settings-toggle"))'';
    }
    {
      display = "Super + Ctrl + Q";
      desc = "Lock session";
      lua = ''hl.bind(mod .. " + CTRL + Q", hl.dsp.exec_cmd(ipc .. "session lock"))'';
    }
    {
      display = "Print / Super + Shift + S";
      desc = "Region screenshot";
      lua = ''
        hl.bind("Print",               hl.dsp.exec_cmd(ipc .. "screenshot-region"))
        hl.bind(mod .. " + SHIFT + S", hl.dsp.exec_cmd(ipc .. "screenshot-region"))
      '';
    }
    {
      display = "Super + Shift + O";
      desc = "Region OCR to clipboard (eng+fin)";
      lua = ''hl.bind(mod .. " + SHIFT + O", hl.dsp.exec_cmd(ipc .. [[screenshot-region --no-save-to-file --no-copy-to-clipboard --no-annotate --pipe-to-command --pipe-command 'text=$(tesseract stdin stdout -l eng+fin) && [ -n "$text" ] && printf %s "$text" | wl-copy --type text/plain']]))'';
    }
    {
      display = "Alt + Tab / Shift + Tab";
      desc = "Window switcher";
      lua = ''
        hl.bind("ALT + Tab",         hl.dsp.exec_cmd(ipc .. "window-switcher hold"))
        hl.bind("ALT + SHIFT + Tab", hl.dsp.exec_cmd(ipc .. "window-switcher hold reverse"))
      '';
    }
    {
      display = "Super + Enter";
      desc = "Open Ghostty terminal";
      lua = ''hl.bind(mod .. " + Return", hl.dsp.exec_cmd("uwsm app -- ghostty"))'';
    }
    {
      display = "Super + B";
      desc = "Open Brave browser";
      lua = ''hl.bind(mod .. " + B", hl.dsp.exec_cmd("uwsm app -- brave"))'';
    }
    {
      display = "Super + E";
      desc = "Open Nautilus files";
      lua = ''hl.bind(mod .. " + E", hl.dsp.exec_cmd("uwsm app -- nautilus"))'';
    }
    {
      display = "Super + Left / Right drag";
      desc = "Move / resize window with mouse";
      lua = ''
        hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
        hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })
      '';
    }
    {
      display = "Media / Volume / Brightness";
      desc = "Volume, mic mute, playback, display brightness";
      lua = ''
        hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd(ipc .. "volume-up"),       { locked = true, repeating = true })
        hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd(ipc .. "volume-down"),     { locked = true, repeating = true })
        hl.bind("XF86AudioMute",         hl.dsp.exec_cmd(ipc .. "volume-mute"),     { locked = true })
        hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd(ipc .. "mic-mute"),        { locked = true })
        hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd(ipc .. "brightness-up"),   { locked = true, repeating = true })
        hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(ipc .. "brightness-down"), { locked = true, repeating = true })
        hl.bind("XF86AudioPlay",         hl.dsp.exec_cmd(ipc .. "media toggle"),    { locked = true })
        hl.bind("XF86AudioPause",        hl.dsp.exec_cmd(ipc .. "media toggle"),    { locked = true })
        hl.bind("XF86AudioNext",         hl.dsp.exec_cmd(ipc .. "media next"),      { locked = true })
        hl.bind("XF86AudioPrev",         hl.dsp.exec_cmd(ipc .. "media previous"),  { locked = true })
      '';
    }
    # Launcher prefixes (no Hyprland bind).
    {
      display = "/keys";
      desc = "Launcher: search keybind guide";
      lua = null;
    }
    {
      display = "/tr <lang> <text>";
      desc = "Launcher: translate text (Enter copies)";
      lua = null;
    }
    {
      display = "/win";
      desc = "Launcher: search open windows";
      lua = null;
    }
    {
      display = "/emo";
      desc = "Launcher: emoji and Unicode picker";
      lua = null;
    }
    {
      display = "/wall";
      desc = "Launcher: search wallpapers";
      lua = null;
    }
  ];

  luaBlocks = lib.filter (x: x != null) (map (e: e.lua) entries);
in
{
  lua = ''
    -- Generated from modules/hyprland-keybinds.nix (do not edit directly).
    local mod = "SUPER"
    local ipc = "noctalia msg "

    ${lib.concatStringsSep "\n" luaBlocks}
  '';

  guide = lib.concatMapStrings (e: "${e.display}\t${e.desc}\n") entries;
}
