{
  description = "The Verified Market Simulator";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
      in
      {
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            (python314.withPackages (
              ps: with ps; [
                sortedcontainers
                pytest
                scipy 
                pandas
                matplotlib
              ]
            ))
            ruff
            basedpyright
            pre-commit
            ocaml
            dune_3
            opam
            ocamlformat
            ocamlPackages.ocaml-lsp
            ocamlPackages.findlib
            ocamlPackages.yojson
            ocamlPackages.js_of_ocaml
            ocamlPackages.js_of_ocaml-ppx
            coq
            coqPackages.stdlib
            coqPackages.coq-lsp
            coqPackages.vsrocq-language-server
            nodejs
            pkg-config
          ];

          shellHook = ''
            # When direnv triggers, quietly ensure the hooks are installed
            # using the .pre-commit-config.yaml file
            pre-commit install > /dev/null 2>&1
          '';
        };

      }
    );
}
