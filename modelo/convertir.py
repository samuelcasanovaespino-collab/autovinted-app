"""Se ejecuta en GitHub (Linux): convierte la parte de imagen de Marqo FashionCLIP (el mismo modelo que usa el
portátil) al formato nativo del iPhone (Core ML) y calcula los vectores de las descripciones de prompts.json.
Uso: python convertir.py <carpeta de salida>"""
import json
import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import open_clip
import torch

AQUI = Path(__file__).resolve().parent
SALIDA = Path(sys.argv[1])
SALIDA.mkdir(parents=True, exist_ok=True)
NOMBRE = "hf-hub:Marqo/marqo-fashionCLIP"
MEAN = [0.48145466, 0.4578275, 0.40821073]
STD = [0.26862954, 0.26130258, 0.27577711]

modelo, _, _ = open_clip.create_model_and_transforms(NOMBRE)
modelo.eval()
tok = open_clip.get_tokenizer(NOMBRE)


class Imagen(torch.nn.Module):
    """Entrada: imagen RGB 224×224 en 0-1. Salida: vector de 512 normalizado (como vision.embeddings)."""

    def __init__(self, visual):
        super().__init__()
        self.visual = visual
        self.register_buffer("mean", torch.tensor(MEAN).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor(STD).view(1, 3, 1, 1))

    def forward(self, x):
        e = self.visual((x - self.mean) / self.std)
        return e / e.norm(dim=-1, keepdim=True)


envoltorio = Imagen(modelo.visual).eval()
for p in envoltorio.parameters():
    p.requires_grad_(False)
torch.backends.mha.set_fastpath_enabled(False)  # Core ML no conoce la atención «rápida» fusionada de PyTorch
ejemplo = torch.rand(1, 3, 224, 224)
trazado = torch.jit.trace(envoltorio, ejemplo)
with torch.no_grad():
    referencia = envoltorio(ejemplo).numpy()
ml = ct.convert(trazado, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS17,
                compute_precision=ct.precision.FLOAT16,
                inputs=[ct.ImageType(name="imagen", shape=(1, 3, 224, 224), scale=1 / 255.0,
                                     color_layout=ct.colorlayout.RGB)],
                outputs=[ct.TensorType(name="vector")])
ml.short_description = "Marqo FashionCLIP (imagen) para AutoVinted"
ml.save(str(SALIDA / "FashionCLIP.mlpackage"))
print("modelo guardado; vector de prueba:", referencia.shape)


def vector(frases):
    textos = [f if f.startswith("a ") else "a photo of " + f for f in frases]
    with torch.no_grad():
        e = modelo.encode_text(tok(textos)).float()
    e = e / e.norm(dim=-1, keepdim=True)
    m = e.mean(dim=0)
    m = m / m.norm()
    return [round(float(x), 6) for x in m]


prompts = json.loads((AQUI / "prompts.json").read_text(encoding="utf-8"))
textos = {grupo: {clave: vector(frases) for clave, frases in tabla.items()} for grupo, tabla in prompts.items()}
(SALIDA / "textos.json").write_text(json.dumps(textos), encoding="utf-8")
print("textos:", {g: len(t) for g, t in textos.items()})
# comprobación para el portátil: vectores de unas frases fijas (se comparan con el modelo ONNX local)
control = {f: vector([f]) for f in ["a photo of a hoodie", "a black garment", "a photo of straight leg jeans"]}
(SALIDA / "control.json").write_text(json.dumps(control), encoding="utf-8")
print("ok", np.isfinite(referencia).all())
