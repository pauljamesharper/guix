# guix

Guix System for **gUn** and **alteredcarbon**: the desktop my
[dotfiles](https://codeberg.org/gluesniffmonkey/dotfiles) set up (mango +
the mangobutter bar), translated from my [NixOS config](https://github.com/pauljamesharper/nixos)
(branch `nixos`). The dotfiles (branch `guix_new`) stay the source of every
config file and are still stowed, so they're edited in place as before.

Left out for now: Proton VPN and Superwhisper.

## Layout

```
channels.scm            Guix (from the local clone /srv/guix) + nonguix
hosts/<name>.scm        what differs per machine: laptop?, CPU, fingerprint
                        reader, the disk's UUIDs (install.sh writes it)
pharper/system.scm      the system: nonguix kernel + firmware, GRUB on
                        LUKS2 + btrfs, greetd/tuigreet → mango, keyring,
                        NetworkManager (1.1.1.2 / 1.0.0.2 on every network),
                        nftables, Bluetooth, TLP/thermald or
                        power-profiles-daemon, fprintd, libvirt, podman,
                        Steam, fonts
pharper/home.scm        Guix Home: the apt list, PipeWire, D-Bus, gcr's ssh
                        agent, etesync-dav, the timers (agents panel, mise
                        upgrade, update check), Flathub apps, activation
pharper/packages.scm    mangobutter, its GTK/icon themes, butterpal,
                        butterview, Omarchy's themes, two Nerd Fonts,
                        lxpolkit shim, guix-update
scripts/install.sh      install from the nonguix installer USB
scripts/home-activate   stow the dotfiles, install the mangobutter files and
                        Omarchy's themes, apply mango-shell
scripts/guix-update     update: /srv/guix, guix pull, reconfigure
keys/nonguix.pub        nonguix's substitute signing key
```

## Install

Use the **nonguix installer** USB (`nonguix-system-install-*.iso`): it has
Guix, the `cow-store` service the install writes through, and the firmware
Intel Wi-Fi needs. Any other live USB has none of these.

1. Boot it (F12), choose **Install using the shell based process**.
2. Network. Wi-Fi:
   ```sh
   rfkill unblock all
   connmanctl          # enable wifi, agent on, scan wifi, services,
                       # connect wifi_…_managed_psk (Tab completes), quit
   ```
3. Run the installer:
   ```sh
   guix shell git -- git clone https://github.com/pauljamesharper/guix ~/guix
   bash ~/guix/scripts/install.sh
   ```

   Not in `/tmp`: the install's cow-store step mounts the new disk's `/tmp`
   over it, which hides the clone (the script moves itself out if it's
   there).

It asks the hostname and the disk (you type the disk's name to confirm),
then the new disk passphrase, twice. From then on it runs by itself:

- partitions: 1 GiB EFI, the rest LUKS2 with **PBKDF2** (GRUB can't unlock
  argon2), btrfs inside with `@`, `@home`, `@log`;
- reads the EFI and LUKS **UUIDs** from the new partitions and writes
  `hosts/<hostname>.scm` with them and the hardware it found;
- a 16 GiB swap file for the install (the installer runs in RAM), the
  store on the new disk (`cow-store`), nonguix's key trusted;
- Guix's source into `/srv/guix` as a shallow clone deepened in steps
  (from here one long download tends to die and start over), pinned to
  the commits this config was checked against;
- `guix system init`, then this repo in `/etc/guix-config` (linked from
  `~/src/guix`) and the dotfiles in `~/dotfiles` (`guix_new`).

If it fails after the disk is set up, fix the cause and run it again: it
finds the open disk and carries on without wiping (give the same hostname,
then press Enter). Fix the config in `~/guix`, the clone you ran it from:
`/mnt/etc/guix-config` is replaced with it on every run. The config is
checked on its own before the install, so a mistake in it shows up in
seconds.

At boot, GRUB asks the passphrase once (10–30 s to unlock) and hands the
key to the system. Then, at the login screen, Ctrl+Alt+F2, log in as `root`
(no password): `passwd`, `passwd pharper`, `exit`; Ctrl+Alt+F1 and log in.

After the first login:

```sh
mise install       # Claude Code, gh, uv, cliamp, etesync-dav, lazygit, gum, ...
cd ~/src/guix && git add hosts/$(hostname).scm && git commit -m "$(hostname): hosts file"
```

The Flathub apps (Focus Timer, Discord, LocalSend) install themselves once
the network is up.

## Day to day

| NixOS                                 | here                                         |
|---------------------------------------|----------------------------------------------|
| `nixos-update` (the bar's Updates pill) | `guix-update` (same pill)                  |
| `nixos-update --check`                | `guix-update --check`                        |
| edit the repo, `sudo nixos-rebuild switch` | edit it, `sudo guix system reconfigure /etc/guix-config/hosts/$(hostname).scm` |
| older generation at boot              | the same: GRUB's "old configurations" menu   |
| `systemctl --user …`                  | `herd …` (status, restart etesync-dav, …)     |

`guix system reconfigure` also updates the home (Guix Home runs as part of
the system), which stows the dotfiles again.

## Not carried over

- Proton VPN, Superwhisper: later
- crash-watch and crash-diagnose: they read systemd-coredump's records
- Plymouth's splash, systemd-boot: GRUB
- gamescope (not in Guix); Discord and LocalSend come from Flathub;
  lazygit and gum from mise
