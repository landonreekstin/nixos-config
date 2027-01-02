# ~/nixos-config/pkgs/ha-entity-fallback/default.nix
# Entity Fallback, a third-party Home Assistant integration: several conversation agents
# behind one entity, tried in order. The voice assistant uses it for "gaming-pc's Ollama,
# else Google AI" (docs/voice-assistant.md). It runs inside Home Assistant with full access,
# so read the diff before bumping `version`.
{ buildHomeAssistantComponent, fetchFromGitHub, lib }:

buildHomeAssistantComponent rec {
  owner = "miguelangel-nubla";
  domain = "entity_fallback";
  version = "0.5.0";

  src = fetchFromGitHub {
    inherit owner;
    repo = "homeassistant-entity-fallback";
    rev = "ca45c0b24f204fd31b4af3b9bf3deb0d50507a1b"; # v0.5.0
    hash = "sha256-sK0CjphH+B3Sk5PEiyPNcRAl2/mwbPhZcOFStQ0dzOs=";
  };

  meta = {
    description = "Ordered failover between Home Assistant conversation, STT or TTS entities";
    homepage = "https://github.com/miguelangel-nubla/homeassistant-entity-fallback";
    license = lib.licenses.mit;
  };
}
