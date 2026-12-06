# Guía completa: arranque dual de la microSD en el Sony PRS-T1

[English version](../en/guide.md)

Al acabar, tu PRS-T1 hará esto **cada vez que lo enciendas con la microSD dentro**:

![menú de arranque](../img/menu-es.png)

- **‹ (pasar página atrás)** → **KOReader**: lector moderno con EPUB, PDF, CBZ, FB2, MOBI, diccionarios, Wi-Fi,
  envío de libros desde Calibre sin cables, ShelfSync (Goodreads), pantalla de inicio con estanterías, música y
  audiolibros MP3 y un navegador web sencillo.
- **› (pasar página adelante)** → **Sony Reader**: el sistema de Sony (firmware 1.0.07) desde la tarjeta, con root
  y ADB.
- Si no tocas nada, a los 6 segundos arranca **lo último que elegiste**.
- **Sin la microSD**, el lector arranca su sistema original de la memoria interna, como siempre.

## Índice
1. [Qué se cambia en el lector y qué riesgo hay](#1-qué-se-cambia-en-el-lector-y-qué-riesgo-hay)
2. [Material](#2-material)
3. [Preparar el PC](#3-preparar-el-pc)
4. [Paso 1: grabar la microSD](#4-paso-1-grabar-la-microsd)
5. [Paso 2: abrir el lector](#5-paso-2-abrir-el-lector)
6. [Paso 3: conectar el adaptador a los pads de la UART](#6-paso-3-conectar-el-adaptador-a-los-pads-de-la-uart)
7. [Paso 4: escuchar (comprobar los cables)](#7-paso-4-escuchar-comprobar-los-cables)
8. [Paso 5: probar e instalar el arranque desde la microSD](#8-paso-5-probar-e-instalar-el-arranque-desde-la-microsd)
9. [Paso 6: cerrar el lector e instalar el menú y KOReader](#9-paso-6-cerrar-el-lector-e-instalar-el-menú-y-koreader)
10. [Uso diario](#10-uso-diario)
11. [Copia de seguridad de la microSD](#11-copia-de-seguridad-de-la-microsd)
12. [Problemas y soluciones](#12-problemas-y-soluciones)
13. [Desinstalar](#13-desinstalar)
14. [Limitaciones conocidas](#14-limitaciones-conocidas)

---

## 1. Qué se cambia en el lector y qué riesgo hay

**En la memoria interna (eMMC) del lector se cambia una sola cosa:** el bloque de 128 KiB con los ajustes de
arranque de U-Boot, el programa que arranca el lector. Con los ajustes nuevos, U-Boot intenta primero arrancar
la microSD y, si no hay tarjeta o no se puede leer, arranca la memoria interna como siempre.

- El sistema, los libros y los ajustes de Sony de la memoria interna **no se tocan**.
- El lector guarda de fábrica una copia de los ajustes originales. El modo `undo` del paso 5 la vuelve a poner.
- El script comprueba todo **antes** de escribir: que la tarjeta es la correcta, que entiende tus ajustes
  originales (los reconstruye con el mismo CRC) y que el núcleo de la tarjeta es válido. Después de escribir,
  relee lo escrito y lo compara.

**Riesgos reales:**
- Abrir la carcasa puede romper alguna pestaña de plástico o un cable plano si se fuerza. Ve despacio.
- Conectar mal el adaptador (por ejemplo, a 5 V) puede dañar la placa. Usa **3,3 V** y la resistencia.
- Una escritura cortada a medias en el paso 5 (por ejemplo, si se agota la batería) podría dejar el lector sin
  arrancar hasta repetir el paso 5 por la UART. Por eso: **batería cargada** antes de empezar.
- Este procedimiento se ha probado en **un** PRS-T1 con firmware 1.0.05 en la memoria interna (la tarjeta lleva la 1.0.07
  de jpa). La versión interna importa porque el paso 5 cambia el U-Boot de la memoria interna. Las
  comprobaciones del script deberían detectar un lector distinto y pararse sin escribir nada, pero no se ha probado en más aparatos.

**Lo haces bajo tu responsabilidad.** No se garantiza que funcione y el autor no responde de ningún daño ni pérdida:
ver el [aviso de responsabilidad](../../README.es.md#aviso-de-responsabilidad) y la licencia GPL v3 (sin garantía).

## 2. Material

| Cosa | Para qué | Notas |
|---|---|---|
| **microSD de 8 a 32 GB** (SDHC) | el sistema nuevo y tus libros | La imagen ocupa 3,99 GB: muchas tarjetas "de 4 GB" son más pequeñas. El lector admite hasta 32 GB. Mejor de marca (SanDisk, Samsung, Kingston). |
| **Lector de tarjetas USB** para el PC | grabar la tarjeta | Uno con ranura microSD o un adaptador microSD→SD. |
| **Adaptador USB-serie de 3,3 V** (CP2102, CH340, FT232…) | hablar con U-Boot | Si tiene un puente (jumper) 3V3/5V, ponlo en **3V3**. Se usan sus pines **GND, TXD y RXD**. Nunca el de 5V ni el de 3V3 (alimentación). ![adaptadores](../img/usb-serial-adapters.jpg) |
| **3 cables dupont** hembra (al adaptador) | conexiones | |
| **Resistencia de 2,2 kΩ** (vale de 1 a 4,7 kΩ) | proteger la entrada RX del lector | La UART del lector trabaja a unos 2,9 V y el adaptador saca hasta 3,6 V por TXD. |
| **Pinzas pequeñas, mordazas o cinta aislante** | sujetar los cables a los pads | Los pads son de cobre sin estañar y cuesta soldarlos: **no hace falta soldar**. Basta con que la punta del cable apriete bien sobre el pad. |
| **Púa o palanca de plástico** (o una tarjeta de plástico vieja) | abrir la tapa trasera | Nada metálico en la junta de la carcasa. |
| **Destornillador de precisión Phillips (#00)** | tornillos M1.4 de la placa | |
| **Un clip** | botón RESET (agujero) | Nunca una mina de lápiz: puede quedarse dentro. |
| **Cable micro-USB** | cargar y conectar el lector al PC | |
| **Polímetro** (opcional) | comprobar GND y que no hay 5 V | |

## 3. Preparar el PC

Hace falta **Windows 10 u 11**.

1. Descarga este proyecto: botón verde **Code → Download ZIP** en GitHub y descomprímelo, por ejemplo en
   `C:\prs-t1-dualboot`. O usa `git clone`. Mejor en una ruta corta y sin acentos.
2. Instala **7-Zip** (https://www.7-zip.org). Hace falta para descomprimir la imagen de la tarjeta.
3. Enchufa el **adaptador USB-serie** al PC. Windows suele instalar su controlador solo. Si en el
   *Administrador de dispositivos* sale con una advertencia amarilla, instala el controlador del fabricante:
   - CP2102: Silicon Labs, "CP210x VCP Drivers";
   - CH340: WCH, "CH341SER".
   Debe aparecer en *Puertos (COM y LPT)* como `COMx`.
4. **Carga la batería del lector al 100 %.**

Los scripts se lanzan con **doble clic** en los archivos `.cmd` de la carpeta principal. Cada uno guarda lo que
hace en la carpeta `logs\`. Si algo falla, ese archivo es lo que hay que mirar o enseñar al pedir ayuda.

> Si Windows SmartScreen avisa de que el archivo viene de Internet: "Más información" → "Ejecutar de todas
> formas". También puedes hacer clic derecho en el ZIP → Propiedades → "Desbloquear" **antes** de descomprimirlo.

## 4. Paso 1: grabar la microSD

La imagen es la de **jpa** (Petteri Aimonen): el sistema de Sony 1.0.07 preparado para arrancar desde la
microSD, con root y ADB. El script la descarga de su web, la descomprime y
comprueba su huella SHA-1. Esta imagen **no se incluye en este repositorio**: contiene el firmware de Sony.

1. Mete la microSD en el lector de tarjetas del PC. **Si Windows pide formatearla: Cancelar** (pasará en todos
   los pasos en los que la tarjeta esté en el PC; ignóralo siempre).
2. Doble clic en **`1-write-sd.cmd`** y acepta el aviso de permisos de administrador.
3. Primero descarga ~1 GB y descomprime 3,8 GB: tarda unos minutos.
4. Sale la lista de discos USB. Comprueba que el tamaño coincide con tu tarjeta y escribe el número de disco.
5. Escribe `YES` (en mayúsculas) para confirmar. **Se borra toda la tarjeta.**
6. Al acabar, relee la tarjeta y compara. Tiene que salir `DONE AND VERIFIED`.

Descarga manual, si el script no puede: https://jpa.kapsi.fi/stuff/other/sd_card_PRS-T1_1.0.07_adb_enabled.bin.xz.
Ponla en la carpeta `downloads\` del proyecto y vuelve a lanzar el script.

> **Guarda una copia de ese `.xz` (667 MB).** La web de jpa es su única fuente: no hay ninguna copia que funcione
> (la captura de archive.org no se puede descargar). Sirve cualquier copia, porque el script comprueba el SHA-1 de
> la imagen descomprimida (`536264be955c40379cf56b497327a1214a0c9dd0`).

**Deja la tarjeta de momento en el PC**: se mete en el lector en el paso 4.

## 5. Paso 2: abrir el lector

Referencia oficial: **manual de servicio de Sony**, apartado 2 "DISASSEMBLY", páginas 3 a 7, con dibujos de cada
pestaña y cada tornillo:
https://projects.mobileread.com/reader/users/porkupan/PRST1/docs/PRS-T1%20989329901.pdf.
Tenlo abierto mientras lo haces. Aquí tienes el resumen y lo que pasa en la práctica.

**Antes:** apaga el lector, **saca la microSD** si la tiene y desconecta el USB. Pon una tela o un papel debajo
para no rayar la pantalla.

### 2a. Tapa trasera (manual, apartado 2-2)
La tapa trasera va **solo a presión**, sin tornillos. Tiene pestañas: 4 arriba, 5 en cada lado y 5 abajo.
1. Mete la púa en la junta entre la tapa trasera y el marco delantero, empezando por **arriba**.
2. Deslízala a lo largo de la junta para soltar las pestañas de arriba.
3. Sigue por los **dos lados**, de arriba abajo.
4. Al final, levanta la tapa desde arriba y sácala hacia arriba: las 5 pestañas de abajo salen solas.
   No la dobles hacia atrás.

Verás esto (la batería a la izquierda, la lámina de cobre en el centro):

![lector abierto](../img/open-rear-es.jpg)

> **Cuidado con el cable plano marcado en rojo**, el que va a la placa de abajo (USB y botones). Se suelta con
> facilidad. Si queda medio fuera, el lector no se comunica bien por USB y los botones pueden no responder. Al
> cerrar, comprueba que está **bien metido** en sus dos conectores.

### 2b. Dar la vuelta a la placa (manual, apartado 2-3)
Los pads de la UART están en la cara de la placa que **mira a la pantalla**, así que hay que sacar la placa
principal del marco y darle la vuelta.
1. Despega con cuidado las láminas adhesivas que tapan conectores (en el manual, "sheet AL" y "sheet (cable)").
   Guárdalas para volver a ponerlas.
2. Suelta el **conector de la antena Wi-Fi** (un botón pequeño redondo con un cable fino): tira hacia arriba,
   recto, con una uña o la púa.
3. Abre los conectores de los **cables planos** que unen la placa con la pantalla y con la placa de abajo:
   levanta la pestañita del conector y saca el cable sin tirar en ángulo.
4. Quita los **tornillos** de la placa (M1.4, unos 11). Guárdalos en orden: hay uno de tamaño distinto (M1.4 × 1.6).
5. **La batería va soldada a la placa** (cables rojo, negro y blanco bajo cinta negra). El manual la desuelda,
   pero **no hace falta**: levanta la placa con la batería y dale la vuelta hacia el lado de la batería, como
   un libro, **sin estirar esos cables**.

Así queda la cara que mira a la pantalla. Los pads están arriba a la derecha:

![cara de la placa que mira a la pantalla](../img/board-screen-side.jpg)

> Para encender y reiniciar el lector en este estado, la placa de abajo (botones, RESET y micro-USB) tiene que
> seguir conectada por su cable plano. Si al darle la vuelta se suelta, vuelve a conectarlo antes de seguir.
> La pantalla no hace falta: lo que hace el lector se ve en el PC.

## 6. Paso 3: conectar el adaptador a los pads de la UART

El grupo es de **4 columnas × 3 filas**. Se usan los tres de la **esquina inferior derecha** (con la placa
orientada como en la foto de arriba):

![pads de la UART](../img/uart-pads-es.jpg)

| Pad del lector | Posición | Va a… |
|---|---|---|
| **GND** | columna 4, fila 2 | **GND** del adaptador |
| **TX** (sale del lector) | columna 4, fila 3 | **RXD** del adaptador |
| **RX** (entra al lector) | columna 3, fila 3 | **resistencia de 2,2 kΩ** → **TXD** del adaptador |

**Orden para conectar (importante):**
1. **Enchufa el adaptador al PC primero**, sin nada conectado a sus pines. Si lo enchufas con los cables ya
   puestos en el lector encendido, el adaptador se alimenta a medias por sus pines y Windows dice "dispositivo
   USB desconocido".
2. Conecta **GND** y **TX** (pad TX → RXD del adaptador). Con esto ya se puede escuchar (paso 4).
3. Para el paso 5, conecta también **RX**: pad RX → resistencia → TXD del adaptador. La resistencia puede ir
   en mitad del cable dupont, con sus patas metidas en los conectores hembra.
4. **No conectes** los pines 5V, VCC ni 3V3 del adaptador: el lector se alimenta de su batería.

**Cómo sujetar los cables sin soldar:** pela un par de milímetros de la punta, o usa la punta metálica del
dupont, apóyala justo encima del pad y sujétala con una pinza pequeña, una mordaza o un trozo de cinta aislante
que apriete. Lo importante es que **no se mueva**: el pad RX es el que más falla. Si en el paso 5 el lector "no se
para", casi siempre es mal contacto en RX.

## 7. Paso 4: escuchar (comprobar los cables)

1. **Mete la microSD** grabada en su ranura del lector (en la placa de abajo).
2. Doble clic en **`2a-uboot-listen.cmd`**. Detecta el puerto COM solo; si hay varios, te pregunta cuál.
3. Enciende el lector (botón POWER o conectando el USB) o pulsa **RESET** con el clip.
4. Tiene que salir texto como este:
   ```
   U-Boot 2009.08 (Sep 27 2011 - 09:33:22)
   Hit any key to stop autoboot:  ...
   Linux version 2.6.35.3 ...
   ```
   - **Texto bien legible:** GND y TX están bien. Cierra la ventana.
   - **Nada:** revisa GND y TX. Comprueba que va TX del lector → **RXD** del adaptador; si están cruzados, no sale nada.
   - **Caracteres raros:** contacto flojo en GND o TX.

Este paso no escribe nada en ningún sitio.

## 8. Paso 5: probar e instalar el arranque desde la microSD

Con la batería cargada y los **tres** cables conectados (paso 3).

### 5a. Prueba (no escribe en la memoria interna)
1. Doble clic en **`2b-uboot-test.cmd`**.
2. Cuando diga `Waiting for U-Boot`, pulsa **RESET**. El script manda espacios para parar el arranque y recibe el
   prompt `MX50_ARM2 U-Boot >`. Si sale `U-Boot did not stop`, el pad **RX** no hace contacto: recoloca ese cable
   y vuelve a pulsar RESET (el script sigue esperando).
3. Hace las comprobaciones (cada una sale como `OK: ...` en verde):
   - la tarjeta es la imagen de jpa;
   - la memoria interna es de un PRS-T1.
4. **Copia a la microSD dos bloques que son de tu lector:**
   - **Id**: modelo y número de serie;
   - **Waveform**: la calibración de tu pantalla de tinta.
   Sin la Waveform, la pantalla se vería mal arrancando desde la tarjeta.
5. Arranca la microSD **una sola vez** y solo en RAM. Si sale el núcleo Linux arrancando con `bootdev=0`, **la
   prueba ha ido bien**.

### 5b. Instalar (escribe los ajustes de arranque en la memoria interna)
1. Doble clic en **`2c-uboot-install.cmd`**. Escribe `YES` para confirmar **antes** de pulsar RESET: luego no
   da tiempo, porque en el prompt de U-Boot el lector se reinicia solo a los ~10 s sin órdenes.
2. Pulsa **RESET** cuando lo pida.
3. Repite las comprobaciones y las copias de 5a, y además:
   - lee tus ajustes de arranque y comprueba que son los originales;
   - los reconstruye con el mismo CRC (prueba de que los ha entendido);
   - prepara los nuevos y los carga en la RAM del lector;
   - comprueba que U-Boot calcula el mismo CRC y que la tarjeta arranca.
4. Solo si todo está `OK`, escribe 256 sectores en la memoria interna (posición 0xC0000), los relee y los compara.
5. Reinicia el lector. Tiene que salir: **`IT STARTED FROM THE microSD BY ITSELF`**.

Si sale algún `ERROR` antes de `WRITING`, **no se ha escrito nada** en la memoria interna. Si fallara después
(por ejemplo, un cable que se suelta), el script lo dice: ejecuta `2z-uboot-undo.cmd` para volver a los ajustes
originales.

**Ya no hacen falta los cables.** Desconéctalos: primero los del lector y después el adaptador del PC.

## 9. Paso 6: cerrar el lector e instalar el menú y KOReader

### Cerrar
1. Apaga el lector (mantén POWER pulsado, o pulsa RESET y espera a que la pantalla se quede quieta).
2. Da la vuelta a la placa con cuidado (sin estirar los cables de la batería) y colócala en su sitio.
3. Conecta **todos** los cables planos. Revisa que el de la placa de abajo está bien metido en sus dos extremos.
4. Conecta la antena Wi-Fi, pon los tornillos y las láminas adhesivas.
5. Pon la tapa: encaja primero las pestañas de abajo y aprieta por los lados hasta que hagan clic.

Para el **táctil** (infrarrojos) la placa tiene que estar bien asentada en el marco. Si al encender no responde
al dedo, revisa que la placa esté en su sitio y que los cables planos estén bien metidos.

### Primer arranque e instalación (USB)
1. Enciende el lector con la microSD dentro. Arranca el **Sony Reader** de la tarjeta (todavía no hay menú).
   Si es la primera vez, sigue sus pantallas iniciales (idioma, etc.).
2. Conecta el lector al PC por USB. Si el lector pregunta si quieres conectarlo al ordenador ("modo
   transferencia de datos"), **di que no** o cancela: el instalador necesita la tarjeta montada en el lector.
   Windows 10/11 instala el controlador de ADB solo.
3. Doble clic en **`3-install.cmd`**.
   - Elige el idioma: `es` o `en` (para el menú de arranque y KOReader).
   - Si sobra espacio en la tarjeta, ofrece **ampliar la partición de libros** a toda la tarjeta (recomendado).
     Antes copia sus archivos al PC (carpeta `backups\`) y después los devuelve. El lector se reinicia una vez.
   - Descarga **`prstux.img`** (KOReader con lo necesario, unos 320 MB) de la página *Releases* de este proyecto,
     o usa la que hayas fabricado tú (ver `prstux/README.md`).
   - Copia el menú, los scripts, `koreader-extra` (plugins y parches), ShelfSync y `prstux.img`, y comprueba las
     huellas.
4. Al acabar, el lector se reinicia y aparece **el menú**. Pulsa **‹** para KOReader.

Si algo va mal, el instalador se para y explica por qué; su registro queda en `logs\install-*.txt`. Se puede
volver a lanzar sin problema.

**Actualizar** (versión nueva de este proyecto): `3-update.cmd` vuelve a copiar los scripts, el menú, los plugins
y los parches **sin tocar** `prstux.img` ni tus ajustes de KOReader.

## 10. Uso diario

**Al encender:** sale el menú. **‹** = KOReader, **›** = Sony Reader. Sin tocar nada, a los 6 s arranca lo último
que elegiste.

**Libros:**
- **Por cable:** conecta el USB **desde el Sony Reader** y acepta el modo de transferencia de datos. Copia los
  libros a la unidad de la tarjeta (la que tiene `prstux.img`), por ejemplo en `Sony_Reader\books\` o en `Books\`.
- **Calibre sin cables (KOReader):** en Calibre, "Conectar/compartir" → "Iniciar la conexión con dispositivo
  inalámbrico". En KOReader: menú → Herramientas → Calibre → Conectar. Los libros van a
  `Sony_Reader/books/Calibre`.
  **Desenchufa antes el cable USB:** con el lector enchufado al PC, el controlador USB de Calibre para el
  PRS-T1 se queda con el aparato y la conexión inalámbrica no se establece.
- La memoria interna del lector (unidad READER) **no se usa** arrancando desde la tarjeta.

**Wi-Fi en KOReader:** menú superior → icono de red → Wi-Fi.

**Plugins incluidos (sus menús están en español):**
- **inicio**: pantalla de inicio con la última lectura y estanterías (Biblioteca, Colecciones, Géneros si usas
  etiquetas de Calibre…). La tecla HOME vuelve aquí y MENU abre opciones. Puedes buscar y ordenar.
- **musica**: reproduce MP3 de la tarjeta: música en `Audio/Musica/` y audiolibros en `Audio/Audiolibros/` (una
  carpeta por libro, con sus capítulos).
  Mantén pulsada la esquina inferior derecha para abrir el panel de controles.
- **navegador**: navegador web sencillo (texto e imágenes), con botón de Wikipedia y diccionario al mantener
  pulsada una palabra.
- **ShelfSync** (de Lyfts, licencia MIT): sincroniza tus lecturas con Goodreads y otros servicios. Ver su
  documentación: https://github.com/Lyfts/ShelfSync. Este proyecto le aplica un parche que comprueba los
  certificados TLS y alarga los tiempos de espera, porque la Wi-Fi del T1 es lenta.

**Diccionarios y fuentes:** copia los diccionarios (formato StarDict) a `koreader-extra/dict/` y las fuentes
(.ttf/.otf) a `koreader-extra/fonts/` en la tarjeta (ver `koreader-extra/README.txt`).

**Volver de KOReader al Sony Reader:** menú superior → Salir → **Reiniciar el dispositivo**, y en el menú de arranque elige **›**.
**Apagar:** menú superior → Salir → Apagar, o mantén POWER pulsado.

**¿Y la memoria interna?** Saca la microSD (con el lector apagado) y enciende: arranca tu lector de siempre,
tal como estaba.

## 11. Copia de seguridad de la microSD

Las tarjetas mueren. Haz una copia completa de vez en cuando (tus libros, ajustes, posiciones de lectura…):
1. Apaga el lector, saca la microSD y métela en el lector de tarjetas del PC (**no la formatees** si Windows lo
   pide).
2. Doble clic en **`backup-sd.cmd`**. **Solo lee** la tarjeta.
   - Guarda `backups\sd-AAAAMMDD\sd-AAAAMMDD.img` y su `.sha1`.
   - Lee la tarjeta dos veces y compara: tiene que salir `BACKUP OK`.
3. Guarda una segunda copia en otro sitio (disco externo, NAS…).

**Restaurar** en una tarjeta nueva del mismo tamaño o mayor: abre una consola en la carpeta del proyecto y lanza
`1-write-sd.cmd -Image backups\sd-AAAAMMDD\sd-AAAAMMDD.img`. Después métela en el lector y listo: no hace falta
repetir el paso 5 (los ajustes de arranque siguen en la memoria interna).

Si la tarjeta tiene zonas dañadas, el script se para en el primer error de lectura. Muchos lectores de tarjetas
USB dejan de responder hasta que se desenchufan. El script dice qué hacer: desenchufar y volver a enchufar el
lector de tarjetas y lanzar `backup-sd.cmd -Resume -Skip <sector>`. Los bloques saltados quedan a ceros y se
apuntan en `.skipped.txt`. **Si hay bloques saltados, cambia de tarjeta pronto.**

## 12. Problemas y soluciones

| Síntoma | Causa probable | Qué hacer |
|---|---|---|
| Paso 4: no sale nada | GND o TX mal, o TX y RXD cruzados | Pad TX → RXD del adaptador. Revisa GND. ¿Puerto COM correcto? |
| Paso 4: caracteres raros | contacto flojo | Sujeta mejor los cables. |
| Paso 5: `U-Boot did not stop` | el pad **RX** no recibe (mal contacto o sin resistencia en serie) | Recoloca ese cable, sin soltar la resistencia, y pulsa RESET otra vez. |
| Windows: "dispositivo USB desconocido" al enchufar el adaptador | se alimenta por los pines desde el lector | Enchufa el adaptador al PC **antes** de conectar los cables al lector. |
| Paso 5: `the active environment is the normal one (it is not...)` | el lector está en modo recuperación o ya se modificó antes | No sigas. Guarda el log y pide ayuda (Issues). |
| Paso 5: `the microSD has the jpa image` falla | tarjeta mal grabada o no metida | Repite el paso 1. Mete bien la tarjeta. |
| El lector no responde por USB, o los botones no funcionan | cable plano de la placa de abajo medio suelto | Abre y encájalo bien en sus dos conectores. |
| El táctil no responde | placa mal asentada en el marco | Vuelve a colocar la placa y los tornillos. |
| `3-install`: "does not appear over ADB" | modo de transferencia activado, cable, o no es el Sony Reader de la tarjeta | Desactiva el modo de transferencia, prueba otro cable o puerto USB y arranca **›**. |
| `3-install`: "/system is not mmcblk0p10" | el lector está arrancando la memoria interna | ¿Está la tarjeta dentro? ¿Se hizo el paso 5b? |
| Al elegir **‹** vuelve al Sony Reader | falta `prstux.img` o está dañada | Lanza `3-install.cmd` otra vez. |
| Calibre no encuentra el lector por Wi-Fi | cable USB enchufado, o Calibre bloqueado por el cortafuegos | Desenchufa el USB y permite Calibre en el cortafuegos de Windows. |
| Pantalla fantasma o con mal contraste | falta la Waveform en la tarjeta (pasa si la grabas otra vez desde la imagen de jpa) | Repite el paso 5a, que la copia. Una copia de seguridad (`backup-sd`) ya la incluye: restaurar una copia no necesita abrir el lector. |
| ShelfSync deja de enviar a Goodreads (las lecturas se quedan en cola) aunque antes funcionaba | Goodreads, a veces, pide una comprobación anti-robots (AWS WAF) y la cookie copiada deja de valer en unas horas | Copia otra vez la cookie del navegador en ShelfSync. Para no tener que hacerlo a mano: un renovador automático, como el oficial [goodreads-cookie-refresher](https://github.com/Lyfts/goodreads-cookie-refresher) (Docker, necesita un PC o NAS con memoria de sobra), en ShelfSync → Goodreads → "Cookie Auto-Refresh URL". |

**Nunca** entres en el modo de recuperación de la memoria interna (HOME + MENU al encender) para "arreglar" algo:
puede borrar el lector. Para volver a lo original, usa `2z-uboot-undo.cmd` o, simplemente, saca la tarjeta.

## 13. Desinstalar

- **Para usar el lector original basta con sacar la microSD.** U-Boot no la encuentra y arranca la memoria
  interna.
- **Quitar también los ajustes de arranque nuevos:** abre el lector, conecta la UART (pasos 2 y 3) y lanza
  **`2z-uboot-undo.cmd`**. Vuelve a poner los ajustes originales (la copia de fábrica en 0xF00000), los relee y
  los compara.

## 14. Limitaciones conocidas

- Los plugins propios (inicio, musica y navegador) tienen los menús **solo en español**. KOReader y el menú de
  arranque sí salen en el idioma elegido.
- Probado en un solo PRS-T1, con firmware 1.0.05 en la memoria interna (la tarjeta lleva la 1.0.07 de jpa). El paso 5 se para sin escribir nada si los ajustes
  de tu lector no tienen la forma esperada.
- KOReader funciona dentro del sistema de la tarjeta (no lo sustituye). Por eso, al salir de KOReader hay que
  reiniciar para volver al Sony Reader.
- La imagen de jpa es de 2014: el navegador y la tienda del Sony Reader ya no sirven para mucho.
