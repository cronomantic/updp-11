; memtest.s - Prueba de la RAM: 56 KB en la SRAM serie con la caché
;
;   python tools/cargar.py sw/ejemplos/memtest.s
;
; Necesita la SRAM (HAS_SRAM = 1): por encima de 017777 sin ella no hay
; memoria. Recorre 003000-016777 y 020000-157777 (se salta el programa y la
; zona del monitor, 017000-017777). Cuatro pasadas de palabra con el valor
; (dirección XOR clave) y una quinta escribiendo cada palabra por bytes con
; MOVB. Cada pasada escribe todo y después lo comprueba: con 48 KB por encima
; de la caché de 8 KB, cada línea sale (sucia) y vuelve a leerse de la SRAM.
; Al primer error dice dónde, qué leyó y qué esperaba, y vuelve al monitor.

XCSR = 177564                   ; consola: estado de transmisión (bit 7 READY)
XBUF = 177566                   ; consola: dato a transmitir

        . = 1000
inicio: mov #titulo, r0
        jsr pc, puts
        clr r4                  ; r4 = pasada, 0..4
pasada: mov r4, r0
        asl r0
        mov claves(r0), r3      ; r3 = clave
        cmp r4, #4
        beq pa_1
        jsr pc, llenar          ; pasadas 0..3: palabras
        br  pa_2
pa_1:   jsr pc, llenab          ; pasada 4: bytes
pa_2:   jsr pc, compr
        tst r1
        bne error
        mov #m_pas, r0
        jsr pc, puts            ; "pasada "
        mov r4, r0
        add #'1, r0
        jsr pc, putc            ; número
        mov #m_cla, r0
        jsr pc, puts            ; ", clave "
        mov r3, r1
        jsr pc, putoh
        mov #m_bien, r0
        jsr pc, puts            ; ": bien"
        inc r4
        cmp r4, #5
        blo pasada
        mov #m_fin, r0
        jsr pc, puts
        jmp @#172002            ; vuelta al monitor

; Error: r1 = dirección, r0 = valor esperado
error:  mov r0, -(sp)
        mov r1, -(sp)
        mov #m_err, r0
        jsr pc, puts            ; "ERROR en "
        mov (sp), r1
        jsr pc, putoh
        mov #m_lei, r0
        jsr pc, puts            ; ": leído "
        mov (sp), r1
        mov (r1), r1
        jsr pc, putoh
        mov #m_esp, r0
        jsr pc, puts            ; ", esperado "
        mov 2(sp), r1
        jsr pc, putoh
        mov #crlf, r0
        jsr pc, puts
        cmp (sp)+, (sp)+
        jmp @#172002

; llenar: cada palabra de los rangos = dirección XOR r3. Cambia r0, r1, r2, r5.
llenar: mov #rangos, r5
ll_1:   mov (r5)+, r1           ; inicio (0: fin de la tabla)
        beq ll_3
        mov (r5)+, r2           ; fin, excluido
ll_2:   mov r1, r0
        xor r3, r0
        mov r0, (r1)+
        cmp r1, r2
        blo ll_2
        br  ll_1
ll_3:   rts pc

; llenab: lo mismo, escribiendo cada palabra en dos MOVB (alto primero).
llenab: mov #rangos, r5
lb_1:   mov (r5)+, r1
        beq lb_3
        mov (r5)+, r2
lb_2:   mov r1, r0
        xor r3, r0
        swab r0
        movb r0, 1(r1)          ; byte alto
        swab r0
        movb r0, (r1)           ; byte bajo
        tst (r1)+
        cmp r1, r2
        blo lb_2
        br  lb_1
lb_3:   rts pc

; compr: comprueba los rangos. Devuelve r1 = 0 si todo está bien; si no, r1 =
; dirección del primer error y r0 = valor esperado. Cambia r2 y r5.
compr:  mov #rangos, r5
co_1:   mov (r5)+, r1
        beq co_3
        mov (r5)+, r2
co_2:   mov r1, r0
        xor r3, r0
        cmp (r1)+, r0
        bne co_4
        cmp r1, r2
        blo co_2
        br  co_1
co_3:   rts pc
co_4:   tst -(r1)               ; vuelve a la dirección que falló
        rts pc

; putoh: escribe r1 en octal y en hexadecimal: "oooooo (hhhh)". Cambia r0 y r1.
putoh:  mov r1, -(sp)
        jsr pc, putoct
        mov #40, r0             ; ' '
        jsr pc, putc
        mov #50, r0             ; '('
        jsr pc, putc
        mov (sp)+, r1
        jsr pc, puthex
        mov #51, r0             ; ')'
        jsr pc, putc
        rts pc

; putoct: r1 en octal, 6 cifras. Cambia r0 y r1.
putoct: mov r2, -(sp)
        clr r0
        asl r1                  ; primera cifra: el bit 15
        rol r0
        add #'0, r0
        jsr pc, putc
        mov #5, r2
po_1:   clr r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        add #'0, r0
        jsr pc, putc
        sob r2, po_1
        mov (sp)+, r2
        rts pc

; puthex: r1 en hexadecimal, 4 cifras. Cambia r0 y r1.
puthex: mov r2, -(sp)
        mov #4, r2
ph_1:   clr r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        add #'0, r0
        cmp r0, #'9
        blos ph_2
        add #7, r0              ; '9'+1 -> 'A'
ph_2:   jsr pc, putc
        sob r2, ph_1
        mov (sp)+, r2
        rts pc

; puts: escribe la cadena terminada en 0 que apunta r0. Cambia r0 y r2.
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

; putc: escribe el carácter de r0, esperando a que el transmisor esté libre.
putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

rangos: .word 3000, 17000       ; [inicio, fin)
        .word 20000, 160000
        .word 0
claves: .word 0, 177777, 052525, 125252, 031463

titulo: .byte 15, 12
        .asciz /memtest: 003000-016777 y 020000-157777/
m_pas:  .byte 15, 12
        .asciz /pasada /
m_cla:  .asciz /, clave /
m_bien: .asciz /: bien/
m_fin:  .byte 15, 12
        .asciz /memtest: todo bien/
m_err:  .byte 15, 12
        .asciz /ERROR en /
m_lei:  .asciz /: leido /
m_esp:  .asciz /, esperado /
crlf:   .byte 15, 12, 0
        .even

        .end inicio
