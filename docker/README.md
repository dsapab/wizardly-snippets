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

So I wrote a zsh function called `docker` that translates those 12 and passes everything else through untouched, flags included. You keep typing `docker run`, `docker build` and `docker push`, and Apple's runtime does the work. The [ECR workflow below](#basic-docker-workflow-and-push-to-aws-ecr) runs through it without a single edit. When you do need the real Docker, one variable switches over.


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

If any of those hit you, install [OrbStack](https://orbstack.dev) alongside. The shim hands over to it while it's running, and `docker compose` always goes to the real Docker.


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

The shim lives in [`zsh-setup/.zsh/config.docker.zsh`](../zsh-setup/.zsh/config.docker.zsh). If you use my [ZSH setup](../zsh-setup), the installer copies it to `~/.zsh/` (re-run it if you installed before this file existed). It's opt-in, so turn it on by adding one line to `~/.zsh/config.zsh`:
```zsh
source ~/.zsh/config.docker.zsh
```

Without ZSH setup, paste the file into `~/.zshrc`. Here it is in full:

```zsh
# ============================================================================
#  ~/.zsh/config.docker.zsh: Docker shim for Apple container
# ----------------------------------------------------------------------------
#  Lets you type `docker ...` and choose, per call, whether it runs Apple's
#  `container` CLI or the real Docker CLI (OrbStack, Docker Desktop, Colima).
#
#  DOCKER_BACKEND picks the backend:
#    auto       real Docker if its binary is on PATH and a Docker socket
#               exists (DOCKER_HOST, /var/run/docker.sock, OrbStack or
#               Docker Desktop), otherwise Apple container
#    container  always Apple container
#    docker     always the real Docker CLI
#
#  Flip it for one command:  DOCKER_BACKEND=docker docker ps
#  Or for the session:       export DOCKER_BACKEND=container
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
#  Opt-in: the zsh-setup installer copies this file but .zshrc does not load
#  it. Turn it on by adding this line to ~/.zsh/config.zsh:
#
#    source ~/.zsh/config.docker.zsh
# ============================================================================
# Default backend. To change it, set DOCKER_BACKEND in ~/.zsh/config.zsh
# before the `source` line.
: ${DOCKER_BACKEND:=auto}

if (( $+commands[container] )); then
  # True when a Docker daemon socket is present on this Mac.
  _docker_socket_present() {
    local sock
    for sock in "${DOCKER_HOST#unix://}" /var/run/docker.sock \
                ~/.orbstack/run/docker.sock ~/.docker/run/docker.sock; do
      [[ -n $sock && -S $sock ]] && return 0
    done
    return 1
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
    local backend=${DOCKER_BACKEND:-auto}
    local have_docker=$(( $+commands[docker] ))

    if [[ $backend == auto ]]; then
      if (( have_docker )) && _docker_socket_present; then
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
          print -u2 "DOCKER_BACKEND=docker, but no docker binary is on PATH."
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

The function only exists when `container` is installed. Without it, `docker` is the plain Docker CLI.


### Switch between Apple container and Docker

`DOCKER_BACKEND` decides where each `docker` command goes. It's read on every call, so a change applies straight away with no reload.

| Value | Runs |
|---|---|
| `auto` (default) | The real Docker if its binary is on `PATH` and a Docker socket exists, otherwise Apple container |
| `container` | Always Apple container |
| `docker` | Always the real Docker CLI |

`auto` looks for a socket in `$DOCKER_HOST`, `/var/run/docker.sock`, `~/.orbstack/run/docker.sock` and `~/.docker/run/docker.sock`. Start OrbStack and `docker` goes to it. Quit it and you're back on Apple container. The CLI alone (`brew install docker`) has no socket, so it doesn't count.

Override it for one command:
```bash
DOCKER_BACKEND=docker docker ps
```

Or for the rest of the session:
```bash
export DOCKER_BACKEND=container
```

To change the default, set it in `~/.zsh/config.zsh` above the `source` line:
```zsh
DOCKER_BACKEND=container
source ~/.zsh/config.docker.zsh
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
