# Docker

# Index
- [Run Docker commands on Apple container](#run-docker-commands-on-apple-container)
  - [Why Apple container](#why-apple-container)
  - [When to skip it](#when-to-skip-it)
  - [Install Apple container](#install-apple-container)
  - [Add the docker shim](#add-the-docker-shim)
  - [Switch between Apple container and Docker](#switch-between-apple-container-and-docker)
  - [Try it](#try-it)
- [Basic docker workflow and push to AWS ECR](#basic-docker-workflow-and-push-to-aws-ecr)


## Run Docker commands on Apple container

Apple has its own container runtime for macOS, called [`container`](https://github.com/apple/container). It runs standard OCI images, the same format Docker builds and pushes, so anything on Docker Hub, GHCR or ECR runs as is and your Dockerfiles build unchanged.

The CLI is where it differs. Most commands match Docker's, but 12 live under a different name or a subcommand (`docker ps` is `container ls`, `docker images` is `container image ls`, `docker push` is `container image push`). After years of typing `docker`, I'm not retraining my fingers, and I don't want to rewrite every snippet in this repo either.

So I wrote a zsh function called `docker` that translates those 12 and passes everything else through untouched, flags included. You keep typing `docker run`, `docker build` and `docker push`, and Apple's runtime does the work. The [ECR workflow below](#basic-docker-workflow-and-push-to-aws-ecr) runs through it without a single edit. It's off by default, and one variable turns it on.


### Why Apple container

- Every container gets its own lightweight VM. Docker Desktop, OrbStack and Colima share one VM, and one kernel, across all your containers.
- No big VM idles in the background holding your RAM. Memory goes to running containers and comes back when they stop.
- Each container gets its own IP (shown by `docker ps`), so `http://<ip>:8000` works without publishing a port.
- It's free and open source (Apache 2.0). Docker Desktop needs a paid plan past 250 employees or $10 million in revenue.


### When to skip it

Great for single images, wrong if your day revolves around Compose.

- No `docker compose`. An app plus Postgres plus Redis means three containers started by hand.
- No `/var/run/docker.sock`, which rules out Testcontainers, VS Code Dev Containers and `docker.from_env()`.
- No Intel Macs.

If any of those hit you, run a real Docker daemon alongside. With `DOCKER_BACKEND=auto` the shim hands over to it while it's running, and `docker compose` always goes to the real Docker.

I use [Colima](https://github.com/abiosoft/colima), since it's free, open source and lives entirely in Homebrew:
```bash
brew install docker colima docker-compose
```
```bash
colima start --vm-type vz --vz-rosetta --cpu 4 --memory 8
```

Homebrew installs Compose as a CLI plugin that `docker` won't find by itself. Add this to `~/.docker/config.json`, or merge the key in if the file already exists:
```json
{
  "cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"]
}
```

[OrbStack](https://orbstack.dev) is the easier option (daemon, CLI and Compose in one app), free for personal use only.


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

The shim lives in [`zsh-setup/.zsh/docker.zsh`](../zsh-setup/.zsh/docker.zsh). If you use my [ZSH setup](../zsh-setup), it's already installed and loaded by `.zshrc` (re-run the installer if you set up before it existed). It ships switched off, so `docker` stays the real Docker CLI until you opt in. Add this to `~/.zsh/config.zsh`:
```zsh
DOCKER_BACKEND=auto
```

Without ZSH setup, paste the file into `~/.zshrc`. Here it is in full:

```zsh
# ============================================================================
#  ~/.zsh/docker.zsh: Docker shim for Apple container
# ----------------------------------------------------------------------------
#  Lets you type `docker ...` and choose, per call, whether it runs Apple's
#  `container` CLI or the real Docker CLI (Colima, OrbStack, Docker Desktop...).
#
#  Off by default: `docker` stays the real Docker CLI until you opt in by
#  setting DOCKER_BACKEND in ~/.zsh/config.zsh, e.g. DOCKER_BACKEND=auto
#
#  DOCKER_BACKEND picks the backend:
#    auto       real Docker if its CLI is installed and the daemon it would
#               use answers (DOCKER_HOST, else the active docker context,
#               else /var/run/docker.sock), otherwise Apple container.
#               Works with Colima, OrbStack, Docker Desktop, Rancher
#               Desktop and Podman, or anything that registers a context.
#    container  always Apple container
#    docker     always the real Docker CLI (default, the shim is off)
#
#  Flip it for one command:  DOCKER_BACKEND=container docker ps
#  Or for the session:       export DOCKER_BACKEND=auto
#
#  `docker compose` always goes to the real Docker CLI when one is installed,
#  whatever the backend, because Apple container has no Compose.
#
#  On the Apple container backend these subcommands are translated:
#
#    docker ps                    ->  container ls
#    docker images                ->  container image ls
#    docker pull|push|tag         ->  container image pull|push|tag
#    docker save|load             ->  container image save|load
#    docker rmi                   ->  container image rm
#    docker login|logout          ->  container registry login|logout
#    docker info                  ->  container system status
#    docker version               ->  container system version
#    docker container <cmd>       ->  container <cmd>
#
#  Everything else (run, build, exec, logs, stop, rm, volume, network, ...)
#  passes straight through, flags included.
#
#  Only defined when `container` is installed. Without it, `docker` is just
#  the real CLI. Bypass the shim with: command docker ... / command container ...
#  (in zsh, \docker does NOT skip functions, only aliases)
#
#  ~/.zshrc sources this file after ~/.zsh/config.zsh, so your setting there
#  wins. Without zsh-setup, set DOCKER_BACKEND and source this file yourself.
# ============================================================================
# Default backend: the real Docker CLI, so nothing changes until you opt in.
: ${DOCKER_BACKEND:=docker}

if (( $+commands[container] )); then
  # Does a Unix socket accept connections? A socket file can outlive its
  # daemon, so connect to it (zsocket is built in, no subprocess) instead of
  # only checking that the file exists.
  _docker_socket_alive() {
    [[ -S $1 ]] || return 1
    zmodload zsh/net/socket 2>/dev/null || return 0   # can't test, trust the file
    zsocket "$1" 2>/dev/null || return 1
    exec {REPLY}>&-                                   # close the test connection
  }

  # Is a Docker endpoint URL reachable? Only unix:// can be tested cheaply.
  # tcp:// and ssh:// count as up, since you only set those on purpose.
  _docker_endpoint_up() {
    case $1 in
      unix://*) _docker_socket_alive "${1#unix://}" ;;
      ?*)       return 0 ;;
      *)        return 1 ;;
    esac
  }

  # Host URL of the active `docker context`, in $REPLY. Fails for the
  # built-in "default" context. Reads the CLI's files directly, because
  # running `docker context inspect` on every call would be slow.
  _docker_context_host() {
    local dir=${DOCKER_CONFIG:-$HOME/.docker} name=$DOCKER_CONTEXT meta json
    if [[ -z $name && -r $dir/config.json ]]; then
      json=$(<$dir/config.json)
      [[ $json =~ '"currentContext"[[:space:]]*:[[:space:]]*"([^"]+)"' ]] && name=$match[1]
    fi
    [[ -z $name || $name == default ]] && return 1
    for meta in $dir/contexts/meta/*/meta.json(N); do
      json=$(<$meta)
      [[ ${json//[[:space:]]/} == *"\"Name\":\"$name\""* ]] || continue
      [[ $json =~ '"Host"[[:space:]]*:[[:space:]]*"([^"]+)"' ]] || return 1
      REPLY=$match[1]
      return 0
    done
    return 1
  }

  # Would the real Docker CLI reach a running daemon? Resolves the endpoint
  # the way the CLI does: DOCKER_HOST, then the active context (Colima,
  # OrbStack, Docker Desktop, Rancher Desktop and Podman all register one),
  # then the default /var/run/docker.sock.
  _docker_daemon_up() {
    if [[ -n $DOCKER_HOST ]]; then
      _docker_endpoint_up "$DOCKER_HOST"
    elif _docker_context_host; then
      _docker_endpoint_up "$REPLY"
    else
      _docker_socket_alive /var/run/docker.sock
    fi
  }

  # Translate a Docker command line into Apple container's CLI.
  _docker_via_container() {
    local cmd=$1
    (( $# )) && shift
    case $cmd in
      ps)                          command container ls "$@" ;;
      images)                      command container image ls "$@" ;;
      pull|push|tag|save|load)     command container image $cmd "$@" ;;
      rmi)                         command container image rm "$@" ;;
      login|logout)                command container registry $cmd "$@" ;;
      info)                        command container system status "$@" ;;
      version)                     command container system version "$@" ;;
      container)                   _docker_via_container "$@" ;;
      compose)
        print -u2 "docker compose needs the real Docker CLI, and none is installed."
        return 1 ;;
      "")                          command container --help ;;
      *)                           command container $cmd "$@" ;;
    esac
  }

  docker() {
    local backend=${DOCKER_BACKEND:-docker}
    local have_docker=$(( $+commands[docker] ))

    if [[ $backend == auto ]]; then
      if (( have_docker )) && _docker_daemon_up; then
        backend=docker
      else
        backend=container
      fi
    fi

    # Compose only exists in the real Docker CLI.
    [[ $1 == compose ]] && (( have_docker )) && backend=docker

    case $backend in
      docker)
        if (( ! have_docker )); then
          print -u2 "docker: command not found. To use Apple container, set"
          print -u2 "DOCKER_BACKEND=auto (or container) in ~/.zsh/config.zsh."
          return 127
        fi
        command docker "$@" ;;
      container)
        _docker_via_container "$@" ;;
      *)
        print -u2 "DOCKER_BACKEND must be auto, container or docker (got: $backend)."
        return 2 ;;
    esac
  }
fi
```

Then reload your shell:
```bash
exec zsh
```

An alias can't do this. `alias docker=container` only swaps the first word, so `docker ps` becomes `container ps` and fails.

The function only exists when `container` is installed. Without it, `docker` is the plain Docker CLI whatever `DOCKER_BACKEND` says.


### Switch between Apple container and Docker

`DOCKER_BACKEND` decides where each `docker` command goes. It's read on every call, so a change applies straight away with no reload.

| Value | Runs |
|---|---|
| `docker` (default) | Always the real Docker CLI, so the shim is off |
| `auto` | The real Docker if its CLI is installed and its daemon answers, otherwise Apple container |
| `container` | Always Apple container |

`auto` finds the daemon the same way the Docker CLI does. It checks `$DOCKER_HOST` first, then the active `docker context`, then `/var/run/docker.sock`. Colima, OrbStack, Docker Desktop, Rancher Desktop and Podman all register a context when they start, so none of them needs special handling. Run `colima start` and `docker` goes to Colima. Run `colima stop` and you're back on Apple container.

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

`docker compose` ignores the setting and always goes to the real Docker when one is installed, since Apple container has no Compose.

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
