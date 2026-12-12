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
