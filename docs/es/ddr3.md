# Un controlador DDR3 para las FPGA GW2A de Gowin

*[English](../../rtl/ddr3/README.md)*

Un controlador de SDRAM DDR3 para las FPGA GW2A de Gowin (GW2A-18, GW2AR-18, GW2A-55), hecho
con sus primitivas de E/S de memoria a una relación de relojes 1:4 y con su propia
calibración. No depende del resto de este repositorio: los cinco ficheros de
[rtl/ddr3](../../rtl/ddr3) son todo lo que necesita (y su adaptador opcional a los clientes
de memoria del uPDP-11 tampoco necesita nada más).

| Fichero | Qué es |
|---|---|
| `ddr3_gw2a.v` | El módulo de arriba: la interfaz de usuario (en el reloj del usuario), las colas hasta el reloj del motor, el motor y el PHY |
| `ddr3_ctrl.v` | El motor, en pclk: arranque, calibración, refresco, las órdenes |
| `ddr3_gw2a_phy.v` | Los pines: DLL, DQS, OSER8, OSER8_MEM, IDES8_MEM, IODELAY y búferes de Gowin |
| `ddr3_afifo.v` | Una FIFO pequeña entre relojes no relacionados (punteros Gray a través de dos registros) |
| `ddr3_updp11.v` | Opcional: los cuatro clientes de memoria del uPDP-11 (caché, vídeo, sonido, blitter) sobre la interfaz de usuario |

Está hecho para la Tang Primer 20K (GW2A-LV18PG256C8/I7 y una DDR3 x16), donde se ha probado
a 398,25 MHz (DDR3-800, CL 6, CWL 5): ver «En la placa» más abajo.

## 1. Relojes

Dos relojes de un mismo rPLL, en fase: **fclk**, el reloj de la memoria (CK), de CLKOUT, y
**pclk**, la cuarta parte, de CLKOUTD (DYN_SDIV_SEL 4), los dos salidas del PLL (en un
intento anterior, con pclk sacado de un CLKDIV, se leía mal en la placa). El motor va con
pclk; cada ciclo de pclk lleva cuatro relojes de memoria y ocho beats de datos.

El **reloj del usuario** (`clk`) puede ser cualquier otro: el controlador lo trata como no
relacionado con pclk. Todo lo que cruza pasa por `ddr3_afifo` (cada lado ve el puntero del
otro en código Gray a través de dos registros) o es estático (los resultados de la
calibración, que se leen cuando `ready` ya está alto). En las restricciones de tiempos, los
caminos entre clk y pclk y entre fclk y el resto son falsos (como en
`boards/primer20k_ddr3test/ddr3test.sdc`):

```
set_false_path -from [get_clocks {fclk}] -to [get_clocks {pclk clk}]
set_false_path -from [get_clocks {pclk clk}] -to [get_clocks {fclk}]
set_false_path -from [get_clocks {clk}] -to [get_clocks {pclk}]
set_false_path -from [get_clocks {pclk}] -to [get_clocks {clk}]
```

## 2. La interfaz de usuario

Todo en `clk`, palabras de `UW` bits (16, 32, 64 o 128; las ráfagas de la memoria son de
8 × DW bits, 16 bytes con una DDR3 x16):

| Señal | Dir | |
|---|---|---|
| `rst` | entra | Reset (y una calibración nueva) |
| `ready`, `cal_ok` | sale | La calibración ha terminado; ha ido bien |
| `cmd_valid`, `cmd_ready` | entra, sale | Una orden se toma en un ciclo con las dos altas |
| `cmd_we` | entra | 1 escribir, 0 leer |
| `cmd_addr` | entra | Dirección en bytes (`ADDR_W` bits; lo que queda por debajo de una palabra se ignora) |
| `cmd_len` | entra | Palabras, 1 o más (`LEN_W` bits) |
| `wr_valid`, `wr_ready` | entra, sale | Las palabras de una escritura, una en cada ciclo con las dos altas |
| `wr_data`, `wr_mask` | entra | La palabra, y un bit por byte (1: escribirlo) |
| `rd_valid`, `rd_data` | sale | Las palabras de una lectura, en orden, como mucho una por ciclo (no se pueden frenar) |
| `diag_sel`, `diag` | entra, sale | Una palabra de 32 bits con los resultados de la calibración |

Una escritura toma sus `cmd_len` palabras después de la orden (`wr_ready` solo sube
entonces). Las órdenes se hacen en su orden: una lectura después de una escritura ve lo
escrito. Cada orden se parte en ráfagas (la primera y la última pueden ser parciales: los
bytes que quedan fuera van enmascarados). La dirección en bytes es, de abajo arriba: el byte
dentro de la ráfaga, la columna por encima de los tres bits de la ráfaga, el banco y la fila
(así las ráfagas seguidas recorren una fila de un banco y después la del banco siguiente).

## 3. Parámetros

La memoria: `DW` (16), `AW` (pines de dirección), `ROW_W`, `COL_W`, `BANK_W`; `TCK_PS` (el
periodo del reloj de la memoria), `CL`, `CWL`; los tiempos en ps (`T_RCD`, `T_RP`, `T_RAS`,
`T_RC`, `T_RRD`, `T_FAW`, `T_WR`, `T_WTR`, `T_RTP`, `T_RFC`, `T_REFI`, `T_XPR`, `T_MOD`, y los
del arranque, `T_RESET` y `T_CKE`), que se pasan a ciclos de pclk al elaborar el diseño;
`DRIVE`, `RTT_NOM`, `RTT_WR` (campos de los registros de modo) y `ODT_ON`.

El PHY: `CMD_DLY` (pasos de IODELAY en CK y en las órdenes, 40 como en el PHY de Gowin),
`DQ_DLY` (en la entrada de DQ, 6, como en el PHY de Gowin: sin ellos, en la placa más o menos
una ráfaga de cada doce llegaba con un bit mal), `DLL_CODE` (la fase de la DLL: "101", 68
grados, como en el PHY de Gowin; a 90 grados no se leía nada bien). La calibración:
`WS_MAX`, `S0`, `KN`, `RT_LO`, `NG`, `CAL_RD`, `RS`. El lado del usuario: `UW`, `LEN_W`,
`RQ_AB` (ráfagas leídas en vuelo, 2^RQ_AB).

El tamaño, con `UW` de 32: unas 5300 de las 20 736 celdas de lógica de una GW2A-18 (4440 LUT,
400 ALU y 76 RAM16 para las colas; el 25 %) y 3500 registros, de los que el motor es 4550;
llega a los 99,56 MHz de pclk con poco margen.

## 4. Cómo funciona

**Órdenes.** Cada ciclo de pclk tiene cuatro huecos: READ y WRITE van en el hueco 2, las
demás órdenes en el 0, como mucho una orden por ciclo. Las ráfagas se hacen en orden, BL8
(MR0); las filas quedan abiertas hasta que otra fila del banco o un refresco necesitan el
banco; las esperas de cada banco son contadores, y también se respetan tRRD, tFAW, tWTR, el
cambio de sentido del bus y tRFC. Un refresco cada tREFI, entre ráfagas. Las órdenes salen un
ciclo después de decidirse, para que los datos de escritura, que empiezan en la decisión,
puedan ir por delante.

**Escrituras.** Los datos de un WRITE se convierten en una secuencia de medios relojes (el
preámbulo de DQS, los ocho beats, su postámbulo; DQS sube a mitad de cada reloj, como en el
PHY de Gowin), y DQ/DM y DQS de cada carril salen de esa secuencia retrasados cada uno su
número de relojes enteros (`sd`, `sq`), que elige la calibración; WSTEP (la línea de retardo
del bloque DQS) ajusta el tiempo fino de DQS, DQ y DM a la vez.

**Lecturas.** La puerta de lectura de cada carril (el READ del bloque DQS, un bit por reloj
de memoria, y RCLKSEL, una fase dentro del reloj) se abre en la posición calibrada después de
cada READ; la ráfaga sale de los IDES8_MEM en dos palabras, `LAT` ciclos después del READ y
`OFF` beats dentro de la primera (par: su FIFO mueve pares de beats). Los carriles esperan
al más tardío (un ciclo como mucho).

**Calibración**, al arrancar, después de la secuencia de arranque de la propia DDR3:

1. *Nivelado de escritura* (MR1 A7): todos los carriles a la vez, WSTEP subiendo desde 0;
   cada paso se aplica con la lógica de E/S del carril en reset (un WSTEP nuevo mueve los
   relojes con los que cuentan sus contadores) y después se da un pulso de DQS; la DDR3
   contesta por DQ con CK tal como lo vio el flanco de subida de DQS. El WSTEP del carril es
   el primer paso que lee 1 después de dos que leen 0, si los dos siguientes también leen 1.
2. *Tiempos de escritura y de lectura*, con una rampa: un WRITE con DQS como siempre pero con
   DQ durante tres ciclos (24 beats, el beat b con {carril, 1, b}), de modo que los ocho
   beats que guarda la DDR3 dicen dónde estaba DQ respecto a DQS. Para cada posición de DQS
   (`KN` relojes enteros alrededor de la nominal) se escribe la rampa, y en cada posición de
   la puerta de lectura (uno de 8 relojes desde `RT_LO` relojes después del READ y uno de los
   4 RCLKSEL; cada una aplicada con el carril en reset) se vuelve a leer, con dos READ
   seguidos, `CAL_RD` veces: una posición es buena si llegan siempre los mismos ocho beats
   seguidos y la segunda ráfaga justo después de la primera. RCLKSEL mueve la puerta dentro
   del reloj, pero el orden depende de WSTEP (el reloj de lectura del bloque DQS es uno de sus
   relojes de escritura: en la placa, cuáles van antes cambió con él), así que no se supone
   ninguno: para cada RCLKSEL, su racha más larga de relojes buenos; el reloj que más RCLKSEL
   aceptan (el del medio si empatan); y ahí, el RCLKSEL cuya racha queda más centrada en él.
   En cada carril se queda la posición de DQS con más posiciones de puerta buenas (la más
   cercana a la nominal si empatan); un último intento ahí da `LAT`, `OFF` y el primer beat
   de la rampa, que mueve DQ y DM del carril.
3. *El retardo de lectura*: el retardo de DQSR90 (el del bloque DQS: para empezar, el paso de
   la DLL) se mueve de -`RS` a +`RS` pasos (RLOADN, RMOVE), y en cada desplazamiento se lee
   como en 2. En cada carril se queda el centro de la racha más larga de desplazamientos que
   leen la rampa entera con el mismo `LAT`, `OFF` y primer beat. En un extremo de la racha se
   cierra el ojo de DQ; en el otro, la FIFO del bloque DQS empieza a leer un reloj antes o
   después. Sin este paso, en la placa el paso propio de la DLL quedaba a 8 pasos de ese
   extremo, y más o menos una de cada mil millones de lecturas al azar llegaba con un par de
   beats repetido.
4. *Una comprobación*: cuatro ráfagas escritas seguidas y leídas seguidas por los mismos
   caminos que usan las del usuario. Si falla, toda la calibración otra vez (tres veces en
   total; después `ready` sube con `cal_ok` bajo).

**diag** (`diag_sel`): la 0 es `{cal_ok, ready, 0, 0, intentos, 0, el paso de la DLL, el
estado del motor}`; después, cinco palabras por carril (1–5 para el carril 0, 6–10 para el 1):

| Palabra | Bits |
|---|---|
| +0 | 31–24 WSTEP, 23 nivelado, 22–20 la posición de DQS elegida, 17–15 sq, 12–10 sd (relojes), 5–0 la posición de la puerta {reloj, RCLKSEL} |
| +1 | 31–28 LAT, 26–24 OFF |
| +2 | las posiciones buenas de la puerta en la posición de DQS elegida (bit 4 reloj + RCLKSEL) |
| +3 | cuántas posiciones de puerta fueron buenas en cada posición de DQS (6 bits cada una, la primera en 5–0) |
| +4 | 31–24 el desplazamiento del retardo de lectura (con signo), 22–16 dónde empieza su racha (+ RS), 14–8 su longitud |

## 5. En la placa

`boards/primer20k_ddr3test` es el controlador solo en la Tang Primer 20K, con un probador que
informa por la UART de consola (115200 8N1):

```
python tools/gowin_build.py primer20k_ddr3test
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k_ddr3test/impl/pnr/ddr3test.fs
```

(Su cabecera explica qué significa cada línea.) Lo que ha encontrado:

- La DDR3 de la Primer 20K tiene **128 MB**: el bit 27 de la dirección no le llega (una
  ráfaga escrita en 128 MB cae sobre la de 0), como dice Sipeed, sugiera lo que sugiera el
  número de pieza del esquema (la IP DDR3 de Gowin, probada igual, también lo muestra). El
  probador lo descubre solo y prueba lo que hay.
- La calibración, igual en cada arranque: WSTEP 0x16 (carril 0) y 0x18 (carril 1), con el
  paso de la DLL en 0x15 (la propia IP de Gowin también encuentra 0x16 y 0x18); funciona una
  sola posición de DQS (las de al lado no leen nada: el barrido no es un trámite), uno o dos
  relojes antes de la nominal de los modelos según la compilación (en qué flanco arrancan
  los contadores de la lógica de E/S al salir del reset es una carrera del rutado; la
  calibración lo encuentra cada vez); la puerta de lectura abierta con los cuatro RCLKSEL de
  un reloj, o (en otras compilaciones) con dos RCLKSEL de un reloj y los otros dos del
  siguiente, en el reloj 3 o 4 desde `RT_LO`; una racha del retardo de lectura de 24 a
  28 pasos (más o menos un cuarto de reloj), con el centro 4 o 5 pasos por debajo del de la
  DLL.
- Pasadas: cada ráfaga de 16 bytes de los 128 MB escrita y leída en órdenes de 1 KB, después
  escrita otra vez con máscaras de byte y leída, una ráfaga por orden, por toda la memoria en
  un orden revuelto. Ningún error en 884 pasadas (30 minutos: unos 7400 millones de
  escrituras con máscara al azar y otras tantas lecturas al azar, 30 000 millones de ráfagas
  en total).
- Velocidad (el lado del probador a 49,78 MHz, palabras de 128 bits): unos 395 MB/s en órdenes
  largas (el lado del usuario toma una ráfaga cada dos ciclos), 200 MB/s ráfaga a ráfaga en
  direcciones al azar (cada una en otra fila: PRECHARGE, ACTIVE).
- En el SoC del uPDP-11 para la placa (`python tools/gowin_build.py primer20k`,
  [primer20k.md](primer20k.md)), con su lado de usuario en el reloj del sistema (50,4 MHz,
  sin relación con los del controlador): 8 MB escritos y leídos de nuevo por la CPU a
  través de la caché, 43 pasadas sin ningún error; 18 cargas de 19 calibradas (la primera
  no, por causa desconocida).

## 6. Simulación

`python sim/run.py ddr3` y `python sim/run.py ddr3_updp11` (minutos cada una; solo corren si
se nombran) simulan el controlador con los modelos de Gowin de sus primitivas, sacados del
IDE de Gowin instalado (`sim/gowin_sim.py`; sin él se saltan), contra `sim/tb/ddr3_model.v`,
un modelo de una DDR3 x16 que se queja de lo que un controlador no debe hacer (la secuencia de
arranque, los tiempos, tDQSS, el setup y hold de DQ alrededor de su DQS...). `ddr3` hace
lecturas y escrituras al azar de longitudes, direcciones y máscaras al azar desde el lado del
usuario; `ddr3_updp11`, los cuatro clientes del uPDP-11 a la vez a través de `ddr3_updp11`.

Los modelos de Gowin y la placa difieren, y la calibración lo encuentra sola: en la placa el
bit 1 de RCLKSEL apenas mueve la puerta y su orden depende de WSTEP, y DQS cae uno o dos
relojes antes de donde lo ponen los modelos. En los modelos el ojo de DQ es ideal. El modelo
de DDR3 pierde una ráfaga cuyo primer flanco de DQS está a medio reloj o más de su sitio,
como hace la DDR3 de la placa.

GowinSynthesis no siempre construye lo que dice el RTL: la elección de la puerta leía antes
sus candidatas de una matriz de dos dimensiones con un índice variable (`gr[l][gsi[2:1]]`), y
el netlist elegía una puerta que el RTL no elegiría (la placa dejaba entonces de calibrarse
en algunas compilaciones; simular el netlist de GowinSynthesis, `.vg`, con el mismo banco de
pruebas y los modelos de Gowin lo mostró). El código indexa ahora esas matrices solo con
constantes. Cuando una compilación se porta distinto que la simulación, simular su netlist
es la forma más rápida de saberlo.
