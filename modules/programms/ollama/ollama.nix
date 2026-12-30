{pkgs, ...}: {
  environment.systemPackages = [
    (pkgs.ollama.override {
      })
  ];
}
