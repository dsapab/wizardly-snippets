# ============================================================================
#  ~/.zsh/docker.zsh: Docker shim for Apple container and Podman
# ----------------------------------------------------------------------------
#  Lets you type `docker ...` and choose, per call, whether it runs Apple's
#  `container` CLI, Podman, or the real Docker CLI (Colima, OrbStack, ...).
#
#  Off by default: `docker` stays the real Docker CLI until you opt in by
#  setting DOCKER_BACKEND in ~/.zsh/config.zsh, e.g. DOCKER_BACKEND=auto
#
#  DOCKER_BACKEND picks the backend:
#    auto       real Docker if its CLI is installed and the daemon it would
#               use answers (DOCKER_HOST, else the active docker context,
#               else /var/run/docker.sock), otherwise Apple container.
#               Colima, OrbStack, Docker Desktop and Rancher Desktop all
#               register a context. Podman does not, so it only counts if
#               podman-mac-helper links /var/run/docker.sock or you set
#               DOCKER_HOST. For Podman, the podman backend is simpler.
#    container  always Apple container
#    podman     always the podman CLI, which takes Docker's commands and
#               flags as they are (docker compose -> podman compose)
#    docker     always the real Docker CLI (default, the shim is off)
#
#  Flip it for one command:  DOCKER_BACKEND=container docker ps
#  Or for the session:       export DOCKER_BACKEND=auto
#
#  Apple container has no Compose, so on the auto and container backends
#  `docker compose` goes to the first of these that works:
#    1. the real Docker CLI, if its daemon answers (Colima, OrbStack, ...)
#    2. `podman compose`, if Podman is installed (start its VM first:
#       podman machine start)
#    3. the real Docker CLI anyway, so you see its own error
#  The standalone `docker-compose` binary is preferred over the `docker compose`
#  plugin when both are there, since Homebrew's plugin needs extra config.
#
#  `docker-compose` (with the hyphen) routes exactly like `docker compose`,
#  except on the docker backend, where it runs the real binary untouched.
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
#  Only defined when Apple container or Podman is installed. Without either,
#  `docker` is just the real CLI. Bypass the shim with: command docker ...
#  (in zsh, \docker does NOT skip functions, only aliases)
#
#  ~/.zshrc sources this file after ~/.zsh/config.zsh, so your setting there
#  wins. Without zsh-setup, set DOCKER_BACKEND and source this file yourself.
# ============================================================================
# Default backend: the real Docker CLI, so nothing changes until you opt in.
: ${DOCKER_BACKEND:=docker}

if (( $+commands[container] || $+commands[podman] )); then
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
  # OrbStack, Docker Desktop and Rancher Desktop register one), then the
  # default /var/run/docker.sock (where podman-mac-helper links Podman).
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
        print -u2 "docker compose needs a Docker daemon or Podman, and neither is installed."
        return 1 ;;
      "")                          command container --help ;;
      *)                           command container $cmd "$@" ;;
    esac
  }

  # Docker's Compose: the standalone binary if installed (it needs no plugin
  # config), otherwise the `docker compose` plugin.
  _docker_real_compose() {
    if (( $+commands[docker-compose] )); then
      command docker-compose "$@"
    else
      command docker compose "$@"
    fi
  }

  # Compose on the auto and container backends: a live Docker daemon first,
  # then Podman, then the plain Docker CLI so its error explains what's wrong.
  _docker_compose() {
    if (( $+commands[docker] )) && _docker_daemon_up; then
      _docker_real_compose "$@"
    elif (( $+commands[podman] )); then
      command podman compose "$@"
    elif (( $+commands[docker] || $+commands[docker-compose] )); then
      _docker_real_compose "$@"
    else
      _docker_via_container compose   # prints the 'neither installed' error
    fi
  }

  docker() {
    local backend=${DOCKER_BACKEND:-docker}
    local have_docker=$(( $+commands[docker] ))

    if [[ $1 == compose && ( $backend == auto || $backend == container ) ]]; then
      shift
      _docker_compose "$@"
      return
    fi

    if [[ $backend == auto ]]; then
      if (( have_docker )) && _docker_daemon_up; then
        backend=docker
      else
        backend=container
      fi
    fi

    case $backend in
      docker)
        if (( ! have_docker )); then
          print -u2 "docker: command not found. To use another runtime, set"
          print -u2 "DOCKER_BACKEND to auto, container or podman in ~/.zsh/config.zsh."
          return 127
        fi
        command docker "$@" ;;
      podman)
        if (( ! $+commands[podman] )); then
          print -u2 "DOCKER_BACKEND=podman, but podman is not installed (brew install podman)."
          return 127
        fi
        command podman "$@" ;;
      container)
        if (( ! $+commands[container] )); then
          print -u2 "DOCKER_BACKEND=$DOCKER_BACKEND needs Apple container, which is not installed."
          return 127
        fi
        _docker_via_container "$@" ;;
      *)
        print -u2 "DOCKER_BACKEND must be auto, container, podman or docker (got: $backend)."
        return 2 ;;
    esac
  }

  # `docker-compose` (the standalone binary) routes like `docker compose`.
  # On the docker backend the shim is off, so the real binary runs untouched.
  docker-compose() {
    case ${DOCKER_BACKEND:-docker} in
      docker) command docker-compose "$@" ;;
      *)      docker compose "$@" ;;
    esac
  }
fi
