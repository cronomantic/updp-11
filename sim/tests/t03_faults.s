; Faults: odd address, non-existent memory, jumps to bad addresses,
; reserved instruction and JMP with mode 0
;
; The testbench's non-existent memory is at 177000-177377 (FE00-FEFF).
; The 004 handler logs the stacked PC; if "resume" is not zero, it returns there.
;
; EXPECT log    f1      ; odd word read: next PC
; EXPECT log+2  f2      ; odd word write
; EXPECT log+4  f3      ; non-existent memory read
; EXPECT log+6  f4      ; non-existent memory write
; EXPECT log+10 f5      ; non-existent memory byte
; EXPECT log+12 2001    ; jump to odd address: that address is pushed
; EXPECT log+14 177100  ; jump to non-existent memory
; EXPECT log+16 f8      ; reserved (trap to 010): address after the opcode
; EXPECT log+20 f9      ; JMP R0 (trap to 004)
; EXPECT count  110     ; 8 traps to 004 (+1) and one to 010 (+100)
; EXPECT keep   1234    ; the odd write wrote nothing

        . = 4
        .word trap4, 0
        . = 10
        .word trap10, 0

        . = 1000
start:  mov #stack, sp
        mov #log, r4

        mov #4001, r1
        mov (r1), r0            ; odd word (read)
f1:     mov #keep+1, r1
        clr (r1)                ; odd word (write). Not MOV: if its store
                                ; fails, the core does not leave MOV's flags (SIMH does)
f2:     mov @#177000, r0        ; non-existent (read)
f3:     clr @#177376            ; non-existent (write)
f4:     movb @#177001, r0       ; non-existent (byte)
f5:     mov #back6, @#resume
        jmp @#2001              ; jump to odd address
back6:  mov #back7, @#resume
        jmp @#177100            ; jump to non-existent memory
back7:  .word 007000            ; reserved
f8:     .word 000100            ; JMP R0
f9:     halt

trap4:  mov (sp), (r4)+
        inc @#count
        tst @#resume
        beq t4ret
        mov @#resume, (sp)
        clr @#resume
t4ret:  rti

trap10: mov (sp), (r4)+
        add #100, @#count
        rti

        . = 3000
stack:
        . = 4000
count:  .word 0
resume: .word 0
keep:   .word 1234
log:    .blkw 12
