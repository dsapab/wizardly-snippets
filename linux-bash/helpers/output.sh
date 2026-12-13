# output.sh: status lines for install scripts. Source it, don't run it. POSIX sh.
# Colours only when writing to a terminal.

if [ -t 1 ]; then
  BOLD="$(printf '\033[1m')"; DIM="$(printf '\033[2m')"; GREEN="$(printf '\033[32m')"
  CYAN="$(printf '\033[36m')"; YELLOW="$(printf '\033[33m')"; RESET="$(printf '\033[0m')"
else
  BOLD='' DIM='' GREEN='' CYAN='' YELLOW='' RESET=''
fi

title() { printf '%s%s%s%s  %s%s%s\n' "$BOLD" "$CYAN" "$1" "$RESET" "$DIM" "$2" "$RESET"; }
step()  { printf '\n%s==>%s %s\n' "$CYAN$BOLD" "$RESET" "$1"; }
ok()    { printf '    %s✓%s %s\n' "$GREEN" "$RESET" "$1"; }
warn()  { printf '    %s!%s %s\n' "$YELLOW" "$RESET" "$1"; }
note()  { printf '    %s%s%s\n' "$DIM" "$1" "$RESET"; }
all_set() { printf '\n%s%s✓ All set.%s\n' "$BOLD" "$GREEN" "$RESET"; }
