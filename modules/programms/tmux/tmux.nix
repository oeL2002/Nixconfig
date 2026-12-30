_: {
  programs.tmux = {
    enable = true;
    terminal = "tmux-256color";
    mouse = true;
    keyMode = "vi";
    baseIndex = 1;
    escapeTime = 0;
    historyLimit = 100000;

    extraConfig = ''
      set -g renumber-windows on
      set -g focus-events on
      set -g set-clipboard on

      # Allow Yazi to pass Sixel / Kitty image previews through tmux instead of
      # falling back to blocky chafa Unicode half-blocks.
      set -g allow-passthrough on
      set -s input-buffer-size 104857600
      set -ga update-environment TERM
      set -ga update-environment TERM_PROGRAM

      # True color, undercurl diagnostics, and Sixel for Neovim + Yazi.
      set -as terminal-features ",*:RGB"
      set -as terminal-features ",*:usstyle"
      set -as terminal-features ",*:sixel"

      # Seamless Neovim <-> tmux navigation (Ctrl-h/j/k/l) and resize (Alt-h/j/k/l)
      # matching smart-splits.nvim. Also matches Nix's .nvim-wrapped process name.
      is_vim="ps -o state= -o comm= -t '#{pane_tty}' \
        | grep -iqE '^[^TXZ ]+ +(\\S+\\/)?\\.?g?(view|n?vim?x?)(diff|-wrapped)?$'"

      bind-key -n C-h if-shell "$is_vim" "send-keys C-h" "select-pane -L"
      bind-key -n C-j if-shell "$is_vim" "send-keys C-j" "select-pane -D"
      bind-key -n C-k if-shell "$is_vim" "send-keys C-k" "select-pane -U"
      bind-key -n C-l if-shell "$is_vim" "send-keys C-l" "select-pane -R"

      bind-key -n M-h if-shell "$is_vim" "send-keys M-h" "resize-pane -L 3"
      bind-key -n M-j if-shell "$is_vim" "send-keys M-j" "resize-pane -D 3"
      bind-key -n M-k if-shell "$is_vim" "send-keys M-k" "resize-pane -U 3"
      bind-key -n M-l if-shell "$is_vim" "send-keys M-l" "resize-pane -R 3"

      # Prefix + Ctrl-l still clears a terminal pane when Ctrl-l navigates panes.
      bind-key C-l send-keys C-l

      # Standard mouse highlight + Ctrl-c copy (via OSC 52 clipboard).
      # Clicking clears any old selection without leaving scrollback; Ctrl-c or
      # q/Esc exits back to the bottom.
      bind-key -T copy-mode-vi MouseDragEnd1Pane send-keys -X copy-selection-no-clear
      bind-key -T copy-mode-vi C-c send-keys -X copy-selection-and-cancel
      bind-key -T copy-mode-vi MouseDown1Pane select-pane \; send-keys -X clear-selection
    '';
  };
}
