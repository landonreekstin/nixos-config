# Local LLM (Ollama + Open WebUI + opencode)

A private, offline LLM stack on **gaming-pc** (`customConfig.programs.localLlm`,
`modules/nixos/programs/local-llm.nix`):

| Piece | What it is | Unit |
|---|---|---|
| Ollama (CUDA) | runs the models, API on `127.0.0.1:11434` only | `ollama.service` |
| Open WebUI | ChatGPT-style web chat, history kept on gaming-pc | `open-webui.service` |
| opencode | terminal coding agent (like Claude Code), talks to Ollama | run `opencode` in a project |

Both services start at boot. An idle model leaves VRAM after `keepAlive` (5 min), so they
can stay running while you game. To free VRAM right away: `ollama stop <model>`.

## Reaching it

| From | Address |
|---|---|
| gaming-pc itself | `http://localhost:8080` |
| gaming-pc's roaming peer (10.10.0.2), lando's phone on its private tunnel (10.10.0.18) | `http://10.10.0.11:8080` (gaming-pc's `wg-nas` address) |
| Main LAN, the phone's everyday tunnel, restricted VPN peers, anything else | blocked |

This works the same way as [ComfyUI](comfyui.md#reaching-it): no `allowedTCPPorts`, just one
iptables accept per (`interfaces` × `allowedSources`) pair. Check with
`sudo iptables -S nixos-fw | grep 8080`. The first account you create in Open WebUI is
the admin. Later sign-ups wait for the admin to approve them.

`llm-status` shows the units, installed and loaded models, VRAM, and these URLs.

## Offline: what keeps prompts on the box

- **Ollama can only talk to localhost.** `IPAddressDeny=any` + `IPAddressAllow=localhost`
  is systemd's per-unit eBPF IP filter, so it covers everything the server spawns too.
- **Open WebUI can only talk to localhost and the allowed VPN clients**, and only the
  allowed VPN clients can reach it (`IPAddressAllow = localhost + allowedSources`).
- **Software told it's offline:** Open WebUI has `OFFLINE_MODE`, `HF_HUB_OFFLINE`, no OpenAI
  API, no web search, no community sharing, no update check, and its telemetry switches
  off. Document chat embeds through Ollama (`nomic-embed-text`), not a downloaded model.
- **opencode** gets only the `ollama` provider (`enabled_providers`), `share = "disabled"`,
  no autoupdate, no models.dev catalogue fetch, no LSP downloads, and no default plugins.

Check it: `systemctl show ollama open-webui -p IPAddressDeny -p IPAddressAllow`. A
plain `ollama pull` with the normal server running **must fail**.

**What isn't covered:** opencode's *tools* run as you. When the agent runs `curl` or `git
push`, those commands do reach the network, the same as with Claude Code. The prompts
and the model never leave the box. Open WebUI in a browser only gets what Open WebUI
serves it.

## Getting models: `llm-pull`

Nothing about models is in Nix or git. `llm-pull` stops the offline server and starts
`ollama-maintenance`, the same server with internet. It downloads the models, then swaps
back, even if you Ctrl+C. No chats go through it.

```bash
llm-pull qwen3:14b                                   # from the Ollama library
llm-pull hf.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF:Q4_K_M   # any GGUF on Hugging Face
llm-pull nomic-embed-text                            # needed for "chat with a document"
ollama list                                          # what's installed
ollama rm <model>                                    # delete one
```

Weights go in `/mnt/games/llm/ollama` (`modelsDir`), because `/` is nearly full.
After a pull, refresh Open WebUI and the model shows up in its picker.

### What fits (16 GB VRAM, 62 GB RAM)

Rough guide. A model bigger than VRAM still runs, but layers spill to the CPU and it's slower.

- **General chat:** an 8B–14B model at Q4/Q5 (e.g. `qwen3:14b`, `gemma3:12b`) fits in
  VRAM fully and runs fast. Around 24B at Q4 (e.g. `mistral-small`) fits too, but tightly.
- **Coding / agentic:** `qwen3-coder:30b` (a 30B MoE with only ~3B active). At Q4 it is ~19 GB,
  so a little spills to RAM, but MoE stays usable. That's the best fit for opencode here.
- Agents need a big context window. Ollama is set to 32k tokens for every model
  (`contextLength`, with flash attention and a q8 KV cache). If a model spills to RAM,
  lowering it frees VRAM. If an agent loses track of the task, raise it.

Set your expectations: local models of this size are far behind Claude on multi-step agentic
work. They're good for questions, explanations and single-file edits.

## opencode

List the models opencode should offer in `hosts/gaming-pc/apps.nix` (tags only, the
first one is the default), then rebuild:

```nix
localLlm.opencode.models = [ "qwen3-coder:30b" ];
```

Then run `opencode` inside a project. Sessions are stored in `~/.local/share/opencode`.
The config is `~/.config/opencode/opencode.json` (managed by home-manager).

opencode loads the `@ai-sdk/openai-compatible` provider package from npm the first time
it's used. That download is code, not your prompts.

## Where things live

| What | Where |
|---|---|
| model weights | `/mnt/games/llm/ollama` |
| Open WebUI chats, accounts, uploads | `/var/lib/open-webui` (a DynamicUser StateDirectory, so it's really `/var/lib/private/open-webui`) |
| opencode sessions | `~/.local/share/opencode` |
| `ollama run` CLI history | `~/.ollama/history` |

All of it is on gaming-pc's local disks, and none of it is in git.

## Building it

`ollama-cuda` isn't in the binary cache. The first rebuild compiles it, built only for
`cudaArches` (`sm_89`, the RTX 4070 Ti SUPER) to keep that short. Every nixpkgs bump that
changes ollama rebuilds it.
