local wezterm = require("wezterm")
local act = wezterm.action
local config = wezterm.config_builder()

if wezterm.target_triple:find("windows") then
  config.default_domain = "WSL:Ubuntu"
  config.wsl_domains = {
    {
      name = "WSL:Ubuntu",
      distribution = "Ubuntu",
      default_cwd = "~",
      default_prog = { "/bin/zsh", "-lc", "exec tmux new-session -A -s main" },
    },
  }
else
  config.default_prog = { "zsh", "-lc", "exec tmux new-session -A -s main" }
end

-- Exact Windows Terminal default "Campbell" color scheme.
config.colors = {
  foreground = "#CCCCCC",
  background = "#0C0C0C",
  cursor_bg = "#FFFFFF",
  cursor_fg = "#0C0C0C",
  cursor_border = "#FFFFFF",
  ansi = {
    "#0C0C0C",
    "#C50F1F",
    "#13A10E",
    "#C19C00",
    "#0037DA",
    "#881798",
    "#3A96DD",
    "#CCCCCC",
  },
  brights = {
    "#767676",
    "#E74856",
    "#16C60C",
    "#F9F1A5",
    "#3B78FF",
    "#B4009E",
    "#61D6D6",
    "#F2F2F2",
  },
}

-- Use WezTerm's built-in strictly-monospace JetBrains Mono + Symbols Nerd Font
-- Mono fallback so icons never drift past 1 cell and misalign TUI columns.
config.font = wezterm.font("JetBrains Mono")
config.font_size = 12.0
config.line_height = 1.0
config.unicode_version = 14
config.treat_east_asian_ambiguous_width_as_wide = false
config.allow_square_glyphs_to_overflow_width = "Never"
config.warn_about_missing_glyphs = false

-- Full 24-bit image protocol for Yazi previews and lean.nvim ProofWidgets.
config.enable_kitty_graphics = true

-- tmux handles tabs and splits; keep the outer window minimal.
config.hide_tab_bar_if_only_one_tab = true
config.window_padding = { left = 6, right = 6, top = 6, bottom = 6 }
config.scrollback_lines = 10000
config.audible_bell = "Disabled"

-- Start maximized; press F11 or Alt+Enter anytime for true fullscreen.
wezterm.on("gui-startup", function(cmd)
  local _, _, window = wezterm.mux.spawn_window(cmd or {})
  window:gui_window():maximize()
end)

config.keys = {
  { key = "F11", action = act.ToggleFullScreen },
  -- Smart Ctrl+C: copy if WezTerm has a selection, otherwise forward ^C to tmux/shell.
  {
    key = "c",
    mods = "CTRL",
    action = wezterm.action_callback(function(window, pane)
      local has_selection = window:get_selection_text_for_pane(pane) ~= ""
      if has_selection then
        window:perform_action(act.CopyTo("ClipboardAndPrimarySelection"), pane)
        window:perform_action(act.ClearSelection, pane)
      else
        window:perform_action(act.SendKey({ key = "c", mods = "CTRL" }), pane)
      end
    end),
  },
  -- Standard Ctrl+V paste from Windows clipboard (use Ctrl+Q for Vim visual-block).
  { key = "v", mods = "CTRL", action = act.PasteFrom("Clipboard") },
}

return config
