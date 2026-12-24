{ lib, stdenv, fetchurl, autoPatchelfHook, openssl, cudaPackages_12_8 }:

# PrismML's prebuilt release rather than their flake: a CUDA compile takes long
# and no binary cache has this fork.
stdenv.mkDerivation (finalAttrs: {
  pname = "llama-cpp-prism";
  version = "b12389-d9963a7";

  src = fetchurl {
    url = "https://github.com/PrismML-Eng/llama.cpp/releases/download/prism-${finalAttrs.version}/llama-prism-${finalAttrs.version}-bin-linux-cuda-12.8-x64.tar.gz";
    hash = "sha256-W2kQwB2qLQ7As15T5RKr2BMrrocjLZAzGVQV3kC7cn0=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [
    stdenv.cc.cc.lib
    openssl
    cudaPackages_12_8.cuda_cudart
    cudaPackages_12_8.libcublas
  ];
  # Belongs to the GPU driver, so only the host can supply it.
  autoPatchelfIgnoreMissingDeps = [ "libcuda.so.1" ];

  # The libraries sit in bin/ because ggml looks for its CUDA and CPU backends
  # beside the executable, not on the library path.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin
    cp -P llama-server *.so* $out/bin
    runHook postInstall
  '';

  meta = {
    description = "PrismML's llama.cpp fork, with CUDA kernels for its PTQ1_0 ternary format";
    homepage = "https://github.com/PrismML-Eng/llama.cpp";
    license = lib.licenses.mit;
    mainProgram = "llama-server";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
