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
        generate-schemas = pkgs.writeShellScriptBin "generate-schemas" ''
          set -e 

          PROJECT_ROOT=$(git rev-parse --show-toplevel)
          SCHEMA_FILE="$PROJECT_ROOT/src/binary_format/schema.fbs"
          OUT_DIR="$PROJECT_ROOT/src/binary_format/generated"
          STAMP_FILE="$OUT_DIR/.schema_stamp"

          # CONDITION 1: Has the build never run? (No stamp file exists)
          # CONDITION 2: Has the schema changed? (schema.fbs is newer than the stamp file)
          if [ ! -f "$STAMP_FILE" ] || [ "$SCHEMA_FILE" -nt "$STAMP_FILE" ]; then
            echo "Changes detected in schema.fbs. Running flatc..."
            
            # 1. Clean the old directory to prevent stale files from lingering
            rm -rf "$OUT_DIR"
            mkdir -p "$OUT_DIR"
            
            # 2. Run your compiler
            ${pkgs.flatbuffers}/bin/flatc --python \
              -o . \
              "$SCHEMA_FILE"
              

            # 3. Drop the stamp file to record the exact time of this successful build
            touch "$STAMP_FILE"
            
            echo "Python schema files generated successfully."
          fi
        '';
      in
      {
        devShells.default = pkgs.mkShell {
          buildInputs = with pkgs; [
            (python314.withPackages (
              ps: with ps; [
                sortedcontainers
                flatbuffers
                pytest
              ]
            ))
            ruff
            basedpyright
            pre-commit
            flatbuffers
            generate-schemas
            ocaml
            dune_3
            opam
            ocamlformat
            ocamlPackages.ocaml-lsp
            ocamlPackages.findlib
            ocamlPackages.yojson
            coq
            pkg-config
          ];

          shellHook = ''
            # When direnv triggers, quietly ensure the hooks are installed
            # using the .pre-commit-config.yaml file
            pre-commit install > /dev/null 2>&1
            generate-schemas
          '';

        };

      }
    );
}
