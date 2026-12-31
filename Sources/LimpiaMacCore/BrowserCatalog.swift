import Foundation

enum BrowserCatalog {
    // Exclude whole browser areas from generic scans, including unrecognized website data.
    static let genericCacheExclusions = [
        "Google/Chrome", "com.apple.Safari", "Firefox", "com.apple.WebKit.Networking",
        "WebKit/com.apple.Safari", "Microsoft Edge", "com.microsoft.edgemac", "BraveSoftware",
        "com.brave.Browser", "Vivaldi", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "Chromium", "org.chromium.Chromium"
    ]
    static let containerExclusions = ["com.apple.Safari", "com.apple.Safari.WebApp"]

    static func categories(homeDirectory: URL) -> [CleanupCategory] {
        let library = homeDirectory.appendingPathComponent("Library")
        func category(_ id: String, _ title: String, _ description: String,
                      _ paths: [String], bundleIDs: [String]) -> CleanupCategory {
            CleanupCategory(id: id, title: title, subtitle: description, symbol: "globe",
                roots: [library], cacheDirectories: paths.map(CacheDirectoryRule.init),
                applicationBundleIdentifiers: bundleIDs,
                processNames: [title],
                safetyNote: "Se conservan historial, cookies, contrasenas, sesiones, extensiones y datos offline.")
        }

        var chrome: [String] = []
        for base in ["Caches/Google/Chrome", "Application Support/Google/Chrome"] {
            // Default, Profile N, System Profile and other direct profile directories.
            for cache in ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"] {
                chrome.append(base + "/*/" + cache)
            }
            for cache in ["ShaderCache", "GrShaderCache", "GraphiteDawnCache", "GPUPersistentCache"] {
                chrome.append(base + "/" + cache)
            }
        }

        var safari: [String] = []
        for base in ["", "Containers/com.apple.Safari/Data/Library/"] {
            for cache in ["WebKitCache", "fsCachedData"] {
                safari.append(base + "Caches/com.apple.Safari/" + cache)
            }
            let webkit = base.isEmpty ? "WebKit/com.apple.Safari" : base + "WebKit"
            let cacheWebkit = base.isEmpty ? "Caches/com.apple.Safari/WebKit" : base + "Caches/WebKit"
            safari.append(cacheWebkit + "/NetworkCache")
            // Named persistent WebKit data stores keep network caches separate from Origins.
            safari.append(webkit + "/WebsiteDataStore/*/NetworkCache")
            safari.append(webkit + "/WebsiteDataStore/*/MediaCache")
        }
        // Safari profiles may carry their own cache tree inside the sandboxed Library.
        let profiles = "Containers/com.apple.Safari/Data/Library/Safari/Profiles/*/"
        safari += [profiles + "WebKitCache", profiles + "Caches/WebKit/NetworkCache",
                   "Caches/WebKit/com.apple.Safari/NetworkCache"]

        var firefox: [String] = []
        for base in ["Caches/Firefox/Profiles", "Application Support/Firefox/Profiles"] {
            for cache in ["cache2", "startupCache", "shader-cache"] {
                firefox.append(base + "/*/" + cache)
            }
        }
        var result = [
            category("chrome", "Google Chrome", "Caches HTTP, codigo y GPU de los perfiles detectados. Cierra Chrome antes de limpiar.",
                     chrome, bundleIDs: ["com.google.Chrome"]),
            category("safari", "Safari", "Caches de red de Safari y sus perfiles. Se conserva el almacenamiento de sitios.",
                     safari, bundleIDs: ["com.apple.Safari", "com.apple.Safari.WebApp"]),
            category("firefox", "Firefox", "Cache HTTP, de arranque y shaders de los perfiles detectados. Cierra Firefox antes de limpiar.",
                     firefox, bundleIDs: ["org.mozilla.firefox"])
        ]
        let additional = [
            ("edge", "Microsoft Edge", "Microsoft Edge", "com.microsoft.edgemac"),
            ("brave", "Brave", "BraveSoftware/Brave-Browser", "com.brave.Browser"),
            ("vivaldi", "Vivaldi", "Vivaldi", "com.vivaldi.Vivaldi"),
            ("opera", "Opera", "com.operasoftware.Opera", "com.operasoftware.Opera"),
            ("chromium", "Chromium", "Chromium", "org.chromium.Chromium")
        ]
        for (id, title, directory, bundle) in additional {
            let paths = ["Caches/" + directory, "Application Support/" + directory].flatMap {
                WebCacheLayout.paths(base: $0, profiles: ["*"], includeRoot: id == "opera")
            }
            result.append(category(id, title, "Caches HTTP, codigo y GPU de perfiles conocidos. Cierra la app antes de limpiar.",
                                   paths, bundleIDs: [bundle]))
        }
        return result
    }
}

enum WebCacheLayout {
    static let web = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]
    static let shaders = ["ShaderCache", "GrShaderCache", "GraphiteDawnCache", "GPUPersistentCache"]

    static func paths(base: String, profiles: [String], includeRoot: Bool = true) -> [String] {
        var result = shaders.map { base + "/" + $0 }
        if includeRoot { result += web.map { base + "/" + $0 } }
        for profile in profiles { result += (web + shaders).map { base + "/" + profile + "/" + $0 } }
        return result
    }
}
