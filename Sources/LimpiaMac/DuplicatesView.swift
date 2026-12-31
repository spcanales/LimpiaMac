import SwiftUI
import LimpiaMacCore

struct DuplicatesView: View {
    @ObservedObject var model: AppModel
    @State private var previewFileID: String?
    private var locked: Bool { model.busy || model.purging }
    private var previewFile: DuplicateFile? { model.duplicateDetail?.previewFile(preferredID: previewFileID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading
            scope
            if model.busy {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.progress.label).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: model.progress.fraction)
                }
            }
            if let result = model.duplicateTrashResult {
                Label("\(result.movedCount) archivos en la Papelera. \(result.issues.count) incidencias en Actividad. El espacio se libera al vaciarla.",
                      systemImage: "trash")
                    .font(.system(size: 12)).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if let scan = model.duplicateScan {
                results(scan)
            } else {
                VStack(spacing: 13) {
                    Image(systemName: "doc.on.doc").font(.system(size: 40, weight: .ultraLight))
                    Text(model.busy ? "Comprobando el contenido..." : "Iguales por dentro, aunque cambie el nombre.")
                        .font(.system(size: 22, design: .serif))
                    Text("Primero el tamano. Despues SHA-256 del archivo completo.\nSin fotos parecidas ni coincidencias solo por nombre.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            footer
        }
        .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 20)
        .onChange(of: model.duplicateDetailID) { _ in previewFileID = nil }
        .alert("Mover duplicados a la Papelera", isPresented: $model.showDuplicatesConfirmation) {
            Button("Cancelar", role: .cancel) {}
            Button("Mover a la Papelera", role: .destructive) { model.trashDuplicates() }
        } message: {
            Text("Copias a mover: \(model.duplicateSelectedFiles.count), aproximadamente \(DisplaySize.bytes(model.duplicateSelectedBytes)). Se verificara otra vez el contenido y se conservara al menos una copia por grupo. Revisa las rutas: otras apps pueden necesitar una copia concreta. Cierra los archivos en uso. La Papelera NO se vaciara; el espacio se libera al vaciarla manualmente.")
        }
    }

    private var heading: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("MISMO CONTENIDO. MENOS COPIAS.")
                    .font(.system(size: 9, weight: .semibold)).tracking(2).foregroundStyle(Palette.green)
                Text("Una copia basta.").font(.system(size: 34, design: .serif))
                Text("Elige carpetas. Compara. Decide que conservar.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            Spacer()
            if model.busy {
                Button(model.cancelling ? "Deteniendo..." : "Cancelar") { model.cancel() }
                    .buttonStyle(ActionButtonStyle(primary: false)).disabled(model.cancelling)
            } else {
                Button { model.analyzeDuplicates() } label: {
                    Label("Buscar duplicados", systemImage: "magnifyingglass")
                }.buttonStyle(ActionButtonStyle())
                    .disabled(locked || model.duplicateRoots.isEmpty || model.duplicateKinds.isEmpty)
            }
        }
    }

    private var scope: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CARPETAS A REVISAR").font(.system(size: 9, weight: .semibold)).tracking(1.2)
                Spacer()
                Button("Anadir carpetas...") { model.addDuplicateFolders() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
            }
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(model.duplicateRoots, id: \.path) { url in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                            Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path)
                            Spacer()
                            Button { model.removeDuplicateFolder(url) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).accessibilityLabel("Quitar " + url.lastPathComponent)
                        }.font(.system(size: 11))
                    }
                    if model.duplicateRoots.isEmpty {
                        Text("Anade al menos una carpeta.").font(.system(size: 11)).foregroundStyle(Palette.accent)
                    }
                }
            }.frame(height: min(60, CGFloat(max(1, model.duplicateRoots.count)) * 22))
            HStack(spacing: 13) {
                ForEach(DuplicateKind.allCases) { kind in
                    Toggle(kind.rawValue, isOn: Binding(get: { model.duplicateKinds.contains(kind) },
                                                       set: { _ in model.toggleDuplicateKind(kind) }))
                        .toggleStyle(.checkbox).font(.system(size: 11))
                }
            }
            Text("Sin bibliotecas de apps, paquetes, carpetas ocultas, enlaces ni archivos solo en la nube.")
                .font(.system(size: 10)).foregroundStyle(Palette.muted)
        }
        .padding(14).background(Palette.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        .disabled(locked)
    }

    private func results(_ scan: DuplicateScan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(DisplaySize.bytes(scan.recoverableBytes)).font(.system(size: 27, design: .serif))
                Text("potenciales · Grupos: \(scan.groups.count)").font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer()
                Button("Marcar copias extra") { model.markExtraCopies() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                    .disabled(locked || scan.cancelled || scan.groups.isEmpty)
                Button("Desmarcar") { model.duplicateSelection = [] }
                    .buttonStyle(.plain).font(.system(size: 11)).disabled(locked || model.duplicateSelection.isEmpty)
            }
            HStack {
                Text("\(scan.scannedFiles) candidatos · \(scan.hashedFiles) hashes · \(scan.skippedFiles) omitidos")
                Spacer()
                if !scan.issues.isEmpty {
                    Button("\(scan.issues.count) incidencias") { model.section = .activity }.buttonStyle(.plain)
                }
            }.font(.system(size: 10)).foregroundStyle(Palette.muted)
            if scan.cancelled {
                Text("Analisis incompleto. Repite la busqueda antes de mover archivos.")
                    .font(.system(size: 11)).foregroundStyle(Palette.accent)
            }
            if scan.groups.isEmpty {
                Text(scan.cancelled ? "Busqueda detenida." : "No se encontraron duplicados entre los archivos que se pudieron revisar.")
                    .font(.system(size: 15, design: .serif))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(scan.groups) { group in
                                Button { model.duplicateDetailID = group.id } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(group.files.first?.url.lastPathComponent ?? "Grupo")
                                            .font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                        Text("\(group.files.count) copias · \(DisplaySize.bytes(group.recoverableBytes)) extra")
                                            .font(.system(size: 10)).foregroundStyle(Palette.muted)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                    .background(group.id == model.duplicateDetailID ? Palette.green.opacity(0.10) : .clear)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(minWidth: 215, idealWidth: 250, maxWidth: 300)
                    HStack(spacing: 0) {
                        copies.frame(minWidth: 245)
                        if let file = previewFile, !model.isCleaning {
                            Divider()
                            DuplicateMediaPreview(file: file).id(file.id)
                        }
                    }
                }
                .background(Palette.surface.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
            }
        }.frame(maxHeight: .infinity)
    }

    private var copies: some View {
        ScrollView {
            if let group = model.duplicateDetail {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Marca las copias que iran a la Papelera.")
                        .font(.system(size: 11, weight: .medium))
                    Text("Revisa las rutas: otras apps pueden necesitar una copia concreta.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                    Text("SHA-256: " + group.hash).font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                        .help(group.hash).textSelection(.enabled)
                    ForEach(group.files) { file in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Toggle("Mover a la Papelera: " + file.url.lastPathComponent,
                                       isOn: Binding(get: { model.duplicateSelection.contains(file.id) }, set: { _ in
                                           previewFileID = file.id
                                           model.toggleDuplicate(file, in: group)
                                       }))
                                    .labelsHidden().toggleStyle(.checkbox)
                                    .disabled(locked || model.duplicateScan?.cancelled != false
                                              || (!model.duplicateSelection.contains(file.id)
                                                  && group.files.filter { !model.duplicateSelection.contains($0.id) }.count == 1))
                                Button { previewFileID = file.id } label: {
                                    HStack(spacing: 6) {
                                        Text(file.url.lastPathComponent).font(.system(size: 12, weight: .medium))
                                            .lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                        if file.supportsPreview { Image(systemName: "eye").font(.system(size: 11)) }
                                    }.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).disabled(locked || !file.supportsPreview)
                                .accessibilityLabel("Vista previa de " + file.url.lastPathComponent)
                                .help(file.supportsPreview ? "Ver sin marcar para borrar" : "Vista previa disponible para imagenes y videos")
                            }
                            Text(file.url.path).font(.system(size: 10)).foregroundStyle(Palette.muted)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Text(DisplaySize.bytes(file.size) + " · " + file.modified.formatted(date: .abbreviated, time: .omitted))
                                Spacer()
                                Button("Finder") { model.reveal(file.url) }.buttonStyle(.plain)
                            }.font(.system(size: 10)).foregroundStyle(Palette.muted)
                            Text(model.duplicateSelection.contains(file.id) ? "A la Papelera" : "Se conserva")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(model.duplicateSelection.contains(file.id) ? Palette.accent : Palette.green)
                        }
                        .padding(12).background(Palette.paper, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(file.id == previewFile?.id ? Palette.green.opacity(0.45) : .clear, lineWidth: 1))
                    }
                }.padding(14)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Seleccionados: \(model.duplicateSelectedFiles.count) · \(DisplaySize.bytes(model.duplicateSelectedBytes)) estimados")
                    .font(.system(size: 12, weight: .medium))
                Text("Se conserva al menos una copia. Espacio disponible al vaciar la Papelera.")
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Button { model.showDuplicatesConfirmation = true } label: {
                Label("Mover a la Papelera...", systemImage: "trash")
            }.buttonStyle(ActionButtonStyle()).disabled(!model.canTrashDuplicates)
        }.padding(.top, 12).overlay(alignment: .top) { Divider() }
    }
}
