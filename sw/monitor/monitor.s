; monitor.s - Minimal ROM monitor of the uPDP-11 (classic PDP-11 profile)
;
; ROM at 174000-175777 (F800-FBFF). Uses the DL11 console by polling (no
; interrupts) and the top of RAM 017400-017777 (1F00-1FFF) for its stack and
; its line buffer.
;
; The monitor lives in core.s; here, the entry points.
;
; Entry points:
;   174000 (F800)  cold start (after reset)
;   174002 (F802)  return to the monitor without the banner: a program can
;                  end with  JMP @#174002
;
; Commands (one per line; upper or lower case):
;   E addr [n]         examine n words (1 by default)
;   D addr v1 v2 ...   deposit consecutive words
;   G addr             run at addr (SP = 017400)
; Numbers are octal; with a 0x prefix, hexadecimal. Each word is shown in
; octal and in hexadecimal:  001000: 012700 15C0

RCSR = 177560
RBUF = 177562
XCSR = 177564
XBUF = 177566

        . = 174000
cold:   br  init
warm:   br  prompt

        .include "core.s"
