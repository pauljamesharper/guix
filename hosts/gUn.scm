;; gUn: Lenovo ThinkCentre neo 50a 27 Gen 5 (all-in-one, no battery),
;; i7-13620H, Intel graphics
;; scripts/install.sh writes this file from the hardware and the new
;; partitions; commit it after an install.
;;   sudo guix system reconfigure /etc/guix-config/hosts/gUn.scm
(add-to-load-path (dirname (dirname (current-filename))))
(use-modules (pharper system))

(pharper-system
 #:host-name "gUn"
 #:laptop? #f
 #:cpu 'intel
 #:fingerprint? #f
 ;; the disk's EFI partition and LUKS volume (install.sh fills these in)
 #:efi-uuid "@EFI_UUID@"
 #:luks-uuid "@LUKS_UUID@")
