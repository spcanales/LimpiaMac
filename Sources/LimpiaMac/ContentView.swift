import SwiftUI
import Combine
import LimpiaMacCore

enum Palette {
    static let paper = Color(red: 0.97, green: 0.96, blue: 0.93)
    static let ink = Color(red: 0.13, green: 0.21, blue: 0.18)
    static let green = Color(red: 0.21, green: 0.39, blue: 0.31)
    static let muted = Color(red: 0.43, green: 0.47, blue: 0.42)
    static let line = Color(red: 0.86, green: 0.87, blue: 0.82)
    static let accent = Color(red: 0.83, green: 0.38, blue: 0.25)
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var showOptions = false
    @AppStorage("diskAccessGuideSeen") private var diskAccessGuideSeen = false
    @State private var expandedIssues = Set<ScanIssue.Kind>()
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                header
                switch model.section {
                case .cleanup: cleanup
                case .duplicates: DuplicatesView(model: model)
                case .memory: memory
                case .activity: activity
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.green)
        .onReceive(timer) { _ in model.refreshSystemMetrics() }
        .onAppear {
            if !diskAccessGuideSeen { model.showDiskAccessGuide = true }
        }
        .sheet(isPresented: $model.showDiskAccessGuide) {
            DiskAccessGuide(model: model, firstLaunch: !diskAccessGuideSeen) {
                diskAccessGuideSeen = true
                model.showDiskAccessGuide = false
            }
            .interactiveDismissDisabled()
        }
        .alert("Confirmar limpieza", isPresented: $model.showCleanupConfirmation) {
            Button("Cancelar", role: .cancel) {}
            Button("Eliminar archivos", role: .destructive) { model.clean() }
        } message: {
            Text("Se eliminaran permanentemente \(model.selectedFiles) archivos, aproximadamente \(DisplaySize.bytes(model.selectedBytes)). Cierra las apps y compilaciones relacionadas. Las caches se reconstruyen y pueden requerir descargas.")
        }
        .alert("Liberar cache de memoria", isPresented: $model.showMemoryConfirmation) {
            Button("Cancelar", role: .cancel) {}
            Button("Continuar") { model.purgeMemory() }
        } message: {
            Text("macOS solicitara autorizacion de administrador para ejecutar purge. La cantidad recuperada varia; las apps pueden ir mas lentas mientras reconstruyen sus caches. Se medira la RAM libre antes y despues.")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 23, weight: .medium))
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                Text("LimpiaMac").font(.system(size: 21, weight: .semibold, design: .serif))
            }
            .padding(.bottom, 42)
            Text("TU ESPACIO").font(.system(size: 10, weight: .semibold)).tracking(2)
                .foregroundStyle(.white.opacity(0.45)).padding(.leading, 12).padding(.bottom, 14)
            ForEach(AppSection.allCases, id: \.self) { section in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { model.section = section }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: section.symbol).frame(width: 20)
                        Text(section.rawValue).font(.system(size: 14, weight: .medium))
                        Spacer()
                        if model.section == section { Circle().frame(width: 5, height: 5) }
                    }
                    .padding(13)
                    .background(model.section == section ? Color.white.opacity(0.13) : .clear,
                                in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.bottom, 5)
                .foregroundStyle(model.section == section ? .white : .white.opacity(0.62))
            }
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "internaldrive").font(.system(size: 21))
                Text(Host.current().localizedName ?? "Mi Mac").font(.system(size: 12, weight: .medium)).lineLimit(2)
                if let disk = model.disk {
                    Text("Disco · \(DisplaySize.gigabytes(disk.total))")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                    ProgressView(value: disk.usedFraction)
                        .tint(.white.opacity(0.75)).controlSize(.small)
                        .accessibilityLabel("Espacio ocupado")
                    diskMetric("Libre", bytes: disk.free)
                    diskMetric("Ocupado", bytes: disk.used)
                } else {
                    Text("Espacio en disco no disponible")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        .help(model.diskError ?? "Leyendo el volumen del usuario...")
                }
            }
            .padding(15)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .help("Espacio del volumen que contiene tu carpeta de usuario. GB decimales; no incluye espacio purgable como libre.")
            Text((Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "LimpiaMac")
                 + " " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.5.0") + " por sp001")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.35))
                .padding(.top, 20).padding(.leading, 4)
        }
        .padding(.horizontal, 18).padding(.top, 52).padding(.bottom, 24)
        .frame(width: 214)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Palette.ink, Color(red: 0.10, green: 0.17, blue: 0.14)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var header: some View {
        HStack {
            Label(model.section.rawValue, systemImage: model.section.symbol)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
            Spacer()
            if model.busy {
                ProgressView().controlSize(.small)
                Text(model.isCleaning ? "Limpieza en curso" : "Analizando tu Mac")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            } else {
                Circle().fill(Palette.green).frame(width: 6, height: 6)
                Text("Todo bajo tu control").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 30).padding(.top, 27).padding(.bottom, 17)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var cleanup: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    eyebrow("MENOS RUIDO. MAS ESPACIO.")
                    Text("Un Mac más ligero.")
                        .font(.system(size: 36, weight: .regular, design: .serif))
                    Text(model.includePersonalFiles ? "Analiza cachés y archivos personales en paralelo." : "Solo cachés, registros y temporales.")
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
                if model.busy {
                    Button(model.cancelling ? "Deteniendo..." : "Cancelar") { model.cancel() }
                        .buttonStyle(ActionButtonStyle(primary: false)).disabled(model.cancelling)
                } else {
                    Button { showOptions = true } label: {
                        Label("Alcance", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(ActionButtonStyle(primary: false)).disabled(model.purging)
                    .popover(isPresented: $showOptions) { ScanOptionsView(model: model) }
                    Button { model.analyze() } label: {
                        Label(model.scan == nil && model.review == nil ? "Analizar mi Mac" : "Volver a analizar", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(ActionButtonStyle()).disabled(model.purging)
                }
            }.padding(.horizontal, 30).padding(.vertical, 22)

            if model.busy {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(model.progress.label).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if let fraction = model.progress.fraction {
                            Text("\(Int(fraction * 100)) %").monospacedDigit()
                        }
                    }.font(.system(size: 12))
                    ProgressView(value: model.progress.fraction)
                }
                .padding(18).background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 30).padding(.bottom, 20)
            }

            if model.busy {
                Spacer()
                TimelineView(.periodic(from: .now, by: 2)) { context in
                    let waiting = !model.isCleaning && context.date.timeIntervalSince(model.progress.updatedAt) > 5
                    Text(waiting
                         ? "Si macOS te solicita acceso a una carpeta, responde al aviso para continuar. Puedes cancelar el análisis."
                         : "El tiempo depende del número de archivos y los permisos de las carpetas.")
                        .font(.system(size: 12)).foregroundStyle(waiting ? Palette.green : Palette.muted)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(30)
                }
                Spacer()
            } else {
                if let result = model.cleanupResult {
                    resultBanner(result).padding(.horizontal, 30).padding(.bottom, 14)
                }
                if let result = model.reviewResult {
                    Label("\(result.movedCount) archivos en la Papelera · \(DisplaySize.bytes(result.movedBytes)) · \(result.issues.count) incidencias en Actividad",
                          systemImage: "trash")
                        .font(.system(size: 12)).padding(.horizontal, 30).padding(.bottom, 14)
                }
                if let review = model.review, model.scan != nil {
                    Picker("Resultados", selection: $model.showingReview) {
                        Text("Limpieza").tag(false)
                        Text(review.files.isEmpty ? "Revisar archivos" : "Revisar archivos · \(DisplaySize.bytes(review.bytes))").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 30).padding(.bottom, 14)
                }
                if let review = model.review, model.showingReview || model.scan == nil {
                    SpaceReviewView(model: model, review: review)
                } else if let scan = model.scan {
                    scanContent(scan)
                    if !scan.visibleCleanupCategories.isEmpty { footer }
                } else {
                    welcome
                }
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle().stroke(Palette.line, lineWidth: 1).frame(width: 164, height: 164)
                Circle().stroke(Palette.line.opacity(0.5), lineWidth: 1).frame(width: 202, height: 202)
                Circle().fill(LinearGradient(colors: [.white, Color(red: 0.88, green: 0.92, blue: 0.85)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 132, height: 132)
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 47, weight: .ultraLight)).foregroundStyle(Palette.green)
                Image(systemName: "sparkle").font(.system(size: 25)).foregroundStyle(Palette.accent)
                    .offset(x: 66, y: -55)
            }
            Text("Empieza por conocer tu espacio")
                .font(.system(size: 24, weight: .regular, design: .serif))
            Text(model.includePersonalFiles
                 ? "Revisa cachés, registros, temporales y archivos grandes de tu cuenta y Compartido.\nPuedes incluir otros discos en Alcance. Tú eliges qué limpiar."
                 : "Cachés, registros y temporales antiguos.\nTú eliges las categorías antes de confirmar.")
                .font(.system(size: 13)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            HStack(spacing: 25) {
                Label("Analisis local", systemImage: "desktopcomputer")
                Label("Seleccion por categoria", systemImage: "checklist")
                Label("Confirmacion previa", systemImage: "checkmark.shield")
            }
            .font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.green).padding(.top, 7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
    }

    private func scanContent(_ scan: ScanResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                if scan.bytes > 0 {
                    Text(DisplaySize.bytes(scan.bytes)).font(.system(size: 30, weight: .regular, design: .serif))
                    Text("candidatos a limpieza").font(.system(size: 12)).foregroundStyle(Palette.muted)
                } else if !scan.visibleMaintenanceCategories.isEmpty {
                    Text("Solo hay datos para consultar").font(.system(size: 20, design: .serif))
                }
                Spacer()
                if !scan.visibleCleanupCategories.isEmpty {
                    Button(model.allSelected ? "Desmarcar todo" : "Seleccionar disponibles") { model.toggleAll() }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.green)
                        .disabled(model.busy || scan.cancelled || (model.selected.isEmpty && scan.availableIDs(activity: model.applicationActivity).isEmpty))
                }
            }
            if scan.cancelled {
                notice("Analisis incompleto. Vuelve a analizar para habilitar la limpieza.")
            }
            if scan.visibleCategories.isEmpty {
                emptyScanContent(scan)
            } else {
                HSplitView {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(scan.visibleCleanupCategories.sorted { $0.displayBytes > $1.displayBytes }) { category in categoryRow(category) }
                            if !scan.visibleMaintenanceCategories.isEmpty {
                                Text("SOLO CONSULTA · FUERA DEL TOTAL")
                                    .font(.system(size: 9, weight: .semibold)).tracking(0.5)
                                    .foregroundStyle(Palette.muted).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(13)
                                ForEach(scan.visibleMaintenanceCategories.sorted { $0.displayBytes > $1.displayBytes }) { category in categoryRow(category) }
                            }
                        }
                        .padding(1)
                    }
                    .frame(minWidth: 280)
                    .background(.white.opacity(0.65))
                    detailPanel.frame(minWidth: 230, idealWidth: 275, maxWidth: 335)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
            }
            if !scan.issues.isEmpty {
                HStack {
                    Label("Algunas rutas quedaron sin revisar. El total es parcial.", systemImage: "info.circle")
                    Spacer()
                    if scan.issues.contains(where: { $0.kind == .systemRestriction }) {
                        diskAccessButton
                    }
                    Button("Ver incidencias (\(scan.issues.count))") { model.section = .activity }.buttonStyle(.plain)
                }.font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 30).padding(.bottom, 20)
    }

    private func emptyScanContent(_ scan: ScanResult) -> some View {
        VStack(spacing: 12) {
            Image(systemName: scan.cancelled || !scan.issues.isEmpty ? "info.circle" : "checkmark.circle")
                .font(.system(size: 32, weight: .light)).foregroundStyle(Palette.green)
            Text("Sin categorías con espacio medible")
                .font(.system(size: 22, weight: .regular, design: .serif))
            Text(scan.cancelled
                 ? "El análisis se interrumpió. Vuelve a analizar para obtener el resultado completo."
                 : (!scan.issues.isEmpty
                    ? "No se encontraron resultados para mostrar en las rutas accesibles. Revisa las incidencias en Actividad."
                    : "No se encontraron cachés elegibles ni datos de mantenimiento con tamaño medible."))
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private func categoryRow(_ item: CategoryScan) -> some View {
        HStack(spacing: 12) {
            if item.category.supportsCleanup {
                Toggle(item.category.title, isOn: Binding(get: { model.selected.contains(item.id) },
                                                     set: { _ in model.toggle(item.id) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .disabled(model.busy || model.scan?.cancelled == true
                              || (!model.selected.contains(item.id) && model.applicationIsRunning(item.category)))
            }
            Button { model.detailID = item.id } label: {
                HStack(spacing: 11) {
                    Image(systemName: item.category.symbol).font(.system(size: 18, weight: .light))
                        .foregroundStyle(Palette.green).frame(width: 23)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.category.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(item.category.supportsCleanup
                             ? "\(item.files.count) archivos · > \(item.category.minimumAgeDays) dias"
                             : "Solo consulta · se conserva")
                            .font(.system(size: 10)).foregroundStyle(Palette.muted)
                        if model.applicationIsRunning(item.category) {
                            Text("Cierra la app o comprueba sus procesos")
                                .font(.system(size: 10)).foregroundStyle(Palette.accent)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(DisplaySize.bytes(item.displayBytes))
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    if !item.issues.isEmpty {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.accent)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 13).padding(.vertical, 13)
        .background(model.detailID == item.id ? Palette.green.opacity(0.09) : .clear)
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let detail = model.detail {
                eyebrow("DETALLE")
                Text(detail.category.title).font(.system(size: 20, weight: .medium, design: .serif))
                Text(detail.category.subtitle).font(.system(size: 11)).foregroundStyle(Palette.muted)
                Text(detail.category.safetyNote).font(.system(size: 10)).foregroundStyle(Palette.green)
                if detail.category.supportsCleanup {
                    Text("Observado: \(DisplaySize.bytes(detail.observedBytes))\nElegible: \(DisplaySize.bytes(detail.bytes))\nSe conservan archivos recientes, enlazados o protegidos.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                Divider()
                Text(detail.category.supportsCleanup ? "ARCHIVOS MÁS GRANDES" : "SOLO CONSULTA")
                    .font(.system(size: 9, weight: .semibold)).tracking(1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if !detail.category.supportsCleanup, detail.category.maintenanceGuide == nil,
                           let folder = detail.category.roots.first {
                            Text("\(detail.observedFileCount) archivos medidos en las rutas accesibles.")
                                .font(.system(size: 11)).foregroundStyle(Palette.muted)
                            if detail.observedFolders.isEmpty {
                                Button("Mostrar en Finder") { model.reveal(folder) }
                            }
                            ForEach(detail.observedFolders) { location in
                                Button { model.reveal(location.url) } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(DisplaySize.bytes(location.bytes)).fontWeight(.medium)
                                        Text(location.url.path.replacingOccurrences(of: folder.path + "/", with: ""))
                                            .foregroundStyle(Palette.muted).lineLimit(3)
                                    }.font(.system(size: 11))
                                }.buttonStyle(.plain).help(location.url.path)
                            }
                        }
                        if let guide = detail.category.maintenanceGuide {
                            Text(guide.instructions).font(.system(size: 11)).textSelection(.enabled)
                            if let command = guide.inspectionCommand {
                                Text("Consulta manual (no se ejecuta):").font(.system(size: 10)).foregroundStyle(Palette.muted)
                                Text(command).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                            }
                            Link("Abrir guia oficial", destination: guide.documentationURL)
                                .font(.system(size: 11, weight: .medium))
                            Text(detail.category.roots.isEmpty
                                 ? "Sin medicion local. No se consultan servicios ni se ejecutan herramientas."
                                 : "\(detail.observedFileCount) archivos medibles en rutas conocidas. El tamano puede ser parcial y no equivale a espacio liberable.")
                                .font(.system(size: 10)).foregroundStyle(Palette.muted)
                        }
                        ForEach(detail.files.prefix(100)) { file in
                            Button { model.reveal(file.url) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 4)
                                        Text(DisplaySize.bytes(file.allocatedBytes)).foregroundStyle(Palette.green)
                                    }.font(.system(size: 10, weight: .medium))
                                    Text(file.url.deletingLastPathComponent().path).font(.system(size: 9))
                                        .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Mostrar en Finder: " + file.url.path)
                        }
                        if detail.files.isEmpty && detail.category.supportsCleanup {
                            Text("Sin archivos elegibles.").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        }
                        if detail.files.count > 100 {
                            Text("Mostrando los 100 mayores de \(detail.files.count).")
                                .font(.system(size: 10)).foregroundStyle(Palette.muted)
                        }
                    }
                }
            } else { Text("Selecciona una categoria.").font(.system(size: 12)) }
        }
        .padding(18).frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.paper.opacity(0.6))
    }

    private var footer: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.blockedApplications.isEmpty
                     ? (model.selectedFiles == 0 ? "Elige las categorías que quieras limpiar" : "\(model.selectedFiles) archivos seleccionados")
                     : "Revisa apps/procesos: " + model.blockedApplications.joined(separator: ", "))
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                if model.selectedBytes > 0 {
                    Text(DisplaySize.bytes(model.selectedBytes)).font(.system(size: 25, weight: .medium, design: .serif))
                }
            }
            Spacer()
            Text("Espacio estimado. APFS y las apps\npueden alterar el espacio recuperado.")
                .font(.system(size: 10)).foregroundStyle(Palette.muted).multilineTextAlignment(.trailing)
            Button { model.confirmCleanup() } label: {
                Label("Limpiar selección", systemImage: "sparkles")
            }
            .buttonStyle(ActionButtonStyle()).disabled(!model.canClean)
        }
        .padding(.horizontal, 30).padding(.vertical, 19)
        .background(.white.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func resultBanner(_ result: CleanupResult) -> some View {
        HStack(spacing: 16) {
            Image(systemName: result.cancelled ? "pause.circle" : "checkmark.circle")
                .font(.system(size: 28, weight: .light))
            VStack(alignment: .leading, spacing: 5) {
                Text(result.cancelled ? "Limpieza detenida" : "Limpieza completada")
                    .font(.system(size: 16, weight: .medium, design: .serif))
                Text("\(result.removedCount) archivos eliminados · \(DisplaySize.bytes(result.removedBytes)) estimados · \(result.skippedCount) omitidos")
                    .font(.system(size: 11))
                if let before = result.diskBefore, let after = result.diskAfter {
                    Text("Libre en disco del usuario: \(DisplaySize.gigabytes(before.free)) a \(DisplaySize.gigabytes(after.free)) (\(DisplaySize.delta(after.free - before.free))). La variacion puede incluir otras apps y APFS.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
            }
            Spacer()
        }
        .padding(18).foregroundStyle(Palette.green)
        .background(Palette.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var memory: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    eyebrow("MEMORIA, A SIMPLE VISTA")
                    Text("Espacio para pensar.").font(.system(size: 36, weight: .regular, design: .serif))
                    Text("Lectura del sistema cada 5 segundos.").font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if let ram = model.memory {
                    HStack(spacing: 35) {
                        ZStack {
                            Circle().stroke(Palette.green.opacity(0.10), lineWidth: 13)
                            Circle().trim(from: 0, to: ram.freeFraction)
                                .stroke(Palette.green, style: StrokeStyle(lineWidth: 13, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            VStack(spacing: 5) {
                                Text("\(Int(ram.freeFraction * 100))%")
                                    .font(.system(size: 40, weight: .regular, design: .serif))
                                Text("LIBRE").font(.system(size: 10, weight: .medium)).tracking(2)
                            }
                        }.frame(width: 172, height: 172).padding(15)
                        VStack(alignment: .leading, spacing: 16) {
                            metric("RAM libre", DisplaySize.bytes(ram.free))
                            metric("Memoria fisica", DisplaySize.bytes(ram.total))
                            metric("Memoria purgable", DisplaySize.bytes(ram.purgeable))
                            metric("Memoria comprimida", DisplaySize.bytes(ram.compressed))
                            metric("Respaldada por archivos", DisplaySize.bytes(ram.fileBacked))
                        }.frame(maxWidth: .infinity)
                    }
                    .padding(26).background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                }
                if let error = model.memoryError { notice(error) }
                VStack(alignment: .leading, spacing: 14) {
                    Text("Liberar cache de RAM").font(.system(size: 23, weight: .regular, design: .serif))
                    Text("macOS recupera memoria automaticamente. La memoria purgable es una referencia, no una promesa de RAM recuperable. Estos contadores no se suman.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button { model.showMemoryConfirmation = true } label: {
                            Label(model.purging ? "Esperando a macOS..." : "Liberar RAM...", systemImage: "memorychip")
                        }.buttonStyle(ActionButtonStyle()).disabled(model.purging || model.busy)
                        if model.purging { ProgressView().controlSize(.small) }
                        Spacer()
                        Button("Actualizar") { model.refreshSystemMetrics() }.disabled(model.purging)
                    }
                }.padding(24).background(Palette.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                if let result = model.memoryResult {
                    VStack(alignment: .leading, spacing: 15) {
                        Text("Ultima operacion").font(.system(size: 22, weight: .regular, design: .serif))
                        Text(result.message).font(.system(size: 12))
                            .foregroundStyle(result.succeeded ? Palette.green : Palette.accent).textSelection(.enabled)
                        metric("Libre antes", result.before.map { DisplaySize.bytes($0.free) } ?? "No disponible")
                        metric("Libre despues", result.after.map { DisplaySize.bytes($0.free) } ?? "No disponible")
                        if let before = result.before, let after = result.after {
                            metric("Cambio observado", DisplaySize.delta(after.free - before.free))
                        }
                        Text("La actividad de otras aplicaciones tambien influye en la diferencia.")
                            .font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }.padding(24).background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
                }
            }.padding(30)
        }
    }

    private var diskAccessButton: some View {
        Button { model.showDiskAccessGuide = true } label: {
            Label("Acceso al disco", systemImage: "lock.shield")
        }
        .buttonStyle(.plain).foregroundStyle(Palette.green).fontWeight(.semibold)
        .disabled(model.busy || model.purging)
    }

    private var activity: some View {
        let issues = model.scanIssues
        let groups = Dictionary(grouping: issues, by: \.kind)
        return VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    eyebrow("CADA PASO, A LA VISTA")
                    Text("Lo que ha pasado.").font(.system(size: 36, weight: .regular, design: .serif))
                    Text(issues.isEmpty ? "Actividad de esta sesión." : "\(issues.count) incidencias de análisis. Despliega cada grupo para ver las rutas.")
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                Spacer()
                diskAccessButton.font(.system(size: 13))
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ScanIssue.Kind.allCases, id: \.self) { kind in
                        if let entries = groups[kind] {
                            issueHeader(kind, count: entries.count)
                            if expandedIssues.contains(kind) {
                                ForEach(entries) { issue in
                                    logRow(issue.message, issue.path, symbol: "folder")
                                }
                            }
                        }
                    }
                    ForEach(model.activity) { item in
                        logRow(item.title, item.date.formatted(date: .omitted, time: .standard) + " · " + item.detail,
                               symbol: "clock")
                    }
                    if model.activity.isEmpty && issues.isEmpty {
                        Text("Las operaciones aparecerán aquí.").font(.system(size: 13))
                            .foregroundStyle(Palette.muted).padding(24)
                    }
                }
            }
            .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        }.padding(30)
    }

    private func issueHeader(_ kind: ScanIssue.Kind, count: Int) -> some View {
        let expanded = expandedIssues.contains(kind)
        return Button {
            if expanded { expandedIssues.remove(kind) } else { expandedIssues.insert(kind) }
        } label: {
            logRow(kind.title + " · \(count)", kind.guidance, symbol: expanded ? "chevron.down" : "chevron.right")
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "Expandido" : "Contraído")
    }

    private func logRow(_ title: String, _ detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol).foregroundStyle(Palette.green)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(Palette.muted).textSelection(.enabled)
            }
            Spacer()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
    private func diskMetric(_ title: String, bytes: Int64) -> some View {
        HStack {
            Text(title).foregroundStyle(.white.opacity(0.55))
            Spacer(minLength: 4)
            Text(DisplaySize.gigabytes(bytes)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
        }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
    }
    private func metric(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12)).foregroundStyle(Palette.muted)
            Spacer()
            Text(value).font(.system(size: 17, weight: .medium, design: .serif)).monospacedDigit()
        }
    }
    private func eyebrow(_ text: String) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).tracking(2).foregroundStyle(Palette.green)
    }
    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "info.circle").font(.system(size: 11)).foregroundStyle(Palette.accent)
    }
}

struct ActionButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 18).padding(.vertical, 13)
            .foregroundStyle(primary ? .white : Palette.green)
            .background(primary ? Palette.green : Palette.green.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 9))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
