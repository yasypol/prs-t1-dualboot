# Arranque dual en el PRS-T1: KOReader + Sony Reader desde la microSD

[English](README.md)

Convierte tu **Sony PRS-T1** (2011) en un lector moderno sin perder nada. Al encenderlo con la microSD dentro,
un menú te deja elegir:

![menú de arranque](docs/img/menu-es.png)

- **‹ KOReader**: EPUB, PDF, CBZ, FB2 y MOBI, diccionarios, Wi-Fi, envío de libros desde Calibre sin cables,
  sincronización con Goodreads (ShelfSync), pantalla de inicio con estanterías, música y audiolibros MP3 y un
  navegador web sencillo.
- **› Sony Reader**: el sistema de Sony (1.0.07), desde la tarjeta, con root y ADB.
- **Sin tarjeta**: arranca el sistema original del lector, sin tocar.

Todo se hace desde **Windows** con scripts de doble clic. Comprueban cada paso, verifican lo que escriben y
guardan un registro.

## 👉 [Empieza aquí: la guía completa paso a paso](docs/es/guia.md)

> ¿Usas un asistente de IA (Claude Code, Codex, Copilot...)? Pídele que lea primero [AGENTS.md](AGENTS.md).

## Cómo funciona, en resumen

| Paso | Script | Qué hace |
|---|---|---|
| 1 | `1-write-sd.cmd` | Descarga la [imagen de jpa](https://jpa.kapsi.fi/stuff/other/) (Sony 1.0.07 que arranca desde la microSD), la comprueba, la graba en la tarjeta y la verifica. |
| 2–3 | (a mano) | Abrir el lector y sujetar 3 cables a los pads de la UART con pinzas. **Sin soldar.** |
| 4 | `2a-uboot-listen.cmd` | Solo escucha, para comprobar los cables. |
| 5 | `2b-uboot-test.cmd`, `2c-uboot-install.cmd` | Copia a la tarjeta el Id y la calibración de pantalla de tu lector. Después cambia **solo** los ajustes de arranque de U-Boot (128 KiB): primero la tarjeta y, si no, la memoria interna. Lo comprueba todo antes y verifica lo escrito. `2z-uboot-undo.cmd` deja lo original. |
| 6 | `3-install.cmd` | Por USB (ADB): menú de arranque, KOReader (`prstux.img` de [Releases](../../releases)), plugins y parches. Puede ampliar la partición de libros a toda la tarjeta. |
| — | `backup-sd.cmd` | Copia completa y verificada de la tarjeta, para restaurarla si muere. |

Hace falta un adaptador USB-serie de 3,3 V (unos pocos euros), una resistencia de 2,2 kΩ, una microSD de 8 a 32 GB,
un lector de tarjetas para el PC y una púa de plástico. Ver la [lista](docs/es/guia.md#2-material).

> **Estado:** probado en un PRS-T1 con firmware **1.0.05** en la memoria interna (la tarjeta lleva la 1.0.07
> de jpa), en uso diario. Con otra versión interna debería funcionar, porque `2b-uboot-test` comprueba los
> ajustes de U-Boot antes de cambiar nada, pero no se ha probado. Los menús de los plugins propios
> (inicio, musica y navegador) están en español. Úsalo bajo tu responsabilidad: ver el [aviso](#aviso-de-responsabilidad).
>
> **Se buscan probadores:** si lo pruebas en tu lector, cuéntalo en [Discussions](../../discussions),
> funcione o no, indicando tu versión de firmware interno.

## Aviso de responsabilidad

Es un proyecto personal que se comparte tal cual, por si le sirve a alguien. **No hay ninguna garantía**: no se
asegura que funcione en tu lector y puede tener errores. Abrir el lector, conectarse a su UART y cambiar los ajustes
de U-Boot puede **estropearlo o dejarlo inservible**, y los scripts borran tarjetas microSD enteras.

**Cada persona es la única responsable de lo que hace con él.** El autor no se hace responsable de ningún daño ni
pérdida (del lector, del PC, de tarjetas, libros u otros datos) que se derive del uso de este proyecto, sus scripts
o sus guías. Lee la guía, comprueba cada paso y haz copias. Si no te sientes seguro, no lo uses.

Esto se suma a los apartados de "ausencia de garantía" y "limitación de responsabilidad" (15 y 16) de la
[licencia GPL v3](LICENSE). El software de terceros (imagen de jpa, KOReader, ShelfSync, Debian) tiene sus propias condiciones.

## Qué hay en el repositorio

| Carpeta | Contenido |
|---|---|
| `windows/` | Los scripts de PowerShell que lanzan los `.cmd`. |
| `device/` | Lo que se copia a la tarjeta: el menú de arranque (`install-recovery.sh`, `menu-arranque` e imágenes), los scripts que arrancan KOReader, y los plugins y parches de `koreader-extra`. |
| `koreader/` | Parches a KOReader v2026.07.1 para el T1 (aparato, teclas, energía, carpeta de plugins en la tarjeta, Calibre, suspensión automática), ajustes por defecto neutros y el parche de ShelfSync. |
| `prstux/` | `build-prstux.sh`: fabrica `prstux.img` desde las fuentes originales (KOReader y Debian 8 armhf) comprobando las huellas. Ver [prstux/README.md](prstux/README.md). |
| `src/menu/` | Fuente del menú de arranque: programa en C, generador de imágenes y compilación. El binario es reproducible. |
| `docs/` | Guías (ES/EN) y fotos. |

## Qué descarga el repositorio

No hace falta nada más: los scripts descargan el resto de su fuente original y lo comprueban (enlaces revisados el 2026-12-06).

| Qué | De dónde | Lo descarga | Se comprueba con |
|---|---|---|---|
| Imagen de la microSD de jpa (Sony 1.0.07 + ADB + root), 667 MB | jpa.kapsi.fi | `1-write-sd` | SHA-1 de la imagen descomprimida |
| `prstux.img` (KOReader para el T1), 320 MiB | las [Releases](../../releases) de este proyecto | `3-install` | su `.sha256` |
| ShelfSync 1.8.5 | github.com/Lyfts/ShelfSync | `3-install` | SHA-256 |
| adb (Android platform-tools) | dl.google.com (última versión) | `3-install` | — (HTTPS de Google) |
| KOReader v2026.07.1 para Kobo, paquetes de Debian 8 armhf | github.com/koreader, archive.debian.org | `prstux/build-prstux.sh` (solo si construyes `prstux.img`) | SHA-256 |
| Toolchain armv7 musl de Bootlin | toolchains.bootlin.com | `src/menu/build-menu.sh` (solo si cambias el menú) | SHA-256 |

> **La imagen de jpa tiene una sola fuente.** No hay ninguna copia que funcione (la captura de archive.org no se
> puede descargar), y no puede ir en este repositorio porque contiene el firmware de Sony. **Guarda una copia del `.xz`.**

## Créditos y licencias

Ver el apartado *Credits and licences* del [README en inglés](README.md#credits-and-licences). En resumen:
- **jpa**: imagen de la tarjeta y foto de los pads. Se enlaza, no se redistribuye.
- **KOReader**: AGPL-3.0, y nuestros parches con la misma licencia.
- **ShelfSync**: MIT.
- **Debian**: GPL/LGPL.
- **Lo demás**: GPL-3.0.

Sony, PRS-T1 y Reader son marcas de Sony Group Corporation. Este proyecto no tiene relación con Sony.
