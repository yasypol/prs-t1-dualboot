--[[--
Parche de usuario del PRS-T1 (2026-12-04, kb/ESTADO.md "Atrás dentro de un libro"). Prioridad 2 = "late".

1. Atrás dentro de un libro (con "Atrás en el lector" = "Ir a la ubicación anterior", el valor por defecto):
   - si hay un enlace seleccionado, lo quita (como KOReader);
   - si hay saltos que deshacer (notas, enlaces, índice, "ir a"), vuelve al anterior (como KOReader, sin aviso);
   - si no queda ninguno, en vez de preguntar "¿Salir de KOReader?", cierra el libro como la tecla HOME y vuelve a la
     vista del plugin "inicio" desde la que se abrió, en el mismo estado (Biblioteca → autor → página, Estanterías,
     Colecciones…; Inicio si se abrió desde Inicio o desde fuera del plugin).
   Antes: el diálogo de salida cerraba el libro sin abrir el explorador y, con un Historial debajo, KOReader acababa
   saliendo (y el T1 se reinicia al salir KOReader).
   Con otros valores de "Atrás en el lector" se deja el comportamiento original.
2. Una sola vez: "Al arrancar, mostrar" pasa de Historial a Explorador (Inicio sale encima, con inicio_auto), para que
   no quede una ventana de Historial huérfana debajo de todo. Marca: t1_start_with_migrado.
--]]--

local ReaderBack = require("apps/reader/modules/readerback")
local Event = require("ui/event")
local logger = require("logger")

if not G_reader_settings:isTrue("t1_start_with_migrado") then
    if G_reader_settings:readSetting("start_with") == "history" then
        G_reader_settings:saveSetting("start_with", "filemanager")
        logger.info("T1: start_with history -> filemanager")
    end
    G_reader_settings:makeTrue("t1_start_with_migrado")
end

local onBack_original = ReaderBack.onBack

ReaderBack.onBack = function(self)
    if G_reader_settings:readSetting("back_in_reader", "previous_location") ~= "previous_location" then
        return onBack_original(self)
    end
    if self.ui.link:isPageLinkSelected() then
        self.ui.link:clearSelectedPageLink(true)
        return true
    end
    if self.ui.link:onGoBackLink(false) then   -- false: sin el aviso "Location history is empty"
        return true
    end
    -- Nada que deshacer: volver a donde se abrió el libro
    local Libros = package.loaded["inicio_libros"]
    if type(Libros) == "table" then
        Libros.volver_a_inicio = true
        local o = Libros.origen
        local file = self.ui.document and self.ui.document.file
        Libros.volver_a_origen = (o and file and o.file == file) or nil
        logger.info("T1: Atrás sin saltos: cerrar libro y volver", Libros.volver_a_origen and "a la vista de origen" or "a Inicio")
    end
    self.ui:handleEvent(Event:new("Home"))
    return true
end
