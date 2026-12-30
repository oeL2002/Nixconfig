# KDE Plasma 6 on Wayland, with SDDM as the login screen. NixOS form: a
# desktop environment is system-level (display manager, PAM, portals, audio).
#
# Plasma already brings Dolphin, Konsole, Kate, Okular, Gwenview, Ark,
# Spectacle, Elisa (music) and Discover. What follows is what it lacks.
{pkgs, ...}: {
  services = {
    desktopManager.plasma6.enable = true;

    displayManager.sddm = {
      enable = true;
      wayland.enable = true;
    };

    # Swiss German, matching console.keyMap = "sg". SDDM reads this directly.
    xserver.xkb.layout = "ch";

    # PipeWire with the PulseAudio and ALSA shims. 32-bit ALSA is for Steam
    # and Proton games, which are mostly 32-bit-aware Windows binaries.
    pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };
  };

  # Realtime scheduling for PipeWire, so audio does not crackle under load.
  security.rtkit.enable = true;

  # KWin builds its keymap through libxkbcommon, which falls back to these
  # when Plasma has no layout of its own saved yet (first login).
  environment.sessionVariables.XKB_DEFAULT_LAYOUT = "ch";

  programs = {
    firefox.enable = true;

    # Phone link: notifications, file transfer, clipboard. Opens TCP/UDP
    # 1714-1764, which KDE Connect needs to find the phone.
    kdeconnect.enable = true;

    # GUI partitioning, with the polkit rule it needs to touch disks.
    partition-manager.enable = true;
  };

  environment.systemPackages = with pkgs; [
    vlc # Plasma has no video player; Elisa is music only.
    libreoffice-qt # .docx/.xlsx/.pptx, with KDE dialogs
    hunspell
    hunspellDicts.de_CH
    hunspellDicts.en_US
    kdePackages.kcalc
    kdePackages.filelight # what fills the disk
    ktailctl # Tailscale in the tray; needs --operator (host config)
  ];
}
