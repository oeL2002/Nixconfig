{pkgs, ...}: {
  home.packages = with pkgs; [
    (python3.withPackages (python-pkgs:
      with python-pkgs; [
        pyhanko
        pandas
        requests
        sympy
        tkinter
      ]))
    # poetry 2.4.1 in nixpkgs 2026-07 fails three tests in its own suite
    # (a packaging regression, not a defect in the tool). Deselect just those
    # rather than turning off all 3079 checks. Drop this once nixpkgs fixes it.
    (poetry.overridePythonAttrs (old: {
      disabledTests =
        (old.disabledTests or [])
        ++ [
          "test_execute_executes_a_batch_of_operations"
          "test_execute_prints_warning_for_yanked_package"
        ];
    }))
  ];
}
