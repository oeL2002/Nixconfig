{
  lib,
  pkgs,
  ...
}: {
  xdg.configFile."wezterm/wezterm.lua".source = ./wezterm.lua;

  # Native Windows WezTerm cannot follow Linux symlinks into /nix/store, so copy
  # the Nix-managed config to the Windows user profile on WSL hosts.
  home.activation.syncWeztermWindowsConfig = lib.hm.dag.entryAfter ["writeBoundary"] ''
    if [ -x /mnt/c/Windows/System32/cmd.exe ] && [ -x /usr/bin/wslpath ]; then
      win_profile="$(/mnt/c/Windows/System32/cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | ${pkgs.coreutils}/bin/tr -d '\r')"
      if [ -n "$win_profile" ]; then
        win_home="$(/usr/bin/wslpath "$win_profile")"
        if [ -d "$win_home" ]; then
          run ${pkgs.coreutils}/bin/install -m 644 ${./wezterm.lua} "$win_home/.wezterm.lua"
        fi
      fi
    fi
  '';
}
