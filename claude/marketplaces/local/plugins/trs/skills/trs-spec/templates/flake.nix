{
  description = "trs, pinned by flake.lock";

  # 版の固定は flake.lock が担う。trs の更新は `nix flake update trs` を PR にして人がレビューする。
  inputs.trs.url = "github:LITl-l/trs";
  inputs.nixpkgs.follows = "trs/nixpkgs";

  outputs = { self, nixpkgs, trs }:
    let
      forAll = f: nixpkgs.lib.genAttrs (builtins.attrNames trs.packages)
        (system: f nixpkgs.legacyPackages.${system} system);
    in
    {
      devShells = forAll (pkgs: system: {
        default = pkgs.mkShell { packages = [ trs.packages.${system}.default ]; };
        # trs と universalmutator (ミューテーションテストの job 用)
        mutation = trs.devShells.${system}.mutation;
      });
    };
}
