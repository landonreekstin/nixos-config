"""Names to listen for, asked from a local service before each transcription (wyoming.nix)."""
import json
import os
import urllib.request


def with_names(prompt):
    """The prompt plus the names. Without an answer in half a second: just the prompt."""
    try:
        request = urllib.request.Request(os.environ["NAMES_URL"], b"{}", {"Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=0.5) as answer:
            names = json.load(answer)["names"]
    except Exception:  # noqa: BLE001 - hints are optional, hearing him is not
        return prompt
    return f"{prompt or ''} Contacts: {', '.join(names)}.".strip() if names else prompt
