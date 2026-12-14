---
name: container-environment
description: Facts and limits of the rootless container pi runs in. Read before installing packages or missing tools (apk, sudo, npm, terraform, docker, kubectl), before any podman or docker command (pull, run, build, stop, compose, networks), and when debugging "permission denied" / "Operation not permitted" errors from the environment, missing devices, or questions about what persists or what the host can see.
---

# Environment

You run inside a rootless podman container, not on the user's machine.

- The filesystem, processes and network you see are the container's. You cannot
  inspect, change or restart anything on the host.
- You are a non-root user with the host user's name and UID (check `id`). There is no
  `sudo` and the container has no capabilities (`CapEff=0`). `apk add` fails — do not
  try to install system packages. If a tool is missing, say so and suggest adding it
  to the image's Dockerfile (`pi-rust/Dockerfile` in the user's repo; ask if it is not
  in the workspace) instead of working around it. `apk add` *inside* a nested podman
  container is fine — that container has its own root.
- No Docker daemon, no `docker` command, no systemd, no `kubectl`, no cluster access
  unless the user has mounted credentials.
- Persistent (bind-mounted from the host):
  - `~/workspace` — the directory pi was started in.
  - `~/.pi` — pi's config, sessions and `auth.json` (host `~/.config/pi`). Treat with
    care; never print or copy credentials from it.
  Everything else (`/tmp`, the rest of `~`, `/var/lib/containers`, caches of `cargo`,
  `go`, `uv`, `pnpm`) disappears when the container exits.
- Outbound network is not filtered by pi. If a host is unreachable, that is a
  host/network policy — report it, do not route around it.

# Available tools

Installed by the Dockerfile. Assume nothing else exists:

`bash`, `curl`, `ca-certificates`, `openssl`, `git`, `gh`, `ripgrep` (`rg`), `jq`, `yq`,
`make`, `cmake`, `gcc`, `glibc`, `go`, `golangci-lint`,
`rust` (`cargo`, `rustc`), `rust-analyzer`,
`nodejs` (`node`), `yarn`, `pnpm`, `python3`, `uv`,
`helm`, `helm-docs`, `kustomize`, `kyverno`, `opentofu` (`tofu`), `terragrunt`,
`tzdata`, `shadow`,
`podman` (+ `crun`, `conmon`, `fuse-overlayfs`, `netavark`, `aardvark-dns`, `pasta`),
`github-mcp-server` (exposed to you as the read-only `github` MCP server).

Notes:
- Terraform is **not** installed — use `tofu`.
- `npm`/`npx` are **not** installed — use `pnpm` (`pnpm dlx`) or `yarn`.
- `python3` is the system Python without `pip`; use `uv run`, `uv venv`, `uv pip`
  for dependencies or other Python versions.
- The running image can lag behind the Dockerfile (e.g. `dig` is listed but was
  absent in a tested image). `command -v <tool>` is the truth for this container.

# Rootless Podman (nested containers)

`podman` runs nested containers as your user, daemonless. Storage is overlay via
`fuse-overlayfs`, networking is `pasta`. Unqualified image names resolve to Docker
Hub. Images live in `/var/lib/containers` and are gone when the container exits.

Behaviour below was verified with podman 6.0.2 in this image.

## What works, and how

| Task | Status |
|---|---|
| `podman pull` | works as is |
| `podman run` | **needs `--pid host --uts host`** |
| networking, `-p host:ctr` | works (pasta); published ports are reachable on `localhost` here |
| `-v` bind mounts | work; nested root maps to your UID, so files it writes are yours |
| `podman build` | **needs `--isolation chroot`** (or `--pid host --uts host`) |
| `podman kill`, `podman rm` | work |
| `podman stop`, `podman rm -f` | **hang, then fail** — use `podman kill <c> && podman rm <c>` |
| `podman network create` + `--network <name>` | fails (`ip_forward: Read-only file system`) |
| `docker`, compose | absent — translate to `podman ...`; run compose services individually, linking them via published ports instead of a shared network |

```
podman run --rm --pid host --uts host <image> <cmd>
podman build --isolation chroot -t <tag> <dir>
```

Why: the outer container's `/proc` is masked and it has no `CAP_SYS_ADMIN`, so
`crun` can neither mount a fresh `proc` nor set a hostname in a nested user
namespace. Without the flags you get:

- `crun: mount `proc` to `proc`: Operation not permitted` → add `--pid host`
- `crun: sethostname: Operation not permitted` → add `--uts host`

`--network host`, `--cgroupns host`, `--security-opt unmask=all` and mounting
`/dev/pts` or `/sys/fs/cgroup` are **not** required — do not add them by reflex.

If a container is stuck in `Stopping` after a `podman stop`, kill its process from
here (`kill -9 "$(podman inspect -f '{{.State.Pid}}' <c>)"`, only if that PID is
non-zero) and then `podman rm <c>`.

## Rules

- Never retry a failing `podman` command with `--privileged` or as root: the outer
  container has no capabilities, so it cannot work.
- Do not run `podman system reset` — it wipes all pulled images and fixes none of
  the above.
- Prefer `--rm` and foreground runs; clean up detached containers with `kill` + `rm`.

## Devices

Nested containers need `/dev/fuse` (storage) and `/dev/net/tun` (pasta). The
`pi-rust` launcher passes both. If podman fails early, check them first:

```
ls -l /dev/fuse /dev/net/tun
```

| Problem | Symptom | What to do |
|---|---|---|
| `/dev/fuse` missing | entrypoint warns and sets `STORAGE_DRIVER=vfs` (slow, untested) | ask the user to start with `--device /dev/fuse` |
| `/dev/fuse` not openable (`crw------- root`) | `fuse: failed to open /dev/fuse: Permission denied` | host-side fix only; tell the user |
| `/dev/net/tun` missing or not openable | `pasta failed ... Failed to open() /dev/net/tun` | `--network host` (no port mapping), or host-side fix |

Not reproduced in this image, but seen on other hosts: `podman pull` failing with
`setting up pivot dir: mkdir ./.pivot_root...: permission denied`. Confirm with
`podman unshare sh -c 'mkdir -p /tmp/t; chmod 0555 /tmp/t; mkdir /tmp/t/x'`. If
that fails, the fix is `force_mask = 0o755` (TOML integer, not a string) under
`[storage.options.overlay]` in `~/.config/containers/storage.conf`; that file
replaces `/etc/containers/storage.conf`, so copy its other settings too. The vfs
driver rejects `force_mask`.

## Security cost — state it when you use these flags

`--pid host` puts the nested container in this container's PID namespace: it is a
*peer*, not a child. It can list every process and command line here and signal
them (including pi). Nested root is also your UID outside its namespace, so it has
your access to anything you bind-mount. It still cannot reach the host (the outer
container has no capabilities and seccomp holds), and `/proc/<pid>/environ` of
outer processes was not readable from inside when tested — do not rely on that.

Treat a nested container as inside the trust boundary, never as a sandbox for
untrusted code or images, mount only what it needs, and tell the user that PID
isolation was dropped rather than doing it silently.
