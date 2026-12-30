{pkgs, ...}: {
  # texliveMedium is scheme-medium; withPackages replaces texlive.combine,
  # which nixpkgs removes in 27.05. Verified equivalent to the combine form:
  # same 328 binaries, same .sty for every package listed here.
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
