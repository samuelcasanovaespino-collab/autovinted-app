import CoreGraphics
import Foundation

/// Recorte de las fotos en las que se ve la prenda entera, con márgenes parecidos a los que deja el usuario.
/// Mismo método que pruebas/probar_recorte.py (medido con sus fotos sobre su alfombra). Solo quita fondo: si la prenda toca
/// el borde, es un detalle o no se distingue con claridad, no se recorta nada.
/// La compilación comprueba que da lo mismo que en el portátil (ios/comprobar).
enum Recorte {
    static let lado = 240.0
    static let margen = 0.05

    struct Caja { var x0, y0, x1, y1: Double }

    // MARK: de la foto al recorte

    /// Rectángulo en fracciones de la foto (origen arriba a la izquierda), o nil si conviene dejarla como está.
    static func propuesto(_ cg: CGImage) -> CGRect? {
        let W = cg.width, H = cg.height
        guard W > 64, H > 64 else { return nil }
        var px = [UInt8](repeating: 0, count: W * H * 4)
        let hecho = px.withUnsafeMutableBytes { b -> Bool in
            guard let ctx = CGContext(data: b.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
            return true
        }
        guard hecho else { return nil }
        let (rgb, w, h) = reducir(px, W, H)
        guard let c = detectar(rgb, w, h) else { return nil }
        return encuadrar(c, Double(W), Double(H))
    }

    /// Media por casillas, a 240 puntos en el lado largo.
    static func reducir(_ px: [UInt8], _ W: Int, _ H: Int) -> ([Double], Int, Int) {
        let e = lado / Double(max(W, H))
        let w = Int((Double(W) * e).rounded()), h = Int((Double(H) * e).rounded())
        var suma = [Double](repeating: 0, count: w * h * 3), n = [Double](repeating: 0, count: w * h)
        px.withUnsafeBufferPointer { p in
            for y in 0..<H {
                let fila = y * h / H * w
                for x in 0..<W {
                    let d = fila + x * w / W, o = (y * W + x) * 4
                    suma[d * 3] += Double(p[o]); suma[d * 3 + 1] += Double(p[o + 1]); suma[d * 3 + 2] += Double(p[o + 2])
                    n[d] += 1
                }
            }
        }
        for d in 0..<(w * h) { for c in 0..<3 { suma[d * 3 + c] /= max(n[d], 1) * 255 } }
        return (suma, w, h)
    }

    /// Mismo margen a los lados y proporción 3:4, sin cortar la prenda ni inventar fondo.
    static func encuadrar(_ c: Caja, _ W: Double, _ H: Double) -> CGRect? {
        let prop = W > H ? 4.0 / 3 : 3.0 / 4  // una foto tumbada se girará después
        let aw = (c.x1 - c.x0) * W, ah = (c.y1 - c.y0) * H, m = margen * max(aw, ah)
        var w = aw + 2 * m, h = ah + 2 * m
        if w / h > prop { h = w / prop } else { w = h * prop }
        w = min(w, W); h = min(h, H)
        let l = min(max((c.x0 + c.x1) / 2 * W - w / 2, 0), W - w)
        let t = min(max((c.y0 + c.y1) / 2 * H - h / 2, 0), H - h)
        guard w * h < 0.94 * W * H else { return nil }  // ya está bien encuadrada
        return CGRect(x: l / W, y: t / H, width: w / W, height: h / H)
    }

    // MARK: encontrar la prenda

    static func detectar(_ rgb: [Double], _ w: Int, _ h: Int) -> Caja? {
        let d = distancia(rgb, w, h)
        guard let (c, tam, otros) = mayor(d, 4.2, w, h) else { return nil }
        guard min(c.x0, c.y0, 1 - c.x1, 1 - c.y1) >= 0.012,       // toca el borde
              Double(tam) / Double(w * h) >= 0.08,                // demasiado pequeña
              Double(otros) <= 0.06 * Double(tam) else { return nil }  // hay algo más en la foto
        for u in [3.3, 5.5] {  // con otros dos criterios tiene que salir lo mismo: si no, no está claro
            guard let (b, _, _) = mayor(d, u, w, h),
                  max(abs(b.x0 - c.x0), abs(b.y0 - c.y0), abs(b.x1 - c.x1), abs(b.y1 - c.y1)) <= 0.035 else { return nil }
        }
        return c
    }

    /// Media en una ventana de (2r+1)², con los bordes repetidos.
    private static func caja(_ a: [Double], _ w: Int, _ h: Int, _ r: Int) -> [Double] {
        var t = a, s = a
        let k = Double(2 * r + 1)
        for y in 0..<h { for x in 0..<w {
            var v = 0.0
            for i in -r...r { v += a[y * w + min(max(x + i, 0), w - 1)] }
            t[y * w + x] = v / k
        } }
        for y in 0..<h { for x in 0..<w {
            var v = 0.0
            for i in -r...r { v += t[min(max(y + i, 0), h - 1) * w + x] }
            s[y * w + x] = v / k
        } }
        return s
    }

    /// Cuánto se aparta cada punto de la alfombra (color, luz y textura), contando con que la luz cambia de un lado a otro.
    private static func distancia(_ rgb: [Double], _ w: Int, _ h: Int) -> [Double] {
        let N = w * h
        var rg = [Double](repeating: 0, count: N), bg = rg, luz = rg, luz2 = rg
        for i in 0..<N {
            let r = rgb[i * 3], g = rgb[i * 3 + 1], b = rgb[i * 3 + 2]
            rg[i] = r - g; bg[i] = b - g; luz[i] = (r + g + b) / 3; luz2[i] = luz[i] * luz[i]
        }
        let m2 = caja(luz2, w, h, 3), m1 = caja(luz, w, h, 3)
        var tex = [Double](repeating: 0, count: N)
        for i in 0..<N { tex[i] = log(max(m2[i] - m1[i] * m1[i], 0).squareRoot() + 0.006) * 0.12 }
        let C = [caja(rg, w, h, 1), caja(bg, w, h, 1), caja(luz, w, h, 2), tex]

        let b = max(3, Int((0.035 * Double(max(w, h))).rounded()))
        var borde = [Bool](repeating: false, count: N), B = [Double](repeating: 1, count: N * 6)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            borde[i] = y < b || x < b || y >= h - b || x >= w - b
            let v = Double(y) / Double(h) - 0.5, u = Double(x) / Double(w) - 0.5
            B[i * 6 + 1] = u; B[i * 6 + 2] = v; B[i * 6 + 3] = u * v; B[i * 6 + 4] = u * u; B[i * 6 + 5] = v * v
        } }

        var usa = borde, d = [Double](repeating: 0, count: N)
        for vuelta in 0..<6 {
            let q = vuelta > 2 ? 6 : 3
            var A = [[Double]](repeating: [Double](repeating: 0, count: q), count: q)
            var Y = [[Double]](repeating: [Double](repeating: 0, count: 4), count: q)
            for i in 0..<N where usa[i] {
                for a in 0..<q {
                    let v = B[i * 6 + a]
                    for e in 0..<q { A[a][e] += v * B[i * 6 + e] }
                    for c in 0..<4 { Y[a][c] += v * C[c][i] }
                }
            }
            guard let K = resolver(A, Y) else { break }
            var res = [Double](repeating: 0, count: N * 4), media = [Double](repeating: 0, count: 4), n = 0.0
            for i in 0..<N {
                for c in 0..<4 {
                    var v = C[c][i]
                    for a in 0..<q { v -= B[i * 6 + a] * K[a][c] }
                    res[i * 4 + c] = v
                    if usa[i] { media[c] += v }
                }
                if usa[i] { n += 1 }
            }
            for c in 0..<4 { media[c] /= n }
            var S = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 4)
            for i in 0..<N where usa[i] {
                for a in 0..<4 { for c in 0..<4 { S[a][c] += (res[i * 4 + a] - media[a]) * (res[i * 4 + c] - media[c]) / (n - 1) } }
            }
            for a in 0..<4 { S[a][a] += 2e-5 }
            let uno = (0..<4).map { a in (0..<4).map { a == $0 ? 1.0 : 0.0 } }
            guard let P = resolver(S, uno) else { break }
            var cuantos = 0
            for i in 0..<N {
                var v = 0.0
                for a in 0..<4 { for c in 0..<4 { v += res[i * 4 + a] * P[a][c] * res[i * 4 + c] } }
                d[i] = max(v, 0).squareRoot()
                usa[i] = d[i] < 3 && (vuelta >= 3 || borde[i])
                if usa[i] { cuantos += 1 }
            }
            if cuantos < 200 { break }
        }
        return caja(d, w, h, 1)
    }

    /// Resuelve A·X = B por eliminación con pivote.
    private static func resolver(_ a0: [[Double]], _ b0: [[Double]]) -> [[Double]]? {
        var a = a0, b = b0
        let n = a.count, m = b[0].count
        for k in 0..<n {
            let p = (k..<n).max { abs(a[$0][k]) < abs(a[$1][k]) } ?? k
            guard abs(a[p][k]) > 1e-14 else { return nil }
            a.swapAt(k, p); b.swapAt(k, p)
            for i in 0..<n where i != k {
                let f = a[i][k] / a[k][k]
                if f == 0 { continue }
                for j in k..<n { a[i][j] -= f * a[k][j] }
                for j in 0..<m { b[i][j] -= f * b[k][j] }
            }
        }
        for i in 0..<n { for j in 0..<m { b[i][j] /= a[i][i] } }
        return b
    }

    /// El trozo más grande que no es alfombra: su caja, su tamaño y lo que suman los demás.
    private static func mayor(_ d: [Double], _ umbral: Double, _ w: Int, _ h: Int) -> (Caja, Int, Int)? {
        func paso(_ m: [Bool], _ r: Int, _ u: Double) -> [Bool] { caja(m.map { $0 ? 1.0 : 0.0 }, w, h, r).map { $0 > u } }
        // 1e-9: que un empate exacto no dependa del redondeo
        var m = paso(d.map { $0 > umbral }, 2, 0.5 + 1e-9)
        m = paso(m, 4, 0.35 + 1e-9)
        m = paso(m, 4, 0.6 + 1e-9)
        var visto = [Bool](repeating: false, count: w * h), pila: [Int] = []
        var mejor = (n: 0, x0: 0, y0: 0, x1: 0, y1: 0), total = 0
        for s in 0..<(w * h) where m[s] && !visto[s] {
            visto[s] = true
            pila.append(s)
            var t = (n: 0, x0: w, y0: h, x1: 0, y1: 0)
            while let i = pila.popLast() {
                let x = i % w, y = i / w
                t = (t.n + 1, min(t.x0, x), min(t.y0, y), max(t.x1, x + 1), max(t.y1, y + 1))
                if x > 0, m[i - 1], !visto[i - 1] { visto[i - 1] = true; pila.append(i - 1) }
                if x < w - 1, m[i + 1], !visto[i + 1] { visto[i + 1] = true; pila.append(i + 1) }
                if y > 0, m[i - w], !visto[i - w] { visto[i - w] = true; pila.append(i - w) }
                if y < h - 1, m[i + w], !visto[i + w] { visto[i + w] = true; pila.append(i + w) }
            }
            total += t.n
            if t.n > mejor.n { mejor = t }
        }
        guard mejor.n > 0 else { return nil }
        let c = Caja(x0: Double(mejor.x0) / Double(w), y0: Double(mejor.y0) / Double(h),
                     x1: Double(mejor.x1) / Double(w), y1: Double(mejor.y1) / Double(h))
        return (c, mejor.n, total - mejor.n)
    }
}
