{
  description = "Circle nearby-alert push service";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  outputs = { self, nixpkgs }:
    let
      systems = [ "aarch64-darwin" "x86_64-darwin" ];
      eachSystem = nixpkgs.lib.genAttrs systems;
    in {
      packages = eachSystem (system:
        let pkgs = import nixpkgs { inherit system; };
        in rec {
          # Swift 6 from this flake's own nixpkgs; consumers need not follow it.
          circle-push = pkgs.callPackage ./nix/push-package.nix { };
          default = circle-push;
        });
      darwinModules.default = import ./nix/darwin-module.nix self;
      apps = eachSystem (system: {
        default = { type = "app"; program = "${self.packages.${system}.circle-push}/bin/circle-push"; };
      });
    };
}
