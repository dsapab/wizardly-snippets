# Apple container VMs

## Index
- [Linux VMs with Apple container](#linux-vms-with-apple-container)
- [`container run` and `container machine`](#container-run-and-container-machine)
- [Prerequisites](#prerequisites)
- [Images](#images)
- [Common commands](#common-commands)
  - [Create and boot VMs](#create-and-boot-vms)
  - [Start, enter and run commands](#start-enter-and-run-commands)
  - [Inspect, logs, stop and delete](#inspect-logs-stop-and-delete)
  - [Resize resources and pick a custom kernel](#resize-resources-and-pick-a-custom-kernel)
- [Directory sharing](#directory-sharing)
- [Networking](#networking)


## Linux VMs with Apple container

Apple's [`container`](https://github.com/apple/container) CLI runs Linux on macOS by booting a lightweight VM per workload. You never size or start that VM yourself. For how the runtime, kernel and hypervisor fit together, see [Containers on your Mac](https://pingpablo.com/blog/2026/12/16_containers-in-your-mac/).

Official Apple references:
- [apple/container repository](https://github.com/apple/container)
- [Container machine guide](https://github.com/apple/container/blob/main/docs/container-machine.md)
- [Command reference](https://github.com/apple/container/blob/main/docs/command-reference.md)
- [Volumes and mounts](https://github.com/apple/container/blob/main/docs/volumes.md) and [Networking](https://github.com/apple/container/blob/main/docs/networking.md)


## `container run` and `container machine`

Both commands boot a Linux micro VM with its own kernel. A bug in one guest stays in that guest. They differ in what runs inside the VM, how long it lives, and how much of your Mac it can see.

`container run` starts one process from an OCI image. The runtime boots the VM, runs the command and tears the VM down when the process exits. Nothing from the host is mounted unless you pass `--volume` or `--mount`. SSH agent forwarding (`--ssh`), extra capabilities (`--cap-add`) and a custom network (`--network`) are opt-in.

`container machine` (alias `container m`) keeps the VM. It boots the image's own `/sbin/init` as PID 1, so `systemctl` works on a systemd image, and the disk survives `stop` and the next `run`. Treat it as a Linux environment you log into, in the spirit of WSL, for a distro you already trust.

A machine gives up the inner isolation on purpose, because a full init system needs it. Apple's docs warn that it is closer to a program running on your Mac than to a regular container. By default it does all of the following.

- Mounts `$HOME` read-write at the same path. Change it with `--home-mount ro` or `--home-mount none`.
- Forwards `SSH_AUTH_SOCK`, the same as `container run --ssh`.
- Adds every Linux capability and clears the masked and read-only `/proc` and `/sys` paths.
- Creates a user matching your host UID and GID, with passwordless `sudo`.

`container run` keeps both walls. The VM is the outer one, enforced by Apple's hypervisor. Namespaces, cgroups and the default capability set are the inner one, enforced by the guest kernel. `container machine` keeps the VM and opens the inner wall. Use `container run` for a job you want closed by default. Use `container machine` when you want the environment to stay installed.


## Prerequisites

Needs Apple silicon and macOS 26+. Tested on macOS 27 with `container` 1.8.0.

Install `container` and start its background service (accept the default kernel prompt on first run):
```bash
brew install container
container system start
```

See [Docker](../../docker#install-apple-container) for the full installation notes.


## Images

Container machines use standard OCI images from any registry (Docker Hub, GHCR, ECR) or local images you build with `container build`. There is no separate VM image catalog.

Any Linux image that includes `/sbin/init` and standard POSIX utilities (`/bin/sh`, `getent`, `date`, `chown`, `mkdir`, `cp`, `tr`) works. General-purpose distro images like `alpine:latest`, `ubuntu:latest` and `debian:bookworm` work out of the box. If you want `systemd` and `sudo` ready to go, build a custom image from a `Dockerfile` (see Apple's [Bring your own image](https://github.com/apple/container/blob/main/docs/container-machine.md#bring-your-own-image) example).

List images already downloaded or built locally:
```bash
container image ls
```

Pull an image from a registry ahead of time, or build your own locally:
```bash
container image pull docker.io/library/ubuntu:24.04
container build -t local/ubuntu-machine:latest .
```


## Common commands

### Create and boot VMs

`container machine create` pulls an OCI image, creates the VM and boots it straight away. You can run as many distros as you need side by side:
```bash
container machine create ubuntu:latest --name ubuntu-dev --set-default
container machine create alpine:3.22 --name alpine-test
container machine create debian:bookworm --name debian-lab --cpus 4 --memory 8G
```

Create a VM without booting it yet:
```bash
container machine create --no-boot ubuntu:latest --name cold-vm
```

By default, a machine gets half of your Mac's memory.


### Start, enter and run commands

There is no separate `start` subcommand. `container machine run` boots a stopped machine automatically and opens an interactive login shell:
```bash
# open a shell in the default machine
container machine run

# open a shell in a named machine
container machine run -n alpine-test
```

Run a one-off command without staying in a shell (use `--` before flags meant for the guest command):
```bash
container machine run -n ubuntu-dev uname -a
container machine run -n ubuntu-dev -- cat /proc/cpuinfo
```

Run as `root` instead of your mapped host user, or detach a background process:
```bash
container machine run -n ubuntu-dev --root
container machine run -n ubuntu-dev -d -- python3 -m http.server 8000
```

Switch which machine is the default:
```bash
container machine set-default alpine-test
```


### Inspect, logs, stop and delete

List machines and see which one is the default:
```bash
container machine ls
```

Inspect configuration and runtime details (including its IP address) as JSON:
```bash
container machine inspect ubuntu-dev
```

Read stdio or boot logs:
```bash
container machine logs -f ubuntu-dev
container machine logs --boot ubuntu-dev
```

Stop a running machine, or delete it (stops it first if running):
```bash
container machine stop ubuntu-dev
container machine delete ubuntu-dev
```


### Resize resources and pick a custom kernel

Pass `--kernel` at creation time to boot a specific `vmlinux` binary instead of the system default. Add `--virtualization` for nested KVM on M3+ Macs (requires a kernel built with `CONFIG_KVM=y`):
```bash
container machine create --virtualization --kernel ./vmlinux-kvm alpine:3.22 --name kvm-lab
```

Change CPUs, memory or the kernel on an existing machine with `container machine set`. Stop and re-enter the machine for changes to take effect:
```bash
container machine set -n ubuntu-dev cpus=4 memory=8G
container machine set -n ubuntu-dev kernel=/opt/kernels/vmlinux-custom
container machine stop ubuntu-dev
```

Clear a custom kernel override and fall back to the system default:
```bash
container machine set -n ubuntu-dev kernel=
```

Update or replace the default kernel used across all containers and machines:
```bash
container system kernel set --recommended
container system kernel set --binary ./vmlinux-custom --arch arm64
```


## Directory sharing

By default, a container machine automatically mounts your macOS home directory (`$HOME`, e.g. `/Users/pablo`) **read-write at the exact same path** inside Linux. It also creates a matching guest user with your host UID/GID and passwordless `sudo`, and forwards your host `SSH_AUTH_SOCK`.

If you run `container machine run` from inside a repo under `$HOME`, the Linux shell opens in that same directory. Edit on macOS and compile or test on Linux with no copy step.

Because of the read-write home mount, SSH agent forwarding, full Linux capabilities and passwordless `sudo`, a container machine gives up the isolation of a regular container. Only create machines from images you trust.

Control home directory sharing with `--home-mount` (`rw` by default, `ro` for read-only, `none` to disable it completely):
```bash
# read-only home directory
container machine create ubuntu:latest --name safe-ro --home-mount ro

# no host directory shared at all
container machine create alpine:3.22 --name isolated --home-mount none
```

Change it on an existing machine, then stop and restart it:
```bash
container machine set -n ubuntu-dev home-mount=ro
container machine stop ubuntu-dev
```

You can also override the guest account and its Linux home path at creation with `-u`/`--user`, `--uid`, `--gid` and `--home`.

`container machine` only controls `$HOME` via `--home-mount` and does not accept arbitrary extra mount flags. If you need to mount a specific host folder (such as a single repo or a path outside `$HOME`), use `container run` with `--volume` or `--mount`. It still runs inside its own micro VM, with nothing else from your Mac visible:
```bash
# mount one host folder read-write
container run -it --rm --volume "${HOME}/projects/myapp:/workspace" ubuntu:24.04 bash

# mount a folder read-only using --mount
container run -it --rm --mount "type=bind,source=/tmp/data,target=/data,readonly" alpine:3.22 sh

# use a named ext4 volume for faster I/O without host sharing
container volume create vm-scratch
container run -it --rm --volume vm-scratch:/scratch alpine:3.22 sh
```


## Networking

Each container machine attaches to the `default` vmnet network created by `container system start` (typically `192.168.64.0/24`).

- Every machine gets its own IPv4 address on that subnet, reachable directly from macOS and from other containers or machines on `default`.
- Outbound internet access works over vmnet NAT out of the box.
- No port publishing is needed. A service listening on port `8000` inside the VM is reachable at `http://<vm-ip>:8000` from your Mac.

Find the machine's IP address with `container machine inspect <name>`.

Unlike `container run --network`, `container machine` does not have a `--network` flag to attach a machine to a custom isolated `container network`. Custom subnets and isolated networks (`container network create`) apply to regular containers, while machines stay on the `default` vmnet network.
