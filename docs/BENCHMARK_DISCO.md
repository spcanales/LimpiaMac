# LimpiaMac 1.5.0: análisis concurrente y barrido del disco

**Decisión: Swift optimizado concurrente como motor principal.** En este Mac redujo la
mediana de «Analizar mi Mac» de 7,42 a 3,80 s (48,8 % menos tiempo, 1,95 veces el rendimiento).
Rust concurrente procesó los mismos candidatos en 2,85 s. Es una ventaja real de unos 0,95 s
en esta muestra, pero no compensa mantener dos cadenas de compilación y el puente nativo
en el paquete principal. El inventario de todo el disco tuvo una diferencia mucho menor.

## Mediciones

Apple M4, 16 GiB, macOS 27.0.1, arm64. Swift 6.4 y Rust 1.93.1. Cuatro rondas por
configuración. Tiempos en segundos y mediana del máximo de memoria residente (RSS) en MiB.

| Recorrido | Motor | Tareas | Mediana | Mínimo | Máximo | RSS |
|---|---|---:|---:|---:|---:|---:|
| Analizar mi Mac | Swift optimizado | 1 | 7,423 | 6,699 | 8,373 | 27,09 |
| Analizar mi Mac | Swift optimizado | 2 | 3,803 | 3,739 | 3,876 | 26,45 |
| Analizar mi Mac | Rust | 1 | 5,387 | 4,274 | 6,530 | 27,50 |
| Analizar mi Mac | Rust | 2 | 2,853 | 2,820 | 3,708 | 27,52 |
| Disco de arranque | Swift optimizado | 4 | 20,659 | 19,774 | 23,312 | 11,74 |
| Disco de arranque | Rust | 4 | 20,205 | 19,581 | 20,596 | 12,04 |

[Las 24 mediciones y las huellas de cada resultado](benchmark-disco-m4.csv).

### Analizar mi Mac

La prueba usa la función de la app, sin dibujar la interfaz. Incluye el catálogo completo
de cachés, registros, temporales y consultas, más archivos personales de la cuenta, Compartido
y carpetas propias en la raíz. Con dos tareas, ambos recorridos avanzan simultáneamente.
Dentro de cada recorrido se conserva el orden, la deduplicación y la validación de permisos.
La búsqueda de duplicados sigue siendo independiente y no forma parte de esta prueba.

Las 16 pasadas coincidieron en alcance, candidatos con su categoría e identidad,
archivos personales y las cinco incidencias de permisos. Se observaron 74.102 archivos del
catálogo, 7.360 candidatos (548.249.600 bytes) y 103.812 archivos personales revisados,
de los cuales 81 (9.753.358.336 bytes) requieren revisión manual. No sumar ambas cifras
como espacio recuperable. Ningún archivo se borró. Las huellas no incluyen nombres en claro.

### Inventario del disco

El modo de benchmark arranca en `/` y reparte el trabajo en 492 subárboles con un máximo
de cuatro tareas en ambos motores. Recorre el espacio lógico del disco de arranque, incluidas
carpetas ocultas, aplicaciones, bibliotecas y sistema accesibles. Solo consulta metadatos.
No sigue enlaces, no intenta descargar archivos de la nube y no incluye otros perfiles,
volúmenes externos, rutas virtuales ni la vista duplicada de `/System/Volumes/Data`.
El conteo es de entradas de archivos regulares, no de inodos únicos ni de espacio recuperable.
La estrategia de inventario no produce candidatos y se compila solo para el benchmark.

Las ocho pasadas tuvieron los mismos subárboles y las mismas 279 denegaciones de acceso.
Se contaron entre 1.716.121 y 1.716.132 archivos. Los recuentos por árbol y los bloques
asignados variaron en el disco activo. No son instantáneas idénticas. La diferencia entre
medianas favoreció a Rust por 0,454 s (2,2 %), inferior a la variabilidad observada entre
pasadas. No extrapolar esta diferencia a otros discos. Como referencia no incluida en
las medianas, una pasada piloto de inventario Swift con una tarea tardó 60,616 s.

## Reproducción

```sh
./scripts/benchmark.sh --full
./scripts/test_engines.sh
./scripts/build_app.sh --universal
```

Los ejecutables de medición usan `swiftc -O -whole-module-optimization` con el mismo objetivo
macOS 26 para enlazar el Rust instalado. La aplicación principal, sin Rust, mantiene el mínimo
macOS 13 y las arquitecturas arm64 y x86_64. Solo se midió arm64. Las dos implementaciones
comparten el coordinador Swift y las reglas del catálogo. La variante Rust usa su motor de
recorrido de directorios y filtros, no una reescritura de SwiftUI.

Se alterna qué motor empieza en el inventario y se rota la primera configuración en el
análisis. Cada medición se ejecuta en un proceso nuevo, sin purgar cachés ni cambiar
permisos. Todas usan la misma fecha de corte. Los tiempos excluyen arranque, compilación y
huellas posteriores. RSS incluye el proceso de consola, no la ventana SwiftUI. La autorización
de la terminal puede ser distinta de la del paquete gráfico. Se prueban ambas variantes con
los mismos permisos. No se concedió acceso total al disco.

Se puede configurar `ROUNDS` entre 2 y 12. El script guarda `.build/bench/full.jsonl`
y `.build/bench/full.json`. Indica cambios de huellas, diferencias de alcance y variación de
cobertura. Devuelve error si cambian las raíces, la variación de archivos observados supera
el 1 % o difieren los candidatos de la app. En un disco en uso, investigar los cambios
antes de atribuirlos al motor.
