#!/usr/bin/env bash

# Create a new password store entry: ask for a name, take the password from
# pwgen or the clipboard, store it, then copy it to the clipboard.

set -eo pipefail

eval "$(/opt/homebrew/bin/brew shellenv)"

export PASSWORD_STORE_DIR="$HOME/.m/.pass"
# skhd runs scripts without a locale, which makes pbpaste mangle non-ASCII text.
export LC_ALL="en_US.UTF-8"

dmenu="/opt/homebrew/bin/choose"

notify() {
  osascript -e 'on run argv' \
    -e 'display notification (item 1 of argv) with title "pass"' \
    -e 'end run' -- "$1" > /dev/null
}

fail() {
  notify "$1"
  exit 1
}

# -e shows the window with no items to pick, -m returns the typed text.
name=$($dmenu -e -m -p "New entry name" < /dev/null) || exit 0

# Trim surrounding whitespace and slashes.
name=$(sed -E 's|^[[:space:]/]+||; s|[[:space:]/]+$||' <<< "$name")
[[ -n $name ]] || exit 0

# Never overwrite: `pass insert` skips its own confirmation when not on a tty.
[[ ! -e "$PASSWORD_STORE_DIR/$name.gpg" ]] || fail "Entry already exists: $name"

source=$(printf '%s\n' "generate" "clipboard" | $dmenu -p "Password source") || exit 0

case $source in
  generate)
    password=$(pwgen --secure --capitalize --numerals --symbols 32 1)
    ;;
  clipboard)
    password=$(pbpaste)
    [[ -n $password ]] || fail "Clipboard is empty"
    # Only the first line of an entry is the password.
    [[ $password != *$'\n'* ]] || fail "Clipboard has more than one line"
    ;;
  *) exit 0 ;;
esac

# gpg asks for confirmation before encrypting to a key that isn't marked as
# trusted, and there is no tty here to answer on.
printf '%s\n' "$password" \
  | PASSWORD_STORE_GPG_OPTS="--trust-model always" pass insert --multiline -- "$name" \
  || fail "Could not create $name"

# Same as pass.sh: pass clears the clipboard after 45 seconds.
pass show -c -- "$name" || fail "Created $name, but could not copy it"

notify "Created $name and copied its password"
