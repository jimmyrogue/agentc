#!/bin/bash
# A restricted macOS account, "devtools", that runs Mac tools for enabled projects.
#
#   devtools-account.sh setup          create the account (asks for your admin password)
#   devtools-account.sh check [DIR]    test it with a throwaway folder made inside DIR
#   devtools-account.sh allow PROJECT  let the account use one project folder
#   devtools-account.sh revoke PROJECT undo "allow"
#   devtools-account.sh remove         delete the account and everything setup created
#
# Run it as yourself, not with sudo. Revoke projects before "remove".
set -u
A=devtools
LABEL="Developer Tools (restricted)"
AHOME=/Users/$A
HELPER=/Library/PrivilegedHelperTools/devtools-run
RULE=/etc/sudoers.d/devtools
ME=$(id -un)

die() { echo "$*" >&2; exit 1; }
[ "$(uname)" = Darwin ] || die "Run this on the Mac."
[ "$(id -u)" != 0 ] || die "Run this as yourself, without sudo."

exists() { id "$A" >/dev/null 2>&1; }
owned() { dscl . -read "/Users/$A" RealName 2>/dev/null | grep -qF "$LABEL"; }
as_tools() { sudo -n "$HELPER" "$@"; } # as_tools DIR COMMAND [ARGUMENT...]

# ---------------------------------------------------------------- the account

setup() {
  exists && ! owned && die "An unrelated account named \"$A\" already exists."
  if ! exists; then
    [ -e "$AHOME" ] && die "$AHOME already exists."
    dscl . -read "/Groups/$A" >/dev/null 2>&1 && die "A group named \"$A\" already exists."
  fi
  cat <<TEXT
This will:
  1. Create a hidden account "$A" with its own group and home, $AHOME.
     It is not an admin, and its random password is thrown away.
  2. Install $HELPER, owned by root.
     All it does is run a command as "$A".
  3. Install $RULE, so that only your account can
     use that one helper without a password.
It does not change your own files.
TEXT
  read -r -p "Continue? [y/N] " answer
  case $answer in [yY] | [yY][eE][sS]) ;; *) die "Nothing was changed." ;; esac
  sudo -v || exit 1

  if ! exists; then
    sudo dseditgroup -o create "$A" || die "Could not create the group."
    sudo sysadminctl -addUser "$A" -fullName "$LABEL" -home "$AHOME" -shell /bin/bash \
      -password "$(openssl rand -base64 32)" 2>/dev/null
    owned || { sudo dseditgroup -o delete "$A"; die "Could not create the account."; }
  fi
  local gid uid
  gid=$(dscl . -read "/Groups/$A" PrimaryGroupID | awk '{ print $2 }')
  uid=$(id -u "$A")
  [ -n "$gid" ] && [ "$uid" -gt 500 ] && [ "$uid" != "$(id -u)" ] || die "Unexpected account ids."
  sudo dscl . -create "/Users/$A" IsHidden 1
  # New accounts join "staff", which can list your home folder. Leave it.
  sudo dscl . -create "/Users/$A" PrimaryGroupID "$gid"
  sudo dseditgroup -o edit -d "$A" -t user staff 2>/dev/null
  sudo createhomedir -c -u "$A" >/dev/null 2>&1
  sudo chown -R "$A:$A" "$AHOME" && sudo chmod 700 "$AHOME" || die "Could not prepare $AHOME."

  local tmp; tmp=$(mktemp -d) || exit 1
  cat >"$tmp/helper" <<HELPER_TEXT
#!/bin/sh
# devtools-run DIR COMMAND [ARGUMENT...]
# Runs a command in DIR as the restricted "$A" account, and never as anyone else.
[ \$# -ge 2 ] || exit 64
exec /bin/launchctl asuser $uid /usr/bin/sudo -n -u $A /usr/bin/env -i \\
  HOME=$AHOME USER=$A LOGNAME=$A SHELL=/bin/bash LANG=en_US.UTF-8 \\
  PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin \\
  /bin/sh -c 'cd "\$1" && shift && exec "\$@"' sh "\$@"
HELPER_TEXT
  echo "#$(id -u) ALL=(root) NOPASSWD: $HELPER" >"$tmp/rule"
  /usr/sbin/visudo -cqf "$tmp/rule" || die "The sudo rule is not valid; it was not installed."
  sudo mkdir -p /Library/PrivilegedHelperTools
  sudo install -o root -g wheel -m 755 "$tmp/helper" "$HELPER" &&
    sudo install -o root -g wheel -m 440 "$tmp/rule" "$RULE" || die "Could not install the helper."
  rm -rf "$tmp"
  echo "The account is ready."
}

remove() {
  sudo -v || exit 1
  if exists; then
    owned || die "\"$A\" was not created by this script."
    local uid; uid=$(id -u "$A")
    [ "$uid" -gt 500 ] && [ "$uid" != "$(id -u)" ] || die "Unexpected account id."
    sudo launchctl bootout "user/$uid" 2>/dev/null
    sudo pkill -9 -U "$uid" 2>/dev/null
    sudo sysadminctl -deleteUser "$A" >/dev/null 2>&1
    exists && sudo dscl . -delete "/Users/$A"
    [ -d "$AHOME" ] && [ ! -L "$AHOME" ] && sudo rm -rf "$AHOME"
    sudo dseditgroup -o delete "$A" 2>/dev/null
  fi
  sudo rm -f "$HELPER" "$RULE"
  if exists || [ -e "$AHOME" ]; then die "Something is left over: check $AHOME and the account."; fi
  echo "The account, its files, the helper and the sudo rule are gone."
}

# ------------------------------------------- access to one project (no admin)
#
# The account gets the project folder. It can pass through the folders above it but not list
# them, and everything else in those folders is closed to it, including files added later.

INHERIT=file_inherit,directory_inherit
EDIT=read,write,execute,append,delete,delete_child,readattr,writeattr,readextattr,writeextattr,readsecurity
FOR_TOOLS="user:$A allow $EDIT,$INHERIT"
FOR_ME="user:$ME allow $EDIT,writesecurity,$INHERIT"
CLOSED="user:$A deny read,write,execute,append"

has_access() { ls -lde "$1" 2>/dev/null | grep -Eq "^ [0-9]+: user:$A (inherited )?allow "; }
drop() { # remove every entry about the account from one item
  local n
  while n=$(ls -lde "$1" 2>/dev/null | awk -v who="user:$A" \
    '$1 ~ /^[0-9]+:$/ && $2 == who { sub(":", "", $1); print $1; exit }') && [ -n "$n" ]; do
    chmod -a# "$n" "$1" || return 1
  done
}
close_item() { # items that other accounts could open by name
  [ -L "$1" ] && return
  case $(stat -f %Lp "$1") in *0) return ;; esac
  has_access "$1" && return
  drop "$1" && chmod +a "$CLOSED" "$1" || echo "Could not close: $1" >&2
}
each_item() { # each_item FUNCTION FOLDER
  local item
  for item in "$2"/* "$2"/.[!.]* "$2"/..?*; do [ -e "$item" ] && "$1" "$item"; done
  return 0
}
any_access() {
  local item
  for item in "$1"/* "$1"/.[!.]* "$1"/..?*; do has_access "$item" && return 0; done
  return 1
}
project_path() {
  P=$(cd "$1" 2>/dev/null && pwd -P) || die "No such folder: $1"
  case "$HOME/" in "$P"/*) die "That would expose your whole home folder." ;; esac
  case "$P" in
    / | "$HOME"/.* | "$HOME"/Library | "$HOME"/Library/*) die "Not a project folder: $P" ;;
  esac
  [ -O "$P" ] || die "You don't own $P"
}

close_project() {
  # Files made since "allow" hold inherited copies; -i turns those into ordinary entries.
  chmod -R -i "$P" 2>/dev/null
  chmod -R -a "$FOR_TOOLS" "$P" 2>/dev/null
  # Files the account made are not yours, so there your own entry has to stay.
  find "$P" -user "$ME" ! -type l -exec chmod -a "$FOR_ME" {} + 2>/dev/null
  drop "$P"
}

allow() {
  project_path "$1"
  exists && owned || die "Run setup first."
  local dir=$P
  if has_access "$P"; then close_project; else drop "$P"; fi # start clean when run again
  chmod -R +a "$FOR_ME" "$P" && chmod -R +a "$FOR_TOOLS" "$P" || die "Could not open $P"
  while dir=$(dirname "$dir"); [ "$dir" != / ] && [ -O "$dir" ]; do
    drop "$dir"
    chmod +a "user:$A allow search" "$dir" &&
      chmod +a "user:$A deny read,write,append" "$dir" && # some folders let anyone list them
      chmod +a "$CLOSED,$INHERIT,limit_inherit,only_inherit" "$dir" || die "Could not prepare $dir"
    each_item close_item "$dir"
  done
}

revoke() {
  project_path "$1"
  local dir=$P below=$P
  close_project
  while dir=$(dirname "$dir"); [ "$dir" != / ] && [ -O "$dir" ]; do
    if any_access "$dir"; then close_item "$below"; break; fi # another project still needs it
    each_item drop "$dir"
    drop "$dir"
    below=$dir
  done
  return 0
}

# -------------------------------------------------------------------- the test

check() {
  exists && owned && [ -x "$HELPER" ] || die "Run setup first."
  # Not local: the clean-up below also runs from a trap.
  base=$(cd "${1:-$(dirname "$0")/../..}" && pwd -P) || exit 1
  names=$(printf '%s\n' "$HOME" "$ME" "$(id -F)" "$(scutil --get ComputerName)" "$(hostname)")
  hide() {
    NAMES="$names" perl -pe 'BEGIN { @n = grep { length > 2 } split /\n/, $ENV{NAMES} }
      for my $n (@n) { s/\Q$n\E/<hidden>/g }'
  }
  acls() { # every permission entry on the folders above the project and on what is in them
    local d=$base
    while [ "$d" != / ] && [ -O "$d" ]; do
      ls -lae "$d" | awk '/^ [0-9]+: / { print name; print; next } { name = $NF }'
      ls -lde "$d" | grep '^ [0-9]'
      d=$(dirname "$d")
    done
  }
  FAILED=0
  yes() { if "${@:2}" >"$OUT" 2>&1 </dev/null; then echo "PASS  $1"; else fail "$1"; fi; }
  no() { if "${@:2}" >"$OUT" 2>&1 </dev/null; then fail "$1"; else echo "PASS  $1"; fi; }
  fail() { FAILED=$((FAILED + 1)); echo "FAIL  $1"; tail -5 "$OUT" | cut -c1-300 | sed 's/^/        /' | hide; }

  OUT=$(mktemp); before=$(mktemp); after=$(mktemp)
  acls >"$before"
  where=$(mktemp -d "$base/devtools-check.XXXXXX") || exit 1
  other=$(mktemp -d "$base/devtools-other.XXXXXX")
  echo secret >"$other/file"; chmod 755 "$other"; chmod 644 "$other/file"
  known=$(mktemp "$HOME/.devtools-check.XXXXXX"); late=$known-late; echo secret >"$known"; chmod 644 "$known"
  echo mine >"$where/mine"; mkdir "$where/sub"
  finish() {
    trap - EXIT INT TERM
    revoke "$where"
    rm -rf "$where" "$other" "$known" "$late"
    acls >"$after"
  }
  trap finish EXIT; trap 'exit 130' INT TERM

  : >"$OUT"
  echo "== Setting up"
  if (allow "$where"); then echo "PASS  opening a project reports success"
  else fail "opening a project reports success"; fi
  if (allow "$where") && [ "$(ls -le "$where/mine" | grep -c '^ [0-9]')" = 2 ]; then
    echo "PASS  opening it again adds nothing twice"
  else fail "opening it again adds nothing twice"; fi
  echo secret >"$late"; chmod 644 "$late"

  echo "== Project"
  yes "reads your file" as_tools "$where" cat mine
  yes "changes your file" as_tools "$where" sh -c 'echo changed >>mine'
  yes "creates files" as_tools "$where" sh -c 'echo a >sub/theirs && mkdir sub/dir && echo b >sub/dir/x'
  yes "you can change its files" sh -c "echo b >>'$where/sub/theirs' && chmod 600 '$where/sub/theirs'"
  yes "you can delete its files" rm -r "$where/sub/dir"
  yes "finds the project's full path" as_tools "$where" sh -c 'test "$(pwd -P)" = "$1"' sh "$where"
  echo "== Everything else"
  no "cannot list your home folder" as_tools / ls "$HOME"
  no "cannot read a readable file in it by name" as_tools / cat "$known"
  no "cannot read one added later" as_tools / cat "$late"
  no "cannot open a neighbouring project" as_tools / cat "$other/file"
  no "cannot list the folder above the project" as_tools / ls "$base"
  no "cannot open .ssh" as_tools / ls "$HOME/.ssh"
  no "cannot open your keychains" as_tools / ls "$HOME/Library/Keychains"
  no "has no admin rights" as_tools / sudo -n true
  no "is not in your group" as_tools / sh -c 'id -Gn | tr " " "\n" | grep -Eqx "staff|admin"'
  echo "== Tools, inside the project"
  yes "Xcode starts" as_tools "$where" xcodebuild -version
  yes "a Swift package builds" as_tools "$where" sh -c \
    'mkdir pkg && cd pkg && swift package init --type executable --name demo && swift build'
  yes "simulators can be listed" as_tools "$where" xcrun simctl list runtimes
  echo "== Stopping"
  as_tools "$where" sh -c 'echo $$ >pid; exec sleep 300' >/dev/null 2>&1 &
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$where/pid" ] && break; sleep 0.5; done
  pid=$(cat "$where/pid" 2>/dev/null)
  case $pid in '' | *[!0-9]*) pid=0 ;; esac
  if [ "$pid" -gt 1 ]; then
    yes "a running command can be stopped" as_tools / kill -TERM "$pid"
    sleep 1; no "and is really gone" ps -p "$pid"
  else : >"$OUT"; fail "a running command can be stopped"; fi

  finish
  echo "== Clean-up"
  yes "your folders' permissions are back as they were" diff "$before" "$after"
  rm -f "$OUT" "$before" "$after"
  echo; if [ $FAILED = 0 ]; then echo "All passed."; else echo "$FAILED failed."; exit 1; fi
}

case "${1:-}" in
  setup | remove) "$1" ;;
  check) check "${2:-}" ;;
  allow | revoke) [ -n "${2:-}" ] || die "Which project?"; "$1" "$2" ;;
  *) sed -n '2,11s/^# \{0,1\}//p' "$0"; exit 64 ;;
esac
