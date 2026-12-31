import Foundation

enum ApplicationCatalog {
    private static let desktopApps: [(id: String, title: String, directory: String, bundle: String)] = [
        ("slack", "Slack", "Slack", "com.tinyspeck.slackmacgap"),
        ("discord", "Discord", "discord", "com.hnc.Discord"),
        ("notion", "Notion", "Notion", "notion.id"),
        ("figma", "Figma", "Figma", "com.figma.Desktop"),
        ("obsidian", "Obsidian", "obsidian", "md.obsidian")
    ]
    static let genericCacheExclusions = [
        "Codex", "com.openai.codex", "com.openai.sky.CUAService", "Code", "com.microsoft.VSCode",
        "Cursor", "com.todesktop.230313mzl4w4u92", "LM Studio", "ai.elementlabs.lmstudio",
        "balenaEtcher", "io.balena.etcher", "com.electron.etcher", "com.microsoft.teams2"
    ] + desktopApps.flatMap { [$0.directory, $0.bundle] }
    static let officeContainers = ["com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint",
        "com.microsoft.Outlook", "com.microsoft.onenote.mac", "com.microsoft.Office365ServiceV2"]
    static let containerExclusions = officeContainers + ["com.Microsoft.OsfWebHost", "com.microsoft.teams2"]
        + desktopApps.map(\.bundle)

    static func categories(homeDirectory home: URL) -> [CleanupCategory] {
        let library = home.appendingPathComponent("Library")
        let apps: [(String, String, String, [String], Set<String>)] = [
            ("codex", "Codex", "Codex", ["com.openai.codex"], ["Codex", "ChatGPT"]),
            ("code", "Visual Studio Code", "Code", ["com.microsoft.VSCode"], ["Code"]),
            ("cursor", "Cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"], ["Cursor"]),
            ("lmstudio", "LM Studio", "LM Studio", ["ai.elementlabs.lmstudio"], ["LM Studio"]),
            ("etcher", "balenaEtcher", "balenaEtcher", ["io.balena.etcher", "com.electron.etcher"], ["balenaEtcher"])
        ] + desktopApps.map { ($0.id, $0.title, $0.directory, [$0.bundle], Set([$0.title])) }
        var result: [CleanupCategory] = apps.map { id, title, directory, bundles, processes in
            var paths: [String] = []
            for base in ["Application Support/" + directory, "Caches/" + directory] {
                paths += WebCacheLayout.paths(base: base, profiles: ["Default", "Profile *", "Partitions/*", "Partitions/*/Default"])
                if id == "code" || id == "cursor" { paths.append(base + "/CachedData") }
                if id == "codex" {
                    paths += WebCacheLayout.paths(base: base + "/codex-browser-app", profiles: ["Default", "Profile *"])
                }
            }
            paths += bundles.map { "Caches/" + $0 + "/fsCachedData" }
            if let app = desktopApps.first(where: { $0.id == id }) {
                let base = "Containers/" + app.bundle + "/Data/Library/"
                paths += WebCacheLayout.paths(base: base + "Application Support/" + directory,
                                              profiles: ["Default", "Profile *", "Partitions/*"])
                paths.append(base + "Caches/" + app.bundle + "/fsCachedData")
            }
            return CleanupCategory(id: id, title: title, subtitle: "Cache de interfaz, codigo y GPU; cierra la app antes de limpiar.",
                symbol: "macwindow", roots: [library], cacheDirectories: paths.map(CacheDirectoryRule.init),
                applicationBundleIdentifiers: bundles, processNames: processes,
                safetyNote: "No se incluyen conversaciones, credenciales, modelos, proyectos, extensiones ni almacenamiento de sitios.")
        }
        var teams = WebCacheLayout.paths(base: "Application Support/Microsoft/Teams", profiles: [])
        let modern = "Containers/com.microsoft.teams2/Data/Library/"
        teams += WebCacheLayout.paths(base: modern + "Application Support/Microsoft/MSTeams/EBWebView", profiles: ["WV2Profile_*", "Default"])
        teams += [modern + "Caches/com.microsoft.teams2/fsCachedData",
                  "Caches/com.microsoft.teams2/fsCachedData"]
        result.append(CleanupCategory(id: "teams", title: "Microsoft Teams",
            subtitle: "Caches web y GPU conocidas; no se reinicia el perfil de Teams.", symbol: "person.2",
            roots: [library], cacheDirectories: teams.map(CacheDirectoryRule.init),
            applicationBundleIdentifiers: ["com.microsoft.teams", "com.microsoft.teams2"],
            processNames: ["Microsoft Teams", "MSTeams"],
            safetyNote: "Se conservan la cuenta, configuracion, bases de datos, fondos, sesiones y datos de sitios."))
        let officePaths = officeContainers.map { "Containers/" + $0 + "/Data/Library/Caches" }
            + officeContainers.map { "Caches/" + $0 + "/fsCachedData" }
            + ["Group Containers/UBF8T346G9.Office/Library/Caches"]
        result.append(CleanupCategory(id: "office", title: "Microsoft Office",
            subtitle: "Caches de contenedores y cache compartida de Office.", symbol: "doc.richtext",
            roots: [library], cacheDirectories: officePaths.map(CacheDirectoryRule.init),
            applicationBundleIdentifiers: officeContainers,
            processNames: ["Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint", "Microsoft Outlook", "Microsoft OneNote"],
            safetyNote: "Se conservan OfficeFileCache, AutoRecovery, WEF, documentos, licencias y perfiles de Outlook.",
            ruleVersion: 1))
        return result
    }
}
