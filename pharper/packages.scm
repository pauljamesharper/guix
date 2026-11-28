;;; Packages this config adds, which Guix doesn't have: the mangobutter
;;; desktop's files and themes, its wallpaper palette tool and image
;;; viewer, Omarchy's themes, and two small shims. `guix build -L . -e
;;; '(@ (pharper packages) mangobutter)'` builds one on its own.
(define-module (pharper packages)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix download)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module (guix build-system trivial)
  #:use-module (guix build-system zig)
  #:use-module (guix build-system font)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages fontutils)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gnome)
  #:use-module (gnu packages image)
  #:use-module (gnu packages imagemagick)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages polkit)
  #:use-module (gnu packages python)
  #:use-module (gnu packages sdl)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages zig)
  #:export (mangobutter
            mangobutter-wallpaper
            orchis-gtk-theme-butter
            colloid-icon-theme-butter
            butterpal
            butterview
            omarchy-themes
            font-nerd-roboto-mono
            font-nerd-sauce-code-pro
            lxpolkit
            guix-update))

;;; The mangobutter setup (https://justaguy.dev/butter/mango): the
;;; Quickshell bar, lock screen and network panel, the scripts mango's keys
;;; run, and the dunst, rofi, kitty and swappy configs.  Its installer
;;; copies share/ to ~/.local/share/mango; here scripts/home-activate does,
;;; then runs ~/dotfiles/mango-shell/apply.sh for the bar changes.
(define mangobutter
  (package
    (name "mangobutter")
    ;; the commit the Debian and NixOS installs run, which mango-shell's
    ;; patches fit
    (version "0-unstable-2026-11-24")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://justaguy.dev/butter/mango")
             (commit "c09a61a9369855dca6baf5952aef70c3b8884604")))
       (file-name (git-file-name name version))
       (sha256
        (base32 "18v506yhf55my2a1p7fakz01g2qxj4j8hpny5058sicl0g5aasqz"))))
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((src (string-append #$output "/src")))
            (copy-recursively #$source src)
            (for-each make-file-writable (find-files src #:directories? #t))
            (with-directory-excursion src
              ;; the GTK template, icons and sounds are in the system profile
              (substitute* "share/scripts/gtk-theme"
                (("/usr/share/themes") "/run/current-system/profile/share/themes")
                (("/usr/share/icons") "/run/current-system/profile/share/icons"))
              (substitute* "share/quickshell/Pomodoro.qml"
                (("/usr/share/sounds") "/run/current-system/profile/share/sounds"))
              (substitute* "share/dunst/dunstrc"
                (("/usr/bin/rofi") "rofi")
                (("/usr/bin/xdg-open") "xdg-open"))
              ;; updates: guix-update (pull + reconfigure), not apt
              (substitute* "share/quickshell/Updates.qml"
                (((regexp-quote "sudo apt update && sudo apt full-upgrade; "))
                 "guix-update; "))
              (substitute* '("share/quickshell/LauncherPopup.qml"
                             "share/quickshell/Commands.qml")
                (((regexp-quote "sudo apt update && apt list --upgradable; "))
                 "guix-update --check; "))
              (substitute* "share/quickshell/UpdateCount.qml"
                (((regexp-quote
                   "apt-get -s -o Debug::NoLocking=1 dist-upgrade 2>/dev/null | grep -c '^Inst'"))
                 "echo 0")))
            (mkdir-p (string-append #$output "/share/mango-setup"))
            (copy-recursively (string-append src "/share")
                              (string-append #$output "/share/mango"))
            (for-each (lambda (d)
                        (copy-recursively
                         (string-append src "/" d)
                         (string-append #$output "/share/mango-setup/" d)))
                      '("config" "state"))
            (for-each (lambda (f) (chmod f #o755))
                      (find-files (string-append #$output
                                                 "/share/mango/scripts")))
            (delete-file-recursively src)))))
    (home-page "https://justaguy.dev/butter/mango")
    (synopsis "Mango desktop setup: Quickshell bar, scripts and themes")
    (description "The mangobutter files: the Quickshell bar, its scripts and
the configs it themes from the wallpaper.")
    (license license:expat)))

;;; The default wallpaper home-activate puts in ~/.local/share/wallpapers.
(define mangobutter-wallpaper
  (origin
    (method url-fetch)
    (uri "https://justaguy.dev/butter/wallpapers/raw/branch/main/mangobutter-journey.png")
    (file-name "mangobutter-journey.png")
    (sha256
     (base32 "1s03zrq8zbip98w4qp89ljks69pqd9i05a4909jln97l297ra5sl"))))

;;; The GTK template and icon themes Debian gets from butterrepo: prebuilt
;;; selections of vinceliuice's Orchis and Colloid (CSS and SVG only).
;;; mangobutter's gtk-theme recolours Orchis-Nord-Template on every
;;; wallpaper pick, so it must be this exact build.
(define* (butterrepo-deb name version hash subdir #:key synopsis)
  (package
    (name name)
    (version version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://apt.justaguy.dev/pool/main/"
                           name "_" version "_all.deb"))
       (sha256 (base32 hash))))
    (build-system gnu-build-system)
    (arguments
     (list
      #:tests? #f
      #:phases
      #~(modify-phases %standard-phases
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "ar" "x" source)
              ;; data.tar.xz or data.tar.zst; tar calls xz or zstd
              (invoke "tar" "xf" (car (find-files "." "^data\\.tar")))))
          (delete 'configure)
          (delete 'build)
          (replace 'install
            (lambda _
              (copy-recursively
               (string-append "usr/share/" #$subdir)
               (string-append #$output "/share/" #$subdir))))
          (delete 'strip)
          (delete 'validate-runpath))))
    (native-inputs (list zstd))
    (home-page "https://justaguy.dev/butter")
    (synopsis synopsis)
    (description synopsis)
    (license license:gpl3+)))

(define orchis-gtk-theme-butter
  (butterrepo-deb "orchis-gtk-theme-butter" "2026.07.07-1"
                  "04vkk167ca62jxad4w36y2kvinbcxp7cbmd6slc2ymfmy5zy3nvc"
                  "themes"
                  #:synopsis "Orchis GTK themes, as the butter setups ship them"))

(define colloid-icon-theme-butter
  (butterrepo-deb "colloid-icon-theme-butter" "2026.08.10-7"
                  "1zxijy4ndr3373vszrbndkvc50g6kx5ln1y1hkikaasl3yk6wz79"
                  "icons"
                  #:synopsis "Colloid icon themes, as the butter setups ship them"))

;;; butterpal: a wallpaper's palette, for the wallpaper picker (C, one file)
(define butterpal
  (package
    (name "butterpal")
    (version "0.3.4")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://justaguy.dev/drew/butterpal")
             (commit "2d951f57e91960a69e3a68b7082f5a44282df613")))
       (file-name (git-file-name name version))
       (sha256
        (base32 "17mn0kpgpnnnb4q4w490lm9d0kjczr9v6s86adkhwhvkchq9frpi"))))
    (build-system gnu-build-system)
    (arguments
     (list
      #:tests? #f
      #:make-flags #~(list (string-append "PREFIX=" #$output)
                           (string-append "CC=" #$(cc-for-target)))
      #:phases #~(modify-phases %standard-phases
                   (delete 'configure))))
    (home-page "https://justaguy.dev/drew/butterpal")
    (synopsis "A wallpaper's palette for the butter setups")
    (description "butterpal reads an image and prints the palette the butter
setups colour the bar, GTK and the terminal from.")
    (license license:gpl2)))

;;; butterview: the setup's image viewer (Zig 0.16 on SDL3)
(define butterview
  (package
    (name "butterview")
    (version "0.4.9")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://justaguy.dev/drew/butterview")
             (commit "613fe8070f7dfc5945b7260855fad10f7a262f66")))
       (file-name (git-file-name name version))
       (sha256
        (base32 "1vj08r9rgr0vmrqz3cdw1zbsa4ihs1cxp2mz9jaxih4dkihiacqy"))))
    (build-system zig-build-system)
    (arguments
     (list
      #:zig zig-0.16
      #:install-source? #f
      #:tests? #f
      #:zig-release-type "safe"
      #:zig-build-flags #~(list (string-append "-Dversion=" #$version))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'build+install 'install-data
            (lambda* (#:key inputs #:allow-other-keys)
              (let ((share (string-append #$output "/share")))
                (install-file "data/butterview.1" (string-append share "/man/man1"))
                (install-file "data/butterview.desktop"
                              (string-append share "/applications"))
                (install-file "data/butterview.svg"
                              (string-append share "/icons/hicolor/scalable/apps"))
                (install-file "data/butterview.conf.example"
                              (string-append share "/doc/butterview")))))
          (add-after 'install-data 'wrap
            (lambda _
              ;; spawned at runtime: fc-match for the font, wl-copy/xclip
              ;; for the clipboard, xdg-open and gio for "show in folder"
              (wrap-program (string-append #$output "/bin/butterview")
                `("PATH" prefix
                  (,#$(file-append fontconfig "/bin")
                   ,#$(file-append wl-clipboard "/bin")
                   ,#$(file-append xclip "/bin")
                   ,#$(file-append xdg-utils "/bin")
                   ,(string-append #$glib:bin "/bin")))))))))
    (native-inputs (list pkg-config))
    (inputs (list bash-minimal
                  dbus
                  fontconfig
                  `(,glib "bin")
                  glib
                  libjpeg-turbo
                  sdl3
                  sdl3-image
                  sdl3-ttf
                  wl-clipboard
                  xclip
                  xdg-utils))
    (home-page "https://justaguy.dev/drew/butterview")
    (synopsis "Small, fast image viewer on SDL3")
    (description "butterview is the butter setups' image viewer.")
    (license license:gpl3+)))

;;; Omarchy's themes for the mangobutter desktop: each theme's colors.toml
;;; turned into a mangobutter theme (scripts/themes reads
;;; share/butter-themes/*.conf), its wallpapers from
;;; omarchy-themes-backgrounds (WebP made JPEG, which the wallpaper picker
;;; and butterpal read), and its preview image for the theme picker
;;; (Super+Shift+T).  Both repos are MIT.
;;;   share/butter-themes/omarchy.conf      one [theme] section each
;;;   share/wallpapers/omarchy-<theme>-<name>.jpg
;;;   share/omarchy-themes/<theme>/preview.png
(define omarchy-source
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/basecamp/omarchy")
          (commit "cafb6981b6ebfbac8fc7164b32f94f20397f731c")))
    (file-name "omarchy-checkout")
    (sha256
     (base32 "0gclg78226gw5xf6cfl6w78wg1jnhmak0xrsfpmzcm0vcphdv86m"))))

(define omarchy-backgrounds-source
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/omacom/omarchy-themes-backgrounds")
          (commit "1bdb4aac72e5c3a834e1687624e05f311859e1b4")))
    (file-name "omarchy-themes-backgrounds-checkout")
    (sha256
     (base32 "1ghdrn1ggpfkmfbj07vy5gybcggz4c2b6y07bkmf4i22d191qaqs"))))

(define omarchy-themes
  (package
    (name "omarchy-themes")
    (version "0-unstable-2026-11-27")
    (source #f)
    (build-system gnu-build-system)
    (arguments
     (list
      #:tests? #f
      #:phases
      #~(modify-phases %standard-phases
          (delete 'unpack)
          (delete 'configure)
          (replace 'build
            (lambda _
              (invoke "python3" #$(local-file "files/omarchy-themes.py")
                      (string-append #$omarchy-source "/themes")
                      #$omarchy-backgrounds-source
                      #$output)))
          (delete 'install)
          (delete 'strip)
          (delete 'validate-runpath))))
    (native-inputs (list python imagemagick))
    (home-page "https://github.com/basecamp/omarchy")
    (synopsis "Omarchy's themes and wallpapers as mangobutter themes")
    (description "Omarchy's colour themes, their previews and wallpapers, in
the form the mangobutter theme and wallpaper pickers read.")
    (license license:expat)))

;;; mango/autostart.conf starts the polkit agent by its Debian name; here
;;; that's polkit-gnome's agent.
(define lxpolkit
  (package
    (name "lxpolkit")
    (version "0")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((bin (string-append #$output "/bin/lxpolkit")))
            (mkdir-p (dirname bin))
            (call-with-output-file bin
              (lambda (port)
                (format port "#!~a/bin/sh~%exec ~a/libexec/polkit-gnome-authentication-agent-1 \"$@\"~%"
                        #$bash-minimal #$polkit-gnome)))
            (chmod bin #o755)))))
    (home-page "https://gitlab.gnome.org/Archive/policykit-gnome")
    (synopsis "lxpolkit name for polkit-gnome's authentication agent")
    (description "Starts polkit-gnome's agent under the name mango's
autostart uses.")
    (license license:lgpl2.0+)))

;;; The Nerd Fonts the bar, kitty, rofi (RobotoMono) and Geany
;;; (SauceCodePro) use, which Guix doesn't package.
(define (nerd-font name archive hash)
  (package
    (name name)
    (version "3.4.0")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/ryanoasis/nerd-fonts/releases/download/v"
                           version "/" archive ".zip"))
       (sha256 (base32 hash))))
    (build-system font-build-system)
    (home-page "https://www.nerdfonts.com/")
    (synopsis (string-append archive " Nerd Font"))
    (description (string-append archive ", patched with the Nerd Fonts icons."))
    (license license:silofl1.1)))

(define font-nerd-roboto-mono
  (nerd-font "font-nerd-roboto-mono" "RobotoMono"
             "17rw233h9mhg4zsnpl54f5hs25b3ydrsp0kd8z05apwbpk8fk944"))

(define font-nerd-sauce-code-pro
  (nerd-font "font-nerd-sauce-code-pro" "SourceCodePro"
             "0lxdqpsd5j102djdwb1gy44z2ak99bssyfn0lz1bhq8pdmbwbazq"))

;;; guix-update (scripts/guix-update): the bar's Updates pill and the
;;; weekly check run it
(define guix-update
  (package
    (name "guix-update")
    (version "0")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((bin (string-append #$output "/bin/guix-update")))
            (mkdir-p (dirname bin))
            (copy-file #$(local-file "../scripts/guix-update") bin)
            (chmod bin #o755)))))
    (home-page "https://github.com/pauljamesharper/guix")
    (synopsis "Fetch Guix, pull the channels and reconfigure")
    (description "Updates this Guix System: its local Guix clone, the
channels, then the system and home.")
    (license license:gpl3+)))
