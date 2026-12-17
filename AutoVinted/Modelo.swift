import CryptoKit
import PhotosUI
import SwiftUI
import UIKit

struct TipoPrenda: Decodable, Identifiable {
    let nombre: String
    let categoria: [String]
    let talla: String  // "W" (cintura) o "L" (letras)
    var id: String { nombre }
}

struct Catalogo: Decodable {
    let tipos: [TipoPrenda]
    let estados: [String]
    let colores: [String]
    let paquetes: [String]

    static let actual: Catalogo = {
        guard let url = Bundle.main.url(forResource: "catalogo", withExtension: "json"),
              let datos = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Catalogo.self, from: datos) else {
            return Catalogo(tipos: [], estados: [], colores: [], paquetes: [])
        }
        return c
    }()
}

/// Cuenta de Vinted: el nombre lo escribes tú; «almacen» separa su sesión de la otra.
struct Cuenta: Codable, Identifiable, Hashable {
    var id = UUID()
    var nombre: String
    var almacen = UUID()
}

/// Foto de la prenda: «original» es tu foto ya derecha según la cámara (EXIF); «giro» la endereza por contenido.
/// Lo que se sube es la copia girada: tu foto en Fotos no se toca.
struct Foto: Identifiable {
    let id = UUID()
    let original: UIImage
    var giro = 0
    var giroPropuesto = 0
    var vista = ""
    var lectura = ""
    var jpeg: Data
    var imagen: UIImage
    var grande: URL?  // copia temporal a tamaño completo para leer etiquetas; se borra al terminar el análisis

    init?(original: UIImage) {
        // se guarda como JPEG (no como mapa de bits): así caben en memoria varias prendas esperando a la vez
        guard let d = original.jpegData(compressionQuality: 0.86), let comprimida = UIImage(data: d) else { return nil }
        self.original = comprimida
        jpeg = d
        imagen = comprimida
    }

    /// Recupera una foto ya guardada, sin volver a comprimirla.
    init?(jpeg d: Data) {
        guard let im = UIImage(data: d) else { return nil }
        original = im
        jpeg = d
        imagen = im
    }

    var inclinacion = 0.0  // enderezado fino (grados) después del giro

    var recorte: CGRect?  // en fracciones de «original»; nil: la foto entera

    /// Trozo de la foto que marca el recorte (solo quita fondo).
    static func recortar(_ cg: CGImage, _ r: CGRect?) -> CGImage {
        guard let r else { return cg }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        return cg.cropping(to: CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h).integral) ?? cg
    }

    func girada(_ g: Int, inclinacion inc: Double? = nil) -> Foto {
        var f = self
        f.giro = ((g % 360) + 360) % 360
        if let inc { f.inclinacion = inc }
        guard let entera = original.cgImage else { return f }
        let cg = Foto.recortar(entera, recorte)
        let im = UIImage(cgImage: Giro.inclinar(Giro.rotar(cg, f.giro), f.inclinacion))
        if let d = im.jpegData(compressionQuality: 0.86) {
            f.imagen = UIImage(data: d) ?? im
            f.jpeg = d
        }
        return f
    }
}

/// Todo lo que se edita de una prenda: así puede esperar en «En preparación» sin perder nada.
struct EstadoPrenda {
    var fotos: [Foto] = []
    var tipo = "Sudadera capucha", marca = "", modeloPrenda = "", talla = "", tallaEtiqueta = "", color = "Negro"
    var nota = "9", estado = "Muy bueno", precio = "", precioOrigen = "", paquete = "Pequeño"
    var hayMedidas = false, estampada = false, corte = ""
    var titulo = "", titulos: [String] = [], plantilla = 0, tituloPropio = false, variante = 0
    var revisar: [String] = [], resumen = "", tipoOpciones: [String] = [], vectorPrenda: [Float] = []
    var propuesto: [String: String] = [:]
}

/// Una prenda cuyas fotos ya elegiste: se analiza sola, en orden, mientras eliges las siguientes.
struct EnPreparacion: Identifiable {
    enum Fase { case cargando, esperando, analizando, corte, lista, error }
    var id = UUID()
    var items: [PhotosPickerItem]
    var fase = Fase.cargando
    var fotos: [Foto] = []
    var estado: EstadoPrenda?
    var detalle = "Cargando fotos…"
    var sola: Cuenta?  // en automático: cuenta en la que se guarda el borrador sin más preguntas
    var avisos: [String] = []
}

@MainActor
final class Modelo: ObservableObject {
    @Published var cuentas: [Cuenta] { didSet { guardarCuentas() } }
    @Published var elegida: UUID?
    /// Eliges las fotos, aceptas y la app rellena y guarda en borradores sin preguntar (petición del usuario, 16-12-2026).
    @Published var automatico = UserDefaults.standard.object(forKey: "automatico") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatico, forKey: "automatico") }
    }
    /// Ver cómo ha separado las prendas antes de subir. Apagado: se suben directamente (petición del usuario, 17-12-2026).
    @Published var comprobarGrupos = UserDefaults.standard.bool(forKey: "comprobarGrupos") {
        didSet { UserDefaults.standard.set(comprobarGrupos, forKey: "comprobarGrupos") }
    }
    /// Quitar el fondo que sobra en las fotos con la prenda entera (petición del usuario, 17-12-2026). Encendido de inicio.
    @Published var recortar = UserDefaults.standard.object(forKey: "recortarFotos") as? Bool ?? true {
        didSet { UserDefaults.standard.set(recortar, forKey: "recortarFotos") }
    }
    @Published var fotos: [Foto] = []
    @Published var tipo = "Sudadera capucha"
    @Published var marca = ""
    @Published var modeloPrenda = ""
    @Published var talla = ""          // en letra: es la que va a Vinted
    @Published var tallaEtiqueta = ""  // lo que pone la etiqueta («W32 L30», «42», «M»…)
    @Published var color = "Negro"
    @Published var nota = "9"  // siempre 9 (petición del usuario, 11-12-2026); lo baja él si la prenda lo merece
    @Published var estado = "Muy bueno"
    @Published var precio = ""
    @Published var precioOrigen = ""
    @Published var paquete = "Pequeño"
    @Published var hayMedidas = false
    @Published var corte = ""  // vaqueros: «Skinny», «Slim» o «Baggy» (lo confirmas tú)
    @Published var estampada = false  // camisetas: «Camisetas estampadas» o «Camisetas lisas»
    @Published var titulo = ""
    @Published var titulos: [String] = []
    @Published var plantilla = 0
    @Published var tituloPropio = false  // si escribes el título a mano, se respeta tal cual
    @Published var variante = 0

    @Published var analizando = false
    @Published var revisar: [String] = []
    @Published var resumen = ""
    @Published var tipoOpciones: [String] = []
    private var vectorPrenda: [Float] = []
    private var propuesto: [String: String] = [:]  // lo que propuso la app, para apuntar qué corriges

    @Published var trabajando = false    // solo «Comprobar sesión»
    @Published var mensaje = ""
    @Published var cola: [Encargo] = []
    @Published var colaActiva = false     // subiendo la cola: la pantalla de prenda sigue libre

    @Published var porPublicar = PorPublicar.cargar() {
        didSet { PorPublicar.guardar(porPublicar) }
    }
    @Published var revision: Revision?  // borrador abierto para publicarlo tú

    func abrirBorrador(_ p: PorPublicar) -> Bool {
        guard let c = cuentas.first(where: { $0.id == p.cuenta }) else {
            mensaje = "La cuenta de ese borrador ya no está en la app."
            return false
        }
        cerrarRevision()
        let n = Navegador(almacen: c.almacen)
        revision = Revision(cuenta: c, navegador: n)
        n.abrir("/items/\(p.id)/edit")
        if let i = porPublicar.firstIndex(where: { $0.id == p.id }) { porPublicar[i].abierto = true }
        return true
    }

    /// Abre el borrador y le pone otra prenda: categoría y título. No guarda ni publica: lo haces tú al revisarlo.
    func cambiarPrenda(_ p: PorPublicar, _ v: Variante, _ titulo: String) -> Bool {
        guard abrirBorrador(p), let n = revision?.navegador else { return false }
        revision?.ocupada = true
        revision?.nota = "Cambiando a \(v.nombre)… no toques la página."
        Task {
            var nota = ""
            do {
                try await n.ir("/items/\(p.id)/edit", paso: "Abrir el borrador")
                let mal = try await n.js("return await AV.cambiar(f)", ["f": ["titulo": titulo, "categoria": v.categoria] as [String: Any]],
                                         paso: "Cambiar la prenda", limite: 120) as? [String] ?? ["todo (no se pudo comprobar)"]
                nota = mal.isEmpty ? "Cambiado a \(v.nombre). Revísalo y pulsa «Subir»." : "Cambiado a \(v.nombre), pero revisa: " + mal.joined(separator: ", ") + "."
            } catch {
                nota = "No he podido cambiarlo. " + error.localizedDescription
            }
            guard revision?.navegador === n else { return }  // lo has cerrado
            revision?.ocupada = false
            revision?.nota = nota
        }
        return true
    }

    func cerrarRevision() {
        revision?.navegador.web.removeFromSuperview()
        revision = nil
    }

    func quitarPorPublicar(_ id: String) { porPublicar.removeAll { $0.id == id } }

    private var navegadores: [UUID: Navegador] = [:]
    private var sesiones: [UUID: (miembro: String, borradores: Set<String>)] = [:]  // comprobadas en esta tanda

    init() {
        Modelo.borrarGrandes()
        if let d = UserDefaults.standard.data(forKey: "cuentas"),
           let c = try? JSONDecoder().decode([Cuenta].self, from: d) {
            cuentas = c
        } else {
            cuentas = []
        }
        elegida = cuentas.first?.id
        retomar()
    }

    // MARK: - seguir donde estaba

    private var avances: [UUID: Int] = [:]  // 0–100 de cada prenda que va sola: analizar 20, subir 80

    private func seguirEnFondo(_ id: UUID) {
        avances[id] = avances[id] ?? 0
        Fondo.compartido.empezar()
    }

    private func avanzar(_ id: UUID, _ v: Int) {
        guard let antes = avances[id] else { return }
        avances[id] = max(antes, min(v, 100))
        let listas = avances.values.filter { $0 >= 100 }.count
        Fondo.compartido.progreso(avances.values.reduce(0, +), de: avances.count * 100, "\(listas) de \(avances.count) prendas")
    }

    private func finDelFondo() {
        guard !colaActiva, !preparando, tanda?.fase != .cargando else { return }
        let mias = cola.filter { avances[$0.id] != nil }
        let bien = mias.filter { $0.estado == .guardado }.count
        Fondo.compartido.terminar(guardadas: bien, problemas: avances.count - bien, cortes: preparacion.filter { $0.fase == .corte }.count)
        avances = [:]
        cola.removeAll { $0.estado == .guardado }  // siguen en «Por publicar»
    }

    /// Lo que quedó a medias al cerrarse la app: ya lo aceptaste, así que sigue solo.
    private func retomar() {
        cola = Guardado.encargos()
        let enCola = Set(cola.map(\.id))
        let intentos = UserDefaults.standard.dictionary(forKey: "intentos") as? [String: Int] ?? [:]
        for var p in Guardado.prendas() {
            if enCola.contains(p.id) { Guardado.borrarPrenda(p.id); continue }
            if intentos[p.id.uuidString] ?? 0 >= 3 {  // si analizarla cierra la app, que no pase en cada arranque
                p.fase = .error
                p.detalle = "No he podido analizarla. Quítala y vuelve a elegir sus fotos."
            }
            preparacion.append(p)
        }
        let suben = cola.filter { $0.estado == .autorizado }, faltan = preparacion.filter { $0.fase == .cargando }
        guard !suben.isEmpty || !faltan.isEmpty else { return }
        (suben.map(\.id) + faltan.map(\.id)).forEach(seguirEnFondo)
        mensaje = "Sigo con lo que quedó a medias."
        if !suben.isEmpty { empezarCola() }
        if !faltan.isEmpty { Task { await prepararPendientes() } }
    }

    private func contarIntento(_ id: UUID, _ empieza: Bool) {
        var i = UserDefaults.standard.dictionary(forKey: "intentos") as? [String: Int] ?? [:]
        i[id.uuidString] = empieza ? (i[id.uuidString] ?? 0) + 1 : nil
        UserDefaults.standard.set(i, forKey: "intentos")
    }

    private func guardarCuentas() {
        if let d = try? JSONEncoder().encode(cuentas) { UserDefaults.standard.set(d, forKey: "cuentas") }
    }

    var cuenta: Cuenta? { cuentas.first { $0.id == elegida } }

    func navegador(_ c: Cuenta) -> Navegador {
        if let n = navegadores[c.id] { return n }
        let n = Navegador(almacen: c.almacen)
        navegadores[c.id] = n
        return n
    }

    // MARK: - ficha

    var notaTexto: String {
        let n = nota.trimmingCharacters(in: .whitespaces)
        return n.range(of: #"^\d{1,2}([.,]\d)?$"#, options: .regularExpression) != nil ? n + "/10" : n
    }

    /// «M (W32 L30)»: la letra y, entre paréntesis, lo que pone la etiqueta si es distinto (petición del usuario).
    var tallaTexto: String {
        let l = talla.trimmingCharacters(in: .whitespaces).uppercased()
        let e = tallaEtiqueta.trimmingCharacters(in: .whitespaces)
        return e.isEmpty || e.uppercased() == l ? l : "\(l) (\(e))"
    }

    /// La misma plantilla de descripción que usa AutoVinted en el portátil.
    var descripcion: String {
        var l = (talla + tallaEtiqueta).trimmingCharacters(in: .whitespaces).isEmpty ? [] : ["📐 Talla \(tallaTexto)"]
        l.append("✅ Estado: \(notaTexto)")
        if hayMedidas { l.append("☑️ Medidas en las fotos") }
        l += ["📌 Descuento por lote. Tienes prendas parecidas en mi armario.", "📦 Envío rápido y bien empaquetado.", "",
              "Si tienes alguna duda, escríbeme sin compromiso 😊"]
        return l.joined(separator: "\n")
    }

    var esVaquero: Bool { tipo.hasPrefix("Vaqueros") }

    /// Eliges el corte: Baggy usa los títulos de vaqueros anchos; Slim y Skinny, los de rectos con ese corte.
    func elegirCorte(_ c: String) {
        corte = c
        tipo = c == "Baggy" ? "Vaqueros anchos" : "Vaqueros rectos"
        tituloPropio = false
        recalcular()
    }

    var tipoElegido: TipoPrenda? { Catalogo.actual.tipos.first { $0.nombre == tipo } }
    var precioNumero: Double? { Double(precio.replacingOccurrences(of: ",", with: ".")) }

    /// Precio con estrategia (petición del usuario, 12-12-2026): los precios redondos terminan en ,95
    /// (50 → 49,95; 15 → 14,95). Si ya tiene céntimos, se respeta.
    var precioVinted: Double? {
        guard let p = precioNumero, p > 0 else { return nil }
        guard p == p.rounded(), p >= 2 else { return p }
        return p - 0.05
    }

    static func euros(_ p: Double) -> String { String(format: "%.2f", p).replacingOccurrences(of: ".", with: ",") }

    var faltan: [String] {
        var f: [String] = []
        if cuenta == nil { f.append("cuenta") }
        if fotos.isEmpty { f.append("fotos") }
        if titulo.trimmingCharacters(in: .whitespaces).isEmpty { f.append("título") }
        if talla.trimmingCharacters(in: .whitespaces).isEmpty { f.append("talla") }
        if nota.trimmingCharacters(in: .whitespaces).isEmpty { f.append("nota") }
        if (precioNumero ?? 0) <= 0 { f.append("precio") }
        if esVaquero && corte.isEmpty { f.append("corte (Skinny, Slim o Baggy)") }
        return f
    }

    private func ficha() -> [String: Any] {
        // a Vinted va la letra; en pantalones, si su lista de tallas solo tiene cinturas, se usa la W de la etiqueta
        let tallaVinted = talla.trimmingCharacters(in: .whitespaces).uppercased()
        let alternativa = tipoElegido?.talla == "W" ? (Analizador.cinturaW(tallaEtiqueta).map { "W\($0)" } ?? "") : ""
        // Vinted (12-12-2026) ya no separa camisetas lisas/estampadas ni tipos de camisa: «Camisetas» y «Camisas»
        let categoria = tipoElegido?.categoria ?? []
        return ["titulo": titulo.trimmingCharacters(in: .whitespacesAndNewlines), "descripcion": descripcion,
                "categoria": categoria, "marca": marca.trimmingCharacters(in: .whitespaces),
                "talla": tallaVinted, "tallaAlt": alternativa, "estado": estado, "colores": [color], "precio": precioVinted ?? 0,
                "paquete": paquete, "numFotos": fotos.count]
    }

    // MARK: - fotos

    // MARK: - varias prendas a la vez

    @Published var preparacion: [EnPreparacion] = []
    private var preparando = false

    /// Eliges las fotos de una prenda y ya puedes elegir las de la siguiente: se cargan y analizan solas, una tras otra,
    /// y la primera que esté lista se abre en la ficha.
    func nuevaPrenda(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let p = EnPreparacion(items: items, sola: automatico ? cuenta : nil)
        preparacion.append(p)
        if p.sola != nil { seguirEnFondo(p.id) }
        mensaje = ""
        guard !preparando else { return }
        Task { await prepararPendientes() }
    }

    // MARK: - varias prendas de golpe

    @Published var tanda: Tanda?

    /// Todas las fotos de varias prendas, en tu orden: se cargan, se propone dónde empieza cada una y lo confirmas tú.
    func nuevaTanda(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty, tanda == nil else { return }
        let t = Tanda(total: items.count)
        tanda = t
        mensaje = ""
        if automatico, cuenta != nil { seguirEnFondo(t.id) }
        Task { await cargarTanda(t.id, items) }
    }

    func cancelarTanda() {
        guard let t = tanda else { return }
        avances[t.id] = nil
        tanda = nil
        finDelFondo()
    }

    private func cargarTanda(_ id: UUID, _ items: [PhotosPickerItem]) async {
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = colaActiva || preparando }
        var rasgos: [RasgosFoto] = []
        var completa = true
        for item in items {
            guard tanda?.id == id else { return }  // la has cancelado
            let d = try? await item.loadTransferable(type: Data.self)
            let r = await Task.detached(priority: .userInitiated) { () -> (Foto, UIImage, RasgosFoto?)? in
                guard let d, let im = UIImage(data: d), let derecha = Modelo.reducir(im), var f = Foto(original: derecha) else { return nil }
                f.grande = Modelo.guardarGrande(d)
                f.recorte = derecha.cgImage.flatMap { Recorte.propuesto($0) }
                let e = 240 / max(derecha.size.width, derecha.size.height, 1)
                let mini = derecha.preparingThumbnail(of: CGSize(width: derecha.size.width * e, height: derecha.size.height * e)) ?? f.imagen
                let rasgo = derecha.cgImage.flatMap { try? Analizador.compartido().rasgosSeparar($0) }
                return (f, mini, rasgo)
            }.value
            guard tanda?.id == id else { return }
            if let r {
                tanda?.fotos.append(r.0)
                tanda?.miniaturas.append(r.1)
                if let x = r.2 { rasgos.append(x) } else { completa = false }
            } else {
                tanda?.sinAbrir += 1
            }
            tanda?.hechas += 1
            avanzar(id, (tanda?.hechas ?? 0) * 100 / max(items.count, 1))
        }
        guard tanda?.id == id else { return }
        guard tanda?.fotos.isEmpty == false else {
            cancelarTanda()
            mensaje = "No se han podido abrir esas fotos."
            return
        }
        tanda?.inicios = completa ? Set(Separador.inicios(rasgos)) : [0]  // sin visión: las separas tú
        avances[id] = nil
        if automatico, cuenta != nil, completa, !comprobarGrupos, tanda?.grupos.contains(where: { $0.count > 20 }) == false {
            let sinAbrir = tanda?.sinAbrir ?? 0
            confirmarTanda()  // directo a borradores
            if sinAbrir > 0 { mensaje = "\(sinAbrir) fotos no se han podido abrir: revisa a qué prenda le faltan." }
            return
        }
        tanda?.fase = .revisar
        finDelFondo()
    }

    /// La foto i empieza una prenda nueva, o deja de empezarla (se junta con la anterior).
    func alternarInicio(_ i: Int) {
        guard i > 0, let t = tanda else { return }
        if t.inicios.contains(i) { tanda?.inicios.remove(i) } else { tanda?.inicios.insert(i) }
    }

    /// En una foto suelta: la recortada o la original.
    func alternarRecorte(_ i: Int) {
        guard let t = tanda else { return }
        if t.enteras.contains(i) { tanda?.enteras.remove(i) } else { tanda?.enteras.insert(i) }
    }

    func confirmarTanda() {
        guard var t = tanda else { return }
        for i in t.fotos.indices where !recortar || t.enteras.contains(i) { t.fotos[i].recorte = nil }
        for g in t.grupos {
            var p = EnPreparacion(items: [], fotos: Array(t.fotos[g]), detalle: "En espera", sola: automatico ? cuenta : nil)
            p.fotos = Guardado.guardarPrenda(p)  // desde aquí, aunque se cierre la app no se pierde
            preparacion.append(p)
            if p.sola != nil { seguirEnFondo(p.id) }
        }
        tanda = nil
        guard !preparando else { return }
        Task { await prepararPendientes() }
    }

    private func prepararPendientes() async {
        preparando = true
        UIApplication.shared.isIdleTimerDisabled = true
        while let i = preparacion.firstIndex(where: { $0.fase == .cargando }) {
            let id = preparacion[i].id
            var fotosNuevas = preparacion[i].fotos  // las de una tanda ya vienen cargadas
            for item in preparacion[i].items {
                guard let d = try? await item.loadTransferable(type: Data.self), let im = UIImage(data: d),
                      let derecha = Modelo.reducir(im), var f = Foto(original: derecha) else { continue }
                f.grande = Modelo.guardarGrande(d)
                if recortar, let cg = derecha.cgImage {
                    f.recorte = await Task.detached(priority: .userInitiated) { Recorte.propuesto(cg) }.value
                }
                fotosNuevas.append(f)
            }
            guard let k = preparacion.firstIndex(where: { $0.id == id }) else { continue }
            preparacion[k].fotos = fotosNuevas
            if !preparacion[k].items.isEmpty, !fotosNuevas.isEmpty {
                fotosNuevas = Guardado.guardarPrenda(preparacion[k])
                preparacion[k].fotos = fotosNuevas
            }
            preparacion[k].items = []
            if fotosNuevas.isEmpty {
                preparacion[k].fase = .error; preparacion[k].detalle = "No se han podido abrir las fotos"; continue
            }
            preparacion[k].fase = .analizando
            preparacion[k].detalle = "Analizando \(fotosNuevas.count) fotos…"
            let imagenes = fotosNuevas.compactMap { f in f.original.cgImage.map { Imagen(cg: $0, grande: f.grande) } }
            avanzar(id, 5)
            contarIntento(id, true)
            let resultado = await Task.detached(priority: .userInitiated) { () -> Result<Propuesta, Error> in
                Result(catching: { try Analizador.compartido().analizar(imagenes) })
            }.value
            contarIntento(id, false)
            avanzar(id, 20)
            guard let k2 = preparacion.firstIndex(where: { $0.id == id }) else { continue }
            switch resultado {
            case .success(let p):
                // se calcula la ficha sin tocar la que estás editando
                let tuya = estadoActual
                estadoActual = EstadoPrenda(fotos: fotosNuevas)
                aplicar(p)
                if let c = preparacion[k2].sola {  // en automático: directa a la cola y a borradores
                    let avisos = completarSola(p)
                    if esVaquero && corte.isEmpty {  // no lo pone la etiqueta: lo eliges tú y las demás siguen
                        preparacion[k2].estado = estadoActual
                        preparacion[k2].avisos = avisos
                        preparacion[k2].fase = .corte
                        estadoActual = tuya
                        avances[id] = nil
                        continue
                    }
                    encolarSola(id, c, avisos)
                    estadoActual = tuya
                    preparacion.remove(at: k2)
                    continue
                }
                preparacion[k2].estado = estadoActual
                estadoActual = tuya
                preparacion[k2].fase = .lista
                preparacion[k2].detalle = String(format: "Lista (%.0f s)", p.segundos)
            case .failure(let e):
                preparacion[k2].estado = EstadoPrenda(fotos: fotosNuevas)
                preparacion[k2].fase = .lista
                preparacion[k2].detalle = "Sin análisis (\(e.localizedDescription)): rellénala a mano"
            }
            if fotos.isEmpty { abrirSiguiente() }
        }
        UIApplication.shared.isIdleTimerDisabled = colaActiva
        preparando = false
        if tanda == nil { Modelo.borrarGrandes() }
        finDelFondo()
    }

    /// La ficha abierta, a la cola y a borradores.
    private func encolarSola(_ id: UUID, _ c: Cuenta, _ avisos: [String]) {
        var f = ficha()
        f["tolerar"] = true
        f["memo"] = memo()
        let e = Encargo(id: id, cuenta: c, ficha: f, fotos: fotos.map(\.jpeg), portada: Modelo.miniatura(fotos[0].imagen),
                        titulo: f["titulo"] as? String ?? "", talla: talla, avisos: avisos, estado: .autorizado, detalle: "En espera")
        cola.append(e)
        Guardado.guardar(e)
        Guardado.borrarPrenda(id)
        empezarCola()
    }

    func responderCorte(_ id: UUID, _ c: String) {
        guard let i = preparacion.firstIndex(where: { $0.id == id && $0.fase == .corte }),
              let e = preparacion[i].estado, let cuenta = preparacion[i].sola else { return }
        let avisos = preparacion[i].avisos, tuya = estadoActual
        preparacion.remove(at: i)
        estadoActual = e
        elegirCorte(c)
        seguirEnFondo(id)
        avanzar(id, 20)
        encolarSola(id, cuenta, avisos)
        estadoActual = tuya
    }

    // MARK: - aprender de tus cambios

    /// Lo que hará falta para comparar después (no se sube a Vinted).
    private func memo() -> [String: Any] {
        ["tipo": tipo, "corte": corte, "etiqueta": tallaEtiqueta, "clase": tipoElegido?.talla ?? "",
         "opciones": tipoOpciones, "marca": marca, "modelo": modeloPrenda, "tallas": talla + " " + tallaEtiqueta, "color": color,
         "vector": vectorPrenda.withUnsafeBytes { Data($0) }.base64EncodedString()]
    }

    private func recordar(_ borrador: String, _ e: Encargo, _ d: [String: Any]) {
        guard let m = e.ficha["memo"] as? [String: Any] else { return }
        var r = Registro(id: borrador, cuenta: e.cuenta.id, puesto: FichaVinted(d))
        r.tipo = m["tipo"] as? String ?? ""
        r.corte = m["corte"] as? String ?? ""
        r.etiqueta = m["etiqueta"] as? String ?? ""
        r.clase = m["clase"] as? String ?? ""
        let v = Data(base64Encoded: m["vector"] as? String ?? "") ?? Data()
        var numeros = [Float](repeating: 0, count: v.count / 4)
        _ = numeros.withUnsafeMutableBytes { v.copyBytes(to: $0) }
        r.vector = numeros
        Aprendido.guardar(r)
    }

    @Published var mirando = false

    /// Vuelve a leer los anuncios que subió la app para ver qué has cambiado. Va en otra página: no toca la que tengas abierta.
    func mirarCambios(todos: Bool = false) async {
        func ocupada() -> Bool { colaActiva || preparando || tanda != nil }
        guard !mirando, !ocupada() else { return }
        let lista = Aprendido.porMirar(todos: todos).prefix(todos ? 40 : 8)
        guard !lista.isEmpty else { return }
        mirando = true
        var navs: [UUID: Navegador] = [:]
        let tipos = Catalogo.actual.tipos.map { (nombre: $0.nombre, hoja: $0.categoria.last ?? "") }
        for r in lista {
            if ocupada() || UIApplication.shared.applicationState == .background { break }
            guard let c = cuentas.first(where: { $0.id == r.cuenta }) else { continue }
            let n = navs[c.id] ?? Navegador(almacen: c.almacen)
            navs[c.id] = n
            guard let d = try? await n.datosBorrador(r.id) else { break }  // sin sesión, verificación…: ya lo mirará otro día
            let f = FichaVinted(d)
            Aprendido.mirar(r.id, f, tipo: Lecciones.tipo(categoria: f.categoria, antes: r.tipo, tipos: tipos))
        }
        navs.values.forEach { $0.web.removeFromSuperview() }
        mirando = false
    }

    /// Cambia la propuesta según lo que has corregido antes. Devuelve qué ha cambiado.
    private func usarLoAprendido() -> [String] {
        let rs = Aprendido.registros
        guard rs.contains(where: { $0.ahora != nil }) else { return [] }
        var hecho: [String] = []
        if let t = Lecciones.parecidas(rs, propuesto: tipo, vector: vectorPrenda, puesto: { $0.tipo }, ahora: { $0.ahora == nil ? nil : $0.tipoAhora }) {
            tipo = t; hecho.append("tipo")
        }
        if let x = Lecciones.marca(rs, propuesta: marca) { marca = x; hecho.append("marca") }
        if let x = Lecciones.talla(rs, etiqueta: tallaEtiqueta, clase: tipoElegido?.talla ?? "", marca: marca), x != talla { talla = x; hecho.append("talla") }
        if let x = Lecciones.parecidas(rs, propuesto: color, vector: vectorPrenda, puesto: { $0.puesto.color }, ahora: { $0.ahora?.color }),
           Catalogo.actual.colores.contains(x) { color = x; hecho.append("color") }
        return hecho
    }

    /// Automático: lo que faltaría por elegir a mano. Devuelve lo que conviene mirar en el borrador. Lo que no se ve en
    /// las fotos (talla, marca) no se inventa: queda vacío y se avisa.
    private func completarSola(_ p: Propuesta) -> [String] {
        if p.tipo == nil, let t = p.tipoOpciones.first?.nombre { tipo = t }
        if esVaquero {
            // solo si lo pone la etiqueta; si no, se pregunta (petición del usuario, 17-12-2026)
            if let c = ["skinny": "Skinny", "slim": "Slim", "ancho": "Baggy"][p.corteEtiqueta ?? ""] { elegirCorte(c) }
        } else if p.tipo == nil {
            recalcular()
        }
        var a = ["tipo", "marca", "talla", "color", "modelo"].filter { p.revisar[$0] != nil }
        if talla.isEmpty, let k = a.firstIndex(of: "talla") { a[k] = "talla (no se lee)" }
        if marca.isEmpty, let k = a.firstIndex(of: "marca") { a[k] = "marca (no se ve)" }
        return a
    }

    nonisolated static func miniatura(_ im: UIImage) -> UIImage {
        let e = 240 / max(im.size.width, im.size.height, 1)
        return im.preparingThumbnail(of: CGSize(width: im.size.width * e, height: im.size.height * e)) ?? im
    }

    /// Abre en la ficha una prenda ya analizada (la que eliges, o la primera lista).
    func abrirSiguiente(_ id: UUID? = nil) {
        guard let i = preparacion.firstIndex(where: { $0.fase == .lista && (id == nil || $0.id == id) }),
              let e = preparacion[i].estado else { return }
        if !fotos.isEmpty { dejarParaLuego() }  // la que estabas editando vuelve a la lista, con tus cambios
        guard let j = preparacion.firstIndex(where: { $0.id == preparacion[i].id }) else { return }
        Guardado.borrarPrenda(preparacion[j].id)  // ahora la llevas tú
        preparacion.remove(at: j)
        estadoActual = e
        mensaje = "Revisa la ficha y añádela a la cola."
    }

    /// Devuelve la prenda de la ficha a «En preparación» tal como la tienes.
    func dejarParaLuego() {
        guard !fotos.isEmpty else { return }
        var p = EnPreparacion(items: [])
        p.fotos = fotos
        p.estado = estadoActual
        p.fase = .lista
        p.detalle = "Lista · con tus cambios"
        preparacion.insert(p, at: 0)
        estadoActual = EstadoPrenda()
    }

    func quitarDePreparacion(_ id: UUID) {
        guard preparacion.contains(where: { $0.id == id && $0.fase != .analizando }) else { return }
        preparacion.removeAll { $0.id == id }
        Guardado.borrarPrenda(id)
        contarIntento(id, false)
        avances[id] = nil
    }

    var estadoActual: EstadoPrenda {
        get {
            EstadoPrenda(fotos: fotos, tipo: tipo, marca: marca, modeloPrenda: modeloPrenda, talla: talla, tallaEtiqueta: tallaEtiqueta,
                         color: color, nota: nota, estado: estado, precio: precio, precioOrigen: precioOrigen, paquete: paquete,
                         hayMedidas: hayMedidas, estampada: estampada, corte: corte, titulo: titulo, titulos: titulos, plantilla: plantilla,
                         tituloPropio: tituloPropio, variante: variante, revisar: revisar, resumen: resumen,
                         tipoOpciones: tipoOpciones, vectorPrenda: vectorPrenda, propuesto: propuesto)
        }
        set {
            fotos = newValue.fotos; tipo = newValue.tipo; marca = newValue.marca; modeloPrenda = newValue.modeloPrenda
            talla = newValue.talla; tallaEtiqueta = newValue.tallaEtiqueta; color = newValue.color; nota = newValue.nota
            estado = newValue.estado; precio = newValue.precio; precioOrigen = newValue.precioOrigen; paquete = newValue.paquete
            hayMedidas = newValue.hayMedidas; estampada = newValue.estampada; corte = newValue.corte; titulo = newValue.titulo; titulos = newValue.titulos
            plantilla = newValue.plantilla; tituloPropio = newValue.tituloPropio; variante = newValue.variante
            revisar = newValue.revisar; resumen = newValue.resumen; tipoOpciones = newValue.tipoOpciones
            vectorPrenda = newValue.vectorPrenda
            propuesto = newValue.propuesto
        }
    }

    nonisolated private static var carpetaGrandes: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lectura", isDirectory: true)
    }

    /// Copia temporal de tu foto tal cual, solo dentro del iPhone: nunca se sube.
    nonisolated static func guardarGrande(_ d: Data) -> URL? {
        try? FileManager.default.createDirectory(at: carpetaGrandes, withIntermediateDirectories: true)
        let u = carpetaGrandes.appendingPathComponent(UUID().uuidString)
        return (try? d.write(to: u)) == nil ? nil : u
    }

    nonisolated static func borrarGrandes() { try? FileManager.default.removeItem(at: carpetaGrandes) }

    /// 2048 px como máximo: igual que la app web. Aplica la orientación de la cámara y quita la ubicación.
    nonisolated static func reducir(_ im: UIImage) -> UIImage? {
        let lado = max(im.size.width, im.size.height)
        guard lado > 0 else { return nil }
        let f = min(1, 2048 / lado)
        let t = CGSize(width: (im.size.width * f).rounded(), height: (im.size.height * f).rounded())
        let formato = UIGraphicsImageRendererFormat()
        formato.scale = 1
        formato.opaque = true
        return UIGraphicsImageRenderer(size: t, format: formato).image { _ in im.draw(in: CGRect(origin: .zero, size: t)) }
    }

    // MARK: - análisis en el iPhone

    func analizar() async {
        guard !fotos.isEmpty else { return }
        analizando = true
        mensaje = "Analizando \(fotos.count) fotos en el iPhone…"
        let imagenes = fotos.compactMap { f in f.original.cgImage.map { Imagen(cg: $0, grande: f.grande) } }
        do {
            let p = try await Task.detached(priority: .userInitiated) {
                try Analizador.compartido().analizar(imagenes)
            }.value
            aplicar(p)
            mensaje = String(format: "Análisis hecho en %.0f s. Revisa la ficha antes de preparar.", p.segundos)
        } catch {
            mensaje = "No he podido analizar las fotos (\(error.localizedDescription)). Rellena la ficha a mano."
        }
        analizando = false
    }

    private func aplicar(_ p: Propuesta) {
        guard p.orden.count == fotos.count else { return }
        var nuevas: [Foto] = []
        for i in p.orden {
            // solo giros de 90° (el enderezado fino recortaba y parecía un zoom; el usuario no lo quiere, 13-12-2026) y,
            // si lo tienes encendido, el recorte del fondo que sobra
            var f = fotos[i].girada(p.giros[i], inclinacion: 0)
            f.giroPropuesto = f.giro
            f.vista = p.vistas[i]
            f.lectura = p.lecturas[i]
            nuevas.append(f)
        }
        fotos = nuevas
        if let t = p.tipo { tipo = t }
        tipoOpciones = p.tipoOpciones.map(\.nombre)
        marca = p.marca
        modeloPrenda = p.modelo
        talla = p.talla
        tallaEtiqueta = p.tallaEtiqueta
        if !p.color.isEmpty { color = p.color }
        hayMedidas = p.hayMedidas
        estampada = p.estampada
        // corte de vaqueros: solo se propone si lo pone la etiqueta («slim fit», «skinny»…); si no, lo eliges tú
        // (tus fotos desde abajo hacen que cualquier vaquero parezca ancho)
        corte = ""  // el corte de los vaqueros lo eliges tú (Skinny, Slim o Baggy)
        if esVaquero && !corte.isEmpty { tipo = corte == "Baggy" ? "Vaqueros anchos" : "Vaqueros rectos" }
        vectorPrenda = p.vectorPrenda
        let aprendido = usarLoAprendido()
        nota = "9"
        estado = "Muy bueno"
        paquete = "Pequeño"
        variante = 0
        tituloPropio = false
        precio = ""
        precioOrigen = ""
        recalcular()
        revisar = ["tipo", "marca", "modelo", "talla", "color", "portada", "paquete"].compactMap { p.revisar[$0] }
        resumen = [p.marcaOrigen.isEmpty ? nil : "Marca: \(p.marcaOrigen)",
                   p.tipoSeguro ? "Tipo seguro" : "Tipo por revisar",
                   aprendido.isEmpty ? nil : "Según tus cambios anteriores: " + aprendido.joined(separator: ", ")].compactMap { $0 }.joined(separator: " · ")
        propuesto = camposComparables()
    }

    private func camposComparables() -> [String: String] {
        let giradas = fotos.filter { $0.giro != $0.giroPropuesto }.count
        return ["Tipo": esVaquero ? "Vaqueros" : tipo,  // el corte lo eliges siempre tú: no cuenta como corrección
                "Marca": marca, "Modelo": modeloPrenda, "Talla": talla, "Talla de la etiqueta": tallaEtiqueta, "Color": color,
                "Precio": precioOrigen == "Puesto por ti" ? precio : "automático",
                "Título": tituloPropio ? "escrito a mano" : "versión \(plantilla + 1)",
                "Giro de fotos": giradas == 0 ? "" : "\(giradas) giradas a mano"]
    }

    /// Título y precio según la ficha actual. Lo que escribes tú (título o precio) no se toca.
    func recalcular() {
        // solo tus títulos de la academia: sin añadir cortes ni otros detalles
        titulos = Titulos.variantes(tipo: tipo, marca: marca, modelo: modeloPrenda, talla: talla + " " + tallaEtiqueta, colores: [color], corte: esVaquero ? corte : nil)
        if !tituloPropio, !titulos.isEmpty {
            // el 1.º título de la academia, salvo que la prenda encaje claramente mejor con otro de ellos
            let academia = Datos.actual.plantillas[tipo] ?? []
            // solo los títulos ganadores de la academia del tipo y EN SU ORDEN, tal cual (14-12-2026): primero el 1.º;
            // «Otra versión» pasa al 2.º y al 3.º. La app no elige ni reordena.
            let k = 0
            var i = 0
            if academia.indices.contains(k) {
                let t = Titulos.adaptar(academia[k], tipo: tipo, marca: marca, modelo: modeloPrenda, talla: talla + " " + tallaEtiqueta,
                                        colores: [color], corte: esVaquero ? corte : nil)
                i = titulos.firstIndex(of: t) ?? 0
            }
            plantilla = i
            titulo = titulos[i]
        }
        if precioOrigen != "Puesto por ti" {
            let (p, origen) = Titulos.precio(tipo: tipo, marca: marca)
            precio = p >= 2 ? Modelo.euros(Double(p) - 0.05) : String(p)  // 15 → 14,95
            precioOrigen = "Orientativo: " + origen
        }
    }

    func usarPlantilla(_ i: Int) {
        guard titulos.indices.contains(i) else { return }
        plantilla = i
        tituloPropio = false
        titulo = titulos[i]
    }

    func otraVersion() {
        guard !titulos.isEmpty else { return }
        usarPlantilla((plantilla + 1) % titulos.count)
    }

    func girar(_ id: UUID, _ grados: Int) {
        guard let i = fotos.firstIndex(where: { $0.id == id }) else { return }
        invalidar()
        fotos[i] = fotos[i].girada(fotos[i].giro + grados)
    }

    func quitarInclinacion(_ id: UUID) {
        guard let i = fotos.firstIndex(where: { $0.id == id }) else { return }
        fotos[i] = fotos[i].girada(fotos[i].giro, inclinacion: 0)
    }

    func quitarRecorte(_ id: UUID) {
        guard let i = fotos.firstIndex(where: { $0.id == id }) else { return }
        fotos[i].recorte = nil
        fotos[i] = fotos[i].girada(fotos[i].giro)
    }

    func hacerPortada(_ id: UUID) {
        guard let i = fotos.firstIndex(where: { $0.id == id }), i > 0 else { return }
        invalidar()
        fotos.insert(fotos.remove(at: i), at: 0)
    }

    func alFinal(_ id: UUID) {
        guard let i = fotos.firstIndex(where: { $0.id == id }) else { return }
        invalidar()
        fotos.append(fotos.remove(at: i))
    }

    // MARK: - cola de prendas

    /// Ya no hay que «preparar» antes de añadir: se conserva por compatibilidad con las vistas.
    func invalidar() {}

    /// Guarda una copia de la prenda tal como está (fotos, ficha, cuenta) y deja la pantalla libre para la siguiente.
    func anadirACola() {
        guard let c = cuenta, faltan.isEmpty, !fotos.isEmpty else { return }
        var f = ficha()
        f["memo"] = memo()
        Correcciones.anotar(propuesto: propuesto, tuyo: camposComparables())
        cola.append(Encargo(cuenta: c, ficha: f, fotos: fotos.map(\.jpeg), portada: fotos[0].imagen,
                            titulo: f["titulo"] as? String ?? "", talla: talla))
        if let e = cola.last { Guardado.guardar(e) }
        limpiarPrenda()
        mensaje = "Añadida a la cola."
        abrirSiguiente()
        if fotos.isEmpty { mensaje = preparacion.isEmpty ? "Añadida a la cola. Elige las fotos de la siguiente prenda."
                                                         : "Añadida a la cola. La siguiente se abrirá en cuanto esté analizada." }
    }

    func limpiarPrenda() {
        fotos = []; revisar = []; resumen = ""; tipoOpciones = []; vectorPrenda = []; propuesto = [:]
        marca = ""; modeloPrenda = ""; talla = ""; tallaEtiqueta = ""; titulo = ""; titulos = []
        tituloPropio = false; corte = ""; precio = ""; precioOrigen = ""; nota = "9"; estado = "Muy bueno"; paquete = "Pequeño"
    }

    func quitarDeCola(_ id: UUID) {
        guard cola.contains(where: { $0.id == id && $0.estado != .subiendo }) else { return }
        cola.removeAll { $0.id == id }
        Guardado.borrarEncargo(id)
        avances[id] = nil
    }

    var pendientes: [Encargo] { cola.filter { $0.estado == .pendiente || $0.estado == .error } }

    /// Tu único toque: autoriza guardar en borradores todas las prendas pendientes de la cola.
    /// Cada una se rellena y se comprueba campo por campo; si algo no coincide, esa no se guarda.
    func subirCola() {
        for i in cola.indices where cola[i].estado == .pendiente || cola[i].estado == .error {
            cola[i].estado = .autorizado
            cola[i].detalle = "En espera"
            cola[i].pasos = []
            cola[i].repetida = 0
            Guardado.actualizar(cola[i])
            avances[cola[i].id] = nil
            seguirEnFondo(cola[i].id)
        }
        empezarCola()
    }

    private func empezarCola() {
        guard !colaActiva else { return }
        colaActiva = true
        Task { await procesarCola() }
    }

    /// Termina la que se está subiendo y deja las demás pendientes.
    func pararCola() {
        for i in cola.indices where cola[i].estado == .autorizado {
            cola[i].estado = .pendiente
            cola[i].detalle = "Pendiente"
            Guardado.actualizar(cola[i])
            avances[cola[i].id] = nil
        }
    }

    private func procesarCola() async {
        colaActiva = true
        UIApplication.shared.isIdleTimerDisabled = true  // que no se apague la pantalla a mitad
        while let i = cola.firstIndex(where: { $0.estado == .autorizado }) {
            let id = cola[i].id
            cola[i].estado = .subiendo
            cola[i].detalle = "Subiendo…"
            let salidas = Fondo.compartido.salidas
            let anotar: (String, Bool, String) -> Void = { [weak self] n, ok, d in
                guard let self, let k = self.cola.firstIndex(where: { $0.id == id }) else { return }
                self.cola[k].pasos.append(Paso(nombre: n, ok: ok, detalle: d))
            }
            do {
                let borrador = try await subir(cola[i], anotar)
                if let k = cola.firstIndex(where: { $0.id == id }) {
                    cola[k].estado = .guardado
                    cola[k].fotos = []  // ya están en Vinted: se libera la memoria
                    cola[k].detalle = cola[k].avisos.isEmpty ? "En borradores" : "En borradores · mira: " + cola[k].avisos.joined(separator: ", ")
                    let e = cola[k]
                    porPublicar.removeAll { $0.id == borrador }
                    porPublicar.append(PorPublicar(id: borrador, cuenta: e.cuenta.id, titulo: e.titulo, talla: e.talla, avisos: e.avisos,
                                                   portada: Modelo.miniatura(e.portada).jpegData(compressionQuality: 0.7) ?? Data(),
                                                   datos: (e.ficha["memo"] as? [String: Any]).flatMap { DatosPrenda($0) }))
                    Guardado.actualizar(cola[k])  // ya está en Vinted: se borra la copia
                }
                avanzar(id, 100)
            } catch {
                let f = error as? Fallo
                sesiones = [:]  // tras un fallo se vuelve a comprobar todo
                anotar(f?.paso ?? "Error", false, f?.texto ?? error.localizedDescription)
                if let k = cola.firstIndex(where: { $0.id == id }) {
                    cola[k].detalle = f?.localizedDescription ?? error.localizedDescription
                    if Fondo.compartido.salidas != salidas, cola[k].repetida < 2 {
                        // saliste de la app a mitad: seguramente la paró el iPhone, así que se repite al volver
                        cola[k].repetida += 1
                        cola[k].estado = .autorizado
                        cola[k].detalle = "Se repite al abrir la app"
                        Guardado.actualizar(cola[k])
                        while UIApplication.shared.applicationState == .background { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                    } else {
                        cola[k].estado = .error
                        Guardado.actualizar(cola[k])
                        avanzar(id, 100)
                    }
                }
            }
        }
        UIApplication.shared.isIdleTimerDisabled = preparando
        colaActiva = false
        sesiones = [:]
        let hechas = cola.filter { $0.estado == .guardado }.count, mal = cola.filter { $0.estado == .error }.count
        mensaje = mal == 0 ? "Cola terminada: \(hechas) en borradores." : "Cola terminada: \(hechas) guardadas, \(mal) con problemas (míralas en la cola)."
        finDelFondo()
    }

    /// Una prenda: cuenta correcta → sin duplicados → formulario → comprobación → «Guardar borrador» → confirmar en el perfil.
    private func subir(_ e: Encargo, _ anotar: @escaping (String, Bool, String) -> Void) async throws -> String {
        let c = e.cuenta, f = e.ficha
        let n = navegador(c)
        let miembro: String, previos: Set<String>
        if let s = sesiones[c.id] {  // ya comprobada en esta tanda: ahorra abrir el perfil en cada prenda
            miembro = s.miembro
            previos = s.borradores
        } else {
            miembro = try await comprobarCuenta(c, n)
            previos = try await n.borradores(de: miembro)
        }
        anotar("Cuenta", true, c.nombre)
        // dos prendas distintas pueden llevar el mismo título de la academia: solo es un duplicado si es la MISMA
        // prenda (misma portada) y su borrador sigue ahí
        let huella = c.nombre.lowercased() + ":" + (e.fotos.first.map(Modelo.huella) ?? "")
        var guardadas = UserDefaults.standard.dictionary(forKey: "guardadas") as? [String: String] ?? [:]
        if let d = guardadas[huella], previos.contains(d) {
            throw Fallo(paso: "Buscar duplicados", texto: "esta prenda ya está en borradores (\(d)). No he guardado otra.")
        }
        if let antes = e.antesDePulsar {
            // en el intento anterior se pulsó «Guardar borrador»: si ya aparece, no se repite
            for id in previos.subtracting(antes).subtracting(guardadas.values) {
                let d = try await n.datosBorrador(id)
                guard d["titulo"] as? String == e.titulo else { continue }
                if d["fotos"] as? Int == f["numFotos"] as? Int {
                    anotar("Borrador confirmado", true, "ya se guardó antes de cortarse")
                    recordar(id, e, d)
                    guardadas[huella] = id
                    UserDefaults.standard.set(guardadas, forKey: "guardadas")
                    sesiones[c.id] = (miembro, previos)
                    return id
                }
                throw Fallo(paso: "Buscar duplicados", texto: "el intento anterior sí dejó un borrador con ese título (\(id)). Míralo en Vinted; no he guardado otro.")
            }
            if let i = cola.firstIndex(where: { $0.id == e.id }) { cola[i].antesDePulsar = nil }
        }
        avanzar(e.id, 30)
        let est = try await n.ir("/items/new", paso: "Abrir «Subir artículo»")
        guard est["formulario"] as? Bool == true else {
            throw Fallo(paso: "Abrir «Subir artículo»", texto: "el formulario no aparece (\(est["url"] as? String ?? ""))")
        }
        for (i, jpeg) in e.fotos.enumerated() {
            _ = try await n.js("return AV.foto(datos, nombre)",
                               ["datos": jpeg.base64EncodedString(), "nombre": String(format: "%02d.jpg", i + 1)],
                               paso: "Pasar la foto \(i + 1)")
        }
        avanzar(e.id, 35)
        let partes = e.fotos.count + 11  // fotos y campos: avance real, para que el iPhone vea que no está parada
        let vigia = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if let v = (try? await n.web.evaluateJavaScript("window.AV ? AV.avance() : 0")) as? Int {
                    self?.avanzar(e.id, 35 + min(v, partes) * 45 / partes)
                }
            }
        }
        defer { vigia.cancel() }
        guard let r = try await n.js("return await AV.rellenar(f)", ["f": f], paso: "Rellenar", limite: 600) as? [String: Any] else {
            throw Fallo(paso: "Rellenar", texto: "Vinted no ha respondido")
        }
        for p in r["pasos"] as? [[String: Any]] ?? [] {
            anotar(p["nombre"] as? String ?? "", p["ok"] as? Bool ?? false, p["detalle"] as? String ?? "")
        }
        try await n.revisar(paso: "Después de rellenar")
        var fallos = r["fallos"] as? [String] ?? ["fotos (no se pudo comprobar)"]
        if f["tolerar"] as? Bool == true {
            let leves = fallos.filter { x in !["fotos", "título", "descripción"].contains { x.hasPrefix($0) } }
            fallos.removeAll { leves.contains($0) }
            if let k = cola.firstIndex(where: { $0.id == e.id }) {
                for x in leves where !cola[k].avisos.contains(where: { $0.hasPrefix(x) }) { cola[k].avisos.append(x) }
            }
        }
        guard fallos.isEmpty else {
            throw Fallo(paso: "Comprobar el formulario", texto: "no quedó bien: " + fallos.joined(separator: ", ") + ". No he guardado esta.")
        }
        // autorizado por tu toque al aceptar las fotos o en «Subir a borradores»: se pulsa una sola vez
        if let k = cola.firstIndex(where: { $0.id == e.id }) {
            cola[k].antesDePulsar = previos
            Guardado.actualizar(cola[k])  // si se corta justo ahora, al volver se sabrá que ya se pulsó
        }
        avanzar(e.id, 85)
        _ = try await n.js("return AV.guardarBorrador(f)", ["f": f], paso: "Pulsar «Guardar borrador»")
        anotar("«Guardar borrador» pulsado", true, "")
        var espera = 0  // Vinted sale del formulario cuando ha guardado
        while (n.web.url?.path ?? "").hasPrefix("/items/new") && espera < 60 {
            try await n.pausa(0.5)
            espera += 1
        }
        if (n.web.url?.path ?? "").hasPrefix("/items/new") {
            try await n.revisar(paso: "Esperar a Vinted")
            throw Fallo(paso: "Esperar a Vinted", texto: "sigue en el formulario 30 segundos después. Mira la pestaña Vinted antes de reintentar.")
        }
        try await n.pausa(2)
        for _ in 0..<3 {
            let nuevos = try await n.borradores(de: miembro).subtracting(previos)
            for id in nuevos {
                let d = try await n.datosBorrador(id)
                if d["titulo"] as? String == e.titulo, d["fotos"] as? Int == f["numFotos"] as? Int {
                    let rotas = try await n.js("return await AV.fotosRotas()", paso: "Comprobar las fotos guardadas") as? Int ?? 0
                    anotar("Borrador confirmado", rotas == 0, rotas == 0 ? "\(e.fotos.count) fotos" : "hay fotos que no cargan")
                    if rotas > 0, let k = cola.firstIndex(where: { $0.id == e.id }) { cola[k].avisos.insert("FOTOS: alguna no carga", at: 0) }
                    guardadas[huella] = id
                    UserDefaults.standard.set(guardadas, forKey: "guardadas")
                    recordar(id, e, d)
                    sesiones[c.id] = (miembro, previos.union(nuevos))
                    return id
                }
            }
            try await n.pausa(4)
        }
        throw Fallo(paso: "Confirmar en el perfil", texto: "Vinted salió del formulario, pero no encuentro el borrador. Míralo en tu perfil antes de reintentar.")
    }

    nonisolated private static func huella(_ d: Data) -> String {
        SHA256.hash(data: d).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private func comprobarCuenta(_ c: Cuenta, _ n: Navegador) async throws -> String {
        let (usuario, id) = try await n.cuentaAbierta()
        guard usuario.lowercased() == c.nombre.lowercased() else {
            throw Fallo(paso: "Comprobar la cuenta", texto: "está abierta la sesión de «\(usuario)» y esperaba «\(c.nombre)». No he hecho nada.")
        }
        return id
    }

    func comprobarSesion() async {
        guard let c = cuenta, !colaActiva else { return }
        trabajando = true
        mensaje = "Comprobando \(c.nombre)…"
        do {
            _ = try await comprobarCuenta(c, navegador(c))
            mensaje = "Sesión correcta: \(c.nombre)"
        } catch {
            mensaje = error.localizedDescription
        }
        trabajando = false
    }
}

/// Una prenda en la cola: copia de la ficha y de las fotos en el momento de añadirla.
struct Encargo: Identifiable {
    enum Estado { case pendiente, autorizado, subiendo, guardado, error }
    var id = UUID()
    let cuenta: Cuenta
    let ficha: [String: Any]
    var fotos: [Data]
    let portada: UIImage
    let titulo: String
    let talla: String
    var avisos: [String] = []             // lo que conviene mirar en el borrador
    var antesDePulsar: Set<String>? = nil  // borradores que había al pulsar «Guardar borrador»
    var estado = Estado.pendiente
    var detalle = "Pendiente"
    var pasos: [Paso] = []
    var fecha = Date()
    var repetida = 0
}