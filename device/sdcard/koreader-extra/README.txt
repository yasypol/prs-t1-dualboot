KOREADER-EXTRA - Things you can add to KOReader from the PC / Cosas que puedes anadir a KOReader desde el PC
==========================================================================================================

EN: Connect the reader to the PC in "data transfer" mode (from the Sony Reader) and copy here what you want.
    KOReader sees it the next time it starts (or: menu > tools > Restart KOReader).
ES: Conecta el lector al PC en modo "Transferencia de datos" (desde el Sony Reader) y copia aqui lo que quieras.
    KOReader lo vera la proxima vez que arranque (o con: menu > herramientas > Reiniciar KOReader).

  plugins\   KOReader plugins: one folder ending in ".koplugin" each (e.g. plugins\shelfsync.koplugin\main.lua).
             Turn them on/off in: menu > tools > More tools > Plugin management.
             Plugins de KOReader: una carpeta ".koplugin" cada uno. Se activan en Gestion de plugins.

  patches\   KOReader user patches ("2-something.lua" files). If a patch stops KOReader from starting, delete it
             from the PC. / Parches de usuario. Si uno impide arrancar KOReader, borralo desde el PC.

  dict\      StarDict dictionaries: one folder per dictionary with its .ifo, .idx(.dz) and .dict(.dz) files.
             Dictionaries downloaded from KOReader also go here. / Diccionarios StarDict, una carpeta por diccionario.

  fonts\     .ttf / .otf fonts for books. / Fuentes para los libros.

Limitation: programs cannot run from this card partition (FAT). Plugins made only of .lua files work; plugins
that bring their own programs or libraries (.so) do not.
Limitacion: desde esta particion no se pueden ejecutar programas. Los plugins de solo .lua funcionan; los que
traen programas o librerias (.so) propias, no.

More / Mas: https://github.com/yasypol/prs-t1-dualboot
