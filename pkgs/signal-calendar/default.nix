# ~/nixos-config/pkgs/signal-calendar/default.nix
# signal-calendar: proposes calendar events from Signal chats in Note to Self and adds
# them to Radicale on a 👍. Source is its own repo; modules/nixos/homelab/signal-calendar.nix
# runs it. To update: bump `rev` and `hash`, see docs/companion-repos.md#signal-calendar.
{ lib, python3Packages, fetchFromGitHub, localSrc ? null }:

python3Packages.buildPythonApplication {
  pname = "signal-calendar";
  version = "0.1.0";
  pyproject = true;

  src =
    if localSrc != null then localSrc
    else fetchFromGitHub {
      owner = "landonreekstin";
      repo = "signal-calendar";
      rev = "7e5d150c1f7d855d91383164fe7ab5ec66c996cf";
      hash = "sha256-qDCuQxpztYywDNKb5paPt6yl4tnmIzLnJVpk8i02CUk=";
    };

  build-system = [ python3Packages.setuptools ];
  dependencies = [ python3Packages.httpx ];

  checkPhase = ''
    runHook preCheck
    python -m unittest discover -s tests
    runHook postCheck
  '';

  meta = {
    description = "Propose calendar events from Signal chats; add them to CalDAV on a thumbs-up";
    mainProgram = "signal-calendar";
  };
}
