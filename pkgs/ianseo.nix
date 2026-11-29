{
  lib,
  stdenvNoCC,
  fetchzip,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "ianseo";
  version = "2025-02-10";

  src = fetchzip {
    url = "https://ianseo.net/Release/Ianseo_${lib.replaceStrings [ "-" ] [ "" ] finalAttrs.version}.zip";
    hash = "sha256-4zKNnShmSYFyr3K4CkEnoD9oZseaM6EglBMQfURHAas=";
    stripRoot = false;
  };

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share
    cp -r . $out/share/ianseo
    echo ${finalAttrs.version} > $out/share/ianseo/.nix-version
    runHook postInstall
  '';

  meta = {
    description = "Logiciel de gestion de compétitions de tir à l'arc";
    homepage = "https://www.ianseo.net";
    license = {
      fullName = "Functional Source License, Version 1.1, ALv2 Future License";
      spdxId = "FSL-1.1-ALv2";
      free = false;
      redistributable = true;
    };
    platforms = lib.platforms.all;
  };
})
