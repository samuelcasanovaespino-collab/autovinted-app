import CoreImage
import ImageIO
import CoreML
import UIKit
import Vision

/// Análisis de las fotos dentro del iPhone, igual que en el portátil (autovinted/ficha_app.py), sin internet ni pagos:
/// - FashionCLIP (Core ML) para el giro, el tipo de prenda, la vista de cada foto, el color y el logo;
/// - el lector de texto de Apple (Vision) para la marca, la talla y el modelo escritos en las etiquetas.
/// Nada se inventa: lo dudoso va a «revisar».

struct Imagen: @unchecked Sendable {
    let cg: CGImage
    var grande: URL? = nil  // tu foto a tamaño completo, solo para leer la letra pequeña
}

struct Opcion: Sendable, Hashable {
    let nombre: String
    let prob: Float
}

struct Propuesta: Sendable {
    var giros: [Int] = []          // giro (grados, sentido horario) para enderezar cada foto
    var inclinaciones: [Double] = []  // después del giro, inclinación fina (grados, sentido horario) según el logo
    var vistas: [String] = []      // general / etiqueta / medida / detalle
    var orden: [Int] = []          // orden propuesto (portada primero, etiquetas y medidas al final)
    var tipo: String?
    var tipoOpciones: [Opcion] = []
    var tipoSeguro = false
    var familia = ""
    var marca = ""
    var marcaOrigen = ""
    var modelo = ""
    var talla = ""                 // en letra (lo que va a Vinted)
    var tallaEtiqueta = ""         // lo que pone la etiqueta (va entre paréntesis en la descripción)
    var color = ""
    var colorOpciones: [String] = []
    var hayMedidas = false
    var estampada = false          // camisetas: con logo o dibujo grande (categoría «Camisetas estampadas»)
    var vectorPrenda: [Float] = [] // media de las fotos generales: para ver qué título de la academia encaja mejor
    var corteEtiqueta: String?     // lo que pone la etiqueta sobre el corte (no se usa en el título)
    var revisar: [String: String] = [:]
    var lecturas: [String] = []    // texto leído en cada foto, para poder comprobar de dónde sale cada dato
    var segundos = 0.0
}

enum FalloAnalisis: LocalizedError {
    case sinModelo, imagen
    var errorDescription: String? {
        switch self {
        case .sinModelo: return "falta el modelo de visión en la app"
        case .imagen: return "una foto no se ha podido preparar"
        }
    }
}

// MARK: - utilidades

enum RX {
    static func re(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: p, options: o)
    }

    /// Grupos de la primera coincidencia (el 0 es la coincidencia entera).
    static func buscar(_ p: String, _ t: String, _ o: NSRegularExpression.Options = []) -> [String]? {
        guard let r = re(p, o), let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let rg = Range(m.range(at: i), in: t) else { return "" }
            return String(t[rg])
        }
    }

    static func todos(_ p: String, _ t: String, _ o: NSRegularExpression.Options = []) -> [String] {
        guard let r = re(p, o) else { return [] }
        return r.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
            Range(m.range, in: t).map { String(t[$0]) }
        }
    }

    static func cambiar(_ p: String, _ t: String, _ por: String, _ o: NSRegularExpression.Options = []) -> String {
        guard let r = re(p, o) else { return t }
        return r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: por)
    }
}

/// Parecido entre palabras como difflib.SequenceMatcher.ratio() del portátil.
func parecido(_ x: String, _ y: String) -> Double {
    let a = Array(x), b = Array(y)
    guard !a.isEmpty || !b.isEmpty else { return 1 }
    func iguales(_ a0: Int, _ a1: Int, _ b0: Int, _ b1: Int) -> Int {
        var mejor = (i: a0, j: b0, n: 0)
        if a0 < a1 && b0 < b1 {
            for i in a0..<a1 {
                for j in b0..<b1 {
                    var k = 0
                    while i + k < a1 && j + k < b1 && a[i + k] == b[j + k] { k += 1 }
                    if k > mejor.n { mejor = (i, j, k) }
                }
            }
        }
        guard mejor.n > 0 else { return 0 }
        return mejor.n + iguales(a0, mejor.i, b0, mejor.j) + iguales(mejor.i + mejor.n, a1, mejor.j + mejor.n, b1)
    }
    return 2.0 * Double(iguales(0, a.count, 0, b.count)) / Double(a.count + b.count)
}

enum Giro {
    /// Copia girada en sentido horario (0, 90, 180 o 270 grados).
    static func rotar(_ cg: CGImage, _ grados: Int) -> CGImage {
        let g = ((grados % 360) + 360) % 360
        guard g != 0 else { return cg }
        let w = cg.width, h = cg.height
        let (nw, nh) = g == 180 ? (w, h) : (h, w)
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(nw) / 2, y: CGFloat(nh) / 2)
        ctx.rotate(by: -CGFloat(g) * .pi / 180)  // negativo = sentido horario en coordenadas de Core Graphics
        ctx.draw(cg, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage() ?? cg
    }

    /// Endereza una inclinación pequeña (grados, positivo = sentido horario) y recorta al mayor rectángulo
    /// sin esquinas vacías, para que la prenda quede recta sin bordes blancos.
    static func inclinar(_ cg: CGImage, _ grados: Double) -> CGImage {
        guard abs(grados) >= 0.5 else { return cg }
        let w = Double(cg.width), h = Double(cg.height)
        let a = abs(grados) * .pi / 180, s = sin(a), c = cos(a)
        var cw: Double, ch: Double
        let largo = max(w, h), corto = min(w, h)
        if corto <= 2 * s * c * largo || abs(s - c) < 1e-10 {
            let x = 0.5 * corto
            (cw, ch) = w >= h ? (x / s, x / c) : (x / c, x / s)
        } else {
            let c2 = c * c - s * s
            (cw, ch) = ((w * c - h * s) / c2, (h * c - w * s) / c2)
        }
        cw = floor(min(cw, w)); ch = floor(min(ch, h))
        guard cw > 16, ch > 16,
              let ctx = CGContext(data: nil, width: Int(cw), height: Int(ch), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: cw / 2, y: ch / 2)
        ctx.rotate(by: -grados * .pi / 180)  // negativo = sentido horario
        ctx.draw(cg, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return ctx.makeImage() ?? cg
    }

    static func reducida(_ cg: CGImage, lado: Int) -> CGImage {
        let m = max(cg.width, cg.height)
        guard m > lado else { return cg }
        let s = Double(lado) / Double(m)
        let w = max(1, Int((Double(cg.width) * s).rounded())), h = max(1, Int((Double(cg.height) * s).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cg
    }
}

// MARK: - analizador

final class Analizador: @unchecked Sendable {
    private let modelo: MLModel
    private let restriccion: MLImageConstraint
    private let textos: [String: [String: [Float]]]
    private let datos = Datos.actual
    private static let ci = CIContext(options: [.useSoftwareRenderer: true])  // sin gráfica: en segundo plano iOS no la deja
    private static var unico: Analizador?
    private static let cerrojo = NSLock()

    static let temperatura: Float = 50  // como vision.TEMPERATURA del portátil

    static func compartido() throws -> Analizador {
        cerrojo.lock()
        defer { cerrojo.unlock() }
        if let a = unico { return a }
        let a = try Analizador()
        unico = a
        return a
    }

    private init() throws {
        guard let url = Bundle.main.url(forResource: "FashionCLIP", withExtension: "mlmodelc"),
              let t = Bundle.main.url(forResource: "textos", withExtension: "json"),
              let d = try? Data(contentsOf: t),
              let v = try? JSONDecoder().decode([String: [String: [Float]]].self, from: d) else {
            throw FalloAnalisis.sinModelo
        }
        let conf = MLModelConfiguration()
        conf.computeUnits = .cpuAndNeuralEngine
        modelo = try MLModel(contentsOf: url, configuration: conf)
        guard let r = modelo.modelDescription.inputDescriptionsByName["imagen"]?.imageConstraint else {
            throw FalloAnalisis.sinModelo
        }
        restriccion = r
        textos = v
        if let g = Bundle.main.url(forResource: "giro", withExtension: "json"), let d = try? Data(contentsOf: g),
           let p = try? JSONDecoder().decode(PesosGiro.self, from: d), p.W.count == 4 {
            pesosGiro = p
        } else {
            pesosGiro = nil
        }
    }

    /// Clasificador «¿cuánto está girada?» sobre el vector de FashionCLIP (4 clases: 0, 90, 180, 270 en sentido
    /// horario), entrenado el 12-12-2026 con tus fotos publicadas giradas a propósito (90 % de acierto en validación).
    struct PesosGiro: Decodable { let W: [[Float]]; let b: [Float] }
    private let pesosGiro: PesosGiro?

    private func logpGiro(_ e: [Float]) -> [Float]? {
        guard let p = pesosGiro else { return nil }
        let z = (0..<4).map { k in punto(p.W[k], e) + p.b[k] }
        let m = z.max() ?? 0
        let l = log(z.reduce(0) { $0 + exp($1 - m) }) + m
        return z.map { $0 - l }
    }

    /// Giro que endereza la foto: e[t] es el vector de la foto girada 90·t. Si la corrección es j, la foto girada
    /// 90·(j+k) debe parecer «girada k» para cada k; se suma esa coincidencia en los cuatro giros.
    func giroPorVision(_ e: [[Float]]) -> (giro: Int, seguridad: Float)? {
        guard let s = puntosGiro(e) else { return nil }
        let orden = s.indices.sorted { s[$0] > s[$1] }
        return (90 * orden[0], s[orden[0]] - s[orden[1]])
    }

    /// Puntos de cada corrección (0, 90, 180, 270) según la visión.
    func puntosGiro(_ e: [[Float]]) -> [Float]? {
        let lp = e.compactMap(logpGiro)
        guard e.count == 4, lp.count == 4 else { return nil }
        return (0..<4).map { j in (0..<4).reduce(Float(0)) { $0 + lp[(j + $1) % 4][$1] } }
    }

    /// Texto grande de una prenda (logo): en qué giro se lee y su inclinación en grados (positivo = hay que girar
    /// en sentido horario). Solo cuenta texto con al menos 3 letras.
    func orientacionPorTexto(_ cg: CGImage, pequeno: Bool = false) -> (giro: Int, puntos: Float, segundo: Float, inclinacion: Double) {
        let base = Giro.reducida(cg, lado: pequeno ? 1600 : 1200)
        // Cada texto leído vota por un giro según HACIA DÓNDE corre su lectura (esquina superior izquierda →
        // superior derecha de su caja), no según «en qué giro se lee mejor»: el lector del iPhone lee también
        // texto de lado o del revés, así que «se lee mejor» daba giros al azar (13-12-2026: «PUMA» acabó del revés).
        var votos = [Float](repeating: 0, count: 4)
        var inclinacion = [Double](repeating: 0, count: 4), pesoInc = [Double](repeating: 0, count: 4)
        for g in [0, 90, 180, 270] {
            let im = Giro.rotar(base, g)
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            if pequeno { req.minimumTextHeight = 0.004 }  // etiquetas estampadas, en letra pequeña
            try? VNImageRequestHandler(cgImage: im, options: [:]).perform([req])
            for o in req.results ?? [] {
                guard let c = o.topCandidates(1).first else { continue }
                let letras = c.string.filter(\.isLetter).count
                guard letras >= 3, c.confidence >= 0.5 else { continue }
                // una palabra real (la marca, «USA», «EU», «cotton»…) pesa mucho más que letras cualesquiera
                let palabras = c.string.lowercased().split { !$0.isLetter }.map(String.init)
                let p = c.confidence * (Float(letras) + 12 * Float(palabras.filter { palabrasConocidas.contains($0) }.count))
                // dirección de lectura en esta imagen (y hacia arriba): 0° = derecha; 90° = hacia arriba…
                let dx = Double(o.topRight.x - o.topLeft.x) * Double(im.width)
                let dy = Double(o.topRight.y - o.topLeft.y) * Double(im.height)
                let ang = atan2(dy, dx) * 180 / .pi
                let cuarto = Int((ang / 90).rounded())               // -2…2
                let correccion = (((g + 90 * cuarto) % 360) + 360) % 360  // girar en sentido horario lo endereza
                let k = correccion / 90
                votos[k] += p
                inclinacion[k] += (ang - Double(90 * cuarto)) * Double(p)
                pesoInc[k] += Double(p)
            }
        }
        let orden = votos.indices.sorted { votos[$0] > votos[$1] }
        let k = orden[0]
        return (90 * k, votos[k], votos[orden[1]], pesoInc[k] > 0 ? inclinacion[k] / pesoInc[k] : 0)
    }

    // MARK: visión

    /// 224×224 recortada por el centro, como _pixel_im del portátil.
    private func cuadrado(_ cg: CGImage) -> CGImage? {
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let s = 224 / min(w, h)
        let dw = max(224, (w * s).rounded()), dh = max(224, (h * s).rounded())
        guard let ctx = CGContext(data: nil, width: 224, height: 224, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: (224 - dw) / 2, y: (224 - dh) / 2, width: dw, height: dh))
        return ctx.makeImage()
    }

    func vector(_ cg: CGImage) throws -> [Float] {
        guard let c = cuadrado(cg) else { throw FalloAnalisis.imagen }
        let valor = try MLFeatureValue(cgImage: c, constraint: restriccion, options: nil)
        let salida = try modelo.prediction(from: MLDictionaryFeatureProvider(dictionary: ["imagen": valor]))
        guard let a = salida.featureValue(for: "vector")?.multiArrayValue else { throw FalloAnalisis.imagen }
        var v = (0..<a.count).map { Float(truncating: a[$0]) }
        let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
        if n > 0 { v = v.map { $0 / n } }
        return v
    }

    private func punto(_ a: [Float], _ b: [Float]) -> Float {
        var s: Float = 0
        for i in 0..<min(a.count, b.count) { s += a[i] * b[i] }
        return s
    }

    /// Probabilidades de cada clave del grupo para un vector (softmax con la escala dada).
    private func probs(_ e: [Float], _ grupo: String, escala: Float = 100) -> [String: Float] {
        let tabla = textos[grupo] ?? [:]
        let z = tabla.mapValues { escala * punto(e, $0) }
        let m = z.values.max() ?? 0
        let ex = z.mapValues { exp($0 - m) }
        let s = ex.values.reduce(0, +)
        return ex.mapValues { $0 / max(s, 1e-9) }
    }

    private func media(_ filas: [[String: Float]]) -> [String: Float] {
        var r: [String: Float] = [:]
        for f in filas { for (k, v) in f { r[k, default: 0] += v / Float(filas.count) } }
        return r
    }

    private func ordenadas(_ d: [String: Float]) -> [Opcion] {
        d.map { Opcion(nombre: $0.key, prob: $0.value) }.sorted { $0.prob > $1.prob }
    }

    /// Título de la academia que va primero: el que más palabras comparte con lo que se ve en las fotos
    /// (Oxford, Linen, Oversized, Hoodie, Crewneck…), comparando la foto con cada título (14-12-2026).
    func plantillaPreferida(tipo: String, vector: [Float]) -> Int {
        let claves: [(i: Int, v: [Float])] = (textos["plantilla"] ?? [:]).compactMap { k, v in
            let partes = k.split(separator: "#")
            guard partes.count == 2, String(partes[0]) == tipo, let i = Int(partes[1]) else { return nil }
            return (i, v)
        }.sorted { $0.i < $1.i }
        guard claves.count > 1, claves[0].i == 0, vector.count == claves[0].v.count else { return 0 }
        let z = claves.map { 100 * punto(vector, $0.v) }
        let m = z.max() ?? 0
        let ex = z.map { exp($0 - m) }
        let s = ex.reduce(0, +)
        let p = ex.map { $0 / s }
        guard let mejor = p.indices.max(by: { p[$0] < p[$1] }) else { return 0 }
        return claves[mejor].i
    }

    /// Cuánto parece «prenda entera extendida» frente a etiqueta/detalle/medida (mejor_giro del portátil).
    private func puntosGeneral(_ e: [Float]) -> Float {
        let z = (textos["vista"] ?? [:]).mapValues { 100 * punto(e, $0) }
        guard let g = z["general"], let m = z.values.max() else { return -.infinity }
        return g - (log(z.values.reduce(0) { $0 + exp($1 - m) }) + m)
    }

    /// Proporción de amarillo intenso (cinta métrica), como fotos.fraccion_amarillo.
    func amarillo(_ cg: CGImage) -> (amarillo: Double, lima: Double) {
        let p = Giro.reducida(cg, lado: 300)
        let w = p.width, h = p.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let hecho = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(p, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard hecho, w * h > 0 else { return (0, 0) }
        var n = 0, nl = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            guard mx >= 140.0 / 255, mx > 0, (mx - mn) / mx >= 140.0 / 255 else { continue }
            var hue: Double
            if mx == r { hue = 60 * ((g - b) / (mx - mn)) } else if mx == g { hue = 60 * ((b - r) / (mx - mn) + 2) } else { hue = 60 * ((r - g) / (mx - mn) + 4) }
            if hue < 0 { hue += 360 }
            if hue >= 42 && hue <= 58 { n += 1 } else if hue > 60 && hue <= 90 { nl += 1 }
        }
        return (Double(n) / Double(w * h), Double(nl) / Double(w * h))
    }

    /// Lo que se mira de cada foto para saber dónde empieza cada prenda (Separador.swift).
    func rasgosSeparar(_ cg: CGImage) throws -> RasgosFoto {
        let base = Giro.reducida(cg, lado: 640)
        let e4 = try [0, 90, 180, 270].map { try vector(Giro.rotar(base, $0)) }
        var m = [Double](repeating: 0, count: e4[0].count)
        for e in e4 { for k in m.indices { m[k] += Double(e[k]) } }
        let n = m.reduce(0) { $0 + $1 * $1 }.squareRoot()
        let vista = media(e4.map { probs($0, "vista") })
        return RasgosFoto(v: n > 0 ? m.map { $0 / n } : m, general: Double(vista["general"] ?? 0),
                          etiqueta: Double(vista["etiqueta"] ?? 0), medida: Double(vista["medida"] ?? 0), color: Separador.color(cg))
    }

    // MARK: texto

    /// Texto de la foto y una puntuación (letras leídas × seguridad) para saber en qué giro se lee mejor.
    func ocr(_ cg: CGImage, pequeno: Bool = false) -> (texto: String, puntos: Float) {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false  // «W31», «XL»: sin corrector
        req.recognitionLanguages = ["es-ES", "en-US"]
        if pequeno { req.minimumTextHeight = 0.004 }  // tallas diminutas estampadas en el cuello
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        var lineas: [String] = []
        var puntos: Float = 0
        for o in req.results ?? [] {
            guard let c = o.topCandidates(1).first else { continue }
            lineas.append(c.string)
            puntos += c.confidence * Float(c.string.filter { $0.isLetter || $0.isNumber }.count)
        }
        return (lineas.joined(separator: "\n"), puntos)
    }

    private func realzada(_ cg: CGImage, invertir: Bool) -> CGImage? {
        var im = CIImage(cgImage: cg)
        let escala = min(3.0, 2400.0 / Double(max(cg.width, cg.height)))
        if escala > 1.05 { im = im.transformed(by: CGAffineTransform(scaleX: escala, y: escala)) }
        im = im.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.6])
        if invertir { im = im.applyingFilter("CIColorInvert") }
        return Self.ci.createCGImage(im, from: im.extent)
    }

    /// Etiquetas: prueba los cuatro giros y se queda con el que mejor se lee (así quedan con el texto derecho).
    /// Si sale muy poco texto (pestañas como «31»), repite ampliada y con más contraste, como ocr.leer.
    func leerOrientando(_ cg: CGImage) -> (texto: String, giro: Int, puntos: Float) {
        let base = Giro.reducida(cg, lado: 1600)
        var mejor = (texto: "", giro: 0, puntos: Float(0))
        for g in [0, 90, 180, 270] {
            let r = ocr(Giro.rotar(base, g), pequeno: true)
            if r.puntos > mejor.puntos { mejor = (r.texto, g, r.puntos) }
        }
        if mejor.texto.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 {
            let girada = Giro.rotar(cg, mejor.giro)
            var extra: [String] = []
            for inv in [false, true] {
                if let im = realzada(girada, invertir: inv) {
                    let r = ocr(im)
                    extra.append(r.texto)
                    if mejor.puntos == 0 && r.puntos > 0 { mejor.puntos = r.puntos }
                }
            }
            mejor.texto = ([mejor.texto] + extra).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .joined(separator: "\n")
        }
        return mejor
    }

    // MARK: marca y talla (ocr.marcas / ocr.interpretar)

    /// Marcas (de una palabra) y palabras típicas de etiqueta: sirven para saber qué giro deja el texto derecho.
    private lazy var palabrasConocidas: Set<String> = {
        var s: Set<String> = ["usa", "uk", "eu", "size", "talla", "cotton", "algodon", "algodón", "polyester", "poliester",
                              "made", "hecho", "china", "bangladesh", "turkey", "india", "vietnam", "cambodia", "pakistan",
                              "wash", "lavar", "the", "and", "with", "original", "jeans", "slim", "regular", "fit"]
        for m in datos.marcas {
            let k = m.lowercased().replacingOccurrences(of: "'", with: "")
            if k.count >= 3, !k.contains(" ") { s.insert(k) }
        }
        return s.filter { $0.count >= 2 }
    }()

    private var nombresMarca: [(clave: String, marca: String)] {
        var vistas = Set<String>(), r: [(clave: String, marca: String)] = []
        for m in datos.marcas + Lecciones.marcasNuevas(Aprendido.registros) {
            let k = m.lowercased().replacingOccurrences(of: "'", with: "")
            if vistas.insert(k).inserted { r.append((clave: k, marca: (m == "Levis" || m == "Levi's") ? "Levi's" : m)) }
        }
        return r
    }

    private func soloLetras(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { $0.value >= 97 && $0.value <= 122 }.map(Character.init))
    }

    func marcas(_ textos: [String]) -> (legibles: [String: Int], aproximadas: [(palabra: String, marca: String)]) {
        let nombres = nombresMarca
        var legibles: [String: Int] = [:], aprox: [(palabra: String, marca: String)] = []
        for t0 in textos {
            let t = RX.cambiar(#"(?<=[A-Za-z])[.\-·•'](?=[A-Za-z])"#, t0, "")
            let compacto = soloLetras(t)
            let palabras = RX.todos(#"[A-Za-z'&]{3,}"#, t).map(soloLetras)
            var enFoto = Set<String>()
            for (clave, marca) in nombres {
                let limpio = soloLetras(clave)
                guard !limpio.isEmpty else { continue }
                if palabras.contains(where: { $0 == limpio || (limpio.count >= 4 && $0.hasPrefix(limpio)) })
                    || (limpio.count >= 6 && compacto.contains(limpio)) {
                    enFoto.insert(marca)
                }
            }
            for m in enFoto { legibles[m, default: 0] += 1 }
            for w in RX.todos(#"[A-Za-z'&]{5,}"#, t) {
                let wl = w.lowercased()
                if datos.noMarca.contains(wl) || nombres.contains(where: { wl.hasPrefix($0.clave) }) { continue }
                let mejor = nombres.map { (marca: $0.marca, ratio: parecido(wl, $0.clave)) }.max { $0.ratio < $1.ratio }
                if let mejor, mejor.ratio >= 0.85 { aprox.append((palabra: w, marca: mejor.marca)) }
            }
        }
        return (legibles, aprox)
    }

    func interpretar(_ textos0: [String], minimo: Int = 1) -> (talla: String?, posible: String?, dudas: [String]) {
        let textos = textos0.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.sorted { $0.count < $1.count }
        for t in textos {
            if let w = RX.buscar(#"\bW\s?(\d{2})\b"#, t, .caseInsensitive) {
                let l = RX.buscar(#"\bL\s?(\d{2})\b"#, t, .caseInsensitive)
                return ("W\(w[1])" + (l.map { " L\($0[1])" } ?? ""), nil, [])
            }
        }
        // línea a línea: en una etiqueta estampada la talla va sola en su línea, junto a «PUMA», la composición…
        let lineas = textos.flatMap { $0.components(separatedBy: "\n") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        // la «S» de LEVI'S o U.S.A., la «L» del largo (L 32) y las letras pegadas a números no son tallas (pruebas/probar_talla_letras.py)
        let letra = #"(?<![A-Za-z0-9])(?<![A-Za-z]['’´`.&])(XXXL|XXL|XL|XS|S|M|L)(?![A-Za-z0-9]|['’´`.&][A-Za-z])(?!\s(?:2[6-9]|3[0-8])(?!\d))"#
        // votación: una letra suelta o repetida pesa más que una letra perdida (ruido del OCR en la etiqueta
        // de lavado); y la talla europea en números (48/50) apoya a su letra. «USA/UK M · M · EU 48/50» → M.
        let conRotulo = #"(?i:\b(?:size|talla|taille|eur?|uk|usa?))[\s:./]+"# + letra + "$"  // «SIZE M», «TALLA: L»
        var votos: [String: Int] = [:]
        for t in lineas where t.count <= 20 {
            for m in RX.todos(letra, t) { votos[m, default: 0] += RX.buscar("^" + letra + #"(\s*/.*)?$"#, t) != nil || RX.buscar(conRotulo, t) != nil ? 2 : 1 }
            if let par = RX.buscar(#"(?<!\d)(4[4-9]|5[0-8])\s*/\s*(4[4-9]|5[0-8])(?!\d)"#, t),
               let n = Int(par[1]), let l = Self.letraDeNumero(n, tipo: nil) { votos[l, default: 0] += 2 }
        }
        if let mejor = votos.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }), mejor.value >= minimo {
            let empatadas = votos.filter { $0.value == mejor.value }.keys.sorted()
            return (mejor.key, nil, empatadas.count > 1 ? empatadas : [])
        }
        for t in lineas where t.count <= 12 {
            if let n = RX.buscar(#"(?<!\d)(2[6-9]|[3-5][0-9])(?!\d)"#, t) { return (nil, n[1], []) }
        }
        return (nil, nil, [])
    }

    static let letras = ["XXS", "XS", "S", "M", "L", "XL", "XXL", "XXXL"]

    static func letraDeW(_ w: Int) -> String {  // como local.letra_de_w del portátil
        w <= 27 ? "XS" : w <= 29 ? "S" : w <= 32 ? "M" : w <= 34 ? "L" : w <= 36 ? "XL" : w <= 38 ? "XXL" : "XXXL"
    }

    /// Cintura W de lo que pone la etiqueta de un pantalón: «W32 L30» → 32; «31» → 31; «42» (española) → 32.
    static func cinturaW(_ etiqueta: String) -> Int? {
        if let w = RX.buscar(#"W\s?(\d{2})"#, etiqueta, .caseInsensitive), let n = Int(w[1]) { return n }
        guard let n = Int(etiqueta.trimmingCharacters(in: .whitespaces)) else { return nil }
        if (23...36).contains(n) { return n }
        let es = Datos.actual.wEs.compactMap { k, v in Int(k).map { (w: $0, es: v) } }.sorted { $0.w < $1.w }
        return es.first(where: { $0.es >= n })?.w
    }

    /// Letra que va a Vinted a partir de lo que pone la etiqueta. «aproximada» si viene de un número.
    static func equivalencia(_ etiqueta: String, pantalon: Bool, tipo: String?) -> (letra: String?, aproximada: Bool) {
        let t = etiqueta.trimmingCharacters(in: .whitespaces).uppercased()
        if letras.contains(t) { return (t, false) }
        if pantalon, let w = cinturaW(t) { return (letraDeW(w), true) }
        if let n = Int(t), let l = letraDeNumero(n, tipo: tipo) { return (l, true) }
        return (nil, false)
    }

    /// Talla en número → letra (el usuario quiere siempre letra). Aproximada: se avisa.
    static func letraDeNumero(_ n: Int, tipo: String?) -> String? {
        if (tipo ?? "").hasPrefix("Camisa"), (37...46).contains(n) {  // camisas: talla de cuello
            return n <= 38 ? "S" : n <= 40 ? "M" : n <= 42 ? "L" : n <= 44 ? "XL" : "XXL"
        }
        switch n {
        case 44...58:  // europea de hombre (44, 46, 48…)
            return n <= 45 ? "XS" : n <= 47 ? "S" : n <= 49 ? "M" : n <= 51 ? "L" : n <= 53 ? "XL" : n <= 55 ? "XXL" : "XXXL"
        case 32...43:  // española general (36, 38, 40…)
            return n <= 35 ? "XS" : n <= 37 ? "S" : n <= 39 ? "M" : n <= 41 ? "L" : "XL"
        default:
            return nil
        }
    }

    /// Cajas de texto (coordenadas de Vision: 0-1, origen abajo a la izquierda).
    private func cajas(_ cg: CGImage) -> [(texto: String, caja: CGRect)] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.minimumTextHeight = 0.004
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox) } }
    }

    /// Recorte ampliado alrededor de cada texto leído (p. ej. «PUMA» en una etiqueta estampada): la talla suele ir
    /// justo debajo, en letra pequeña y gastada, y al ampliar esa zona el lector la ve.
    private func alrededorDelTexto(_ cg: CGImage) -> String {
        var partes: [String] = []
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        for (_, b) in cajas(cg).prefix(6) {
            let x0 = max(0, b.minX - b.width * 0.6), x1 = min(1, b.maxX + b.width * 0.6)
            let y0 = max(0, b.minY - b.height * 5), y1 = min(1, b.maxY + b.height * 1.5)
            let r = CGRect(x: x0 * W, y: (1 - y1) * H, width: (x1 - x0) * W, height: (y1 - y0) * H).integral
            guard r.width > 20, r.height > 20, let recorte = cg.cropping(to: r) else { continue }
            for inv in [false, true] {
                if let im = realzada(recorte, invertir: inv) {
                    let t = ocr(im, pequeno: true).texto
                    if !t.isEmpty { partes.append(t) }
                }
            }
        }
        return partes.joined(separator: "\n")
    }

    /// Segunda pasada solo si no apareció la talla: etiquetas a resolución completa, con contraste y en negativo,
    /// en los cuatro giros (las tallas estampadas en la tela son grises y poco contrastadas).
    func buscarTalla(_ cg: CGImage, giro: Int) -> String {
        var partes: [String] = [alrededorDelTexto(Giro.rotar(cg, giro))]
        for inv in [false, true] {
            guard let im = realzada(Giro.reducida(cg, lado: 2400), invertir: inv) else { continue }
            for g in [0, 90, 180, 270] {
                let t = ocr(Giro.rotar(im, g), pequeno: true).texto
                if !t.isEmpty { partes.append(t) }
            }
        }
        return partes.joined(separator: "\n")
    }

    // MARK: zoom para leer

    /// La foto a tamaño completo (hasta 4032 px) y derecha según la cámara. Si ya no está, vale la reducida.
    static func completa(_ f: Imagen) -> CGImage {
        guard let u = f.grande, let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return f.cg }
        let op: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                   kCGImageSourceCreateThumbnailWithTransform: true,
                                   kCGImageSourceThumbnailMaxPixelSize: 4032]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, op as CFDictionary) ?? f.cg
    }

    /// Lee la foto por trozos solapados sin reducirla, como cuando haces zoom para ver una etiqueta. La foto no cambia.
    /// Cada línea cuenta una vez aunque salga en dos trozos (pruebas/probar_zoom_lectura.py).
    func leerConZoom(_ cg: CGImage, giro: Int) -> String {
        let im = Giro.rotar(cg, giro)
        let lado = 1600
        func inicios(_ n: Int) -> [Int] {
            guard n > lado else { return [0] }
            let huecos = Int((Double(n - lado) / 1430).rounded(.up))
            return (0...huecos).map { $0 * (n - lado) / huecos }
        }
        var lineas: [String] = []
        for y in inicios(im.height) {
            for x in inicios(im.width) {
                autoreleasepool {
                    let r = CGRect(x: x, y: y, width: min(lado, im.width - x), height: min(lado, im.height - y))
                    guard let trozo = im.cropping(to: r) else { return }
                    for l in ocr(trozo, pequeno: true).texto.components(separatedBy: "\n") {
                        let t = l.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty && !lineas.contains(t) { lineas.append(t) }
                    }
                }
            }
        }
        return lineas.joined(separator: "\n")
    }

    // MARK: análisis completo (ficha_app.analizar)

    func analizar(_ fotos: [Imagen]) throws -> Propuesta {
        let t0 = Date()
        var p = Propuesta()
        guard !fotos.isEmpty else { return p }
        var revisar: [String: String] = [:]
        // 1) visión con giros: cada foto en el giro en que mejor se ve la prenda entera
        var embs: [[Float]] = [], giros: [Int] = [], todos: [[[Float]]] = []
        for f in fotos {
            let base = Giro.reducida(f.cg, lado: 640)
            let e4 = try [0, 90, 180, 270].map { try vector(Giro.rotar(base, $0)) }
            todos.append(e4)
            if let g = giroPorVision(e4) {
                giros.append(g.giro)
                embs.append(e4[g.giro / 90])
            } else {  // sin pesos: como antes
                let k = [0, 1, 3].max { puntosGeneral(e4[$0]) < puntosGeneral(e4[$1]) } ?? 0
                giros.append(90 * k)
                embs.append(e4[k])
            }
        }
        var inclinaciones = [Double](repeating: 0, count: fotos.count)
        let vs = embs.map { probs($0, "vista") }
        var vistas: [String] = []
        for (i, v) in vs.enumerated() {
            // cinta métrica: amarillo de cinta (tono 42-58°). Una manta verde lima también tiene algo de ese tono,
            // pero mucho más verde lima: entonces solo cuenta si la visión también ve una cinta.
            // (Calibrado el 11-12-2026 con 213 fotos tuyas: todas las cintas ≥ 0,024 de amarillo y 0 de lima.)
            let (a, lima) = amarillo(fotos[i].cg)
            let vista = v.max { $0.value < $1.value }?.key ?? "general"
            let cinta = a >= 0.015 && (lima < 3 * a || (v["medida"] ?? 0) >= 0.3)
            vistas.append(cinta ? "medida" : (vista == "medida" ? "detalle" : vista))
        }
        // 2) texto: etiquetas y detalles en el giro en que se leen; las generales, en su giro (logos)
        var textos: [Int: String] = [:]
        // las fotos de una prenda suelen hacerse con el móvil igual de girado: el giro de las fotos de prenda
        // entera (las más seguras) ayuda a decidir el de los primeros planos, cintas y etiquetas
        let generales = fotos.indices.filter { vistas[$0] == "general" }.map { giros[$0] }
        let giroComun = Dictionary(grouping: generales, by: { $0 }).max { $0.value.count < $1.value.count }?.key
        func giroDetalle(_ i: Int) -> Int {
            guard var s = puntosGiro(todos[i]) else { return giros[i] }
            // solo un empujón: en tus fotos reales la cinta o la etiqueta a menudo están hechas con otro giro
            // que la portada (13-12-2026), así que la visión de esa foto manda si está segura
            if let g = giroComun { s[g / 90] += 1 }
            return 90 * (s.indices.max { s[$0] < s[$1] } ?? 0)
        }
        for i in fotos.indices {
            switch vistas[i] {
            case "medida":
                giros[i] = giroDetalle(i)  // también las fotos de cinta se ponen derechas
            case "general":
                // si la prenda tiene letras grandes (logo), el giro en que se leen manda; y su inclinación
                // permite enderezar también fotos torcidas unos grados
                // en fotos de prenda entera manda la forma de la prenda (la visión acierta el 100 % en tus anuncios):
                // un logo puede ir de lado a propósito. El texto solo sirve para el enderezado fino si coincide.
                let t = orientacionPorTexto(fotos[i].cg)
                if t.puntos >= 8 && t.puntos >= 2 * t.segundo && t.giro == giros[i],
                   abs(t.inclinacion) >= 4 && abs(t.inclinacion) <= 35 {
                    inclinaciones[i] = t.inclinacion
                }
                textos[i] = ocr(Giro.rotar(Giro.reducida(fotos[i].cg, lado: 1600), giros[i])).texto
            default:
                textos[i] = leerOrientando(fotos[i].cg).texto
                // el giro solo lo decide el texto si se leen palabras de verdad (≥ 3 letras) y claramente mejor en
                // un giro que en los demás: los números sueltos o el texto del revés dan lecturas falsas que antes
                // dejaban etiquetas de lado o al revés. Si no, la visión con el giro de la portada.
                let t = orientacionPorTexto(fotos[i].cg, pequeno: true)
                if t.puntos >= 8 && t.puntos >= 2 * t.segundo {
                    giros[i] = t.giro
                    if abs(t.inclinacion) >= 4 && abs(t.inclinacion) <= 35 { inclinaciones[i] = t.inclinacion }  // etiqueta torcida
                } else {
                    giros[i] = giroDetalle(i)
                }
            }
        }
        var ev = marcas(Array(textos.values))
        let evSinZoom = ev
        for i in fotos.indices where vistas[i] == "detalle" {  // un detalle con texto (no solo un logo) es una etiqueta
            let t = (textos[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let soloMarca = !t.isEmpty && t.split(whereSeparator: \.isWhitespace).allSatisfy { w in
                ev.legibles.keys.contains { w.lowercased().contains($0.lowercased()) }
            }
            if t.count >= 2 && !soloMarca { vistas[i] = "etiqueta" }
        }
        var lectura = interpretar(fotos.indices.filter { vistas[$0] == "etiqueta" }.compactMap { textos[$0] })
        var tallaBorrosa = false
        // falta la talla o la marca: se vuelve a leer haciendo zoom, primero las etiquetas, luego los detalles y la prenda
        var marcaConZoom = false
        if lectura.talla == nil || ev.legibles.isEmpty {
            let faltaMarca = ev.legibles.isEmpty
            let soloEtiquetas = lectura.posible != nil && !faltaMarca  // ya hay un número en la etiqueta
            let grupos = soloEtiquetas ? ["etiqueta"] : ["etiqueta", "detalle", "general"]
            let candidatas = grupos.flatMap { g in fotos.indices.filter { vistas[$0] == g } }.prefix(6)
            var zoom: [Int: String] = [:]
            for i in candidatas {
                let t = autoreleasepool { leerConZoom(Self.completa(fotos[i]), giro: giros[i]) }
                guard !t.isEmpty else { continue }
                zoom[i] = t
                if faltaMarca && !marcaConZoom {
                    let e = marcas(Array(textos.values) + [t])
                    if !e.legibles.isEmpty { ev = e; marcaConZoom = true }
                }
                // al hacer zoom también sale ruido: solo vale una talla clara y siempre se pide confirmarla; si la
                // etiqueta ya dio un número, no la cambia una letra suelta de otra foto
                if lectura.talla == nil && (lectura.posible == nil || vistas[i] == "etiqueta") {
                    let z = interpretar([t], minimo: 2)
                    if z.talla != nil { lectura = z; tallaBorrosa = true }
                }
                if lectura.talla != nil && !ev.legibles.isEmpty { break }
            }
            for (i, t) in zoom { textos[i] = [textos[i] ?? "", t].filter { !$0.isEmpty }.joined(separator: "\n") }
        }
        if lectura.talla == nil {  // sin letra clara: se mira mejor (si solo salió un número, la letra lo sustituye)
            let extra = fotos.indices.filter { vistas[$0] == "etiqueta" }.map { i in autoreleasepool { buscarTalla(Self.completa(fotos[i]), giro: giros[i]) } }
            // la segunda pasada lee con contraste y en negativo: sale ruido (una «S» suelta…), así que solo vale
            // una letra que aparezca clara (sola en su línea, repetida o con su talla europea)
            let segunda = interpretar(extra, minimo: 2)
            if segunda.talla != nil || lectura.posible == nil { lectura = segunda; tallaBorrosa = segunda.talla != nil }
        }
        // 3) tipo de prenda (vision.tipo_prenda)
        let general = vs.map { $0["general"] ?? 0 }
        var idx = general.indices.sorted { general[$0] > general[$1] }.filter { general[$0] >= 0.35 }.prefix(4).map { $0 }
        if idx.isEmpty { idx = Array(general.indices.sorted { general[$0] > general[$1] }.prefix(3)) }
        let filas = idx.map { probs(embs[$0], "tipo", escala: Self.temperatura) }
        let top = ordenadas(media(filas))
        let familia: (String) -> String = { self.datos.tipos[$0]?.familia ?? $0 }
        if let t1 = top.first {
            let p2 = top.count > 1 ? top[1].prob : 0
            let coinciden = Float(filas.filter { ($0.max { $0.value < $1.value }?.key) == t1.nombre }.count) / Float(max(filas.count, 1))
            let esTipo = datos.tipos[t1.nombre] != nil
            p.tipo = esTipo ? t1.nombre : nil
            p.tipoOpciones = Array(top.filter { datos.tipos[$0.nombre] != nil }.prefix(3))
            // hay muchos tipos posibles, así que la probabilidad se reparte: cuenta que el primero
            // casi doble al segundo (Camiseta 34 % frente a Jersey 17 % es una camiseta clara)
            _ = (p2, coinciden)
            // el usuario no quiere el aviso de «duda del tipo» (12-12-2026): el tipo elegido y las otras
            // opciones ya se ven en la ficha. Solo se avisa si lo que se ve no es ninguno de sus tipos.
            p.tipoSeguro = esTipo
            p.familia = familia(t1.nombre)
            if !esTipo {
                revisar["tipo"] = "Parece «\(t1.nombre)», que no está en tus tipos: elige el tipo"
            }
        }
        // 4) color con las fotos generales
        var gen = vistas.indices.filter { vistas[$0] == "general" }
        if gen.isEmpty { gen = Array(vistas.indices) }
        var suma = [Float](repeating: 0, count: embs[0].count)
        for i in gen.prefix(4) { for k in suma.indices { suma[k] += embs[i][k] } }
        let norma = sqrt(suma.reduce(0) { $0 + $1 * $1 })
        p.vectorPrenda = norma > 0 ? suma.map { $0 / norma } : []
        let est = media(gen.prefix(4).map { probs(embs[$0], "estampado", escala: Self.temperatura) })
        p.estampada = (est["estampada"] ?? 0) >= (est["lisa"] ?? 0)
        let colores = ordenadas(media(gen.prefix(4).map { probs(embs[$0], "color", escala: Self.temperatura) }))
        if let c = colores.first {
            p.color = c.nombre
            p.colorOpciones = colores.prefix(2).map(\.nombre)
            if c.prob < 0.5, colores.count > 1 { revisar["color"] = "Color dudoso: ¿\(c.nombre) o \(colores[1].nombre)?" }
        }
        // 5) marca: lo escrito manda; el logo corrobora; una aproximación nunca se impone
        let conLogo = vistas.indices.filter { ["general", "detalle", "etiqueta"].contains(vistas[$0]) }
        let logos = (conLogo.isEmpty ? Array(vistas.indices) : conLogo).map { probs(embs[$0], "marca", escala: Self.temperatura) }
        var maximo: [String: Float] = [:]
        for f in logos { for (k, v) in f { maximo[k] = max(maximo[k] ?? 0, v) } }
        let logo1 = ordenadas(maximo).first
        let logo = (logo1 != nil && logo1!.nombre != "(sin logo)" && logo1!.prob >= 0.45) ? logo1!.nombre : ""
        if marcaConZoom && !logo.isEmpty && ev.legibles[logo] == nil { ev = evSinZoom; marcaConZoom = false }  // manda el logo
        if let marca = ev.legibles.max(by: { $0.value < $1.value })?.key {
            let n = ev.legibles[marca] ?? 1
            p.marca = marca
            p.marcaOrigen = "escrita en \(n) foto\(n > 1 ? "s" : "")" + (logo == marca ? " y coincide con el logo" : "")
            if ev.legibles.count > 1 {
                revisar["marca"] = "Se leen varias marcas: \(ev.legibles.keys.sorted().joined(separator: ", ")). Confirma cuál es."
            } else if n == 1 && logo != marca {
                revisar["marca"] = marcaConZoom ? "Marca leída haciendo zoom: confírmala" : "Marca leída en una sola foto: confírmala"
            }
        } else if let a = ev.aproximadas.first {
            if !logo.isEmpty && logo != a.marca {
                revisar["marca"] = "El logo parece \(logo) y en una etiqueta se lee «\(a.palabra)» (≈ \(a.marca)): confirma la marca"
            } else {
                p.marca = a.marca
                p.marcaOrigen = "aproximación de «\(a.palabra)»"
                revisar["marca"] = "Leída por aproximación («\(a.palabra)» ≈ \(a.marca)): confírmala"
            }
        } else if !logo.isEmpty {
            p.marca = logo
            p.marcaOrigen = "logo (\(Int((logo1?.prob ?? 0) * 100)) %)"
            revisar["marca"] = "Reconocida por el logo (no se lee escrita): confírmala"
        } else {
            revisar["marca"] = "No se ve la marca: escríbela si la sabes"
        }
        // 6) modelo, talla y corte escritos en la etiqueta
        let todo = textos.keys.sorted().compactMap { textos[$0] }.joined(separator: "\n")
        if p.marca == "Levi's", let m = RX.buscar(#"\b(5[0-9]{2}|7[0-9]{2})\b"#, todo) {
            p.modelo = m[1]
            revisar["modelo"] = "Modelo leído en la etiqueta: confírmalo"
        } else if p.marca == "Dockers", RX.buscar(#"smart\s*360\s*flex"#, todo, .caseInsensitive) != nil {
            p.modelo = "Smart 360 Flex"
            revisar["modelo"] = "Modelo leído en la etiqueta: confírmalo"
        }
        let esPantalon = p.tipo.map { datos.tipos[$0]?.talla == "W" } ?? (p.familia == "pantalón")
        // talla: siempre en letra (petición del usuario); la de la etiqueta se guarda para la descripción
        let etiqueta = lectura.talla ?? lectura.posible ?? ""
        if etiqueta.isEmpty {
            revisar["talla"] = "No se lee la talla: escríbela en letra (y la de la etiqueta, si la ves)"
        } else {
            p.tallaEtiqueta = etiqueta
            let eq = Self.equivalencia(etiqueta, pantalon: esPantalon, tipo: p.tipo)
            p.talla = eq.letra ?? ""
            if eq.letra == nil {
                revisar["talla"] = "En la etiqueta pone «\(etiqueta)»: escribe la talla en letra"
            } else if eq.aproximada {
                revisar["talla"] = "En la etiqueta pone «\(etiqueta)»: lo he pasado a \(eq.letra!) (equivalencia aproximada). Confírmalo."
            } else if !lectura.dudas.isEmpty {
                revisar["talla"] = "Se leen varias tallas (\(lectura.dudas.joined(separator: ", "))): confirma la talla"
            } else if tallaBorrosa {
                revisar["talla"] = "La talla se lee mal (parece \(p.talla)): confírmala"
            }
        }
        if esPantalon {
            for par in datos.palabrasCorte where par.count == 2 {
                if RX.buscar(par[0], todo, .caseInsensitive) != nil { p.corteEtiqueta = par[1]; break }
            }
        }
        if p.tipo == "Chaquetón acolchado" || p.tipo == "Parka" {
            revisar["paquete"] = "Paquete Pequeño: comprueba que cabe"
        }
        // 7) orden: SIEMPRE el tuyo, tal cual eliges las fotos (14-12-2026). Nunca se reordena.
        p.orden = Array(fotos.indices)
        p.giros = giros
        p.inclinaciones = inclinaciones
        p.vistas = vistas
        p.hayMedidas = vistas.contains("medida")
        p.revisar = revisar
        p.lecturas = fotos.indices.map { (textos[$0] ?? "").replacingOccurrences(of: "\n", with: " · ") }
        p.segundos = Date().timeIntervalSince(t0)
        return p
    }
}
