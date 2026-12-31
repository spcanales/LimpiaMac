import Foundation

enum MaintenanceCatalog {
    // These areas must never fall through to the generic cache cleaner.
    static let jetBrainsCacheRules = [
        "JetBrains", "IntelliJIdea*", "IdeaIC*", "PyCharm*", "WebStorm*", "CLion*", "Rider*",
        "PhpStorm*", "GoLand*", "AndroidStudio*", "Google/AndroidStudio*"
    ]
    static let reservedCacheRules = jetBrainsCacheRules + [
        "uv", "pypoetry", "Yarn", "pnpm", "NuGet", "com.spotify.client", "GiCache", "Unity",
        "com.unity3d.UnityEditor", "ms-playwright", "puppeteer", "huggingface", "torch"
    ]

    static func categories(homeDirectory home: URL) -> [CleanupCategory] {
        func native(_ id: String, _ title: String, _ paths: [String], _ instructions: String,
                    _ documentation: String, command: String? = nil, extensions: Set<String>? = nil) -> CleanupCategory {
            CleanupCategory(id: id, title: title, subtitle: "Inspeccion de rutas conocidas. Limpieza con la herramienta original.",
                symbol: "wrench.and.screwdriver", roots: paths.isEmpty ? [] : [home],
                cacheDirectories: paths.map(CacheDirectoryRule.init), strategy: .nativeMaintenance,
                maintenanceGuide: MaintenanceGuide(instructions, inspectionCommand: command, documentationURL: documentation),
                allowedExtensions: extensions,
                safetyNote: "El tamano observado no es espacio liberable. No se incluye en Limpiar seleccion ni se ejecutan comandos.")
        }
        return [
            native("jetbrains", "JetBrains / Android Studio", jetBrainsCacheRules.map { "Library/Caches/" + $0 },
                   "Usa File > Invalidate Caches en el IDE, sin activar el borrado de Local History. El historial local y los datos personales se conservan en LimpiaMac.",
                   "https://www.jetbrains.com/help/idea/invalidate-caches.html"),
            native("npx", "npm / npx", [".npm/_npx"],
                   "Inspecciona las entradas y elimina solo las elegidas con npm cache npx rm. Requiere una version compatible de npm y cerrar los procesos que usan esas herramientas.",
                   "https://docs.npmjs.com/cli/v11/commands/npm-cache/", command: "npm cache npx ls"),
            native("pnpm", "pnpm", [".pnpm-store", "Library/pnpm/store", ".local/share/pnpm/store", "Library/Caches/pnpm"],
                   "La ubicacion depende de la version y configuracion. Usa pnpm store path para consultarla y pnpm store prune para entradas no referenciadas. No borres el store manualmente.",
                   "https://pnpm.io/cli/store", command: "pnpm store path"),
            native("yarn", "Yarn", [".cache/yarn", "Library/Caches/Yarn", ".yarn/berry/cache"],
                   "Usa las opciones de cache de tu version de Yarn. Las caches PnP pueden ser dependencias activas. No borrar .yarn/cache de proyectos, Zero-Installs ni paquetes individuales a mano.",
                   "https://yarnpkg.com/features/caching"),
            native("uv", "uv / Python", [".cache/uv", "Library/Caches/uv"],
                   "uv no permite modificar su cache directamente. Usa uv cache prune con sus locks; puede quitar entornos centralizados y requerir descargas. No se fuerza ni se ejecuta desde LimpiaMac.",
                   "https://docs.astral.sh/uv/concepts/cache/", command: "uv cache dir"),
            native("nuget", "NuGet", [".local/share/NuGet/v3-cache", ".local/share/NuGet/plugins-cache", "Library/Caches/NuGet"],
                   "Usa dotnet nuget locals http-cache --clear o plugins-cache --clear tras cerrar builds. No usar all: global-packages contiene dependencias activas. Las rutas personalizadas no se adoptan automaticamente.",
                   "https://learn.microsoft.com/en-us/nuget/consume-packages/managing-the-global-packages-and-cache-folders",
                   command: "dotnet nuget locals all --list"),
            native("conda", "Conda", ["miniconda3/pkgs", "anaconda3/pkgs", "miniforge3/pkgs", ".conda/pkgs"],
                   "Se miden solo paquetes comprimidos. Primero revisa el dry-run. Usa la limpieza nativa de tarballs, nunca --all, --packages o --force-pkgs-dirs: pueden afectar entornos enlazados.",
                   "https://docs.conda.io/projects/conda/en/latest/commands/clean.html",
                   command: "conda clean --tarballs --dry-run --json", extensions: ["conda", "bz2"]),
            native("adobe", "Adobe Premiere", ["Library/Application Support/Adobe/Common/Media Cache Files", "Library/Application Support/Adobe/Common/Media Cache", "Library/Application Support/Adobe/Common/Peak Files"],
                   "En Premiere: Settings > Media Cache > Delete unused media cache files. La base de datos y los archivos asociados se gestionan juntos. Se conservan originales, proyectos, proxies y autosaves.",
                   "https://helpx.adobe.com/premiere/desktop/troubleshooting/media-issues/manage-media-cache.html"),
            native("docker", "Docker / BuildKit", [],
                   "Usa docker buildx du con un builder LOCAL y revisa datos compartidos y recuperables antes de buildx prune. LimpiaMac no consulta builders ni mide Docker.raw: contiene mas que cache. No borrar imagenes, contenedores ni volumenes.",
                   "https://docs.docker.com/reference/cli/docker/buildx/du/"),
            native("huggingface", "Hugging Face", [".cache/huggingface/hub"],
                   "Los modelos y datasets no son basura. Revisa repositorios y revisiones con hf; usa un dry-run antes de una eliminacion nativa. Una revision sin referencia puede seguir usandose por hash. No se seleccionan modelos automaticamente.",
                   "https://huggingface.co/docs/huggingface_hub/guides/manage-cache",
                   command: "hf cache ls"),
            native("spotify", "Spotify", ["Library/Caches/com.spotify.client"],
                   "Usa Spotify > Settings > Storage > Clear cache. No borrar PersistentCache ni las descargas offline. Lo observado ya estaba dentro del alcance generico; ahora se reserva para el mantenimiento nativo.",
                   "https://support.spotify.com/us/article/storage-information/"),
            native("unity", "Unity GI Cache", ["Library/Caches/GiCache", "Library/Caches/com.unity3d.UnityEditor/GiCache"],
                   "Unity recomienda limpiar GI Cache solo como ultimo recurso, desde sus preferencias. Reconstruir la iluminacion puede ser costoso. No se borran proyectos, Assets ni datos de iluminacion guardados.",
                   "https://docs.unity3d.com/Manual/GICache.html"),
            native("quicklook", "Quick Look / macOS", [],
                   "Mantenimiento manual, sin estimacion previa: qlmanage -r cache reinicia miniaturas. No se ejecuta aqui ni se barre /private/var/folders. Para determinadas caches del sistema Apple recomienda el modo seguro, no borrar carpetas protegidas.",
                   "https://support.apple.com/en-us/102624")
        ]
    }
}
