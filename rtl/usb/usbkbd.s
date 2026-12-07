; usbkbd.s - The micro-program of ulpi_kbd_host (rtl/usb/ulpi_kbd_host.v): a USB keyboard
; found, enumerated and read, its reports turned into a PS/2 keyboard's scan codes
;
; Assembled by tools/usbkbd_asm.py into usbkbd_rom.v (the program from 0, the table
; usage -> set 2 code at 300h). The instructions are in ulpi_kbd_host.v's header. Times in
; frames (milliseconds).

.equ ATTACH, 100            ; a keyboard on the line this long before the reset
.equ RESET, 50              ; the bus reset (SE0)
.equ RECOV, 10              ; after it
.equ RETRY, 500             ; after a failure
.equ DELAY, 500             ; typematic delay
.equ RATE, 91               ; typematic period (10.9 a second)

; the data memory: the variables, the reports, the packet received
.equ MODE, 0x00             ; SETS 2's: 1 full speed, 3 low speed (frames on)
.equ MPS, 0x01              ; endpoint 0's packets
.equ TOG, 0x02              ; endpoint 0's data toggle (0 DATA0, 1 DATA1)
.equ RTOG, 0x03             ; the keyboard endpoint's
.equ CFG, 0x04              ; the configuration's value
.equ INTF, 0x05             ; the keyboard's interface
.equ KEP, 0x06              ; its interrupt IN endpoint
.equ GOT, 0x07              ; bytes of a data stage so far
.equ RETR, 0x08             ; errors in a row
.equ WLEN, 0x09             ; bytes asked for
.equ KIND, 0x0A             ; 0 the device descriptor, 1 the configuration descriptor
.equ DPOS, 0x0B             ; the parser: the byte in the descriptor
.equ DLEN, 0x0C             ;   its length
.equ DTYPE, 0x0D            ;   its type
.equ CLS, 0x0E              ;   an interface's class
.equ SUB, 0x0F              ;   and subclass
.equ IFN, 0x10              ;   and number
.equ EPA, 0x11              ;   an endpoint's address
.equ KBD, 0x12              ;   1: in a boot keyboard's interface
.equ FOUND, 0x13            ;   1: its endpoint found
.equ RKEY, 0x14             ; the key that repeats (0: none)
.equ T1, 0x15
.equ T2, 0x16
.equ T3, 0x17
.equ JJ, 0x18               ; the outer loops' index
.equ BRK, 0x19              ; 1: emit a break
.equ OPT, 0x1A              ; 1: a STALL lets the request pass
.equ LEN, 0x1B              ; the packet's payload
.equ OLD, 0x20              ; the last report (8 bytes)
.equ NEW, 0x28              ; the new one
.equ RXB, 0x80              ; the packet received

        J       init

; ------------------------------------------------ 1: a keyboard gone (and after a failure)
start:  LDI     0
        SETS    2               ; no frames
        LDXI    0               ; every key released
clr:    LDI     0
        STX     NEW
        INX
        CMPX    8
        JNZ     clr
        CALL    diff
init:   LDI     0x66            ; OTG Control: the pull-downs (a host), DrvVbus(External)
        REGW    0x0A
        LDI     0x45            ; Function Control: full speed, SuspendM
        REGW    0x04
        REGR    0x00            ; TEMPORARY: read back (the debug readout)
        REGR    0x0A
        REGR    0x04

; ------------------------------------------------ a keyboard on the line
det:    TMR     ATTACH
det1:   LDS     0               ; the line: SE0 = nothing
        CMPI    0
        JZ      det
        JNT     det1
        ANDI    2               ; D- high: low speed
        JZ      isfs
        LDI     3
        J       spd
isfs:   LDI     1
spd:    ST      MODE
        LDI     0x50            ; the bus reset: the HS terminations hold SE0
        REGW    0x04
        REGR    0x04            ; TEMPORARY
        TMR     RESET
rst1:   JNT     rst1
        LD      MODE
        CMPI    3
        JZ      rls
        LDI     0x45            ; full speed
        J       rset
rls:    LDI     0x46            ; low speed
rset:   REGW    0x04
        LD      MODE
        SETS    2               ; frames on
        TMR     RECOV
rec:    JNT     rec

; ------------------------------------------------ the enumeration
        LDI     0
        SETS    0               ; address 0
        SETS    1               ; endpoint 0
        ST      FOUND
        ST      RKEY            ; nothing held, nothing repeating
        LDXI    0
clro:   STX     OLD
        INX
        CMPX    8
        JNZ     clro
        LDI     8
        ST      MPS
        ; GET_DESCRIPTOR (device), 8 bytes: endpoint 0's packets
        LDI     0x80
        TXB     0
        LDI     0x06
        TXB     1
        LDI     0x00
        TXB     2
        TXB     4
        TXB     5
        TXB     7
        LDI     0x01
        TXB     3
        LDI     8
        TXB     6
        ST      WLEN
        LDI     0
        ST      KIND
        CALL    ctlr
        ; SET_ADDRESS 1
        LDI     0x00
        TXB     0
        TXB     3
        TXB     4
        TXB     5
        TXB     6
        TXB     7
        ST      OPT
        LDI     0x05
        TXB     1
        LDI     1
        TXB     2
        CALL    ctlw
        LDI     1
        SETS    0
        TMR     3
sa1:    JNT     sa1
        ; GET_DESCRIPTOR (configuration), 255 bytes: parsed as they come
        LDI     0x80
        TXB     0
        LDI     0x06
        TXB     1
        LDI     0x00
        TXB     2
        TXB     4
        TXB     5
        TXB     7
        ST      DPOS
        ST      KBD
        LDI     0x02
        TXB     3
        LDI     0xFF
        TXB     6
        ST      WLEN
        LDI     1
        ST      KIND
        CALL    ctlr
        LD      FOUND
        CMPI    0
        JZ      fail            ; not a boot keyboard
        ; SET_CONFIGURATION
        LDI     0x00
        TXB     0
        TXB     3
        TXB     4
        TXB     5
        TXB     6
        TXB     7
        ST      OPT
        LDI     0x09
        TXB     1
        LD      CFG
        TXB     2
        CALL    ctlw
        ; SET_PROTOCOL boot (to the keyboard's interface; it may refuse)
        LDI     0x21
        TXB     0
        LDI     0x0B
        TXB     1
        LDI     0x00
        TXB     2
        TXB     3
        TXB     5
        TXB     6
        TXB     7
        LD      INTF
        TXB     4
        LDI     1
        ST      OPT
        CALL    ctlw
        ; SET_IDLE 0 (the same but for the request)
        LDI     0x0A
        TXB     1
        CALL    ctlw

; ------------------------------------------------ its reports
        LD      KEP
        SETS    1
        LDI     0
        ST      RTOG
        ST      RETR
run:    XFER    1               ; IN
        CMPI    3               ; NAK: nothing new
        JZ      rpt
        CMPI    4               ; STALL
        JZ      fail
        CMPI    5               ; nothing, or a bad packet
        JZ      rerr
        ADDI    0xFF            ; DATA0 -> 0, DATA1 -> 1
        CMP     RTOG
        JNZ     rok             ; (a repeat: the toggle not the expected one)
        LD      RTOG
        ADDI    1
        ANDI    1
        ST      RTOG
        LDS     1               ; a boot report: 8 bytes
        CMPI    8
        JNZ     rok
        LDXI    0
cp:     LDX     RXB
        STX     NEW
        INX
        CMPX    8
        JNZ     cp
        LD      NEW+2           ; ErrorRollOver (too many keys): ignored
        CMPI    1
        JZ      rok
        CALL    diff
rok:    LDI     0
        ST      RETR
rpt:    LD      RKEY            ; typematic: the last key, held
        CMPI    0
        JZ      run
        JNT     run
        TMR     RATE
        LDI     0
        ST      BRK
        LD      RKEY
        CALL    emit
        J       run
rerr:   LD      RETR
        ADDI    1
        ST      RETR
        CMPI    16
        JZ      fail
        J       rpt

; ------------------------------------------------ a failure: again after RETRY
fail:   LDI     0
        SETS    2
        TMR     RETRY
f1:     JNT     f1
        J       start

; ------------------------------------------------ a control read: SETUP (TXB), the data
; stage (INs, each packet's bytes to byte, until a short one or WLEN), the status (OUT)
ctlr:   LDI     0
        ST      RETR
cr_s:   XFER    0               ; SETUP
        JZ      cr_d            ; ACK
        CMPI    4
        JZ      fail
        CALL    err
        J       cr_s
cr_d:   LDI     1
        ST      TOG
        LDI     0
        ST      GOT
        ST      RETR
cr_in:  XFER    1               ; IN
        CMPI    3
        JZ      cr_in           ; NAK: next frame
        CMPI    4
        JZ      fail
        CMPI    5
        JZ      cr_e
        ADDI    0xFF
        CMP     TOG
        JNZ     cr_in           ; a repeat
        LD      TOG
        ADDI    1
        ANDI    1
        ST      TOG
        LDI     0
        ST      RETR
        LDS     1
        ST      LEN
        LDXI    0
cr_b:   TXA                     ; each byte, while it is in the packet and asked for
        CMP     LEN
        JZ      cr_end
        LD      GOT
        CMP     WLEN
        JZ      cr_end
        LDX     RXB
        CALL    byte
        LD      GOT
        ADDI    1
        ST      GOT
        INX
        J       cr_b
cr_end: LD      GOT             ; all, or a short packet: the status
        CMP     WLEN
        JZ      cr_st
        LD      LEN
        CMP     MPS
        JC      cr_st
        J       cr_in
cr_e:   CALL    err
        J       cr_in
cr_st:  LDI     0
        ST      RETR
cr_o:   XFER    2               ; OUT, DATA1, empty
        JZ      cr_r            ; ACK
        CMPI    4
        JZ      fail
        CMPI    3
        JZ      cr_o
        CALL    err
        J       cr_o
cr_r:   RET

; a control write without data: SETUP (TXB), the status (IN, an empty DATA1)
ctlw:   LDI     0
        ST      RETR
cw_s:   XFER    0
        JZ      cw_i
        CMPI    4
        JZ      cw_st
        CALL    err
        J       cw_s
cw_i:   LDI     0
        ST      RETR
cw_i1:  XFER    1
        CMPI    2               ; DATA1
        JZ      cw_r
        CMPI    3
        JZ      cw_i1
        CMPI    4
        JZ      cw_st
        CALL    err
        J       cw_i1
cw_st:  LD      OPT             ; a STALL: fine only if the request may be refused
        CMPI    0
        JZ      fail
cw_r:   RET

; an error: 16 in a row, a failure (the stack is dropped: fail starts again)
err:    LD      RETR
        ADDI    1
        ST      RETR
        CMPI    16
        JZ      fail
        RET

; ------------------------------------------------ a byte of a descriptor (A)
byte:   ST      T1
        LD      KIND
        CMPI    0
        JNZ     cfgb
        LD      GOT             ; the device descriptor: byte 7 is endpoint 0's size
        CMPI    7
        JNZ     b_r
        LD      T1
        ST      MPS
b_r:    RET
cfgb:   LD      DPOS            ; the configuration descriptor, descriptor by descriptor
        CMPI    0
        JNZ     c1
        LD      T1              ; its length (0: something is wrong, stop)
        ST      DLEN
        CMPI    0
        JNZ     cadv
        LD      WLEN
        ADDI    0xFF
        ST      GOT
        RET
c1:     CMPI    1
        JNZ     c2
        LD      T1              ; its type
        ST      DTYPE
        J       cadv
c2:     LD      DTYPE
        CMPI    2               ; the configuration: its value
        JNZ     c3
        LD      DPOS
        CMPI    5
        JNZ     cadv
        LD      T1
        ST      CFG
        J       cadv
c3:     CMPI    4               ; an interface: number, class, subclass, protocol
        JNZ     c4
        LD      DPOS
        CMPI    2
        JNZ     c3b
        LD      T1
        ST      IFN
        J       cadv
c3b:    CMPI    5
        JNZ     c3c
        LD      T1
        ST      CLS
        J       cadv
c3c:    CMPI    6
        JNZ     c3d
        LD      T1
        ST      SUB
        J       cadv
c3d:    CMPI    7
        JNZ     cadv
        LDI     0
        ST      KBD
        LD      CLS             ; 3/1/1: a boot keyboard
        CMPI    3
        JNZ     cadv
        LD      SUB
        CMPI    1
        JNZ     cadv
        LD      T1
        CMPI    1
        JNZ     cadv
        LDI     1
        ST      KBD
        J       cadv
c4:     CMPI    5               ; an endpoint of the keyboard's, the first interrupt IN
        JNZ     cadv
        LD      KBD
        CMPI    0
        JZ      cadv
        LD      FOUND
        CMPI    0
        JNZ     cadv
        LD      DPOS
        CMPI    2
        JNZ     c4b
        LD      T1
        ST      EPA
        J       cadv
c4b:    CMPI    3
        JNZ     cadv
        LD      T1
        ANDI    3
        CMPI    3
        JNZ     cadv
        LD      EPA
        ANDI    0x80
        JZ      cadv
        LD      EPA
        ANDI    0x0F
        ST      KEP
        LD      IFN
        ST      INTF
        LDI     1
        ST      FOUND
cadv:   LD      DPOS            ; the next byte; after the last, a new descriptor
        ADDI    1
        ST      DPOS
        CMP     DLEN
        JC      c_r
        LDI     0
        ST      DPOS
c_r:    RET

; ------------------------------------------------ NEW against OLD: the scan codes
diff:   LD      NEW             ; the modifiers that changed (usages E0-E7)
        ST      T1
        LD      OLD
        XOR     NEW
        ST      T2
        LDXI    0
dm:     LD      T1
        SHR                     ; C: the modifier's new state
        ST      T1
        LDI     0
        JC      dm1
        LDI     1
dm1:    ST      BRK
        LD      T2
        SHR                     ; C: changed
        ST      T2
        JNC     dm2
        TXA
        ADDI    0xE0
        CALL    emit
dm2:    INX
        CMPX    8
        JNZ     dm
        LDI     0               ; the keys released: in OLD, not in NEW
        ST      JJ
db:     LD      JJ
        TAX
        LDX     OLD+2
        ST      T1
        CMPI    0
        JZ      dbn
        CALL    innew
        JZ      dbn
        LDI     1
        ST      BRK
        LD      T1
        CALL    emit
        LD      T1
        CMP     RKEY
        JNZ     dbn
        LDI     0               ; (it was repeating)
        ST      RKEY
dbn:    LD      JJ
        ADDI    1
        ST      JJ
        CMPI    6
        JNZ     db
        LDI     0               ; the keys pressed: in NEW, not in OLD
        ST      JJ
dk:     LD      JJ
        TAX
        LDX     NEW+2
        ST      T1
        CMPI    0
        JZ      dkn
        CALL    inold
        JZ      dkn
        LDI     0
        ST      BRK
        LD      T1
        CALL    emit
        LD      T1              ; the newest repeats
        ST      RKEY
        TMR     DELAY
dkn:    LD      JJ
        ADDI    1
        ST      JJ
        CMPI    6
        JNZ     dk
        LDXI    0               ; OLD = NEW
dc:     LDX     NEW
        STX     OLD
        INX
        CMPX    8
        JNZ     dc
        RET

; Z = 1 if T1 is one of NEW's keys (innew) or OLD's (inold)
innew:  LDXI    0
in1:    LDX     NEW+2
        CMP     T1
        JZ      in_r
        INX
        CMPX    6
        JNZ     in1
        LDI     1               ; (not there: Z = 0)
        CMPI    0
in_r:   RET
inold:  LDXI    0
io1:    LDX     OLD+2
        CMP     T1
        JZ      io_r
        INX
        CMPX    6
        JNZ     io1
        LDI     1
        CMPI    0
io_r:   RET

; usage A as a make (BRK 0) or a break (BRK 1): [E0] [F0] code; nothing if it has none
emit:   LKP
        JZ      e_r
        ST      T3
        JNC     e1
        LDI     0xE0
        EMIT
e1:     LD      BRK
        CMPI    0
        JZ      e2
        LDI     0xF0
        EMIT
e2:     LD      T3
        EMIT
e_r:    RET

; ------------------------------------------------ the table: usage -> set 2 (100h: E0)
.tab 0x04, 0x01C            ; A-Z
.tab 0x05, 0x032
.tab 0x06, 0x021
.tab 0x07, 0x023
.tab 0x08, 0x024
.tab 0x09, 0x02B
.tab 0x0A, 0x034
.tab 0x0B, 0x033
.tab 0x0C, 0x043
.tab 0x0D, 0x03B
.tab 0x0E, 0x042
.tab 0x0F, 0x04B
.tab 0x10, 0x03A
.tab 0x11, 0x031
.tab 0x12, 0x044
.tab 0x13, 0x04D
.tab 0x14, 0x015
.tab 0x15, 0x02D
.tab 0x16, 0x01B
.tab 0x17, 0x02C
.tab 0x18, 0x03C
.tab 0x19, 0x02A
.tab 0x1A, 0x01D
.tab 0x1B, 0x022
.tab 0x1C, 0x035
.tab 0x1D, 0x01A
.tab 0x1E, 0x016            ; 1-9, 0
.tab 0x1F, 0x01E
.tab 0x20, 0x026
.tab 0x21, 0x025
.tab 0x22, 0x02E
.tab 0x23, 0x036
.tab 0x24, 0x03D
.tab 0x25, 0x03E
.tab 0x26, 0x046
.tab 0x27, 0x045
.tab 0x28, 0x05A            ; Enter, Esc, Backspace, Tab, Space
.tab 0x29, 0x076
.tab 0x2A, 0x066
.tab 0x2B, 0x00D
.tab 0x2C, 0x029
.tab 0x2D, 0x04E            ; - = [ ] \ (non-US #) ; ' ` , . /
.tab 0x2E, 0x055
.tab 0x2F, 0x054
.tab 0x30, 0x05B
.tab 0x31, 0x05D
.tab 0x32, 0x05D
.tab 0x33, 0x04C
.tab 0x34, 0x052
.tab 0x35, 0x00E
.tab 0x36, 0x041
.tab 0x37, 0x049
.tab 0x38, 0x04A
.tab 0x39, 0x058            ; Caps Lock
.tab 0x3A, 0x005            ; F1-F12
.tab 0x3B, 0x006
.tab 0x3C, 0x004
.tab 0x3D, 0x00C
.tab 0x3E, 0x003
.tab 0x3F, 0x00B
.tab 0x40, 0x083
.tab 0x41, 0x00A
.tab 0x42, 0x001
.tab 0x43, 0x009
.tab 0x44, 0x078
.tab 0x45, 0x007
.tab 0x46, 0x17C            ; Print Screen (as E0 7C), Scroll Lock (Pause: none)
.tab 0x47, 0x07E
.tab 0x49, 0x170            ; Insert, Home, Page Up, Delete, End, Page Down, arrows
.tab 0x4A, 0x16C
.tab 0x4B, 0x17D
.tab 0x4C, 0x171
.tab 0x4D, 0x169
.tab 0x4E, 0x17A
.tab 0x4F, 0x174
.tab 0x50, 0x16B
.tab 0x51, 0x172
.tab 0x52, 0x175
.tab 0x53, 0x077            ; the keypad
.tab 0x54, 0x14A
.tab 0x55, 0x07C
.tab 0x56, 0x07B
.tab 0x57, 0x079
.tab 0x58, 0x15A
.tab 0x59, 0x069
.tab 0x5A, 0x072
.tab 0x5B, 0x07A
.tab 0x5C, 0x06B
.tab 0x5D, 0x073
.tab 0x5E, 0x074
.tab 0x5F, 0x06C
.tab 0x60, 0x075
.tab 0x61, 0x07D
.tab 0x62, 0x070
.tab 0x63, 0x071
.tab 0x64, 0x061            ; < > (ISO), Menu
.tab 0x65, 0x12F
.tab 0x87, 0x051            ; the Japanese ones
.tab 0x88, 0x013
.tab 0x89, 0x06A
.tab 0x8A, 0x064
.tab 0x8B, 0x067
.tab 0xE0, 0x014            ; the modifiers: left Ctrl, Shift, Alt, GUI; right ones
.tab 0xE1, 0x012
.tab 0xE2, 0x011
.tab 0xE3, 0x11F
.tab 0xE4, 0x114
.tab 0xE5, 0x059
.tab 0xE6, 0x111
.tab 0xE7, 0x127
