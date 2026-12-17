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
    var datos: DatosPrenda?  // para proponer otras prendas y títulos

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
    var nota = ""
    var ocupada = false
}

/// Lo que vio la app en la prenda: con esto salen los títulos de la academia de cualquier otro tipo.
struct DatosPrenda: Codable {
    var tipo = "", corte = "", marca = "", modelo = "", tallas = "", color = ""
    var opciones: [String] = []  // los tipos entre los que dudaba, del más al menos probable

    init?(_ m: [String: Any]) {
        guard let o = m["opciones"] as? [String] else { return nil }
        func t(_ k: String) -> String { m[k] as? String ?? "" }
        tipo = t("tipo"); corte = t("corte"); marca = t("marca"); modelo = t("modelo"); tallas = t("tallas"); color = t("color")
        opciones = o
    }

    func variante(_ tipo: String, corte: String = "") -> Variante {
        let vaquero = tipo.hasPrefix("Vaqueros")
        let c = !vaquero ? "" : !corte.isEmpty ? corte : tipo == "Vaqueros anchos" ? "Baggy" : "Slim"
        return Variante(nombre: vaquero ? "Vaqueros \(c)" : tipo, categoria: Catalogo.actual.tipos.first { $0.nombre == tipo }?.categoria ?? [],
                        titulos: Titulos.variantes(tipo: tipo, marca: marca, modelo: modelo, talla: tallas, colores: [color], corte: vaquero ? c : nil))
    }

    var puesta: Variante { variante(tipo, corte: corte) }

    /// Las otras prendas que podría ser. En vaqueros, primero los otros cortes.
    var otras: [Variante] {
        var r: [Variante] = []
        if tipo.hasPrefix("Vaqueros") {
            r = ["Baggy", "Slim", "Skinny"].filter { $0 != corte }.map { variante($0 == "Baggy" ? "Vaqueros anchos" : "Vaqueros rectos", corte: $0) }
        }
        r += opciones.filter { $0 != tipo && !(tipo.hasPrefix("Vaqueros") && $0.hasPrefix("Vaqueros")) }.map { variante($0) }
        return r
    }
}

struct Variante: Identifiable {
    var id: String { nombre }
    let nombre: String
    let categoria: [String]
    let titulos: [String]
}

/// Las otras prendas que podría ser, con sus títulos ganadores: tocas uno y se cambia en el borrador.
struct PantallaOtraPrenda: View {
    @EnvironmentObject var m: Modelo
    @Environment(\.dismiss) private var cerrar
    let p: PorPublicar
    let d: DatosPrenda
    let verVinted: () -> Void
    @State private var elegida = ""

    var body: some View {
        NavigationStack {
            List {
                if let im = UIImage(data: p.portada) {
                    Image(uiImage: im).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 220).listRowBackground(Color.clear)
                }
                seccion(d.puesta, "Lo que ha puesto la app")
                ForEach(d.otras) { seccion($0, "¿O es esto?") }
                Section("¿Es otra cosa?") {
                    Picker("Elegir prenda", selection: $elegida) {
                        Text("—").tag("")
                        ForEach(Catalogo.actual.tipos) { Text($0.nombre).tag($0.nombre) }
                    }
                }
                if !elegida.isEmpty { seccion(d.variante(elegida), "Elegida por ti") }
            }
            .navigationTitle("Cambiar la prenda").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { cerrar() } } }
        }
    }

    private func seccion(_ v: Variante, _ arriba: String) -> some View {
        Section {
            ForEach(v.titulos, id: \.self) { t in
                Button {
                    if m.cambiarPrenda(p, v, t) { cerrar(); verVinted() }
                } label: {
                    HStack {
                        Text(t).font(.callout).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Image(systemName: t == p.titulo ? "checkmark.circle.fill" : "arrow.right.circle").foregroundStyle(t == p.titulo ? Color.green : Color.accentColor)
                    }
                }
                .disabled(t == p.titulo)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text(arriba)
                Text(v.nombre).font(.headline).foregroundStyle(.primary)
                Text(v.categoria.dropFirst(2).joined(separator: " › ")).font(.caption)
            }
            .textCase(nil)
        }
    }
}

struct SeccionPorPublicar: View {
    @EnvironmentObject var m: Modelo
    let verVinted: () -> Void
    @Binding var cambiando: PorPublicar?

    var body: some View {
        if !m.porPublicar.isEmpty {
            Section {
                ForEach(m.porPublicar) { p in
                    VStack(alignment: .leading, spacing: 8) {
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
                    if let d = p.datos {
                        Button { cambiando = p } label: {
                            Label(d.otras.isEmpty ? "Cambiar prenda o título" : "¿O es " + d.otras.prefix(2).map(\.nombre).joined(separator: " / ") + "?", systemImage: "arrow.triangle.2.circlepath")
                                .font(.footnote)
                        }
                        .buttonStyle(.bordered)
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
