{ lib
, stdenvNoCC
, fetchurl
, autoPatchelfHook
, stdenv
}:

let
  version = "1.5.0";

  # Linux takes the static musl build where upstream has one; aarch64-linux only
  # gets a glibc build, which NixOS cannot start until its loader is patched.
  assets = {
    x86_64-linux = {
      target = "x86_64-unknown-linux-musl";
      hash = "sha256-DwH3IKLlq+SrOyRB1tnXpDLlzegTTA2L8jmmbuNPy8M=";
    };
    aarch64-linux = {
      target = "aarch64-unknown-linux-gnu";
      hash = "sha256-gd0lBNTtV52SZPt7seZuzjZDhWMcNHh4VuUH1tVDkzo=";
    };
    x86_64-darwin = {
      target = "x86_64-apple-darwin";
      hash = "sha256-jTOEEMD0AofNNvriMYwG+ist32gZfEYX+uihc18FdcU=";
    };
    aarch64-darwin = {
      target = "aarch64-apple-darwin";
      hash = "sha256-1k/awzBS9GQwtmIr8Hq34WO1YqY8cVgR0CXotF+siHM=";
    };
  };

  inherit (stdenvNoCC.hostPlatform) system;
  asset = assets.${system} or (throw "rustxng: no release binary for ${system}");
  isGlibcBuild = lib.hasSuffix "-linux-gnu" asset.target;
in
stdenvNoCC.mkDerivation {
  pname = "rustxng";
  inherit version;

  src = fetchurl {
    url = "https://github.com/RustXNG/RustXNG/releases/download/v${version}/rustxng-v${version}-${asset.target}";
    inherit (asset) hash;
  };

  dontUnpack = true;

  nativeBuildInputs = lib.optional isGlibcBuild autoPatchelfHook;
  buildInputs = lib.optional isGlibcBuild stdenv.cc.cc.lib;

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/rustxng"
    runHook postInstall
  '';

  # A pinned binary that cannot start would otherwise only show up as a failed
  # MCP server inside pi.
  doInstallCheck = stdenvNoCC.buildPlatform.canExecute stdenvNoCC.hostPlatform;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/rustxng" --version
    runHook postInstallCheck
  '';

  meta = {
    description = "Metasearch and web page extraction server with an MCP mode";
    homepage = "https://github.com/RustXNG/RustXNG";
    mainProgram = "rustxng";
    license = lib.licenses.agpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = lib.attrNames assets;
  };
}
