import CoreGraphics
import Foundation
import PhotosUI
import SwiftUI
import UIKit

/// Separa una tanda de fotos en prendas SIN cambiar el orden: solo decide dónde empieza cada una.
/// Mismo método que pruebas/entrenar_separador.py (entrenado y medido con los anuncios publicados del usuario).
struct RasgosFoto: Sendable {
    let v: [Double]       // vector medio de los cuatro giros (no depende de cómo esté girada la foto)
    let general: Double, etiqueta: Double, medida: Double
    let color: [Double]   // raíz del histograma 4×4×4 de la mitad central
}

enum Separador {
    struct Pesos: Decodable { let w: [Double]; let b: Double; let largo: [Double] }

    static let pesos: Pesos? = {
        guard let u = Bundle.main.url(forResource: "separador", withExtension: "json"), let d = try? Data(contentsOf: u),
              let p = try? JSONDecoder().decode(Pesos.self, from: d), p.w.count == 12, p.largo.count > 1 else { return nil }
        return p
    }()

    static func color(_ cg: CGImage) -> [Double] {
        let w = cg.width, h = cg.height, lado = 32
        var px = [UInt8](repeating: 0, count: lado * lado * 4)
        var hist = [Double](repeating: 0, count: 64)
        guard let centro = cg.cropping(to: CGRect(x: w / 4, y: h / 4, width: w - 2 * (w / 4), height: h - 2 * (h / 4))) else { return hist }
        let hecho = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: lado, height: lado, bitsPerComponent: 8, bytesPerRow: lado * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(centro, in: CGRect(x: 0, y: 0, width: lado, height: lado))
            return true
        }
        guard hecho else { return hist }
        for i in stride(from: 0, to: px.count, by: 4) {
            hist[Int(px[i]) / 64 * 16 + Int(px[i + 1]) / 64 * 4 + Int(px[i + 2]) / 64] += 1
        }
        return hist.map { ($0 / Double(lado * lado)).squareRoot() }
    }

    private static func punto(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<min(a.count, b.count) { s += a[i] * b[i] }
        return s
    }

    /// Posición de la primera foto de cada prenda (siempre empieza por 0).
    static func inicios(_ r: [RasgosFoto]) -> [Int] {
        let n = r.count
        guard n > 1, let p = pesos else { return n > 0 ? [0] : [] }
        var z = [Double](repeating: 0, count: n)  // z[j]: puntos de que la foto j empiece prenda
        for i in 0..<(n - 1) {
            let antes = max(0, i - 3)...i, despues = (i + 1)..<min(n, i + 5)
            var suma = 0.0, maximo = -1.0, sumaColor = 0.0, pares = 0.0
            for a in antes {
                for b in despues {
                    let s = punto(r[a].v, r[b].v)
                    suma += s; maximo = max(maximo, s)
                    sumaColor += punto(r[a].color, r[b].color)
                    pares += 1
                }
            }
            let x: [Double] = [r[i + 1].general, r[i].general, r[i].medida, r[i + 1].medida, r[i].etiqueta, r[i + 1].etiqueta,
                               punto(r[i].v, r[i + 1].v), suma / pares, maximo,
                               punto(r[i].color, r[i + 1].color), sumaColor / pares, r[i + 1].general * (1 - r[i].general)]
            z[i + 1] = punto(p.w, x) + p.b
        }
        // mejor reparto en tramos seguidos de hasta 20 fotos
        let tope = p.largo.count - 1
        var mejor = [Double](repeating: -.infinity, count: n + 1), desde = [Int](repeating: 0, count: n + 1)
        mejor[0] = 0
        for fin in 1...n {
            for ini in max(0, fin - tope)..<fin {
                let v = mejor[ini] + z[ini] + p.largo[fin - ini]
                if v > mejor[fin] { mejor[fin] = v; desde[fin] = ini }
            }
        }
        var cortes: [Int] = [], k = n
        while k > 0 { k = desde[k]; cortes.append(k) }
        return cortes.sorted()
    }
}

/// Fotos de varias prendas elegidas de golpe, a la espera de que confirmes dónde empieza cada una.
struct Tanda: Identifiable {
    enum Fase { case cargando, revisar }
    let id = UUID()
    let total: Int
    var fase = Fase.cargando
    var hechas = 0
    var sinAbrir = 0
    var fotos: [Foto] = []
    var miniaturas: [UIImage] = []
    var inicios: Set<Int> = [0]
    var enteras: Set<Int> = []  // fotos en las que has preferido la original

    /// Tramos de fotos seguidas, uno por prenda.
    var grupos: [Range<Int>] {
        let c = inicios.filter { $0 < fotos.count }.sorted()
        return c.indices.map { c[$0]..<($0 + 1 < c.count ? c[$0 + 1] : fotos.count) }
    }
}

struct PantallaSeparar: View {
    @EnvironmentObject var m: Modelo
    @State private var descartar = false
    private let columnas = [GridItem(.adaptive(minimum: 72), spacing: 8)]

    private func recortada(_ t: Tanda, _ i: Int) -> Bool { m.recortar && t.fotos[i].recorte != nil && !t.enteras.contains(i) }

    private func vista(_ t: Tanda, _ i: Int) -> UIImage {
        guard recortada(t, i), let cg = t.miniaturas[i].cgImage else { return t.miniaturas[i] }
        return UIImage(cgImage: Foto.recortar(cg, t.fotos[i].recorte))
    }

    private func grande(_ t: Tanda, _ i: Int) -> UIImage {
        guard recortada(t, i), let cg = t.fotos[i].original.cgImage else { return t.fotos[i].original }
        return UIImage(cgImage: Foto.recortar(cg, t.fotos[i].recorte))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let t = m.tanda {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Toca una foto para que ahí empiece otra prenda. Toca la primera foto de una prenda para juntarla con la anterior.")
                            .font(.footnote).foregroundStyle(.secondary)
                        let n = t.fotos.filter { $0.recorte != nil }.count
                        if n > 0 {
                            Toggle(isOn: $m.recortar) {
                                VStack(alignment: .leading) {
                                    Text("Recortar el fondo que sobra")
                                    Text(m.recortar ? "\(n - t.enteras.count) de \(t.fotos.count) fotos, las que llevan ✂. Mantén pulsada una para verla grande o volver a la original."
                                         : "\(n) de \(t.fotos.count) fotos se pueden encuadrar mejor.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if t.sinAbrir > 0 {
                            Label("\(t.sinAbrir) fotos no se han podido abrir y no están aquí", systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        ForEach(Array(t.grupos.enumerated()), id: \.element.lowerBound) { k, g in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Prenda \(k + 1) · \(g.count) \(g.count == 1 ? "foto" : "fotos")").font(.headline)
                                if g.count > 20 {
                                    Text("Más de 20 fotos: sepárala").font(.footnote).foregroundStyle(.orange)
                                }
                                LazyVGrid(columns: columnas, alignment: .leading, spacing: 8) {
                                    ForEach(g, id: \.self) { i in
                                        Button { m.alternarInicio(i) } label: {
                                            Image(uiImage: vista(t, i)).resizable().scaledToFill()
                                                .frame(width: 72, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay {
                                                    if i == g.lowerBound {
                                                        RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3)
                                                    }
                                                }
                                                .overlay(alignment: .bottomTrailing) {
                                                    if recortada(t, i) {
                                                        Image(systemName: "scissors").font(.caption2).foregroundStyle(.white)
                                                            .padding(4).background(.black.opacity(0.6), in: Circle()).padding(3)
                                                    }
                                                }
                                        }
                                        .contextMenu {
                                            if m.recortar && t.fotos[i].recorte != nil {
                                                Button { m.alternarRecorte(i) } label: {
                                                    Label(recortada(t, i) ? "Usar la foto original" : "Usar la recortada",
                                                          systemImage: recortada(t, i) ? "arrow.uturn.backward" : "crop")
                                                }
                                            }
                                        } preview: {
                                            Image(uiImage: grande(t, i)).resizable().scaledToFit()
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(i == g.lowerBound ? "Foto \(i + 1), empieza la prenda \(k + 1)" : "Foto \(i + 1)")
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Comprueba las prendas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Descartar") { descartar = true } }
            }
            .safeAreaInset(edge: .bottom) {
                let n = m.tanda?.grupos.count ?? 0
                Button { m.confirmarTanda() } label: {
                    Text(m.automatico && m.cuenta != nil ? "Subir \(n) a borradores de \(m.cuenta?.nombre ?? "")"
                         : "Analizar \(n) \(n == 1 ? "prenda" : "prendas")").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(m.tanda?.grupos.contains { $0.count > 20 } ?? true)
                .padding().background(.bar)
            }
            .confirmationDialog("¿Descartar esta tanda?", isPresented: $descartar, titleVisibility: .visible) {
                Button("Descartar", role: .destructive) { m.tanda = nil }
                Button("Seguir", role: .cancel) {}
            } message: {
                Text("Tus fotos siguen en la app Fotos.")
            }
        }
        .interactiveDismissDisabled()
    }
}
