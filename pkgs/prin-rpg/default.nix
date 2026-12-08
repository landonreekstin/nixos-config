# ~/nixos-config/pkgs/prin-rpg/default.nix
#
# Principia RPG's online server (lando's game, http://192.168.1.76:3000/lando/prin-rpg; its docs/online.md): a tagged
# release built into one Godot pack (.pck), which needs no export templates, only the same Godot to run it on. The
# server is the whole game run headless as the host (`-- --server`); players run the Windows build of the same tag
# (made by the game's `make release`), and the server lets in only its own version.
#
# `src` and `version` come from modules/nixos/homelab/prin-rpg.nix, which fetches the tag from Forgejo's own copy of
# the repo on mini-server (no token needed there); `godot` is pkgs.unstable.godot_4, the gamedev setup's Godot.
{
  lib,
  stdenvNoCC,
  makeWrapper,
  godot,
  python3,
  src,
  version,
}:

stdenvNoCC.mkDerivation {
  pname = "prin-rpg";
  inherit version src;

  nativeBuildInputs = [ godot makeWrapper ];

  buildPhase = ''
    runHook preBuild
    # Godot writes its editor settings and import cache under these
    export HOME=$TMPDIR XDG_CONFIG_HOME=$TMPDIR/config XDG_DATA_HOME=$TMPDIR/data XDG_CACHE_HOME=$TMPDIR/cache
    grep -q 'config/version="${version}"' project.godot \
      || { echo "project.godot isn't version ${version}: is the tag right?"; exit 1; }
    godot --headless --path . --import
    mkdir -p build
    godot --headless --path . --export-pack "Linux" build/prin-rpg.pck
    test -s build/prin-rpg.pck
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 build/prin-rpg.pck $out/share/prin-rpg/prin-rpg.pck
    makeWrapper ${lib.getExe godot} $out/bin/prin-rpg-server \
      --add-flags "--headless --audio-driver Dummy --main-pack $out/share/prin-rpg/prin-rpg.pck -- --server"
    # accounts: prin-rpg-admin add <name> --ip 10.10.0.x --dir /var/lib/prin-rpg
    install -Dm755 tools/server_admin.py $out/libexec/prin-rpg/server_admin.py
    makeWrapper ${python3.interpreter} $out/bin/prin-rpg-admin \
      --add-flags "$out/libexec/prin-rpg/server_admin.py"
    runHook postInstall
  '';

  meta = {
    description = "Principia RPG's online server (headless Godot)";
    homepage = "http://192.168.1.76:3000/lando/prin-rpg";
    mainProgram = "prin-rpg-server";
    platforms = [ "x86_64-linux" ];
  };
}
