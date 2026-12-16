import Foundation
import UIKit
import WebKit

/// Error con el paso exacto en el que ocurrió.
struct Fallo: LocalizedError {
    let paso: String
    let texto: String
    var errorDescription: String? { "\(paso): \(texto)" }
}

struct Paso: Identifiable {
    let id = UUID()
    let nombre: String
    let ok: Bool
    let detalle: String
}

/// Una vista web con la sesión de Vinted de UNA cuenta, separada de la otra y guardada solo en este iPhone.
/// La contraseña y los códigos los escribes tú en la página de Vinted: la app no los lee ni los guarda.
@MainActor
final class Navegador: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let base = "https://www.vinted.es"
    let web: WKWebView

    init(almacen: UUID) {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = WKWebsiteDataStore(forIdentifier: almacen)
        conf.preferences.inactiveSchedulingPolicy = .none  // que no se congele al no verse
        if let url = Bundle.main.url(forResource: "relleno", withExtension: "js"),
           let js = try? String(contentsOf: url, encoding: .utf8) {
            conf.userContentController.addUserScript(
                WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 393, height: 700), configuration: conf)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
    }

    // MARK: - navegación

    func abrir(_ ruta: String) {
        guard let url = URL(string: Navegador.base + ruta) else { return }
        enVentana()
        web.load(URLRequest(url: url))
    }

    /// Abre una página y espera a que termine de cargar. Se detiene si Vinted pide una verificación o no hay sesión.
    @discardableResult
    func ir(_ ruta: String, paso: String) async throws -> [String: Any] {
        abrir(ruta)
        try await pausa(1.0)
        var espera = 0
        while web.isLoading && espera < 60 {
            try await pausa(0.5)
            espera += 1
        }
        try await pausa(2.0)
        return try await revisar(paso: paso)
    }

    @discardableResult
    func revisar(paso: String) async throws -> [String: Any] {
        guard let e = try await js("return AV.estado()", paso: paso) as? [String: Any] else {
            throw Fallo(paso: paso, texto: "la página de Vinted no ha respondido")
        }
        if e["bloqueo"] as? Bool == true {
            throw Fallo(paso: paso, texto: "Vinted muestra una verificación de seguridad. Resuélvela tú en la página y vuelve a intentarlo.")
        }
        if e["sinSesion"] as? Bool == true {
            throw Fallo(paso: paso, texto: "no hay sesión iniciada en esta cuenta.")
        }
        return e
    }

    /// Ejecuta JavaScript en la página y devuelve su resultado.
    func js(_ codigo: String, _ args: [String: Any] = [:], paso: String, limite: Double = 60) async throws -> Any? {
        enVentana()
        return try await conLimite(limite, paso: paso) { try await self.jsSinLimite(codigo, args, paso: paso) }
    }

    /// Si la pestaña Vinted no se ha abierto nunca, la página no está en pantalla y el iPhone la congela
    /// (por eso una subida se quedaba «Subiendo…» para siempre). Se pone detrás de la app, invisible para ti.
    private func enVentana() {
        guard web.window == nil,
              let ventana = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        web.frame = ventana.bounds
        ventana.insertSubview(web, at: 0)
    }

    /// Ningún paso puede quedarse esperando para siempre: si Vinted no responde, falla con el paso exacto.
    private func conLimite(_ segundos: Double, paso: String, _ op: @escaping @MainActor () async throws -> Any?) async throws -> Any? {
        final class Hecho { var ya = false }
        let hecho = Hecho()
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Any?, Error>) in
            Task { @MainActor in
                do {
                    let r = try await op()
                    if !hecho.ya { hecho.ya = true; cont.resume(returning: r) }
                } catch {
                    if !hecho.ya { hecho.ya = true; cont.resume(throwing: error) }
                }
            }
            Task { @MainActor in
                // segundo a segundo: el tiempo que el iPhone tenga la app congelada no cuenta
                var quedan = segundos
                while quedan > 0 && !hecho.ya {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    quedan -= 1
                }
                if !hecho.ya {
                    hecho.ya = true
                    cont.resume(throwing: Fallo(paso: paso, texto: "Vinted no ha respondido en \(Int(segundos)) segundos. Mira la pestaña Vinted y vuelve a intentarlo."))
                }
            }
        }
    }

    private func jsSinLimite(_ codigo: String, _ args: [String: Any], paso: String) async throws -> Any? {
        do {
            let listo = try await web.callAsyncJavaScript("return !!window.AV", arguments: [:], in: nil, contentWorld: .page)
            guard listo as? Bool == true else {
                throw Fallo(paso: paso, texto: "la página abierta no es de Vinted o no ha cargado (\(web.url?.absoluteString ?? "sin dirección"))")
            }
            // el resultado viaja como texto JSON: así WebKit nunca se queja de «unsupported type»
            // (le pasaba al resultado de rellenar en la web para móvil)
            let envuelto = "const __r = await (async () => { \(codigo) })(); return __r === undefined ? null : JSON.stringify(__r);"
            let r = try await web.callAsyncJavaScript(envuelto, arguments: args, in: nil, contentWorld: .page)
            guard let texto = r as? String, let d = texto.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
        } catch let f as Fallo {
            throw f
        } catch {
            let info = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            throw Fallo(paso: paso, texto: info ?? error.localizedDescription)
        }
    }

    func pausa(_ segundos: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(segundos * 1_000_000_000))
    }

    // MARK: - cuenta y borradores

    /// Usuario y número de miembro de la sesión abierta.
    func cuentaAbierta() async throws -> (usuario: String, miembro: String) {
        let paso = "Comprobar la cuenta"
        // si ya tienes abierto tu perfil en la pestaña Vinted, se usa ese
        let abierta = web.url?.path ?? ""
        var id = RX.buscar(#"^/member/(\d+)"#, abierta)?[1] ?? ""
        if id.isEmpty { try await ir("/", paso: paso) }  // también comprueba que hay sesión
        // 1) número de miembro de la cookie «v_uid» de esta cuenta (solo se lee esa, ninguna otra)
        if id.isEmpty { id = await miembroDeCookie() }
        // 2) menú de la página
        if id.isEmpty { id = try await js("return await AV.miembro()", paso: paso) as? String ?? "" }
        // 3) ajustes de la cuenta: ahí solo aparecen enlaces a tu propio perfil
        if id.isEmpty {
            try await ir("/settings/profile", paso: paso)
            id = try await js(#"const m = [...document.querySelectorAll('a[href*="/member/"]')].map(a => (a.getAttribute('href').match(/\/member\/(\d+)/) || [])[1]).filter(Boolean); return m[0] || ''"#, paso: paso) as? String ?? ""
        }
        // el nombre de usuario se lee después en tu perfil y se compara con la cuenta elegida, así que un número equivocado no pasaría
        guard !id.isEmpty else {
            throw Fallo(paso: paso, texto: "no encuentro tu perfil. En la pestaña Vinted abre tu perfil (tu foto → Mi perfil) y vuelve a intentarlo.")
        }
        let e = try await ir("/member/\(id)", paso: paso)
        let titulo = e["titulo"] as? String ?? ""  // «usuario - member profile | Vinted»
        let usuario = titulo.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespaces) ?? ""
        return (usuario, id)
    }

    private func miembroDeCookie() async -> String {
        let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
        let v = cookies.first { $0.name == "v_uid" && $0.domain.hasSuffix("vinted.es") }?.value ?? ""
        return v.allSatisfy(\.isNumber) ? v : ""
    }

    func borradores(de miembro: String) async throws -> Set<String> {
        let paso = "Leer tus borradores"
        try await ir("/member/\(miembro)", paso: paso)
        let ids = try await js("return await AV.borradores()", paso: paso) as? [String] ?? []
        return Set(ids)
    }

    func datosBorrador(_ id: String) async throws -> [String: Any] {
        let paso = "Comprobar el borrador \(id)"
        try await ir("/items/\(id)/edit", paso: paso)
        try await pausa(2.0)
        return try await js("return AV.leer()", paso: paso) as? [String: Any] ?? [:]
    }

    // MARK: - delegados

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }  // ventanas nuevas, en la misma
        return nil
    }

    // Vinted puede preguntar «¿Salir sin guardar?»: al navegar la app, se acepta.
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}
