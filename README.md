# System and Infrastructure Configuration

This repository contains my machine and user configurations, alongside network,
cloud, and Kubernetes infrastructure. I use Nix as my main package manager for
my development.

This repository is originally based on Mitchell Hashimoto's
[nixos-config](https://github.com/mitchellh/nixos-config).
After messing around on my own and trying out different configurations,
I deemed it an excellent starting point for my setup, as it both had clear
structure and was quite intuitive to me at least.

> [!CAUTION]
> Don't run the setups without reading the source. If you blindly run this,
> your system may be changed in ways that you don't want. Read the source!

> [!IMPORTANT]
> Clone the repository to `~/config` so `nh`, the `<leader>sc` config picker in
> Neovim, and mutable out-of-store symlinks (such as Spaceman on macOS) work from
> anywhere on the system.

## Repository layout

Machine and user configuration lives at the repository root. Infrastructure lives
under [`infra/`](infra/README.md), with its own flake and lockfile so tooling can
be updated independently of machine dependencies.

```text
config/
├── flake.nix          # NixOS and Darwin configurations
├── machines/         # Machine-specific configuration
├── modules/          # Nix modules
├── config/           # Application configuration files
└── infra/
    ├── flake.nix     # Infrastructure development shells and lab images
    ├── local-networking/
    ├── local-talos/
    ├── local-kubernetes/
    └── hetzner-infra/
```

Run machine commands such as `make build` and `make switch` from `~/config`.
For infrastructure, run `cd ~/config/infra` and `nix develop`, then follow the
[infrastructure guide](infra/README.md). GitHub Actions workflows for both areas
live in the root `.github/workflows/` directory.

For how agents work on these machines, see the [coding agent guide](docs/agents.md).

## Switching to a configuration

Configurations are defined in `flake.nix` (`darwinConfigurations.*` and
`nixosConfigurations.*`). Switch to a configuration with:

```shell
NIXNAME=<configuration-name> make switch
```

Once applied, the system hostname matches `<configuration-name>`, so plain
`make switch` works without setting `NIXNAME`. On a fresh macOS install without
an App Store sign-in, `masApps` may error until you sign in and re-run.

## Setup (macOS/Darwin)

Install upstream Nix with the [official installer](https://nixos.org/download/#nix-install-macos).
nix-darwin manages that installation and refuses to activate alongside
Determinate Nix, which the Determinate Systems installer now installs by default.

```shell
curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh
```

Clone this repository to `~/config` and run `NIXNAME=<config-name> make switch`.

## On-demand remote builds with `pannu`

`pannu` is a restricted `ssh-ng` builder for native `x86_64-linux` and emulated
`aarch64-linux` builds. The dedicated SSH user can only access the Nix protocol;
shells and forwarding are disabled.

### Authorizing a client

Generate a dedicated root-owned key on the client:

```shell
sudo install -d -m 0700 /root/.ssh
sudo ssh-keygen -t ed25519 -N "" \
  -f /root/.ssh/pannu-builder \
  -C "$(hostname)-pannu-builder"
sudo cat /root/.ssh/pannu-builder.pub
```

On macOS, use `/var/root/.ssh` instead of `/root/.ssh`.

Add the public key to `builders.pannu` in `lib/ssh-keys.nix` and redeploy:

```shell
make deploy-pannu
```

Test from NixOS:

```shell
sudo nix store info \
  --store "ssh-ng://nix-ssh@p.kalski.xyz?ssh-key=/root/.ssh/pannu-builder"
```

On macOS, use `/var/root/.ssh/pannu-builder`. Only key setup and this direct test
need `sudo`; normal builds use the root-owned Nix daemon.

### Using the builder

```shell
with-pannu make build # Build locally and on pannu
on-pannu make build   # Force eligible builds onto pannu
```

The wrappers also accept `nix` and `nh` commands. ARM builds are slower due to
emulation, and Darwin derivations cannot be built on `pannu`.

## Steam session administration on pannu

On pannu, `kahlstrm` can manage the `steam-machine` session without a password:

```shell
steam-session status gamescope
steam-session restart steam
steam-session logs sunshine
steam-session restart wireplumber
```

The Steam machine module installs the helper. Passwordless access is opt-in:
set `adminUsers` when importing `modules/steam-machine.nix`; it defaults to an
empty list. Pannu grants access to its configured administrator.

The helper accepts `status`, `stop`, `restart`, and `logs` for `gamescope`, `steam`,
and `sunshine`. Audio services `wireplumber`, `pipewire`, and `pipewire-pulse`
support `status`, `restart`, and `logs`. Logs show the latest 100 entries.
Gamescope stop/restart controls the complete session, including Steam; status
and logs inspect the compositor service. Session operations can interrupt Steam
and streaming; restarting audio services can briefly interrupt sound.

Sudo permits only the fixed Nix-managed helper as `steam-machine`. Both commands
are statically linked Go binaries using only the standard library. The helper
rejects extra arguments, executes fixed binaries without a shell, supplies a
minimal session environment, and disables pagers.
Other commands as that account and root access retain their existing
authentication requirements.

## Headscale notes

These configs include a Headscale server with ACLs defined in
`modules/headscale/default.nix`. Tags are applied per-node.

Preferred: have the node advertise its tag (allowed by `tagOwners`):

```shell
tailscale up --advertise-tags=tag:https
```

Note: `extraUpFlags` only apply with `authKeyFile`; otherwise run `tailscale up` manually (can’t set tags via `tailscale set`).

To force a tag onto a node (server-side), run on the Headscale host:

```shell
sudo headscale nodes tag --identifier <ID> --tags tag:https
```

The `nodes tag` command replaces the node's forced tags, so include all
tags you want to keep. You can verify with:

```shell
sudo headscale nodes list --tags
```

## Zima storage (`tank` array)

`tank` is one btrfs filesystem across two 16 TB disks, `raid1` for data and metadata. Its
`@media` subvolume is mounted at `/mnt/data` and holds all nixarr state.

Both members carry the same filesystem label, so `by-label/tank` is ambiguous and randomly
boots into emergency mode on systemd 260
([systemd#41552](https://github.com/systemd/systemd/issues/41552)). GPT partition names are
per-partition, so the mount uses `by-partlabel/tank1` (devid 1); the other member is
`tank2`. These names live only in the GPT, so recreating the array without them leaves the
config pointing at a symlink that does not exist.

```shell
parted /dev/sdb -- mklabel gpt
parted /dev/sdb -- mkpart tank1 btrfs 1MiB 100%
parted /dev/sda -- mklabel gpt
parted /dev/sda -- mkpart tank2 btrfs 1MiB 100%

mkfs.btrfs -L tank -d raid1 -m raid1 /dev/disk/by-partlabel/tank1 /dev/disk/by-partlabel/tank2

mount /dev/disk/by-partlabel/tank1 /mnt
btrfs subvolume create /mnt/@media
umount /mnt
```

## Setup (NixOS)

Download the Minimal NixOS ISO from the
[official NixOS download page](https://nixos.org/download.html#nixos-iso) and
boot into the tty-shell as user `nixos`.

### Installation

Recommended setup over SSH from another machine:

- Add a password to `nixos` with `passwd` to enable SSH access
- Get the IP address with `ip addr`
- `ssh` from another machine and run the remaining steps from there.

For disk partitioning, follow the [NixOS Partitioning and Formatting Guide](https://nixos.org/manual/nixos/stable/#sec-installation-manual-partitioning)
until `nixos` is mounted at `/mnt` and `boot` at `/mnt/boot`.

#### Creating and installing a new hardware configuration

Add a new configuration to `flake.nix` and create `machines/<host-name-here>.nix`.

##### Generating hardware configuration

- In the new machine, run `nixos-generate-config --root /mnt`
- On another machine on the same network and while in the root of this repo:

```sh
NEW_HOST_IP_ADDRESS=<ip-address-here>
NEW_HOST_NAME=<host-name-here>
scp nixos@$NEW_HOST_IP_ADDRESS:/mnt/etc/nixos/hardware-configuration.nix machines/hardware/$NEW_HOST_NAME.nix
```

Running this should add the following file:

```sh
└── machines
    └── hardware
        └── <host-name-here>.nix
```

Remember to update the machine configuration file to import the hardware configuration you just imported:

```nix
{
  pkgs,
  currentSystemUser,
  ...
}:

{
  imports = [
    # Include the results of the hardware scan.
    ./hardware/<host-name-here>.nix
  ];
  # ...
}
```

After this you should have a functional configuration for the new hardware.

#### Installing a configuration (real hardware)

What we do now is the following:

On your another machine in the repo root, run `nixos-rebuild build --flake .#<new-host-name-here>`.
With the configuration name as `pannu` The input should look something like this:

```sh
~/config (main) » nixos-rebuild build --flake .#$NEW_HOST_NAME
building the system configuration...
Done. The new configuration is /nix/store/1csa3s4ql5ry6hhnfpfrk4273hgc230s-nixos-system-pannu-25.11.20250520.2795c50
```

Note the path to the new system configuration. that is going to be needed soon.

Next, we copy the closure to the new machine:

```sh
nix-copy-closure --to nixos@$NEW_HOST_IP_ADDRESS result
```

After this, SSH into the host.

```sh
ssh nixos@$NEW_HOST_IP_ADDRESS
```

This is where we need the path for the new system configuration.

On the new host:

```sh
sudo nixos-install --no-root-passwd --system <new-system-configuration-path>
```

This will install the configuration to `/mnt`, but it will not set a password for
your user. Let's set it with the following command:

```sh
sudo nixos-enter -c 'passwd <username>'
```

With `username` being the user you have set in your configuration.

After this, rebooting the system should boot you into the system.

## Setup (Cloud VM / Infected VPS)

For Cloud VMs provisioned via `nixos-infect` or similar tools (where the SSH key for root is propagated), the bootstrap process involves:

1.  **Wait for Infection:** Ensure the server is provisioned and infected.
2.  **Bootstrap:** Run the following from this repo root:
    ```bash
    make bootstrap-poenttoe
    ```
    This will:
    - SSH as root.
    - Create your user (`kahlstrm`) if missing.
    - Ask you to set a password for `kahlstrm` interactively.
    - Copy the root `authorized_keys` to `kahlstrm`.

3.  **Deploy:**
    ```bash
    make deploy-poenttoe
    ```
