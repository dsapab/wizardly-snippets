# link.sh: symlink files into place, backing up whatever is in the way.
# Source it after output.sh (it calls ok and warn). POSIX sh, don't run it.
#
# Set before calling link (both absolute paths):
#   LINK_ROOT    folder the links go into (names are shown relative to it)
#   LINK_BACKUP  folder for this run's backups. It must not exist yet, or must be
#                one link created earlier. Use a fresh timestamped folder per run,
#                e.g. ~/.dotfiles-backups/$(date +%Y%m%d-%H%M%S)
# After the run, LINK_BACKED_UP is 1 if anything was moved.
#
# Safety rules, so nothing is ever deleted or overwritten by mistake:
#   - link never deletes. It moves what is in the way into LINK_BACKUP, and refuses
#     (returns 1) rather than overwrite an existing backup.
#   - link only touches paths strictly inside LINK_ROOT, with no trailing slash
#     and no . or .. parts.
#   - link marks each backup folder it creates with a .link-sh-backup file.
#     prune_backups only deletes folders that carry that mark, so pointing it at
#     the wrong folder deletes nothing.
# Internal variables start with _link_ because POSIX sh has no local.

LINK_BACKED_UP=''
_LINK_MARK='.link-sh-backup'

_link_err() { printf 'link.sh: %s\n' "$1" >&2; }

# _link_bad_path PATH: true if PATH is not absolute, ends in /, or has . or .. parts.
_link_bad_path() {
  case "$1" in
    /*) ;;
    *) return 0 ;;
  esac
  case "$1/" in
    */./*|*/../*|*//*) return 0 ;;
  esac
  case "$1" in
    */) return 0 ;;
  esac
  return 1
}

# _link_phys DIR: print DIR's physical path (symlinks resolved), fail if not a dir.
_link_phys() { (cd -P -- "$1" 2>/dev/null && pwd -P); }

# link SRC DST: symlink DST -> SRC. Leaves a correct link alone; backs up anything else.
link() {
  if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
    _link_err "usage: link SRC DST"; return 1
  fi
  for _link_v in LINK_ROOT LINK_BACKUP; do
    eval "_link_p=\${$_link_v:-}"
    if [ -z "$_link_p" ] || _link_bad_path "$_link_p" || [ "$_link_p" = / ]; then
      _link_err "$_link_v must be an absolute path other than / (got '$_link_p')"; return 1
    fi
  done
  if _link_bad_path "$2"; then
    _link_err "DST must be absolute, with no trailing / and no . or .. parts: '$2'"; return 1
  fi
  case "$2" in
    "$LINK_ROOT"/?*) ;;
    *) _link_err "DST must be inside LINK_ROOT ($LINK_ROOT): '$2'"; return 1 ;;
  esac
  case "$2/" in
    "$LINK_BACKUP"/*) _link_err "DST is inside LINK_BACKUP: '$2'"; return 1 ;;
  esac
  case "$LINK_BACKUP/" in
    "$2"/*) _link_err "LINK_BACKUP is inside DST: '$2'"; return 1 ;;
  esac
  if [ "$1" = "$2" ]; then
    _link_err "SRC and DST are the same: '$2'"; return 1
  fi

  _link_rel="${2#"$LINK_ROOT"/}"
  if [ -L "$2" ] && [ "$(readlink "$2")" = "$1" ]; then
    ok "$_link_rel (already linked)"
    return 0
  fi

  if [ -e "$2" ] || [ -L "$2" ]; then
    # Create the backup folder on first use and mark it, or accept one we marked before.
    if [ -L "$LINK_BACKUP" ]; then
      _link_err "LINK_BACKUP is a symlink, refusing: $LINK_BACKUP"; return 1
    elif [ -d "$LINK_BACKUP" ]; then
      if [ ! -f "$LINK_BACKUP/$_LINK_MARK" ]; then
        _link_err "LINK_BACKUP exists and was not made by link.sh, refusing: $LINK_BACKUP"; return 1
      fi
    elif [ -e "$LINK_BACKUP" ]; then
      _link_err "LINK_BACKUP exists and is not a folder: $LINK_BACKUP"; return 1
    else
      mkdir -p -- "$LINK_BACKUP" && : > "$LINK_BACKUP/$_LINK_MARK" || {
        _link_err "cannot create $LINK_BACKUP"; return 1; }
    fi

    _link_bk="$LINK_BACKUP/$_link_rel"
    if [ -e "$_link_bk" ] || [ -L "$_link_bk" ]; then
      _link_err "backup already exists, refusing to overwrite: $_link_bk"; return 1
    fi
    mkdir -p -- "$(dirname -- "$_link_bk")" || return 1
    # The backup's parent must really be inside LINK_BACKUP, not reached through a
    # symlink an earlier backup left behind.
    _link_bkroot="$(_link_phys "$LINK_BACKUP")" || return 1
    _link_bkdir="$(_link_phys "$(dirname -- "$_link_bk")")" || return 1
    case "$_link_bkdir/" in
      "$_link_bkroot"/*) ;;
      *) _link_err "backup path leaves LINK_BACKUP through a symlink: $_link_bk"; return 1 ;;
    esac

    mv -- "$2" "$_link_bk" || { _link_err "could not move $2 to backup"; return 1; }
    if [ -e "$2" ] || [ -L "$2" ] || { [ ! -e "$_link_bk" ] && [ ! -L "$_link_bk" ]; }; then
      _link_err "move to backup did not complete: $2"; return 1
    fi
    LINK_BACKED_UP=1
    warn "$_link_rel moved to backup"
  fi

  ln -s -- "$1" "$2" || { _link_err "could not create link $2"; return 1; }
  ok "$_link_rel"
}

# prune_backups DIR KEEP: keep the KEEP newest backup folders in DIR, delete the rest.
# Only folders link marked as backups count; anything else in DIR is left alone.
# Folder names must sort oldest to newest, e.g. a timestamp like 20261213-015300.
prune_backups() {
  if [ "$#" -ne 2 ]; then
    _link_err "usage: prune_backups DIR KEEP"; return 1
  fi
  if _link_bad_path "$1" || [ "$1" = / ] || [ -L "$1" ] || [ ! -d "$1" ]; then
    _link_err "DIR must be an absolute path to a real folder other than /: '$1'"; return 1
  fi
  case "$2" in
    ''|0*|*[!0-9]*) _link_err "KEEP must be a whole number of 1 or more, got '$2'"; return 1 ;;
  esac

  # zsh aborts on a glob with no matches; make it expand to itself instead.
  if [ -n "${ZSH_VERSION:-}" ]; then setopt localoptions nonomatch; fi

  # Globs expand in sorted order, so the oldest come first. Count, then delete
  # all but the last KEEP. No ls parsing, so odd names (newlines) are safe.
  _link_n=0
  for _link_d in "$1"/*; do
    if [ -d "$_link_d" ] && [ ! -L "$_link_d" ] && [ -f "$_link_d/$_LINK_MARK" ] && [ ! -L "$_link_d/$_LINK_MARK" ]; then
      _link_n=$((_link_n + 1))
    fi
  done
  _link_drop=$((_link_n - $2))
  for _link_d in "$1"/*; do
    [ "$_link_drop" -gt 0 ] || break
    if [ -d "$_link_d" ] && [ ! -L "$_link_d" ] && [ -f "$_link_d/$_LINK_MARK" ] && [ ! -L "$_link_d/$_LINK_MARK" ]; then
      rm -rf -- "$_link_d"
      _link_drop=$((_link_drop - 1))
    fi
  done
}
