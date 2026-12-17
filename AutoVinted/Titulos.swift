import Foundation

/// Reglas del portátil exportadas por generar_catalogo.py (datos.json): tipos, tus plantillas de título,
/// marcas, cortes y precios orientativos.
struct InfoTipo: Decodable {
    let en: String
    let talla: String
    let estilos: [String]
    let corte: [String]
    let marca: String
    let familia: String
}

struct Datos: Decodable {
    let tipos: [String: InfoTipo]
    let plantillas: [String: [String]]
    let propias: [String: [String]]
    let marcasEjemplo: [String]
    let sinComprobar: [String]
    let quitarTipo: [String: [String]]
    let opcionales: [String]
    let coloresEn: [String]
    let marcas: [String]
    let noMarca: [String]
    let corteTitulo: [String: String]
    let corteEs: [String: String]
    let palabrasCorte: [[String]]
    let wEs: [String: Int]
    let precios: [String: [String: [Int]]]
    let reglaPrecio: [String: Int]

    enum CodingKeys: String, CodingKey {
        case tipos, plantillas, propias, opcionales, marcas, precios
        case marcasEjemplo = "marcas_ejemplo", sinComprobar = "sin_comprobar", coloresEn = "colores_en"
        case quitarTipo = "quitar_tipo"
        case noMarca = "no_marca", corteTitulo = "corte_titulo", corteEs = "corte_es"
        case palabrasCorte = "palabras_corte", wEs = "w_es", reglaPrecio = "regla_precio"
    }

    static let actual: Datos = {
        guard let url = Bundle.main.url(forResource: "datos", withExtension: "json"),
              let d = try? Data(contentsOf: url),
              let x = try? JSONDecoder().decode(Datos.self, from: d) else {
            return Datos(tipos: [:], plantillas: [:], propias: [:], marcasEjemplo: [], sinComprobar: [], quitarTipo: [:], opcionales: [],
                         coloresEn: [], marcas: [], noMarca: [], corteTitulo: [:], corteEs: [:], palabrasCorte: [],
                         wEs: [:], precios: [:], reglaPrecio: [:])
        }
        return x
    }()
}

/// Títulos con tus plantillas (autovinted/plantillas.py): estructura y vocabulario de tus capturas, con la marca y
/// el modelo de esta prenda, sin lo que no se puede comprobar, sin talla ni color, con «Y2K» y «Vintage», 10-15 palabras.
enum Titulos {
    static var datos: Datos { Datos.actual }

    /// Plantillas guardadas por ti en el iPhone («Guardar como plantilla»).
    static func propiasLocales(_ tipo: String) -> [String] {
        (UserDefaults.standard.dictionary(forKey: "plantillas_propias") as? [String: [String]])?[tipo] ?? []
    }

    static func guardarPropia(_ tipo: String, _ texto: String) {
        let t = texto.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !t.isEmpty, datos.tipos[tipo] != nil else { return }
        var todas = (UserDefaults.standard.dictionary(forKey: "plantillas_propias") as? [String: [String]]) ?? [:]
        var lista = todas[tipo] ?? []
        if !lista.contains(where: { $0.lowercased() == t.lowercased() }) { lista.insert(t, at: 0) }
        todas[tipo] = lista
        UserDefaults.standard.set(todas, forKey: "plantillas_propias")
    }

    static func deTipo(_ tipo: String) -> [String] {
        var vistas = Set<String>(), r: [String] = []
        // ÚNICAMENTE los títulos ganadores de la academia de ese tipo (petición del usuario, 14-12-2026)
        for t in datos.plantillas[tipo] ?? [] {
            let k = t.trimmingCharacters(in: .whitespaces).lowercased()
            if vistas.insert(k).inserted { r.append(t) }
        }
        return r
    }

    private static func quitar(_ texto: String, _ patron: String) -> String {
        RX.cambiar(#"(?<![\w'])"# + patron + #"(?![\w'])"#, texto, " ", .caseInsensitive)
    }

    /// El título de la academia TAL CUAL (14-12-2026): solo se cambia la marca de ejemplo por la tuya (y su número de
    /// modelo, p. ej. «501», por el de tu prenda si lo tiene). Se deja todo lo demás, también lo que no se comprueba
    /// (décadas, Made in…). En vaqueros, el corte que eliges: «Super Baggy» → «Slim» o «Skinny».
    static func adaptar(_ plantilla: String, tipo: String, marca: String, modelo: String, talla: String,
                        colores: [String], corte: String?) -> String {
        var texto = " " + plantilla + " "
        for m in datos.marcasEjemplo.sorted(by: { $0.count > $1.count }) {
            texto = quitar(texto, NSRegularExpression.escapedPattern(for: m))
        }
        texto = RX.cambiar(#"(?<![\w'])\d{3}(?![\w'])"#, texto, " ")  // 501, 505… son modelos de la marca de ejemplo
        for p in datos.quitarTipo[tipo] ?? [] { texto = quitar(texto, p) }  // camisetas: sin «Button Down»
        if let c = corte, c == "Slim" || c == "Skinny" {
            var cambiado = false
            for p in ["super baggy", "baggy", "wide leg"] where !cambiado {
                if RX.buscar(#"(?<![\w'])"# + p + #"(?![\w'])"#, texto, .caseInsensitive) != nil {
                    texto = RX.cambiar(#"(?<![\w'])"# + p + #"(?![\w'])"#, texto, " \(c) ", .caseInsensitive)
                    cambiado = true
                }
            }
            if !cambiado { texto = " \(c) " + texto }
        }
        let laMarca = marca.replacingOccurrences(of: "Levi's", with: "Levis")
        let cabeza = "\(laMarca) \(modelo)".split(whereSeparator: \.isWhitespace).map(String.init)
        var resto = texto.split(whereSeparator: \.isWhitespace).map(String.init)
        // si la plantilla empieza con su corte («Slim» puesto arriba), va detrás de la marca
        let enCabeza = Set(cabeza.map { $0.lowercased() })
        resto.removeAll { enCabeza.contains($0.lowercased()) }
        return (cabeza + resto).joined(separator: " ")
    }

    /// Versión anterior (quitaba lo que no se puede comprobar y añadía estilos): ya no se usa.
    static func adaptarAntiguo(_ plantilla: String, tipo: String, marca: String, modelo: String, talla: String,
                               colores: [String], corte: String?) -> String {
        let t = datos.tipos[tipo]
        var texto = " " + plantilla + " "
        for m in datos.marcasEjemplo.sorted(by: { $0.count > $1.count }) {
            texto = quitar(texto, NSRegularExpression.escapedPattern(for: m))
        }
        texto = RX.cambiar(#"(?<![\w'])\d{3}(?![\w'])"#, texto, " ")
        for p in datos.sinComprobar + (datos.quitarTipo[tipo] ?? []) { texto = quitar(texto, p) }
        let palabras = texto.split(whereSeparator: \.isWhitespace).map(String.init)
        let laMarca = (marca.isEmpty ? (t?.marca ?? "") : marca).replacingOccurrences(of: "Levi's", with: "Levis")
        var cabeza = "\(laMarca) \(modelo)".split(whereSeparator: \.isWhitespace).map(String.init)
        if let c = corte { cabeza += c.split(whereSeparator: \.isWhitespace).map(String.init) }
        var vistas = Set<String>(), salida: [String] = []
        let prohibidas = Set(talla.lowercased().split(whereSeparator: \.isWhitespace).map(String.init))
            .union(datos.coloresEn).union(colores.map { $0.lowercased() })
        for w in cabeza + palabras {
            let k = w.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
            if vistas.contains(k) || prohibidas.contains(k) { continue }
            if k == "edition" && !["premium", "luxury", "aesthetic", "vintage"].contains(salida.last?.lowercased() ?? "") { continue }
            vistas.insert(k)
            salida.append(w)
        }
        if let t {  // la prenda tiene que estar nombrada
            let sustantivos = Set(t.en.lowercased().split(separator: " ").map(String.init))
                .union(["jeans", "pants", "trousers", "trackpants", "jacket", "shirt", "sweater", "hoodie", "vest"])
            if !salida.contains(where: { sustantivos.contains($0.lowercased()) }) {
                let n = min(cabeza.count, salida.count)
                for w in t.en.split(separator: " ").map(String.init).reversed() where !vistas.contains(w.lowercased()) {
                    salida.insert(w, at: n)
                    vistas.insert(w.lowercased())
                }
            }
        }
        for w in ["Y2K", "Vintage"] where !vistas.contains(w.lowercased()) {
            salida.append(w)
            vistas.insert(w.lowercased())
        }
        while salida.count > 15 {
            let fijas = Set(["Y2K", "Vintage"])
            let cola = salida.count > cabeza.count ? Array(salida[cabeza.count...]) : []
            guard let q = salida.last(where: { datos.opcionales.contains($0) }) ?? cola.last(where: { !fijas.contains($0) }),
                  let i = salida.firstIndex(of: q) else { break }
            salida.remove(at: i)
        }
        for e in t?.estilos ?? [] {
            if salida.count >= 10 { break }
            let ws = e.split(separator: " ").map(String.init)
            if ws.allSatisfy({ !vistas.contains($0.lowercased()) }) && salida.count + ws.count <= 15 {
                let pos = salida.count - salida.suffix(2).filter { $0 == "Y2K" || $0 == "Vintage" }.count
                salida.insert(contentsOf: ws, at: pos)
                ws.forEach { vistas.insert($0.lowercased()) }
            }
        }
        return salida.joined(separator: " ")
    }

    /// Todas tus plantillas del tipo adaptadas a esta prenda (sin repetidas).
    static func variantes(tipo: String, marca: String, modelo: String, talla: String, colores: [String], corte: String?) -> [String] {
        var vistos = Set<String>(), r: [String] = []
        for p in deTipo(tipo) {
            let t = adaptar(p, tipo: tipo, marca: marca, modelo: modelo, talla: talla, colores: colores, corte: corte)
            if vistos.insert(t.lowercased()).inserted { r.append(t) }
        }
        if r.isEmpty, let t = datos.tipos[tipo] {
            r = [[marca, modelo, t.en, "Y2K", "Vintage"].filter { !$0.isEmpty }.joined(separator: " ")]
        }
        return r
    }

    /// La plantilla automática es estable para la misma prenda; «Otra versión» pasa a la siguiente.
    static func indiceAuto(_ n: Int, tipo: String, marca: String, modelo: String, talla: String, variante: Int) -> Int {
        guard n > 0 else { return 0 }
        let semilla = (tipo + marca + modelo + talla).unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return (semilla + variante) % n
    }

    /// Estado de Vinted a partir de tu nota (ficha_app.estado_vinted).
    static func estadoVinted(_ nota: String) -> String? {
        let n = nota.trimmingCharacters(in: .whitespaces)
        if let e = ["Nuevo con etiquetas", "Nuevo sin etiquetas", "Muy bueno", "Bueno", "Satisfactorio"]
            .first(where: { $0.lowercased() == n.lowercased() }) { return e }
        if let m = RX.buscar(#"^(\d{1,2})(?:[.,]\d)?(?:/10)?$"#, n), let v = Int(m[1]) {
            return v >= 9 ? "Muy bueno" : v >= 7 ? "Bueno" : "Satisfactorio"
        }
        return nil
    }

    /// Precio orientativo: mediana de tus anuncios del mismo tipo (y marca, si hay) o la regla local.
    static func precio(tipo: String, marca: String) -> (Int, String) {
        if let p = Lecciones.precio(Aprendido.registros, tipo: tipo, marca: marca) { return (p, "lo que pusiste tú en prendas así") }
        if let t = datos.precios[tipo] {
            if !marca.isEmpty, let p = t[marca.lowercased()], p.count == 2 {
                return (p[0], "mediana de \(p[1]) anuncios tuyos de \(tipo) de \(marca)")
            }
            if let p = t["_"], p.count == 2 { return (p[0], "mediana de \(p[1]) anuncios tuyos de \(tipo)") }
        }
        let fam = datos.tipos[tipo]?.familia ?? ""
        return (datos.reglaPrecio[fam] ?? 15, "regla local para \(fam.isEmpty ? "la prenda" : fam)")
    }
}
