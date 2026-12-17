import SwiftUI

/// Borradores ya subidos que te falta revisar y publicar. Se abren en la web de Vinted porque la app oficial da
/// «Error cargando la foto» al publicar los que se crean desde la web (comprobado el 17-12-2026). Publicas tú.
struct PorPublicar: Codable, Identifiable {
    let id: String  // número del anuncio
    let cuenta: UUID
    let titulo: String
    let talla: String
    let avisos: [String]
    let portada: Data
    var fecha = Date()
    var abierto = false

    private static var archivo: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("porpublicar.json")
    }

    static func cargar() -> [PorPublicar] {
        (try? Data(contentsOf: archivo)).flatMap { try? JSONDecoder().decode([PorPublicar].self, from: $0) } ?? []
    }

    static func guardar(_ l: [PorPublicar]) {
        try? FileManager.default.createDirectory(at: archivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: archivo, options: .atomic) }
    }
}

/// Página aparte para revisar un borrador: no molesta a la que sube las prendas.
struct Revision {
    let cuenta: Cuenta
    let navegador: Navegador
}

struct SeccionPorPublicar: View {
    @EnvironmentObject var m: Modelo
    let verVinted: () -> Void

    var body: some View {
        if !m.porPublicar.isEmpty {
            Section {
                ForEach(m.porPublicar) { p in
                    HStack(spacing: 10) {
                        Button {
                            if m.abrirBorrador(p) { verVinted() }
                        } label: {
                            HStack(spacing: 10) {
                                if let im = UIImage(data: p.portada) {
                                    Image(uiImage: im).resizable().scaledToFill()
                                        .frame(width: 44, height: 58).clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.titulo).font(.footnote).lineLimit(2).foregroundStyle(.primary)
                                    Text([m.cuentas.first { $0.id == p.cuenta }?.nombre ?? "", p.talla.isEmpty ? "" : "talla \(p.talla)",
                                          p.abierto ? "ya abierto" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                    if !p.avisos.isEmpty {
                                        Text("Mira: " + p.avisos.joined(separator: ", ")).font(.caption).foregroundStyle(.orange)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if p.abierto {
                            Button("Hecho") { m.quitarPorPublicar(p.id) }.buttonStyle(.bordered).font(.footnote)
                        }
                    }
                    .swipeActions { Button("Quitar", role: .destructive) { m.quitarPorPublicar(p.id) } }
                }
            } header: {
                Text("Por publicar (\(m.porPublicar.count))")
            } footer: {
                Text("Toca una prenda para abrir su borrador, revisarlo y pulsar «Subir» tú. Publícalo desde aquí: en la app de Vinted puede dar error de fotos. «Hecho» solo la quita de esta lista.")
            }
        }
    }
}
