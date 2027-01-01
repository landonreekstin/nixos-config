#!/usr/bin/env bash

# =============================================================================
# NixOS Remote Deployer (v2 — nixos-anywhere, post-quantum sops keys)
# =============================================================================
# Runs on the ADMIN machine (gaming-pc). Deploys NixOS to a target over SSH.
# The target must be running a live Linux environment with SSH enabled as root.
# Use the custom installer ISO from this flake for the easiest setup:
#   nix build .#nixosConfigurations.installer.config.system.build.isoImage
#
# What it does, in order:
#   1. Generates the host's SSH host key and its post-quantum sops age key
#      (`age-keygen -pq`, the same kind modules/nixos/sops.nix makes), both shipped to
#      the target with --extra-files so secrets decrypt on the very first boot.
#   2. Adds the host's key to the right .sops.yaml: ~/nixos-private for hosts with
#      customConfig.private.checkout set, this repo's otherwise (blaney-pc, atl-mini-pc).
#      The anchor and a creation rule for secrets/<host>.yaml are added if missing;
#      --common also makes it a recipient of secrets/common.yaml (private repo only).
#   3. Sets the login/sudo password hashes (sopsPassword hosts), re-encrypts every
#      secrets file to the new recipients, and checks the new key decrypts its file.
#   4. Private hosts: commits the private repo LOCALLY (the install reads it from git).
#   5. Installs with nixos-anywhere (wipes the disk), capturing the hardware config.
#   6. Commits the hardware config (+ public sops files) here, then pushes both repos
#      only with --push or a "y" at the prompt. A failed install never pushes: undo
#      with the `git reset` it prints.
#
# Prerequisites:
#   - Admin age key at ~/.config/sops/age/keys.txt (or $SOPS_AGE_KEY_FILE)
#   - Private hosts: a clean checkout of lando/nixos-private at ~/nixos-private
#     (or $PRIVATE_CHECKOUT)
#   - Target accessible via SSH on the provided IP
#
# Usage:
#   ./scripts/deploy-host.sh [--common] [--push] [--dry-run] <hostname> <target-ip> [ssh-port]
#     --common   also add the host to secrets/common.yaml's recipients
#     --push     push both repos after a successful install without asking
#     --dry-run  do steps 1–3 on a temporary copy of the sops files, show the diff,
#                and stop: nothing is committed, nothing is installed (no target needed)
# =============================================================================
set -euo pipefail

CONFIG_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

COMMON=0 PUSH=0 DRY_RUN=0
ARGS=()
for a in "$@"; do
    case "$a" in
        --common)  COMMON=1 ;;
        --push)    PUSH=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help) ARGS=(); break ;;
        -*)        echo "Unknown option: $a" >&2; exit 1 ;;
        *)         ARGS+=("$a") ;;
    esac
done
HOST_NAME="${ARGS[0]:-}"
TARGET_IP="${ARGS[1]:-}"
SSH_PORT="${ARGS[2]:-22}"

if [[ -z "$HOST_NAME" || ( -z "$TARGET_IP" && $DRY_RUN -eq 0 ) ]]; then
    echo "Usage: $0 [--common] [--push] [--dry-run] <hostname> <target-ip> [ssh-port]"
    echo ""
    echo "Examples:"
    echo "  $0 mini-server 192.168.100.103"
    echo "  $0 --common new-laptop 192.168.1.55"
    echo "  $0 aj-laptop 10.10.0.5 22          # via WireGuard"
    echo "  $0 --dry-run --common new-laptop   # preview the sops changes only"
    exit 1
fi

# --- Bootstrap required tools ---
_MISSING=()
command -v sops       &>/dev/null || _MISSING+=(nixpkgs#sops)
command -v age-keygen &>/dev/null || _MISSING+=(nixpkgs#age)
command -v openssl    &>/dev/null || _MISSING+=(nixpkgs#openssl)
command -v rsync      &>/dev/null || _MISSING+=(nixpkgs#rsync)
if [[ ${#_MISSING[@]} -gt 0 && -z "${_TOOLS_LOADED:-}" ]]; then
    echo "Loading missing tools: ${_MISSING[*]}"
    export _TOOLS_LOADED=1
    exec nix shell --extra-experimental-features "nix-command flakes" \
        "${_MISSING[@]}" --command "$0" "$@"
fi

export SOPS_AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
PRIVATE_CHECKOUT="${PRIVATE_CHECKOUT:-$HOME/nixos-private}"

TMP_DIRS=()
cleanup() { [[ ${#TMP_DIRS[@]} -eq 0 ]] || rm -rf "${TMP_DIRS[@]}"; }
trap cleanup EXIT
mktmp() { local d; d=$(mktemp -d); TMP_DIRS+=("$d"); echo "$d"; }

_nix_eval() {
    nix --extra-experimental-features "nix-command flakes" eval --impure "$@" 2>/dev/null
}

# --- Pre-flight checks ---
echo "--- Pre-flight checks ---"
[[ -f "$CONFIG_ROOT/hosts/$HOST_NAME/default.nix" ]] || \
    { echo "❌ No host config: hosts/$HOST_NAME/default.nix"; exit 1; }
[[ -f "$SOPS_AGE_KEY_FILE" ]] || \
    { echo "❌ Admin age key not found at $SOPS_AGE_KEY_FILE"; exit 1; }

# Where this host's secrets live: the private repo when it has a checkout configured.
HOST_CHECKOUT=$(_nix_eval --raw "$CONFIG_ROOT#nixosConfigurations.${HOST_NAME}.config.customConfig.private.checkout" \
    --apply 'x: if x == null then "" else x') || \
    { echo "❌ Could not evaluate nixosConfigurations.$HOST_NAME (run the eval by hand to see why)"; exit 1; }
if [[ -n "$HOST_CHECKOUT" ]]; then
    MODE=private
    SOPS_ROOT="$PRIVATE_CHECKOUT"
    [[ -f "$SOPS_ROOT/.sops.yaml" ]] || \
        { echo "❌ Private repo not found at $SOPS_ROOT (set PRIVATE_CHECKOUT)"; exit 1; }
    if [[ $DRY_RUN -eq 0 && -n "$(git -C "$SOPS_ROOT" status --porcelain)" ]]; then
        echo "❌ $SOPS_ROOT has uncommitted changes. Commit or stash them first, so this"
        echo "   script's commit holds only the new host key."
        exit 1
    fi
else
    MODE=public
    SOPS_ROOT="$CONFIG_ROOT"
    [[ $COMMON -eq 0 ]] || \
        { echo "❌ --common: public-repo hosts have no common.yaml (it is in the private repo)"; exit 1; }
fi
grep -qE '^\s+-\s+&lando\s' "$SOPS_ROOT/.sops.yaml" || \
    { echo "❌ No &lando anchor in $SOPS_ROOT/.sops.yaml"; exit 1; }
echo "   secrets repo:  $MODE ($SOPS_ROOT)"
echo "✅ Pre-flight checks passed."

# The sops files are edited in WORK_ROOT: the real repo, or a throwaway copy for --dry-run.
if [[ $DRY_RUN -eq 1 ]]; then
    WORK_ROOT=$(mktmp)
    cp "$SOPS_ROOT/.sops.yaml" "$WORK_ROOT/"
    mkdir -p "$WORK_ROOT/secrets"
    cp "$SOPS_ROOT"/secrets/*.yaml "$WORK_ROOT/secrets/" 2>/dev/null || true
    echo "ℹ️  Dry run: working on a copy in $WORK_ROOT"
else
    WORK_ROOT="$SOPS_ROOT"
fi
SOPS_YAML="$WORK_ROOT/.sops.yaml"
SECRETS_FILE="$WORK_ROOT/secrets/$HOST_NAME.yaml"

# --- Temp dir for files injected into the target filesystem ---
EXTRA_FILES=$(mktmp)
mkdir -p "$EXTRA_FILES/etc/ssh" "$EXTRA_FILES/var/lib/sops-nix"

# --- Step 1: SSH host key + post-quantum sops age key ---
echo ""
echo "--- Generating host keys ---"
ssh-keygen -t ed25519 -f "$EXTRA_FILES/etc/ssh/ssh_host_ed25519_key" \
    -N "" -C "root@${HOST_NAME}" -q
chmod 600 "$EXTRA_FILES/etc/ssh/ssh_host_ed25519_key"
chmod 644 "$EXTRA_FILES/etc/ssh/ssh_host_ed25519_key.pub"

HOST_KEY_FILE="$EXTRA_FILES/var/lib/sops-nix/key.txt"
(umask 077 && age-keygen -pq -o "$HOST_KEY_FILE" 2>/dev/null)
chmod 0400 "$HOST_KEY_FILE"
age-keygen -y "$HOST_KEY_FILE" > "$EXTRA_FILES/var/lib/sops-nix/key.pub"
chmod 0444 "$EXTRA_FILES/var/lib/sops-nix/key.pub"
HOST_AGE_KEY=$(cat "$EXTRA_FILES/var/lib/sops-nix/key.pub")
[[ "$HOST_AGE_KEY" == age1pq1* ]] || \
    { echo "❌ age-keygen did not produce a post-quantum key (age1pq1…): is age too old?"; exit 1; }
echo "✅ SSH host key and post-quantum age key ready (${HOST_AGE_KEY:0:24}…)."

# --- Step 2: Recipients in .sops.yaml ---
echo ""
echo "--- Updating .sops.yaml ---"
ANCHOR_RE="^[[:space:]]*-[[:space:]]+&${HOST_NAME}[[:space:]]"
if grep -qE "$ANCHOR_RE" "$SOPS_YAML"; then
    # Re-deploy (or an age1PLACEHOLDER_ line): the old key is replaced, and the
    # re-encryption below drops it from every file.
    sed -i -E "s|${ANCHOR_RE}.*|  - \&${HOST_NAME} ${HOST_AGE_KEY}|" "$SOPS_YAML"
    echo "✅ Replaced the key of &$HOST_NAME."
else
    # New anchor after the last one in `keys:`.
    last=$(awk '/^creation_rules:/ { exit } /^[[:space:]]*-[[:space:]]+&/ { n = NR } END { print n + 0 }' "$SOPS_YAML")
    [[ "$last" -gt 0 ]] || { echo "❌ No keys: list found in $SOPS_YAML"; exit 1; }
    sed -i "${last}a\\  - \&${HOST_NAME} ${HOST_AGE_KEY}" "$SOPS_YAML"
    echo "✅ Added anchor &$HOST_NAME."
fi

if grep -qE "path_regex:[[:space:]]*secrets/${HOST_NAME}[^-a-z0-9]" "$SOPS_YAML"; then
    echo "ℹ️  A creation rule for secrets/$HOST_NAME.yaml already exists."
else
    printf '  - path_regex: secrets/%s\\.yaml$\n    key_groups: [ { age: [*%s, *lando] } ]\n' \
        "$HOST_NAME" "$HOST_NAME" >> "$SOPS_YAML"
    echo "✅ Added creation rule for secrets/$HOST_NAME.yaml."
fi

if [[ $COMMON -eq 1 ]]; then
    # The key_groups line right after the common.yaml rule: append *<host> if missing.
    if ! grep -qE 'path_regex:[[:space:]]*secrets/common' "$SOPS_YAML"; then
        echo "❌ --common: no creation rule for secrets/common.yaml"; exit 1
    fi
    awk -v h="$HOST_NAME" '
        /path_regex:[[:space:]]*secrets\/common/ { want = 1; print; next }
        want && /key_groups:/ {
            if ($0 !~ ("\\*" h "[],[:space:]]")) sub(/\][[:space:]]*\}[[:space:]]*\][[:space:]]*$/, ", *" h "] } ]")
            want = 0
        }
        { print }' "$SOPS_YAML" > "$SOPS_YAML.new" && mv "$SOPS_YAML.new" "$SOPS_YAML"
    grep -A1 -E 'path_regex:[[:space:]]*secrets/common' "$SOPS_YAML" | grep -q "\*${HOST_NAME}[],[:space:]]" || \
        { echo "❌ --common: could not add *$HOST_NAME to the common.yaml rule; edit it by hand"; exit 1; }
    echo "✅ $HOST_NAME is a recipient of secrets/common.yaml."
fi

# --- Step 3: Passwords, re-encryption, decrypt check ---
echo ""
echo "--- Reading host config ---"
SOPS_PASSWORD_ENABLED=$(_nix_eval "$CONFIG_ROOT#nixosConfigurations.${HOST_NAME}.config.customConfig.user.sopsPassword" || echo false)
SUDO_PASSWORD_ENABLED=$(_nix_eval "$CONFIG_ROOT#nixosConfigurations.${HOST_NAME}.config.customConfig.user.sudoPassword" || echo false)
HOST_USER=$(_nix_eval --raw "$CONFIG_ROOT#nixosConfigurations.${HOST_NAME}.config.customConfig.user.name" || echo "")
echo "   user:          $HOST_USER"
echo "   sopsPassword:  $SOPS_PASSWORD_ENABLED"
echo "   sudoPassword:  $SUDO_PASSWORD_ENABLED"

# sops finds .sops.yaml from the working directory, and the rules match relative paths.
cd "$WORK_ROOT"

ask_password() { # <prompt>  → prints a SHA-512 crypt hash
    local pw confirm
    echo "🔑 $1" >&2
    while true; do
        read -rs -p "   Enter: " pw; echo >&2
        read -rs -p "   Confirm: " confirm; echo >&2
        [[ "$pw" == "$confirm" ]] && break
        echo "❌ Mismatch — try again." >&2
    done
    openssl passwd -6 "$pw"
}
set_field() { # <file> <key> <value>
    if grep -q "^$2:" "$1"; then sed -i "s|^$2:.*|$2: \"$3\"|" "$1"
    else printf '%s: "%s"\n' "$2" "$3" >> "$1"; fi
}

if [[ "$SOPS_PASSWORD_ENABLED" == "true" && $DRY_RUN -eq 0 ]]; then
    echo ""
    PASSWORD_HASH=$(ask_password "LOGIN password for '$HOST_USER':")
    if [[ "$SUDO_PASSWORD_ENABLED" == "true" ]]; then
        ROOT_HASH=$(ask_password "SUDO/ROOT password for '$HOST_USER' (separate from login):")
    fi
    PLAINTEXT=$(mktmp)/secrets.yaml
    if [[ -f "$SECRETS_FILE" ]]; then
        sops decrypt "secrets/$HOST_NAME.yaml" > "$PLAINTEXT"
    else
        : > "$PLAINTEXT"
    fi
    set_field "$PLAINTEXT" user-password-hash "$PASSWORD_HASH"
    if [[ "$SUDO_PASSWORD_ENABLED" == "true" ]]; then
        set_field "$PLAINTEXT" root-password-hash "$ROOT_HASH"
    fi
    cp "$PLAINTEXT" "secrets/$HOST_NAME.yaml"
    sops encrypt -i "secrets/$HOST_NAME.yaml"
    echo "✅ Password hashes written to secrets/$HOST_NAME.yaml."
elif [[ "$SOPS_PASSWORD_ENABLED" == "true" ]]; then
    echo "ℹ️  Dry run: skipping the password prompts."
else
    echo "⚠️  sopsPassword = false for '$HOST_NAME'. After install, set the password:"
    echo "   ssh root@${TARGET_IP:-<target>} 'passwd $HOST_USER'"
fi

echo ""
echo "--- Re-encrypting secrets to the new recipients ---"
# updatekeys leaves a file alone when its recipients did not change. It needs the admin
# key to decrypt, so a file lando cannot read stops the deploy here, before any wipe.
# Every file whose recipients changed is one the host is now a recipient of, so each gets
# the decrypt check below, along with the host's own file.
CHECK_FILES=()
[[ -f "$SECRETS_FILE" ]] && CHECK_FILES+=("secrets/$HOST_NAME.yaml")
BEFORE=$(mktmp)
for f in secrets/*.yaml; do
    [[ -e "$f" ]] || continue
    cp "$f" "$BEFORE/x.yaml"
    out=$(sops updatekeys -y "$f" 2>&1) || { echo "❌ sops updatekeys $f failed:"; echo "$out"; exit 1; }
    if cmp -s "$f" "$BEFORE/x.yaml"; then
        echo "   unchanged  $f"
    else
        echo "   updated    $f"
        [[ "$f" == "secrets/$HOST_NAME.yaml" ]] || CHECK_FILES+=("$f")
    fi
done

# The check that matters: the key we ship can read every file it is meant to.
for f in "${CHECK_FILES[@]}"; do
    SOPS_AGE_KEY_FILE="$HOST_KEY_FILE" sops decrypt "$f" > /dev/null || \
        { echo "❌ The new host key cannot decrypt $f. Nothing installed."; exit 1; }
    echo "✅ New host key decrypts $f."
done
if [[ ${#CHECK_FILES[@]} -eq 0 ]]; then
    echo "⚠️  No secrets/$HOST_NAME.yaml: fine only if the host uses no sops secrets."
fi

if [[ $DRY_RUN -eq 1 ]]; then
    echo ""
    echo "--- Dry run: .sops.yaml changes (keys shortened) ---"
    diff -u "$SOPS_ROOT/.sops.yaml" "$SOPS_YAML" | sed -E 's/(age1pq1[a-z0-9]{16})[a-z0-9]+/\1…/g' || true
    echo ""
    echo "--- Dry run: re-encrypted files ---"
    for f in secrets/*.yaml; do
        if [[ ! -e "$SOPS_ROOT/$f" ]]; then echo "   new       $f"
        elif ! cmp -s "$f" "$SOPS_ROOT/$f"; then echo "   changed   $f"; fi
    done
    echo ""
    echo "✅ Dry run done. Nothing was committed or installed; the copy is deleted on exit."
    exit 0
fi

# --- Step 4: Commit the private repo locally (the install reads it from git) ---
PRIVATE_COMMIT=""
if [[ "$MODE" == private ]]; then
    git -C "$SOPS_ROOT" add .sops.yaml secrets
    git -C "$SOPS_ROOT" commit -q -m "feat($HOST_NAME): host age key for deploy"
    PRIVATE_COMMIT=$(git -C "$SOPS_ROOT" rev-parse --short HEAD)
    echo "✅ Committed to $SOPS_ROOT ($PRIVATE_COMMIT), not pushed."
else
    git -C "$CONFIG_ROOT" add .sops.yaml secrets
fi

undo_hint() {
    echo ""
    echo "❌ Not installed. Nothing was pushed. To undo the key change:"
    if [[ "$MODE" == private ]]; then
        echo "   git -C $SOPS_ROOT reset --hard HEAD~1     # drops $PRIVATE_COMMIT"
    else
        echo "   git -C $CONFIG_ROOT restore --staged --worktree .sops.yaml secrets"
    fi
    echo "   (or just re-run this script: it replaces the key again)"
}

# --- Step 5: Deploy via nixos-anywhere ---
# nixos-anywhere has no --override-input, so it installs from a copy of this repo whose
# private-stub/ holds the private repo's committed tree: the same content `rebuild` gets
# from `--override-input private git+file://…`. (Overriding the lock instead does not
# work: nix resolves the relative `path:./private-stub` input itself and ignores it.)
FLAKE_DIR=$(mktmp)
rsync -a --exclude .git --exclude result "$CONFIG_ROOT"/ "$FLAKE_DIR"/
if [[ "$MODE" == private ]]; then
    rm -rf "$FLAKE_DIR/private-stub" && mkdir "$FLAKE_DIR/private-stub"
    git -C "$SOPS_ROOT" archive HEAD | tar -x -C "$FLAKE_DIR/private-stub"
fi
HW_CONFIG_REL="hosts/$HOST_NAME/hardware-configuration.nix"

echo ""
echo "--- Deploying $HOST_NAME → $TARGET_IP:$SSH_PORT ---"
echo "    This will WIPE and repartition the target disk."
read -p "    ARE YOU SURE? (y/N) " -n 1 -r; echo
[[ "$REPLY" =~ ^[Yy]$ ]] || { echo "Aborted."; undo_hint; exit 1; }
echo ""

if [[ -n "${_DEPLOY_TEST_SKIP_INSTALL:-}" ]]; then
    # Test hook: exercise the commit/push steps without a target.
    echo "ℹ️  _DEPLOY_TEST_SKIP_INSTALL set: not running nixos-anywhere."
    echo "{ }" > "$FLAKE_DIR/$HW_CONFIG_REL"
elif ! nix run --extra-experimental-features "nix-command flakes" \
    github:nix-community/nixos-anywhere -- \
    --flake "path:$FLAKE_DIR#$HOST_NAME" \
    --extra-files "$EXTRA_FILES" \
    --generate-hardware-config nixos-generate-config "$FLAKE_DIR/$HW_CONFIG_REL" \
    -p "$SSH_PORT" \
    root@"$TARGET_IP"; then
    undo_hint; exit 1
fi
cp "$FLAKE_DIR/$HW_CONFIG_REL" "$CONFIG_ROOT/$HW_CONFIG_REL"
echo ""
echo "✅ $HOST_NAME deployed successfully and is rebooting."

# --- Step 6: Commit here, then push both ---
COMMIT_PATHS=("$HW_CONFIG_REL")
[[ "$MODE" == public ]] && COMMIT_PATHS+=(.sops.yaml secrets)
git -C "$CONFIG_ROOT" add "${COMMIT_PATHS[@]}"
if git -C "$CONFIG_ROOT" diff --cached --quiet -- "${COMMIT_PATHS[@]}"; then
    echo "ℹ️  Nothing new to commit in $CONFIG_ROOT."
else
    msg="feat($HOST_NAME): deploy, hardware config"
    [[ "$MODE" == public ]] && msg="$msg and age key"
    git -C "$CONFIG_ROOT" commit -q -m "$msg" -- "${COMMIT_PATHS[@]}"
    echo "✅ Committed to $CONFIG_ROOT ($(git -C "$CONFIG_ROOT" rev-parse --short HEAD))."
fi

if [[ $PUSH -eq 0 ]]; then
    what="$CONFIG_ROOT ($(git -C "$CONFIG_ROOT" branch --show-current))"
    [[ "$MODE" == private ]] && what="$SOPS_ROOT and $what"
    echo ""
    read -p "Push $what now? (y/N) " -n 1 -r; echo
    [[ "$REPLY" =~ ^[Yy]$ ]] && PUSH=1
fi
if [[ $PUSH -eq 1 ]]; then
    [[ "$MODE" == private ]] && git -C "$SOPS_ROOT" push
    git -C "$CONFIG_ROOT" push
    echo "✅ Pushed."
else
    echo "ℹ️  Not pushed. When ready:"
    [[ "$MODE" == private ]] && echo "   git -C $SOPS_ROOT push"
    echo "   git -C $CONFIG_ROOT push"
fi

echo ""
if [[ "$SOPS_PASSWORD_ENABLED" != "true" ]]; then
    echo "📋 Set the user password on the running system:"
    echo "   ssh root@$TARGET_IP 'passwd $HOST_USER'"
fi
echo "ℹ️  On lando's machines: run 'post-install' on $HOST_NAME to set up GitHub SSH access."
