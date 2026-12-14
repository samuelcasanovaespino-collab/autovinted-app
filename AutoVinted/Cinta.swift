import CoreGraphics
import Foundation
import Vision

/// Lectura de la cinta métrica amarilla en el iPhone: la misma idea que autovinted/medidas.py del portátil.
/// 1. Localiza la cinta (amarillo intenso) y su dirección, y la pone horizontal.
/// 2. Lee los números de la cinta con su posición y ajusta una recta píxel → cm (≥ 3 números coherentes).
/// 3. Busca los bordes de la tela: una línea recta que cruza la cinta con cambio claro de color a ambos lados.
/// 4. Medida = cm en un borde − cm en el otro (o desde el gancho, el 0). Si no se ve, queda sin medida: no se inventa.
struct LecturaCinta {
    var valor: Double?      // cm (múltiplo de 0,5) si se ven los dos bordes
    var posible: Double?    // cm si solo se ve el borde final
    var numeros: [Int] = []
    var gancho = false
    var motivo = ""
}

/// Imagen como números (RGB 0-255), fila a fila, con y hacia abajo.
private struct Pixeles {
    let w: Int, h: Int
    var p: [UInt8]  // RGBA

    init?(_ cg: CGImage) {
        w = cg.width; h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok, w > 0, h > 0 else { return nil }
        p = px
    }

    init(w: Int, h: Int, p: [UInt8]) { self.w = w; self.h = h; self.p = p }

    @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
        let i = (y * w + x) * 4
        return (Double(p[i]), Double(p[i + 1]), Double(p[i + 2]))
    }

    func imagen() -> CGImage? {
        var copia = p
        return copia.withUnsafeMutableBytes { buf -> CGImage? in
            CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
    }
}

enum Cinta {
    static let maxLado = 1600
    static let peso: [Double] = [0.8, 1.0, 1.0]  // la luminosidad pesa algo menos: las sombras no son bordes
    static let umbralLinea = 1.6
    static let difBorde = 10.0

    /// Amarillo de cinta como el HSV de PIL del portátil: tono 25-45 (de 255), saturación ≥ 120, brillo ≥ 130.
    @inline(__always) static func esAmarillo(_ r: Double, _ g: Double, _ b: Double) -> Bool {
        let mx = max(r, g, b), mn = min(r, g, b)
        guard mx >= 130, mx > 0, (mx - mn) / mx * 255 >= 120 else { return false }
        var hue: Double
        if mx == r { hue = 60 * ((g - b) / (mx - mn)) } else if mx == g { hue = 60 * ((b - r) / (mx - mn) + 2) } else { hue = 60 * ((r - g) / (mx - mn) + 4) }
        if hue < 0 { hue += 360 }
        let h255 = hue / 360 * 255
        return h255 >= 25 && h255 <= 45
    }

    /// Lab (L 0-100) de un color sRGB 0-255, iluminante D65.
    @inline(__always) static func lab(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func lin(_ c: Double) -> Double { let v = c / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let R = lin(r), G = lin(g), B = lin(b)
        let X = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.95047
        let Y = 0.2126 * R + 0.7152 * G + 0.0722 * B
        let Z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        let fx = f(X), fy = f(Y), fz = f(Z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    // MARK: - lectura de una foto

    static func leer(_ original: CGImage) -> LecturaCinta {
        var res = LecturaCinta()
        guard let im = Pixeles(Giro.reducida(original, lado: maxLado)) else { res.motivo = "No se puede leer la foto"; return res }
        // 1) dirección de la cinta (PCA de los píxeles amarillos, descartando sueltos)
        var pts: [(Double, Double)] = []
        for y in stride(from: 0, to: im.h, by: 2) {
            for x in stride(from: 0, to: im.w, by: 2) {
                let (r, g, b) = im.rgb(x, y)
                if esAmarillo(r, g, b) { pts.append((Double(x), Double(y))) }
            }
        }
        guard pts.count >= 50 else { res.motivo = "No se ve la cinta"; return res }
        var ang = 0.0
        for _ in 0..<4 {
            let n = Double(pts.count)
            let cx = pts.reduce(0) { $0 + $1.0 } / n, cy = pts.reduce(0) { $0 + $1.1 } / n
            var sxx = 0.0, syy = 0.0, sxy = 0.0
            for (x, y) in pts { sxx += (x - cx) * (x - cx); syy += (y - cy) * (y - cy); sxy += (x - cx) * (y - cy) }
            let t = 0.5 * atan2(2 * sxy, sxx - syy)  // eje principal
            ang = t * 180 / .pi
            let nx = -sin(t), ny = cos(t)  // normal
            let d = pts.map { abs(($0.0 - cx) * nx + ($0.1 - cy) * ny) }
            let med = d.sorted()[d.count / 2]
            let lim = max(4.0, 3 * med)
            let nuevos = zip(pts, d).filter { $0.1 <= lim }.map(\.0)
            if nuevos.count == pts.count || nuevos.count < 25 { break }
            pts = nuevos
        }
        if ang > 90 { ang -= 180 }
        if ang <= -90 { ang += 180 }
        // 2) imagen girada para que la cinta quede horizontal (con todo el lienzo: nada se pierde)
        let a = ang * .pi / 180, c = cos(a), s = sin(a)
        let W = Int(ceil(abs(Double(im.w) * c) + abs(Double(im.h) * s)))
        let H = Int(ceil(abs(Double(im.w) * s) + abs(Double(im.h) * c)))
        var rp = [UInt8](repeating: 0, count: W * H * 4)
        var valida = [Bool](repeating: false, count: W * H)
        let ox = Double(im.w) / 2, oy = Double(im.h) / 2, dx0 = Double(W) / 2, dy0 = Double(H) / 2
        for y in 0..<H {
            for x in 0..<W {
                let ddx = Double(x) + 0.5 - dx0, ddy = Double(y) + 0.5 - dy0
                let sx = ddx * c - ddy * s + ox - 0.5, sy = ddx * s + ddy * c + oy - 0.5
                let ix = Int(sx.rounded()), iy = Int(sy.rounded())
                guard ix >= 0, iy >= 0, ix < im.w, iy < im.h else { continue }
                let i = (y * W + x) * 4, j = (iy * im.w + ix) * 4
                rp[i] = im.p[j]; rp[i + 1] = im.p[j + 1]; rp[i + 2] = im.p[j + 2]; rp[i + 3] = 255
                valida[y * W + x] = true
            }
        }
        let rot = Pixeles(w: W, h: H, p: rp)
        var mask = [Bool](repeating: false, count: W * H)
        for k in 0..<(W * H) where valida[k] {
            mask[k] = esAmarillo(Double(rp[4 * k]), Double(rp[4 * k + 1]), Double(rp[4 * k + 2]))
        }
        // 3) la banda de la cinta
        guard let (arriba, abajo, x0, x1) = banda(mask, W, H) else { res.motivo = "No se distingue la cinta"; return res }
        let alto = abajo - arriba
        // 4) números de la cinta
        let m = max(2, alto / 8)
        let ya = max(0, arriba - m), yb = min(H, abajo + m)
        guard let tiraCG = recorte(rot, x0, ya, x1 + 1, yb) else { res.motivo = "No se lee la cinta"; return res }
        let escala = max(1.0, min(4.0, 90.0 / Double(max(alto, 1))))
        let tira = Giro.reducidaA(tiraCG, ancho: Int(Double(tiraCG.width) * escala), alto: Int(Double(tiraCG.height) * escala))
        let nums = numeros(tira, escala: escala, xIni: Double(x0))
        guard let fit = ajuste(nums, altoCinta: Double(alto)) else {
            res.motivo = "No se leen bien los números de la cinta"
            res.numeros = Array(Set(nums.map(\.valor))).sorted()
            return res
        }
        res.numeros = fit.numeros
        let pxcm = fit.pxcm
        let cm = { (x: Double) in fit.a + fit.b * x }
        // 5) bordes de la tela, en una ventana encima y otra debajo de la cinta
        let r0 = max(0, arriba - 3 * alto), r1 = min(H, abajo + 3 * alto)
        var L = [Double](repeating: 0, count: (r1 - r0) * W), A = L, B = L
        for y in r0..<r1 {
            for x in 0..<W where valida[y * W + x] {
                let (r, g, b) = rot.rgb(x, y)
                let l = lab(r, g, b)
                let k = (y - r0) * W + x
                L[k] = l.0; A[k] = l.1; B[k] = l.2
            }
        }
        func canal(_ ch: Int, _ x: Int, _ y: Int) -> Double {
            let k = (y - r0) * W + x
            return ch == 0 ? L[k] : ch == 1 ? A[k] : B[k]
        }
        let d = max(2, Int(0.3 * pxcm))
        var ventanas: [(Int, Int)] = [(max(0, arriba - 3 * alto), arriba - 2), (abajo + 2, min(H, abajo + 3 * alto))]
        ventanas = ventanas.filter { $0.1 - $0.0 >= 4 }
        guard !ventanas.isEmpty else { res.motivo = "La cinta está pegada al borde de la foto"; return res }
        var perfiles: [[Double]] = []
        for (v0, v1) in ventanas {
            var mejor = [Double](repeating: 0, count: W)
            var cuenta = [Int](repeating: 0, count: W)
            for x in d..<(W - d) {
                var n = 0
                for y in v0..<v1 where valida[y * W + x + d] && valida[y * W + x - d] { n += 1 }
                cuenta[x] = n
            }
            for ch in [0, 2] {
                for x in d..<(W - d) {
                    let n = cuenta[x]
                    guard Double(n) >= 0.6 * Double(v1 - v0) else { continue }
                    var suma = 0.0
                    for y in v0..<v1 where valida[y * W + x + d] && valida[y * W + x - d] {
                        suma += canal(ch, x + d, y) - canal(ch, x - d, y)
                    }
                    let media = suma / Double(n)
                    var var2 = 0.0
                    for y in v0..<v1 where valida[y * W + x + d] && valida[y * W + x - d] {
                        let g = canal(ch, x + d, y) - canal(ch, x - d, y)
                        var2 += (g - media) * (g - media)
                    }
                    let sd = (var2 / Double(n)).squareRoot()
                    mejor[x] = max(mejor[x], abs(media) / (sd + 3))
                }
            }
            perfiles.append(mejor)
        }
        let filaMedia = min(max((arriba + abajo) / 2, 0), H - 1)
        let colsValidas = (0..<W).filter { valida[filaMedia * W + $0] }
        guard let limIzq = colsValidas.first, let limDer = colsValidas.last else { res.motivo = "No se lee la cinta"; return res }
        let centro = (x0 + x1) / 2
        let margen = 0.6 * pxcm
        let cerca = [(max(0, arriba - alto), arriba - 2), (abajo + 2, min(H, abajo + alto))].filter { $0.1 - $0.0 >= 3 }

        func franja(_ f0: Int, _ f1: Int, _ c0: Int, _ c1: Int) -> (Double, Double, Double)? {
            let a0 = max(0, c0), a1 = min(W, c1)
            guard a1 - a0 >= 2 else { return nil }
            var n = 0, tot = 0, sl = 0.0, sa = 0.0, sb = 0.0
            for y in max(f0, r0)..<min(f1, r1) {
                for x in a0..<a1 {
                    tot += 1
                    guard valida[y * W + x] else { continue }
                    n += 1; sl += canal(0, x, y); sa += canal(1, x, y); sb += canal(2, x, y)
                }
            }
            guard tot > 0, Double(n) / Double(tot) >= 0.6 else { return nil }
            return (sl / Double(n), sa / Double(n), sb / Double(n))
        }
        func dist(_ p: (Double, Double, Double), _ q: (Double, Double, Double)) -> Double {
            let a = (p.0 - q.0) * peso[0], b = (p.1 - q.1) * peso[1], c = (p.2 - q.2) * peso[2]
            return (a * a + b * b + c * c).squareRoot()
        }
        func cambio(_ f0: Int, _ f1: Int, _ x: Int, _ sentido: Int) -> (Double, (Double, Double, Double), (Double, Double, Double))? {
            let ia = Int(0.3 * pxcm), ib = Int(1.3 * pxcm)
            var tramos: [(Double, Double, Double)] = []
            for sg in [-sentido, sentido] {
                let c0 = min(x + sg * ia, x + sg * ib), c1 = max(x + sg * ia, x + sg * ib)
                guard let t = franja(f0, f1, c0, c1) else { return nil }
                tramos.append(t)
            }
            return (dist(tramos[0], tramos[1]), tramos[0], tramos[1])
        }
        func confirmado(_ cambios: [(Double, (Double, Double, Double), (Double, Double, Double))?]) -> Bool {
            let vistos = cambios.compactMap { $0 }
            guard !vistos.isEmpty else { return false }
            if vistos.allSatisfy({ $0.0 >= difBorde }) { return true }
            for (i, fuerte) in vistos.enumerated() where fuerte.0 >= 2 * difBorde {
                let fuera = fuerte.2
                if vistos.enumerated().allSatisfy({ j, c in j == i || (dist(c.1, fuera) < difBorde && dist(c.2, fuera) < difBorde) }) {
                    return true
                }
            }
            return false
        }
        func picos(_ perfil: [Double], _ umbral: Double, _ radio0: Int) -> [Int] {
            let radio = max(1, radio0)
            var xs: [Int] = []
            for x in perfil.indices where perfil[x] >= umbral {
                let a = max(0, x - radio), b = min(perfil.count, x + radio + 1)
                if perfil[x] == perfil[a..<b].max() { xs.append(x) }
            }
            return xs
        }
        func borde(_ sentido: Int) -> (Int, Bool) {
            let finCinta = sentido > 0 ? Double(x1) + margen : Double(x0) - margen
            let lim = sentido > 0 ? limDer : limIzq
            var mejor: Int?
            for perfil in perfiles {
                for x in picos(perfil, umbralLinea, Int(0.5 * pxcm)) {
                    if (x - centro) * sentido <= 0 || (Double(x) - finCinta) * Double(sentido) > 0 { continue }
                    if Double(abs(lim - x)) < pxcm { continue }
                    let cambios = cerca.map { cambio($0.0, $0.1, x, sentido) }
                    if confirmado(cambios), mejor == nil || (x - mejor!) * sentido > 0 { mejor = x }
                }
            }
            if let mejor { return (mejor, true) }
            return (sentido > 0 ? min(lim, x1) : max(lim, x0), false)
        }
        let (izqPx, bIzq) = borde(-1)
        let (derPx, bDer) = borde(1)
        var lect: [(cm: Double, visto: Bool)] = []
        for (px, visto) in [(izqPx, bIzq), (derPx, bDer)] {
            let dentro = Double(x0) - margen <= Double(px) && Double(px) <= Double(x1) + margen
            lect.append((cm(Double(px)), visto && dentro))
        }
        // el gancho (0) dentro de la foto: ese extremo cuenta como 0 aunque el fondo no se vea
        let ext0 = cm(Double(x0)), ext1 = cm(Double(x1))
        let ladoCero = ext0 < ext1 ? 0 : 1
        let cmExtremo = min(ext0, ext1)
        res.gancho = cmExtremo >= -1 && cmExtremo <= 1.5
        if res.gancho, !lect[ladoCero].visto || lect[ladoCero].cm < 2 { lect[ladoCero] = (0, true) }
        let aL = lect[ladoCero], bL = lect[1 - ladoCero]
        if aL.visto && bL.visto {
            res.valor = (abs(bL.cm - aL.cm) * 2).rounded() / 2
        } else {
            res.motivo = aL.visto || bL.visto ? "Un borde de la tela queda fuera de la foto o de la cinta"
                                              : "Los dos bordes de la tela quedan fuera de la foto o de la cinta"
            if bL.visto && bL.cm > 3 { res.posible = (bL.cm * 2).rounded() / 2 }
        }
        return res
    }

    private static func banda(_ mask: [Bool], _ W: Int, _ H: Int) -> (Int, Int, Int, Int)? {
        var filas = [Int](repeating: 0, count: H)
        for y in 0..<H { var n = 0; for x in 0..<W where mask[y * W + x] { n += 1 }; filas[y] = n }
        guard let maxF = filas.max(), maxF >= 20, let pico = filas.firstIndex(of: maxF) else { return nil }
        let umbral = 0.45 * Double(maxF)
        var a = pico, b = pico
        while a > 0 && Double(filas[a - 1]) >= umbral { a -= 1 }
        while b < H - 1 && Double(filas[b + 1]) >= umbral { b += 1 }
        var cols = [Bool](repeating: false, count: W)
        for x in 0..<W {
            var n = 0
            for y in a...b where mask[y * W + x] { n += 1 }
            cols[x] = Double(n) / Double(b - a + 1) > 0.3
        }
        let tol = max(3, b - a)
        var mejor = (0, 0), ini: Int?, fin = 0, hueco = 0
        for (x, c) in (cols + [Bool](repeating: false, count: tol + 1)).enumerated() {
            if c {
                if ini == nil { ini = x }
                fin = x; hueco = 0
            } else if let i = ini {
                hueco += 1
                if hueco > tol {
                    if fin - i > mejor.1 - mejor.0 { mejor = (i, fin) }
                    ini = nil; hueco = 0
                }
            }
        }
        guard mejor.1 - mejor.0 >= 5 * (b - a + 1) else { return nil }
        return (a, b + 1, mejor.0, mejor.1)
    }

    private static func recorte(_ im: Pixeles, _ xa: Int, _ ya: Int, _ xb: Int, _ yb: Int) -> CGImage? {
        let w = max(1, min(im.w, xb) - xa), h = max(1, min(im.h, yb) - ya)
        var p = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4, j = ((y + ya) * im.w + (x + xa)) * 4
                p[i] = im.p[j]; p[i + 1] = im.p[j + 1]; p[i + 2] = im.p[j + 2]
            }
        }
        return Pixeles(w: w, h: h, p: p).imagen()
    }

    /// Números de la tira (normal y girada 180°) con su posición x en la imagen girada.
    private static func numeros(_ tira: CGImage, escala: Double, xIni: Double) -> [(valor: Int, x: Double, alReves: Bool)] {
        var salida: [(valor: Int, x: Double, alReves: Bool)] = []
        for alReves in [false, true] {
            let im = alReves ? Giro.rotar(tira, 180) : tira
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: im, options: [:]).perform([req])
            for o in req.results ?? [] {
                guard let c = o.topCandidates(1).first else { continue }
                let s = c.string
                var i = s.startIndex
                while i < s.endIndex {
                    guard s[i].isNumber else { i = s.index(after: i); continue }
                    var j = i
                    while j < s.endIndex && s[j].isNumber { j = s.index(after: j) }
                    let token = String(s[i..<j])
                    if token.count <= 3, let v = Int(token), let caja = try? c.boundingBox(for: i..<j) {
                        var xc = Double(caja.boundingBox.midX) * Double(im.width)
                        if alReves { xc = Double(im.width) - xc }
                        salida.append((v, xIni + xc / escala, alReves))
                    }
                    i = j
                }
            }
        }
        return salida
    }

    /// Recta cm = a + b·x con más lecturas coherentes (RANSAC sobre pares); nil si no hay ≥ 3 números.
    private static func ajuste(_ nums: [(valor: Int, x: Double, alReves: Bool)], altoCinta: Double)
        -> (a: Double, b: Double, pxcm: Double, numeros: [Int])? {
        var mejor: (n: Int, inl: [(Int, Double)])?
        for orient in [false, true] {
            let pts = nums.filter { $0.alReves == orient }.map { ($0.valor, $0.x) }
            for i in pts.indices {
                for j in pts.indices where j > i {
                    let (n1, x1) = pts[i], (n2, x2) = pts[j]
                    if n1 == n2 || abs(x2 - x1) < 2 { continue }
                    let b = Double(n2 - n1) / (x2 - x1)
                    let pxcm = 1 / abs(b)
                    if !(altoCinta / pxcm >= 0.25 && altoCinta / pxcm <= 4) { continue }
                    let a = Double(n1) - b * x1
                    let inl = pts.filter { abs(a + b * $0.1 - Double($0.0)) <= 0.4 }
                    let distintos = Set(inl.map(\.0)).count
                    if distintos >= 3 && (mejor == nil || distintos > mejor!.n) { mejor = (distintos, inl) }
                }
            }
        }
        guard let m = mejor else { return nil }
        let xs = m.inl.map(\.1), ns = m.inl.map { Double($0.0) }
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n, my = ns.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for k in xs.indices { sxy += (xs[k] - mx) * (ns[k] - my); sxx += (xs[k] - mx) * (xs[k] - mx) }
        guard sxx > 0 else { return nil }
        let b = sxy / sxx, a = my - b * mx
        return (a, b, 1 / abs(b), Array(Set(m.inl.map(\.0))).sorted())
    }

    // MARK: - qué medida es cada foto y corte del pantalón

    /// Fotos de cinta de un pantalón, en tu orden (cintura → largo → bajo → muslo). Devuelve las medidas leídas.
    static func asignar(_ lecturas: [LecturaCinta]) -> [String: Double] {
        var libres = ["cintura", "largo", "tobillo", "muslo"]
        var asign: [String: LecturaCinta] = [:]
        var usadas = Set<Int>()
        func clase(_ r: LecturaCinta) -> String {
            guard let mx = r.numeros.max() else { return "ilegible" }
            if mx >= 60 || (r.posible ?? 0) >= 60 { return "largo" }
            return r.gancho ? "gancho" : "sin_gancho"
        }
        for (i, r) in lecturas.enumerated() where clase(r) == "largo" && libres.contains("largo") {
            asign["largo"] = r; usadas.insert(i); libres.removeAll { $0 == "largo" }
        }
        for (i, r) in lecturas.enumerated() where !usadas.contains(i) && !libres.isEmpty {
            let c = clase(r)
            let m: String
            if c == "sin_gancho" && libres.contains("cintura") { m = "cintura" }
            else if c == "gancho" { m = ["tobillo", "muslo"].first { libres.contains($0) } ?? libres[0] }
            else { m = libres[0] }
            asign[m] = r; usadas.insert(i); libres.removeAll { $0 == m }
        }
        return asign.compactMapValues(\.valor)
    }

    static let modelosLevis: [String: String] = [
        "501": "recto", "505": "recto", "514": "recto", "504": "recto", "516": "recto", "751": "recto",
        "511": "slim", "513": "slim", "512": "tapered", "502": "tapered", "541": "tapered", "522": "tapered",
        "510": "skinny", "519": "skinny", "520": "skinny", "710": "skinny", "711": "skinny", "720": "skinny",
        "550": "ancho", "560": "ancho", "569": "ancho", "517": "ancho", "527": "ancho", "559": "ancho", "578": "ancho",
    ]

    /// Corte por las medidas (proporción bajo/cintura, como el portátil: pitillo ≤ 0,38 < slim ≤ 0,43 < recto ≤ 0,56 <
    /// ancho) y por la etiqueta. Devuelve el corte de tus tres opciones solo si está claro; si no, nil (lo eliges tú).
    static func corte(medidas: [String: Double], tallaEtiqueta: String, corteEtiqueta: String?, marca: String, modelo: String)
        -> (corte: String?, motivo: String) {
        var etiqueta = corteEtiqueta
        if marca.lowercased().hasPrefix("levi"), let c = modelosLevis[modelo.trimmingCharacters(in: .whitespaces)] { etiqueta = c }
        let bajo = medidas["tobillo"], muslo = medidas["muslo"]
        let ref = medidas["cintura"] ?? Analizador.cinturaW(tallaEtiqueta).map { Double($0) * 2.54 / 2 }
        var porMedidas: String?, margen = 0.0, texto = ""
        if let bajo, let ref, ref > 0 {
            let r = bajo / ref
            let limites: [(Double, String)] = [(0.38, "skinny"), (0.43, "slim"), (0.56, "recto"), (9, "ancho")]
            var ant = 0.0
            for (lim, c) in limites {
                if r <= lim { porMedidas = c; margen = min(ant > 0 ? r - ant : 9, lim < 9 ? lim - r : 9); break }
                ant = lim
            }
            texto = String(format: "bajo %.1f cm / cintura %.1f cm = %.2f", bajo, ref, r)
            if let muslo, bajo / muslo < 0.60, r > 0.40 { porMedidas = "tapered"; margen = min(0.60 - bajo / muslo, r - 0.40) }
        }
        let fuerte = porMedidas != nil && margen >= 0.02
        // tus tres opciones: pitillo → Skinny; slim y tapered → Slim; ancho → Baggy; recto → lo decides tú
        func mio(_ c: String?) -> String? {
            switch c { case "skinny": return "Skinny"; case "slim", "tapered": return "Slim"; case "ancho": return "Baggy"; default: return nil }
        }
        if let e = mio(etiqueta), !fuerte || mio(porMedidas) == e { return (e, "lo dice la etiqueta" + (texto.isEmpty ? "" : " (\(texto))")) }
        if etiqueta == nil, fuerte, let c = mio(porMedidas) { return (c, "por las medidas: \(texto)") }
        if !texto.isEmpty { return (nil, "Medidas: \(texto). No está claro: elige el corte") }
        return (nil, "")
    }
}

extension Giro {
    static func reducidaA(_ cg: CGImage, ancho: Int, alto: Int) -> CGImage {
        guard ancho > 0, alto > 0,
              let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        return ctx.makeImage() ?? cg
    }
}
