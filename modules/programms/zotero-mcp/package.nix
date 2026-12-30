{pkgs}: let
  # Not in nixpkgs. Use the upstream abi3 wheel for each host architecture
  # to avoid rebuilding this Rust extension from source.
  pdfInspectorWheel =
    {
      x86_64-linux = {
        platform = "manylinux_2_17_x86_64.manylinux2014_x86_64";
        hash = "sha256-33bdEAUEtwXOku8sZo8VLwUnfZQqvZSn0/JSy1RI1W0=";
      };
      aarch64-linux = {
        platform = "manylinux_2_17_aarch64.manylinux2014_aarch64";
        hash = "sha256-ebozsiQCm2jtvTDn9twDT3MGY3SboL6hLlhzsxQ1yig=";
      };
    }
    .${
      pkgs.stdenv.hostPlatform.system
    };

  pdf-inspector = pkgs.python3Packages.buildPythonPackage rec {
    pname = "pdf-inspector";
    version = "0.2.6";
    format = "wheel";

    src = pkgs.python3Packages.fetchPypi {
      pname = "pdf_inspector";
      inherit version format;
      dist = "cp38";
      python = "cp38";
      abi = "abi3";
      inherit (pdfInspectorWheel) platform hash;
    };

    nativeBuildInputs = [pkgs.autoPatchelfHook];
    buildInputs = [pkgs.stdenv.cc.cc.lib];

    pythonImportsCheck = ["pdf_inspector"];
  };

  # nixpkgs has 1.13.0; zotero-mcp needs >=1.13.3 for
  # urschrei/pyzotero#341. Below that, stored-file uploads send the caller's
  # full path as the filename and the API rejects it with 400.
  pyzotero = pkgs.python3Packages.pyzotero.overridePythonAttrs (_: rec {
    version = "1.13.6";
    src = pkgs.fetchFromGitHub {
      owner = "urschrei";
      repo = "pyzotero";
      tag = "v${version}";
      hash = "sha256-RdplxOYp1eg/j/C+N2MfY5C2vXhn63vaPMIRc8cHVF4=";
    };

    # Same relaxation nixpkgs applies to 1.13.0, against 1.13.6's own ceiling:
    # upstream caps its build backend at `uv_build>=0.8.14,<0.12.0` and nixpkgs
    # ships uv-build 0.12.5, so without this the wheel build stops at "Unmet
    # dependencies". --replace-fail, so a changed pin fails loudly here rather
    # than silently leaving the cap in place.
    postPatch = ''
      substituteInPlace pyproject.toml \
        --replace-fail "uv_build>=0.8.14,<0.12.0" "uv-build"
    '';
  });

  # nixpkgs merged half of the mcp 1 -> 2 migration: `mcp` went 1.29 to 2.2 on
  # 2026-10-19, its companion fastmcp 3.4.7 -> 4.0.10 (nixpkgs#563493) is still
  # a draft, and everything left pinned below mcp 2 was flagged in the gap by
  # `meta.broken = versionAtLeast mcp.version "2"`. Two of those sit in this
  # closure: fastmcp-slim, reached through fastmcp, and posthog, reached
  # through chromadb for telemetry. nixpkgs kept the old release as `mcp_1` for
  # exactly this case, and overriding the *argument* recomputes the flag
  # instead of overriding meta, so each package keeps its own test suite as the
  # signal. mcp arrives through fastmcp-slim alone, so there is no second copy
  # to collide with -- posthog takes it as a check input only.
  #
  # Conditional, not unconditional, and that is the point: fastmcp 4 speaks mcp
  # 2, so once nixpkgs ships it the flag goes away and a hardcoded pin would
  # quietly feed mcp 1 to a package that needs 2. This reads the flag instead
  # and lifts itself. `mcp_1` is only forced inside the branch, so its eventual
  # removal from nixpkgs is a loud eval error here only while still needed.
  # See docs/claude-code.md; nixpkgs#563759 retires this file altogether.
  pinMcp1 = p:
    if p.meta.broken or false
    then p.override {mcp = pkgs.python3Packages.mcp_1;}
    else p;
  fastmcp-slim = pinMcp1 pkgs.python3Packages.fastmcp-slim;
  fastmcp = pkgs.python3Packages.fastmcp.override {inherit fastmcp-slim;};
in
  pkgs.python3Packages.buildPythonApplication rec {
    pname = "zotero-mcp-server";
    version = "0.9.1";
    pyproject = true;

    src = pkgs.fetchPypi {
      pname = "zotero_mcp_server";
      inherit version;
      hash = "sha256-tMstrPEZntmm/sK4xBWAuF8419rv6cOocEUxkcwKGNU=";
    };

    build-system = [pkgs.python3Packages.hatchling];

    # `pdf` in full, plus enough of `semantic` for ChromaDB's built-in ONNX
    # embedder. The unused hosted-model and reranker dependencies stay out.
    dependencies =
      [fastmcp pdf-inspector pyzotero]
      ++ (with pkgs.python3Packages; [
        bibtexparser
        chromadb
        ebooklib
        httpx
        markdownify
        pydantic
        pymupdf
        python-dotenv
        requests
        tiktoken
        unidecode
      ]);

    pythonImportsCheck = ["zotero_mcp"];
  }
