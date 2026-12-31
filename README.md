# LimpiaMac

LimpiaMac analiza en paralelo las cachés y los archivos personales de tu Mac. Revisa cuánto
ocupa cada categoría, compara duplicados y decide qué eliminar antes de confirmar.

**[Descargar LimpiaMac 1.5.3 para macOS](https://github.com/spcanales/LimpiaMac/releases/download/v1.5.3/LimpiaMac-1.5.3-universal.dmg)** ·
[Notas de la versión](https://github.com/spcanales/LimpiaMac/releases/tag/v1.5.3) ·
[SHA-256](https://github.com/spcanales/LimpiaMac/releases/download/v1.5.3/LimpiaMac-1.5.3-universal.dmg.sha256)

Un solo DMG para **Intel y Apple Silicon**. Requiere **macOS 13 Ventura o posterior**.

## Instalación

1. Cierra la versión anterior si está abierta. Abre `LimpiaMac-1.5.3-universal.dmg` y arrastra
   **LimpiaMac** a **Aplicaciones**. Si ya está instalada, reemplázala.
2. Expulsa la imagen de disco y abre LimpiaMac desde **Aplicaciones**.
3. El acceso total al disco es opcional. Puedes elegir **Ahora no** para empezar.

> **Firma y notarización:** la app y el DMG de la versión 1.5.3 están firmados con el
> Developer ID de **Yotta Insurance Spa** y notarizados por Apple. macOS puede pedir
> [confirmación al abrir la app por primera vez](https://support.apple.com/es-cl/102445).

<details>
<summary>Comprobar la integridad del DMG</summary>

Descarga el DMG y el archivo SHA-256 en la misma carpeta. Desde esa carpeta ejecuta:

```sh
shasum -a 256 -c LimpiaMac-1.5.3-universal.dmg.sha256
```

El resultado esperado es `LimpiaMac-1.5.3-universal.dmg: OK`.

</details>

## Actualizaciones

**Si usas la 1.5.2**, abre LimpiaMac y acepta la actualización a la 1.5.3. Si usas la
1.5.1 o una versión anterior, instala la 1.5.3 manualmente siguiendo los pasos de arriba.

Desde la 1.5.2, LimpiaMac consulta en segundo plano el
[catálogo firmado de GitHub](https://github.com/spcanales/LimpiaMac/releases/latest/download/appcast.xml)
al abrir la app. Si hay una versión estable compatible más reciente, puedes instalarla,
posponerla u omitirla. No se descargan ni se instalan actualizaciones sin tu confirmación.

En el menú **LimpiaMac**, usa **Buscar actualizaciones…** para comprobarlo manualmente
o desmarca **Buscar actualizaciones al iniciar** para desactivar las consultas automáticas.
La consulta no envía tus archivos ni los resultados del análisis. Puedes usar la app sin conexión.

## Apariencia

LimpiaMac sigue los cambios de apariencia de macOS de forma predeterminada. Para elegir
un tema solo para la app, activa o desactiva **Modo oscuro** en la barra lateral.
Tu elección se conserva al cerrar la app. Pulsa **Seguir al sistema** para volver al modo automático.

## Capturas

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/imagenes/limpieza-oscura.png">
  <img alt="Limpieza: espacio estimado por categoría y detalle de los archivos seleccionados" src="docs/imagenes/limpieza.png">
</picture>

| Revisar archivos | Comparar duplicados | Consultar memoria |
| :---: | :---: | :---: |
| [![Archivos grandes y descargas antiguas](docs/imagenes/archivos.png)](docs/imagenes/archivos.png) | [![Copias idénticas y copia que se conserva](docs/imagenes/duplicados.png)](docs/imagenes/duplicados.png) | [![RAM libre, purgable y comprimida](docs/imagenes/memoria.png)](docs/imagenes/memoria.png) |

*Interfaz de la versión 1.5.3 con datos de ejemplo. Pulsa las miniaturas para ampliarlas.*

## Compilar y abrir

La aplicación está escrita en Swift y SwiftUI. Requiere Xcode o las Command Line Tools con
Swift 5.9 o posterior. La primera compilación descarga [Sparkle](https://sparkle-project.org/)
mediante SwiftPM y comprueba el SHA-256 fijado en `Package.swift`. El script
`limpiaMacPro.sh` se puede usar de forma independiente.

```sh
./scripts/build_app.sh
open dist/LimpiaMac.app
```

El script genera una app para la arquitectura del Mac que compila y la firma ad hoc para uso local.
Con un SDK que incluya Intel y Apple Silicon, usa `./scripts/build_app.sh --universal`
para incluir y verificar ambas arquitecturas en la misma app.
Prepara el bundle completo fuera de `dist`, valida el icono ICNS y la firma antes de reemplazar
la app anterior, y actualiza su registro local para que Finder reconozca el icono correcto.
Si la copia de `dist` esta abierta, cierrala antes de reconstruir. No se reinicia Finder ni se
eliminan caches globales de iconos.
También puedes abrir `Package.swift` con Xcode. El script de compilación no firma con
Developer ID ni envía la app al servicio de notarización de Apple.

### Preparar una distribución firmada

Solo para quienes distribuyen la app. Requiere un certificado **Developer ID Application**
con su clave privada, un perfil de `notarytool` del mismo equipo y la clave de Sparkle
de `cl.limpiamac.desktop` en el llavero. La clave pública debe coincidir con `SUPublicEDKey`
en `Resources/Info.plist`. Incrementa tanto `CFBundleShortVersionString` como `CFBundleVersion`
en cada versión: Sparkle compara el número de compilación. Sustituye los nombres de ejemplo:

```sh
SIGN_IDENTITY="Developer ID Application: Nombre (TEAMID)" \
NOTARY_PROFILE="nombre-del-perfil" ./scripts/release.sh
```

El script compila ambas arquitecturas, firma y envía la app y el DMG a Apple, adjunta
los comprobantes y valida el paquete con Gatekeeper. Después firma el DMG final y el
catálogo con Sparkle. Publica juntos el DMG, su `.sha256` y `appcast.xml` de `dist/` en
la versión estable `vX.Y.Z` de GitHub, marcada como última versión. No edites el XML firmado.
El script no publica ni sobrescribe un DMG existente de la misma versión.

## Motor y rendimiento (1.5.0)

Swift optimizado es el motor predeterminado. **Analizar mi Mac** revisa en paralelo las
cachés y los archivos personales si están habilitados. Las categorías de cachés mantienen
su orden para que dos reglas no se atribuyan el mismo archivo. Ambos recorridos comparten
fecha de corte y cancelación. Los borrados se siguen verificando y ejecutando en serie.
El análisis de duplicados se ejecuta aparte y solo en las carpetas elegidas.

La compilación normal y `--universal` no requieren Rust. `./scripts/build_app.sh --optimized`
produce una copia de prueba separada del motor principal. `./scripts/build_app.sh --rust`
crea la alternativa experimental con la misma interfaz.

Para comparar ambos motores usa `./scripts/benchmark.sh --full` (macOS 26+, Xcode, Cargo y
Node.js). Ejecuta el análisis normal y un inventario adicional de solo lectura del disco de
arranque. Este último no está en el catálogo de limpieza ni ofrece archivos para borrar.
No solicita privilegios adicionales. El proceso de terminal puede tener permisos distintos
a los de la app. Consulta [barrido del disco](docs/BENCHMARK_DISCO.md) y
[prueba anterior](docs/BENCHMARK_RUST.md).

## Uso

1. En **Alcance**, ajusta la búsqueda si lo necesitas. **Analizar mi Mac** es de solo lectura y se puede cancelar.
2. Selecciona categorias y revisa sus archivos mas grandes. Pulsa un archivo para mostrarlo en Finder.
3. **Limpiar selección** pide confirmación para eliminar permanentemente las cachés seleccionadas.
   **Revisar archivos** tiene su propia selección y confirmación para mover archivos personales a la Papelera.
4. Revisa el resultado y las incidencias en **Actividad**. El historial existe durante la sesion.
5. En **Memoria**, revisa la RAM actual o confirma **Liberar RAM**. macOS pide autorizacion para `purge`.

Desde 1.3.1, el listado oculta categorias de 0 KB o sin estimacion. Solo muestra borrado directo
con bytes elegibles y consultas con bytes observados. **Seleccionar disponibles** y la seleccion
inicial se limitan a las categorias visibles de borrado directo. Las incidencias de las categorias
ocultas siguen disponibles en **Actividad** y en el aviso del analisis, incluso si no quedan filas.

La tarjeta lateral muestra el espacio libre, ocupado y total del volumen de la carpeta del usuario,
en GB decimales (1 GB = 1.000.000.000 bytes). Se actualiza cada 5 segundos y despues de limpiar.
El ocupado se calcula como total menos libre; no se suma el espacio purgable al libre ni se suman
volumenes APFS que comparten almacenamiento. La RAM permanece en la seccion **Memoria**.

## Acceso al disco (1.4.1)

Al abrir por primera vez esta versión, **Ahora no** permite continuar con los permisos actuales.
La guía se puede volver a abrir desde **Actividad → Acceso al disco** o el menú **Limpieza**.
Solo se guarda que ya respondiste al aviso, no se presupone que concediste el permiso.

1. **Abrir Ajustes** lleva a **Privacidad y seguridad → Acceso total al disco**. Si macOS
   abre otra pantalla, busca esa sección manualmente.
2. Si quieres ampliar el acceso, activa **LimpiaMac**. Si no figura en la lista, usa **+**
   para añadir la misma copia que identifica **Mostrar LimpiaMac en Finder**.
3. Cierra y vuelve a abrir LimpiaMac. Repite el análisis y compara las incidencias en **Actividad**.
   Puedes retirar el permiso desde el mismo panel. Con firma ad hoc, una compilación nueva
   puede requerir otra autorización.

Este permiso da acceso a información privada. Si macOS ofrece elegir carpetas o apps concretas,
concede solo lo necesario. La guía no modifica permisos ni cambia las reglas de limpieza.
**Actividad** distingue restricciones de macOS (EPERM), permisos de lectura (EACCES o
denegación de lectura de Foundation) y otras incidencias. EPERM no prueba que falte acceso total.
Los permisos de archivos, otras protecciones del sistema y los límites de la app siguen vigentes.

## Búsqueda ampliada (1.4.0)

- El análisis revisa los metadatos de la carpeta personal, los archivos propios en Compartido
  y las carpetas de datos propias en la raíz del disco de arranque. Permite añadir discos
  locales y carpetas de esos discos. En **Alcance** puedes desactivar la búsqueda de archivos
  personales o cambiar el umbral de tamaño para el próximo análisis.
- **Revisar archivos** ordena por espacio asignado y permite filtrar por nombre, ruta y tipo.
  Incluye archivos grandes (50, 100, 500 MB o 1 GB, con 100 MB por defecto) y, desde 1 MB,
  instaladores, imágenes de disco, comprimidos y descargas con más de 30 días sin modificar.
  Las descargas parciales recientes se omiten aunque sean grandes. Un archivo aparece una vez.
- Se omiten otras cuentas, paquetes, fototecas, carpetas ocultas, Library, árboles de dependencias
  conocidos, enlaces y archivos solo en la nube. Las unidades adicionales requieren selección
  explícita. macOS puede pedir permisos y los resultados pueden ser parciales. **Actividad**
  agrupa los errores repetidos de una misma ruta. Al cancelar se descartan los resultados
  del análisis aunque macOS siga esperando respuesta a una solicitud de acceso.
- El total para revisar indica ocupación, no ahorro asegurado. Ningún archivo personal empieza
  marcado. **Revisar selección** muestra todas las rutas, incluso las de otros filtros.
  Se comprueban de nuevo el archivo y sus carpetas antes de moverlo. Si falla la Papelera,
  el archivo se conserva. No se vacía automáticamente. Los cambios en carpetas sincronizadas
  pueden propagarse a otros dispositivos. Las búsquedas de duplicados y de archivos personales
  se invalidan tras mover archivos para evitar actuar sobre resultados antiguos.
- En **Solo consulta** se miden, si hay permisos, la Papelera de la cuenta, copias de iPhone
  y iPad, cachés y registros de la biblioteca compartida del equipo. También se reconocen
  posibles cachés web de otras apps por estructuras concretas de Application Support, como
  `Cache/Cache_Data` y `Code Cache/js`. Puedes ver sus ubicaciones en Finder. Estas medidas
  quedan fuera del borrado y del total de limpieza.

## Alcance de la limpieza

- Caches de apps y contenedores, logs, Xcode, npm, Gradle, Homebrew, CocoaPods,
  Flutter/Dart, VS Code, Cursor, Codex, LM Studio, balenaEtcher, Teams, Office,
  Slack, Discord, Notion, Figma, Obsidian, archivos .crate de Cargo y temporales del usuario.
  Las nuevas apps se limitan a ubicaciones web, código y GPU. En grupos de aplicaciones se
  buscan subcarpetas de red conocidas (14 días). Los diagnósticos en Logs y en contenedores
  se restringen a log, ips, crash, hang, spin, diag y panic.
  Se excluyen de las categorías generales las áreas multimedia conocidas de Música e iTunes.
- Se consideran archivos regulares sin modificacion ni acceso durante al menos 7 dias;
  logs y simbolos iOS requieren 30 dias. Las categorias de desarrollo y temporales son optativas.
- Solo se borran los archivos del analisis confirmado. Se vuelven a comprobar identidad,
  tamano, marcas de tiempo, propietario, directorios y enlaces antes de cada borrado.
- No se siguen enlaces simbolicos, no se atraviesan otros volumenes ni se eliminan archivos
  con enlaces duros, flags especiales, sockets o directorios. Las carpetas vacias permanecen.
- La limpieza de caches no incluye documentos, descargas, papelera, estados de sesion, volumenes
  Docker ni temporales compartidos del sistema. La busqueda de duplicados es una seccion separada,
  con carpetas y copias elegidas por el usuario.
- No se barre `~/.cache` por completo: puede contener instalaciones o runtimes en uso.
  Para borrado directo solo se incluyen las subcarpetas conocidas de pip, Go, Ruff y mypy.
  Yarn, pnpm y uv se inspeccionan por separado, sin modificar sus stores.
- Las rutas Pub personalizadas mediante `PUB_CACHE` no se incorporan: se usan las caches conocidas
  bajo el directorio real del usuario, sin ejecutar comandos de paquetes durante el analisis.
- Cierra las apps y compilaciones relacionadas antes de limpiar. Algunas caches requieren
  descargas para regenerarse. La antiguedad no demuestra por si sola que un archivo este en desuso;
  macOS no garantiza actualizar el tiempo de acceso en cada lectura.
- La limpieza es permanente y se ejecuta como el usuario actual, sin `sudo`. Si macOS deniega una
  ruta se muestra la incidencia. Puedes habilitar acceso total al disco para esta app desde Ajustes.
- Cancelar una limpieza detiene los siguientes borrados; no restaura los ya realizados. Tras limpiar,
  el listado se invalida y es necesario analizar de nuevo.

El espacio es una estimacion basada en bloques asignados. APFS, snapshots, clones y archivos
abiertos pueden hacer que el espacio libre real crezca menos o mas tarde. La comprobacion y el
borrado son operaciones separadas del sistema; no se garantiza aislamiento frente a un proceso
que modifique los mismos archivos simultaneamente.

## Memoria

Las lecturas usan `host_statistics64`. La RAM libre ya incluye paginas especulativas;
los contadores purgable, respaldada por archivos y comprimida se muestran por separado.
No se promete una cantidad liberable ni se atribuye toda la variacion de RAM al comando `purge`.
La autorizacion de administrador se solicita solo para el comando fijo `/usr/sbin/purge` mediante
el dialogo de macOS; la app no recoge contrasenas.

Referencias: [memoria en Monitor de Actividad](https://support.apple.com/en-gb/guide/activity-monitor/actmntr1004/mac),
[contadores Mach](https://developer.apple.com/documentation/kernel/vm_statistics64_data_t),
[autorizacion de AppleScript](https://developer.apple.com/library/archive/documentation/AppleScript/Conceptual/AppleScriptLangGuide/reference/ASLR_cmds.html).

## Navegadores

Chrome, Safari, Firefox, Edge, Brave, Vivaldi, Opera y Chromium tienen categorias separadas,
desmarcadas inicialmente. El escaneo
descubre las carpetas de perfiles en cada ejecucion y solo desciende por rutas de cache conocidas.
Las categorias generales excluyen las areas de estos navegadores para evitar duplicados y
evitar que una limpieza general incluya datos de sitios no contemplados por las reglas.

| Navegador | Caches incluidas |
| --- | --- |
| Chrome | Cache HTTP, Code Cache, GPUCache, shaders y caches Dawn en Library/Caches y Application Support; perfiles Default, Profile N y otros perfiles directos. |
| Safari | WebKitCache, fsCachedData y NetworkCache en rutas conocidas; NetworkCache/MediaCache de los WebsiteDataStore con identificador y rutas de cache de perfiles Safari. |
| Firefox | cache2, startupCache y shader-cache en los perfiles de Library/Caches/Firefox/Profiles y Application Support/Firefox/Profiles. |
| Edge, Brave, Vivaldi, Opera y Chromium | HTTP, Code Cache, GPU, Dawn y shaders en las ubicaciones estandar y sus perfiles; Opera tambien admite cache en la raiz de su perfil. |

Se conservan historial, marcadores, cookies, contrasenas, sesiones, extensiones y datos persistentes
de sitios: CacheStorage, Service Workers, Local Storage, IndexedDB, Origins y OfflineCache.
No se incluye un directorio solo porque su nombre contenga la palabra Cache.
Se mantiene el filtro de 7 dias y las validaciones por archivo. La app comprueba si alguno de los
navegadores seleccionados esta abierto antes de iniciar la limpieza y pide cerrarlo; no cierra apps.
Los canales beta/dev y ubicaciones personalizadas no se incorporan automaticamente.

No se buscan perfiles externos creados con --user-data-dir, --profile ni rutas personalizadas en
profiles.ini. Los perfiles se descubren bajo las ubicaciones estandar. Las restricciones de macOS
se presentan en Actividad y pueden impedir medir ciertas caches de Safari.

Referencias de rutas: [Chromium](https://chromium.googlesource.com/chromium/src/+/main/docs/user_data_dir.md),
[Firefox](https://firefox-source-docs.mozilla.org/toolkit/profile/),
[WebKit](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/WebsiteData/Cocoa/WebsiteDataStoreCocoa.mm).

## Proveedores y mantenimiento nativo (1.3.0)

Cada proveedor declara estrategia, version de reglas, exclusiones, apps/procesos relacionados
y una nota de seguridad. El motor conserva la verificacion de identidad, tiempos, propietario,
enlaces y volumenes antes del borrado. El analisis no ejecuta comandos externos ni lee el
contenido de los archivos: recorre metadatos en rutas conocidas.

- Codex, LM Studio, balenaEtcher, Code y Cursor: caches de interfaz HTTP/codigo/GPU,
  perfiles Default/Profile y particiones conocidas. No incluye sesiones, conversaciones,
  modelos, plugins, proyectos ni runtimes. No se buscan carpetas Cache en todo el disco.
- Teams: subcaches web/GPU conocidas, sin resetear su contenedor. Office: caches de
  contenedores conocidos y Library/Caches del grupo Office, sin OfficeFileCache,
  AutoRecovery ni WEF. Algunas rutas requieren acceso total al disco.
- Cargo: solo .crate antiguos en subdirectorios de registry/cache. Se conservan fuentes,
  checkouts, credenciales, binarios y toolchains. Regenerar puede requerir registros privados.
- JetBrains/Android Studio y sus nombres de versiones se excluyen del borrado generico.
  LocalHistory, AutoRecovery, WEF y almacenamiento persistente se conservan tambien por nombre.
- Las areas reservadas permanecen excluidas aunque el proveedor no este seleccionado.
  No se permite que la categoria generica eluda el bloqueo de una app conocida.

El bloque **Mantenimiento nativo - solo inspeccion** incluye JetBrains, npx, pnpm, Yarn,
uv, NuGet, Conda, Adobe Premiere, Docker/BuildKit, Hugging Face, Spotify, Unity y Quick Look.
Muestra tamanos observados en rutas convencionales, notas y enlaces a las guias oficiales.
**No ejecuta limpiezas nativas ni CLI, y no incluye estos tamanos en el total elegible.**
Los comandos mostrados son consultas manuales; se deben revisar las versiones y el alcance
en la herramienta original. No hay instalacion automatica, ejecucion de scripts de proyectos,
acceso a builders Docker ni barrido de /private/var/folders para Quick Look.
Docker y Quick Look se ocultan por carecer de estimacion; no se mide Docker.raw ni se presentan
los modelos de IA como basura. Las ubicaciones personalizadas no se incorporan por inferencia.

Yarn, pnpm y Spotify dejan de borrarse con la limpieza general: requieren su mantenimiento
nativo para no afectar dependencias enlazadas o descargas offline. Esto puede reducir el total
elegible frente a 1.2.2. Adobe mantiene juntos la cache y su indice mediante la aplicacion original.

Las categorias de borrado muestran **observado** y **elegible** por separado. Los tamanos
observados excluyen rutas protegidas, archivos no medibles y symlinks; pueden ser parciales.
**Seleccionar disponibles** solo marca categorías de borrado directo con archivos elegibles
y sin bloqueos detectados. Las categorías sin procesos asociados requieren revisión manual.
La app comprueba procesos GUI y herramientas de compilacion antes de confirmar y ejecutar.
El nucleo vuelve a comprobarlos durante la limpieza, como maximo cada 250 ms; si una app
se reabre, conserva los archivos pendientes de ese proveedor. No garantiza aislamiento
atomico frente a procesos que cambien entre comprobaciones. Si no se puede verificar la
lista de procesos, se bloquean los proveedores que la requieren.

El progreso se actualiza dentro de categorias grandes. Tras limpiar se muestran espacio libre
antes/despues y variacion en el volumen del usuario, ademas de los bytes eliminados estimados.
No se atribuye toda la variacion a LimpiaMac: APFS y otras apps pueden cambiarla.

Investigacion y fuentes: `docs/INVESTIGACION_CACHES.md`.
Quedan pendientes los adaptadores que ejecuten mantenimiento nativo con planes previos
verificables; las guias de esta version no equivalen a esos adaptadores.

## Duplicados

1. Abre **Duplicados**. Empieza en Descargas; anade o quita carpetas y elige los tipos de archivo.
2. Pulsa **Buscar duplicados**. Se recorren las subcarpetas, se agrupa por tamano y solo se leen
   los posibles duplicados. SHA-256 compara todo el contenido en bloques de 1 MiB, sin cargar
   videos o imagenes de disco completos en RAM. Los nombres pueden ser distintos.
3. Revisa cada grupo: rutas completas, tamano, fecha y acceso a Finder. Inicialmente no hay
   archivos seleccionados. Marca copias individualmente o usa **Marcar copias extra**, que deja
   una copia por grupo (por defecto, la primera ruta en orden alfabetico). Para cambiar la copia
   conservada, desmarca primero la que quieres guardar y marca despues la anterior.
   Al seleccionar un grupo de imagenes o videos aparece una vista previa pequena a la derecha.
   Pulsa el nombre de otra copia para verla sin marcarla para borrar. La vista usa Quick Look de
   macOS, carga de forma asincrona y no reproduce videos automaticamente. Se cierra al cambiar de
   archivo o salir de la seccion. Los formatos/codecs disponibles dependen del soporte de Quick Look;
   los archivos cambiados o inaccesibles muestran un aviso en lugar de abrirse.
4. **Mover a la Papelera...** muestra el numero de copias y su espacio estimado antes de confirmar.
   El motor vuelve a calcular los hashes y validar los archivos, incluyendo la copia conservada.
   Si esta desaparecio o cambio, no se mueve el resto del grupo.

Tipos: comprimidos (ZIP, RAR, 7z, TAR y otros), ISO/IMG/DMG, instaladores como PKG/MSI/EXE/APK,
imagenes (JPEG, PNG, HEIC, RAW y otras), videos y audio optativo. El filtro usa extensiones,
no abre archivos comprimidos ni busca imagenes visualmente parecidas. No se comparan nombres,
fechas o etiquetas Finder como parte del contenido; revisa esas diferencias al elegir la copia.
Aunque el contenido sea identico, otra app puede depender de una ruta concreta: revisa donde
esta cada copia antes de moverla, especialmente en carpetas de proyectos.

Se excluyen archivos vacios, enlaces simbolicos y duros, paquetes de apps, fototecas y otras
bibliotecas empaquetadas, carpetas ocultas y arboles de dependencias/build. No se barre el sistema
ni Library. Se omiten archivos solo en la nube, archivos con flags especiales, de otro propietario
o con resource forks. No se cruza de volumen durante un recorrido; puedes anadir una carpeta
de un volumen externo como raiz independiente. Las carpetas solapadas no duplican el recuento.
Se aplican los permisos de macOS y las incidencias se muestran en **Actividad**.

**No hay borrado permanente ni vaciado automatico de la Papelera en esta seccion.** El espacio
no queda libre hasta vaciarla manualmente. Los valores son estimaciones de bloques asignados;
clones APFS y snapshots pueden reducir el ahorro real. Cancelar detiene los siguientes movimientos,
no restaura los completados. Tras cualquier movimiento se requiere un nuevo analisis.
Cierra los archivos en uso: la verificacion y el movimiento no son una transaccion atomica
frente a modificaciones simultaneas por otros procesos.

APIs: [SHA-256 de CryptoKit](https://developer.apple.com/documentation/cryptokit/sha256),
[Papelera de FileManager](https://developer.apple.com/documentation/foundation/filemanager/trashitem(at:resultingitemurl:)).

## Verificar

```sh
swift test --disable-sandbox
```

Las pruebas de borrado usan carpetas temporales exclusivas. Cubren seleccion, archivos recientes,
modificaciones posteriores al analisis, sustitucion de directorios, enlaces, duplicados,
aislamiento de contenedores y cancelacion. La lectura de RAM es de solo lectura; las pruebas no ejecutan `purge`.
Las pruebas de duplicados cubren comparacion completa, filtros, resource forks, copias cambiadas
o desaparecidas y errores de movimiento. Simulan la Papelera dentro de su carpeta temporal;
no mueven archivos del usuario ni vacian la Papelera real.
