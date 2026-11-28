;;; pharper's home, via Guix Home (the system installs it:
;;; guix-home-service-type in pharper/system.scm).  The dotfiles
;;; (~/dotfiles, branch guix_new, stow) stay the source of every config
;;; file, editable in place as on Debian and NixOS: this installs the
;;; programs, runs the session services, and scripts/home-activate stows
;;; the dotfiles and sets up the mangobutter files.
(define-module (pharper home)
  #:use-module (gnu home)
  #:use-module (gnu home services)
  #:use-module (gnu home services desktop)
  #:use-module (gnu home services shells)
  #:use-module (gnu home services shepherd)
  #:use-module (gnu home services sound)
  #:use-module (gnu services)
  #:use-module (gnu packages)
  #:use-module (gnu packages admin)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages gnome)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gawk)
  #:use-module (gnu packages package-management)
  #:use-module (gnu packages rust-apps)
  #:use-module (gnu services shepherd)
  #:use-module (guix gexp)
  #:use-module (pharper packages)
  #:export (pharper-home))

;;; Debian's APT_PACKAGES (the desktop's own programs are system packages,
;;; pharper/system.scm).  Claude Code, gh, uv, cliamp, etesync-dav, lazygit,
;;; gum and the pipx apps (khal, khard, vdirsyncer, beancount, fava,
;;; yt-dlp) are mise tools, as on Debian (the dotfiles' mise package).
(define %home-package-names
  '(;; build tools
    "gcc-toolchain" "make" "cmake" "pkg-config"
    ;; core cli
    "git" "git-lfs" "stow" "password-store" "tmux" "gnupg" "pinentry"
    "unzip" "zip" "7zip" "jq" "ripgrep" "fd" "bat" "tree" "htop"
    "starship" "lsd" "micro"
    ;; Omarchy's shell tools
    "fzf" "zoxide" "eza" "bash-completion" "tealdeer" "ruby"
    ;; the shell functions (rsw, format-drive)
    "rsync" "inotify-tools" "file" "lsof" "strace" "gdb"
    "mise" "pipx" "python"
    ;; desktop programs
    "firefox" "emacs-pgtk" "libreoffice" "nautilus" "zenity" "alsa-utils"
    "mpv" "yazi"
    ;; screenrecord, capture-menu, transcode, capture-text
    "wf-recorder" "zbar" "v4l-utils" "imagemagick" "ffmpeg" "hyprpicker"
    "tesseract-ocr" "tesseract-ocr-tessdata-fast"
    ;; Emacs spell checking (en_AU)
    "hunspell" "hunspell-dict-en-au"
    ;; spd-say
    "speech-dispatcher" "espeak-ng"
    ;; desktop apps (Discord and LocalSend come from Flathub, below)
    "telegram-desktop" "icedove-wayland" "anki"))

;;; Flathub apps, for what Guix doesn't have: the bar's Focus Timer pill
;;; talks to Focus Timer over D-Bus; Discord; LocalSend (its port, 53317,
;;; is open on the firewall).  Installed per user, once the network is
;;; up; ones already there are left alone.
(define %flatpak-apps
  '("io.github.focustimerhq.FocusTimer"
    "com.discordapp.Discord"
    "org.localsend.localsend_app"))

(define flatpak-apps-script
  (program-file
   "flatpak-apps"
   #~(let ((flatpak #$(file-append flatpak "/bin/flatpak")))
       (let loop ((tries 0))
         ;; wait for the network (up to an hour)
         (unless (or (> tries 60)
                     (zero? (system* flatpak "--user" "remote-add"
                                     "--if-not-exists" "flathub"
                                     "https://dl.flathub.org/repo/flathub.flatpakrepo")))
           (sleep 60)
           (loop (+ tries 1))))
       (apply system* flatpak "--user" "install" "--noninteractive"
              "--or-update" "flathub" '#$%flatpak-apps))))

(define (home-path . parts)
  #~(string-append (getenv "HOME") #$@parts))

(define %session-services
  (list
   ;; gnome-keyring's ssh agent, at $XDG_RUNTIME_DIR/gcr/ssh (the
   ;; dotfiles' mango env points SSH_AUTH_SOCK there); key passphrases saved
   ;; in the login keyring load by themselves
   (shepherd-service
    (provision '(gcr-ssh-agent))
    (requirement '(dbus))
    (documentation "gcr's ssh agent, backed by gnome-keyring.")
    (start #~(make-forkexec-constructor
              (list #$(file-append gcr "/libexec/gcr-ssh-agent")
                    "--base-dir"
                    (string-append (getenv "XDG_RUNTIME_DIR") "/gcr"))))
    (stop #~(make-kill-destructor))
    (respawn? #t))

   ;; EteSync's CalDAV/CardDAV bridge on localhost:37358 (a mise tool)
   (shepherd-service
    (provision '(etesync-dav))
    (documentation "EteSync DAV: CalDAV/CardDAV bridge to EteSync.")
    (start #~(make-forkexec-constructor
              (list #$(home-path "/.local/share/mise/shims/etesync-dav"))
              #:directory (getenv "HOME")))
    (stop #~(make-kill-destructor))
    (respawn? #t)
    (respawn-delay 10))

   ;; the Flathub apps above, in the background
   (shepherd-service
    (provision '(flatpak-apps))
    (documentation "Install the Flathub apps this home wants.")
    (one-shot? #t)
    (start #~(lambda _
               (fork+exec-command (list #$flatpak-apps-script))
               #t)))

   ;; the bar's agents panel (Claude Code limits and usage), every 15 min
   ;; (a plain path: shepherd-timer quotes its command, so no $HOME here)
   (shepherd-timer '(agent-usage) "*/15 * * * *"
                   #~("/home/pharper/.local/bin/agent-usage")
                   #:documentation "Refresh the bar's agents panel.")
   ;; mise's tools, kept current daily
   (shepherd-timer '(mise-upgrade) "0 12 * * *"
                   #~(#$(file-append mise "/bin/mise") "upgrade" "--yes")
                   #:documentation "Upgrade mise-managed tools.")
   ;; weekly: a notification when Guix has new commits (guix-update --check)
   (shepherd-timer '(guix-update-check) "0 10 * * 1"
                   #~("/run/current-system/profile/bin/guix-update"
                      "--check" "--notify")
                   #:documentation "Check for Guix updates.")))

;;; The dotfiles, the mangobutter files, Omarchy's themes and wallpapers
;;; (scripts/home-activate), on every boot and reconfigure
(define home-activate
  #~(begin
      (setenv "PATH"
              (string-join
               (list #$(file-append stow "/bin") #$(file-append coreutils "/bin")
                     #$(file-append findutils "/bin") #$(file-append sed "/bin")
                     #$(file-append gawk "/bin") #$(file-append grep "/bin")
                     #$(file-append patch "/bin") #$(file-append diffutils "/bin")
                     #$(file-append bash "/bin") #$(file-append dconf "/bin")
                     (string-append #$glib:bin "/bin"))
               ":"))
      (setenv "MANGOBUTTER" #$mangobutter)
      (setenv "DEFAULT_WALLPAPER" #$mangobutter-wallpaper)
      (setenv "OMARCHY_THEMES" #$omarchy-themes)
      (system* #$(file-append bash "/bin/bash")
               #$(local-file "../scripts/home-activate"))))

(define git-config
  (plain-file "git-config" "\
[user]
\tname = Paul Harper
\temail = harper.paul.j@gmail.com
"))

(define pharper-home
  (home-environment
    (packages (specifications->packages %home-package-names))
    (services
     (append
      (list
       (service home-dbus-service-type)
       (service home-pipewire-service-type)
       (simple-service 'session-services home-shepherd-service-type
                       %session-services)
       (simple-service 'dotfiles home-activation-service-type
                       home-activate)
       (simple-service 'git-config home-xdg-configuration-files-service-type
                       `(("git/config" ,git-config)))
       ;; Guix Home writes ~/.profile; it sources the dotfiles' own
       ;; (bash/.config/bash/profile.sh on the guix_new branch)
       (simple-service 'dotfiles-profile home-shell-profile-service-type
                       (list (plain-file "dotfiles-profile" "\
[ -f \"$HOME/.config/bash/profile.sh\" ] && . \"$HOME/.config/bash/profile.sh\"
")))
       ;; Flatpak apps in menus and the launcher
       (simple-service 'flatpak-data-dirs home-environment-variables-service-type
                       '(("XDG_DATA_DIRS" . "$XDG_DATA_DIRS:$HOME/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share"))))
      %base-home-services))))
