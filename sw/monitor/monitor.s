; monitor.s - Monitor mínimo de la ROM del uPDP-11 (perfil PDP-11 clásico)
;
; ROM en 174000-175777 (F800-FBFF). Usa la consola DL11 por sondeo (sin
; interrupciones) y la zona alta de la RAM 017400-017777 (1F00-1FFF) para su
; pila y su búfer de línea.
;
; El monitor está en nucleo.s; aquí, las entradas.
;
; Entradas:
;   174000 (F800)  arranque en frío (tras reset)
;   174002 (F802)  vuelta al monitor sin mensaje de bienvenida: un programa
;                  puede acabar con  JMP @#174002
;
; Órdenes (una por línea; mayúsculas o minúsculas):
;   E dir [n]          examina n palabras (1 por defecto)
;   D dir v1 v2 ...    deposita palabras consecutivas
;   G dir              ejecuta en dir (SP = 017400)
; Los números son octales; con prefijo 0x, hexadecimales. Cada palabra se
; muestra en octal y en hexadecimal:  001000: 012700 15C0

RCSR = 177560
RBUF = 177562
XCSR = 177564
XBUF = 177566

        . = 174000
cold:   br  init
warm:   br  prompt

        .include "nucleo.s"
