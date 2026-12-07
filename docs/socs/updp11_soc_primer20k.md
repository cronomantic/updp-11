# SoC `updp11_soc_primer20k`

Tang Primer 20K SoC: classic profile with mapping registers, DDR3, GPIO, timer, SPI, VGA (over HDMI), keyboard, sound, 2D GPU and sound by samples. **Generated** by `tools/socgen.py` from [socs/primer20k.toml](../../socs/primer20k.toml); see [socgen.md](../socgen.md).

| | |
|---|---|
| Clock | 50400000 Hz (parameter `CLK_HZ`) |
| CPU | updp11_core_unified, with EIS, starts at `174000 (F800)` |
| Memory | DDR3 with a 32 KB cache by default (`HAS_SRAM = 1`) |
| Console | DL11 at 115200 baud, with the debugger |

## Map

| Addresses | | |
|---|---|---|
| `000000`–`017777` | `0000`–`1FFF` | RAM, 8 KB of block RAM (HAS_SRAM = 0) |
| `000000`–`157777` | `0000`–`DFFF` | RAM in the DDR3, with cache (HAS_SRAM = 1): 6144 KB physical, 56 KB at a time through the mapping registers |
| `174000`–`175777` | `F800`–`FBFF` | ROM (monitor), 1 KB |
| `172340`–`172357` | `F4E0`–`F4EF` | mapping registers KISAR0-7 |
| `177572`–`177573` | `FF7A`–`FF7B` | SR0: enable mapping |
| `172360`–`172377` | `F4F0`–`F4FF` | MAPX0-7: physical bits 22 and up of each page |
| `177560`–`177567` | `FF70`–`FF77` | DL11 console 'con'  vector 060 (30), vector 064 (34), BR4 |
| `177546`–`177547` | `FF66`–`FF67` | KW11-L line clock 'lclk'  vector 100 (40), BR6 |
| `177570`–`177571` | `FF78`–`FF79` | console switches / display 'swr' |
| `176000`–`176007` | `FC00`–`FC07` | GPIO 'gpio0'  vector 300 (C0), BR4 |
| `176010`–`176017` | `FC08`–`FC0F` | timer 'tim0'  vector 304 (C4), BR6 |
| `176020`–`176027` | `FC10`–`FC17` | SPI 'spi0'  vector 310 (C8), BR4 |
| `176030`–`176037` | `FC18`–`FC1F` | VGA text screen 'vga'  vector 314 (CC), BR4 |
| `160000`–`167777` | `E000`–`EFFF` | VGA text screen 'vga': screen (40 x 30 words: character and color) |
| `176040`–`176047` | `FC20`–`FC27` | PS/2 keyboard 'kbd'  vector 320 (D0), BR4 |
| `176050`–`176057` | `FC28`–`FC2F` | sound 'sound' |
| `176060`–`176077` | `FC30`–`FC3F` | 2D GPU 'gpu'  vector 324 (D4), BR4 |
| `176100`–`176137` | `FC40`–`FC5F` | sound by samples 'audio'  vector 330 (D8), BR4 |
| `177776`–`177777` | `FFFE`–`FFFF` | PSW (inside the core) |

## Interrupts

| Request | Vector | Priority |
|---|---|---|
| con_rx_irq | `000060 (0030)` | BR4 |
| con_tx_irq | `000064 (0034)` | BR4 |
| lclk_irq | `000100 (0040)` | BR6 |
| gpio0_irq | `000300 (00C0)` | BR4 |
| tim0_irq | `000304 (00C4)` | BR6 |
| spi0_irq | `000310 (00C8)` | BR4 |
| vga_irq | `000314 (00CC)` | BR4 |
| kbd_irq | `000320 (00D0)` | BR4 |
| gpu_irq | `000324 (00D4)` | BR4 |
| audio_irq | `000330 (00D8)` | BR4 |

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

**GPIO 'gpio0' at 176000 (FC00)**

| Symbol | Value | |
|---|---|---|
| `GPIO0_CSR` | `176000 (FC00)` | 7 CHG, 6 IE |
| `GPIO0_DIR` | `176002 (FC02)` | 1 = output |
| `GPIO0_OUT` | `176004 (FC04)` | outputs |
| `GPIO0_IN` | `176006 (FC06)` | pins (read only) |
| `VEC_GPIO0` | `000300 (00C0)` | vector, BR4 |

**timer 'tim0' at 176010 (FC08)**

| Symbol | Value | |
|---|---|---|
| `TIM0_CSR` | `176010 (FC08)` | 0 RUN, 1 REP, 3-2 prescaler, 5 OUT, 6 IE, 7 DONE, 15 OVF |
| `TIM0_CSB` | `176012 (FC0A)` | reload |
| `TIM0_CTR` | `176014 (FC0C)` | count (read only) |
| `VEC_TIM0` | `000304 (00C4)` | vector, BR6 |

**SPI 'spi0' at 176020 (FC10)**

| Symbol | Value | |
|---|---|---|
| `SPI0_CSR` | `176020 (FC10)` | 0 CPHA, 1 CPOL, 2 LSB, 6 IE, 7 DONE, 11-8 CS |
| `SPI0_DATA` | `176022 (FC12)` | writing sends; reading gives what was received |
| `SPI0_DIV` | `176024 (FC14)` | SCK = clock / (2 (DIV + 1)) |
| `VEC_SPI0` | `000310 (00C8)` | vector, BR4 |

**VGA text screen 'vga' at 176030 (FC18)**

| Symbol | Value | |
|---|---|---|
| `VGA_CSR` | `176030 (FC18)` | 7 VBL (writing 0 clears it), 6 IE, 0 UCH |
| `VGA_FRM` | `176032 (FC1A)` | frames since reset (read only) |
| `VGA_UADR` | `176034 (FC1C)` | user characters: (code - C0) x 8 + row; advances with UDAT |
| `VGA_UDAT` | `176036 (FC1E)` | row at UADR (8 bits) |
| `VGA_SCREEN` | `160000 (E000)` | screen: row x 40 + column; low byte character, high byte color |
| `VEC_VGA` | `000314 (00CC)` | vector, BR4 |

**PS/2 keyboard 'kbd' at 176040 (FC20)**

| Symbol | Value | |
|---|---|---|
| `KBD_CSR` | `176040 (FC20)` | 7 DONE (reading BUF clears it), 6 IE |
| `KBD_BUF` | `176042 (FC22)` | 7-0 keyboard byte; 15 ERROR, 14 OVERRUN, 13 FRAMING |
| `VEC_KBD` | `000320 (00D0)` | vector, BR4 |

**sound 'sound' at 176050 (FC28)**

| Symbol | Value | |
|---|---|---|
| `SOUND_FRQ` | `176050 (FC28)` | note: f = step / (16 x (FRQ + 1)); step about 25 MHz (clock / PRE) |
| `SOUND_VOL` | `176052 (FC2A)` | volume: 0 (silence) to 15 |

**2D GPU 'gpu' at 176060 (FC30)**

| Symbol | Value | |
|---|---|---|
| `GPU_CSR` | `176060 (FC30)` | 15 BUSY, 14 EMPTY, 7 FDONE (writing 0 clears it), 6 IE |
| `GPU_CMD` | `176062 (FC32)` | the blitter's command FIFO (write); free words (read) |
| `GPU_DCTL` | `176064 (FC34)` | 0 BMP, 1 TXT, 2 TRN, 7-4 TCOL |
| `GPU_DISPX` | `176066 (FC36)` | x of the screen in the VRAM (0-2047), from the next retrace |
| `GPU_DISPY` | `176070 (FC38)` | y of the screen in the VRAM (0-1023), from the next retrace |
| `GPU_PALIDX` | `176072 (FC3A)` | palette entry (0-255); goes on after each PALDAT access |
| `GPU_PALDAT` | `176074 (FC3C)` | the entry: red 14-10, green 9-5, blue 4-0 |
| `GPU_FENCE` | `176076 (FC3E)` | the label of the last FENCE command |
| `VEC_GPU` | `000324 (00D4)` | vector, BR4 |

**sound by samples 'audio' at 176100 (FC40)**

| Symbol | Value | |
|---|---|---|
| `AUDIO_CSR` | `176100 (FC40)` | 7-0: the voices' flags (a buffer taken; writing 1 clears it) |
| `AUDIO_ON` | `176102 (FC42)` | 7-0: voice playing (0 -> 1 starts it with its ADR and LEN) |
| `AUDIO_IE` | `176104 (FC44)` | 7-0: the flags that interrupt |
| `AUDIO_VSEL` | `176106 (FC46)` | the voice (0-7) of the registers below |
| `AUDIO_ADRL` | `176110 (FC48)` | next buffer: byte address in the VRAM, bits 15-0 |
| `AUDIO_ADRH` | `176112 (FC4A)` | bits 4-0: address bits 20-16 |
| `AUDIO_LENL` | `176114 (FC4C)` | next buffer: length in samples, bits 15-0 |
| `AUDIO_LENH` | `176116 (FC4E)` | bits 4-0: length bits 20-16 |
| `AUDIO_RATE` | `176120 (FC50)` | samples per output sample, 4.12 (AUDIO_R48: 48 kHz) |
| `AUDIO_VOL` | `176122 (FC52)` | 7-0 left, 15-8 right (0-255) |
| `AUDIO_CTL` | `176124 (FC54)` | 0 ONE: stop at the end of the buffer |
| `AUDIO_POS` | `176126 (FC56)` | (read) bits 15-0 of the sample being played in the buffer |
| `VEC_AUDIO` | `000330 (00D8)` | vector, BR4 |

**Bits and values: GPIO**

| Symbol | Value | |
|---|---|---|
| `GPIO_CHG` | `000200 (0080)` | some input has changed (writing 0 clears it) |
| `GPIO_IE` | `000100 (0040)` | interrupt on change |

**Bits and values: timer**

| Symbol | Value | |
|---|---|---|
| `TIM_RUN` | `000001 (0001)` | counting |
| `TIM_REP` | `000002 (0002)` | repeat |
| `TIM_PS1` | `000000 (0000)` | prescaler 1 |
| `TIM_PS8` | `000004 (0004)` | prescaler 8 |
| `TIM_PS64` | `000010 (0008)` | prescaler 64 |
| `TIM_PS1024` | `000014 (000C)` | prescaler 1024 |
| `TIM_OUT` | `000040 (0020)` | level of the waveform output |
| `TIM_IE` | `000100 (0040)` | interrupt |
| `TIM_DONE` | `000200 (0080)` | end of count (writing 0 clears it) |
| `TIM_OVF` | `100000 (8000)` | end of count with DONE already set |

**Bits and values: SPI**

| Symbol | Value | |
|---|---|---|
| `SPI_CPHA` | `000001 (0001)` | sample on the second edge |
| `SPI_CPOL` | `000002 (0002)` | SCK idles high |
| `SPI_LSB` | `000004 (0004)` | low bit first |
| `SPI_IE` | `000100 (0040)` | interrupt |
| `SPI_DONE` | `000200 (0080)` | ready |
| `SPI_CS0` | `000400 (0100)` | CS0 active |
| `SPI_CS1` | `001000 (0200)` | CS1 active |
| `SPI_CS2` | `002000 (0400)` | CS2 active |
| `SPI_CS3` | `004000 (0800)` | CS3 active |

**Bits and values: VGA text screen**

| Symbol | Value | |
|---|---|---|
| `VGA_VBL` | `000200 (0080)` | vertical retrace started (60 per second) |
| `VGA_IE` | `000100 (0040)` | interrupt on every retrace |
| `VGA_UCH` | `000001 (0001)` | codes C0-FF are the user characters |
| `VGA_USER` | `000300 (00C0)` | first code of the user characters |
| `VGA_COLS` | `000050 (0028)` | characters per row |
| `VGA_ROWS` | `000036 (001E)` | rows |
| `COLOR_BLACK` | `000000 (0000)` | color 0 |
| `COLOR_BLUE` | `000001 (0001)` | color 1 |
| `COLOR_GREEN` | `000002 (0002)` | color 2 |
| `COLOR_CYAN` | `000003 (0003)` | color 3 |
| `COLOR_RED` | `000004 (0004)` | color 4 |
| `COLOR_MAGENTA` | `000005 (0005)` | color 5 |
| `COLOR_BROWN` | `000006 (0006)` | color 6 |
| `COLOR_LIGHT_GRAY` | `000007 (0007)` | color 7 |
| `COLOR_DARK_GRAY` | `000010 (0008)` | color 8 |
| `COLOR_LIGHT_BLUE` | `000011 (0009)` | color 9 |
| `COLOR_LIGHT_GREEN` | `000012 (000A)` | color 10 |
| `COLOR_LIGHT_CYAN` | `000013 (000B)` | color 11 |
| `COLOR_LIGHT_RED` | `000014 (000C)` | color 12 |
| `COLOR_LIGHT_MAGENTA` | `000015 (000D)` | color 13 |
| `COLOR_YELLOW` | `000016 (000E)` | color 14 |
| `COLOR_WHITE` | `000017 (000F)` | color 15 |

**Bits and values: PS/2 keyboard**

| Symbol | Value | |
|---|---|---|
| `PS2_DONE` | `000200 (0080)` | there is a byte in BUF |
| `PS2_IE` | `000100 (0040)` | interrupt |
| `PS2_ERROR` | `100000 (8000)` | OVERRUN or FRAMING |
| `PS2_OVERRUN` | `040000 (4000)` | the previous byte was lost |
| `PS2_FRAMING` | `020000 (2000)` | bad frame (start, parity or stop) |

**Bits and values: 2D GPU**

| Symbol | Value | |
|---|---|---|
| `GPU_BUSY` | `100000 (8000)` | CSR: the blitter works |
| `GPU_EMPTY` | `040000 (4000)` | CSR: the command FIFO is empty |
| `GPU_FDONE` | `000200 (0080)` | CSR: a FENCE command was reached (writing 0 clears it) |
| `GPU_IE` | `000100 (0040)` | CSR: interrupt on FENCE |
| `GPU_BMP` | `000001 (0001)` | DCTL: the bitmap shows |
| `GPU_TXT` | `000002 (0002)` | DCTL: the text shows |
| `GPU_TRN` | `000004 (0004)` | DCTL: the text's background TCOL is transparent |
| `GPU_TCOL` | `000020 (0010)` | DCTL: TCOL (bits 7-4) is the colour x this |

**Bits and values: sound by samples**

| Symbol | Value | |
|---|---|---|
| `AUDIO_ONE` | `000001 (0001)` | CTL: stop at the end of the buffer |
| `AUDIO_R48` | `010000 (1000)` | RATE: the sample's own rate is 48 kHz |

**mapping registers at 172340 (F4E0) and 177572 (FF7A), 172360 (F4F0)**

| Symbol | Value | |
|---|---|---|
| `KISAR0` | `172340 (F4E0)` | page 0 (000000): 8 KB frame in bits 15-7 |
| `KISAR1` | `172342 (F4E2)` | page 1 (020000): 8 KB frame in bits 15-7 |
| `KISAR2` | `172344 (F4E4)` | page 2 (040000): 8 KB frame in bits 15-7 |
| `KISAR3` | `172346 (F4E6)` | page 3 (060000): 8 KB frame in bits 15-7 |
| `KISAR4` | `172350 (F4E8)` | page 4 (100000): 8 KB frame in bits 15-7 |
| `KISAR5` | `172352 (F4EA)` | page 5 (120000): 8 KB frame in bits 15-7 |
| `KISAR6` | `172354 (F4EC)` | page 6 (140000): 8 KB frame in bits 15-7 |
| `KISAR7` | `172356 (F4EE)` | page 7 (160000): 8 KB frame in bits 15-7 |
| `SR0` | `177572 (FF7A)` | bit 0: enable mapping |
| `MAPX` | `172360 (F4F0)` | MAPX0: the base of the eight |
| `MAPX0` | `172360 (F4F0)` | physical address bits 22 and up of page 0 |
| `MAPX1` | `172362 (F4F2)` | physical address bits 22 and up of page 1 |
| `MAPX2` | `172364 (F4F4)` | physical address bits 22 and up of page 2 |
| `MAPX3` | `172366 (F4F6)` | physical address bits 22 and up of page 3 |
| `MAPX4` | `172370 (F4F8)` | physical address bits 22 and up of page 4 |
| `MAPX5` | `172372 (F4FA)` | physical address bits 22 and up of page 5 |
| `MAPX6` | `172374 (F4FC)` | physical address bits 22 and up of page 6 |
| `MAPX7` | `172376 (F4FE)` | physical address bits 22 and up of page 7 |

**Mapping bits and values**

| Symbol | Value | |
|---|---|---|
| `MAP_EN` | `000001 (0001)` | SR0: mapping enabled |
| `MAP_IO` | `177600 (FF80)` | KISAR of the I/O page (37760000), with its MAPX at 0 |
| `MAP_NFR` | `001400 (0300)` | RAM frames: 0 to 767 (6144 KB) |

**Console line speeds (XCSR bits 4-3, not DEC)**

| Symbol | Value | |
|---|---|---|
| `CON_SPDM` | `000030 (0018)` | XCSR: the speed's bits |
| `CON_SPD` | `000007 (0007)` | the speeds there are: bit n speed n (0 the console's, 1 460800, 2 921600) |

**Flash on CS1 of the SPI (address bits 23-16: 64 KB units)**

| Symbol | Value | |
|---|---|---|
| `FLASH_FW` | `000040 (0020)` | the firmware (0x200000) |
| `FLASH_SLOTS` | `000060 (0030)` | the first file slot (0x300000) |
| `FLASH_NSLOTS` | `000020 (0010)` | file slots (16), of 64 KB |

## Peripheral pins

| Device | Port |
|---|---|
| gpio0 | `input  wire [4:0] gpio0_i` |
| gpio0 | `output wire [4:0] gpio0_o` |
| gpio0 | `output wire [4:0] gpio0_oe` |
| tim0 | `output wire tim0_out` |
| spi0 | `output wire spi0_sck` |
| spi0 | `output wire spi0_mosi` |
| spi0 | `input  wire spi0_miso` |
| spi0 | `output wire [1:0] spi0_cs_n` |
| vga | `output wire [1:0] vga_r` |
| vga | `output wire [1:0] vga_g` |
| vga | `output wire [1:0] vga_b` |
| vga | `output wire vga_hs` |
| vga | `output wire vga_vs` |
| vga | `input  wire vga_pclk` |
| vga | `input  wire vga_prst` |
| kbd | `input  wire kbd_clk` |
| kbd | `input  wire kbd_dat` |
| sound | `output wire sound_out` |
| sound | `output wire sound_wave` |
| sound | `output wire [3:0] sound_vol` |
| gpu | `output wire [7:0] gpu_r` |
| gpu | `output wire [7:0] gpu_g` |
| gpu | `output wire [7:0] gpu_b` |
| gpu | `output wire gpu_hs` |
| gpu | `output wire gpu_vs` |
| audio | `output wire [15:0] audio_l` |
| audio | `output wire [15:0] audio_r` |
| audio | `output wire audio_t` |

