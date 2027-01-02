# Local LLM (Ollama + Open WebUI + opencode)

A private, offline LLM stack on **gaming-pc** (`customConfig.programs.localLlm`,
`modules/nixos/programs/local-llm.nix`):

| Piece | What it is | Unit |
|---|---|---|
| Ollama (CUDA) | runs the models, API on `127.0.0.1:11434` only | `ollama.service` |
| Open WebUI | ChatGPT-style web chat, history kept on gaming-pc | `open-webui.service` |
| opencode | terminal coding agent (like Claude Code), talks to Ollama, sandboxed | run `opencode` in a project |
| mcp-nixos | the same nixpkgs/NixOS/home-manager lookup MCP server Claude Code has, for opencode; HTTP on `127.0.0.1:8765` only | `mcp-nixos.service` |

Ollama starts at boot. **Open WebUI does not**: the chats live on an encrypted partition, so it
only runs while that is unlocked (see [Unlock first](#unlock-first-private-local)). An idle
model leaves VRAM after `keepAlive` (5 min), so Ollama can stay running while you game. To free VRAM right away: `ollama stop <model>`.

## Unlock first: `private-local`

Every prompt and reply (Open WebUI's accounts, chats, uploads and document embeddings, and
opencode's sessions and prompt history) is kept on **`private-local`**, a LUKS partition on
gaming-pc (`nvme0n1p5`, `customConfig.hardware.privateLocal`,
`modules/nixos/hardware/private-local.nix`). It is never unlocked at boot. It works like
`private-share`: the command asks for the partition's own passphrase, not your sudo password.

```bash
private-local       # unlock, mount at /mnt/private-local, start Open WebUI
private-local -s    # locked or unlocked?
private-local -u    # stop Open WebUI, unmount, lock
```

While it is locked, Open WebUI is stopped and `opencode` / `opencode-unsafe` refuse to start,
so nothing is ever written to an unencrypted disk. Quit opencode before `private-local -u`.
Desktop apps listed in `privateLocal.closeOnLock` (SimpleX, see [simplex.md](simplex.md)) are
quit for you; anything else still holding it makes the unmount refuse, and the command
lists what is still using it. Ollama keeps running either way, because it stores no prompts. `llm-status` shows whether the partition is
unlocked. Set by `localLlm.private.dir` in `hosts/gaming-pc/apps.nix`.

## Reaching it

| From | Address |
|---|---|
| gaming-pc itself | `http://localhost:8080` |
| gaming-pc's roaming peer (10.10.0.2), lando's phone on its private tunnel (10.10.0.18) | `http://10.10.0.11:8080` (gaming-pc's `wg-nas` address) |
| mini-server's Hermes agent (Ollama API only, not Open WebUI) | `http://10.10.0.11:11434`, arriving NATed as 10.10.0.1 (`localLlm.remoteClients`, see [hermes.md](hermes.md)) |
| Main LAN, the phone's everyday tunnel, restricted VPN peers, anything else | blocked |

This works the same way as [ComfyUI](comfyui.md#reaching-it): no `allowedTCPPorts`, just one
iptables accept per (`interfaces` × `allowedSources`) pair. Check with
`sudo iptables -S nixos-fw | grep 8080`. The first account you create in Open WebUI is
the admin. Later sign-ups wait for the admin to approve them.

`llm-status` shows the units, installed and loaded models, VRAM, and these URLs.

Home Assistant's [voice assistant](voice-assistant.md) on mini-server uses `gpt-oss:20b-64k` too, with
Hermes' context size, and lets go of the VRAM 5 minutes after the last question.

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

**What does leave the box: nix lookups.** opencode's `nixos` MCP server (`mcp-nixos.service`)
answers by querying search.nixos.org, NixHub and the NixOS wiki, so the search terms the model
sends it (package and option names) go out over the internet. Chats, files and prompts never
do. It runs outside the sandbox as its own `DynamicUser` service, bound to 127.0.0.1, and is
bridged in like Ollama, so the sandbox itself stays offline. Turn it off with
`localLlm.opencode.nixosMcp.enable = false`.

## Getting models: `llm-pull`

Nothing about models is in Nix or git. `llm-pull` stops the offline server and starts
`ollama-maintenance`, the same server with internet. It downloads the models, then swaps
back, even if you Ctrl+C. No chats go through it.

```bash
llm-pull gpt-oss:20b                                 # from the Ollama library
llm-pull hf.co/<org>/<repo>-GGUF:Q4_K_M              # any GGUF on Hugging Face
llm-pull nomic-embed-text                            # needed for "chat with a document"
ollama list                                          # what's installed
ollama rm <model>                                    # delete one
```

Weights go in `/mnt/games/llm/ollama` (`modelsDir`), because `/` is nearly full.
After a pull, refresh Open WebUI and the model shows up in its picker.

### What fits (16 GB VRAM, 62 GB RAM)

Checked against the Ollama library in December 2026. A model bigger than free VRAM still
runs, but layers spill to the CPU and it gets slower. MoE models (few active parameters)
cope with spilling much better than dense ones.

| Use | Model | Download | Notes |
|---|---|---|---|
| opencode / agentic coding | `gpt-oss:20b` | 14 GB | Reliable tool calls, fully on the GPU. **Installed, opencode's default.** |
| coding alternative | `devstral-small-2` | 15 GB | Agentic-coding model, 24B dense, right at the VRAM edge |
| general chat | `gemma4:26b` | 16–19 GB | MoE, 3.8B active, reads images. **Installed.** `gemma4:12b` (8 GB) fits fully |
| chat alternative | `qwen3.8:27b` | 18 GB | dense, so spilling costs more |
| strongest overall | `qwen4:35b-a3b` | 36 GB | MoE, 3B active, about half runs from RAM (~55 tok/s measured). The most capable. **Installed.** Needs Ollama 0.40.21+ |

- **Ollama version.** A model newer than the packaged Ollama fails to load with an "unknown
  architecture" error. Ollama comes from whichever is newer: `nixpkgs-unstable`, or the
  `nixpkgs-ollama` flake input (a pinned nixpkgs rev used only for this). If a new model
  needs a newer Ollama than both, bump that rev to a newer `nixos-unstable` commit and run
  `nix flake lock`.
- Close games and ComfyUI first. Whatever they hold in VRAM pushes models into RAM.
- Agents need a big context window. Ollama is set to 32k tokens for every model
  (`contextLength`, with flash attention and a q8 KV cache), which costs about 1–2 GB of
  VRAM on top of the download size. If a model spills to RAM, lowering it frees VRAM. If an
  agent loses track of the task, raise it.

Set your expectations: local models of this size are far behind Claude on multi-step agentic
work. They're good for questions, explanations and single-file edits.

## opencode

List the models opencode should offer in `hosts/gaming-pc/apps.nix` (tags only, the
first one is the default), then rebuild:

```nix
localLlm.opencode.models = [ "gpt-oss:20b" "qwen4:35b-a3b" "gemma4:26b" ];
```

Sessions are stored in `~/.local/share/opencode`, a symlink into the encrypted partition (see
[Where things live](#where-things-live)). The config is
`~/.config/opencode/opencode.json` (managed by home-manager). The provider package
(`@ai-sdk/openai-compatible`) was downloaded from npm once into
`~/.config/opencode/node_modules`. If that folder is ever wiped, run `opencode --net` once to
fetch it again.

`opencode mcp list` should show `nixos` connected. It is configured as a `remote` MCP server
(`mcp.nixos` in `opencode.json`), not a stdio one, because a child process inside the
sandbox would have no network.

### The sandbox

A local model makes more mistakes than Claude, so **`opencode` runs inside a bubblewrap
sandbox** (`opencode.sandbox`, on by default):

| Inside | Not inside |
|---|---|
| the project: the git top level of where you start it (or that folder), read-write | the rest of `$HOME`: `~/.ssh`, other projects |
| `~/nixos-config`, read-only (`opencode.readOnlyPaths`), so it knows how this machine is set up. Started *inside* it, it is the project and read-write. | |
| `/nix/store`, `/etc`, `/run/current-system`, read-only, plus the nix daemon socket | `/run/user`: no ssh-agent, D-Bus or Wayland |
| opencode's own config, state and cache dirs, and `~/.gitconfig` (read-only) | the network: only Ollama gets in (`--net` lifts this) |

It refuses to start in `$HOME` itself or a folder above it. It also **asks before every
file edit and every shell command**, except read-only ones like `ls`, `cat`, `grep`,
`git status/diff/log` (`opencode.allowedCommands`). Web fetches and paths outside the
project are denied.

```bash
cd ~/projects/thing && opencode      # sandboxed, offline (Ollama only)
opencode --net                       # sandboxed, with internet (npm install, docs)
opencode-unsafe                      # no sandbox at all
```

- **Toolchains:** enter the project's dev shell first (`nix develop`, then `opencode`).
  The sandbox inherits its PATH, and the store paths are visible. Running `nix develop`
  *inside* works only for inputs already in the store, unless you use `--net`.
- **Undo:** git is the safety net. Commit before a session, and opencode's `/undo` reverts its
  last change. The agent can't push (no keys, no network), so your remote stays a clean copy.
  Its own git commands can still rewrite the project's `.git`.
- **What it doesn't stop:** this guards against mistakes, not against a hostile agent. The
  nix daemon can still fetch from the internet on its behalf, and anything inside the
  project is fair game.

## Where things live

| What | Where |
|---|---|
| model weights | `/mnt/games/llm/ollama` |
| Open WebUI chats, accounts, uploads | `/mnt/private-local/llm/open-webui` (owned by the `open-webui` system user) |
| opencode sessions, logs | `/mnt/private-local/llm/opencode/share`, linked from `~/.local/share/opencode` |
| opencode prompt state | `/mnt/private-local/llm/opencode/state`, linked from `~/.local/state/opencode` |
| `ollama run` CLI history | none: `OLLAMA_NOHISTORY=1` |

All of it is on gaming-pc's own disks, and none of it is in git. Only the weights are on an
unencrypted disk.

## Building it

`ollama-cuda` isn't in the binary cache. The first rebuild compiles it, built only for
`cudaArches` (`sm_89`, the RTX 4070 Ti SUPER) to keep that short. Every nixpkgs-unstable bump that
changes ollama rebuilds it.
