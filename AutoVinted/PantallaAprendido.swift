import SwiftUI

/// En «Cuentas»: cuánto acierta la app y qué ha aprendido de tus cambios en Vinted.
struct SeccionAprendido: View {
    @EnvironmentObject var m: Modelo
    @State private var lista: [Registro] = []
    @State private var confirmar = false

    var body: some View {
        Section {
            let vistas = lista.filter { $0.ahora != nil }
            if lista.isEmpty {
                Text("Empezará con los próximos borradores que suba.").foregroundStyle(.secondary)
            } else {
                Text("\(vistas.filter { $0.cambios.isEmpty }.count) de \(vistas.count) anuncios sin cambiar nada")
                ForEach(porCampo(vistas), id: \.campo) { c in
                    DisclosureGroup("\(c.campo): \(c.cambios.count)") {
                        ForEach(Array(c.cambios.suffix(8).reversed().enumerated()), id: \.offset) { _, x in
                            Text("\(Correcciones.valor(x.antes)) → \(Correcciones.valor(x.despues))").font(.footnote)
                        }
                    }
                }
                if m.mirando {
                    HStack { ProgressView(); Text("Mirando tus cambios…").font(.footnote) }
                } else {
                    Button("Mirar mis cambios ahora") { Task { await m.mirarCambios(todos: true) } }
                }
                ShareLink("Compartir el resumen", item: texto(vistas))
                Button("Olvidar lo aprendido", role: .destructive) { confirmar = true }
                    .confirmationDialog("¿Olvidar lo aprendido?", isPresented: $confirmar, titleVisibility: .visible) {
                        Button("Olvidar", role: .destructive) { Aprendido.borrar(); lista = [] }
                        Button("Cancelar", role: .cancel) {}
                    }
            }
        } header: {
            Text("Lo que aprende de ti")
        } footer: {
            Text("Al abrir la app, vuelve a leer los anuncios que subió en los últimos 14 días y apunta lo que cambiaste. Solo los lee: no los modifica. Se guarda en este iPhone.")
        }
        .onAppear { lista = Aprendido.registros }
        .onChange(of: m.mirando) { _, _ in lista = Aprendido.registros }
    }

    private func porCampo(_ l: [Registro]) -> [(campo: String, cambios: [Registro.Cambio])] {
        Dictionary(grouping: l.flatMap(\.cambios), by: \.campo).map { (campo: $0.key, cambios: $0.value) }
            .sorted { ($0.cambios.count, $1.campo) > ($1.cambios.count, $0.campo) }
    }

    private func texto(_ l: [Registro]) -> String {
        (["AutoVinted: \(l.filter { $0.cambios.isEmpty }.count) de \(l.count) anuncios sin cambios"] + porCampo(l).map { c in
            "\(c.campo): \(c.cambios.count)\n" + c.cambios.suffix(15).map { "  \(Correcciones.valor($0.antes)) → \(Correcciones.valor($0.despues))" }.joined(separator: "\n")
        }).joined(separator: "\n")
    }
}

/// Lo único que pregunta el modo automático: el corte de los vaqueros cuando no lo pone la etiqueta.
struct SeccionCorte: View {
    @EnvironmentObject var m: Modelo

    var body: some View {
        let dudas = m.preparacion.filter { $0.fase == .corte }
        if !dudas.isEmpty {
            Section {
                ForEach(dudas) { p in
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach((p.estado?.fotos ?? p.fotos).prefix(6)) { f in
                                    Image(uiImage: f.imagen).resizable().scaledToFit().frame(height: 190)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        HStack {
                            ForEach(["Skinny", "Slim", "Baggy"], id: \.self) { c in
                                Button { m.responderCorte(p.id, c) } label: { Text(c).frame(maxWidth: .infinity) }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions { Button("Quitar", role: .destructive) { m.quitarDePreparacion(p.id) } }
                }
            } header: {
                Text("¿Qué corte es?")
            } footer: {
                Text("Al elegirlo se sube a borradores. Las demás prendas siguen mientras tanto.")
            }
        }
    }
}
