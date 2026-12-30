{pkgs, ...}: {
  environment.systemPackages = with pkgs; [
    (rstudioWrapper.override {
      packages = [
        pkgs.rPackages.readxl
        pkgs.rPackages.ggplot2
        pkgs.rPackages.dplyr
        pkgs.rPackages.xts
        pkgs.rPackages.haven
        pkgs.rPackages.fst
        pkgs.rPackages.future_apply
      ];
    })
  ];
}
