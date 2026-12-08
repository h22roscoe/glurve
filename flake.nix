{
  description = "glurve";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { nixpkgs, ... }:
    let
      systems = [ "aarch64-darwin" "x86_64-darwin" "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (s: f nixpkgs.legacyPackages.${s});
    in {
      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.gleam
            pkgs.beam27Packages.erlang
            pkgs.beam27Packages.rebar3
            # For the Playwright end-to-end tests in e2e/
            pkgs.nodejs_22
          ];
        };
      });
    };
}
