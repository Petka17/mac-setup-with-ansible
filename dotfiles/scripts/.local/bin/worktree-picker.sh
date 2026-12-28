#!/usr/bin/env bash

# git worktree picker. One entry point, four routes:
#
#   worktree-picker.sh [switch|new|branch|remove]
#
# No argument opens an fzf menu of the routes, so a single keybinding covers
# everything while each route stays directly scriptable.
#
#   switch — pick an existing worktree (main checkout and detached ones
#            included), create-or-switch its tmux session
#   new    — pick a local or remote branch, add a worktree for it, open a
#            session; picking a remote branch creates a local branch tracking it
#   branch — type a new branch name, add a worktree for it, open a session
#   remove — pick a worktree (detached ones included, main checkout not),
#            delete it (confirm if work would be lost) + kill its session
#
# Runs from any checkout of the repo, inside tmux (see `bind C-g` in
# tmux.conf). Worktrees live next to the repo: <repo>.worktrees/<branch>,
# where <repo> is the folder name up to the first dot. Sessions are named
# "<repo>/<branch>" explicitly (rather than via sesh) so worktrees of
# different repos with the same branch name never collide.
#
# Plain fzf (not fzf-tmux) keeps this portable across a shell prompt and a
# tmux display-popup, same as sesh-picker.sh.

set -e

git rev-parse --show-toplevel > /dev/null || {
  echo "not in a git repo" >&2
  exit 1
}
# Git always lists the main checkout first, whichever worktree we run from.
main_repo=$(git worktree list --porcelain | sed -n '1s/^worktree //p')

base=$(basename "$main_repo")
base=${base%%.*}
wt_root=$(dirname "$main_repo")/$base.worktrees

FZF=(fzf --no-sort --ansi --height 40% --reverse --prompt '⚡  ')

# feature/foo → feature-foo: keeps .worktrees flat and removal leftover-free.
branch_to_dir() { printf '%s' "${1//\//-}"; }

# tmux rejects '.' and ':' in session names; slashes are fine.
session_name() {
  local s
  s="$base/$(branch_to_dir "$1")"
  s=${s//./_}
  printf '%s' "${s//:/_}"
}

# Create-or-switch a tmux session ($1) rooted at path ($2). Creation goes
# through sesh so the sesh.toml wildcard template builds the windows; sesh
# names the session after the directory basename, so rename it to our
# collision-free "<repo>/<branch>" right after (found via its start path).
connect() {
  local sesh_name
  if ! tmux has-session -t "=$1" 2> /dev/null; then
    sesh connect "$2"
    sesh_name=$(tmux list-sessions -F $'#{session_name}\t#{session_path}' \
      | awk -F'\t' -v p="$2" '$2 == p { print $1; exit }')
    if [ -n "$sesh_name" ] && [ "$sesh_name" != "$1" ]; then
      tmux rename-session -t "=$sesh_name" "$1"
    fi
  fi
  tmux switch-client -t "=$1"
}

# All worktrees of this repo, main checkout first, as "path<TAB>branch<TAB>head".
# Branch is "-" when HEAD is detached.
list_worktrees() {
  git -C "$main_repo" worktree list --porcelain | awk '
    /^worktree / { path = substr($0, 10); br = "-"; head = ""; bare = 0 }
    /^HEAD /     { head = substr($2, 1, 7) }
    /^branch /   { br = substr($0, 8); sub("refs/heads/", "", br) }
    /^bare$/     { bare = 1 }
    /^$/         { if (!bare) printf "%s\t%s\t%s\n", path, br, head }'
}

# Label worktrees as "directory  branch", with the branches lined up.
label_worktrees() {
  awk -F'\t' -v main="$main_repo" '
    { path[NR] = $1; br[NR] = $2
      dir[NR] = $1; sub(/.*\//, "", dir[NR])
      note[NR] = $2 == "-" ? "detached at " $3 : $2
      if ($1 == main) note[NR] = note[NR] " (main checkout)"
      if (length(dir[NR]) > width) width = length(dir[NR]) }
    END { row = "%-" (width + 2) "s\033[2m%s\033[0m\t%s\t%s\n"
          for (i = 1; i <= NR; i++) printf row, dir[i], note[i], path[i], br[i] }'
}

# Shared picker for switch/remove: reads list_worktrees rows on stdin, returns
# "path<TAB>branch".
pick_worktree() {
  label_worktrees | "${FZF[@]}" \
    --delimiter=$'\t' --with-nth=1 --accept-nth=2,3 \
    --border-label " $1 "
}

# Session for the worktree at path $1 on branch $2 ("-" when detached).
worktree_session() {
  if [ "$1" = "$main_repo" ]; then
    printf '%s' "$base"
  elif [ "$2" = - ]; then
    session_name "$(basename "$1")"
  else
    session_name "$2"
  fi
}

do_switch() {
  local selected wt_path branch
  selected=$(list_worktrees | pick_worktree 'switch worktree') || true
  [ -z "$selected" ] && exit 0
  IFS=$'\t' read -r wt_path branch <<< "$selected"
  connect "$(worktree_session "$wt_path" "$branch")" "$wt_path"
}

# Branches a new worktree can be built on, as "name<TAB>kind<TAB>ref".
#
# Locals already checked out anywhere (incl. the main repo) are hidden: git
# enforces one checkout per branch. Remotes are offered only while no local
# branch of that name exists — once one does, the local entry (or the worktree
# already holding it) is the way in, so listing both would just duplicate.
list_branch_candidates() {
  local used locals
  used=$(git -C "$main_repo" worktree list --porcelain \
    | sed -n 's|^branch refs/heads/||p')
  locals=$(git -C "$main_repo" for-each-ref refs/heads --format='%(refname:short)')

  grep -vxF -f <(printf '%s\n' "$used") <<< "$locals" \
    | awk '{ printf "%s\tlocal\t%s\n", $0, $0 }'

  # %(symref) is non-empty only for refs/remotes/*/HEAD, an alias for another
  # entry rather than a branch of its own.
  git -C "$main_repo" for-each-ref refs/remotes \
    --format=$'%(symref)\t%(refname:short)' \
    | awk -F'\t' '
      NR == FNR { known[$0] = 1; next }
      $1 != ""  { next }
      { name = $2; sub(/^[^\/]+\//, "", name)
        if (!(name in known)) printf "%s\tremote\t%s\n", $2, $2 }' \
      <(printf '%s\n' "$locals") -
}

# Tag remote entries, padded past the longest name so the tags line up.
label_candidates() {
  awk -F'\t' '
    { name[NR] = $1; kind[NR] = $2; ref[NR] = $3
      if (length($1) > width) width = length($1) }
    END { tagged = "%-" (width + 2) "s\033[2m(remote)\033[0m\t%s\t%s\n"
          for (i = 1; i <= NR; i++)
            if (kind[i] == "remote") printf tagged, name[i], kind[i], ref[i]
            else printf "%s\t%s\t%s\n", name[i], kind[i], ref[i] }'
}

do_new() {
  local candidates selected kind ref branch wt_path track=()

  # Remote-tracking refs go stale silently, so refresh before listing them.
  # A missing network is not fatal — fall back to whatever is already known.
  printf 'fetching remotes… '
  if git -C "$main_repo" fetch --all --prune --quiet 2> /dev/null; then
    printf 'done\n'
  else
    printf 'unavailable — showing known branches\n'
  fi

  candidates=$(list_branch_candidates)
  if [ -z "$candidates" ]; then
    echo "every branch is already checked out — use 'branch' for a new one" >&2
    sleep 1.5
    exit 0
  fi

  selected=$(label_candidates <<< "$candidates" | "${FZF[@]}" \
    --delimiter=$'\t' --with-nth=1 --accept-nth=2,3 \
    --border-label ' worktree from branch ') || true
  [ -z "$selected" ] && exit 0
  IFS=$'\t' read -r kind ref <<< "$selected"

  # A remote pick needs the local branch created and wired to the remote, and
  # it names itself after the branch without the remote: origin/foo → foo. A
  # local pick is a plain checkout, where the ref already is the branch.
  if [ "$kind" = remote ]; then
    branch=${ref#*/}
    track=(--track -b "$branch")
  else
    branch=$ref
  fi
  wt_path=$wt_root/$(branch_to_dir "$branch")
  mkdir -p "$wt_root"
  git -C "$main_repo" worktree add "${track[@]}" "$wt_path" "$ref"
  connect "$(session_name "$branch")" "$wt_path"
}

do_branch() {
  local branch wt_path
  printf 'New branch name: '
  read -r branch
  [ -z "$branch" ] && exit 0
  git check-ref-format --branch "$branch" > /dev/null || {
    echo "invalid branch name: $branch" >&2
    sleep 1.5
    exit 1
  }
  wt_path=$wt_root/$(branch_to_dir "$branch")
  mkdir -p "$wt_root"
  git -C "$main_repo" worktree add -b "$branch" "$wt_path"
  connect "$(session_name "$branch")" "$wt_path"
}

do_remove() {
  local list selected wt_path branch name session answer warning='' force=()
  # The main checkout can't be removed, so don't offer it.
  list=$(list_worktrees | awk -F'\t' -v main="$main_repo" '$1 != main')
  if [ -z "$list" ]; then
    echo "no worktrees yet — create one first" >&2
    sleep 1.5
    exit 0
  fi
  selected=$(pick_worktree 'remove worktree' <<< "$list") || true
  [ -z "$selected" ] && exit 0
  IFS=$'\t' read -r wt_path branch <<< "$selected"
  name=$(basename "$wt_path")

  if [ -n "$(git -C "$wt_path" status --porcelain)" ]; then
    warning='uncommitted changes'
    force=(--force)
  fi
  # Commits made on a detached HEAD are on no branch, so removal orphans them.
  if [ "$branch" = - ] \
    && [ -n "$(git -C "$wt_path" rev-list -1 HEAD --not --branches --tags --remotes)" ]; then
    warning="${warning:+$warning and }commits on no branch"
  fi
  if [ -n "$warning" ]; then
    answer=$(printf 'No\nYes — delete anyway\n' | "${FZF[@]}" \
      --border-label " $name has $warning — delete? ") || true
    [[ $answer == Yes* ]] || exit 0
  fi

  # Removing the worktree we're currently in: move the client to the main
  # repo's session first so kill-session doesn't yank the popup away.
  session=$(worktree_session "$wt_path" "$branch")
  if [ -n "${TMUX:-}" ] && [ "$(tmux display-message -p '#S')" = "$session" ]; then
    connect "$base" "$main_repo"
  fi
  tmux kill-session -t "=$session" 2> /dev/null || true
  git -C "$main_repo" worktree remove "${force[@]}" "$wt_path"
}

route="${1:-}"
if [ -z "$route" ]; then
  route=$(printf '%s\n' \
    $'switch\tjump to an existing worktree' \
    $'new\tnew worktree from a local or remote branch' \
    $'branch\tnew worktree on a new branch' \
    $'remove\tdelete a worktree (and its session)' \
    | "${FZF[@]}" --delimiter=$'\t' --accept-nth=1 \
      --border-label ' worktree ') || true
  [ -z "$route" ] && exit 0
fi

case "$route" in
  switch) do_switch ;;
  new) do_new ;;
  branch) do_branch ;;
  remove) do_remove ;;
  *)
    echo "usage: worktree-picker.sh [switch|new|branch|remove]" >&2
    exit 1
    ;;
esac
