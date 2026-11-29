/ sdspi.s - Los 512 bytes de un bloque de la SD por el SPI (lo llama sd.c)
/
/ El bucle va en ensamblador: con SCK a 25 MHz el SPI acaba antes que la CPU.
/ Registros del SPI: CSR (bit 7 DONE), DATA en +2. Conservan R2.

	.text
	.globl	_sd_rx512, _sd_tx512

/ void sd_rx512(volatile uint16_t *spi, void *buf): 512 bytes recibidos (enviando FF)
_sd_rx512:
	mov	r2, -(sp)
	mov	04(sp), r0		/ CSR
	mov	06(sp), r1		/ buf
	mov	$512, r2		/ decimal (sin 0 delante)
1:	mov	$0377, 02(r0)		/ DATA = FF: lanza el byte
2:	tstb	(r0)			/ DONE = bit 7
	bpl	2b
	movb	02(r0), (r1)+
	dec	r2
	bne	1b
	mov	(sp)+, r2
	rts	pc

/ void sd_tx512(volatile uint16_t *spi, const void *buf): 512 bytes enviados
_sd_tx512:
	mov	r2, -(sp)
	mov	04(sp), r0
	mov	06(sp), r1
	mov	$512, r2		/ decimal (sin 0 delante)
1:	movb	(r1)+, 02(r0)		/ DATA = byte
2:	tstb	(r0)
	bpl	2b
	dec	r2
	bne	1b
	mov	(sp)+, r2
	rts	pc
