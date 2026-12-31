# LimpiaMac: comparación de motores en Apple M4

**Recomendación: conservar SwiftUI y adoptar las optimizaciones de Swift.** Mantener Rust
como prototipo alternativo. El recorrido Rust fue más rápido en todos los escenarios de búsqueda,
pero la diferencia respecto a Swift optimizado fue de 7 a 17 ms en estas cargas. No mejoró
de forma consistente la limpieza y tardó más en duplicados. Ningún motor encontró más espacio.

## Tiempo y memoria

Medianas de 12 repeticiones por variante. Tiempos en ms. La última columna compara la duración
de Rust con Swift base (negativo significa menos tiempo).

| Escenario | Swift base | Swift optimizado | Rust + SwiftUI | Cambio |
|---|---:|---:|---:|---:|
| Cachés sintéticas | 100,47 | 93,68 | 84,10 | −16,3 % |
| Cachés locales de herramientas | 129,37 | 115,28 | 98,29 | −24,0 % |
| Revisión de archivos | 182,05 | 160,51 | 153,64 | −15,6 % |
| Duplicados con SHA-256 | 130,55 | 129,72 | 139,26 | +6,7 % |
| Limpieza de 1.024 archivos de prueba | 61,82 | 62,15 | 61,60 | −0,4 % |

| Mediana del pico RSS del proceso en MiB | Swift base | Swift optimizado | Rust |
|---|---:|---:|---:|
| Cachés sintéticas | 17,64 | 17,55 | 17,97 |
| Cachés locales | 8,86 | 8,84 | 9,36 |
| Revisión | 16,77 | 16,75 | 16,95 |
| Duplicados | 17,13 | 17,13 | 17,34 |
| Limpieza | 8,69 | 8,65 | 9,13 |

Rust ganó las 12 rondas frente a Swift optimizado en cada caso de búsqueda. La diferencia
de medianas fue del 10,2 % en cachés sintéticas, 14,7 % en las locales y 4,3 % en revisión.
Swift optimizado ganó las 12 de duplicados frente a Rust. En limpieza Rust ganó 6 de 12
frente a Swift base, sin una ventaja consistente. Ver [180 muestras](benchmark-m4.csv).

## Qué se comparó

- Swift base usa los algoritmos de 1.4.1. Swift optimizado evita construir rutas hasta que
  hagan falta y descarta archivos personales demasiado pequeños antes de crear sus fichas.
- Rust reemplaza el recorrido por descriptores, la evaluación de reglas de cachés, la medición,
  la deduplicación por dispositivo e inodo, el cálculo SHA-256 y la revalidación y eliminación
  de cachés. Se enlaza como biblioteca estática con un puente C síncrono.
- Se comparte Swift para el catálogo, autorización de raíces, comprobación de paquetes, criterios
  de revisión, agrupación, verificación de descriptores de duplicados, Papelera, apps activas,
  confirmación y SwiftUI. No es una reescritura completa de la interfaz en Rust.
- Datos sintéticos: catálogo completo sobre una cuenta simulada, con perfiles, contenedores,
  exclusiones, archivos recientes, enlaces, nombres Unicode y carpetas de solo consulta.
  19.002 archivos observados y 13.001 elegibles (53.252.096 bytes). Revisión de 24.048 archivos,
  40 candidatos (41.943.040 bytes). Duplicados: 257 candidatos, 128 hashes de 1 MiB,
  32 grupos y 33.554.432 bytes recuperables.
- Datos locales: solo metadatos de npm, Cargo, Homebrew y Gradle. 8.904 archivos observados,
  ninguno elegible por las reglas actuales. Esta medición no representa todo el disco.
- Limpieza en una carpeta privada temporal nueva por ejecución. Se verifican los 1.024 borrados
  y la conservación de un archivo reciente. No se limpia ninguna caché real.
- Los tres motores coincidieron en las 36 ejecuciones de cada escenario: una sola huella de
  manifiesto por escenario, con las mismas cantidades y cero incidencias. Las huellas incluyen
  rutas y metadatos de los candidatos, no contenido privado. Cambian al recrear los datos.
  Para limpieza se comparan rutas relativas y resultados porque cambian los inodos.

## Método y límites

Apple M4, 16 GiB, macOS 27.0.1 arm64, Swift 6.4 y Rust 1.93.1, sha2 0.11.3.
Compilación optimizada, mismo objetivo macOS 26 para los tres ejecutables de medición,
una pasada de calentamiento descartada por motor y escenario, los seis órdenes posibles
dos veces, procesos independientes y cachés del sistema sin purgar. El tiempo monotónico
incluye las llamadas al motor y el puente, no la creación de datos, arranque, validación
posterior ni interfaz. El pico RSS por proceso hasta el fin del intervalo incluye la preparación
de cada proceso, no mide exclusivamente asignaciones del motor ni RAM de la app gráfica.
Se mide la implementación de cada variante, no el coste aislado del lenguaje. Hay diferencias
en bibliotecas, filtrado anticipado y frecuencia de consulta de cancelación.

Los paquetes de prueba son arm64 y tienen identificadores propios. El ejecutable Rust
mide 3.902.656 bytes frente a 3.339.200 del Swift optimizado. La biblioteca estándar de Rust
de este Homebrew se compiló para macOS 26, por lo que se exige esa versión para la variante
Rust. No es una limitación general del lenguaje. El paquete original sigue siendo universal
con mínimo 13. No se midieron Intel, permisos ampliados, discos externos, arranque en frío
ni un barrido integral de la cuenta. Antes de migrar, repetir en esos entornos y revisar
las equivalencias de nombres Unicode y las rutas con permisos restringidos.

## Reproducción

Desde la raíz, con Xcode, Swift, Cargo, Rust y Node.js (se usó Node 24). La primera compilación
puede necesitar descargar las dependencias fijadas en `Rust/Cargo.lock`.

```sh
./scripts/test_engines.sh
./scripts/benchmark.sh
./scripts/benchmark.sh --local
./scripts/build_app.sh --optimized
./scripts/build_app.sh --rust
```

`--local` añade la medición de metadatos reales. De forma predeterminada solo se usan
datos generados en /private/tmp. `ROUNDS` permite ajustar las repeticiones (usar múltiplos
de seis). El informe JSON se genera en `.build/bench/results.json`. Si las huellas o las
cantidades no coinciden, el script devuelve un error. Un cambio de la caché local durante las
mediciones también puede invalidar ese escenario.

Verificación realizada: 96 pruebas por motor (288 ejecuciones), 2 pruebas de Rust,
Clippy sin advertencias y verificación de firma local de los paquetes. No se han concedido
permisos a las variantes experimentales.
