; escritor.s - Maneja la flash de configuración de la Xyloni desde la RAM
;
; Lo carga tools/flash.py con el depurador: pone los parámetros (p_op ...), el
; búfer, PC = inicio, y lo deja correr hasta el HALT. Resultado en R0:
;   0 bien, 1 operación desconocida, 3 la verificación falla (R1: dirección
;   del primer byte distinto en el búfer)
; Operaciones (p_op):
;   1  JEDEC ID: R1 = fabricante, R2 = tipo (byte alto) y capacidad (bajo)
;   2  borra los sectores de 4 KB desde la dirección (alineada a 4 KB) hasta
;      cubrir p_len bytes, graba el búfer por páginas de 256 y lo verifica
;   3  lee p_len bytes al búfer
;   4  orden cruda: con el CS activo, envía los p_len bytes del búfer y deja
;      en él los recibidos (para probar órdenes sueltas)
; Empieza despertando la flash (ABh). La flash va en el CS1 del SPI (docs/soc.md §8.9). Direcciones de 24 bits:
; p_ahi (bits 23-16) y p_alo (15-0). p_len de 1 a 65535 bytes.

        .include "updp11_soc.mac"

FL_CS = 1000                    ; CS1 en el CSR del SPI

        . = 1000
inicio: mov #pila, sp
        clr @#SPI0_DIV          ; SCK = reloj / 2
        jsr pc, sel             ; AB: la despierta del deep power-down
        mov #253, r0
        jsr pc, flx
        jsr pc, desel
        mov #200, r1
in_dp:  sob r1, in_dp           ; tRES1: 3 us
        mov p_op, r0
        cmp r0, #1
        beq op_id
        cmp r0, #2
        beq op_gr
        cmp r0, #3
        bne in_4
        jmp op_le
in_4:   cmp r0, #4
        beq op_cr
        mov #1, r0
        halt

; ----------------------------------------------------------- orden cruda
op_cr:  mov p_buf, r5
        mov p_len, r4
        jsr pc, sel
cr_b:   movb (r5), r0
        jsr pc, flx
        movb r0, (r5)+
        sob r4, cr_b
        jsr pc, desel
        clr r0
        halt

; ---------------------------------------------------------------- JEDEC ID
op_id:  jsr pc, sel
        mov #237, r0            ; 9F
        jsr pc, flx
        clr r0
        jsr pc, flx
        mov r0, r1
        clr r0
        jsr pc, flx
        mov r0, r2
        swab r2
        clr r0
        jsr pc, flx
        bis r0, r2
        jsr pc, desel
        clr r0
        halt

; ------------------------------------------------- borrar, grabar, verificar
op_gr:  mov p_ahi, r2
        mov p_alo, r3
        mov p_len, r1
gr_b:   jsr pc, wren
        mov #40, r0             ; 20: borra 4 KB
        jsr pc, ordad
        jsr pc, desel
        jsr pc, espera
        add #10000, r3
        adc r2
        cmp r1, #10000
        blos gr_p0
        sub #10000, r1
        br  gr_b

gr_p0:  mov p_ahi, r2
        mov p_alo, r3
        mov p_buf, r5
        mov p_len, r4
gr_p:   tst r4
        beq gr_v0
        jsr pc, wren
        mov #2, r0              ; 02: graba una página
        jsr pc, ordad
        mov r3, r1              ; bytes hasta el fin de la página ...
        bic #177400, r1
        neg r1
        add #400, r1
        cmp r1, r4              ; ... o de los datos
        blos gr_n
        mov r4, r1
gr_n:   sub r1, r4
        add r1, r3
        adc r2
gr_pb:  movb (r5)+, r0
        jsr pc, flx
        sob r1, gr_pb
        jsr pc, desel
        jsr pc, espera
        br  gr_p

gr_v0:  mov p_ahi, r2
        mov p_alo, r3
        mov p_buf, r5
        mov p_len, r4
        mov #3, r0              ; 03: lectura
        jsr pc, ordad
gr_v:   clr r0
        jsr pc, flx
        cmpb r0, (r5)+
        bne gr_mal
        sob r4, gr_v
        jsr pc, desel
        clr r0
        halt
gr_mal: jsr pc, desel
        dec r5
        mov r5, r1
        mov #3, r0
        halt

; ------------------------------------------------------------------ leer
op_le:  mov p_ahi, r2
        mov p_alo, r3
        mov p_buf, r5
        mov p_len, r4
        mov #3, r0
        jsr pc, ordad
le_b:   clr r0
        jsr pc, flx
        movb r0, (r5)+
        sob r4, le_b
        jsr pc, desel
        clr r0
        halt

; ------------------------------------------------------------- la flash
sel:    mov #FL_CS, @#SPI0_CSR
        rts pc

desel:  clr @#SPI0_CSR
        rts pc

; Selecciona la flash y envía la orden r0 con la dirección r2 (23-16), r3 (15-0)
ordad:  jsr pc, sel
        jsr pc, flx
        mov r2, r0
        jsr pc, flx
        mov r3, r0
        swab r0
        jsr pc, flx
        mov r3, r0
        jsr pc, flx
        rts pc

; 06: habilita la escritura
wren:   jsr pc, sel
        mov #6, r0
        jsr pc, flx
        jsr pc, desel
        rts pc

; 05: espera a que BUSY (bit 0 del estado) baje
espera: jsr pc, sel
        mov #5, r0
        jsr pc, flx
es_b:   clr r0
        jsr pc, flx
        bit #1, r0
        bne es_b
        jsr pc, desel
        rts pc

; Transfiere el byte bajo de r0; r0 = byte recibido
flx:    mov r0, @#SPI0_DATA
fx_w:   tstb @#SPI0_CSR
        bpl fx_w
        mov @#SPI0_DATA, r0
        rts pc

; ------------------------------------------------------------ parámetros
p_op:   .word 0
p_ahi:  .word 0
p_alo:  .word 0
p_len:  .word 0
p_buf:  .word 0
        .blkw 40
pila:
        .end inicio
