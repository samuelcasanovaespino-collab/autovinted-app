import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

/// Seguir trabajando al salir de la app o bloquear el iPhone (iOS 26 o posterior, «tarea continuada»: se ve su progreso
/// en la pantalla de bloqueo). Si iOS la corta, un aviso te pide abrir la app y la cola sigue sola.
/// Si cierras la app deslizándola en el selector, iOS lo corta siempre: no hay forma de evitarlo.
@MainActor
final class Fondo {
    static let compartido = Fondo()

    private(set) var salidas = 0  // veces que has salido de la app
    private var tarea: BGTask?
    private var activo = false
    private var pedida = false
    private var corta = UIBackgroundTaskIdentifier.invalid
    private var hecho: Int64 = 0, total: Int64 = 1, texto = ""
    private static let aviso = "cola-parada"

    /// Solo si el identificador está permitido en la app instalada (Sideloadly cambia el nombre interno de la app).
    private let id: String? = {
        let mio = (Bundle.main.bundleIdentifier ?? "") + ".subida"
        let permitidos = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        return permitidos.contains(mio) ? mio : nil
    }()

    /// Una sola vez, al arrancar.
    func registrar() {
        guard #available(iOS 26.0, *), let id else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { t in
            MainActor.assumeIsolated { Fondo.compartido.recibir(t) }
        }
    }

    private func recibir(_ t: BGTask) {
        pedida = false
        guard activo else { return t.setTaskCompleted(success: true) }
        tarea = t
        t.expirationHandler = {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let mia = Fondo.compartido.tarea else { return }
                    Fondo.compartido.tarea = nil
                    mia.setTaskCompleted(success: false)
                }
            }
        }
        pintar()
    }

    /// Al aceptar las fotos, con la app abierta.
    func empezar() {
        activo = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        guard #available(iOS 26.0, *), let id, tarea == nil, !pedida,
              UIApplication.shared.applicationState != .background else { return }
        let r = BGContinuedProcessingTaskRequest(identifier: id, title: "Subiendo a borradores", subtitle: "Empezando…")
        pedida = (try? BGTaskScheduler.shared.submit(r)) != nil
    }

    func progreso(_ hecho: Int, de total: Int, _ texto: String) {
        self.total = max(Int64(total), 1)
        self.hecho = min(Int64(hecho), self.total)
        self.texto = texto
        pintar()
        if UIApplication.shared.applicationState == .background { programarAviso() }  // sigue viva: se retrasa el aviso
    }

    private func pintar() {
        guard #available(iOS 26.0, *), let t = tarea as? BGContinuedProcessingTask else { return }
        t.progress.totalUnitCount = total
        t.progress.completedUnitCount = hecho
        t.updateTitle("Subiendo a borradores", subtitle: texto)
    }

    func terminar(guardadas: Int, problemas: Int, cortes: Int = 0) {
        activo = false
        tarea?.setTaskCompleted(success: problemas == 0)
        tarea = nil
        if pedida, let id { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
        pedida = false
        quitarAviso()
        soltar()
        if guardadas + problemas + cortes > 0, UIApplication.shared.applicationState != .active {
            notificar("AutoVinted", "\(guardadas) en borradores" + (problemas == 0 ? "." : " y \(problemas) con problemas.")
                      + (guardadas == 0 ? "" : " Publícalas desde AutoVinted.")
                      + (cortes == 0 ? "" : " Falta elegir el corte de \(cortes) \(cortes == 1 ? "vaquero" : "vaqueros")."), en: 1, id: "cola-fin")
        }
    }

    /// Has salido de la app o bloqueado el iPhone con prendas por subir.
    func alFondo() {
        salidas += 1
        guard activo else { return }
        programarAviso()
        if corta == .invalid {
            corta = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { Fondo.compartido.soltar() } }
        }
    }

    func alFrente() {
        quitarAviso()
        soltar()
        if activo { empezar() }
    }

    private func soltar() {
        guard corta != .invalid else { return }
        UIApplication.shared.endBackgroundTask(corta)
        corta = .invalid
    }

    // Si la app se congela, este aviso salta solo; mientras avanza, se va retrasando.
    private func programarAviso() {
        notificar("Faltan prendas por subir", "El iPhone ha parado AutoVinted. Ábrela y sigue sola donde iba.", en: 150, id: Self.aviso)
    }

    private func quitarAviso() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.aviso])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.aviso])
    }

    private func notificar(_ titulo: String, _ cuerpo: String, en segundos: Double, id: String) {
        let c = UNMutableNotificationContent()
        c.title = titulo
        c.body = cuerpo
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: segundos, repeats: false)))
    }
}
