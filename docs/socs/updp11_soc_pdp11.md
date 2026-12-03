# SoC `updp11_soc_pdp11`

Minimal SoC, "classic PDP-11" profile. **Generated** by `tools/socgen.py` from [socs/pdp11_classic.toml](../../socs/pdp11_classic.toml); see [socgen.md](../socgen.md).

| | |
|---|---|
| Clock | 33333333 Hz (parameter `CLK_HZ`) |
| CPU | updp11_core_unified, with EIS, starts at `174000 (F800)` |
| Memory | 8 KB of block RAM by default (`HAS_SRAM = 0`) |
| Console | DL11 at 115200 baud, with the debugger |

## Map

| Addresses | | |
|---|---|---|
| `000000`–`017777` | `0000`–`1FFF` | RAM, 8 KB of block RAM (HAS_SRAM = 0) |
| `000000`–`157777` | `0000`–`DFFF` | RAM, 56 KB in the serial SRAM, with cache (HAS_SRAM = 1) |
| `174000`–`175777` | `F800`–`FBFF` | ROM (monitor), 1 KB |
| `177560`–`177567` | `FF70`–`FF77` | DL11 console 'con'  vector 060 (30), vector 064 (34), BR4 |
| `177546`–`177547` | `FF66`–`FF67` | KW11-L line clock 'lclk'  vector 100 (40), BR6 |
| `177570`–`177571` | `FF78`–`FF79` | console switches / display 'swr' |
| `177776`–`177777` | `FFFE`–`FFFF` | PSW (inside the core) |

## Interrupts

| Request | Vector | Priority |
|---|---|---|
| con_rx_irq | `000060 (0030)` | BR4 |
| con_tx_irq | `000064 (0034)` | BR4 |
| lclk_irq | `000100 (0040)` | BR6 |

At equal priority, the one earlier in the table wins.

## Registers

**DL11 console 'con' at 177560 (FF70)**

| Symbol | Value | |
|---|---|---|
| `RCSR` | `177560 (FF70)` | 7 DONE, 6 IE |
| `RBUF` | `177562 (FF72)` | 7-0 character; reading it clears DONE |
| `XCSR` | `177564 (FF74)` | 7 READY, 6 IE |
| `XBUF` | `177566 (FF76)` | writing sends the character |
| `VEC_RX` | `000060 (0030)` | vector, BR4 |
| `VEC_TX` | `000064 (0034)` | vector, BR4 |

**KW11-L line clock 'lclk' at 177546 (FF66)**

| Symbol | Value | |
|---|---|---|
| `LKS` | `177546 (FF66)` | 7 MONITOR (writing 0 clears it), 6 IE |
| `VEC_CLOCK` | `000100 (0040)` | vector, BR6 |

**console switches / display 'swr' at 177570 (FF78)**

| Symbol | Value | |
|---|---|---|
| `SWR` | `177570 (FF78)` | switches (on read) |
| `DISP` | `177570 (FF78)` | display (on write) |

**Console line speeds (XCSR bits 4-3, not DEC)**

| Symbol | Value | |
|---|---|---|
| `CON_SPDM` | `000030 (0018)` | XCSR: the speed's bits |
| `CON_SPD` | `000007 (0007)` | the speeds there are: bit n speed n (0 the console's, 1 460800, 2 921600) |

