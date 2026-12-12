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
