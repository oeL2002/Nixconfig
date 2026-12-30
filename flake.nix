{
  description = "Leo's Flake";

  inputs = {
    nixpkgs.url = "nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nvf = {
      url = "github:notashelf/nvf";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Claude Code plugin, loaded from its store path via --plugin-dir so the
    # version is pinned here instead of being git-cloned at runtime.
    ponytail = {
      url = "github:DietrichGebert/ponytail";
      flake = false;
    };

    # Athena OS's pentest tool lists. Its `cyber` NixOS module is nothing but
    # `environment.systemPackages = <role>`, so the role files under
    # nixos/modules/cyber/roles are the entire value and port straight to
    # home-manager. flake = false because we want those files and not its
    # nixpkgs, home-manager and ISO machinery in our lock.
    athena = {
      url = "github:Athena-OS/athena-nix";
      flake = false;
    };

    # Declarative disk layout, used by the servers and by nothing else -- the
    # two WSL/Ubuntu hosts do not own their disks.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Bind-mounts the handful of paths that survive a server's tmpfs root.
    # Only its own checks use these two; without the follows the lock carries a
    # second nixpkgs and a second home-manager that nothing here evaluates.
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Secrets. Encrypted files live in secrets/, recipients in
    # secrets/secrets.nix. See docs/secrets.md.
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Deployment with rollback. Plain `nixos-rebuild --target-host` cannot undo
    # a change that breaks the network it arrived over; deploy-rs can, because
    # the target reverts itself when the confirmation never lands. T430 has no
    # console autologin and no password, so that is its only way back.
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The Android phone. master rather than release-24.05: that is the newest
    # release branch, and it lacks the 2026 proot update. The emptied inputs
    # only build upstream's docs, formatter and bootstrap zip.
    nix-on-droid = {
      url = "github:nix-community/nix-on-droid";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
        nixpkgs-for-bootstrap.follows = "";
        nixpkgs-docs.follows = "";
        nix-formatter-pack.follows = "";
        nmd.follows = "";
      };
    };

    # Leo's personal assistant, developed in its own repo (its own Python
    # devShell, tests and checks) and consumed here only as the package the EliteDesk1
    # service runs. Bump with `nix flake update assistant` after pushing it; for
    # tight iteration override to the working tree:
    #   deploy .#EliteDesk1 --override-input assistant path:$HOME/Repos/assistant
    # A github: URL, not the local checkout, so the flake evaluates on any
    # machine, CI included.
    assistant = {
      url = "github:oeL2002/assistant";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Nix to OpenTofu JSON, for the tailnet and DNS config in infra/. See
    # docs/infra.md.
    terranix = {
      url = "github:terranix/terranix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    home-manager,
    pre-commit-hooks,
    nvf,
    agenix,
    disko,
    impermanence,
    deploy-rs,
    nix-on-droid,
    ...
  } @ inputs: let
    system = "x86_64-linux";
    # claude-code is unfree. legacyPackages cannot carry config, and
    # home-manager's nixpkgs.config is ignored when pkgs is passed in.
    pkgs = import nixpkgs {
      inherit system;
      config.allowUnfree = true;
    };
    androidSystem = "aarch64-linux";
    androidPkgs = import nixpkgs {
      system = androidSystem;
      config.allowUnfree = true; # Claude Code
    };
    infra = import ./infra {
      inherit pkgs;
      inherit (inputs) terranix;
      agenix = agenix.packages.${system}.default;
      # Every service node any host declares; infra approves exactly these.
      serviceNodes = nixpkgs.lib.unique (nixpkgs.lib.concatMap
        (c: builtins.attrNames (c.config.serviceNodes or {}))
        (builtins.attrValues self.nixosConfigurations));
    };
    # Takes extra modules only so that the check below can pin the uid.
    mkAndroid = extraModules:
      nix-on-droid.lib.nixOnDroidConfiguration {
        pkgs = androidPkgs;
        home-manager-path = home-manager.outPath;
        modules =
          [
            ./hosts/Android/nix-on-droid.nix
            {
              home-manager = {
                useGlobalPkgs = true;
                # What `-b hm-bak` is on the standalone hosts.
                backupFileExtension = "hm-bak";
                extraSpecialArgs = {inherit inputs;};
                sharedModules = [
                  nvf.homeModules.default
                  agenix.homeManagerModules.default
                ];
                config.imports = [
                  ./hosts/Android/home.nix

                  ./modules/programms/antigravity-cli/antigravity-cli.nix
                  ./modules/programms/claude/claude.nix
                  ./modules/programms/codex/codex.nix
                  ./modules/programms/nvf/nvf.nix
                  ./modules/programms/tmux/tmux.nix
                  ./modules/programms/yazi/yazi.nix
                  ./modules/programms/zioxide/zioxide.nix
                  ./modules/programms/zsh/zsh-home.nix
                  ./modules/programms/zotero-mcp/zotero-mcp.nix
                ];
              };
            }
          ]
          ++ extraModules;
      };
    mkPreCommitCheck = targetSystem:
      pre-commit-hooks.lib.${targetSystem}.run {
        src = ./.;
        hooks = {
          alejandra.enable = true;
          statix = {
            enable = true;
            settings.ignore = [".direnv/**"];
          };
          deadnix.enable = true;

          # Guard rails for a public repo (AGENTS.md, "This repo is public").
          # One plaintext token is scraped by bots within minutes and cannot
          # be un-published by a force-push. ripsecrets catches high-entropy
          # tokens, gitleaks known token formats, detect-private-keys a pasted
          # key block.
          ripsecrets.enable = true;
          gitleaks.enable = true;
          detect-private-keys.enable = true;

          # Personal words that must never be published: the list is itself
          # private, in secrets/privacy-terms.age, one term per line, matched
          # case-insensitively as plain text. Where that cannot be decrypted
          # (the flake-check sandbox, a machine without the key) the hook
          # warns and passes.
          privacy-terms = {
            enable = true;
            name = "privacy-terms";
            entry = let
              pkgs' = nixpkgs.legacyPackages.${targetSystem};
            in "${pkgs'.writeShellScript "privacy-terms" ''
              root=$(git rev-parse --show-toplevel)
              key=''${PRIVACY_TERMS_IDENTITY:-$HOME/.ssh/id_ed25519}
              if ! terms=$(${pkgs'.age}/bin/age -d -i "$key" "$root/secrets/privacy-terms.age" 2>/dev/null); then
                echo "privacy-terms: cannot decrypt secrets/privacy-terms.age here; skipped" >&2
                exit 0
              fi
              terms=$(printf '%s\n' "$terms" | ${pkgs'.gnugrep}/bin/grep -v -e '^#' -e '^[[:space:]]*$')
              [ -n "$terms" ] || exit 0
              if ${pkgs'.gnugrep}/bin/grep -n -i -F -e "$terms" -- "$@"; then
                echo "privacy-terms: a private term appears above. Reword it, or keep the value in an agenix secret." >&2
                exit 1
              fi
            ''}";
            excludes = ["\\.age$" "^flake\\.lock$" "terraform\\.tfstate$"];
          };
        };
      };
    mkDevShell = hostPkgs:
      hostPkgs.mkShell {
        inherit (self.checks.${hostPkgs.stdenv.hostPlatform.system}.pre-commit-check) shellHook;
        buildInputs =
          self.checks.${hostPkgs.stdenv.hostPlatform.system}.pre-commit-check.enabledPackages
          ++ [
            # Authoring tool, not something a host needs installed: the only
            # place you edit secrets is inside this repo, which direnv covers.
            agenix.packages.${hostPkgs.stdenv.hostPlatform.system}.default

            # Same argument: `deploy .#T430` is run from inside this repo and
            # nowhere else. nixos-rebuild stays in the UbuntuWSL package list
            # because it is also the way to talk to a host that has no deploy
            # node yet.
            deploy-rs.packages.${hostPkgs.stdenv.hostPlatform.system}.default
          ]
          ++ (with hostPkgs; [
            alejandra
            deadnix
            statix
            nixd
          ]);
      };
    # Constructors for installed hosts, as opposed to nixosSystem for anything
    # else (the ISO). The profiles go in here rather than being imported by each
    # host so that they cannot be left out -- a forgotten sshd setting on host
    # number three is exactly how two servers become two different servers.
    #
    # Four profiles, one job each: base (every host), luks (encrypted root and
    # remote unlock), impermanence (tmpfs root), desktop. A server is
    # base + luks + impermanence; a desktop is base + desktop. Every host owns
    # its disk, so disko and agenix are in both. The per-host list stays a list:
    # the difference between two machines is still a diff of two lists.
    mkHost = profiles: modules:
      nixpkgs.lib.nixosSystem {
        specialArgs = {inherit inputs;};
        modules =
          profiles
          ++ [
            agenix.nixosModules.default
            disko.nixosModules.disko
          ]
          ++ modules;
      };
    mkServer = mkHost [
      ./modules/profiles/base.nix
      ./modules/profiles/luks.nix
      ./modules/profiles/impermanence.nix
      impermanence.nixosModules.impermanence
    ];
    mkDesktop = mkHost [
      ./modules/profiles/base.nix
      ./modules/profiles/desktop.nix
    ];
    # One shell per Athena role instead of 134 packages in the daily profile:
    # `nix develop .#network` is the activation, nothing reaches PATH
    # otherwise, and nothing builds until first entered. Read from the role
    # directory rather than a hand-kept list so the set tracks upstream.
    # `nix flake check` only evaluates devShells, so these stay free in CI.
    athenaRoles = let
      dir = "${inputs.athena}/nixos/modules/cyber/roles";
      # A role shell is one derivation over every tool, so a single bad package
      # sinks the whole shell. Drop the unusable ones. Three filters, cheapest
      # first -- the first two are automatic, the third is the irreducible
      # manual tail (see below):
      #   1. survives evaluation  -- tryEval catches throw/assert/missing attr
      #   2. not maintainer-flagged meta.broken
      #   3. not in buildBroken -- EVALUATES and is NOT flagged, yet fails to
      #      BUILD. Only a build reveals these, and evaluation cannot build, so
      #      no pure filter can find them; `nix flake check --no-build` never
      #      builds and so never catches them either. The one signal is a failed
      #      `nix develop`. Re-find the whole set for a role with:
      #        nix build .#devShells.x86_64-linux.<role> --keep-going --no-link
      #      and prune an entry once nixpkgs fixes it.
      #        wfuzz:      imports pkg_resources, gone in Python 3.14 -- ffuf covers it
      #        graphinder: same pkg_resources breakage (red/web/osint GraphQL recon)
      buildBroken = ["wfuzz" "graphinder"];
      usable =
        builtins.filter
        (p:
          (builtins.tryEval p.drvPath).success
          && !(p.meta.broken or false)
          && !(builtins.elem (p.pname or p.name or "") buildBroken));
      roleFiles =
        nixpkgs.lib.filterAttrs
        (name: type: type == "regular" && nixpkgs.lib.hasSuffix ".nix" name)
        (builtins.readDir dir);
    in
      nixpkgs.lib.mapAttrs'
      (name: _:
        nixpkgs.lib.nameValuePair
        (nixpkgs.lib.removeSuffix ".nix" name)
        (pkgs.mkShell {packages = usable (import "${dir}/${name}" {inherit pkgs;});}))
      roleFiles;
  in {
    checks.${system} =
      {
        pre-commit-check = mkPreCommitCheck system;

        # Not reachable from any host: devenv projects import mcp-servers.nix by
        # absolute path, so nothing here would otherwise build it. Two content
        # hashes and a vendored package-lock.json rot silently without this.
        dbhub = pkgs.callPackage ./modules/devenv/dbhub/package.nix {};

        # The RDAP monitor's mocked 200/404/429/500 scenarios and its alert hook.
        rdap-monitor-test = let
          m = pkgs.callPackage ./modules/programms/rdap-monitor/package.nix {};
        in
          pkgs.runCommand "rdap-monitor-test" {} "${m}/bin/rdap-monitor --test && touch $out";

        # The gateway's HTTP contract, over a real socket.
        personal-gateway-test = pkgs.runCommand "personal-gateway-test" {} "${pkgs.python3}/bin/python3 ${./modules/programms/personal-gateway}/test_gateway.py && touch $out";

        # Boots a dummy service node in a VM and checks what the module claims:
        # uid mapping, credentials, egress block, backups.
        service-node-test = pkgs.testers.runNixOSTest ./modules/programms/service-node/test.nix;

        # Builds the pinned providers and validates infra/ against their
        # schemas. Offline; `infra plan` is what talks to the APIs.
        infra-validate = infra.check;

        UbuntuWSL-home = self.homeConfigurations."leo@UbuntuWSL".activationPackage;
        solarthesisubuntu-home = self.homeConfigurations."leo@solarthesisubuntu".activationPackage;
      }
      # Every NixOS host, rather than a hand-kept list of them. A host added
      # below is checked the moment it exists, not when someone remembers to
      # add a line up here.
      // nixpkgs.lib.mapAttrs (_: c: c.config.system.build.toplevel) self.nixosConfigurations
      # Checks the deploy-rs schema: every node resolves, every profile has an
      # activation script. Deploys nothing.
      // deploy-rs.lib.${system}.deployChecks self.deploy;

    checks.${androidSystem} = {
      pre-commit-check = mkPreCommitCheck androidSystem;
      # Not the activationPackage itself: it names a prebuilt proot through
      # builtins.storePath, which pure evaluation forbids. These three parts are
      # everything this repo configures. The uid is pinned because Nix-on-Droid
      # otherwise builds `id -u` during evaluation, which x86 cannot do for ARM64.
      Android = let
        pinnedUid.user = {
          uid = 10000;
          gid = 10000;
        };
        inherit (mkAndroid [pinnedUid]) config;
      in
        androidPkgs.linkFarm "android-check" {
          inherit (config.build) etc;
          inherit (config.environment) path;
          home = config.home-manager.config.home.activationPackage;
        };
    };

    devShells.${system} = {default = mkDevShell pkgs;} // athenaRoles;
    devShells.${androidSystem}.default = mkDevShell androidPkgs;

    # Standalone runnable prototype (`nix run .#nvim`) sharing the exact nvf
    # config wired into UbuntuWSL, so it can be tested without switching first.
    packages.${system}.nvim =
      self.homeConfigurations."leo@UbuntuWSL".config.programs.nvf.finalPackage;

    # `nix run .#infra -- plan`: OpenTofu for the tailnet and the Infomaniak
    # DNS zones. See docs/infra.md.
    apps.${system}.infra = {
      type = "app";
      program = "${infra.app}/bin/infra";
      meta.description = "OpenTofu for the tailnet policy and Infomaniak DNS";
    };

    nixosConfigurations = {
      # Not built by mkServer: an installer image is not a server. No baseline,
      # no persistence, no disk of its own -- it exists to put sshd on a bare
      # machine so nixos-anywhere has something to talk to.
      Iso = nixpkgs.lib.nixosSystem {
        specialArgs = {inherit inputs;};
        modules = [./hosts/isoimage/configuration.nix];
      };

      # Same one-list-per-host convention as homeConfigurations below. mkServer
      # supplies the baseline, agenix, disko and impermanence, so what is left
      # in each list is only what distinguishes that machine.
      T430 = mkServer [
        ./hosts/T430/configuration.nix

        ./modules/programms/restic/restic.nix
        ./modules/programms/tailscale/tailscale.nix
      ];

      EliteDesk1 = mkServer [
        ./hosts/EliteDesk1/configuration.nix

        ./modules/programms/assistant/assistant.nix
        ./modules/programms/minecraft/minecraft.nix
        ./modules/programms/personal-api/personal-api.nix
        ./modules/programms/personal-gateway/personal-gateway.nix
        ./modules/programms/rdap-monitor/rdap-monitor.nix
        ./modules/programms/syncthing/syncthing.nix
        ./modules/programms/restic/restic.nix
        ./modules/programms/tailscale/tailscale.nix
      ];

      EliteDesk2 = mkServer [
        ./hosts/EliteDesk2/configuration.nix

        ./modules/programms/restic/restic.nix
        ./modules/programms/tailscale/tailscale.nix
      ];

      # A desktop: base + desktop profiles, no LUKS, no tmpfs root. Installed
      # with the same scripts/install-server.sh and deployed like the servers.
      # No restic yet: restic.nix backs up /persist, which a desktop does not
      # have. A desktop's backup set (/home, minus what?) is still to decide.
      Ryzen1600X = mkDesktop [
        ./hosts/Ryzen1600X/configuration.nix

        ./modules/programms/plasma/plasma.nix
        ./modules/programms/Steam/steam.nix
        ./modules/programms/tailscale/tailscale.nix

        # Home Manager as a NixOS module rather than standalone: this host is
        # NixOS, so one deploy-rs run switches system and home together, with
        # the same rollback. The list is UbuntuWSL's, so the same tools and
        # dotfiles; they live in the same modules.
        home-manager.nixosModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            # What `-b hm-bak` is on the standalone hosts.
            backupFileExtension = "hm-bak";
            extraSpecialArgs = {inherit inputs;};
            sharedModules = [
              nvf.homeModules.default
              agenix.homeManagerModules.default
            ];
            users.leo.imports = [
              ./hosts/Ryzen1600X/home.nix

              ./modules/programms/antigravity-cli/antigravity-cli.nix
              ./modules/programms/claude/claude.nix
              ./modules/programms/codex/codex.nix
              ./modules/programms/java/java.nix
              ./modules/programms/latex/latex.nix
              ./modules/programms/nmap/nmap.nix
              ./modules/programms/nvf/nvf.nix
              ./modules/programms/poppler/poppler.nix
              ./modules/programms/psql/psql.nix
              ./modules/programms/python/python.nix
              ./modules/programms/telnet/telnet.nix
              ./modules/programms/tmux/tmux.nix
              ./modules/programms/wezterm/wezterm.nix
              ./modules/programms/yazi/yazi.nix
              ./modules/programms/zioxide/zioxide.nix
              ./modules/programms/zsh/zsh-home.nix
              ./modules/programms/zotero-mcp/zotero-mcp.nix
            ];
          };
        }
      ];
    };

    # One node per server, the same shape each time.
    deploy.nodes = {
      T430 = {
        # The tailnet name, once joined. A DHCP lease on the LAN moves; this does
        # not. Until the tailnet is up, override on the command line with
        # `deploy --hostname <ip> .#T430`.
        hostname = "T430";

        # sshd refuses root (PermitRootLogin = "no" in the baseline), so connect
        # as leo and let deploy-rs escalate for the system profile. That works
        # because the baseline also gives wheel passwordless sudo.
        sshUser = "leo";

        profiles.system = {
          user = "root";
          path = deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.T430;

          # The whole point. Activate, then wait to be confirmed over the
          # network; if the confirmation cannot arrive because the change just
          # broke networking, roll back to the previous generation unprompted.
          magicRollback = true;
        };
      };

      # Same as T430; the comments there apply.
      EliteDesk1 = {
        hostname = "EliteDesk1";
        sshUser = "leo";
        profiles.system = {
          user = "root";
          path = deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.EliteDesk1;
          magicRollback = true;
        };
      };

      # Same as T430; the comments there apply.
      EliteDesk2 = {
        hostname = "EliteDesk2";
        sshUser = "leo";
        profiles.system = {
          user = "root";
          path = deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.EliteDesk2;
          magicRollback = true;
        };
      };

      # Same as T430; the comments there apply.
      Ryzen1600X = {
        hostname = "Ryzen1600X";
        sshUser = "leo";
        profiles.system = {
          user = "root";
          path = deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.Ryzen1600X;
          magicRollback = true;
        };
      };
    };

    # `nix-on-droid switch --flake .#Android`, on the phone.
    nixOnDroidConfigurations.Android = mkAndroid [];

    # Every host lists the modules it wants, here. There is no aggregator
    # module to import: what a machine gets is visible in one place, and the
    # difference between a desktop and a headless box is a diff of two lists
    # rather than a set subtraction hidden behind an import.
    homeConfigurations = {
      "leo@UbuntuWSL" = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {inherit inputs;};
        modules = [
          ./hosts/UbuntuWSL/home.nix

          ./modules/programms/antigravity-cli/antigravity-cli.nix
          ./modules/programms/claude/claude.nix
          ./modules/programms/codex/codex.nix
          ./modules/programms/java/java.nix
          ./modules/programms/latex/latex.nix
          ./modules/programms/nmap/nmap.nix
          ./modules/programms/nvf/nvf.nix
          ./modules/programms/poppler/poppler.nix
          ./modules/programms/psql/psql.nix
          ./modules/programms/python/python.nix
          ./modules/programms/telnet/telnet.nix
          ./modules/programms/tmux/tmux.nix
          ./modules/programms/wezterm/wezterm.nix
          ./modules/programms/yazi/yazi.nix
          ./modules/programms/zioxide/zioxide.nix
          ./modules/programms/zsh/zsh-home.nix
          ./modules/programms/zotero-mcp/zotero-mcp.nix

          # Supplies the programs.nvf option that nvf.nix above sets.
          nvf.homeModules.default
          # Supplies age.secrets, used by the shared Zotero MCP module.
          agenix.homeManagerModules.default
        ];
      };

      # Headless thesis box. Deliberately short: wezterm and latex are absent
      # because there is no display, not because they were forgotten.
      "leo@solarthesisubuntu" = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {inherit inputs;};
        modules = [
          ./hosts/solarthesisubuntu/home.nix

          ./modules/programms/poppler/poppler.nix
          ./modules/programms/antigravity-cli/antigravity-cli.nix
          ./modules/programms/claude/claude.nix
          ./modules/programms/codex/codex.nix
          ./modules/programms/nvf/nvf.nix
          ./modules/programms/tmux/tmux.nix
          ./modules/programms/yazi/yazi.nix
          # Also gives the box a home-manager-managed ~/.zshenv. zsh reads it on
          # every invocation, interactive or not, which is what puts
          # ~/.nix-profile/bin on PATH for `ssh host cmd`, scp and rsync.
          # Requires zsh to be the login shell there (chsh).
          ./modules/programms/zsh/zsh-home.nix
          ./modules/programms/zotero-mcp/zotero-mcp.nix

          nvf.homeModules.default
          agenix.homeManagerModules.default
        ];
      };
    };
  };
}
