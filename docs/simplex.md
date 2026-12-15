# SimpleX Chat

`customConfig.programs.simplex` (`modules/nixos/programs/simplex.nix`) installs the SimpleX
Chat desktop app. On **gaming-pc** and **blaney-pc** everything it stores lives on the
encrypted `private-local` partition (`modules/nixos/hardware/private-local.nix`, the same one
the local LLM keeps its chats on, see [local-llm.md](local-llm.md)):

| SimpleX path | Lives at |
|---|---|
| `~/.local/share/simplex` (database, keys, received files) | `/mnt/private-local/simplex/data` (home-manager symlink) |
| `~/.config/simplex` (app settings) | `/mnt/private-local/simplex/config` (home-manager symlink) |
| `/tmp/simplex` (database exports, scratch) | `/mnt/private-local/simplex/tmp` (`-Djava.io.tmpdir` via `JAVA_TOOL_OPTIONS`) |

SimpleX chooses these itself from `XDG_DATA_HOME`, `XDG_CONFIG_HOME` and `java.io.tmpdir`.
The module uses symlinks for the first two rather than overriding the XDG variables, because
those variables would also reach the browser and anything else SimpleX opens.

## The guard

`bin/simplex-chat-desktop` in the installed package is a guard script, and the `.desktop`
entry runs it by name, so the app menu goes through it too. While
`/mnt/private-local` is **not** mounted:

- **From a terminal:** it prints that the partition is locked and to run `private-local`, then exits.
- **From the app menu:**
  - partition device missing (blaney-pc's USB stick unplugged, or not set up yet): an error
    dialog saying to plug it in;
  - otherwise a "Unlock it now?" dialog. **Unlock** opens the terminal role running
    `private-local -n` (unlock without opening the file manager), and SimpleX starts once the
    partition is mounted. **Cancel**, or a failed unlock, starts nothing.

Nothing can be written to the unencrypted disk while it is locked: the symlinks point into
`/mnt/private-local`, which only exists while it is mounted, and `/mnt` is root-owned.

**Locking while SimpleX runs:** `private-local -u` refuses and lists SimpleX as holding the
mount. Quit SimpleX (also from its tray icon, if it's minimised there), then lock.

## blaney-pc

`privateLocal.enable` is on, but his private partition is a USB stick that blaney-todo
runbook 16 (`docs/runbooks/blaney/16-local-ai.md`, Part 2) sets up. Until then SimpleX only
shows the "plug in your private drive" message. Runbook 16, Part 3 checks SimpleX on the real
stick.
