# The script alone, so flake.nix can run its --test as a check without a host.
{writers}:
writers.writePython3Bin "rdap-monitor" {flakeIgnore = ["E501"];} (builtins.readFile ./rdap_monitor.py)
