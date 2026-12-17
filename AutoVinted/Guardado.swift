import Foundation
import UIKit

/// Copia en el iPhone de lo que falta por subir: si iOS corta la app o la cierras, al abrirla sigue donde estaba.
/// Se borra en cuanto la prenda está en borradores. Nada sale del móvil.
@MainActor
enum Guardado {
    private struct Nota: Codable {
        var cuenta: Cuenta
        var titulo = ""
        var talla = ""
        var avisos: [String] = []
        var antes: [String]?
        var situacion = "autorizado"  // autorizado, pendiente o error
        var detalle = ""
        var fecha = Date()
        var fotos = 0
        var recortes: [[Double]]?  // de cada foto: x, y, ancho y alto; vacío si va entera
    }

    private static var raiz: URL {
        var u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("porsubir", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
        }
        return u
    }

    private static func carpeta(_ clase: String, _ id: UUID) -> URL {
        let u = raiz.appendingPathComponent("\(clase)-\(id.uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func carpetas(_ clase: String) -> [(id: UUID, dir: URL, nota: Nota)] {
        let todas = (try? FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        return todas.compactMap { u in
            guard u.lastPathComponent.hasPrefix(clase + "-"), let id = UUID(uuidString: String(u.lastPathComponent.dropFirst(clase.count + 1))) else { return nil }
            guard let d = try? Data(contentsOf: u.appendingPathComponent("nota.json")), let n = try? JSONDecoder().decode(Nota.self, from: d) else {
                try? FileManager.default.removeItem(at: u)  // a medio escribir
                return nil
            }
            return (id, u, n)
        }
        .sorted { $0.nota.fecha < $1.nota.fecha }
    }

    private static func escribir(_ n: Nota, _ dir: URL) {
        if let d = try? JSONEncoder().encode(n) { try? d.write(to: dir.appendingPathComponent("nota.json"), options: .atomic) }
    }

    private static func borrar(_ clase: String, _ id: UUID) {
        try? FileManager.default.removeItem(at: raiz.appendingPathComponent("\(clase)-\(id.uuidString)"))
    }

    // MARK: prendas en la cola

    static func guardar(_ e: Encargo) {
        let dir = carpeta("cola", e.id)
        for (i, d) in e.fotos.enumerated() { try? d.write(to: dir.appendingPathComponent(String(format: "%03d.jpg", i))) }
        if let d = try? JSONSerialization.data(withJSONObject: e.ficha) { try? d.write(to: dir.appendingPathComponent("ficha.json")) }
        actualizar(e)  // la nota va la última: sin ella la carpeta no cuenta
    }

    static func actualizar(_ e: Encargo) {
        guard e.estado != .guardado else { return borrar("cola", e.id) }
        let s = e.estado == .pendiente ? "pendiente" : e.estado == .error ? "error" : "autorizado"
        escribir(Nota(cuenta: e.cuenta, titulo: e.titulo, talla: e.talla, avisos: e.avisos, antes: e.antesDePulsar.map { Array($0) },
                      situacion: s, detalle: e.detalle, fecha: e.fecha, fotos: e.fotos.count), carpeta("cola", e.id))
    }

    static func borrarEncargo(_ id: UUID) { borrar("cola", id) }

    static func encargos() -> [Encargo] {
        carpetas("cola").compactMap { id, dir, n in
            let fotos = (0..<n.fotos).compactMap { try? Data(contentsOf: dir.appendingPathComponent(String(format: "%03d.jpg", $0))) }
            guard fotos.count == n.fotos, let p = fotos.first.flatMap({ UIImage(data: $0) }),
                  let d = try? Data(contentsOf: dir.appendingPathComponent("ficha.json")),
                  let f = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            var e = Encargo(cuenta: n.cuenta, ficha: f, fotos: fotos, portada: Modelo.miniatura(p), titulo: n.titulo, talla: n.talla)
            e.id = id
            e.fecha = n.fecha
            e.avisos = n.avisos
            e.antesDePulsar = n.antes.map { Set($0) }
            e.estado = n.situacion == "pendiente" ? .pendiente : n.situacion == "error" ? .error : .autorizado
            e.detalle = e.estado == .autorizado ? "Se retoma" : n.detalle
            return e
        }
    }

    // MARK: prendas aceptadas que aún no se han analizado

    /// Devuelve las fotos apuntando a la copia completa ya guardada (la temporal se borra sola).
    static func guardarPrenda(_ p: EnPreparacion) -> [Foto] {
        guard let c = p.sola else { return p.fotos }
        let dir = carpeta("prenda", p.id)
        var fotos = p.fotos
        for i in fotos.indices {
            let nombre = String(format: "%03d", i)
            try? fotos[i].jpeg.write(to: dir.appendingPathComponent(nombre + ".jpg"))
            let destino = dir.appendingPathComponent(nombre + ".grande")
            if let g = fotos[i].grande, g != destino, (try? FileManager.default.moveItem(at: g, to: destino)) != nil { fotos[i].grande = destino }
        }
        let recortes = fotos.map { f in f.recorte.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] } ?? [] }
        escribir(Nota(cuenta: c, fotos: fotos.count, recortes: recortes), dir)
        return fotos
    }

    static func borrarPrenda(_ id: UUID) { borrar("prenda", id) }

    static func prendas() -> [EnPreparacion] {
        carpetas("prenda").compactMap { id, dir, n in
            let fotos = (0..<n.fotos).compactMap { i -> Foto? in
                let nombre = String(format: "%03d", i)
                guard let d = try? Data(contentsOf: dir.appendingPathComponent(nombre + ".jpg")), var f = Foto(jpeg: d) else { return nil }
                let g = dir.appendingPathComponent(nombre + ".grande")
                if FileManager.default.fileExists(atPath: g.path) { f.grande = g }
                if let r = n.recortes, r.indices.contains(i), r[i].count == 4 {
                    f.recorte = CGRect(x: r[i][0], y: r[i][1], width: r[i][2], height: r[i][3])
                }
                return f
            }
            guard fotos.count == n.fotos, !fotos.isEmpty else { return nil }
            var p = EnPreparacion(items: [], fotos: fotos, detalle: "Se retoma", sola: n.cuenta)
            p.id = id
            return p
        }
    }
}
