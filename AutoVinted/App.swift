import PhotosUI
import SwiftUI
import WebKit

@main
struct AutoVintedApp: App {
    @StateObject private var modelo = Modelo()

    init() { Fondo.compartido.registrar() }

    var body: some Scene {
        WindowGroup { Principal().environmentObject(modelo) }
    }
}

/// Caja de la pestaña Vinted: al volver a verse recupera la página (mientras subes desde la pestaña Prenda,
/// la página vive detrás de la app para que el iPhone no la congele).
final class CajaWeb: UIView {
    var web: WKWebView?
    func colocar() {
        guard let w = web, w.superview !== self else { return }
        subviews.forEach { $0.removeFromSuperview() }
        w.frame = bounds
        w.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(w)
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { colocar() }
    }
}

struct VistaWeb: UIViewRepresentable {
    let navegador: Navegador
    func makeUIView(context: Context) -> CajaWeb { CajaWeb() }
    func updateUIView(_ caja: CajaWeb, context: Context) {
        caja.web = navegador.web
        caja.colocar()
    }
}

struct Principal: View {
    @EnvironmentObject var m: Modelo
    @Environment(\.scenePhase) private var fase
    @State private var pestana = 0

    var body: some View {
        TabView(selection: $pestana) {
            PantallaPrenda(verVinted: { m.cerrarRevision(); pestana = 1 }, verBorrador: { pestana = 1 })
                .tabItem { Label("Prenda", systemImage: "tshirt") }.tag(0)
            PantallaVinted()
                .tabItem { Label("Vinted", systemImage: "globe") }.tag(1)
            PantallaCuentas(entrar: { m.cerrarRevision(); pestana = 1 })
                .tabItem { Label("Cuentas", systemImage: "person.2") }.tag(2)
        }
        .onAppear { if m.cuentas.isEmpty { pestana = 2 } }
        .onChange(of: fase) { _, f in
            if f == .background { Fondo.compartido.alFondo() } else if f == .active {
                Fondo.compartido.alFrente()
                Task {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)  // si vas a añadir prendas, eso va primero
                    await m.mirarCambios()
                }
            }
        }
    }
}

// MARK: - Cuentas

struct PantallaCuentas: View {
    @EnvironmentObject var m: Modelo
    @State private var nueva = ""
    let entrar: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Añadir cuenta") {
                    TextField("Usuario de Vinted", text: $nueva)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Añadir") {
                        let c = Cuenta(nombre: nueva.trimmingCharacters(in: .whitespaces))
                        m.cuentas.append(c)
                        m.elegida = c.id
                        nueva = ""
                    }
                    .disabled(nueva.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(m.cuentas) { c in
                    Section(c.nombre) {
                        Button("Iniciar sesión en Vinted") {
                            m.elegida = c.id
                            m.navegador(c).abrir("/")
                            entrar()
                        }
                        Button("Comprobar sesión") {
                            m.elegida = c.id
                            Task { await m.comprobarSesion() }
                        }
                    }
                }
                if !m.mensaje.isEmpty { Section("Resultado") { Text(m.mensaje) } }
                SeccionAprendido()
                SeccionCorrecciones()
                Section {
                    Text("Escribes tu contraseña y los códigos en la propia página de Vinted. AutoVinted no los lee ni los guarda; la sesión se queda solo en este iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(m.trabajando || m.colaActiva)
            .navigationTitle("Cuentas")
        }
    }
}

// MARK: - Vinted

struct PantallaVinted: View {
    @EnvironmentObject var m: Modelo

    var body: some View {
        VStack(spacing: 0) {
            if let r = m.revision {  // un borrador de «Por publicar»: página aparte, se puede tocar aunque se esté subiendo
                HStack {
                    Button("Cerrar") { m.cerrarRevision() }
                    Spacer()
                    Text(r.cuenta.nombre).bold()
                    Spacer()
                    Button { r.navegador.web.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Recargar")
                }
                .padding(10)
                if !r.nota.isEmpty {
                    HStack {
                        if r.ocupada { ProgressView() }
                        Text(r.nota).font(.footnote)
                        Spacer(minLength: 0)
                    }
                    .padding(10).background(.yellow.opacity(0.25))
                }
                VistaWeb(navegador: r.navegador).id(ObjectIdentifier(r.navegador)).allowsHitTesting(!r.ocupada)
            } else if let c = m.cuenta {
                HStack {
                    Text(c.nombre).bold()
                    Spacer()
                    if m.trabajando || m.colaActiva {
                        ProgressView()
                        Text("No toques la página").font(.footnote)
                    } else {
                        Button { m.navegador(c).web.goBack() } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Atrás")
                        Button { m.navegador(c).web.reload() } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Recargar")
                    }
                }
                .padding(10)
                VistaWeb(navegador: m.navegador(c)).id(c.id)
            } else {
                ContentUnavailableView("Añade primero una cuenta", systemImage: "person.badge.plus")
            }
        }
    }
}

// MARK: - Prenda

struct PantallaPrenda: View {
    @EnvironmentObject var m: Modelo
    @State private var seleccion: [PhotosPickerItem] = []
    @State private var seleccionTanda: [PhotosPickerItem] = []
    @State private var preguntar = false
    let verVinted: () -> Void
    let verBorrador: () -> Void
    @State private var cambiando: PorPublicar?

    var body: some View {
        NavigationStack {
            Form {
                Section("Cuenta") {
                    Picker("Guardar en", selection: $m.elegida) {
                        ForEach(m.cuentas) { Text($0.nombre).tag(Optional($0.id)) }
                    }
                    Toggle("Subir solo a borradores", isOn: $m.automatico)
                    if m.automatico { Toggle("Comprobar los grupos antes de subir", isOn: $m.comprobarGrupos) }
                    Toggle("Recortar el fondo que sobra", isOn: $m.recortar)
                }
                SeccionCorte()
                Section {
                    if let t = m.tanda {
                        HStack {
                            ProgressView(value: Double(t.hechas), total: Double(max(t.total, 1))) {
                                Text("Separando las prendas: \(t.hechas) de \(t.total) fotos").font(.footnote)
                            }
                            Button("Cancelar") { m.cancelarTanda() }.buttonStyle(.borderless)
                        }
                    } else {
                        PhotosPicker(selection: $seleccionTanda, maxSelectionCount: 150, selectionBehavior: .ordered, matching: .images) {
                            Label("Añadir varias prendas de golpe", systemImage: "square.stack.3d.up")
                        }
                    }
                    PhotosPicker(selection: $seleccion, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images) {
                        Label("Añadir una sola prenda", systemImage: "plus.rectangle.on.rectangle")
                    }
                    ForEach(m.preparacion.filter { $0.fase != .corte }) { p in
                        Button { m.abrirSiguiente(p.id) } label: {
                            HStack(spacing: 10) {
                                if let f = (p.estado?.fotos ?? p.fotos).first {
                                    Image(uiImage: f.imagen).resizable().scaledToFill()
                                        .frame(width: 44, height: 58).clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(width: 44, height: 58)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.estado?.titulo.isEmpty == false ? p.estado!.titulo : "Prenda de \(p.fotos.count) fotos")
                                        .font(.footnote).lineLimit(2).foregroundStyle(.primary)
                                    Text(p.estado.map { "talla \($0.talla.isEmpty ? "?" : $0.talla) · " } ?? "")
                                        .font(.caption).foregroundStyle(.secondary)
                                    + Text(p.detalle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if p.fase == .lista {
                                    Text("Abrir").font(.footnote)
                                } else if p.fase == .error {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                } else {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(p.fase != .lista)
                    }
                    .onDelete { idx in
                        let l = m.preparacion.filter { $0.fase != .corte }
                        idx.map { l[$0].id }.forEach(m.quitarDePreparacion)
                    }
                    if !m.fotos.isEmpty && m.preparacion.contains(where: { $0.fase == .lista }) {
                        Button("Dejar esta para luego y abrir la siguiente") {
                            if let id = m.preparacion.first(where: { $0.fase == .lista })?.id { m.abrirSiguiente(id) }
                        }
                    }
                } header: {
                    Text(m.preparacion.isEmpty ? "Prendas" : "En preparación (\(m.preparacion.count))")
                } footer: {
                    Text("Elige seguidas las fotos de cada prenda, empezando por su portada. " + (m.automatico
                         ? "Al aceptar, la app separa las prendas, rellena todo y lo guarda en borradores de la cuenta de arriba. Solo pregunta el corte de los vaqueros si no lo pone la etiqueta. Puedes salir de la app, pero no la cierres deslizándola: si se para, sigue al abrirla. Nunca publica."
                         : "La app las separa sin cambiar tu orden y lo compruebas antes de analizar."))
                }
                if m.cola.contains(where: { $0.estado != .guardado }) { seccionCola }
                SeccionPorPublicar(verVinted: verBorrador, cambiando: $cambiando)
                if !m.automatico || !m.fotos.isEmpty {
                Section {
                    if !m.fotos.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top) {
                                ForEach(Array(m.fotos.enumerated()), id: \.element.id) { i, f in
                                    Miniatura(foto: f, numero: i + 1)
                                        .contextMenu {
                                            Button { m.girar(f.id, 90) } label: { Label("Girar a la derecha", systemImage: "rotate.right") }
                                            Button { m.girar(f.id, -90) } label: { Label("Girar a la izquierda", systemImage: "rotate.left") }
                                            Button { m.girar(f.id, 180) } label: { Label("Dar la vuelta", systemImage: "arrow.up.arrow.down") }
                                            if f.recorte != nil {
                                                Button { m.quitarRecorte(f.id) } label: { Label("Volver a la foto original", systemImage: "arrow.uturn.backward") }
                                            }
                                            if f.inclinacion != 0 {
                                                Button { m.quitarInclinacion(f.id) } label: { Label("Quitar el enderezado fino", systemImage: "arrow.uturn.backward") }
                                            }
                                            if i > 0 { Button { m.hacerPortada(f.id) } label: { Label("Hacer portada", systemImage: "star") } }
                                            Button { m.alFinal(f.id) } label: { Label("Mover al final", systemImage: "arrow.right.to.line") }
                                        }
                                }
                            }
                        }
                        Text("Mantén pulsada una foto para girarla, hacerla portada o moverla.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(m.preparacion.isEmpty ? "Añade una prenda para empezar." : "La primera prenda se abrirá aquí en cuanto esté analizada.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Fotos de la prenda abierta")
                }
                }
                if !m.revisar.isEmpty {
                    Section("Revisa") {
                        ForEach(m.revisar, id: \.self) { r in
                            Label(r, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if !m.resumen.isEmpty { Text(m.resumen).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if m.fotos.contains(where: { !$0.lectura.isEmpty }) {
                    Section {
                        DisclosureGroup("Texto leído en las fotos") {
                            ForEach(Array(m.fotos.enumerated()), id: \.element.id) { i, f in
                                if !f.lectura.isEmpty {
                                    Text("Foto \(i + 1) (\(f.vista)): \(f.lectura)").font(.footnote).textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                if !m.automatico || !m.fotos.isEmpty {
                Section("Ficha") {
                    Picker("Tipo", selection: $m.tipo) {
                        ForEach(Catalogo.actual.tipos) { Text($0.nombre).tag($0.nombre) }
                    }
                    if m.tipoOpciones.count > 1 {
                        Text("Otras opciones: " + m.tipoOpciones.filter { $0 != m.tipo }.joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if m.esVaquero {
                        Picker("Corte", selection: Binding(get: { m.corte }, set: { m.elegirCorte($0) })) {
                            Text("Skinny").tag("Skinny")
                            Text("Slim").tag("Slim")
                            Text("Baggy").tag("Baggy")
                        }
                        .pickerStyle(.segmented)
                        Text(m.corte.isEmpty ? "Elige el corte: la foto desde abajo no basta para saberlo."
                                             : "Corte \(m.corte)" + (m.corte == "Baggy" ? ": títulos de vaqueros anchos" : ": títulos de vaqueros rectos con «\(m.corte)»"))
                            .font(.footnote).foregroundStyle(m.corte.isEmpty ? .orange : .secondary)
                    }
                    TextField("Marca (vacío: sin marca)", text: $m.marca)
                    TextField("Modelo (solo si lo pone la etiqueta)", text: $m.modeloPrenda)
                    TextField("Talla en letra (S, M, L…)", text: $m.talla).textInputAutocapitalization(.characters)
                    TextField("Talla que pone la etiqueta (W32 L30, 42…)", text: $m.tallaEtiqueta)
                        .textInputAutocapitalization(.characters)
                    if !m.tallaEtiqueta.isEmpty { Text("En la descripción: Talla \(m.tallaTexto)").font(.footnote).foregroundStyle(.secondary) }
                    Picker("Color", selection: $m.color) { ForEach(Catalogo.actual.colores, id: \.self) { Text($0) } }
                    TextField("Nota del estado (9, muy bueno…)", text: $m.nota)
                    Picker("Estado en Vinted", selection: $m.estado) { ForEach(Catalogo.actual.estados, id: \.self) { Text($0) } }
                    TextField("Precio en euros", text: Binding(get: { m.precio }, set: { m.precio = $0; m.precioOrigen = "Puesto por ti" }))
                        .keyboardType(.decimalPad)
                    if let v = m.precioVinted, v != m.precioNumero {
                        Text("Se subirá a \(Modelo.euros(v)) €").font(.footnote).foregroundStyle(.secondary)
                    }
                    if !m.precioOrigen.isEmpty { Text(m.precioOrigen).font(.footnote).foregroundStyle(.secondary) }
                    Picker("Paquete", selection: $m.paquete) { ForEach(Catalogo.actual.paquetes, id: \.self) { Text($0) } }
                    Toggle("Medidas en las fotos", isOn: $m.hayMedidas)
                }
                Section("Título") {
                    TextField("Título", text: Binding(get: { m.titulo }, set: { m.titulo = $0; m.tituloPropio = true }), axis: .vertical)
                    Text("\(m.titulo.split(separator: " ").count) palabras · " + (m.tituloPropio ? "escrito por ti" : "de tus plantillas"))
                        .font(.footnote).foregroundStyle(.secondary)
                    if m.titulos.count > 1 {
                        Button("Otra versión") { m.otraVersion() }
                    }
                    if m.tituloPropio {
                        Button("Volver a los títulos de la academia") { m.usarPlantilla(m.plantilla) }
                    }
                }
                Section("Descripción") { Text(m.descripcion).font(.callout) }
                Section {
                    Button(m.fotos.isEmpty ? "Elige las fotos de una prenda"
                           : m.faltan.isEmpty ? "Añadir a la cola (\(m.cuenta?.nombre ?? ""))" : "Falta: " + m.faltan.joined(separator: ", ")) {
                        m.anadirACola()
                        seleccion = []
                    }
                    .disabled(m.fotos.isEmpty || !m.faltan.isEmpty)
                    if !m.mensaje.isEmpty { Text(m.mensaje).font(.footnote) }
                }
                } else if !m.mensaje.isEmpty {
                    Section { Text(m.mensaje).font(.footnote) }
                }
            }
            .navigationTitle("AutoVinted")
            .onChange(of: seleccion) { _, nuevas in
                guard !nuevas.isEmpty else { return }
                m.nuevaPrenda(nuevas)
                seleccion = []  // el selector queda libre para la siguiente prenda
            }
            .onChange(of: seleccionTanda) { _, nuevas in
                guard !nuevas.isEmpty else { return }
                m.nuevaTanda(nuevas)
                seleccionTanda = []
            }
            .sheet(item: $cambiando) { p in
                if let d = p.datos { PantallaOtraPrenda(p: p, d: d, verVinted: verBorrador).environmentObject(m) }
            }
            .sheet(isPresented: Binding(get: { m.tanda?.fase == .revisar }, set: { _ in })) {
                PantallaSeparar().environmentObject(m)
            }
            .onChange(of: huella) { _, _ in m.invalidar() }
            .onChange(of: [m.tipo, m.marca, m.modeloPrenda, m.talla, m.color]) { _, _ in
                if !m.analizando { m.recalcular() }
            }
            .onChange(of: m.nota) { _, n in
                if let e = Titulos.estadoVinted(n) { m.estado = e }
            }
            .confirmationDialog(textoConfirmar, isPresented: $preguntar, titleVisibility: .visible) {
                Button("Guardar en borradores") { m.subirCola() }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Cada prenda se rellena y se comprueba campo por campo; si algo no coincide, esa no se guarda. Nada se publica.")
            }
        }
    }

    @ViewBuilder private var seccionCola: some View {
        Section {
            ForEach(m.cola.filter { $0.estado != .guardado }) { e in FilaCola(e: e) }
                .onDelete { idx in
                    let l = m.cola.filter { $0.estado != .guardado }
                    idx.map { l[$0].id }.forEach(m.quitarDeCola)
                }
            if !m.pendientes.isEmpty {
                let n = m.pendientes.count
                Button("Subir \(n) \(n == 1 ? "prenda" : "prendas") a borradores") { preguntar = true }.bold()
            }
            if m.colaActiva {
                HStack { ProgressView(); Text("Subiendo… Puedes seguir añadiendo prendas o salir de la app sin cerrarla.").font(.footnote) }
                Button("Ver Vinted", action: verVinted)
                if m.cola.contains(where: { $0.estado == .autorizado }) { Button("Parar después de esta") { m.pararCola() } }
            }
        } header: {
            Text("Borradores: \(m.cola.filter { $0.estado == .guardado }.count) de \(m.cola.count)")
        } footer: {
            Text("Desliza una prenda a la izquierda para quitarla. Toca una para ver sus pasos.")
        }
    }

    private var textoConfirmar: String {
        let p = m.pendientes
        let porCuenta = Dictionary(grouping: p, by: { $0.cuenta.nombre }).map { "\($0.value.count) en \($0.key)" }.sorted()
        return "¿Guardar \(p.count) \(p.count == 1 ? "borrador" : "borradores")? " + porCuenta.joined(separator: ", ")
    }

    /// Cambia si tocas cualquier campo o foto: entonces hay que preparar otra vez.
    private var huella: [String] {
        [m.elegida?.uuidString ?? "", m.tipo, m.marca, m.talla, m.tallaEtiqueta, m.color, m.nota, m.estado, m.precio, m.paquete,
         m.hayMedidas ? "1" : "0", m.estampada ? "1" : "0", m.titulo] + m.fotos.map { "\($0.id)-\($0.giro)" }
    }
}

struct FilaCola: View {
    let e: Encargo
    @State private var abierta = false

    private var icono: (String, Color) {
        switch e.estado {
        case .pendiente: return ("clock", .secondary)
        case .autorizado: return ("hourglass", .secondary)
        case .subiendo: return ("arrow.up.circle", .blue)
        case .guardado: return ("checkmark.circle.fill", .green)
        case .error: return ("exclamationmark.triangle.fill", .orange)
        }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $abierta) {
            ForEach(e.pasos) { p in
                Label {
                    VStack(alignment: .leading) {
                        Text(p.nombre).font(.footnote)
                        if !p.detalle.isEmpty { Text(p.detalle).font(.caption).foregroundStyle(.secondary) }
                    }
                } icon: {
                    Image(systemName: p.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(p.ok ? .green : .red)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(uiImage: e.portada).resizable().scaledToFill()
                    .frame(width: 44, height: 58).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.titulo).font(.footnote).lineLimit(2)
                    Text("\(e.cuenta.nombre) · talla \(e.talla) · \(e.detalle)").font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                Spacer(minLength: 0)
                Image(systemName: icono.0).foregroundStyle(icono.1)
            }
        }
    }
}

struct Miniatura: View {
    let foto: Foto
    let numero: Int

    private var etiqueta: String {
        if numero == 1 { return "Portada" }
        switch foto.vista {
        case "etiqueta": return "Etiqueta"
        case "medida": return "Medida"
        case "detalle": return "Detalle"
        default: return "\(numero)"
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(uiImage: foto.imagen).resizable().scaledToFill()
                .frame(width: 84, height: 112).clipShape(RoundedRectangle(cornerRadius: 8))
            Text(etiqueta).font(.caption2).foregroundStyle(numero == 1 ? .primary : .secondary)
        }
    }
}
