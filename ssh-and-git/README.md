# SSH and Git

Multi-account GitHub setup on one machine: separate SSH auth keys, separate SSH signing keys, folder-based Git identities, and global Git hooks to enforce boundaries.

> Written for macOS (Keychain). On Linux, drop `UseKeychain` and `AddKeysToAgent` from `~/.ssh/config` and omit `--apple-use-keychain` from `ssh-add`.

# Automated setup

`ssh-and-git/automation/ssh-setup.sh` does sections 1 to 6 below in one run. It is idempotent, so running it again is safe.

Export at least one account pair. Both pairs are fine. A pair with only one of its two variables set exits with an error.

```sh
export WORK_NAME="Your Name"
export WORK_EMAIL="you@company.example"
export PERSONAL_NAME="Your Name"
export PERSONAL_EMAIL="1234567+youruser@users.noreply.github.com"
```
```
curl -fsSL https://raw.githubusercontent.com/dsapab/wizardly-snippets/main/ssh-and-git/automation/ssh-setup.sh | sh
```

To skip the pause for uploading keys, add `-s -- --no-prompt` after `sh`. The script needs a terminal for the passphrase prompts, which it reads directly from `/dev/tty`.

What it does:
- Creates the auth and signing `ed25519` keys for each account. Existing keys are kept.
- Adds a marked block to `~/.ssh/config` and `~/.gitconfig`, plus per-account identity files.
- Installs the `pre-commit` and `pre-push` hooks from [`automation/hooks/`](automation/hooks/), filled in with your emails.
- Loads the keys into the agent, prints the public keys to add on GitHub, and runs checks.

Re-running is safe. Correct files are left alone. Anything it replaces is copied to `~/.ssh-setup-backups/` first. Running with only one pair removes the other account's lines from those blocks, so its hooks block commits until you run with both pairs again. A damaged block stops the run.

The script is short. Read [`automation/ssh-setup.sh`](automation/ssh-setup.sh) and adapt it to your setup.

Notes:
- The GitHub login check uses `StrictHostKeyChecking=accept-new`. The first connection to `github.com` records its host key without a prompt. Compare it with GitHub's published fingerprints if you need certainty.
- Helpers (`output.sh`, `link.sh`) and hook templates are downloaded from `https://raw.githubusercontent.com/dsapab/wizardly-snippets/main/`.
- On Linux, the `UseKeychain` and `AddKeysToAgent` lines are left out automatically.

# Index
- [Automated setup](#automated-setup)
- [Layout](#layout)
- [1. Generate keys](#1-generate-keys)
- [2. SSH config](#2-ssh-config)
- [3. Load and register keys](#3-load-and-register-keys)
- [4. Remotes](#4-remotes)
- [5. Git identity and SSH signing](#5-git-identity-and-ssh-signing)
- [6. Global Git security hooks](#6-global-git-security-hooks)
- [7. Troubleshooting](#7-troubleshooting)

## Layout

| | Work | Personal |
|---|---|---|
| SSH host | `git@github.com` | `git@github.com-personal` |
| Auth key | `~/.ssh/id_ed25519_github_work` | `~/.ssh/id_ed25519_github_personal` |
| Signing key | `~/.ssh/id_ed25519_signing_work` | `~/.ssh/id_ed25519_signing_personal` |
| Directory | `~/Workspace/` | `~/PERSONAL-Workspace/` |
| Commit email | `you@company.example` | `ID+user@users.noreply.github.com` |

## 1. Generate keys

Generate four separate `ed25519` keys (auth and signing are never shared across accounts or roles). Set a passphrase on every key.

```bash
# Auth keys
ssh-keygen -t ed25519 -C "you@company.example" -f ~/.ssh/id_ed25519_github_work
ssh-keygen -t ed25519 -C "ID+user@users.noreply.github.com" -f ~/.ssh/id_ed25519_github_personal

# Signing keys
ssh-keygen -t ed25519 -C "you@company.example" -f ~/.ssh/id_ed25519_signing_work
ssh-keygen -t ed25519 -C "ID+user@users.noreply.github.com" -f ~/.ssh/id_ed25519_signing_personal

chmod 600 ~/.ssh/id_ed25519_github_* ~/.ssh/id_ed25519_signing_*
```

- **Optional upgrade**: If you use a FIDO2 hardware key (e.g. YubiKey), `-t ed25519-sk` keeps the private key on the device and requires a touch per auth/signature.
- **Legacy fallback**: Use `-t rsa -b 4096` only for older hosts that reject `ed25519`.
- Keep `ForwardAgent` off so remote hosts cannot use keys loaded in `ssh-agent`.

## 2. SSH config

Add to `~/.ssh/config`:

```ssh-config
# Personal (git@github.com-personal:user/repo.git)
Host github.com-personal
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_ed25519_github_personal
  IdentitiesOnly yes
  AddKeysToAgent yes
  UseKeychain yes

# Work (git@github.com:org/repo.git)
Host github.com
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_ed25519_github_work
  IdentitiesOnly yes
  AddKeysToAgent yes
  UseKeychain yes
```

Lock permissions and verify resolution:

```bash
chmod 600 ~/.ssh/config
ssh -G github.com | grep -iE '^(hostname|user|identityfile|identitiesonly) '
ssh -G github.com-personal | grep -iE '^(hostname|user|identityfile|identitiesonly) '
```

`IdentitiesOnly yes` prevents `ssh-agent` from offering the wrong account's key.

## 3. Load and register keys

Load auth keys into Keychain:

```bash
ssh-add --apple-use-keychain ~/.ssh/id_ed25519_github_work
ssh-add --apple-use-keychain ~/.ssh/id_ed25519_github_personal
```

Copy each public key and add it to the matching GitHub account at [github.com/settings/keys](https://github.com/settings/keys) (**New SSH key**):

```bash
# Add as Authentication Keys
pbcopy < ~/.ssh/id_ed25519_github_work.pub
pbcopy < ~/.ssh/id_ed25519_github_personal.pub

# Add as Signing Keys (SSH key -> Key type: Signing Key, not GPG)
pbcopy < ~/.ssh/id_ed25519_signing_work.pub
pbcopy < ~/.ssh/id_ed25519_signing_personal.pub
```

Test both accounts (non-zero exit is normal; check the username in `Hi <username>!`):

```bash
ssh -T git@github.com
ssh -T git@github.com-personal
```

## 4. Remotes

With the `insteadOf` rewrite in `~/.gitconfig-personal` (see section 5), plain `git@github.com:` URLs automatically use `github.com-personal` inside `~/PERSONAL-Workspace/`:

```bash
# Work
git clone git@github.com:your-org/repo.git ~/Workspace/repo

# Personal (automatically rewritten to github.com-personal)
git clone git@github.com:your-user/repo.git ~/PERSONAL-Workspace/repo

# Or specify the alias explicitly / fix an existing personal repo
git remote set-url origin git@github.com-personal:your-user/repo.git
```

## 5. Git identity and SSH signing

Create both directories:

```bash
mkdir -p ~/Workspace ~/PERSONAL-Workspace
```

`~/.gitconfig` (note the trailing slashes on `gitdir:`):

```gitconfig
[gpg]
	format = ssh
[commit]
	gpgsign = true
[includeIf "gitdir:~/Workspace/"]
	path = ~/.gitconfig-work
[includeIf "gitdir:~/PERSONAL-Workspace/"]
	path = ~/.gitconfig-personal
```

`~/.gitconfig-work`:

```gitconfig
[user]
	name = Work Name
	email = you@company.example
	signingkey = ~/.ssh/id_ed25519_signing_work.pub
```

`~/.gitconfig-personal` (use GitHub's noreply address from **Settings → Emails**; the `insteadOf` block rewrites plain `git@github.com:` URLs to `git@github.com-personal:` inside `~/PERSONAL-Workspace/`):

```gitconfig
[user]
	name = Your Name
	email = 1234567+youruser@users.noreply.github.com
	signingkey = ~/.ssh/id_ed25519_signing_personal.pub

[url "git@github.com-personal:"]
	insteadOf = git@github.com:
```

Verify from inside a repo:

```bash
git config --show-origin user.name
git config --show-origin user.email
git config --show-origin user.signingkey
git log -1 --show-signature
```

## 6. Global Git security hooks

Use `core.hooksPath` to enforce directory-to-identity boundaries, remote host matching, and basic secret/key checks across every repo on the machine.

```bash
mkdir -p ~/.git-hooks
git config --global core.hooksPath ~/.git-hooks
```

### `~/.git-hooks/pre-commit`

Enforces:
1. Repos under `~/Workspace/` only commit with the work email and signing key.
2. Repos under `~/PERSONAL-Workspace/` only commit with the personal email and signing key.
3. Repos outside both directories fail closed.
4. Blocks staged private keys, sensitive files, and common token patterns (zero external dependencies).
5. Chains `.git/hooks/pre-commit` if the repo defines one.

```bash
#!/usr/bin/env bash
set -euo pipefail

WORK_DIR="$HOME/Workspace"
PERSONAL_DIR="$HOME/PERSONAL-Workspace"
WORK_EMAIL="you@company.example"
PERSONAL_EMAIL="1234567+youruser@users.noreply.github.com"
WORK_KEY="$HOME/.ssh/id_ed25519_signing_work.pub"
PERSONAL_KEY="$HOME/.ssh/id_ed25519_signing_personal.pub"

REPO_ROOT="$(git rev-parse --show-toplevel)"
EMAIL="$(git config user.email || true)"
SIGNING_KEY="$(git config user.signingkey || true)"
SIGNING_KEY="${SIGNING_KEY/#\~/$HOME}"

# 1. Directory-to-identity guard
case "$REPO_ROOT/" in
  "$WORK_DIR/"*)
    if [[ "$EMAIL" != "$WORK_EMAIL" || "$SIGNING_KEY" != "$WORK_KEY" ]]; then
      echo "BLOCKED: Work repo ($REPO_ROOT) must use work email and signing key." >&2
      echo "  Found email='$EMAIL' signingkey='$SIGNING_KEY'" >&2
      exit 1
    fi
    ;;
  "$PERSONAL_DIR/"*)
    if [[ "$EMAIL" != "$PERSONAL_EMAIL" || "$SIGNING_KEY" != "$PERSONAL_KEY" ]]; then
      echo "BLOCKED: Personal repo ($REPO_ROOT) must use personal email and signing key." >&2
      echo "  Found email='$EMAIL' signingkey='$SIGNING_KEY'" >&2
      exit 1
    fi
    ;;
  *)
    echo "BLOCKED: Repo ($REPO_ROOT) is outside $WORK_DIR and $PERSONAL_DIR." >&2
    exit 1
    ;;
esac

# 2. Sensitive filename check
SENSITIVE_FILES="$(git diff --cached --name-only | grep -iE '(^|/)(id_rsa|id_ed25519|\.env(\..*)?)$|\.(pem|key|p12)$' || true)"
if [[ -n "$SENSITIVE_FILES" ]]; then
  echo "BLOCKED: Sensitive file(s) staged:" >&2
  echo "$SENSITIVE_FILES" >&2
  exit 1
fi

# 3. High-signal secret pattern check (added lines only)
SECRET_PATTERNS='(-----BEGIN (RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9_]{36,}|github_pat_[A-Za-z0-9_]{22,}|xox[baprs]-[0-9A-Za-z-]{10,}|AIza[0-9A-Za-z_-]{35}|sk_live_[0-9A-Za-z]{24,}|sk-(proj-|ant-)[0-9A-Za-z_-]{20,})'
# Only line numbers are printed, so the secret itself is not echoed into the terminal or logs.
MATCHES="$(git diff --cached -U0 | grep -E '^\+[^+]' | grep -nE "$SECRET_PATTERNS" | cut -d: -f1 || true)"
if [[ -n "$MATCHES" ]]; then
  echo "BLOCKED: Possible secret in staged diff, at added line(s): $(echo "$MATCHES" | tr '\n' ' ')" >&2
  echo "Use --no-verify only if this is intentional." >&2
  exit 1
fi

# 4. Chain repo-local pre-commit hook if present
LOCAL_HOOK="$(git rev-parse --git-dir)/hooks/pre-commit"
if [[ -x "$LOCAL_HOOK" ]]; then
  "$LOCAL_HOOK" "$@"
fi
```

### `~/.git-hooks/pre-push`

Enforces that the remote host alias matches the directory (`github.com` vs `github.com-personal`) and verifies outgoing commits carry the expected author email and a signature.

```bash
#!/usr/bin/env bash
set -euo pipefail

WORK_DIR="$HOME/Workspace"
PERSONAL_DIR="$HOME/PERSONAL-Workspace"
WORK_EMAIL="you@company.example"
PERSONAL_EMAIL="1234567+youruser@users.noreply.github.com"

REMOTE_URL="$2"
REPO_ROOT="$(git rev-parse --show-toplevel)"

case "$REPO_ROOT/" in
  "$WORK_DIR/"*)
    EXPECTED_EMAIL="$WORK_EMAIL"
    if [[ "$REMOTE_URL" == *"github.com-personal"* ]]; then
      echo "BLOCKED: Work repo ($REPO_ROOT) cannot push to personal host ($REMOTE_URL)." >&2
      exit 1
    fi
    ;;
  "$PERSONAL_DIR/"*)
    EXPECTED_EMAIL="$PERSONAL_EMAIL"
    if [[ "$REMOTE_URL" != *"github.com-personal"* ]]; then
      echo "BLOCKED: Personal repo ($REPO_ROOT) must push via github.com-personal (found: $REMOTE_URL)." >&2
      exit 1
    fi
    ;;
  *)
    echo "BLOCKED: Repo ($REPO_ROOT) is outside $WORK_DIR and $PERSONAL_DIR." >&2
    exit 1
    ;;
esac

# Verify outgoing commits have the expected email and a signature
ZERO="0000000000000000000000000000000000000000"
while read -r local_ref local_sha remote_ref remote_sha; do
  [[ "$local_sha" == "$ZERO" ]] && continue
  RANGE="${remote_sha}..${local_sha}"
  [[ "$remote_sha" == "$ZERO" ]] && RANGE="$local_sha"

  # Capture first, so a failing git log stops the push instead of passing silently.
  LOG="$(git log --format='%H|%ae' "$RANGE")"
  while IFS='|' read -r sha email; do
    [[ -z "$sha" ]] && continue
    if [[ "$email" != "$EXPECTED_EMAIL" ]]; then
      echo "BLOCKED: Outgoing commit $sha has email '$email' (expected '$EXPECTED_EMAIL')." >&2
      exit 1
    fi
    # Look for the gpgsig header instead of %G?: %G? reports N for a signed commit
    # when no allowed-signers file is configured, which would block every signed push.
    RAW="$(git cat-file -p "$sha")"
    if ! grep -q '^gpgsig' <<< "$RAW"; then
      echo "BLOCKED: Outgoing commit $sha is unsigned." >&2
      exit 1
    fi
  done <<< "$LOG"
done

LOCAL_HOOK="$(git rev-parse --git-dir)/hooks/pre-push"
if [[ -x "$LOCAL_HOOK" ]]; then
  "$LOCAL_HOOK" "$@"
fi
```

Make both hooks executable:

```bash
chmod +x ~/.git-hooks/pre-commit ~/.git-hooks/pre-push
```

> **More exhaustive checks**: Pair these hooks with **GitHub Push Protection** (server-side, built into GitHub). For deeper local scanning or linting, you can also layer dedicated pre-commit tools such as the [`pre-commit`](https://pre-commit.com) framework, `gitleaks`, or `trufflehog`.

## 7. Troubleshooting

- **`Permission denied (publickey)`**: Check `ssh-add -l`; reload with `ssh-add --apple-use-keychain`. Run `ssh -vT git@github.com-personal` to see which key SSH offered.
- **Personal repo pushes as work**: Remote URL uses `git@github.com:` without the `insteadOf` rewrite active. Check `git config --get-regexp '^url\.'` inside the repo, or fix the remote directly with `git remote set-url origin git@github.com-personal:user/repo.git`.
- **Commit fails outside `~/Workspace/` and `~/PERSONAL-Workspace/`**: Expected—no identity/signing key is set globally, and the `pre-commit` hook fails closed. Move the repo into the right directory.
- **`ssh -o BatchMode=yes` fails**: Key has a passphrase and isn't loaded in `ssh-agent` yet. Run `ssh-add --apple-use-keychain` first.
