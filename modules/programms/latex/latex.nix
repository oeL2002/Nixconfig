{pkgs, ...}: {
  # texliveMedium is scheme-medium. withPackages, not texlive.combine, which
  # nixpkgs removes in 27.05.
  home.packages = [
    (pkgs.texliveMedium.withPackages (ps:
      with ps; [
        latexmk
        biber
        biblatex
        enumitem
        titlesec
        csquotes
        moresize
        anyfontsize
      ]))
  ];
}
