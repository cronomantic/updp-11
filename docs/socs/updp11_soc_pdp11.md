# SoC `updp11_soc_pdp11`

SoC mínimo, perfil «PDP-11 clásico». **Generado** por `tools/socgen.py` desde [socs/pdp11_clasico.toml](../../socs/pdp11_clasico.toml); ver [socgen.md](../socgen.md).

| | |
|---|---|
| Reloj | 33333333 Hz (parámetro `CLK_HZ`) |
| CPU | updp11_core_unified, con EIS, arranque en `174000 (F800)` |
| Memoria | 8 KB de RAM de bloques por defecto (`HAS_SRAM = 0`) |
| Consola | DL11 a 115200 baudios, con el depurador |

## Mapa

| Direcciones | | |
|---|---|---|
| `000000`–`017777` | `0000`–`1FFF` | RAM, 8 KB de bloques (HAS_SRAM = 0) |
| `000000`–`157777` | `0000`–`DFFF` | RAM, 56 KB en la SRAM serie, con caché (HAS_SRAM = 1) |
| `174000`–`175777` | `F800`–`FBFF` | ROM (monitor), 1 KB |
| `177560`–`177567` | `FF70`–`FF77` | consola DL11 «con»  vector 060 (30), vector 064 (34), BR4 |
| `177546`–`177547` | `FF66`–`FF67` | reloj de línea KW11-L «lclk»  vector 100 (40), BR6 |
| `177570`–`177571` | `FF78`–`FF79` | interruptores / visualización de la consola «swr» |
| `177776`–`177777` | `FFFE`–`FFFF` | PSW (dentro del core) |

## Interrupciones

| Petición | Vector | Prioridad |
|---|---|---|
| con_rx_irq | `000060 (0030)` | BR4 |
| con_tx_irq | `000064 (0034)` | BR4 |
| lclk_irq | `000100 (0040)` | BR6 |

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

