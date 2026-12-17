import Foundation

/// Lo que la app aprende de los cambios que haces en Vinted: guarda lo que puso en cada borrador, después lo vuelve a leer
/// y usa las diferencias en las prendas siguientes. Todo se queda en este iPhone.
/// Las reglas se prueban al compilar (ios/comprobar/aprender).
struct FichaVinted: Codable, Equatable {
    var titulo = "", categoria = "", marca = "", talla = "", color = ""
    var precio = 0.0
    var fotos = 0

    init() {}

    /// Lo que lee relleno.js del formulario («leer»).
    init(_ d: [String: Any]) {
        func t(_ k: String) -> String { (d[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        titulo = t("titulo"); categoria = t("categoria"); color = t("color")
        marca = ["no se indica la marca", "sin marca"].contains(t("marca").lowercased()) ? "" : t("marca")
        talla = (t("talla").components(separatedBy: " |").first ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        let n = t("precio").filter { $0.isNumber || $0 == "," }.replacingOccurrences(of: ",", with: ".")
        precio = Double(n) ?? 0
        fotos = d["fotos"] as? Int ?? 0
    }

    /// La página ha cargado de verdad y es un anuncio tuyo.
    var completa: Bool { !titulo.isEmpty && !categoria.isEmpty && fotos > 0 }
}

struct Registro: Codable {
    let id: String        // número del anuncio en Vinted
    let cuenta: UUID
    var fecha = Date()
    var tipo = "", corte = "", etiqueta = "", clase = ""  // clase: «W» pantalones, «L» el resto
    var vector: [Float] = []
    var puesto: FichaVinted
    var ahora: FichaVinted?
    var tipoAhora: String?
    var mirada: Date?
    var fallidas = 0

    struct Cambio: Hashable { let campo, antes, despues: String }

    var cambios: [Cambio] {
        guard let n = ahora else { return [] }
        let p = puesto
        var c: [Cambio] = []
        func mira(_ campo: String, _ a: String, _ b: String) { if a.lowercased() != b.lowercased() { c.append(Cambio(campo: campo, antes: a, despues: b)) } }
        mira("Tipo", p.categoria, n.categoria)
        mira("Marca", p.marca, n.marca)
        mira("Talla", p.talla, n.talla)
        mira("Color", p.color, n.color)
        if abs(p.precio - n.precio) > 0.001 { c.append(Cambio(campo: "Precio", antes: String(format: "%.2f €", p.precio), despues: String(format: "%.2f €", n.precio))) }
        mira("Título", p.titulo, n.titulo)
        if p.fotos != n.fotos { c.append(Cambio(campo: "Fotos", antes: "\(p.fotos)", despues: "\(n.fotos)")) }
        return c
    }
}

/// Qué se deduce de los registros. Regla general: solo cambia lo que propone la app si lo has corregido tú, y lo que has
/// dejado como estaba cuenta como voto a favor de dejarlo igual.
enum Lecciones {
    static let letras: Set<String> = ["XXS", "XS", "S", "M", "L", "XL", "XXL", "XXXL", "4XL", "5XL"]

    private static func masVotado(_ v: [String]) -> (String, Int)? {  // van de antiguo a reciente: a igualdad, el último
        var n: [String: Int] = [:], ultimo: [String: Int] = [:]
        for (i, x) in v.enumerated() { n[x, default: 0] += 1; ultimo[x] = i }
        return n.max { ($0.value, ultimo[$0.key]!) < ($1.value, ultimo[$1.key]!) }.map { ($0.key, $0.value) }
    }

    /// «W32 L30» de esta marca → la letra que le pones tú.
    static func talla(_ rs: [Registro], etiqueta: String, clase: String, marca: String) -> String? {
        let e = etiqueta.uppercased()
        guard !e.isEmpty, !letras.contains(e) else { return nil }
        let mismos = rs.filter { $0.etiqueta.uppercased() == e && $0.clase == clase && letras.contains($0.ahora?.talla ?? "") }
        let deMarca = mismos.filter { !marca.isEmpty && $0.puesto.marca.lowercased() == marca.lowercased() }
        let usa = deMarca.isEmpty ? mismos : deMarca
        guard usa.contains(where: { $0.ahora?.talla != $0.puesto.talla }) else { return nil }
        return masVotado(usa.compactMap { $0.ahora?.talla })?.0
    }

    private static func mediana(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }

    /// Precio en euros enteros (después se le pone el ,95), si has corregido alguno de ese tipo y marca.
    static func precio(_ rs: [Registro], tipo: String, marca: String) -> Int? {
        let con = rs.filter { $0.tipo == tipo && ($0.ahora?.precio ?? 0) > 1 }
        func cambiado(_ r: Registro) -> Bool { abs((r.ahora?.precio ?? 0) - r.puesto.precio) > 0.001 }
        let deMarca = con.filter { ($0.ahora?.marca ?? "").lowercased() == marca.lowercased() }
        if deMarca.contains(where: cambiado) { return Int(mediana(deMarca.suffix(5).compactMap { $0.ahora?.precio }).rounded()) }
        // sin precios tuyos de esta marca: los del tipo, si has corregido varios
        if deMarca.isEmpty, con.filter(cambiado).count >= 3 { return Int(mediana(con.suffix(8).compactMap { $0.ahora?.precio }).rounded()) }
        return nil
    }

    /// Una marca que la app confunde siempre con otra.
    static func marca(_ rs: [Registro], propuesta: String) -> String? {
        guard !propuesta.isEmpty else { return nil }
        let v = rs.filter { $0.ahora != nil && $0.puesto.marca.lowercased() == propuesta.lowercased() }.compactMap { $0.ahora?.marca }
        guard let (m, n) = masVotado(v), n >= 2, n * 2 > v.count, !m.isEmpty, m.lowercased() != propuesta.lowercased() else { return nil }
        return m
    }

    /// Marcas que has escrito tú: a partir de ahí también se buscan en las etiquetas.
    static func marcasNuevas(_ rs: [Registro]) -> [String] {
        var vistas = Set<String>()
        return rs.compactMap { r in
            guard let m = r.ahora?.marca, m.count >= 3, m.lowercased() != r.puesto.marca.lowercased(), vistas.insert(m.lowercased()).inserted else { return nil }
            return m
        }
    }

    /// Color o tipo: si a las prendas más parecidas les cambiaste lo mismo, se cambia también en esta.
    static func parecidas(_ rs: [Registro], propuesto: String, vector: [Float], puesto: (Registro) -> String, ahora: (Registro) -> String?) -> String? {
        guard !vector.isEmpty else { return nil }
        let cerca = rs.compactMap { r -> (Float, String)? in
            guard puesto(r) == propuesto, r.vector.count == vector.count, let a = ahora(r), !a.isEmpty else { return nil }
            var s: Float = 0
            for i in vector.indices { s += vector[i] * r.vector[i] }
            return s >= 0.85 ? (s, a) : nil
        }
        .sorted { $0.0 > $1.0 }.prefix(5).map { $0.1 }
        guard let (v, n) = masVotado(cerca.reversed()), v != propuesto, n >= 2, n * 2 > cerca.count else { return nil }
        return v
    }

    /// Tipo que corresponde a la categoría nueva; nil si no está claro cuál es.
    static func tipo(categoria: String, antes: String, tipos: [(nombre: String, hoja: String)]) -> String? {
        let t = tipos.filter { $0.hoja.lowercased() == categoria.lowercased() }.map(\.nombre)
        if t.contains(antes) { return antes }
        if antes.hasPrefix("Vaqueros"), let v = t.first(where: { $0.hasPrefix("Vaqueros") }) { return v }
        return t.count == 1 ? t[0] : nil
    }
}

/// Los registros guardados. Se leen también desde el análisis, que va en otro hilo.
enum Aprendido {
    private static let cerrojo = NSLock()
    private static var cargados: [Registro]?
    private static var archivo: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("aprendido.json")
    }

    static var registros: [Registro] {
        cerrojo.lock()
        defer { cerrojo.unlock() }
        return leer()
    }

    private static func leer() -> [Registro] {
        if let c = cargados { return c }
        let l = (try? Data(contentsOf: archivo)).flatMap { try? JSONDecoder().decode([Registro].self, from: $0) } ?? []
        cargados = l
        return l
    }

    private static func cambiar(_ f: (inout [Registro]) -> Void) {
        cerrojo.lock()
        defer { cerrojo.unlock() }
        var l = leer()
        f(&l)
        l = Array(l.suffix(400))
        cargados = l
        try? FileManager.default.createDirectory(at: archivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: archivo, options: .atomic) }
    }

    static func guardar(_ r: Registro) {
        guard r.puesto.completa else { return }
        cambiar { l in
            l.removeAll { $0.id == r.id }
            l.append(r)
        }
    }

    /// Lo que pone ahora ese anuncio. Si no se ha podido leer entero, no cuenta.
    static func mirar(_ id: String, _ f: FichaVinted, tipo: String?) {
        cambiar { l in
            guard let i = l.firstIndex(where: { $0.id == id }) else { return }
            l[i].mirada = Date()
            if f.completa {
                l[i].ahora = f
                l[i].tipoAhora = tipo
                l[i].fallidas = 0
            } else {
                l[i].fallidas += 1  // borrado o vendido: a la tercera se deja de mirar
            }
        }
    }

    static func porMirar(todos: Bool) -> [Registro] {
        let h = Date()
        return registros.filter { r in
            guard r.fallidas < 3, h.timeIntervalSince(r.fecha) < 14 * 86400 else { return false }
            if todos { return true }
            return h.timeIntervalSince(r.mirada ?? r.fecha) > (r.mirada == nil ? 3600 : 12 * 3600)
        }
    }

    static func borrar() { cambiar { $0 = [] } }
}
