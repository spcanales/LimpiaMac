import SwiftUI
import LimpiaMacCore

struct ScanOptionsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Alcance del próximo análisis").font(.system(size: 20, design: .serif))
            Label("Cachés, registros y temporales de tu cuenta", systemImage: "checkmark")
            Toggle("Buscar también archivos para revisar", isOn: $model.includePersonalFiles)
                .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 12) {
                Text("Tu carpeta personal, tus archivos en Compartido y tus carpetas en la raíz del disco. Se omiten bibliotecas, carpetas ocultas y archivos solo en la nube.")
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Archivos grandes desde", selection: $model.reviewOptions.largeFileMB) {
                    ForEach([50, 100, 500, 1024], id: \.self) { size in
                        Text(size == 1024 ? "1 GB" : "\(size) MB").tag(size)
                    }
                }
                Text("También se revisan instaladores, comprimidos y descargas desde 1 MB con más de 30 días sin modificar.")
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Button("Añadir discos o carpetas locales…") { model.chooseReviewRoots() }
                if !model.reviewOptions.additionalRoots.isEmpty {
                    ScrollView {
                        ForEach(model.reviewOptions.additionalRoots, id: \.path) { url in
                            HStack {
                                Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path)
                                Spacer()
                                Button { model.reviewOptions.additionalRoots.removeAll { $0 == url } } label: {
                                    Image(systemName: "xmark.circle")
                                }.buttonStyle(.plain).accessibilityLabel("Quitar " + url.lastPathComponent)
                            }
                        }
                    }.frame(height: 72)
                }
            }.disabled(!model.includePersonalFiles).foregroundStyle(Palette.muted)
            HStack {
                Spacer()
                Button("Listo") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12)).frame(width: 335).padding(20)
    }
}

struct SpaceReviewView: View {
    @ObservedObject var model: AppModel
    let review: SpaceReview
    @State private var filter: ReviewKind?
    @State private var query = ""

    private var visible: [ReviewFile] {
        review.files.filter {
            (filter == nil || filter == $0.kind) && (query.isEmpty || $0.id.localizedStandardContains(query))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(review.reviewed) revisados").font(.system(size: 12, weight: .medium))
                Spacer()
                if !review.files.isEmpty {
                    TextField("Nombre o ruta", text: $query).frame(maxWidth: 190)
                    Picker("Tipo", selection: $filter) {
                        Text("Todos los tipos").tag(nil as ReviewKind?)
                        ForEach(ReviewKind.allCases.filter { kind in review.files.contains { $0.kind == kind } }, id: \.self) {
                            Text($0.rawValue).tag(Optional($0))
                        }
                    }.labelsHidden().frame(width: 205)
                }
            }
            if review.cancelled {
                Label("Revisión incompleta. Vuelve a analizar para poder mover archivos.", systemImage: "pause.circle")
                    .foregroundStyle(Palette.accent)
            }
            let rows = visible
            if rows.isEmpty {
                Text(review.files.isEmpty ? "Sin archivos que cumplan los criterios en las rutas revisadas." : "Sin coincidencias para este filtro.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Palette.muted)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { file in
                            HStack(spacing: 12) {
                                Toggle(file.url.lastPathComponent, isOn: Binding(
                                    get: { model.reviewSelection.contains(file.id) },
                                    set: { marked in
                                        if marked { model.reviewSelection.insert(file.id) }
                                        else { model.reviewSelection.remove(file.id) }
                                    }))
                                    .labelsHidden().toggleStyle(.checkbox).disabled(review.cancelled || model.busy)
                                Image(systemName: file.kind.symbol).font(.system(size: 17))
                                    .foregroundStyle(Palette.green).frame(width: 22)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(file.url.lastPathComponent).fontWeight(.medium)
                                    Text(file.url.deletingLastPathComponent().path)
                                    Text(file.kind.rawValue + " · " + file.modified.formatted(date: .abbreviated, time: .omitted))
                                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                                }.lineLimit(1).truncationMode(.middle).help(file.id)
                                Spacer()
                                Text(DisplaySize.bytes(file.bytes)).monospacedDigit().fontWeight(.medium)
                                Button { model.reveal(file.url) } label: { Image(systemName: "folder") }
                                    .buttonStyle(.plain).help("Mostrar en Finder").accessibilityLabel("Mostrar en Finder")
                            }
                            .padding(12)
                            .background(model.reviewSelection.contains(file.id) ? Palette.green.opacity(0.08) : .clear)
                            Divider()
                        }
                    }
                }
                .background(Palette.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            }
            if !review.issues.isEmpty {
                Button("\(review.issues.count) incidencias. Ver en Actividad") { model.section = .activity }
                    .buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if model.reviewSelection.isEmpty {
                        Text("Revisa cada archivo antes de marcarlo.").fontWeight(.medium)
                    } else {
                        Text("\(model.reviewSelection.count) marcados · \(DisplaySize.bytes(model.reviewSelectedBytes))")
                            .fontWeight(.medium)
                    }
                    Text("El espacio se libera al vaciar la Papelera.").foregroundStyle(Palette.muted)
                }
                Spacer()
                if !model.reviewSelection.isEmpty {
                    Button("Desmarcar todos") { model.reviewSelection = [] }.buttonStyle(.plain)
                }
                Button { model.showReviewConfirmation = true } label: {
                    Label("Revisar selección…", systemImage: "trash")
                }.buttonStyle(ActionButtonStyle()).disabled(!model.canTrashReview)
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 30).padding(.bottom, 20)
        .sheet(isPresented: $model.showReviewConfirmation) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Mover a la Papelera").font(.system(size: 25, design: .serif))
                Text("\(model.reviewSelection.count) archivos · \(DisplaySize.bytes(model.reviewSelectedBytes))")
                Text("Incluye los marcados en todos los filtros. Los cambios en carpetas sincronizadas pueden afectar a otros dispositivos.")
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                List(model.reviewSelectedFiles) { file in
                    Text(file.id).font(.system(size: 12)).textSelection(.enabled).padding(.vertical, 3)
                }
                HStack {
                    Spacer()
                    Button("Cancelar") { model.showReviewConfirmation = false }.keyboardShortcut(.cancelAction)
                    Button("Mover a la Papelera", role: .destructive) {
                        model.showReviewConfirmation = false
                        model.trashReview()
                    }.disabled(!model.canTrashReview)
                }
            }
            .padding(24).frame(width: 560, height: 410)
        }
    }
}
