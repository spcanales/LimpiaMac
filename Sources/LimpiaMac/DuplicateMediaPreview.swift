import SwiftUI
import QuickLookUI
import LimpiaMacCore

struct DuplicateMediaPreview: View {
    let file: DuplicateFile
    @State private var previewURL: URL?
    @State private var error: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Label("VISTA PREVIA", systemImage: file.kind == .videos ? "film" : "photo")
                        .font(.system(size: 9, weight: .semibold)).tracking(1)
                        .foregroundStyle(Palette.green)
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(Palette.paper)
                        if let previewURL {
                            InlineQuickLook(url: previewURL)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else if let error {
                            VStack(spacing: 8) {
                                Image(systemName: "eye.slash")
                                Text("No se pudo cargar").font(.system(size: 11))
                            }.foregroundStyle(Palette.muted).help(error)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }.frame(height: max(80, min(150, geometry.size.height - 140)))
                    Text(file.url.lastPathComponent).font(.system(size: 11, weight: .medium))
                        .lineLimit(2).truncationMode(.middle).help(file.url.path)
                    Text(file.kind == .videos ? "Sin reproduccion automatica." : "Selecciona otra copia por su nombre.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Ver no marca archivos para borrar.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
            }
        }
        .frame(width: 192)
        .task(id: file.id) {
            previewURL = nil; error = nil
            let result = await Task.detached(priority: .userInitiated) {
                Result { try DuplicateEngine().validatedPreviewURL(for: file) }
            }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let url): previewURL = url
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}

private struct InlineQuickLook: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.autostarts = false
        view.shouldCloseWithWindow = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        // Unrelated UI updates (such as disk metrics) must not restart an active video.
        if view.previewItem?.previewItemURL != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
