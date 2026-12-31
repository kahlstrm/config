-- Hyprland 0.57+ Lua configuration, mirrored to Spaceman on macOS.

-- Hyprland resolves symlinks before setting package.path, so explicitly include
-- ~/.config/hypr/ for sibling modules (monitors.lua, noctalia.lua) when this file lives in /nix/store.
local xdgConfig = os.getenv("XDG_CONFIG_HOME")
local hyprDir = ((xdgConfig and xdgConfig ~= "") and xdgConfig or (os.getenv("HOME") .. "/.config")) .. "/hypr"
package.path = hyprDir .. "/?.lua;" .. package.path

-- Fallback for any additional or hotplugged displays.
hl.monitor({
    output   = "",
    mode     = "highrr",
    position = "auto",
    scale    = "auto",
})

-- Optional per-host monitor rules (e.g. ~/.config/hypr/monitors.lua) override the fallback above.
pcall(require, "monitors")

hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")

hl.config({
    general = {
        layout           = "dwindle",
        gaps_in          = 4,
        gaps_out         = 8,
        border_size      = 2,
        resize_on_border = false,
        allow_tearing    = false,
        col = {
            active_border   = "rgba(89b4faee)",
            inactive_border = "rgba(45475aaa)",
        },
    },

    decoration = {
        rounding = 0,
        shadow = {
            enabled = false,
        },
        blur = {
            enabled = false,
        },
    },

    dwindle = {
        preserve_split = true,
    },

    animations = {
        enabled = true,
    },

    input = {
        kb_layout     = "us,fi",
        accel_profile = "flat",
        -- Click to focus like macOS while still allowing scroll on hover.
        follow_mouse  = 2,
        sensitivity   = 0,
    },

    cursor = {
        no_warps = true,
    },

    xwayland = {
        force_zero_scaling = true,
    },

    render = {
        cm_auto_hdr    = 0,
        direct_scanout = 0,
    },

    misc = {
        vrr                        = 0,
        middle_click_paste         = false,
        allow_session_lock_restore = true,
        key_press_enables_dpms     = true,
        mouse_move_enables_dpms    = false,
        force_default_wallpaper    = 0,
        disable_hyprland_logo      = true,
    },
})

-- Apply Noctalia-generated border colors when present (~/.config/hypr/noctalia.lua).
-- Keeping literal require("noctalia") prevents Noctalia's apply hook from appending to this file.
local ok, noctaliaTheme = pcall(function()
    return require("noctalia")
end)
if ok and noctaliaTheme and noctaliaTheme.apply_theme then
    noctaliaTheme.apply_theme()
end

-- Snappy animations (Omarchy-style: ~20% faster windows, instant workspaces).
hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
hl.curve("linear",       { type = "bezier", points = { { 0, 0 }, { 1, 1 } } })
hl.curve("almostLinear", { type = "bezier", points = { { 0.5, 0.5 }, { 0.75, 1.0 } } })
hl.curve("quick",        { type = "bezier", points = { { 0.15, 0 }, { 0.1, 1 } } })

hl.animation({ leaf = "global",        enabled = true,  speed = 8,    bezier = "default" })
hl.animation({ leaf = "border",        enabled = true,  speed = 4.31, bezier = "easeOutQuint" })
hl.animation({ leaf = "windows",       enabled = true,  speed = 3.03, bezier = "easeOutQuint" })
hl.animation({ leaf = "windowsIn",     enabled = true,  speed = 3.28, bezier = "easeOutQuint", style = "popin 87%" })
hl.animation({ leaf = "windowsOut",    enabled = true,  speed = 1.19, bezier = "linear",       style = "popin 87%" })
hl.animation({ leaf = "fadeIn",        enabled = true,  speed = 1.38, bezier = "almostLinear" })
hl.animation({ leaf = "fadeOut",       enabled = true,  speed = 1.17, bezier = "almostLinear" })
hl.animation({ leaf = "fade",          enabled = true,  speed = 2.42, bezier = "quick" })
hl.animation({ leaf = "fadeSwitch",    enabled = false })
hl.animation({ leaf = "layers",        enabled = true,  speed = 3.05, bezier = "easeOutQuint" })
hl.animation({ leaf = "layersIn",      enabled = true,  speed = 3.2,  bezier = "easeOutQuint", style = "fade" })
hl.animation({ leaf = "layersOut",     enabled = true,  speed = 1.2,  bezier = "linear",       style = "fade" })
hl.animation({ leaf = "fadeLayersIn",  enabled = true,  speed = 1.43, bezier = "almostLinear" })
hl.animation({ leaf = "fadeLayersOut", enabled = true,  speed = 1.11, bezier = "almostLinear" })
hl.animation({ leaf = "workspaces",    enabled = false })
hl.animation({ leaf = "monitorAdded",  enabled = false })

-- Noctalia layer rules (Noctalia animates its own surfaces).
local noctaliaLayers = "^noctalia-(bar-.+|notification|dock|panel|attached-panel|osd|window-switcher)$"

hl.layer_rule({
    name    = "noctalia-no-anim",
    match   = { namespace = noctaliaLayers },
    no_anim = true,
})

hl.layer_rule({
    name         = "noctalia-blur",
    match        = { namespace = noctaliaLayers },
    ignore_alpha = 0.5,
    blur         = true,
    blur_popups  = true,
})

-- Window rules.
hl.window_rule({
    name           = "suppress-maximize-events",
    match          = { class = ".*" },
    suppress_event = "maximize",
})

hl.window_rule({
    name     = "fix-xwayland-drags",
    match    = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },
    no_focus = true,
})

hl.window_rule({
    name  = "noctalia-settings",
    match = { class = "dev.noctalia.Noctalia" },
    float = true,
    size  = "monitor_w*0.5625 monitor_h*0.85",
})

hl.window_rule({
    name  = "float-bitwarden",
    match = { class = "^[Bb]itwarden$" },
    float = true,
})

-- Keybindings (SUPER on Linux <-> Option on macOS Spaceman).
local mod = "SUPER"
local ipc = "noctalia msg "

-- Workspaces 1..10 (10 maps to key 0), move without following like Spaceman.
for i = 1, 10 do
    local key = i % 10
    hl.bind(mod .. " + " .. key,          hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. key,  hl.dsp.window.move({ workspace = i, follow = false }))
end

-- Directional focus and tile movement.
for key, dir in pairs({ H = "left", J = "down", K = "up", L = "right" }) do
    hl.bind(mod .. " + " .. key,          hl.dsp.focus({ direction = dir }))
    hl.bind(mod .. " + SHIFT + " .. key,  hl.dsp.window.move({ direction = dir }))
end

-- Previous workspace and move workspace to next display.
hl.bind(mod .. " + Tab",          hl.dsp.focus({ workspace = "previous" }))
hl.bind(mod .. " + SHIFT + Tab",  hl.dsp.workspace.move({ monitor = "+1" }))

-- Cycle windows on the current workspace.
hl.bind(mod .. " + grave",        hl.dsp.window.cycle_next({ next = true }))
hl.bind(mod .. " + SHIFT + grave", hl.dsp.window.cycle_next({ next = false }))

-- Split axis, resize (50px step matching Spaceman), fullscreen layout, float, close.
hl.bind(mod .. " + slash",        hl.dsp.layout("togglesplit"))
hl.bind(mod .. " + minus",        hl.dsp.window.resize({ x = -50, y = 0, relative = true }), { repeating = true })
hl.bind(mod .. " + equal",        hl.dsp.window.resize({ x = 50, y = 0, relative = true }),  { repeating = true })
hl.bind(mod .. " + SHIFT + F",    hl.dsp.window.fullscreen({ mode = "maximized" }))
hl.bind(mod .. " + F",            hl.dsp.window.fullscreen({ mode = "fullscreen" }))
hl.bind(mod .. " + SHIFT + Space", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + Q",            hl.dsp.window.close())

-- Shell, launcher, input layout (mirrors Mac Ctrl+Option+Space), screenshots, lock.
hl.bind(mod .. " + Space",        hl.dsp.exec_cmd(ipc .. "panel-toggle launcher"))
hl.bind(mod .. " + CTRL + Space", hl.dsp.exec_cmd("hyprctl switchxkblayout all next"))
hl.bind(mod .. " + S",            hl.dsp.exec_cmd(ipc .. "panel-toggle control-center"))
hl.bind(mod .. " + W",            hl.dsp.exec_cmd(ipc .. "panel-toggle wallpaper"))
hl.bind(mod .. " + SHIFT + W",    hl.dsp.exec_cmd("wallpaper-cycle same-theme"))
hl.bind(mod .. " + ALT + W",      hl.dsp.exec_cmd("wallpaper-cycle next-theme"))
hl.bind(mod .. " + SHIFT + R",    hl.dsp.exec_cmd(ipc .. "plugin noctalia/screen_recorder:service all toggle"))
hl.bind(mod .. " + T",            hl.dsp.exec_cmd(ipc .. "panel-toggle noctalia/timer:panel"))
hl.bind(mod .. " + C",            hl.dsp.exec_cmd(ipc .. "panel-toggle noctalia/world_clock:panel"))
hl.bind(mod .. " + comma",        hl.dsp.exec_cmd(ipc .. "settings-toggle"))
hl.bind(mod .. " + CTRL + L",     hl.dsp.exec_cmd(ipc .. "session lock"))
hl.bind("Print",                  hl.dsp.exec_cmd(ipc .. "screenshot-region"))
hl.bind(mod .. " + SHIFT + S",    hl.dsp.exec_cmd(ipc .. "screenshot-region"))
hl.bind("ALT + Tab",              hl.dsp.exec_cmd(ipc .. "window-switcher hold"))
hl.bind("ALT + SHIFT + Tab",      hl.dsp.exec_cmd(ipc .. "window-switcher hold reverse"))

-- Quick app launches (uwsm places apps in app-graphical.slice).
hl.bind(mod .. " + Return",       hl.dsp.exec_cmd("uwsm app -- ghostty"))
hl.bind(mod .. " + B",            hl.dsp.exec_cmd("uwsm app -- brave"))
hl.bind(mod .. " + E",            hl.dsp.exec_cmd("uwsm app -- nautilus"))

-- Mouse drag/resize.
hl.bind(mod .. " + mouse:272",    hl.dsp.window.drag(),   { mouse = true })
hl.bind(mod .. " + mouse:273",    hl.dsp.window.resize(), { mouse = true })

-- Media, volume, and brightness keys via Noctalia.
hl.bind("XF86AudioRaiseVolume",   hl.dsp.exec_cmd(ipc .. "volume-up"),       { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume",   hl.dsp.exec_cmd(ipc .. "volume-down"),     { locked = true, repeating = true })
hl.bind("XF86AudioMute",          hl.dsp.exec_cmd(ipc .. "volume-mute"),     { locked = true })
hl.bind("XF86AudioMicMute",       hl.dsp.exec_cmd(ipc .. "mic-mute"),        { locked = true })
hl.bind("XF86MonBrightnessUp",    hl.dsp.exec_cmd(ipc .. "brightness-up"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown",  hl.dsp.exec_cmd(ipc .. "brightness-down"), { locked = true, repeating = true })
hl.bind("XF86AudioPlay",          hl.dsp.exec_cmd(ipc .. "media toggle"),    { locked = true })
hl.bind("XF86AudioPause",         hl.dsp.exec_cmd(ipc .. "media toggle"),    { locked = true })
hl.bind("XF86AudioNext",          hl.dsp.exec_cmd(ipc .. "media next"),      { locked = true })
hl.bind("XF86AudioPrev",          hl.dsp.exec_cmd(ipc .. "media previous"),  { locked = true })
