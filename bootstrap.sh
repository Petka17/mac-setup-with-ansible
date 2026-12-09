#!/usr/bin/env bash
#
# Bootstrap: get mise, use it to get the Python and uv pinned in this repo's
# mise config, build an isolated Ansible venv with uv, then run the playbook
# against this machine.
#
# Prerequisites (manual, one-time):
#   xcode-select --install   (provides git, python3, curl)
#   Homebrew                 (https://brew.sh)
#
# Any arguments are passed straight through to ansible-playbook, e.g.:
#   ./bootstrap.sh --tags term
#   ./bootstrap.sh --check

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="${ANSIBLE_VENV:-$REPO_DIR/.ansible}"

# Apple Silicon only — Homebrew lives at /opt/homebrew.
BREW_PREFIX=/opt/homebrew
BREW="$BREW_PREFIX/bin/brew"
MISE="$BREW_PREFIX/bin/mise"

# 1. Verify Command Line Tools (they provide git and curl).
if ! /usr/bin/xcode-select -p > /dev/null 2>&1; then
  echo "error: Xcode Command Line Tools not found." >&2
  echo "       Run this first, then re-run bootstrap:" >&2
  echo "         xcode-select --install" >&2
  exit 1
fi

# 2. Verify Homebrew (manual prerequisite — the playbook manages packages
#    with it but does not install it).
if [ ! -x "$BREW" ]; then
  echo "error: Homebrew not found at $BREW." >&2
  echo "       Install it first, then re-run bootstrap:" >&2
  echo "         https://brew.sh" >&2
  exit 1
fi

# 3. Install mise via Homebrew (idempotent; the playbook's mise.yml keeps it
#    updated afterwards).
if [ ! -x "$MISE" ]; then
  echo "==> Installing mise via Homebrew"
  "$BREW" install mise
fi

# 4. Install Python and uv at the versions pinned in the repo's mise config —
#    the same file the playbook stows to ~/.config/mise/config.toml, so the
#    Ansible venv always runs on the machine's own Python. Pointing mise at the
#    repo copy makes this work on a fresh machine, before that symlink exists.
export MISE_GLOBAL_CONFIG_FILE="$REPO_DIR/dotfiles/mise/.config/mise/config.toml"
echo "==> Ensuring Python and uv from the mise config"
"$MISE" install python uv
PYTHON="$("$MISE" which python)"
UV="$("$MISE" which uv)"

# 5. Create the Ansible venv and install the exact versions pinned in
#    uv.lock (see pyproject.toml). --locked fails instead of silently
#    re-resolving if pyproject.toml and uv.lock disagree. uv rebuilds the venv
#    on its own when it was made with a different Python (e.g. after bumping
#    python in the mise config); otherwise this is a fast no-op check.
#    Ansible is upgraded deliberately with `uv lock --upgrade`, not here.
echo "==> Syncing the Ansible venv at $VENV from uv.lock"
UV_PROJECT_ENVIRONMENT="$VENV" "$UV" sync --locked --quiet \
  --project "$REPO_DIR" --python "$PYTHON"

# 6. Machine-local vars (gitignored): profile plus per-machine settings such
#    as the git identity. Set up once per machine:
#      cp local.example.yml local.yml   # then edit
#    Absent file means the personal profile; the playbook asserts the vars
#    that have no sensible default (git identity) and fails with a pointer
#    to local.example.yml. Prepended so explicit -e flags still win.
if [ -f "$REPO_DIR/local.yml" ]; then
  set -- -e "@$REPO_DIR/local.yml" "$@"
fi

# 7. Run the playbook against localhost.
#    vars_prompt in main.yml collects the sudo password once; it is forwarded
#    both to become tasks and to homebrew_cask's sudo_password parameter
#    (cask post-install symlinks that call sudo internally).
#    MISE_GLOBAL_CONFIG_FILE is unset first: it was only needed to bootstrap,
#    and the playbook's own mise tasks should read the stowed config.
echo "==> Running playbook"
cd "$REPO_DIR"
unset MISE_GLOBAL_CONFIG_FILE
# ansible-core imports cryptography's DSA module, which warns on import since
# cryptography 51. Nothing here uses DSA; drop this once a `uv lock --upgrade`
# brings an ansible-core that no longer triggers it.
export PYTHONWARNINGS="ignore:DSA is deprecated"
exec "$VENV/bin/ansible-playbook" main.yml "$@"
