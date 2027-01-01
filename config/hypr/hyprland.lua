-- Hyprland 0.57+ Lua configuration, mirrored to Spaceman on macOS.

-- Hyprland resolves symlinks before setting package.path, so explicitly include
-- ~/.config/hypr/ for sibling modules (monitors.lua, noctalia.lua) when this file lives in /nix/store.
local xdgConfig = os.getenv("XDG_CONFIG_HOME")
local hyprDir = ((xdgConfig and xdgConfig ~= "") and xdgConfig or (os.getenv("HOME") .. "/.config")) .. "/hypr"
package.path = hyprDir .. "/?.lua;" .. package.path

-- Fallback for any additional or hotplugged displays.
hl.monitor({
    output   = "",
    mode     = "highres",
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
        focus_on_activate          = true,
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

hl.window_rule({
    name        = "screensaver",
    match       = { class = "^local\\.screensaver$" },
    fullscreen  = true,
    border_size = 0,
    rounding    = 0,
    no_anim     = true,
})

-- Keybindings generated from modules/hyprland-keybinds.nix (~/.config/hypr/keybinds.lua)
-- so Hyprland bindings and Noctalia's `/keys` launcher guide share one source of truth.
require("keybinds")
