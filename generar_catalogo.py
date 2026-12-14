"""Crea los datos de la app del iPhone a partir del código del portátil (una sola fuente de verdad):
- AutoVinted/catalogo.json: tipos, estados, colores y paquetes del formulario.
- AutoVinted/datos.json: reglas de títulos (tus plantillas), marcas, modelos y precios orientativos.
- modelo/prompts.json: las descripciones en texto que usa FashionCLIP; GitHub calcula con ellas los vectores.
No incluye fotos, cuentas, claves ni nombres de usuario (los precios van agregados por tipo y marca)."""
import json
import statistics
import sys
from pathlib import Path

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI.parent))
from autovinted import ficha_app, local, medidas, ocr, plantillas, precios, vision  # noqa: E402


def escribir(ruta, datos):
    ruta.parent.mkdir(parents=True, exist_ok=True)
    ruta.write_text(json.dumps(datos, ensure_ascii=False, indent=1), encoding="utf-8")


escribir(AQUI / "AutoVinted" / "catalogo.json", {
    "tipos": [{"nombre": n, "categoria": t["cat"], "talla": t["talla"]} for n, t in local.TIPOS.items()],
    "estados": ficha_app.ESTADOS_VINTED, "colores": list(ficha_app.COLORES_VISION), "paquetes": ficha_app.PAQUETES})

# --- precios orientativos: mediana de tus anuncios por tipo y por tipo+marca (como precios.proponer)
grupos = {}
for a in precios.cargar():
    if a.get("tipo") and a.get("precio"):
        grupos.setdefault((a["tipo"], ""), []).append(a["precio"])
        if (a.get("marca") or "").strip():
            grupos.setdefault((a["tipo"], a["marca"].strip().lower()), []).append(a["precio"])
tabla_precios = {}
for (tipo, marca), lista in grupos.items():
    if len(lista) >= 2:
        tabla_precios.setdefault(tipo, {})[marca or "_"] = [round(statistics.median(lista)), len(lista)]

guia = json.loads(plantillas.ARCHIVO.read_text(encoding="utf-8"))
escribir(AQUI / "AutoVinted" / "datos.json", {
    "tipos": {n: {"en": t["en"], "talla": t["talla"], "estilos": t["estilos"], "corte": t["corte"],
                  "marca": t["marca"] or "", "familia": vision.FAMILIA[n]} for n, t in local.TIPOS.items()},
    "plantillas": {**{k: v for k, v in guia.items() if not k.startswith("_") and isinstance(v, list)},
                   **{k: guia[o] for k, o in plantillas.PLANTILLAS_DE.items() if k not in guia and o in guia}},
    "propias": guia.get("_propias", {}),
    "marcas_ejemplo": plantillas.MARCAS_EJEMPLO, "sin_comprobar": plantillas.SIN_COMPROBAR,
    "quitar_tipo": plantillas.QUITAR_TIPO,
    "opcionales": plantillas.OPCIONALES, "colores_en": sorted(plantillas.COLORES_EN),
    "marcas": ocr.marcas_conocidas(), "no_marca": sorted(ocr.NO_MARCA),
    "corte_titulo": medidas.CORTE_TITULO, "corte_es": medidas.CORTE_ES,
    "palabras_corte": [[p, c] for p, c in medidas.PALABRAS_ETIQUETA],
    "w_es": {str(k): v for k, v in local.W_ES.items()},
    "precios": tabla_precios, "regla_precio": precios.REGLA_LOCAL,
})

def palabras_visibles(titulo):
    import re
    t = " " + titulo + " "
    for m in sorted(plantillas.MARCAS_EJEMPLO, key=len, reverse=True):
        t = re.sub(r"(?<![\w'])" + re.escape(m) + r"(?![\w'])", " ", t, flags=re.I)
    for patron in (r"\d0s", r"made in \w+", r"limited edition", r"unique edition", r"\bap\b"):
        t = re.sub(patron, " ", t, flags=re.I)
    return " ".join(t.split())


escribir(AQUI / "modelo" / "prompts.json", {
    "tipo": {**vision.PROMPTS_TIPO, **vision.PROMPTS_OTROS},
    "vista": vision.PROMPTS_VISTA,
    "marca": {**{m: [f"a garment with the {m} logo", f"{m} logo printed on clothing"] for m in vision.MARCAS_LOGO},
              "(sin logo)": ["a plain garment without any logo", "plain clothing with no brand visible"]},
    "color": {k: [f"a {v} garment", f"{v} clothing"] for k, v in ficha_app.COLORES_VISION.items()},
    "corte": vision.PROMPTS_CORTE,
    # cada título de la academia con sus palabras que se VEN en una foto (Oxford, Linen, Oversized, Button Down…);
    # sin marcas de ejemplo, décadas, «Made in» ni «Limited Edition». La app elige el que más se parece a la prenda.
    "plantilla": {f"{tipo}#{i}": [palabras_visibles(p)]
                  for tipo in local.TIPOS
                  for i, p in enumerate(guia.get(tipo) or guia.get(plantillas.PLANTILLAS_DE.get(tipo, ""), []))},
    # camisetas: categoría «Camisetas estampadas» o «Camisetas lisas»
    "estampado": {"estampada": ["a t-shirt with a large printed logo or graphic", "a graphic print tee"],
                  "lisa": ["a plain t-shirt with no print", "a solid color t-shirt without graphics"]},
})
print(len(local.TIPOS), "tipos ·", sum(len(v) for v in guia.values() if isinstance(v, list)), "plantillas ·",
      len(tabla_precios), "tipos con precio")
