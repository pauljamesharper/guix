;;; The system both machines share, as the NixOS config set it up:
;;; boot, firmware, locale, the user, the desktop (mango, the mangobutter
;;; bar, greetd + tuigreet), networking, power, virtualisation.  Each host
;;; file (hosts/<name>.scm) calls pharper-system with what differs: the
;;; hostname, the hardware and the disk's UUIDs (scripts/install.sh writes
;;; them).
;;;
;;; Left out for now: Proton VPN and Superwhisper.
(define-module (pharper system)
  #:use-module (gnu)
  #:use-module (gnu system accounts)
  #:use-module (gnu system locale)
  #:use-module (gnu system nss)
  #:use-module (gnu services)
  #:use-module (gnu services base)
  #:use-module (gnu services authentication)
  #:use-module (gnu services avahi)
  #:use-module (gnu services containers)
  #:use-module (gnu services dbus)
  #:use-module (gnu services desktop)
  #:use-module (gnu services guix)
  #:use-module (gnu services linux)
  #:use-module (gnu services networking)
  #:use-module (gnu services pm)
  #:use-module (gnu services shepherd)
  #:use-module (gnu services sound)
  #:use-module (gnu services ssh)
  #:use-module (gnu services virtualization)
  #:use-module (gnu services xorg)
  #:use-module (gnu packages admin)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages games)
  #:use-module (gnu packages gnome)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages virtualization)
  #:use-module (gnu packages window-management)
  #:use-module (guix gexp)
  #:use-module ((guix store) #:select (%default-substitute-urls))
  #:use-module (ice-9 match)
  #:use-module (nongnu packages linux)
  #:use-module (nongnu system linux-initrd)
  #:use-module (pharper packages)
  #:use-module (pharper home)
  #:export (pharper-system))

;; (a relative local-file is found from this file's folder)
(define nonguix-signing-key
  (local-file "../keys/nonguix.pub"))

;; ssh logins (password logins are off): gUn's key, as on NixOS
(define gun-ssh-key
  (plain-file "gun.pub"
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKs80owStg2ShGvSArL4Yi7TFrtRS0eCgNelNw0AqbR8 harper.paul.j@gmail.com (gun)\n"))

;;; Debian's mango-session (the mangowc package's wrapper): the session
;;; environment from ~/.config/mango/env (dotfiles), then mango.  greetd
;;; runs it as a login shell would (source_profile), so Guix Home's
;;; ~/.profile has already started the user's Shepherd, D-Bus and PipeWire.
(define mango-session
  (program-file
   "mango-session"
   #~(let* ((home (getenv "HOME"))
            (config (or (getenv "XDG_CONFIG_HOME")
                        (string-append home "/.config")))
            (env-file (string-append config "/mango/env"))
            (sh #$(file-append bash "/bin/sh"))
            (mango #$(file-append mangowm "/bin/mango")))
       (setenv "XDG_CURRENT_DESKTOP" "mango")
       (setenv "XDG_SESSION_DESKTOP" "mango")
       (setenv "XDG_SESSION_TYPE" "wayland")
       ;; a syntax error in the env file must not stop the session
       (if (and (file-exists? env-file)
                (zero? (system* sh "-n" env-file)))
           (execl sh "sh" "-c"
                  "set -a; . \"$0\"; set +a; exec \"$1\""
                  env-file mango)
           (begin
             (when (file-exists? env-file)
               (format (current-error-port)
                       "mango-session: syntax error in ~a, ignoring it~%"
                       env-file))
             (execl mango "mango"))))))

(define tuigreet-greeter
  (program-file
   "tuigreet-mango"
   #~(execl #$(file-append tuigreet "/bin/tuigreet")
            "tuigreet" "--time" "--remember" "--asterisks"
            "--greeting" "Welcome to mango"
            "--cmd" #$mango-session)))

;;; Networking as Debian's 'dns' section set it up: Cloudflare's
;;; malware-blocking 1.1.1.2 / 1.0.0.2 on every network, whatever DHCP
;;; offers.  NetworkManager's global DNS overrides every connection's.
(define nm-global-dns
  (plain-file "dns.conf" "\
[global-dns-domain-*]
servers=1.1.1.2,1.0.0.2
"))

;;; Firewall: everything in, except ssh, mDNS, LocalSend and the VMs' own
;;; network, is dropped.  Forwarding stays open for libvirt's NAT and
;;; podman, which add their own rules.
(define firewall-rules
  (plain-file "nftables.conf" "\
flush ruleset

table inet filter {
  chain input {
    type filter hook input priority 0; policy drop;
    ct state invalid drop
    ct state { established, related } accept
    iif lo accept
    iifname \"virbr*\" accept
    ip protocol icmp accept
    ip6 nexthdr ipv6-icmp accept
    tcp dport 22 accept
    udp dport 5353 accept
    tcp dport 53317 accept
    udp dport 53317 accept
  }
  chain forward {
    type filter hook forward priority 0; policy accept;
  }
  chain output {
    type filter hook output priority 0; policy accept;
  }
}
"))

;;; libvirt's default NAT network, started now and on every boot
(define libvirt-default-network
  (shepherd-service
   (provision '(libvirt-default-network))
   (requirement '(libvirtd))
   (documentation "Start libvirt's default network and mark it autostart.")
   (one-shot? #t)
   (start
    #~(lambda _
        (let ((virsh #$(file-append libvirt "/bin/virsh")))
          (system* virsh "net-autostart" "default")
          (system* virsh "net-start" "default")
          #t)))))

(define %system-packages
  ;; the desktop's own programs (the bar, its scripts, the wallpaper
  ;; picker); everything else is in pharper's home (pharper/home.scm)
  (list mangowm
        quickshell
        mangobutter
        orchis-gtk-theme-butter
        colloid-icon-theme-butter
        butterpal
        butterview
        font-nerd-roboto-mono
        font-nerd-sauce-code-pro
        lxpolkit
        guix-update))

(define %system-package-names
  '(;; the bar and its scripts
    "awww" "rofi" "dunst" "libnotify" "brightnessctl" "wlsunset" "qrencode"
    "grim" "slurp" "swappy" "wl-clipboard" "cliphist" "wlr-randr" "swayidle"
    "wlopm" "xrandr" "nwg-look" "xsettingsd" "pamixer" "pulsemixer"
    "playerctl" "pavucontrol" "network-manager-applet" "xdg-utils"
    "xdg-user-dirs" "gsettings-desktop-schemas" "adwaita-icon-theme"
    "hicolor-icon-theme" "sound-theme-freedesktop" "polkit-gnome"
    "kitty" "geany" "fastfetch" "btop"
    ;; portals (screen sharing, file dialogs), keyring, file manager
    "xdg-desktop-portal" "xdg-desktop-portal-wlr" "xdg-desktop-portal-gtk"
    "gnome-keyring" "gcr" "seahorse" "dconf" "xfconf"
    "thunar" "thunar-archive-plugin" "thunar-volman" "tumbler" "gvfs"
    "blueman" "flatpak"
    ;; graphics: VA-API on Intel, Vulkan
    "intel-media-driver" "libva-utils" "vulkan-tools" "mesa-utils"
    ;; games: Steam (nonguix), GameMode, MangoHud (its config is the
    ;; dotfiles' 'mangohud' package); Proton-GE through protonup
    "steam" "gamemode" "mangohud" "protonup"
    ;; virtualisation
    "virt-manager" "qemu" "ovmf-x86-64" "swtpm" "podman" "podman-compose"
    "distrobox"
    ;; admin
    "vim" "curl" "wget" "git" "pciutils" "usbutils" "lm-sensors" "acpi"
    "btrfs-progs" "cryptsetup" "dosfstools" "exfatprogs" "parted" "fwupd"
    "openssh" "nss-certs" "glibc-locales"
    ;; fonts (Khmer, Thai, CJK, Arabic, emoji; the bar's Nerd Fonts)
    "font-google-noto" "font-google-noto-sans-cjk"
    "font-google-noto-serif-cjk" "font-google-noto-emoji" "font-ipa"
    "font-amiri" "font-awesome" "font-dejavu" "font-liberation"
    "font-nerd-symbols"))

(define* (pharper-system #:key host-name laptop? (cpu 'intel) fingerprint?
                         efi-uuid luks-uuid)
  "The operating-system for HOST-NAME.  LAPTOP? adds TLP (75-80 % charge
thresholds) and, on Intel, thermald; otherwise power-profiles-daemon.
FINGERPRINT? adds fprintd (a finger for sudo, polkit and the lock screen;
greetd stays password-only, since the password unlocks the keyring).
EFI-UUID and LUKS-UUID are the partitions' (scripts/install.sh fills them in)."
  (operating-system
    (host-name host-name)
    (timezone "Asia/Phnom_Penh")
    (locale "en_AU.utf8")
    (locale-definitions
     (cons (locale-definition (name "en_AU.utf8") (source "en_AU"))
           %default-locale-definitions))
    (keyboard-layout (keyboard-layout "us"))

    ;; nonguix's kernel with the full linux-firmware (Intel Wi-Fi and
    ;; Bluetooth, i915/xe GuC, SOF audio for the laptops' DSP), CPU
    ;; microcode in the initrd
    (kernel linux)
    (initrd microcode-initrd)
    (firmware (list linux-firmware sof-firmware))

    ;; GRUB unlocks the LUKS volume itself (kernels live in /gnu/store,
    ;; inside it) and hands the key to the initrd, so the passphrase is
    ;; asked once.  GRUB only reads LUKS2 with PBKDF2 (install.sh makes it so).
    (bootloader (bootloader-configuration
                  (bootloader grub-efi-bootloader)
                  (targets (list "/boot/efi"))
                  (keyboard-layout keyboard-layout)))

    (mapped-devices
     (list (mapped-device
             (source (uuid luks-uuid))
             (target "cryptroot")
             (type luks-device-mapping)
             ;; TRIM passes through to the SSD (fstrim, weekly)
             (arguments '(#:allow-discards? #t)))))

    ;; btrfs subvolumes as on NixOS (@, @home, @log); the store is in @
    (file-systems
     (append
      (map (match-lambda
             ((mount-point . subvol)
              (file-system
                (mount-point mount-point)
                (device "/dev/mapper/cryptroot")
                (type "btrfs")
                (flags '(no-atime))
                (options (string-append "subvol=" subvol ",compress=zstd:3"))
                (needed-for-boot? (string=? mount-point "/"))
                (dependencies mapped-devices))))
           '(("/" . "@")
             ("/home" . "@home")
             ("/var/log" . "@log")))
      (list (file-system
              (mount-point "/boot/efi")
              (device (uuid efi-uuid 'fat32))
              (type "vfat")))
      %base-file-systems))

    (users
     (cons (user-account
             (name "pharper")
             (comment "Paul Harper")
             (group "users")
             (home-directory "/home/pharper")
             (supplementary-groups
              ;; cgroup: rootless podman
              '("wheel" "netdev" "audio" "video" "input" "kvm" "libvirt"
                "cgroup")))
           %base-user-accounts))

    (packages
     (append %system-packages
             (specifications->packages %system-package-names)
             %base-packages))

    ;; host.local names over mDNS
    (name-service-switch %mdns-host-lookup-nss)

    (services
     (append
      (list
       ;; log in: tuigreet on tty1 starts mango; a plain text login on tty2
       (service greetd-service-type
                (greetd-configuration
                 (greeter-supplementary-groups '("video" "input"))
                 (terminals
                  (list (greetd-terminal-configuration
                          (terminal-vt "1")
                          (terminal-switch #t)
                          (default-session-command tuigreet-greeter))
                        (greetd-terminal-configuration
                          (terminal-vt "2"))))))

       ;; the login password unlocks gnome-keyring (and the ssh keys gcr's
       ;; agent keeps there, pharper/home.scm); the lock screen
       ;; (quickshell) authenticates against "login"
       (service gnome-keyring-service-type
                (gnome-keyring-configuration
                 (pam-services '(("greetd" . login)
                                 ("login" . login)
                                 ("passwd" . passwd)))))

       (service bluetooth-service-type
                (bluetooth-configuration (auto-enable? #t)))

       ;; ssh between gUn and alteredcarbon (keys only)
       (service openssh-service-type
                (openssh-configuration
                 (password-authentication? #f)
                 (permit-root-login #f)
                 (authorized-keys `(("pharper" ,gun-ssh-key)))))

       (service nftables-service-type
                (nftables-configuration (ruleset firewall-rules)))

       ;; compressed swap in RAM, as Debian's zram0
       (service zram-device-service-type
                (zram-device-configuration
                 (size "8G")
                 (compression-algorithm 'zstd)
                 (priority 100)))
       (service fstrim-service-type)

       ;; KVM + libvirt + virt-manager (UEFI firmware and a virtual TPM
       ;; for Windows 11); rootless podman with distrobox
       (service libvirt-service-type
                (libvirt-configuration (unix-sock-group "libvirt")))
       (service virtlog-service-type)
       (simple-service 'libvirt-default-network shepherd-root-service-type
                       (list libvirt-default-network))
       ;; podman sets up its networks through iptables (accept-all here;
       ;; the nftables rules above do the filtering)
       (service iptables-service-type)
       (service rootless-podman-service-type
                (rootless-podman-configuration
                 (subgids (list (subid-range (name "pharper"))))
                 (subuids (list (subid-range (name "pharper"))))))

       ;; controllers and VR headsets for Steam
       (udev-rules-service 'steam-devices steam-devices-udev-rules)

       ;; Prebuilt binaries (mise's Claude Code, gh, cliamp, etesync-dav)
       ;; find the usual loader, as NixOS's nix-ld gave them
       (extra-special-file "/lib64/ld-linux-x86-64.so.2"
                           (file-append glibc "/lib/ld-linux-x86-64.so.2"))

       ;; pharper's home (pharper/home.scm), set up with the system
       (service guix-home-service-type
                `(("pharper" ,pharper-home))))

      ;; power: TLP + thermald on a laptop, power-profiles-daemon otherwise
      (if laptop?
          (append
           (list (service tlp-service-type
                          (tlp-configuration
                           (start-charge-thresh-bat0 75)
                           (stop-charge-thresh-bat0 80)
                           (start-charge-thresh-bat1 75)
                           (stop-charge-thresh-bat1 80))))
           (if (eq? cpu 'intel)
               (list (service thermald-service-type))
               '()))
          (list (service power-profiles-daemon-service-type)))

      (if fingerprint?
          (list (service fprintd-service-type
                         (fprintd-configuration
                          (pam-services '("sudo" "su" "polkit-1" "login")))))
          '())

      (modify-services %desktop-services
        ;; greetd above logs in, on tty1 and tty2
        (delete gdm-service-type)
        (delete mingetty-service-type)
        ;; console fonts only where greetd runs: a font on a tty with no
        ;; login service (tty3-6, once mingetty is gone) fails the install
        ;; ("console-font-tty3 requires term-tty3")
        (console-font-service-type
         config => (filter (lambda (tty+font)
                             (member (car tty+font) '("tty1" "tty2")))
                           config))
        ;; PipeWire (pharper/home.scm) serves PulseAudio clients
        (delete pulseaudio-service-type)
        (network-manager-service-type
         config => (network-manager-configuration
                    (inherit config)
                    (vpn-plugins (list network-manager-openvpn))
                    (extra-configuration-files
                     `(("dns.conf" ,nm-global-dns)))))
        ;; substitutes from nonguix too (its kernel and firmware come
        ;; prebuilt instead of compiling for hours)
        (guix-service-type
         config => (guix-configuration
                    (inherit config)
                    (substitute-urls
                     (append %default-substitute-urls
                             (list "https://substitutes.nonguix.org")))
                    (authorized-keys
                     (cons nonguix-signing-key
                           %default-authorized-guix-keys)))))))))
