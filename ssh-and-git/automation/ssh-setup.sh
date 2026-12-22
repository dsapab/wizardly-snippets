#!/bin/sh
# ssh-setup.sh: multi-account GitHub SSH, Git identity, and global hooks (ssh-and-git/README.md).
# Re-running changes nothing that is already correct. Replaced files are copied to
# ~/.ssh-setup-backups first. Existing keys are never overwritten.
#
#   export WORK_NAME=... WORK_EMAIL=...          (either pair, or both)
#   export PERSONAL_NAME=... PERSONAL_EMAIL=...
#   sh ssh-and-git/automation/ssh-setup.sh [--no-prompt]
#   curl -fsSL <raw URL>/ssh-and-git/automation/ssh-setup.sh | sh      (exports above still apply)
#
# Prompts read from /dev/tty, so the script also works when piped into sh.
#
# Helpers and hook templates come from GitHub. To test an unpushed checkout, set
# SNIPPETS_RAW_BASE=file:///path/to/checkout.
set -eu

RAW_BASE="${SNIPPETS_RAW_BASE:-https://raw.githubusercontent.com/dsapab/wizardly-snippets/main}"
SSH_DIR="$HOME/.ssh"; HOOKS_DIR="$HOME/.git-hooks"; CONFIG_DIR="$HOME/.config/wizardly-ssh"
BACKUP_DIR="$HOME/.ssh-setup-backups/$(date +%Y%m%d-%H%M%S)"
MB_BEGIN='# >>> wizardly-ssh-setup >>>'; MB_END='# <<< wizardly-ssh-setup <<<'
MB_NOTE='# Managed by ssh-setup.sh. Edits inside this block are overwritten.'
FAILS=0; REMOTE_BAD=0; NO_PROMPT=0

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fetch() { curl -fsSL "$RAW_BASE/$1" -o "$TMP/$(basename "$1")"; }
fetch linux-bash/helpers/output.sh; fetch linux-bash/helpers/link.sh
. "$TMP/output.sh"; . "$TMP/link.sh"

rel() { printf '%s' "${1#"$HOME"/}"; }
tty_ok() { (: < /dev/tty) 2>/dev/null; }

for _a in "$@"; do
  case "$_a" in --no-prompt) NO_PROMPT=1 ;; *) die "unknown option: $_a" ;; esac
done

# ---- Account pairs: both values of a pair, or neither. At least one pair is needed.
: "${WORK_NAME:=}" "${WORK_EMAIL:=}" "${PERSONAL_NAME:=}" "${PERSONAL_EMAIL:=}"
HAS_WORK=0; HAS_PERSONAL=0
if [ -n "$WORK_NAME$WORK_EMAIL" ]; then
  [ -n "$WORK_NAME" ] && [ -n "$WORK_EMAIL" ] || die "WORK_NAME and WORK_EMAIL must be set together."
  HAS_WORK=1
fi
if [ -n "$PERSONAL_NAME$PERSONAL_EMAIL" ]; then
  [ -n "$PERSONAL_NAME" ] && [ -n "$PERSONAL_EMAIL" ] || die "PERSONAL_NAME and PERSONAL_EMAIL must be set together."
  HAS_PERSONAL=1
fi
[ "$HAS_WORK$HAS_PERSONAL" != 00 ] || die "no account given: set WORK_NAME + WORK_EMAIL, PERSONAL_NAME + PERSONAL_EMAIL, or both."

# Names and emails are written into git config and sed, so reject characters that break them.
check_identity() { # LABEL NAME EMAIL
  case "$2" in ''|*'"'*|*\\*) die "$1_NAME must not contain quotes or backslashes." ;; esac
  case "$3" in *[!A-Za-z0-9._+@-]*|@*|*@|*@*@*) die "$1_EMAIL is not a valid address: $3" ;; *@*.*) ;; *) die "$1_EMAIL is not a valid address: $3" ;; esac
}
if [ "$HAS_WORK" = 1 ]; then check_identity WORK "$WORK_NAME" "$WORK_EMAIL"; fi
if [ "$HAS_PERSONAL" = 1 ]; then check_identity PERSONAL "$PERSONAL_NAME" "$PERSONAL_EMAIL"; fi

for _c in git ssh ssh-keygen curl awk sed grep cmp; do
  command -v "$_c" >/dev/null 2>&1 || die "missing command: $_c"
done
if [ "$(uname -s)" = Darwin ]; then IS_MAC=1; else IS_MAC=0; fi
title "ssh-setup" "multi-account GitHub SSH and Git"
LINK_ROOT="$HOME"; LINK_BACKUP="$BACKUP_DIR"

# ---- Files ---------------------------------------------------------------------
# backup FILE: copy FILE into this run's backup folder, marked the way link.sh marks them.
backup() {
  mkdir -p "$BACKUP_DIR"; : > "$BACKUP_DIR/$_LINK_MARK"
  cp -p "$1" "$BACKUP_DIR/$(rel "$1" | sed 's|/|__|g')"
}

# put SRC DEST: make DEST match SRC. A different DEST is backed up first.
put() {
  if [ -f "$2" ] && cmp -s "$1" "$2"; then ok "$(rel "$2") is up to date"; return 0; fi
  if [ -s "$2" ]; then backup "$2"; fi
  mkdir -p "$(dirname "$2")"; cat "$1" > "$2"; ok "wrote $(rel "$2")"
}

# block FILE SRC top|bottom: keep SRC as the only marked block in FILE. Text outside the
# markers is kept. A damaged block stops the run before anything is edited.
block() {
  [ -e "$1" ] || : > "$1"
  _nb="$(grep -cxF "$MB_BEGIN" "$1" || true)"; _ne="$(grep -cxF "$MB_END" "$1" || true)"
  if [ "$_nb" != "$_ne" ] || [ "$_nb" -gt 1 ]; then
    die "$(rel "$1") has a damaged wizardly-ssh-setup block. Fix it by hand, then re-run."
  fi
  : > "$TMP/new"
  if [ "$3" = top ]; then cat "$2" >> "$TMP/new"; fi
  awk -v b="$MB_BEGIN" -v e="$MB_END" '$0 == b { s = 1; next } $0 == e { s = 0; next } !s' "$1" >> "$TMP/new"
  if [ "$3" = bottom ]; then cat "$2" >> "$TMP/new"; fi
  if cmp -s "$TMP/new" "$1"; then ok "$(rel "$1") block is up to date"; return 0; fi
  if [ -s "$1" ]; then backup "$1"; fi
  cat "$TMP/new" > "$1"; ok "updated the block in $(rel "$1")"
}

# ---- SSH keys ------------------------------------------------------------------
# ensure_key NAME EMAIL: create ~/.ssh/NAME if missing. Existing keys are never replaced.
ensure_key() {
  _k="$SSH_DIR/$1"
  if [ -e "$_k" ]; then
    [ -e "$_k.pub" ] || ssh-keygen -y -f "$_k" > "$_k.pub" </dev/tty
  elif [ -e "$_k.pub" ]; then
    die "$(rel "$_k").pub exists without its private key. Move it aside, then re-run."
  else
    tty_ok || die "$1 needs a passphrase. Run ssh-setup.sh from a terminal."
    ssh-keygen -t ed25519 -C "$2" -f "$_k" </dev/tty
  fi
  chmod 600 "$_k"; chmod 644 "$_k.pub"; ok "$1 ready"
}

# ---- SSH and Git config --------------------------------------------------------
# ssh_host ALIAS KEYNAME: one Host entry. The Keychain lines are macOS-only.
ssh_host() {
  printf 'Host %s\n  HostName github.com\n  User git\n  IdentityFile ~/.ssh/%s\n  IdentitiesOnly yes\n' "$1" "$2"
  if [ "$IS_MAC" = 1 ]; then printf '  AddKeysToAgent yes\n  UseKeychain yes\n'; fi
}

ssh_block() {
  printf '%s\n%s\n' "$MB_BEGIN" "$MB_NOTE"
  if [ "$HAS_PERSONAL" = 1 ]; then ssh_host github.com-personal id_ed25519_github_personal; fi
  if [ "$HAS_WORK" = 1 ]; then ssh_host github.com id_ed25519_github_work; fi
  printf '%s\n' "$MB_END"
}

git_block() {
  printf '%s\n%s\n' "$MB_BEGIN" "$MB_NOTE"
  printf '[gpg]\n\tformat = ssh\n[commit]\n\tgpgsign = true\n[core]\n\thooksPath = %s\n' "$HOOKS_DIR"
  if [ "$HAS_WORK" = 1 ]; then printf '[includeIf "gitdir:~/Workspace/"]\n\tpath = ~/.gitconfig-work\n'; fi
  if [ "$HAS_PERSONAL" = 1 ]; then printf '[includeIf "gitdir:~/PERSONAL-Workspace/"]\n\tpath = ~/.gitconfig-personal\n'; fi
  printf '%s\n' "$MB_END"
}

# identity ACCT NAME EMAIL: write ~/.config/wizardly-ssh/gitconfig-ACCT and link it into ~.
identity() {
  printf '[user]\n\tname = "%s"\n\temail = %s\n\tsigningkey = "%s"\n' \
    "$2" "$3" "$SSH_DIR/id_ed25519_signing_$1.pub" > "$TMP/gitconfig"
  if [ "$1" = personal ]; then
    printf '\n[url "git@github.com-personal:"]\n\tinsteadOf = git@github.com:\n' >> "$TMP/gitconfig"
  fi
  put "$TMP/gitconfig" "$CONFIG_DIR/gitconfig-$1"
  link "$CONFIG_DIR/gitconfig-$1" "$HOME/.gitconfig-$1"
}

# hook NAME: fill the template from GitHub with this machine's values, then link it.
hook() {
  fetch "ssh-and-git/automation/hooks/$1"
  sed -e 's|__WORK_DIR__|$HOME/Workspace|g' -e 's|__PERSONAL_DIR__|$HOME/PERSONAL-Workspace|g' \
    -e 's|__WORK_KEY__|$HOME/.ssh/id_ed25519_signing_work.pub|g' \
    -e 's|__PERSONAL_KEY__|$HOME/.ssh/id_ed25519_signing_personal.pub|g' \
    -e "s|__WORK_EMAIL__|$WORK_EMAIL|g" -e "s|__PERSONAL_EMAIL__|$PERSONAL_EMAIL|g" \
    "$TMP/$1" > "$TMP/$1.out"
  if grep -q '__[A-Z_]*__' "$TMP/$1.out"; then die "$1 still has an unfilled placeholder"; fi
  put "$TMP/$1.out" "$CONFIG_DIR/hooks/$1"; chmod 755 "$CONFIG_DIR/hooks/$1"
  LINK_ROOT="$HOOKS_DIR"; link "$CONFIG_DIR/hooks/$1" "$HOOKS_DIR/$1"; LINK_ROOT="$HOME"
}

# ---- Checks --------------------------------------------------------------------
# check LABEL WANT GOT: pass, or warn and count a failure.
check() {
  if [ "$2" = "$3" ]; then ok "$1"
  else err "$1: got '$3', expected '$2'"; FAILS=$((FAILS + 1)); fi
}

# check_account HOST DIR EMAIL ACCT: ssh picks this account's key, and a new repo in DIR
# gets its identity.
check_account() {
  _id="$(ssh -G "$1" 2>/dev/null | awk '$1 == "identityfile" { print $2; exit }')"
  case "$_id" in "~/"*) _id="$HOME/${_id#"~/"}" ;; esac
  check "ssh key for $1" "$SSH_DIR/id_ed25519_github_$4" "$_id"
  mkdir -p "$2"; _p="$(mktemp -d "$2/.ssh-setup-check.XXXXXX")"; git init -q "$_p"
  check "git email in $(rel "$2")" "$3" "$(git -C "$_p" config user.email || true)"
  check "git signing key in $(rel "$2")" "$SSH_DIR/id_ed25519_signing_$4.pub" "$(git -C "$_p" config user.signingkey || true)"
  if [ "$4" = personal ]; then
    check "git url rewrite in $(rel "$2")" "git@github.com:" "$(git -C "$_p" config url.git@github.com-personal:.insteadOf || true)"
  fi
  rm -rf "$_p"
}

# check_github HOST: a real login. It needs the key uploaded, so failure only warns.
check_github() {
  case "$(ssh -T -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new "git@$1" 2>&1 || true)" in
    *"successfully authenticated"*) ok "$1 login works" ;;
    *) warn "$1 login failed. Upload the key, then re-run."; REMOTE_BAD=1 ;;
  esac
}

# ---- Run -----------------------------------------------------------------------
step "SSH keys"
mkdir -p "$SSH_DIR" "$HOOKS_DIR" "$CONFIG_DIR"; chmod 700 "$SSH_DIR"
if [ "$HAS_WORK" = 1 ]; then
  ensure_key id_ed25519_github_work "$WORK_EMAIL"; ensure_key id_ed25519_signing_work "$WORK_EMAIL"
  mkdir -p "$HOME/Workspace"
fi
if [ "$HAS_PERSONAL" = 1 ]; then
  ensure_key id_ed25519_github_personal "$PERSONAL_EMAIL"; ensure_key id_ed25519_signing_personal "$PERSONAL_EMAIL"
  mkdir -p "$HOME/PERSONAL-Workspace"
fi

step "SSH and Git config"
ssh_block > "$TMP/ssh-block"; block "$SSH_DIR/config" "$TMP/ssh-block" top; chmod 600 "$SSH_DIR/config"
if [ "$HAS_WORK" = 1 ]; then identity work "$WORK_NAME" "$WORK_EMAIL"; fi
if [ "$HAS_PERSONAL" = 1 ]; then identity personal "$PERSONAL_NAME" "$PERSONAL_EMAIL"; fi
PREV="$(git config --global core.hooksPath || true)"
if [ -n "$PREV" ] && [ "$PREV" != "$HOOKS_DIR" ]; then warn "replacing core.hooksPath ($PREV)"; fi
git_block > "$TMP/git-block"; block "$HOME/.gitconfig" "$TMP/git-block" bottom
hook pre-commit; hook pre-push

step "SSH agent"
if [ "$IS_MAC" = 1 ]; then ADD="ssh-add --apple-use-keychain"; else ADD="ssh-add"; fi
load_key() { # ACCT: failure only warns, since the agent may not be running.
  if $ADD "$SSH_DIR/id_ed25519_github_$1" >/dev/null 2>&1; then ok "loaded $1 key"
  else warn "could not load $1 key. Run: $ADD $SSH_DIR/id_ed25519_github_$1"; fi
}
if [ "$HAS_WORK" = 1 ]; then load_key work; fi
if [ "$HAS_PERSONAL" = 1 ]; then load_key personal; fi

step "Upload the public keys to GitHub"
show_keys() { # ACCT
  note "$1 authentication key (GitHub > Settings > SSH and GPG keys, type Authentication Key):"
  cat "$SSH_DIR/id_ed25519_github_$1.pub"
  note "$1 signing key (same page, type Signing Key):"
  cat "$SSH_DIR/id_ed25519_signing_$1.pub"
}
if [ "$HAS_WORK" = 1 ]; then show_keys work; fi
if [ "$HAS_PERSONAL" = 1 ]; then show_keys personal; fi
if [ "$NO_PROMPT" = 0 ] && tty_ok; then
  printf '\nAdd each key to its GitHub account, then press Enter to run the checks. '
  read -r _ </dev/tty || true
fi

step "Checks"
if [ "$HAS_WORK" = 1 ]; then check_account github.com "$HOME/Workspace" "$WORK_EMAIL" work; fi
if [ "$HAS_PERSONAL" = 1 ]; then check_account github.com-personal "$HOME/PERSONAL-Workspace" "$PERSONAL_EMAIL" personal; fi
check "core.hooksPath" "$HOOKS_DIR" "$(git config --global core.hooksPath || true)"
if [ -x "$HOOKS_DIR/pre-commit" ] && [ -x "$HOOKS_DIR/pre-push" ]; then ok "hooks installed"
else err "hooks missing from $HOOKS_DIR"; FAILS=$((FAILS + 1)); fi
if [ "$HAS_WORK" = 1 ]; then check_github github.com; fi
if [ "$HAS_PERSONAL" = 1 ]; then check_github github.com-personal; fi

if [ -d "$BACKUP_DIR" ]; then note "replaced files were backed up to $(rel "$BACKUP_DIR")"; fi
if [ "$FAILS" -gt 0 ]; then die "$FAILS local check(s) failed. Fix the warnings above, then re-run."; fi
if [ "$REMOTE_BAD" = 1 ]; then note "Local setup is complete. GitHub logins work once the keys are uploaded."
else all_set; fi
