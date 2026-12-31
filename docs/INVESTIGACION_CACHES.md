# Ampliacion del motor de limpieza

Revision: 2026-09-10. Resumen de la investigacion original sin mediciones personales.

Estado de implementacion 1.3.0: proveedores de navegadores/aplicaciones/Office/Cargo,
protecciones de areas reservadas, actividad de procesos en el nucleo, progreso y
medicion de disco implementados. Los almacenes especializados se incorporan como
inspeccion y mantenimiento manual guiado: NO ejecutan CLI ni borran sus datos.
Los adaptadores nativos con planes verificables y la optimizacion de recorridos
compartidos siguen pendientes. Ver README para el alcance efectivo.

## Conclusion

Ampliar por proveedores de cache, no mediante una busqueda global de nombres.
Primero proteger datos mezclados con caches; despues incorporar navegadores,
aplicaciones web y caches de desarrollo. Las herramientas con indices, referencias
o locks propios necesitan adaptadores, no el borrado generico archivo por archivo.

## Candidatos prioritarios

### 1. Mas navegadores Chromium

Agregar proveedores para Edge, Brave, Vivaldi, Opera y Chromium; canales beta/dev
solo con reglas verificadas. Descubrir perfiles dentro de cada raiz conocida y
clasificar HTTP, Code Cache, GPU y shaders. Chromium documenta que en macOS la
cache puede estar separada del perfil en Library/Caches. Las rutas locales son
evidencia de esta maquina, no un contrato universal entre versiones.
[Chromium: directorios de datos y cache](https://chromium.googlesource.com/chromium/src/+/HEAD/docs/user_data_dir.md).

Raices de soporte observadas: `~/Library/Application Support/Microsoft Edge`,
`~/Library/Application Support/BraveSoftware`,
`~/Library/Application Support/Vivaldi`,
`~/Library/Application Support/com.operasoftware.Opera` y
`~/Library/Application Support/Chromium`.

Conservar cookies, sesiones, historial, marcadores, extensiones, IndexedDB,
Local Storage, Service Workers y datos offline. Excluir el area completa de cada
navegador de las categorias genericas antes de habilitar su proveedor.

### 2. Caches de interfaz de aplicaciones

Codex, LM Studio, balenaEtcher y ampliaciones de Cursor/VS Code son candidatos
para un adaptador de caches web con rutas explicitamente permitidas. Cache,
Code Cache y GPUCache son nombres observados, no un permiso para buscar y
borrar esos nombres en cualquier parte del disco. Particiones y perfiles internos
requieren reglas separadas, acotadas por profundidad y version de la app.

Para Teams se encontraron subcaches bajo
`~/Library/Containers/com.microsoft.teams2/Data/Library/Application Support/Microsoft/MSTeams/EBWebView`.
Microsoft documenta un reinicio amplio de sus datos como solucion de problemas;
no trasladar ese borrado de contenedores completos al limpiador habitual.
Nuestra propuesta mas limitada requiere pruebas de regeneracion y conservacion
de sesion; no es una garantia del fabricante para esas subrutas.
[Microsoft: limpieza de Teams](https://learn.microsoft.com/en-us/troubleshoot/microsoftteams/teams-administration/clear-teams-cache).

### 3. Cargo: descargas comprimidas

Empezar por `.crate` antiguos dentro de
`~/.cargo/registry/cache`, optativo, sin compilaciones activas.
Conservar binarios instalados, credenciales, configuracion y toolchains.
Cargo distingue archivos descargados, fuentes expandidas y repositorios Git;
su estructura interna no es estable. Las fuentes expandidas y checkouts se dejan
fuera de la primera version. Regenerar puede exigir acceso a la red o registros
privados y no garantiza disponibilidad futura de una dependencia.
[Cargo Home](https://doc.rust-lang.org/cargo/guide/cargo-home.html).

### 4. npx y stores modernos de JavaScript

El catalogo actual incluye npm `_cacache`, pero no la cache de ejecuciones npx.
Versiones compatibles de npm permiten listar, inspeccionar y eliminar entradas
mediante `npm cache npx ls`, `info` y `rm`. No ejecutar `npm cache verify` durante
un analisis de solo lectura: tambien recolecta datos innecesarios.
[npm cache](https://docs.npmjs.com/cli/v11/commands/npm-cache/).

El proveedor pnpm actual solo apunta a `~/.pnpm-store`.
Debe detectar el store efectivo, por ejemplo mediante `pnpm store path`, y usar
`pnpm store prune` para las entradas no referenciadas. No basta con omitir
hardlinks para entender las referencias e indices de todas las versiones.
No presentar todo el store como espacio liberable.
[pnpm store](https://pnpm.io/cli/store),
[configuracion del store](https://pnpm.io/settings/store).

Yarn moderno merece un proveedor distinto del clasico. No limpiar caches de
proyectos: con Zero-Installs pueden formar parte del repositorio y usarse
directamente como dependencias. Tampoco asumir que toda cache global esta sin uso.
[Yarn: estrategias de cache](https://yarnpkg.com/features/caching).

## Candidatos con adaptador especializado

| Proveedor | Que evaluar | Condicion |
| --- | --- | --- |
| uv | Entradas obsoletas mediante su CLI. | Su documentacion prohibe modificar directamente la cache. `prune` tambien puede quitar entornos centralizados; mostrar el alcance y conservar los locks. [uv](https://docs.astral.sh/uv/concepts/cache/). |
| NuGet | HTTP cache y cache de plugins, localizadas con `dotnet nuget locals all --list`. | Usar operaciones nativas. Excluir inicialmente global-packages: los proyectos usan esos paquetes directamente y la limpieza parcial exige coherencia de metadatos y locks. [Microsoft](https://learn.microsoft.com/en-us/nuget/consume-packages/managing-the-global-packages-and-cache-folders). |
| Conda | Tarballs descargados e indice, con `--dry-run --json` antes de autorizar. | Evitar `--all`, `--packages` y `--force-pkgs-dirs` en limpieza habitual: los paquetes pueden sostener entornos mediante symlinks. [Conda](https://docs.conda.io/projects/conda/en/latest/commands/clean.html). |
| Adobe Premiere | Media Cache Files y su base de datos; audio conformado y picos regenerables. | Respetar la ubicacion configurada y preferir la limpieza nativa. Conservar originales, proyectos, proxies elegidos y autosaves. La regeneracion puede ser costosa. [Adobe](https://helpx.adobe.com/premiere/desktop/troubleshooting/media-issues/manage-media-cache.html). |
| Docker/BuildKit | Cache de construccion marcada como recuperable. | Analizar con `buildx du` y limpiar mediante `buildx prune`; nunca borrar Docker.raw, imagenes, contenedores o volumenes como si fueran caches. Separar bloques compartidos de privados. [Uso](https://docs.docker.com/reference/cli/docker/buildx/du/), [limpieza](https://docs.docker.com/reference/cli/docker/buildx/prune/). |
| Hugging Face | Revisiones seleccionadas y descargas incompletas. | Categoria avanzada desmarcada: modelos y datasets son datos utiles aunque el proveedor los denomine cache. Usar su plan `--dry-run`, referencias y borrado nativo; una revision sin referencia puede seguir usandose por hash. [Hugging Face](https://huggingface.co/docs/huggingface_hub/guides/manage-cache). |

Los comandos anteriores describen futuras integraciones, no acciones ejecutadas.

## Protecciones antes de ampliar

1. **JetBrains:** el directorio de sistema en Library/Caches contiene tambien
   Local History. La regla generica actual podria seleccionar sus archivos viejos.
   Reservar el area JetBrains completa; habilitar solo subcaches verificadas,
   manteniendo historial, scratches y ajustes. No se encontro la raiz convencional
   de cache en esta maquina; el riesgo afecta al catalogo portable.
   [Directorios](https://www.jetbrains.com/help/idea/directories-used-by-the-ide-to-store-settings-caches-plugins-and-logs.html),
   [invalidacion que conserva historial por defecto](https://www.jetbrains.com/help/idea/invalidate-caches.html).
2. **Maven:** no agregar `~/.m2/repository` entero. Puede contener
   artefactos construidos e instalados localmente, no descargables. Maven pide
   usar sus APIs en lugar de manipular el repositorio con operaciones de archivos.
   [Maven](https://maven.apache.org/repositories/local.html).
3. **Spotify:** distinguir cache de reproduccion de descargas offline. No borrar
   PersistentCache completo: aqui se observaron tambien archivos de configuracion
   y estado offline. Priorizar su accion nativa de limpiar cache.
   [Spotify](https://support.spotify.com/us/article/storage-information/).
4. **Unity:** GI Cache es regenerable, pero Unity recomienda limpiarla solo como
   ultimo recurso. Tratarla como mantenimiento optativo, no como limpieza habitual;
   nunca ampliar a Assets, proyectos o datos de iluminacion guardados.
   [Unity](https://docs.unity3d.com/Manual/GICache.html).
5. **macOS:** mantener fuera swap, Spotlight, snapshots, actualizaciones y caches
   protegidas. Apple documenta el modo seguro para limpiar determinadas caches
   del sistema, no un borrado indiscriminado de sus carpetas.
   [Apple](https://support.apple.com/en-us/102624).
6. **Quick Look:** la ayuda local de `/usr/bin/qlmanage -h` confirma la accion
   `-r cache` para miniaturas. Seria mantenimiento separado, sin prometer GB previos
   ni recorrer todo `/private/var/folders`. Solo se ejecuto la ayuda.
7. **Instalaciones y datos:** excluir runtimes de Codex/OpenCode, modelos de
   Ollama/LM Studio, entornos virtuales, node_modules, SDKs, simuladores y Archives
   de Xcode. Una reinstalacion posible no los convierte en basura.

## Cambios propuestos al motor

Puntos actuales: `Sources/LimpiaMacCore/Catalog.swift:19`,
`Sources/LimpiaMacCore/Models.swift:3`,
`Sources/LimpiaMacCore/CleanupEngine.swift:7` y
`Sources/LimpiaMac/AppModel.swift:63`.

1. **Proveedores versionados:** cada proveedor declara deteccion, rutas permitidas,
   exclusiones, apps/procesos relacionados, antiguedad, riesgo, coste de regeneracion,
   fuente documental y estrategia de limpieza. Una ruta desconocida solo se informa.
2. **Tres estrategias:** archivos independientes, unidades de cache coherentes y
   mantenimiento nativo. No aplicar `unlinkat` archivo por archivo a todos los
   almacenes con indices o bases de datos. No prometer atomicidad entre comprobacion
   y borrado ni borrar SQLite/WAL/SHM aisladamente.
3. **Propiedad de las reglas:** excluir de las categorias genericas las areas
   reservadas por un proveedor aunque este desmarcado o no disponible. Conservar
   deduplicacion por dispositivo/inodo y precedencia determinista de categorias.
4. **Uso activo:** generalizar `browserBundleIdentifiers` a aplicaciones y procesos
   de desarrollo. Comprobar antes de confirmar y ejecutar, monitorizar reaperturas
   y detener el proveedor afectado. Las comprobaciones reducen carreras, pero no
   reemplazan los locks del fabricante. No cerrar apps automaticamente.
5. **Descubrimiento acotado:** perfiles/versiones dentro de raices verificadas,
   permisos claros, sin seguir symlinks ni cruzar volumenes. Rutas personalizadas
   solo tras validacion; una variable o configuracion que apunta a Documents no
   autoriza su limpieza. Las caches compartidas requieren propietarios conocidos.
6. **CLI segura:** ejecutables de instalacion verificada con ruta absoluta y
   argumentos separados, nunca comandos concatenados, `sudo` ni instalaciones
   automaticas. No lanzar gestores desde proyectos que puedan ejecutar hooks o
   plugins locales. Detectar capacidades/version y usar tiempo limite. No tocar
   builders remotos de Docker al analizar el disco local.
7. **Resumen honesto:** separar total observado, elegible estimado, protegido,
   no medible y pendiente de cerrar app. Si una CLI no permite plan previo fiable,
   no inventar el ahorro ni incluirla en la limpieza general: ofrecer mantenimiento
   separado con esa limitacion o dejarla deshabilitada.
8. **Confirmacion ligada al plan:** revalidar archivos/entradas, rutas y alcance.
   En adaptadores nativos volver a planificar y pedir nueva confirmacion si cambia
   la seleccion. No sustituir un plan por un `prune` mas amplio silenciosamente.
9. **Resultado medido:** mostrar bytes procesados y diferencia de espacio libre
   antes/despues por volumen. Explicar diferencias por APFS, bloques compartidos,
   snapshots o procesos concurrentes, sin atribuir toda la variacion al limpiador.
10. **Rendimiento y progreso:** reutilizar enumeraciones de ramas compartidas,
    emitir archivos/bytes revisados durante categorias grandes y limitar memoria,
    profundidad y frecuencia de actualizaciones. La antiguedad es un filtro,
    no una prueba de que los datos esten en desuso.

## Orden recomendado

1. Protecciones JetBrains/datos persistentes y registro de proveedores.
2. Edge y demas Chromium, caches de interfaz y Cargo comprimido, optativos.
3. npx, pnpm, uv, NuGet y Conda con adaptadores y vista previa compatible.
4. Adobe y Docker; modelos de IA y mantenimiento del sistema en secciones avanzadas.

Antes de habilitar cada proveedor: fixtures con datos personales que deben
conservarse, perfiles multiples, caches recientes, rutas solapadas, links,
permisos denegados, archivos cambiados, apps reabiertas y cancelacion. Para CLIs,
pruebas con ejecutables simulados, planes cambiados y salidas por version.
La prueba de regeneracion real debe usar perfiles/proyectos temporales, nunca
los datos del usuario. La revision de investigacion original no modifico el motor;
el estado de implementacion posterior figura al comienzo del documento.
