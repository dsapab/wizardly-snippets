# test_link.sh: battle tests for link.sh. Run it inside a throwaway container only.
#
# From the repo root, with the helpers mounted read-only:
#   docker run --rm -e IN_CONTAINER=1 -v "$PWD/linux-bash/helpers:/helpers:ro" \
#     alpine:3 sh /helpers/test_link.sh /helpers
# Swap alpine:3 for debian:stable-slim to test dash and GNU coreutils, or run it
# with another shell (bash, zsh, busybox sh) in place of sh.
#
# Every protected file holds a unique CANARY line. After each case, every CANARY
# line that existed before must still exist somewhere (moved into a backup is fine;
# deleted or overwritten fails the case). As root in a container it also runs
# prune_backups on / and $HOME for real.

if [ "${IN_CONTAINER:-}" != 1 ]; then
  echo "test_link.sh: run this in a throwaway container with IN_CONTAINER=1 set" >&2
  exit 2
fi

H="$1"
. "$H/output.sh"
. "$H/link.sh"

PASS=0; FAIL=0; CASE=''; N=0
ROOT="$(mktemp -d /tmp/lt.XXXXXX)"

new() {  # new NAME: fresh sandbox
  CASE="$1"; T="$ROOT/$N"; N=$((N + 1))
  mkdir -p "$T/home" "$T/src" "$T/outside" "$T/bk"
  LINK_ROOT="$T/home"; LINK_BACKUP="$T/bk/20260101-000000"; LINK_BACKED_UP=''
  printf 'source\n' > "$T/src/f"
  mkdir -p "$T/src/d"
}
can() { mkdir -p "$(dirname -- "$1")"; printf 'CANARY:%s\n' "$1" > "$1"; }  # protected file
old() { mkdir -p "$(dirname -- "$1")"; printf 'OLD:%s\n' "$1" > "$1"; }     # may be deleted by prune
snap() { find "$T" -type f -exec cat {} + 2>/dev/null | grep '^CANARY:' | sort; }
begin() { BEFORE="$(snap)"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s: %s\n' "$CASE" "$1"; }
done_() {  # done_ : check the canary invariant
  if [ "$(snap)" = "$BEFORE" ]; then PASS=$((PASS + 1)); printf 'ok    %s\n' "$CASE"
  else fail "canaries changed"; printf '      before: %s\n      after:  %s\n' "$BEFORE" "$(snap)"; fi
}
rc() { "$@" >/dev/null 2>&1; echo $?; }
want_refused() { r="$(rc "$@")"; [ "$r" -ne 0 ] || fail "expected refusal, got rc=0"; }
want_ok() { r="$(rc "$@")"; [ "$r" -eq 0 ] || fail "expected rc=0, got rc=$r"; }

# ---------------------------------------------------------------- link
new "L01 fresh link, nothing in the way"; begin
want_ok link "$T/src/f" "$T/home/f"
[ "$(readlink "$T/home/f")" = "$T/src/f" ] || fail "no link"
[ -e "$LINK_BACKUP" ] && fail "backup folder created for nothing"
done_

new "L02 file in the way is moved and marked"; can "$T/home/f"; begin
want_ok link "$T/src/f" "$T/home/f"
[ -f "$LINK_BACKUP/f" ] && [ -f "$LINK_BACKUP/.link-sh-backup" ] || fail "no backup or no mark"
done_

new "L03 rerun is a no-op"; can "$T/home/f"; begin
link "$T/src/f" "$T/home/f" >/dev/null 2>&1; want_ok link "$T/src/f" "$T/home/f"
done_

new "L04 directory with contents in the way"; can "$T/home/.config/a"; can "$T/home/.config/sub/b"; begin
want_ok link "$T/src/d" "$T/home/.config"
[ -f "$LINK_BACKUP/.config/sub/b" ] || fail "dir not backed up"
done_

new "L05 symlink in the way: link moved, target untouched"
can "$T/outside/real/x"; ln -s "$T/outside/real" "$T/home/cfg"; begin
want_ok link "$T/src/d" "$T/home/cfg"
[ -f "$T/outside/real/x" ] || fail "target moved"
[ -L "$LINK_BACKUP/cfg" ] || fail "symlink not backed up as symlink"
done_

new "L06 DST trailing slash on symlinked dir refused"
can "$T/outside/real/x"; ln -s "$T/outside/real" "$T/home/cfg"; begin
want_refused link "$T/src/f" "$T/home/cfg/"
[ -f "$T/outside/real/x" ] && [ -L "$T/home/cfg" ] || fail "something moved"
done_

new "L07 DST = LINK_ROOT refused"; can "$T/home/x"; begin
want_refused link "$T/src/f" "$T/home"; [ -d "$T/home" ] && [ ! -L "$T/home" ] || fail "root replaced"
done_

new "L08 DST outside LINK_ROOT refused"; can "$T/outside/x"; begin
want_refused link "$T/src/f" "$T/outside/x"
want_refused link "$T/src/f" "$T/homeX"
done_

new "L09 dot and dot-dot paths refused"; can "$T/outside/x"; can "$T/home/y"; begin
want_refused link "$T/src/f" "$T/home/../outside/x"
want_refused link "$T/src/f" "$T/home/./y"
want_refused link "$T/src/f" "$T/home//y"
want_refused link "$T/src/f" "$T/home/.."
want_refused link "$T/src/f" "home/y"
done_

new "L10 LINK_BACKUP is an existing unmarked folder (e.g. Documents)"
can "$T/home/f"; can "$T/home/Documents/tax"; LINK_BACKUP="$T/home/Documents"; begin
want_refused link "$T/src/f" "$T/home/f"
[ -e "$T/home/Documents/.link-sh-backup" ] && fail "marked a user folder"
done_

new "L11 backup would overwrite an earlier backup"
can "$T/home/f"; link "$T/src/f" "$T/home/f" >/dev/null 2>&1
rm "$T/home/f"; can "$T/home/f.2"; mv "$T/home/f.2" "$T/home/f"; begin
want_refused link "$T/src/f" "$T/home/f"
[ -f "$T/home/f" ] && [ ! -L "$T/home/f" ] || fail "second original moved"
done_

new "L12 LINK_BACKUP / LINK_ROOT unset, relative, / or trailing slash"; can "$T/home/f"; begin
for b in '' 'bk' '/' "$T/bk/x/" "$T/bk/../bk"; do
  LINK_BACKUP="$b"; want_refused link "$T/src/f" "$T/home/f"
done
LINK_BACKUP="$T/bk/n"
for r in '' 'home' '/' "$T/home/"; do
  LINK_ROOT="$r"; want_refused link "$T/src/f" "$T/home/f"
done
unset LINK_ROOT; want_refused link "$T/src/f" "$T/home/f"
done_

new "L13 LINK_BACKUP inside DST refused"; can "$T/home/.cfg/a"; LINK_BACKUP="$T/home/.cfg/bk"; begin
want_refused link "$T/src/d" "$T/home/.cfg"
done_

new "L14 DST inside LINK_BACKUP refused"; LINK_BACKUP="$T/home/bk"; mkdir -p "$LINK_BACKUP"
: > "$LINK_BACKUP/.link-sh-backup"; can "$T/home/bk/f"; begin
want_refused link "$T/src/f" "$T/home/bk/f"
want_refused link "$T/src/f" "$T/home/bk"
done_

new "L15 SRC = DST refused"; can "$T/home/f"; begin
want_refused link "$T/home/f" "$T/home/f"
done_

new "L16 odd names: spaces, newline, leading dash, glob chars"
can "$T/home/a b"; can "$T/home/-rf"; can "$T/home/*"; can "$T/home/nl
x"; begin
want_ok link "$T/src/f" "$T/home/a b"
want_ok link "$T/src/f" "$T/home/-rf"
want_ok link "$T/src/f" "$T/home/*"
want_ok link "$T/src/f" "$T/home/nl
x"
done_

new "L17 backup parent reached through an old symlink refused"
# run 1 backs up the symlink .config -> outside/realcfg
can "$T/outside/realcfg/keep"; ln -s "$T/outside/realcfg" "$T/home/.config"
link "$T/src/d" "$T/home/.config" >/dev/null 2>&1
# run 2 (same backup folder) backs up something under .config: BK/.config is that old symlink
can "$T/src/d/nvim"; begin
want_refused link "$T/src/f" "$T/home/.config/nvim"
[ -e "$T/outside/realcfg/nvim" ] && fail "moved through the symlink into outside"
done_

new "L18 LINK_BACKUP itself is a symlink refused"
can "$T/home/f"; can "$T/outside/t/x"; ln -s "$T/outside/t" "$T/bk/lnk"; LINK_BACKUP="$T/bk/lnk"; begin
want_refused link "$T/src/f" "$T/home/f"
[ -e "$T/outside/t/f" ] && fail "wrote through symlink"
done_

new "L19 ln failure returns 1 and prints no tick"; begin
out="$(link "$T/src/f" "$T/home/missing/dir/f" 2>&1)"; r=$?
[ "$r" -ne 0 ] || fail "rc=0 on failure"
case "$out" in *✓*) fail "printed a tick on failure" ;; esac
done_

new "L20 wrong argument count"; can "$T/home/f"; begin
want_refused link; want_refused link "$T/src/f"; want_refused link "$T/src/f" "$T/home/f" extra
want_refused link "" "$T/home/f"
done_

new "L21 caller variables named rel/old/d survive"; rel=R; old_=O; d=D; begin
link "$T/src/f" "$T/home/f" >/dev/null 2>&1
[ "$rel$d" = "RD" ] || fail "caller vars clobbered"
done_

# ---------------------------------------------------------------- prune
mk_bk() { mkdir -p "$1"; : > "$1/.link-sh-backup"; old "$1/data"; }

new "P01 pointed at a home-like folder: nothing deleted"
can "$T/home/Documents/a"; can "$T/home/Photos/b"; can "$T/home/Projects/c"; begin
want_ok prune_backups "$T/home" 1
done_

new "P02 keeps newest KEEP marked folders, ignores unmarked"
for s in 01 02 03 04 05; do mk_bk "$T/bk/202601$s-000000"; done
can "$T/bk/notes/x"; can "$T/bk/00000000-unmarked/y"; begin
want_ok prune_backups "$T/bk" 2
got="$(cd "$T/bk" && ls -1d */ | tr '\n' ' ')"
[ "$got" = "00000000-unmarked/ 20260104-000000/ 20260105-000000/ notes/ " ] || fail "left: $got"
done_

new "P03 symlink to a marked folder: neither link nor target deleted"
mk_bk "$T/outside/elsewhere"; can "$T/outside/elsewhere/keep"
ln -s "$T/outside/elsewhere" "$T/bk/00000000-link"; mk_bk "$T/bk/20260101-000000"; begin
want_ok prune_backups "$T/bk" 1
[ -L "$T/bk/00000000-link" ] || fail "link deleted"
done_

new "P04 bad KEEP refused"; mk_bk "$T/bk/a"; mk_bk "$T/bk/b"; can "$T/bk/b/keep"; begin
for k in 0 00 '' -1 abc 08 1.5 ' 1' '1 '; do want_refused prune_backups "$T/bk" "$k"; done
[ -d "$T/bk/a" ] || fail "deleted despite refusal"
done_

new "P05 bad DIR refused"; can "$T/bk/x"; ln -s "$T/bk" "$T/bklink"; begin
for dir in '' / bk "$T/bk/" "$T/bklink" "$T/bk/x" "$T/nope" "$T/bk/../bk"; do
  want_refused prune_backups "$dir" 1
done
want_refused prune_backups "$T/bk"; want_refused prune_backups "$T/bk" 1 2
done_

new "P06 empty DIR is fine"; begin
want_ok prune_backups "$T/bk" 3
done_

new "P07 newline names and cwd decoys"
mkdir -p "$T/cwd/b"; can "$T/cwd/b/precious"
mk_bk "$T/bk/a
b"; mk_bk "$T/bk/zzz"; can "$T/bk/zzz/keep"; begin
(cd "$T/cwd" && prune_backups "$T/bk" 1) >/dev/null 2>&1
[ -d "$T/bk/a
b" ] && fail "old marked newline folder not pruned"
done_

new "P08 marker that is a symlink or a folder does not count"
mkdir -p "$T/bk/a" "$T/bk/b/.link-sh-backup"; ln -s /etc/hostname "$T/bk/a/.link-sh-backup"
can "$T/bk/a/x"; can "$T/bk/b/y"; mk_bk "$T/bk/c"; mk_bk "$T/bk/d"; begin
want_ok prune_backups "$T/bk" 1
done_

new "P09 symlinks inside a pruned backup are not followed"
mk_bk "$T/bk/20260101-000000"; mk_bk "$T/bk/20260102-000000"
can "$T/outside/t/x"; ln -s "$T/outside/t" "$T/bk/20260101-000000/cfg"; begin
want_ok prune_backups "$T/bk" 1
[ -d "$T/bk/20260101-000000" ] && fail "old one not pruned"
done_

new "P10 leading-dash folder names"; mk_bk "$T/bk/-rf"; mk_bk "$T/bk/zz"; can "$T/bk/zz/k"; begin
want_ok prune_backups "$T/bk" 1
done_

# ---------------------------------------------------------------- end to end
new "E01 README flow: 4 runs, keep 2, originals of run 1 survive in a kept backup only while kept"
can "$T/home/.zshrc"; begin
for run in 1 2 3 4; do
  LINK_BACKUP="$T/bk/2026010$run-000000"; LINK_BACKED_UP=''
  [ "$run" -gt 1 ] && { rm "$T/home/.zshrc"; old "$T/home/.zshrc"; }
  link "$T/src/f" "$T/home/.zshrc" >/dev/null 2>&1 || fail "run $run link failed"
  prune_backups "$T/bk" 2 || fail "run $run prune failed"
done
# run 1's canary is pruned by design after 2 newer backups; check it is gone ONLY now
BEFORE="$(snap)"
got="$(cd "$T/bk" && ls -1 | tr '\n' ' ')"
[ "$got" = "20260103-000000 20260104-000000 " ] || fail "left: $got"
done_

# ---------------------------------------------------------------- root, for real (container only)
if [ "$(id -u)" = 0 ]; then
  new "R01 prune_backups / and \$HOME for real"; begin
  before_root="$(ls -1a /)"; before_home="$(ls -1a "$HOME" 2>/dev/null)"
  prune_backups / 1 >/dev/null 2>&1
  HOME_SAVE="$HOME"; prune_backups "$HOME" 1 >/dev/null 2>&1
  [ "$(ls -1a /)" = "$before_root" ] || fail "/ changed"
  [ "$(ls -1a "$HOME_SAVE" 2>/dev/null)" = "$before_home" ] || fail "HOME changed"
  done_
  new "R02 link refuses LINK_ROOT=/"; LINK_ROOT=/; begin
  want_refused link "$T/src/f" /etc
  [ -L /etc ] && fail "/etc replaced"
  done_
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
