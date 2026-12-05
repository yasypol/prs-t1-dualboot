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
> (inicio, musica y navegador) están en español. Úsalo bajo tu responsabilidad.
>
> **Se buscan probadores:** si lo pruebas en tu lector, cuéntalo en [Discussions](../../discussions),
> funcione o no, indicando tu versión de firmware interno.

## Qué hay en el repositorio

| Carpeta | Contenido |
|---|---|
| `windows/` | Los scripts de PowerShell que lanzan los `.cmd`. |
| `device/` | Lo que se copia a la tarjeta: el menú de arranque (`install-recovery.sh`, `menu-arranque` e imágenes), los scripts que arrancan KOReader, y los plugins y parches de `koreader-extra`. |
| `koreader/` | Parches a KOReader v2026.07.1 para el T1 (aparato, teclas, energía, carpeta de plugins en la tarjeta, Calibre, suspensión automática), ajustes por defecto neutros y el parche de ShelfSync. |
| `prstux/` | `build-prstux.sh`: fabrica `prstux.img` desde las fuentes originales (KOReader y Debian 8 armhf) comprobando las huellas. Ver [prstux/README.md](prstux/README.md). |
| `src/menu/` | Fuente del menú de arranque: programa en C, generador de imágenes y compilación. El binario es reproducible. |
| `docs/` | Guías (ES/EN) y fotos. |

## Créditos y licencias

Ver el apartado *Credits and licences* del [README en inglés](README.md#credits-and-licences). En resumen:
- **jpa**: imagen de la tarjeta y foto de los pads. Se enlaza, no se redistribuye.
- **KOReader**: AGPL-3.0, y nuestros parches con la misma licencia.
- **ShelfSync**: MIT.
- **Debian**: GPL/LGPL.
- **Lo demás**: GPL-3.0.

Sony, PRS-T1 y Reader son marcas de Sony Group Corporation. Este proyecto no tiene relación con Sony.
