# Docker

# Index
- [Run Docker commands on Apple container](#run-docker-commands-on-apple-container)
  - [Why Apple container](#why-apple-container)
  - [When to skip it](#when-to-skip-it)
  - [Install Apple container](#install-apple-container)
  - [Add the docker shim](#add-the-docker-shim)
  - [Try it](#try-it)
- [Basic docker workflow and push to AWS ECR](#basic-docker-workflow-and-push-to-aws-ecr)


## Run Docker commands on Apple container

Apple has its own container runtime for macOS, called [`container`](https://github.com/apple/container). It runs standard OCI images, the same format Docker builds and pushes, so anything on Docker Hub, GHCR or ECR runs as is and your Dockerfiles build unchanged.

The CLI is where it differs. Most commands match Docker's, but 12 live under a different name or a subcommand (`docker ps` is `container ls`, `docker images` is `container image ls`, `docker push` is `container image push`). After years of typing `docker`, I'm not retraining my fingers, and I don't want to rewrite every snippet in this repo either.

So I wrote a zsh function called `docker` that translates those 12 and passes everything else through untouched, flags included. You keep typing `docker run`, `docker build` and `docker push`, and Apple's runtime does the work. The [ECR workflow below](#basic-docker-workflow-and-push-to-aws-ecr) runs through it without a single edit.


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

If any of those hit you, use [OrbStack](https://orbstack.dev). The shim steps aside when it finds a real `docker`.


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

Paste this into `~/.zsh/config.zsh` with my [ZSH setup](../zsh-setup) (updates never overwrite it), or into `~/.zshrc`.

```zsh
# ============================================================================
#  Docker shim for Apple container
# ----------------------------------------------------------------------------
#  Lets you type `docker ...` and runs Apple's `container` CLI instead,
#  translating the Docker subcommands whose names differ:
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
#  Limits: no `docker compose`, and no /var/run/docker.sock, so tools that
#  talk to the Docker socket (Testcontainers, Dev Containers, docker-py) will
#  not see these containers.
#
#  Only defined when `container` is installed and no real `docker` binary is
#  on PATH, so installing Docker or OrbStack later takes over cleanly.
#  Call the real CLI directly with: command container ...
# ============================================================================
if (( $+commands[container] && ! $+commands[docker] )); then
  docker() {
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
      container)                   docker "$@" ;;
      compose)
        print -u2 "docker compose is not supported by Apple container."
        return 1 ;;
      "")                          command container --help ;;
      *)                           command container $cmd "$@" ;;
    esac
  }
fi
```

Then reload your shell:
```bash
source ~/.zsh/config.zsh
```

An alias can't do this. `alias docker=container` only swaps the first word, so `docker ps` becomes `container ps` and fails.

The `if` guard skips the function when a real `docker` is on your `PATH`, so installing OrbStack later needs no cleanup.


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
