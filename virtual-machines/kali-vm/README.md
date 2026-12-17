# Kali VM

## Index
- [Why run Kali this way](#why-run-kali-this-way)
- [`container run` or `container machine`](#container-run-or-container-machine)
- [Launch a hardened Kali VM](#launch-a-hardened-kali-vm)
  - [Optional isolated network](#optional-isolated-network)
  - [Mount a dedicated shared folder](#mount-a-dedicated-shared-folder)
  - [Run without root and with a read-only filesystem](#run-without-root-and-with-a-read-only-filesystem)
- [Keep packages across runs](#keep-packages-across-runs)
- [Persistent Kali with `container machine`](#persistent-kali-with-container-machine)


## Why run Kali this way

This guide runs Kali Linux (`docker.io/kalilinux/kali-rolling:latest`, native `arm64`) on Apple's `container` runtime. See [Apple container](../apple-container) for installation.

I wouldn't trust either option below for detonating or analysing malicious code. For malware analysis, use a dedicated throwaway machine or a full air-gapped hypervisor. As an everyday toolbox (`nmap`, `curl`, `ffuf`, `gobuster`, `nikto`, `sqlmap`) that stays off your macOS host, it is fast and clean.


## `container run` or `container machine`

Both boot a micro VM. The difference, including what each one mounts and which capabilities it keeps, is in [Apple container](../apple-container#container-run-and-container-machine).

`container run` is the stricter of the two, and the commands in the next section use it. The VM is one wall, enforced by the hypervisor. Namespaces, cgroups and the default capability set are the second, enforced by the guest kernel. You also pick every mount, capability and network, so `$HOME` stays unmounted and only `~/kali-shared` is shared.

`container machine` keeps the VM and opens that inner wall. Even with `--home-mount none` it still forwards your SSH agent, adds every Linux capability and sets up passwordless `sudo`. It also cannot mount one extra folder. Use it when you want Kali to stay installed, and only from an image you trust. The sample is at the bottom of this page. The stock `kali-rolling` image needs `/sbin/init` for `container machine create` to boot. Build one if create fails.


## Launch a hardened Kali VM

Pull the official rolling image once:
```bash
container image pull docker.io/kalilinux/kali-rolling:latest
```

Create a dedicated folder on your Mac for anything you want to pass in or pull out (wordlists, scan reports, notes):
```bash
mkdir -p ~/kali-shared
```

### Optional isolated network

By default, the VM joins the `default` vmnet network alongside your other containers. Create a separate network so Kali cannot reach other local containers:
```bash
container network create kali-net
```

For an offline lab with no internet access at all, add `--internal`:
```bash
container network create --internal kali-offline
```

### Mount a dedicated shared folder

Boot a throwaway Kali VM with no host `$HOME` mounted, all capabilities dropped except `NET_RAW` (needed for raw-socket tools like `nmap` and `ping`), capped resources, an isolated network and only `~/kali-shared` mounted at `/workspace`:
```bash
container run -it --rm \
  --name kali-box \
  --cpus 2 \
  --memory 2G \
  --network kali-net \
  --cap-drop ALL \
  --cap-add NET_RAW \
  --volume "${HOME}/kali-shared:/workspace" \
  docker.io/kalilinux/kali-rolling:latest \
  /bin/bash
```

If you do not need to write back to macOS, mount the shared folder read-only:
```bash
container run -it --rm \
  --name kali-box \
  --cpus 2 \
  --memory 2G \
  --network kali-net \
  --cap-drop ALL \
  --cap-add NET_RAW \
  --mount "type=bind,source=${HOME}/kali-shared,target=/workspace,readonly" \
  docker.io/kalilinux/kali-rolling:latest \
  /bin/bash
```

Drop `--cap-add NET_RAW` too if you only run HTTP or CLI tools that do not need raw sockets.

### Run without root and with a read-only filesystem

Once your tools are baked into a custom image (see below), lock the runtime down further with `--read-only` and a non-root UID:
```bash
container run -it --rm \
  --name kali-box \
  --cpus 2 \
  --memory 2G \
  --network kali-net \
  --read-only \
  --user 1000:1000 \
  --cap-drop ALL \
  --mount "type=bind,source=${HOME}/kali-shared,target=/workspace,readonly" \
  local/kali-toolbox:latest \
  /bin/bash
```


## Keep packages across runs

`kali-rolling` ships minimal. Instead of running `apt update` on every throwaway VM, build a small local image with the tools you actually use:
```dockerfile
FROM docker.io/kalilinux/kali-rolling:latest

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      ca-certificates curl dnsutils iputils-ping nmap whois && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*
```

Build it once:
```bash
container build -t local/kali-toolbox:latest .
```

Then swap `docker.io/kalilinux/kali-rolling:latest` for `local/kali-toolbox:latest` in the `container run` commands above.


## Persistent Kali with `container machine`

Same image, kept across reboots, with `$HOME` left unmounted. Read [the comparison](../apple-container#container-run-and-container-machine) before using this. The SSH agent, full capabilities and passwordless `sudo` are still on.
```bash
container machine create docker.io/kalilinux/kali-rolling:latest \
  --name kali \
  --home-mount none \
  --cpus 2 \
  --memory 2G
```
```bash
container machine run -n kali
```
