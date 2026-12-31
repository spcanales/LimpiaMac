import SwiftUI
import LimpiaMacCore

struct DiskAccessGuide: View {
    @ObservedObject var model: AppModel
    let firstLaunch: Bool
    let finish: () -> Void
    @State private var settingsUnavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Palette.green)
                    .frame(width: 54, height: 54)
                    .background(Palette.green.opacity(0.08), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("PERMISO OPCIONAL").font(.system(size: 9, weight: .semibold))
                        .tracking(2).foregroundStyle(Palette.green)
                    Text("Acceso total al disco").font(.system(size: 28, design: .serif))
                }
            }
            Text("LimpiaMac funciona sin este permiso. Activarlo permite revisar más cachés protegidas, pero también da acceso a datos privados, como correos y mensajes. Ninguna limpieza se ejecuta sin tu confirmación.")
                .lineSpacing(3)
            VStack(alignment: .leading, spacing: 12) {
                step(1, "En Ajustes del Sistema, ve a Privacidad y seguridad y abre Acceso total al disco.")
                step(2, "Activa LimpiaMac. Si no aparece, pulsa + y elige esta copia de la app.")
                Button { model.reveal(Bundle.main.bundleURL) } label: {
                    Label("Mostrar LimpiaMac en Finder", systemImage: "folder")
                }
                .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Palette.green).padding(.leading, 34)
                step(3, "Si cambias el permiso, cierra y vuelve a abrir LimpiaMac. Repite el análisis para actualizar los resultados.")
            }
            .padding(18).background(Palette.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
            if settingsUnavailable {
                Text("No se pudieron abrir los ajustes. Sigue los pasos desde el menú Apple.")
                    .foregroundStyle(Palette.accent)
            } else {
                Text("Puedes volver a esta guía en Actividad › Acceso al disco.")
                    .foregroundStyle(Palette.muted)
            }
            HStack {
                Button(firstLaunch ? "Ahora no" : "Cerrar", action: finish)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(ActionButtonStyle(primary: false))
                Spacer()
                Button {
                    if model.openPrivacySettings() { finish() }
                    else { settingsUnavailable = true }
                } label: {
                    Label("Abrir Ajustes", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(ActionButtonStyle())
            }
        }
        .font(.system(size: 13)).foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .padding(28).frame(width: 490).background(Palette.paper)
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(index)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.green)
                .frame(width: 22, height: 22).background(Palette.green.opacity(0.1), in: Circle())
            Text(text).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension ScanIssue.Kind {
    var title: String {
        switch self {
        case .systemRestriction: return "Restricciones de macOS"
        case .filePermission: return "Permisos de archivos y carpetas"
        case .other: return "Otras incidencias"
        }
    }

    var guidance: String {
        switch self {
        case .systemRestriction:
            return "El acceso total al disco puede ayudar en algunas rutas. Otras protecciones de macOS seguirán vigentes."
        case .filePermission:
            return "Tu cuenta no pudo leer estas rutas. El acceso total al disco no sustituye los permisos de cada archivo."
        case .other:
            return "Revisa el motivo de cada incidencia. Si una ruta cambió, vuelve a analizar."
        }
    }
}
