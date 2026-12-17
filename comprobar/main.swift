import Foundation

// Se ejecuta en el Mac al compilar: el recorte de la app tiene que dar lo mismo que el del portátil
// (pruebas/comprobar_recorte_swift.py crea «esperado.json» con las mismas imágenes inventadas).
struct Caso: Decodable { let tipo: Int; let w: Int; let h: Int; let caja: [Double]?; let recorte: [Double]? }

func imagen(_ tipo: Int, _ W: Int, _ H: Int) -> [UInt8] {
    var s: UInt32 = 12345 &+ UInt32(tipo)
    var px = [UInt8](repeating: 255, count: W * H * 4)
    for y in 0..<H { for x in 0..<W {
        s = s &* 1664525 &+ 1013904223
        let ruido = Int(s >> 24) * 60 / 256 - 30
        let base = 120 + 40 * x / W + 20 * y / H + ruido
        var c = [base, base, base + 4]
        let dx = 100 * (x - W * 45 / 100) / W, dy = 100 * (y - H / 2) / H
        let dentro: Bool
        switch tipo {
        case 0, 1: dentro = dx * dx * 4 + dy * dy * 9 < 3600
        case 2: dentro = dx * dx + dy * dy < 4900
        case 3: dentro = abs(dx) < 25 && abs(dy) < 20
        default: dentro = abs(dx) < 20 && abs(dy) < 30
        }
        if dentro {
            switch tipo {
            case 0: c = [40 + ruido / 6, 40 + ruido / 6, 45 + ruido / 6]
            case 3: c = [base + 2, base + 2, base + 5]  // del color de la alfombra
            default: c = [40 + ruido / 4, 70 + ruido / 4, 150 + ruido / 4]
            }
        }
        for k in 0..<3 { px[(y * W + x) * 4 + k] = UInt8(min(max(c[k], 0), 255)) }
    } }
    return px
}

let casos = try JSONDecoder().decode([Caso].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var mal = 0
func igual(_ a: [Double]?, _ b: [Double]?) -> Bool {
    if a == nil || b == nil { return a == nil && b == nil }
    return zip(a!, b!).allSatisfy { abs($0 - $1) < 0.006 }
}
for c in casos {
    let (rgb, w, h) = Recorte.reducir(imagen(c.tipo, c.w, c.h), c.w, c.h)
    let d = Recorte.detectar(rgb, w, h)
    let caja = d.map { [$0.x0, $0.y0, $0.x1, $0.y1] }
    let r = d.flatMap { Recorte.encuadrar($0, Double(c.w), Double(c.h)) }.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }
    let bien = igual(caja, c.caja) && igual(r, c.recorte)
    if !bien { mal += 1 }
    print(bien ? "igual" : "DISTINTO", c.tipo, caja ?? [], c.caja ?? [], r ?? [], c.recorte ?? [])
}
exit(mal == 0 && casos.count > 4 ? 0 : 1)
