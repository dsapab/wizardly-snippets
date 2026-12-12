# Docker

# Index
- [Run Docker commands on Apple container](#run-docker-commands-on-apple-container)
  - [Why Apple container](#why-apple-container)
  - [When to skip it](#when-to-skip-it)
  - [Install Apple container](#install-apple-container)
  - [Add the docker shim](#add-the-docker-shim)
  - [Switch between Apple container, Podman and Docker](#switch-between-apple-container-podman-and-docker)
  - [Try it](#try-it)
- [Basic docker workflow and push to AWS ECR](#basic-docker-workflow-and-push-to-aws-ecr)


## Run Docker commands on Apple container

Apple has its own container runtime for macOS, called [`container`](https://github.com/apple/container). It runs standard OCI images, the same format Docker builds and pushes, so anything on Docker Hub, GHCR or ECR runs as is and your Dockerfiles build unchanged.

The CLI is where it differs. Most commands match Docker's, but 12 live under a different name or a subcommand (`docker ps` is `container ls`, `docker images` is `container image ls`, `docker push` is `container image push`). After years of typing `docker`, I'm not retraining my fingers, and I don't want to rewrite every snippet in this repo either.

So I wrote a zsh function called `docker` that translates those 12 and passes everything else through untouched, flags included. You keep typing `docker run`, `docker build` and `docker push`, and Apple's runtime does the work. The [ECR workflow below](#basic-docker-workflow-and-push-to-aws-ecr) runs through it without a single edit. It's off by default, and one variable turns it on.


### Why Apple container

- Every container gets its own lightweight VM. Podman, Colima, OrbStack and Docker Desktop share one VM, and one kernel, across all your containers.
- No big VM idles in the background holding your RAM. Memory goes to running containers and comes back when they stop.
- Each container gets its own IP (shown by `docker ps`), so `http://<ip>:8000` works without publishing a port.
- It's free and open source (Apache 2.0). Docker Desktop needs a paid plan past 250 employees or $10 million in revenue.


### When to skip it

Great for single images, wrong if your day revolves around Compose.

- No Compose of its own. The shim hands `docker compose` to a running Docker daemon or to Podman, so you need one of those for multi-service stacks.
- No `/var/run/docker.sock`, which rules out Testcontainers, VS Code Dev Containers and `docker.from_env()`.
- No Intel Macs.

If any of those hit you, run Podman alongside. That's my setup. With `DOCKER_BACKEND=auto`, Apple container runs single containers and `docker compose` goes to Podman, with nothing to flip. Set `DOCKER_BACKEND=podman` to send every command to Podman instead.

[Podman](https://podman.io) is Apache 2.0, backed by Red Hat and part of the CNCF since 2025. It runs containers rootless and without a daemon. Install it with `docker-compose`, the Compose provider `podman compose` prefers, then create and start its VM:
```bash
brew install podman docker-compose
```
```bash
podman machine init && podman machine start
```

After a reboot, `podman machine start` is enough.

#### Alternatives

If you'd rather run a real Docker daemon, `auto` hands every command to it while it's up, Compose included.

[Colima](https://github.com/abiosoft/colima) runs Docker Engine in a small VM. It's free and open source (MIT), though it rests mostly on one maintainer:
```bash
brew install docker colima docker-compose
```
```bash
colima start --vm-type vz --vz-rosetta --cpu 4 --memory 8
```

On the `docker` backend, Homebrew's Compose plugin needs one extra line before `docker compose` finds it. Add this to `~/.docker/config.json`, or merge the key in if the file already exists:
```json
{
  "cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"]
}
```

[OrbStack](https://orbstack.dev) is the easiest of the lot, with the daemon, CLI and Compose in one app. It's free for personal use only.


### Install Apple container

Needs Apple silicon and macOS 26+. Tested on macOS 27 with `container` 1.7.1.

Official docs are in [apple/container](https://github.com/apple/container). Check its [command reference](https://github.com/apple/container/blob/main/docs/command-reference.md) if a flag breaks after an upgrade.

Install it with Homebrew:
```bash
brew install container
```

Or run the signed `.pkg` from the [releases page](https://github.com/apple/container/releases).

Start the service, and say yes when it offers a default kernel:
```bash
container system start
```

Check it's up:
```bash
container system status
```


### Add the docker shim

The shim lives in [`zsh-setup/.zsh/docker.zsh`](../zsh-setup/.zsh/docker.zsh), and its header comment lists every option and command it translates. If you use my [ZSH setup](../zsh-setup), it's already installed and loaded by `.zshrc` (re-run the installer if you set up before it existed). It ships switched off, so `docker` stays the real Docker CLI until you opt in. Add this to `~/.zsh/config.zsh`:
```zsh
DOCKER_BACKEND=auto
```

Without ZSH setup, download the file:
```bash
mkdir -p ~/.zsh && curl -fsSL https://raw.githubusercontent.com/dsapab/wizardly-snippets/main/zsh-setup/.zsh/docker.zsh -o ~/.zsh/docker.zsh
```

Then add these two lines to `~/.zshrc`, in this order, so your setting wins over the file's default:
```zsh
DOCKER_BACKEND=auto
source ~/.zsh/docker.zsh
```

Reload your shell to pick it up:
```bash
exec zsh
```

An alias can't do this. `alias docker=container` only swaps the first word, so `docker ps` becomes `container ps` and fails.

The function only exists when Apple container or Podman is installed. Without either, `docker` is the plain Docker CLI whatever `DOCKER_BACKEND` says.


### Switch between Apple container, Podman and Docker

`DOCKER_BACKEND` decides where each `docker` command goes. It's read on every call, so a change applies straight away with no reload.

| Value | Runs |
|---|---|
| `docker` (default) | Always the real Docker CLI, so the shim is off |
| `auto` | The real Docker if its CLI is installed and its daemon answers, otherwise Apple container |
| `container` | Always Apple container |
| `podman` | Always the `podman` CLI. It takes Docker's commands and flags as they are, so nothing is translated, and `docker compose` becomes `podman compose` |

`auto` finds the daemon the same way the Docker CLI does. It checks `$DOCKER_HOST` first, then the active `docker context`, then `/var/run/docker.sock`. Colima, OrbStack, Docker Desktop and Rancher Desktop all register a context when they start, so none of them needs special handling. Podman doesn't register one. It only counts if `podman-mac-helper` links its socket to `/var/run/docker.sock` or you point `DOCKER_HOST` at it, which is why it gets its own backend. Run `colima start` and `docker` goes to Colima. Run `colima stop` and you're back on Apple container.

It also connects to the socket rather than trusting the file, because a socket file can outlive the daemon that made it. The check runs on every call and takes well under a millisecond. A `tcp://` or `ssh://` `DOCKER_HOST` counts as up without a check, since you only set one of those on purpose.

Set your choice in `~/.zsh/config.zsh`, which loads before the shim:
```zsh
DOCKER_BACKEND=auto
```

Override it for one command:
```bash
DOCKER_BACKEND=docker docker ps
```

Or for the rest of the session:
```bash
export DOCKER_BACKEND=container
```

Apple container has no Compose, so on `auto` and `container`, `docker compose` goes to the first of these that works:

1. The real Docker CLI, if its daemon answers (Colima, OrbStack, Docker Desktop).
2. `podman compose`, if Podman is installed. Start its VM first with `podman machine start`.
3. The real Docker CLI anyway, so you get Docker's own error explaining what's missing.

In practice, with Podman installed and no Docker daemon, `auto` runs single containers on Apple container and Compose stacks on Podman, with no setting to flip. On the `docker` and `podman` backends, `docker compose` simply goes to that CLI.

On `auto` and `container`, when the Docker side handles Compose, the shim uses the standalone `docker-compose` binary if it's installed, so the `cliPluginsExtraDirs` step above is only needed on the `docker` backend.

Typing `docker-compose` (with the hyphen) routes the same way as `docker compose`. The exception is the `docker` backend, where the shim is off and the real binary runs untouched.

To skip the shim entirely, use `command docker ...` or `command container ...`. In zsh, `\docker` only skips aliases, so it still hits the function.


### Try it

Check the shim is active (zsh should say `docker: function`):
```bash
whence -w docker
```

Open a Python REPL from Docker Hub:
```bash
docker run -it --rm docker.io/library/python:3.12 python
```

Use the full `docker.io/library/...` name if a short one fails.

Build and run an image from the current folder:
```bash
docker build -t myapp .
```
```bash
docker run -d --name myapp -p 8000:8000 myapp
```

Builds default to `arm64`. Deploying to `amd64`? Build for it, or native Python wheels will blow up in prod:
```bash
docker build --platform linux/amd64 -t myapp .
```


## Basic docker workflow and push to AWS ECR
1. Log in into ECR

Please replace the ```<AWS_REGION>``` and ```<AWS_URI>``` placeholders with the proper values. In successive commands, we will using ```123456789123.dkr.ecr.us-east-1.amazonaws.com/test-image``` as the URI sample.
```
aws ecr get-login-password --region <AWS_REGION> | docker login --username AWS --password-stdin <AWS_URI>
```
2. Build the docker image
```
docker build --tag 123456789123.dkr.ecr.us-east-1.amazonaws.com/test-image .
```
3. Push it to ECR
```
docker push 123456789123.dkr.ecr.us-east-1.amazonaws.com/test-image
```
4. Pull the image that has just been uploaded
```
docker pull 123456789123.dkr.ecr.us-east-1.amazonaws.com/test-image:latest
```
