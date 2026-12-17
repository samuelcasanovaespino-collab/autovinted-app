import Foundation

// Prueba, al compilar, de lo que la app deduce de los cambios (datos inventados).
var mal = 0
func ok(_ c: Bool, _ t: String) { print(c ? "bien" : "MAL", t); if !c { mal += 1 } }

func ficha(_ marca: String, _ talla: String, _ color: String, _ precio: Double, _ categoria: String = "Chinos") -> FichaVinted {
    FichaVinted(["titulo": "x", "categoria": categoria, "marca": marca, "talla": talla, "color": color,
                 "precio": String(format: "%.2f", precio).replacingOccurrences(of: ".", with: ",") + " €", "fotos": 5])
}
func reg(_ n: Int, tipo: String = "Chinos", etiqueta: String = "", v: [Float] = [], _ a: FichaVinted, _ b: FichaVinted?) -> Registro {
    var r = Registro(id: "\(n)", cuenta: UUID(), puesto: a)
    r.tipo = tipo; r.etiqueta = etiqueta; r.clase = "W"; r.vector = v; r.ahora = b; r.tipoAhora = tipo
    return r
}

let f = FichaVinted(["titulo": " a ", "categoria": "Chinos", "marca": "No se indica la marca", "talla": "W33 | ES 42", "precio": "1.234,50 €", "fotos": 3])
ok(f.marca.isEmpty && f.talla == "W33" && f.precio == 1234.5 && f.completa, "lee el formulario")
ok(!FichaVinted([:]).completa, "una página a medio cargar no cuenta")

let t1 = reg(1, etiqueta: "W32 L30", ficha("Dockers", "M", "Azul", 15.95), ficha("Dockers", "L", "Azul", 15.95))
let t2 = reg(2, etiqueta: "W32 L30", ficha("Levi's", "M", "Azul", 15.95), ficha("Levi's", "M", "Azul", 15.95))
ok(Lecciones.talla([t1, t2], etiqueta: "w32 l30", clase: "W", marca: "Dockers") == "L", "talla corregida de esa marca")
ok(Lecciones.talla([t1, t2], etiqueta: "W32 L30", clase: "W", marca: "Levi's") == nil, "en otra marca que dejaste igual, no cambia")
ok(Lecciones.talla([t1], etiqueta: "W34", clase: "W", marca: "Dockers") == nil, "otra etiqueta no se toca")
ok(Lecciones.talla([t1], etiqueta: "M", clase: "W", marca: "Dockers") == nil, "si la etiqueta ya es una letra, manda ella")

let p1 = reg(1, ficha("Nike", "M", "Azul", 15.95), ficha("Nike", "M", "Azul", 24.95))
let p2 = reg(2, ficha("Puma", "M", "Azul", 15.95), ficha("Puma", "M", "Azul", 15.95))
ok(Lecciones.precio([p1, p2], tipo: "Chinos", marca: "Nike") == 25, "precio corregido")
ok(Lecciones.precio([p1, p2], tipo: "Chinos", marca: "Puma") == nil, "precio que dejaste igual")
ok(Lecciones.precio([p1], tipo: "Polo", marca: "Nike") == nil, "otro tipo no se toca")
ok(Lecciones.precio([p1], tipo: "Chinos", marca: "Adidas") == nil, "una sola corrección no cambia las demás marcas")

let m1 = reg(1, ficha("Gap", "M", "Azul", 15), ficha("Gant", "M", "Azul", 15))
ok(Lecciones.marca([m1], propuesta: "Gap") == nil, "una marca corregida una vez no basta")
ok(Lecciones.marca([m1, m1], propuesta: "gap") == "Gant", "corregida dos veces, se aprende")
ok(Lecciones.marcasNuevas([m1, m1, p1]) == ["Gant"], "marcas que has escrito tú")

let gris: [Float] = [1, 0], otro: [Float] = [0, 1]
let c1 = reg(1, v: gris, ficha("", "M", "Gris", 15), ficha("", "M", "Negro", 15)), c2 = reg(2, v: gris, ficha("", "M", "Gris", 15), ficha("", "M", "Negro", 15))
let c3 = reg(3, v: gris, ficha("", "M", "Gris", 15), ficha("", "M", "Gris", 15))
func color(_ l: [Registro], _ p: String, _ v: [Float]) -> String? {
    Lecciones.parecidas(l, propuesto: p, vector: v, puesto: { $0.puesto.color }, ahora: { $0.ahora?.color })
}
ok(color([c1, c2], "Gris", gris) == "Negro", "color corregido en dos prendas parecidas")
ok(color([c1], "Gris", gris) == nil, "con una sola no cambia")
ok(color([c1, c2], "Gris", otro) == nil, "si la prenda no se parece, no cambia")
ok(color([c1, c2, c3, c3], "Gris", gris) == nil, "si otras veces lo dejaste, no cambia")

let tipos = [(nombre: "Vaqueros anchos", hoja: "Pantalones anchos"), (nombre: "Chándal", hoja: "Pantalones anchos"), (nombre: "Polo", hoja: "Polos")]
ok(Lecciones.tipo(categoria: "Polos", antes: "Camiseta", tipos: tipos) == "Polo", "tipo por la categoría nueva")
ok(Lecciones.tipo(categoria: "Pantalones anchos", antes: "Chinos", tipos: tipos) == nil, "si no está claro, no se aprende")
ok(Lecciones.tipo(categoria: "Pantalones anchos", antes: "Vaqueros rectos", tipos: tipos) == "Vaqueros anchos", "vaqueros")
ok(p1.cambios.map(\.campo) == ["Precio"] && p2.cambios.isEmpty, "detecta solo lo que cambia")
exit(mal == 0 ? 0 : 1)
