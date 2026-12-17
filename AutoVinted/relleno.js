// Se inyecta en vinted.es dentro de la app. Rellena «Subir artículo» y, solo cuando la app lo pide tras tu
// confirmación, pulsa «Guardar borrador». Nunca pulsa «Subir» ni toca verificaciones de seguridad.
(function () {
  "use strict";
  if (window.AV || !/(^|\.)vinted\.es$/.test(location.hostname)) return;

  const esperar = (ms) => new Promise((r) => setTimeout(r, ms));
  const q = (sel, raiz = document) => raiz.querySelector(sel);
  const tid = (id) => q(`[data-testid="${id}"]`);
  const visible = (e) => !!(e && e.getClientRects().length);
  const limpio = (t) => (t || "").trim().toLowerCase();

  async function esperarA(fn, ms = 8000) {
    const fin = Date.now() + ms;
    while (Date.now() < fin) { const r = fn(); if (r) return r; await esperar(200); }
    return null;
  }

  function poner(input, valor) {
    const proto = input.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(input, valor);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  }

  // ---------------------------------------------------------------- estado de la página
  function bloqueo() {
    const t = document.body ? document.body.innerText.slice(0, 4000).toLowerCase() : "";
    const marcas = ["captcha", "verifica que eres", "no eres un robot", "comprobación de seguridad", "acceso bloqueado",
      "demasiadas solicitudes", "too many requests"];
    return location.href.toLowerCase().includes("captcha") || marcas.some((m) => t.includes(m)) ||
      [...document.querySelectorAll('iframe[src*="captcha"]')].some(visible);
  }

  function estado() {
    const t = document.body ? document.body.innerText : "";
    const fuera = /\/member\/(signup|register|login)/.test(location.pathname) || t.includes("Regístrate | Inicia sesión");
    return { url: location.href, bloqueo: bloqueo(), sinSesion: fuera, formulario: !!tid("title--input"),
      titulo: document.title };
  }

  const idsDe = () => [...document.querySelectorAll('header a[href*="/member/"], nav a[href*="/member/"], [role=dialog] a[href*="/member/"], [id*="user-menu"] a[href*="/member/"], [class*="menu"] a[href*="/member/"]')]
    .map((a) => (a.getAttribute("href").match(/\/member\/(\d+)/) || [])[1]).filter(Boolean);

  // Número de miembro de la sesión abierta (solo enlaces del menú propio, no los de otros vendedores)
  // En la web para móvil el menú es otro (botón de hamburguesa o avatar), así que se prueba de varias formas.
  async function miembro() {
    let ids = idsDe();
    if (ids.length) return ids[0];
    // 1) número de miembro de la sesión, que Vinted guarda en la cookie «v_uid» (solo el número, nada más)
    const c = document.cookie.split(";").map((s) => s.trim()).find((s) => s.startsWith("v_uid="));
    if (c && /^\d+$/.test(c.slice(6))) return c.slice(6);
    // 2) datos de la sesión incrustados en la página
    const h = document.documentElement.innerHTML;
    const m = h.match(/"current_?[uU]ser(?:_?[iI]d)?"\s*:\s*(?:\{\s*"id"\s*:\s*)?(\d{3,})/) || h.match(/"user_?[iI]d"\s*:\s*"?(\d{3,})/);
    if (m) return m[1];
    // 3) abrir el menú (ordenador o móvil) y quedarse con el enlace a un perfil que aparece al abrirlo
    const antes = new Set([...document.querySelectorAll('a[href*="/member/"]')]);
    const botones = [...document.querySelectorAll("header button, header [role=button], header a, nav button, button")]
      .filter((b) => visible(b) && b.getBoundingClientRect().top < 120);
    const menu = q("#user-menu-button") || botones.find((b) =>
      /men[uú]|perfil|cuenta|profile|account|avatar/i.test(b.innerText + " " + (b.getAttribute("aria-label") || "") + " " + (b.getAttribute("data-testid") || "")));
    if (menu) {
      menu.click();
      const nuevo = await esperarA(() => {
        const x = idsDe().concat([...document.querySelectorAll('a[href*="/member/"]')].filter((a) => !antes.has(a) && visible(a))
          .map((a) => (a.getAttribute("href").match(/\/member\/(\d+)/) || [])[1]).filter(Boolean));
        return x.length ? x : null;
      }, 4000);
      if (nuevo) return nuevo[0];
    }
    return "";
  }

  // Borradores del perfil abierto: enlaces /items/ID/edit
  async function borradores() {
    const ids = new Set();
    for (let i = 0; i < 8; i++) {
      document.querySelectorAll('a[href*="/edit"]').forEach((a) => {
        const m = a.getAttribute("href").match(/\/items\/(\d+)\/edit/);
        if (m) ids.add(m[1]);
      });
      window.scrollBy(0, 3000);
      await esperar(700);
    }
    window.scrollTo(0, 0);
    return [...ids];
  }

  // ---------------------------------------------------------------- listas (ventana en móvil, desplegable en escritorio)
  function cerrar() {
    const ok = tid("input-dropdown-save-button");
    if (visible(ok)) return ok.click();
    const x = [...document.querySelectorAll('[data-testid$="close-button"]')].find(visible);
    if (x) return x.click();
    const t = [...document.querySelectorAll("h1, h2")].find((e) => /Subir artículo|Editar anuncio/.test(e.innerText));
    (t || document.body).click();
  }

  async function confirmar() {
    await esperar(300);
    const ok = tid("input-dropdown-save-button");
    if (visible(ok)) { ok.click(); await esperar(600); }
  }

  // Valor que muestra un campo: en escritorio es un <input>; en la web para móvil es un botón con un
  // <span data-testid="…--value"> (que muestra «Elige…»/«Selecciona…» mientras está vacío).
  function valorDe(id) {
    const e = tid(id);
    if (!e) return "";
    if (e.tagName === "INPUT" || e.tagName === "TEXTAREA") return e.value || "";
    const s = tid(id + "--value");
    const t = ((s || e).innerText || "").trim();
    return /^(elige|selecciona|indica|busca)\b/i.test(t) ? "" : t;
  }

  const primeraLinea = (e) => limpio((e.innerText || "").split("\n")[0]);
  const ventana = () => [...document.querySelectorAll(".ReactModal__Content, [role=dialog]")].filter(visible).pop() || document;

  // Opción de una lista: en móvil son filas role=radio/checkbox dentro de la ventana que sale desde abajo
  function porTexto(texto, prueba) {
    const t = limpio(texto), vale = prueba || ((x) => x === t);
    const filas = [...ventana().querySelectorAll("[role=radio], [role=checkbox], [role=option]")]
      .filter((e) => visible(e) && vale(primeraLinea(e)));
    if (filas.length) return filas[0];
    const c = [...document.querySelectorAll("li, [role=button], [role=option], label, div, span")]
      .filter((e) => visible(e) && e.innerText && vale(limpio(e.innerText)));
    return c.find((e) => !c.some((o) => o !== e && e.contains(o))) || null;
  }

  async function categoria(ruta) {
    const hoja = ruta[ruta.length - 1], padre = ruta.slice(0, -1).join(" > ");
    tid("catalog-select-dropdown-input").click();
    const b = await esperarA(() => q("#catalog-search-input"));
    if (!b) throw new Error("no se abrió el selector");
    poner(b, hoja);
    const coincide = (e) => {
      const l = (e.innerText || "").split("\n").map((s) => s.trim()).filter(Boolean);
      return limpio(l[0]) === limpio(hoja) && limpio(l[1]) === limpio(padre);
    };
    const fila = await esperarA(() => [...document.querySelectorAll("[role=radio], li")].filter(visible).find(coincide));
    if (!fila) { cerrar(); throw new Error(`no aparece «${ruta.join(" > ")}»`); }
    (fila.getAttribute("role") === "radio" ? fila : (fila.querySelector('[role=radio], [class*="Cell__clickable"]') || fila)).click();
    await confirmar();
    const v = await esperarA(() => valorDe("catalog-select-dropdown-input"), 4000);
    if (limpio(v) !== limpio(hoja)) throw new Error(`quedó «${v || "vacía"}»`);
    return v;
  }

  async function lista(id, valor, buscador) {
    const input = await esperarA(() => tid(id));
    if (!input) throw new Error("el campo no aparece");
    input.click();
    await esperar(800);
    if (buscador) {
      const b = await esperarA(() => tid(buscador));
      if (!b) throw new Error("no se abrió el buscador");
      poner(b, valor);
      await esperar(1800);
    }
    const t = limpio(valor);
    const op = await esperarA(() => porTexto(valor) ||
      (id.includes("size") ? porTexto(valor, (x) => x.startsWith(t + " |") && x.length < 20) : null), 4000);
    if (!op) { cerrar(); throw new Error(`«${valor}» no aparece`); }
    op.click();
    await confirmar();
    const v = await esperarA(() => valorDe(id), 3000);
    if (!v || !(limpio(v) === t || limpio(v).startsWith(t + " |"))) throw new Error(`quedó «${v || "vacío"}»`);
    return v;
  }

  const partes = (v) => v.split(",").map((s) => s.trim()).filter(Boolean);

  async function colores(deseados) {
    const id = "color-select-dropdown-input";
    const input = await esperarA(() => tid(id));
    if (!input) throw new Error("el campo no aparece");
    const previos = partes(valorDe(id));
    const tocar = previos.filter((c) => !deseados.includes(c)).concat(deseados.filter((c) => !previos.includes(c)));
    if (tocar.length) {
      input.click();
      await esperar(800);
      for (const c of tocar) {
        const op = porTexto(c);
        if (!op) { cerrar(); throw new Error(`«${c}» no aparece`); }
        op.click();
        await esperar(400);
      }
      cerrar();
      await esperar(600);
    }
    const v = valorDe(id);
    if (partes(v).sort().join() !== [...deseados].sort().join()) throw new Error(`quedó «${v}»`);
    return v;
  }

  const paquetes = () => [...document.querySelectorAll('input[id^="package_type_selector_"]')].map((r) => {
    const fila = r.closest('[data-testid$="package-size--cell"]') || r.closest("li") || r.parentElement.parentElement.parentElement;
    return { r, fila, nombre: (fila.innerText || "").split("\n").map((s) => s.trim()).filter((s) => s && s !== "Recomendado")[0] || "" };
  });

  async function paquete(nombre) {
    const p = await esperarA(() => paquetes().find((x) => limpio(x.nombre) === limpio(nombre)));
    if (!p) throw new Error(`«${nombre}» no está disponible`);
    p.fila.click();
    await esperar(400);
    if (!p.r.checked) { p.r.click(); await esperar(400); }
    if (!p.r.checked) throw new Error("no quedó marcado");
    return nombre;
  }

  // ---------------------------------------------------------------- fotos
  let fotos = [];
  const numFotos = () => document.querySelectorAll('[data-testid^="media-select-grid-delete-button-"]').length;

  function foto(base64, nombre) {  // la app las manda de una en una
    const bin = atob(base64), b = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) b[i] = bin.charCodeAt(i);
    fotos.push(new File([b], nombre, { type: "image/jpeg" }));
    return fotos.length;
  }

  // Envíos de fotos terminados. Que salga la miniatura no significa que Vinted tenga la foto: hay que esperar a que
  // acabe su envío (si no, el borrador queda con «Error cargando la foto», 16-12-2026).
  let envios = [], sinMedidor = false;
  try {
    new PerformanceObserver((l) => l.getEntries().forEach((e) => {
      if (/^(fetch|xmlhttprequest)$/.test(e.initiatorType) && /photo|upload|image/i.test(new URL(e.name).pathname)) envios.push(e.responseStatus || 0);
    })).observe({ type: "resource", buffered: true });
  } catch (e) { /* sin medidor: se espera un tiempo fijo */ }

  const botonesFoto = () => [...document.querySelectorAll('[data-testid^="media-select-grid-delete-button-"]')];

  // Aviso de error de foto visible en el formulario
  const errorFoto = () => [...document.querySelectorAll("p, span, div, h3, h4")].some((e) => !e.children.length && visible(e) &&
    /(error|fallo)\s+(al\s+)?(carga|subi)|no se (ha podido|han podido|pudo|pudieron) (cargar|subir)/i.test(e.textContent));

  let hechos = 0;  // fotos y campos terminados: la app lo consulta para enseñar el avance
  async function subirUna(f, i) {
    const selector = () => tid("add-photos-input") || q('input[type=file][accept*="image"]');
    for (let intento = 1; ; intento++) {
      const input = await esperarA(selector);
      if (!input) throw new Error("no aparece «Subir fotos»");
      const antes = envios.length, dt = new DataTransfer();
      dt.items.add(f);
      input.files = dt.files;
      input.dispatchEvent(new Event("change", { bubbles: true }));
      const sale = await esperarA(() => numFotos() > i, 30000);
      // el envío acaba y, tras un momento, no hay ningún aviso de error
      const fin = sale && await esperarA(() => envios.length > antes || errorFoto(), sinMedidor ? 6000 : 40000);
      if (sale && !fin) sinMedidor = true;  // Vinted no deja ver el final del envío: en las demás, un tiempo fijo
      await esperar(fin ? 600 : 2000);
      const malo = !sale || errorFoto() || envios.slice(antes).some((s) => s >= 400);
      if (!malo && numFotos() === i + 1) return;
      if (intento === 3) throw new Error(`la foto ${i + 1} no ha subido bien (3 intentos)`);
      while (numFotos() > i) {  // se quita la que ha fallado y se repite
        const n = numFotos();
        botonesFoto().pop().click();
        if (!await esperarA(() => numFotos() < n, 5000)) throw new Error(`la foto ${i + 1} ha fallado y no se puede quitar`);
      }
      await esperar(1500 * intento);
    }
  }

  async function subirFotos() {
    if (!tid("add-photos-input") && !q('input[type=file][accept*="image"]')) throw new Error("no aparece «Subir fotos»");
    if (numFotos()) throw new Error("el formulario ya tenía fotos");
    const lista = fotos;
    fotos = [];
    for (let i = 0; i < lista.length; i++) { await subirUna(lista[i], i); hechos++; }  // de una en una: también asegura el orden
    if (numFotos() !== lista.length) throw new Error(`han subido ${numFotos()} de ${lista.length}`);
    return `${lista.length}` + (sinMedidor ? " (sin confirmar el envío)" : ", envío terminado");
  }

  // Fotos de un borrador abierto que no se ven (imagen rota o aviso de error)
  async function fotosRotas() {
    const zona = () => {
      const b = botonesFoto();
      let g = b[0];
      while (g && g.parentElement && b.some((x) => !g.contains(x))) g = g.parentElement;
      return b.length === 1 && g ? g.parentElement : g;
    };
    const imgs = () => { const g = zona(); return g ? [...g.querySelectorAll("img")] : []; };
    await esperarA(() => imgs().length && imgs().every((x) => x.complete), 10000);
    const rotas = imgs().filter((x) => x.complete && !x.naturalWidth).length;
    return rotas || (errorFoto() ? 1 : 0);
  }

  // ---------------------------------------------------------------- relleno completo
  function leer() {
    const v = valorDe;
    const p = paquetes().find((x) => x.r.checked);
    return { titulo: v("title--input"), descripcion: v("description--input"), categoria: v("catalog-select-dropdown-input"),
      marca: v("brand-select-dropdown-input"), talla: v("category-size-single-grid-input"),
      estado: v("category-condition-single-list-input"), color: v("color-select-dropdown-input"),
      precio: v("price-input--input"), paquete: p ? p.nombre : "", fotos: numFotos() };
  }

  async function rellenar(f) {
    const pasos = [];
    hechos = 0;
    const paso = async (nombre, fn) => {
      try { pasos.push({ nombre, ok: true, detalle: String((await fn()) || "") }); }
      catch (e) { pasos.push({ nombre, ok: false, detalle: (e && e.message) || String(e) }); }
      hechos++;
    };
    await paso("Fotos", subirFotos);
    await paso("Título", async () => poner(tid("title--input"), f.titulo));
    await paso("Descripción", async () => poner(tid("description--input"), f.descripcion));
    await paso("Categoría", () => categoria(f.categoria));
    await esperar(1000);
    await paso("Marca", () => (f.marca ? lista("brand-select-dropdown-input", f.marca, "brand-search--input")
      : lista("brand-select-dropdown-input", "No se indica la marca")));
    // la talla va en letra; si la lista de Vinted (p. ej. pantalones) solo tiene cinturas, se usa la W de la etiqueta
    if (f.talla || f.tallaAlt) await paso("Talla", async () => {
      try { return await lista("category-size-single-grid-input", f.talla); } catch (e) {
        if (!f.tallaAlt) throw e;
        await esperar(500);
        return await lista("category-size-single-grid-input", f.tallaAlt);
      }
    });
    await paso("Estado", () => lista("category-condition-single-list-input", f.estado));
    await paso("Color", () => colores(f.colores));
    await paso("Precio", async () => {
      const p = tid("price-input--input");
      p.focus(); poner(p, String(f.precio).replace(".", ",")); p.blur();
      await esperar(500);
      if (precioDe(p.value) !== Number(f.precio)) throw new Error(`quedó «${p.value}»`);
      return p.value;
    });
    await paso("Paquete", () => paquete(f.paquete));
    const fallos = comprobar(f);
    return { pasos, fallos, formulario: leer() };
  }

  // En un borrador abierto: otra categoría y otro título. Al cambiar de categoría Vinted puede vaciar campos: se
  // vuelven a poner con lo que tenían. No guarda ni publica. Devuelve lo que no ha quedado bien.
  async function cambiar(f) {
    if (!await esperarA(() => tid("title--input") && valorDe("catalog-select-dropdown-input"), 15000)) throw new Error("el borrador no ha cargado");
    if (bloqueo()) throw new Error("Vinted muestra una verificación");
    const antes = leer(), mal = [], hoja = f.categoria[f.categoria.length - 1];
    const paso = async (nombre, fn) => { try { await fn(); } catch (e) { mal.push(nombre); } };
    if (limpio(antes.categoria) !== limpio(hoja)) {
      await paso("categoría", () => categoria(f.categoria));
      await esperar(1200);
      const corta = (t) => limpio((t || "").split(" |")[0]);
      if (antes.marca && leer().marca !== antes.marca) await paso("marca", () => (/^(no se indica|sin marca)/i.test(antes.marca)
        ? lista("brand-select-dropdown-input", antes.marca) : lista("brand-select-dropdown-input", antes.marca, "brand-search--input")));
      if (antes.talla && corta(leer().talla) !== corta(antes.talla)) await paso("talla", () => lista("category-size-single-grid-input", antes.talla.split(" |")[0]));
      if (antes.estado && leer().estado !== antes.estado) await paso("estado", () => lista("category-condition-single-list-input", antes.estado));
      if (antes.color && leer().color !== antes.color) await paso("color", () => colores(partes(antes.color)));
      if (antes.paquete && leer().paquete !== antes.paquete) await paso("paquete", () => paquete(antes.paquete));
    }
    poner(tid("title--input"), f.titulo);
    await esperar(300);
    const x = leer();
    if (x.titulo !== f.titulo) mal.push("título");
    if (x.descripcion !== antes.descripcion) mal.push("descripción");
    if (x.precio !== antes.precio) mal.push("precio");
    if (x.fotos !== antes.fotos) mal.push("fotos");
    return mal;
  }

  const precioDe = (t) => Number(String(t).replace(/[^\d,]/g, "").replace(",", "."));

  function comprobar(f) {
    const x = leer(), mal = [];
    if (x.titulo !== f.titulo) mal.push("título");
    if (x.descripcion !== f.descripcion) mal.push("descripción");
    if (limpio(x.categoria) !== limpio(f.categoria[f.categoria.length - 1])) mal.push("categoría");
    if (f.marca && limpio(x.marca) !== limpio(f.marca)) mal.push("marca");
    const tallaOk = (t) => t && (limpio(x.talla) === limpio(t) || limpio(x.talla).startsWith(limpio(t) + " |"));
    if ((f.talla || f.tallaAlt) && !tallaOk(f.talla) && !tallaOk(f.tallaAlt)) mal.push("talla");
    if (x.estado !== f.estado) mal.push("estado");
    if (partes(x.color).sort().join() !== [...f.colores].sort().join()) mal.push("color");
    if (precioDe(x.precio) !== Number(f.precio)) mal.push("precio");
    if (limpio(x.paquete) !== limpio(f.paquete)) mal.push("paquete");
    if (x.fotos !== f.numFotos) mal.push(`fotos (${x.fotos} de ${f.numFotos})`);
    return mal;
  }

  // Pulsa «Guardar borrador» una sola vez, y solo si todo coincide. El resultado lo comprueba la app en el perfil.
  let pulsado = false;
  function guardarBorrador(f) {
    if (pulsado) throw new Error("ya se había pulsado «Guardar borrador»");
    if (bloqueo()) throw new Error("Vinted muestra una verificación");
    // en automático (lo pidió el usuario, 16-12-2026) un dato suelto que no encaje se avisa y lo corrige él en el
    // borrador; las fotos, el título y la descripción tienen que estar bien siempre
    const mal = comprobar(f).filter((x) => !f.tolerar || /^(fotos|título|descripción)/.test(x));
    if (mal.length) throw new Error("no coincide: " + mal.join(", "));
    const b = tid("upload-form-save-draft-button");
    if (!b || b.innerText.trim() !== "Guardar borrador") throw new Error("el formulario no ofrece «Guardar borrador»");
    if (b.disabled) throw new Error("«Guardar borrador» está desactivado");
    pulsado = true;
    setTimeout(() => b.click(), 50);  // responde a la app antes de que Vinted cambie de página
    return true;
  }

  window.AV = { avance: () => hechos, estado, miembro, borradores, foto, rellenar, cambiar, leer, fotosRotas, guardarBorrador };
})();
