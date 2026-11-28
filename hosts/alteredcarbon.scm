;; alteredcarbon: Lenovo ThinkPad X1 Carbon Gen 10 (21CB00BYFQ), i7-1255U, Iris Xe,
;; Intel Wi-Fi 6E, Synaptics fingerprint reader (06cb:00fc)
;; scripts/install.sh writes this file from the hardware and the new
;; partitions; commit it after an install.
;;   sudo guix system reconfigure /etc/guix-config/hosts/alteredcarbon.scm
(add-to-load-path (dirname (dirname (current-filename))))
(use-modules (pharper system))

(pharper-system
 #:host-name "alteredcarbon"
 #:laptop? #t
 #:cpu 'intel
 #:fingerprint? #t
 ;; the disk's EFI partition and LUKS volume (install.sh fills these in)
 #:efi-uuid "@EFI_UUID@"
 #:luks-uuid "@LUKS_UUID@")
