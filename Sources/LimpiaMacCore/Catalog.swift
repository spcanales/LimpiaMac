import Foundation
import Darwin

public enum CleanupCatalog {
    public static func categories() -> [CleanupCategory] {
        let home = FileSystemPath.physical(FileManager.default.homeDirectoryForCurrentUser)
        return categories(homeDirectory: home, includeUserTemporaryDirectory: true,
                          systemLibrary: FileManager.default.urls(for: .libraryDirectory, in: .localDomainMask).first)
    }

    static func categories(homeDirectory home: URL, includeUserTemporaryDirectory: Bool = false,
                           systemLibrary: URL? = nil) -> [CleanupCategory] {
        func url(_ path: String) -> URL { home.appendingPathComponent(path) }
        func category(_ id: String, _ title: String, _ subtitle: String, _ symbol: String,
                      _ paths: [String], age: Int = 7, selected: Bool = false,
                      excluding: [String] = [], processes: Set<String> = []) -> CleanupCategory {
            CleanupCategory(id: id, title: title, subtitle: subtitle, symbol: symbol,
                            roots: paths.map(url), exclusions: excluding.map(url),
                            minimumAgeDays: age, selectedByDefault: selected, processNames: processes)
        }
        let mediaServices = ["com.apple.AMPLibraryAgent", "com.apple.AMPArtworkAgent", "com.apple.Music",
                             "com.apple.iTunes", "com.apple.iTunesCloud", "com.apple.itunescloudd",
                             "com.apple.TV", "com.apple.podcasts", "familycircled"]
        let dedicatedCaches = ["Homebrew", "CocoaPods", "Yarn", "flutter", "dart", "dart-sdk"] + mediaServices
            + BrowserCatalog.genericCacheExclusions + ApplicationCatalog.genericCacheExclusions
        let containerExclusions = (BrowserCatalog.containerExclusions + ApplicationCatalog.containerExclusions + mediaServices)
            .map { url("Library/Containers/" + $0) }
        var result = [
            CleanupCategory(id: "caches", title: "Caches de aplicaciones", subtitle: "Caches generales; las areas reservadas se gestionan por separado",
                symbol: "square.stack.3d.up", roots: [url("Library/Caches")],
                exclusions: dedicatedCaches.map { url("Library/Caches/" + $0) }, selectedByDefault: true,
                excludedDirectories: (MaintenanceCatalog.reservedCacheRules + ["com.microsoft.*"]).map(CacheDirectoryRule.init)),
            CleanupCategory(id: "logs", title: "Registros antiguos", subtitle: "Registros y diagnósticos de más de 30 días",
                symbol: "doc.text", roots: [url("Library/Logs")], minimumAgeDays: 30, selectedByDefault: true,
                allowedExtensions: ["log", "ips", "crash", "hang", "spin", "diag", "panic"]),
            category("xcode", "Xcode DerivedData", "Se reconstruye al compilar tus proyectos", "hammer",
                     ["Library/Developer/Xcode/DerivedData"], processes: ["Xcode", "xcodebuild", "swift", "swift-frontend", "clang"]),
            category("devices", "Simbolos de dispositivos iOS", "Xcode puede volver a necesitarlos al depurar", "iphone",
                     ["Library/Developer/Xcode/iOS DeviceSupport"], age: 30),
            category("npm", "npm", "Cache de paquetes descargados", "shippingbox", [".npm/_cacache"], processes: ["node", "npm", "npx"]),
            category("gradle", "Gradle", "Dependencias y compilaciones; cierra los builds activos", "wrench.and.screwdriver",
                     [".gradle/caches"], processes: ["gradle", "java"]),
            category("brew", "Homebrew", "Descargas e instaladores en cache", "archivebox", ["Library/Caches/Homebrew"]),
            category("pods", "CocoaPods", "Cache local de dependencias", "shippingbox", ["Library/Caches/CocoaPods"]),
            category("dart", "Flutter y Dart", "Caches y paquetes; puede requerir pub get", "chevron.left.forwardslash.chevron.right",
                     [".pub-cache/hosted", ".pub-cache/git", ".dartServer", "Library/Caches/flutter",
                      "Library/Caches/dart", "Library/Caches/dart-sdk"]),
            category("dotcache", "Caches de herramientas", "Caches conocidas de pip, Go, Ruff y mypy", "folder.badge.gearshape",
                     [".cache/pip", ".cache/go-build", ".cache/ruff", ".cache/mypy"]),
            category("temporary", "Temporales de aplicaciones", "Archivos temporales sin uso durante 7 dias", "clock",
                     ["Library/Application Support/TemporaryItems"])
        ]
        // Ask macOS for the per-user temporary directory, independently of TMPDIR.
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        if includeUserTemporaryDirectory && size > 0 {
            var buffer = [CChar](repeating: 0, count: size)
            confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, size)
            let temp = FileSystemPath.physical(URL(fileURLWithPath: String(cString: buffer)))
            if temp.path.hasPrefix("/private/var/folders/"), temp.lastPathComponent == "T" {
                result.append(CleanupCategory(id: "usertemp", title: "Temporales del usuario",
                    subtitle: "Solo archivos antiguos; se conservan sockets y archivos recientes",
                    symbol: "clock.arrow.circlepath", roots: [temp]))
            }
        }
        let containers = url("Library/Containers")
        // Discovery errors are recorded by the scanner, including a denied Containers directory.
        result.insert(CleanupCategory(id: "containers", title: "Caches de contenedores",
            subtitle: "Caches aisladas de apps; algunas requieren acceso total al disco",
            symbol: "square.on.square", roots: [containers],
            exclusions: containerExclusions,
            cacheDirectories: [CacheDirectoryRule("*/Data/Library/Caches")],
            excludedDirectories: (["com.microsoft.*", "com.jetbrains.*", "com.openai.*"]
                + MaintenanceCatalog.reservedCacheRules.map { "*/Data/Library/Caches/" + $0 }).map(CacheDirectoryRule.init)), at: 1)
        result.insert(contentsOf: BrowserCatalog.categories(homeDirectory: home), at: 2)
        result.append(contentsOf: ApplicationCatalog.categories(homeDirectory: home))
        let groups = "*/Library/Caches/"
        result.append(CleanupCategory(id: "groupWeb", title: "Cachés web compartidas",
            subtitle: "Datos de red de grupos de aplicaciones de tu cuenta.", symbol: "square.stack",
            roots: [url("Library/Group Containers")], minimumAgeDays: 14,
            cacheDirectories: ["fsCachedData", "*/fsCachedData", "WebKit/NetworkCache", "*/WebKit/NetworkCache"]
                .map { CacheDirectoryRule(groups + $0) },
            excludedDirectories: (["UBF8T346G9.*", "group.com.apple.*", "group.com.microsoft.*"]
                + (MaintenanceCatalog.reservedCacheRules + BrowserCatalog.genericCacheExclusions
                    + ApplicationCatalog.genericCacheExclusions).map { groups + $0 }).map(CacheDirectoryRule.init),
            safetyNote: "Cierra las apps relacionadas. Solo se incluyen subcarpetas de red, nunca el grupo completo."))
        result.append(CleanupCategory(id: "containerLogs", title: "Diagnósticos de aplicaciones",
            subtitle: "Registros antiguos en los contenedores de tu cuenta.", symbol: "doc.text",
            roots: [containers], exclusions: containerExclusions, minimumAgeDays: 30,
            cacheDirectories: [CacheDirectoryRule("*/Data/Library/Logs")],
            allowedExtensions: ["log", "ips", "crash", "hang", "spin", "diag", "panic"]))
        result.append(CleanupCategory(id: "cargo", title: "Rust / Cargo", subtitle: "Descargas .crate antiguas; puede requerir descargar de nuevo",
            symbol: "shippingbox", roots: [url(".cargo/registry/cache")],
            cacheDirectories: [CacheDirectoryRule("*")], processNames: ["cargo", "rustc", "rust-analyzer"],
            allowedExtensions: ["crate"],
            safetyNote: "Se conservan fuentes, checkouts, binarios, credenciales, configuracion y toolchains."))
        result.append(contentsOf: MaintenanceCatalog.categories(homeDirectory: home))
        result.append(contentsOf: inspections(home: home, systemLibrary: systemLibrary))
        let appSupport = url("Library/Application Support")
        let layouts = ["*", "*/Default", "*/Profile *", "*/Partitions/*"]
        let signatures = ["Cache/Cache_Data", "Code Cache/js", "Code Cache/wasm", "GPUCache", "DawnWebGPUCache"]
        let known = BrowserCatalog.genericCacheExclusions + ApplicationCatalog.genericCacheExclusions + mediaServices
            + ["Microsoft", "Adobe", "MobileSync", "CloudDocs", "Apple", "com.apple.sharedfilelist"]
        result.append(CleanupCategory(id: "discoveredWeb", title: "Otras apps con cachés web",
            subtitle: "Posibles cachés de red, código y gráficos. Revisa el almacenamiento desde cada app.",
            symbol: "magnifyingglass", roots: [appSupport], exclusions: known.map { appSupport.appendingPathComponent($0) },
            cacheDirectories: layouts.flatMap { base in signatures.map { CacheDirectoryRule(base + "/" + $0) } },
            strategy: .inspection, excludedDirectories: [CacheDirectoryRule(".*")],
            safetyNote: "Se identifican por estructura. No se incluyen en la limpieza automática."))
        return result
    }

    static func inspections(home: URL, systemLibrary: URL?) -> [CleanupCategory] {
        func inspect(_ id: String, _ title: String, _ path: URL, _ guide: String,
                     strategy: CleanupStrategy = .inspection) -> CleanupCategory {
            CleanupCategory(id: id, title: title, subtitle: guide, symbol: "eye", roots: [path],
                strategy: strategy, safetyNote: "Solo consulta. El tamaño observado no se suma a la limpieza.")
        }
        var items = [
            inspect("trash", "Papelera", home.appendingPathComponent(".Trash"),
                    "Revisa la Papelera en Finder. Vaciarla es irreversible."),
            inspect("backups", "Copias de iPhone y iPad", home.appendingPathComponent("Library/Application Support/MobileSync/Backup"),
                    "Conecta el dispositivo y revisa sus copias en Finder. Conserva las que necesites para restaurarlo.")
        ]
        if let systemLibrary {
            for (directory, name) in [("Caches", "Cachés del equipo"), ("Logs", "Registros del equipo")] {
                items.append(inspect("system" + directory, name, systemLibrary.appendingPathComponent(directory),
                    "Datos compartidos de macOS y aplicaciones. Deja su mantenimiento al sistema o a la app correspondiente.",
                    strategy: .systemInspection))
            }
        }
        return items
    }
}

enum FileSystemPath {
    static func physical(_ url: URL) -> URL {
        // Foundation can abbreviate /private/var to /var even after resolving symlinks.
        // Use the POSIX spelling for descriptor traversal with O_NOFOLLOW.
        guard let resolved = realpath(url.path, nil) else { return url }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }
}
