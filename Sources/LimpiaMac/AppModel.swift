import SwiftUI
import LimpiaMacCore

enum AppSection: String, CaseIterable {
    case cleanup = "Limpieza", duplicates = "Duplicados", memory = "Memoria", activity = "Actividad"
    var symbol: String {
        switch self {
        case .cleanup: return "externaldrive"
        case .duplicates: return "doc.on.doc"
        case .memory: return "memorychip"
        case .activity: return "list.bullet.rectangle"
        }
    }
}

struct ActivityEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let title: String
    let detail: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var section: AppSection = .cleanup
    @Published var scan: ScanResult?
    @Published var includePersonalFiles = true
    @Published var reviewOptions = ReviewOptions()
    @Published var review: SpaceReview?
    @Published var reviewSelection: Set<String> = []
    @Published var showingReview = false
    @Published var showReviewConfirmation = false
    @Published var reviewResult: TrashResult?
    @Published var selected: Set<String> = []
    @Published var detailID: String?
    @Published var busy = false
    @Published var isCleaning = false
    @Published var cancelling = false
    @Published var progress = WorkProgressView()
    @Published var cleanupResult: CleanupResult?
    @Published var disk: DiskSnapshot?
    @Published var diskError: String?
    @Published var memory: MemorySnapshot?
    @Published var memoryError: String?
    @Published var memoryResult: MemoryPurgeResult?
    @Published var purging = false
    @Published var activity: [ActivityEntry] = []
    @Published var showDiskAccessGuide = false
    @Published var showCleanupConfirmation = false
    @Published var showMemoryConfirmation = false
    @Published var duplicateRoots = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)
    @Published var duplicateKinds = Set(DuplicateKind.allCases.filter { $0 != .audio })
    @Published var duplicateScan: DuplicateScan?
    @Published var duplicateSelection: Set<String> = []
    @Published var duplicateDetailID: String?
    @Published var duplicateTrashResult: DuplicateTrashResult?
    @Published var showDuplicatesConfirmation = false
    @Published private(set) var applicationActivity = ApplicationActivity()
    private var cancellation: CancellationFlag?
    private var generation = UUID()

    var updateBlocked: Bool {
        busy || purging || showDiskAccessGuide || showCleanupConfirmation ||
        showDuplicatesConfirmation || showReviewConfirmation || showMemoryConfirmation
    }

    private var cleanupCandidates: [CategoryScan] { scan?.visibleCleanupCategories ?? [] }
    private var selectableCategoryIDs: Set<String> { scan?.availableIDs(activity: applicationActivity) ?? [] }
    var selectedBytes: Int64 {
        cleanupCandidates.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }
    var selectedFiles: Int {
        cleanupCandidates.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.files.count }
    }
    var canClean: Bool {
        !busy && !purging && scan?.cancelled == false && selectedFiles > 0 && blockedApplications.isEmpty
    }
    var blockedApplications: [String] {
        cleanupCandidates.filter { selected.contains($0.id) && applicationIsRunning($0.category) }
            .map { $0.category.title }
    }
    func applicationIsRunning(_ category: CleanupCategory) -> Bool {
        category.supportsCleanup && applicationActivity.blocker(for: category) != nil
    }
    private func refreshRunningApps() {
        applicationActivity = .current()
    }
    var detail: CategoryScan? { scan?.visibleCategories.first { $0.id == detailID } }
    var allSelected: Bool {
        let ids = selectableCategoryIDs
        return !selected.isEmpty && ids.isSubset(of: selected)
    }

    func toggleAll() {
        guard !busy, scan?.cancelled == false else { return }
        selected = allSelected ? [] : selectableCategoryIDs
    }
    func toggle(_ id: String) {
        guard !busy, scan?.cancelled == false,
              selected.contains(id) || selectableCategoryIDs.contains(id) else { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
    func confirmCleanup() {
        refreshRunningApps()
        guard canClean else { return }
        showCleanupConfirmation = true
    }
    private func progressHandler(for token: UUID) -> @Sendable (WorkProgress) -> Void {
        { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, self.busy, self.generation == token else { return }
                self.progress = WorkProgressView(update)
            }
        }
    }

    func analyze() {
        guard !busy && !purging else { return }
        busy = true; isCleaning = false; cancelling = false
        scan = nil; selected = []; detailID = nil; cleanupResult = nil
        review = nil; reviewSelection = []; reviewResult = nil; showingReview = false
        let options = includePersonalFiles ? reviewOptions : nil
        let flag = CancellationFlag()
        cancellation = flag
        generation = UUID()
        let token = generation
        progress = WorkProgressView(label: "Preparando el análisis...")
        let report = progressHandler(for: token)
        Task {
            let (result, personal) = await Task.detached(priority: .userInitiated) {
                await MacAnalysis.scan(options: options, cancellation: flag, progress: report)
            }.value
            guard generation == token else { return }
            refreshSystemMetrics()
            scan = result
            review = personal
            showingReview = result.visibleCleanupCategories.isEmpty && personal?.files.isEmpty == false
            selected = result.availableIDs(activity: applicationActivity, defaultsOnly: true)
            detailID = result.visibleCleanupCategories.max { $0.bytes < $1.bytes }?.id
                ?? result.visibleMaintenanceCategories.max { $0.displayBytes < $1.displayBytes }?.id
            busy = false; cancelling = false; cancellation = nil
            record(result.cancelled ? "Análisis cancelado" : "Cachés analizadas",
                   "\(DisplaySize.bytes(result.bytes)) candidatos. \(result.issues.count) incidencias.")
            if let personal {
                record(personal.cancelled ? "Revisión interrumpida" : "Archivos analizados",
                       "\(personal.reviewed) revisados, \(personal.files.count) para evaluar. \(personal.issues.count) incidencias.")
            }
        }
    }
    func cancel() {
        guard busy else { return }
        cancellation?.cancel()
        if isCleaning {
            cancelling = true
            return
        }
        // A permission dialog may keep openat blocked. Ignore late read-only results.
        generation = UUID()
        cancellation = nil
        busy = false
        record("Análisis cancelado", "Se descartaron los resultados incompletos.")
    }

    func clean() {
        refreshRunningApps()
        guard canClean, let snapshot = scan else { return }
        let selection = selected.intersection(selectableCategoryIDs)
        let flag = CancellationFlag()
        cancellation = flag
        busy = true; isCleaning = true; cancelling = false
        generation = UUID()
        let token = generation
        progress = WorkProgressView(label: "Verificando los archivos seleccionados...")
        Task {
            let report = progressHandler(for: token)
            let result = await Task.detached(priority: .userInitiated) {
                CleanupEngine().clean(snapshot, selected: selection, cancellation: flag, progress: report)
            }.value
            cleanupResult = result
            busy = false; isCleaning = false; cancelling = false; cancellation = nil
            record(result.cancelled ? "Limpieza detenida" : "Limpieza completada",
                   "\(result.removedCount) archivos eliminados, \(DisplaySize.bytes(result.removedBytes)) estimados. \(result.skippedCount) omitidos.")
            for issue in result.issues.prefix(200) { record("Archivo conservado", issue.path + "\n" + issue.message) }
            // Invalidate the manifest after every cleanup, including a partial cancellation.
            scan = nil; selected = []; detailID = nil
            showingReview = review?.files.isEmpty == false
            refreshSystemMetrics()
        }
    }

    func refreshSystemMetrics() {
        refreshRunningApps()
        do { disk = try DiskService.snapshot(); diskError = nil }
        catch { disk = nil; diskError = error.localizedDescription }
        guard !purging else { return }
        do { memory = try MemoryService.snapshot(); memoryError = nil }
        catch { memory = nil; memoryError = error.localizedDescription }
    }
    func purgeMemory() {
        guard !purging && !busy else { return }
        purging = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { MemoryService.purge() }.value
            memoryResult = result; memory = result.after; purging = false
            memoryError = result.after == nil ? "No se pudo obtener la medicion posterior." : nil
            record("Memoria", result.message)
        }
    }
    func record(_ title: String, _ detail: String) {
        activity.insert(ActivityEntry(title: title, detail: detail), at: 0)
    }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func openPrivacySettings() -> Bool {
        let workspace = NSWorkspace.shared
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"),
           workspace.open(url) { return true }
        guard let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else { return false }
        return workspace.open(settings)
    }
}

struct WorkProgressView {
    var label: String = ""
    var fraction: Double?
    let updatedAt = Date()
    init(label: String = "") { self.label = label }
    init(_ progress: WorkProgress) { label = progress.label; fraction = progress.total > 0 ? progress.fraction : nil }
}

extension AppModel {
    var scanIssues: [ScanIssue] {
        ScanIssue.distinct((scan?.issues ?? []) + (review?.issues ?? []) + (duplicateScan?.issues ?? []))
    }
    var reviewSelectedFiles: [ReviewFile] {
        review?.files.filter { reviewSelection.contains($0.id) } ?? []
    }
    var reviewSelectedBytes: Int64 { reviewSelectedFiles.reduce(0) { $0 + $1.bytes } }
    var canTrashReview: Bool {
        !busy && !purging && review?.cancelled == false && !reviewSelection.isEmpty
    }

    func chooseReviewRoots() {
        guard !busy && !purging else { return }
        let panel = NSOpenPanel()
        panel.title = "Añadir discos o carpetas locales"
        panel.prompt = "Añadir"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !reviewOptions.additionalRoots.contains(url) {
            reviewOptions.additionalRoots.append(url)
        }
        includePersonalFiles = true
    }

    private func invalidateTrashMeasurement() {
        scan = scan?.withoutTrashMeasurement()
        if detailID == "trash" { detailID = scan?.visibleCategories.first?.id }
    }

    func trashReview() {
        guard canTrashReview, let snapshot = review else { return }
        let selection = reviewSelection, flag = CancellationFlag()
        cancellation = flag; generation = UUID()
        let report = progressHandler(for: generation)
        busy = true; isCleaning = true; cancelling = false
        progress = WorkProgressView(label: "Verificando archivos...")
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ReviewEngine.moveToTrash(snapshot, selected: selection, cancellation: flag, progress: report)
            }.value
            review = nil; reviewSelection = []; showingReview = false; reviewResult = result
            if result.movedCount > 0 {
                invalidateDuplicates()
                // The Trash size has changed. Keep the independent cache manifest.
                invalidateTrashMeasurement()
            }
            busy = false; cancelling = false; cancellation = nil
            record(result.cancelled ? "Movimiento detenido" : "Archivos a la Papelera",
                   "\(result.movedCount) archivos, \(DisplaySize.bytes(result.movedBytes)) estimados.")
            for issue in result.issues.prefix(200) { record("Archivo conservado", issue.path + "\n" + issue.message) }
            refreshSystemMetrics()
        }
    }

    var duplicateDetail: DuplicateGroup? { duplicateScan?.groups.first { $0.id == duplicateDetailID } }
    var duplicateSelectedFiles: [DuplicateFile] {
        duplicateScan?.groups.flatMap(\.files).filter { duplicateSelection.contains($0.id) } ?? []
    }
    var duplicateSelectedBytes: Int64 { duplicateSelectedFiles.reduce(0) { $0 + $1.allocatedBytes } }
    var canTrashDuplicates: Bool {
        !busy && !purging && duplicateScan?.cancelled == false && !duplicateSelectedFiles.isEmpty
            && duplicateScan?.groups.allSatisfy { group in group.files.contains { !duplicateSelection.contains($0.id) } } == true
    }

    func invalidateDuplicates() {
        duplicateScan = nil; duplicateSelection = []; duplicateDetailID = nil; duplicateTrashResult = nil
    }
    func addDuplicateFolders() {
        guard !busy && !purging else { return }
        let panel = NSOpenPanel()
        panel.title = "Carpetas donde buscar duplicados"
        panel.prompt = "Anadir"
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true; panel.canCreateDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !duplicateRoots.contains(url) { duplicateRoots.append(url) }
        invalidateDuplicates()
    }
    func removeDuplicateFolder(_ url: URL) {
        guard !busy && !purging else { return }
        duplicateRoots.removeAll { $0 == url }; invalidateDuplicates()
    }
    func toggleDuplicateKind(_ kind: DuplicateKind) {
        guard !busy && !purging else { return }
        if duplicateKinds.contains(kind) { duplicateKinds.remove(kind) } else { duplicateKinds.insert(kind) }
        invalidateDuplicates()
    }
    func toggleDuplicate(_ file: DuplicateFile, in group: DuplicateGroup) {
        guard !busy && !purging, duplicateScan?.cancelled == false else { return }
        if duplicateSelection.contains(file.id) { duplicateSelection.remove(file.id) }
        else if group.files.filter({ !duplicateSelection.contains($0.id) }).count > 1 { duplicateSelection.insert(file.id) }
    }
    func markExtraCopies() {
        guard !busy && !purging, duplicateScan?.cancelled == false else { return }
        // Prefer the user's existing keeper; otherwise retain the first path in each group.
        for group in duplicateScan?.groups ?? [] {
            let keeper = group.files.first { !duplicateSelection.contains($0.id) } ?? group.files[0]
            duplicateSelection.formUnion(group.files.filter { $0.id != keeper.id }.map(\.id))
            duplicateSelection.remove(keeper.id)
        }
    }

    func analyzeDuplicates() {
        guard !busy && !purging && !duplicateRoots.isEmpty && !duplicateKinds.isEmpty else { return }
        invalidateDuplicates()
        let roots = duplicateRoots, kinds = duplicateKinds, flag = CancellationFlag()
        cancellation = flag; generation = UUID()
        let token = generation
        busy = true; isCleaning = false; cancelling = false
        progress = WorkProgressView(label: "Buscando archivos de los tipos seleccionados...")
        Task {
            let report = progressHandler(for: token)
            let result = await Task.detached(priority: .userInitiated) {
                DuplicateEngine().scan(roots: roots, kinds: kinds, cancellation: flag, progress: report)
            }.value
            guard generation == token else { return }
            duplicateScan = result; duplicateDetailID = result.groups.first?.id
            busy = false; cancelling = false; cancellation = nil
            record(result.cancelled ? "Busqueda de duplicados cancelada" : "Duplicados analizados",
                   "\(result.groups.count) grupos, \(result.hashedFiles) hashes, \(DisplaySize.bytes(result.recoverableBytes)) estimados. \(result.issues.count) incidencias.")
        }
    }

    func trashDuplicates() {
        guard canTrashDuplicates, let snapshot = duplicateScan else { return }
        let selection = duplicateSelection, flag = CancellationFlag()
        cancellation = flag; generation = UUID()
        let token = generation
        busy = true; isCleaning = true; cancelling = false
        progress = WorkProgressView(label: "Verificando de nuevo el contenido y la copia a conservar...")
        Task {
            let report = progressHandler(for: token)
            let result = await Task.detached(priority: .userInitiated) {
                DuplicateEngine().moveToTrash(snapshot, selected: selection, cancellation: flag, progress: report)
            }.value
            invalidateDuplicates(); duplicateTrashResult = result
            if result.movedCount > 0 {
                review = nil; reviewSelection = []; showingReview = false
                invalidateTrashMeasurement()
            }
            busy = false; isCleaning = false; cancelling = false; cancellation = nil
            record(result.cancelled ? "Movimiento detenido" : "Duplicados a la Papelera",
                   "\(result.movedCount) archivos, \(DisplaySize.bytes(result.movedBytes)) estimados. El espacio se libera al vaciar la Papelera.")
            for issue in result.issues.prefix(200) { record("Duplicado conservado", issue.path + "\n" + issue.message) }
            refreshSystemMetrics()
        }
    }
}
