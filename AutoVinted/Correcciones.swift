import Foundation
import SwiftUI

/// Lo que cambias a mano respecto a lo que propuso la app. Se guarda solo en este iPhone: sirve para saber qué falla
/// de verdad. No lleva fotos, cuentas ni textos de tus anuncios salvo el valor del campo corregido.
struct Correccion: Codable, Hashable {
    let campo: String
    let propuesto: String
    let tuyo: String
}

struct PrendaRevisada: Codable {
    let fecha: Date
    let correcciones: [Correccion]
}

enum Correcciones {
    private static let clave = "correcciones"
    static let campos = ["Tipo", "Marca", "Modelo", "Talla", "Talla de la etiqueta", "Color", "Precio", "Título", "Giro de fotos"]

    static func todas() -> [PrendaRevisada] {
        guard let d = UserDefaults.standard.data(forKey: clave) else { return [] }
        return (try? JSONDecoder().decode([PrendaRevisada].self, from: d)) ?? []
    }

    /// Se llama al añadir la prenda a la cola: compara la propuesta con la ficha final.
    static func anotar(propuesto: [String: String], tuyo: [String: String]) {
        guard !propuesto.isEmpty else { return }  // ficha rellenada a mano, sin análisis: no hay nada que comparar
        let cambios = campos.compactMap { c -> Correccion? in
            let a = (propuesto[c] ?? "").trimmingCharacters(in: .whitespaces)
            let b = (tuyo[c] ?? "").trimmingCharacters(in: .whitespaces)
            return a.lowercased() == b.lowercased() ? nil : Correccion(campo: c, propuesto: a, tuyo: b)
        }
        let lista = Array((todas() + [PrendaRevisada(fecha: Date(), correcciones: cambios)]).suffix(500))
        if let d = try? JSONEncoder().encode(lista) { UserDefaults.standard.set(d, forKey: clave) }
    }

    static func borrar() { UserDefaults.standard.removeObject(forKey: clave) }

    static func resumen(_ lista: [PrendaRevisada]) -> [(campo: String, veces: Int, ejemplos: [Correccion])] {
        campos.compactMap { c in
            let e = lista.flatMap(\.correcciones).filter { $0.campo == c }
            return e.isEmpty ? nil : (campo: c, veces: e.count, ejemplos: Array(e.suffix(5).reversed()))
        }
        .sorted { $0.veces > $1.veces }
    }

    static func texto(_ lista: [PrendaRevisada]) -> String {
        let l = resumen(lista).map { r in
            "\(r.campo): \(r.veces) de \(lista.count)\n" + r.ejemplos.map { "  \(valor($0.propuesto)) → \(valor($0.tuyo))" }.joined(separator: "\n")
        }
        return (["AutoVinted: \(lista.count) prendas revisadas"] + l).joined(separator: "\n")
    }

    static func valor(_ s: String) -> String { s.isEmpty ? "(vacío)" : s }
}

struct SeccionCorrecciones: View {
    @State private var lista: [PrendaRevisada] = []
    @State private var confirmar = false

    var body: some View {
        Section {
            if lista.isEmpty {
                Text("Aún no hay prendas. Se apunta al añadir cada una a la cola.").foregroundStyle(.secondary)
            } else {
                let bien = lista.filter { $0.correcciones.isEmpty }.count
                Text("\(bien) de \(lista.count) prendas sin tocar nada")
                ForEach(Correcciones.resumen(lista), id: \.campo) { r in
                    DisclosureGroup("\(r.campo): \(r.veces) de \(lista.count)") {
                        ForEach(Array(r.ejemplos.enumerated()), id: \.offset) { _, e in
                            Text("\(Correcciones.valor(e.propuesto)) → \(Correcciones.valor(e.tuyo))").font(.footnote)
                        }
                    }
                }
                ShareLink("Compartir el resumen", item: Correcciones.texto(lista))
                Button("Borrar el registro", role: .destructive) { confirmar = true }
                    .confirmationDialog("¿Borrar el registro de correcciones?", isPresented: $confirmar, titleVisibility: .visible) {
                        Button("Borrar", role: .destructive) { Correcciones.borrar(); lista = [] }
                        Button("Cancelar", role: .cancel) {}
                    }
            }
        } header: {
            Text("Lo que corriges en la app")
        } footer: {
            Text("Se guarda solo en este iPhone.")
        }
        .onAppear { lista = Correcciones.todas() }
    }
}
