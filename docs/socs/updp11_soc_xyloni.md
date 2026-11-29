# SoC `updp11_soc_xyloni`

SoC de la Xyloni: perfil clásico con registros de mapeo, GPIO, temporizador y SPI. **Generado** por `tools/socgen.py` desde [socs/xyloni.toml](../../socs/xyloni.toml); ver [socgen.md](../socgen.md).

| | |
|---|---|
| Reloj | 31250000 Hz (parámetro `CLK_HZ`) |
| CPU | updp11_core_unified, con EIS, arranque en `174000 (F800)` |
| Memoria | SRAM serie con caché de 8 KB por defecto (`HAS_SRAM = 1`) |
| Consola | DL11 a 115200 baudios, con el depurador |

## Mapa

| Direcciones | | |
|---|---|---|
| `000000`–`017777` | `0000`–`1FFF` | RAM, 8 KB de bloques (HAS_SRAM = 0) |
| `000000`–`157777` | `0000`–`DFFF` | RAM en la SRAM serie, con caché (HAS_SRAM = 1): 248 KB físicos, 56 KB a la vez por los registros de mapeo |
| `174000`–`175777` | `F800`–`FBFF` | ROM (monitor), 1 KB |
| `172340`–`172357` | `F4E0`–`F4EF` | registros de mapeo KISAR0-7 |
| `177572`–`177573` | `FF7A`–`FF7B` | SR0: habilitar el mapeo |
| `177560`–`177567` | `FF70`–`FF77` | consola DL11 «con»  vector 060 (30), vector 064 (34), BR4 |
| `177546`–`177547` | `FF66`–`FF67` | reloj de línea KW11-L «lclk»  vector 100 (40), BR6 |
| `177570`–`177571` | `FF78`–`FF79` | interruptores / visualización de la consola «swr» |
| `176000`–`176007` | `FC00`–`FC07` | GPIO «gpio0»  vector 300 (C0), BR4 |
| `176010`–`176017` | `FC08`–`FC0F` | temporizador «tim0»  vector 304 (C4), BR6 |
| `176020`–`176027` | `FC10`–`FC17` | SPI «spi0»  vector 310 (C8), BR4 |
| `177776`–`177777` | `FFFE`–`FFFF` | PSW (dentro del core) |

## Interrupciones

| Petición | Vector | Prioridad |
|---|---|---|
| con_rx_irq | `000060 (0030)` | BR4 |
| con_tx_irq | `000064 (0034)` | BR4 |
| lclk_irq | `000100 (0040)` | BR6 |
| gpio0_irq | `000300 (00C0)` | BR4 |
| tim0_irq | `000304 (00C4)` | BR6 |
| spi0_irq | `000310 (00C8)` | BR4 |

A igual prioridad gana la que está antes en la tabla.

## Registros

**consola DL11 «con» en 177560 (FF70)**

| Símbolo | Valor | |
|---|---|---|
| `RCSR` | `177560 (FF70)` | 7 DONE, 6 IE |
| `RBUF` | `177562 (FF72)` | 7-0 carácter; leerlo borra DONE |
| `XCSR` | `177564 (FF74)` | 7 READY, 6 IE |
| `XBUF` | `177566 (FF76)` | escribir envía el carácter |
| `VEC_RX` | `000060 (0030)` | vector, BR4 |
| `VEC_TX` | `000064 (0034)` | vector, BR4 |

**reloj de línea KW11-L «lclk» en 177546 (FF66)**

| Símbolo | Valor | |
|---|---|---|
| `LKS` | `177546 (FF66)` | 7 MONITOR (escribir 0 lo borra), 6 IE |
| `VEC_CLOCK` | `000100 (0040)` | vector, BR6 |

**interruptores / visualización de la consola «swr» en 177570 (FF78)**

| Símbolo | Valor | |
|---|---|---|
| `SWR` | `177570 (FF78)` | interruptores (al leer) |
| `DISP` | `177570 (FF78)` | visualización (al escribir) |

**GPIO «gpio0» en 176000 (FC00)**

| Símbolo | Valor | |
|---|---|---|
| `GPIO0_CSR` | `176000 (FC00)` | 7 CHG, 6 IE |
| `GPIO0_DIR` | `176002 (FC02)` | 1 = salida |
| `GPIO0_OUT` | `176004 (FC04)` | salidas |
| `GPIO0_IN` | `176006 (FC06)` | pines (solo lectura) |
| `VEC_GPIO0` | `000300 (00C0)` | vector, BR4 |

**temporizador «tim0» en 176010 (FC08)**

| Símbolo | Valor | |
|---|---|---|
| `TIM0_CSR` | `176010 (FC08)` | 0 RUN, 1 REP, 3-2 prescaler, 5 OUT, 6 IE, 7 DONE, 15 OVF |
| `TIM0_CSB` | `176012 (FC0A)` | recarga |
| `TIM0_CTR` | `176014 (FC0C)` | cuenta (solo lectura) |
| `VEC_TIM0` | `000304 (00C4)` | vector, BR6 |

**SPI «spi0» en 176020 (FC10)**

| Símbolo | Valor | |
|---|---|---|
| `SPI0_CSR` | `176020 (FC10)` | 0 CPHA, 1 CPOL, 2 LSB, 6 IE, 7 DONE, 11-8 CS |
| `SPI0_DATA` | `176022 (FC12)` | escribir envía; leer da lo recibido |
| `SPI0_DIV` | `176024 (FC14)` | SCK = reloj / (2 (DIV + 1)) |
| `VEC_SPI0` | `000310 (00C8)` | vector, BR4 |

**Bits del GPIO**

| Símbolo | Valor | |
|---|---|---|
| `GPIO_CHG` | `000200 (0080)` | alguna entrada ha cambiado (escribir 0 lo borra) |
| `GPIO_IE` | `000100 (0040)` | interrupción por cambio |

**Bits del temporizador**

| Símbolo | Valor | |
|---|---|---|
| `TIM_RUN` | `000001 (0001)` | contando |
| `TIM_REP` | `000002 (0002)` | repetir |
| `TIM_PS1` | `000000 (0000)` | prescaler 1 |
| `TIM_PS8` | `000004 (0004)` | prescaler 8 |
| `TIM_PS64` | `000010 (0008)` | prescaler 64 |
| `TIM_PS1024` | `000014 (000C)` | prescaler 1024 |
| `TIM_OUT` | `000040 (0020)` | nivel de la salida de onda |
| `TIM_IE` | `000100 (0040)` | interrupción |
| `TIM_DONE` | `000200 (0080)` | fin de cuenta (escribir 0 lo borra) |
| `TIM_OVF` | `100000 (8000)` | fin de cuenta con DONE a 1 |

**Bits del SPI**

| Símbolo | Valor | |
|---|---|---|
| `SPI_CPHA` | `000001 (0001)` | muestrear en el segundo flanco |
| `SPI_CPOL` | `000002 (0002)` | SCK a 1 en reposo |
| `SPI_LSB` | `000004 (0004)` | primero el bit bajo |
| `SPI_IE` | `000100 (0040)` | interrupción |
| `SPI_DONE` | `000200 (0080)` | listo |
| `SPI_CS0` | `000400 (0100)` | CS0 activa |
| `SPI_CS1` | `001000 (0200)` | CS1 activa |
| `SPI_CS2` | `002000 (0400)` | CS2 activa |
| `SPI_CS3` | `004000 (0800)` | CS3 activa |

**registros de mapeo en 172340 (F4E0) y 177572 (FF7A)**

| Símbolo | Valor | |
|---|---|---|
| `KISAR0` | `172340 (F4E0)` | página 0 (000000): marco de 8 KB en los bits 11-7 |
| `KISAR1` | `172342 (F4E2)` | página 1 (020000): marco de 8 KB en los bits 11-7 |
| `KISAR2` | `172344 (F4E4)` | página 2 (040000): marco de 8 KB en los bits 11-7 |
| `KISAR3` | `172346 (F4E6)` | página 3 (060000): marco de 8 KB en los bits 11-7 |
| `KISAR4` | `172350 (F4E8)` | página 4 (100000): marco de 8 KB en los bits 11-7 |
| `KISAR5` | `172352 (F4EA)` | página 5 (120000): marco de 8 KB en los bits 11-7 |
| `KISAR6` | `172354 (F4EC)` | página 6 (140000): marco de 8 KB en los bits 11-7 |
| `KISAR7` | `172356 (F4EE)` | página 7 (160000): marco de 8 KB en los bits 11-7 |
| `SR0` | `177572 (FF7A)` | bit 0: habilitar el mapeo |

**Bits y valores del mapeo**

| Símbolo | Valor | |
|---|---|---|
| `MAP_EN` | `000001 (0001)` | SR0: mapeo habilitado |
| `MAP_IO` | `007600 (0F80)` | KISAR de la página de E/S (760000) |

## Pines de los periféricos

| Dispositivo | Puerto |
|---|---|
| gpio0 | `input  wire [4:0] gpio0_i` |
| gpio0 | `output wire [4:0] gpio0_o` |
| gpio0 | `output wire [4:0] gpio0_oe` |
| tim0 | `output wire tim0_out` |
| spi0 | `output wire spi0_sck` |
| spi0 | `output wire spi0_mosi` |
| spi0 | `input  wire spi0_miso` |
| spi0 | `output wire spi0_cs_n` |

