;; The channels: Guix, and nonguix for the full kernel, firmware, Steam and
;; Firefox. Guix's history comes from /srv/guix, a local clone that
;; scripts/install.sh makes in small steps (one long download over a slow
;; link tends to fail and start over) and guix-update keeps current.
;; scripts/install.sh pins both to the commits this config was checked
;; against; `guix pull` and guix-update follow the branches.
(list (channel
        (name 'guix)
        (url "file:///srv/guix")
        (branch "master")
        (introduction
         (make-channel-introduction
          "9edb3f66fd807b096b48283debdcddccfea34bad"
          (openpgp-fingerprint
           "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"))))
      (channel
        (name 'nonguix)
        (url "https://gitlab.com/nonguix/nonguix")
        (branch "master")
        (introduction
         (make-channel-introduction
          "897c1a470da759236cc11798f4e0a5f7d4d59fbc"
          (openpgp-fingerprint
           "2A39 3FFF 68F4 EF7A 3D29  12AF 6F51 20A0 22FB B2D5")))))
