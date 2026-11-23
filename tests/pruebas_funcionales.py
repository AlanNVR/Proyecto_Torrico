"""Pruebas funcionales: ejecutan la aplicación contra PostgreSQL real y comprueban
tanto la respuesta de la interfaz como el estado de la base de datos.
Uso (desde la raíz del proyecto):  python -m tests.pruebas_funcionales
Reinicia la base de datos con los scripts de database/ antes de ejecutar."""
import json, re, threading
from datetime import date, timedelta
from pathlib import Path

from app.app import app
from app.db import get_connection
from app.validators import cedula_valida

RAIZ = Path(__file__).resolve().parent.parent
RESULTADOS = []
HOY = date.today()
d = lambda n: (HOY + timedelta(days=n)).isoformat()


def _sentencias_sql(texto):
    """Divide un script SQL en sentencias: quita los comentarios '--', separa
    por ';' y descarta fragmentos vacíos. Válido para scripts sin bloques
    $$ ni literales que contengan ';' o '--' (como los de database/)."""
    sin_comentarios = "\n".join(l.split("--", 1)[0] for l in texto.splitlines())
    return [s.strip() for s in sin_comentarios.split(";") if s.strip()]


def reiniciar_bd():
    """Recrea las tablas y los datos de prueba dentro de la base actual.
    Se usa autocommit y cada sentencia del esquema se ejecuta por separado.
    La base de pruebas debe existir previamente; 01_schema.sql ya no
    contiene CREATE DATABASE y reconstruye todas las tablas desde cero."""
    with get_connection() as conn:
        conn.autocommit = True
        conn.execute("DROP TABLE IF EXISTS reserva, huesped, habitacion CASCADE")
        esquema = _sentencias_sql((RAIZ / "database" / "01_schema.sql").read_text(encoding="utf-8"))
        for sentencia in esquema:
            conn.execute(sentencia)
        conn.execute((RAIZ / "database" / "02_datos_prueba.sql").read_text(encoding="utf-8"))


def consulta(sql, params=()):
    with get_connection() as conn:
        return conn.execute(sql, params).fetchall()


def mensaje(html):
    m = re.findall(r'<div class="msg (ok|error)">(.*?)</div>', html, re.S)
    return " | ".join(t.strip() for _, t in m) if m else "(sin mensaje)"


def registrar(pid, req, desc, datos, esperado, obtenido, ok):
    RESULTADOS.append(dict(id=pid, requisito=req, descripcion=desc, datos=datos,
                           esperado=esperado, obtenido=obtenido, resultado="APROBADA" if ok else "FALLIDA"))
    print(f"[{'OK ' if ok else 'ERR'}] {pid} {req}: {desc}\n       obtenido: {obtenido}")


def post(c, url, data):
    return c.post(url, data=data, follow_redirects=True).get_data(as_text=True)


def main():
    reiniciar_bd()
    c = app.test_client()
    assert cedula_valida("1712345675") and not cedula_valida("1712345676")

    # ---------------- RF-01 Huéspedes ----------------
    n0 = consulta("SELECT count(*) n FROM huesped")[0]["n"]
    h = post(c, "/huespedes/nuevo", dict(cedula="0102030400", nombres="Ana", apellidos="Mora Cedeño",
                                        correo="ana@example.com", telefono="0991234567"))
    fila = consulta("SELECT * FROM huesped WHERE cedula='0102030400'")
    registrar("P01", "RF-01", "Registrar huésped con datos válidos",
              "cédula 0102030400, Ana Mora Cedeño, tel 0991234567",
              "Se guarda el huésped y aparece en la lista", mensaje(h) + f" | filas en BD: {len(fila)}",
              len(fila) == 1 and "registrado correctamente" in h)

    h = post(c, "/huespedes/nuevo", dict(cedula="0102030400", nombres="Otra", apellidos="Persona", telefono="0990000000"))
    n1 = consulta("SELECT count(*) n FROM huesped")[0]["n"]
    registrar("P02", "RF-01", "Rechazar cédula duplicada", "cédula 0102030400 (ya registrada)",
              "Rechaza el registro con mensaje; no se crea fila", mensaje(h) + f" | total huéspedes: {n1}",
              "Ya existe un huésped" in h and n1 == n0 + 1)

    h = post(c, "/huespedes/nuevo", dict(cedula="0102030401", nombres="Luis", apellidos="Test", telefono="0990000000"))
    registrar("P03", "RF-01", "Rechazar cédula con dígito verificador incorrecto", "cédula 0102030401",
              "Rechaza el registro: cédula no válida", mensaje(h), "cédula no es válida" in h)

    h = post(c, "/huespedes/nuevo", dict(cedula="1801234566", nombres="Eva", apellidos="Ruiz", correo="sin-arroba", telefono="12"))
    registrar("P04", "RF-01", "Rechazar correo y teléfono con formato inválido", "correo 'sin-arroba', teléfono '12'",
              "Rechaza con mensajes de correo y teléfono", mensaje(h),
              "correo electrónico" in h and "teléfono" in h)

    idh = fila[0]["id_huesped"]
    h = post(c, f"/huespedes/{idh}/editar", dict(cedula="0102030400", nombres="Ana", apellidos="Mora Cedeño",
                                                 correo="ana@example.com", telefono="0987654321"))
    tel = consulta("SELECT telefono FROM huesped WHERE id_huesped=%s", (idh,))[0]["telefono"]
    registrar("P05", "RF-01", "Actualizar teléfono de un huésped", "nuevo teléfono 0987654321",
              "El cambio se refleja en PostgreSQL", mensaje(h) + f" | teléfono en BD: {tel}", tel == "0987654321")

    h = post(c, f"/huespedes/{idh}/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM huesped WHERE id_huesped=%s", (idh,))[0]["n"]
    registrar("P06", "RF-01", "Eliminar huésped sin reservas", f"id_huesped {idh}",
              "El huésped se elimina de la base", mensaje(h) + f" | filas en BD: {quedan}", quedan == 0)

    h = post(c, "/huespedes/1/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM huesped WHERE id_huesped=1")[0]["n"]
    registrar("P07", "RF-01", "Impedir eliminar huésped con reservas", "id_huesped 1 (tiene reserva RES-0001)",
              "Rechaza la eliminación y conserva la fila", mensaje(h) + f" | filas en BD: {quedan}",
              "tiene reservas" in h and quedan == 1)

    inyeccion = "' OR '1'='1"
    h = c.get("/huespedes", query_string={"q": inyeccion}).get_data(as_text=True)
    total = consulta("SELECT count(*) n FROM huesped")[0]["n"]
    registrar("P08", "RNF-01", "Intento de inyección SQL en la búsqueda (consulta parametrizada)",
              f"q = {inyeccion}", "No devuelve registros ni altera la tabla",
              ("lista vacía" if "No hay huéspedes" in h else "devolvió filas") + f" | huéspedes en BD: {total}",
              "No hay huéspedes" in h and total >= 3)

    # ---------------- RF-02 Disponibilidad ----------------
    # Seed: hab 102 reservada (hoy+2 a hoy+5), hab 201 reservada (hoy+1 a hoy+3), hab 203 en mantenimiento
    h = c.get("/disponibilidad", query_string={"entrada": d(3), "salida": d(4)}).get_data(as_text=True)
    nums = re.findall(r"<tr><td>(\d{3})</td>", h)
    registrar("P09", "RF-02", "Consultar disponibilidad en un rango con habitaciones ocupadas",
              f"entrada {d(3)}, salida {d(4)}", "No aparece la 102 (reservada) ni la 203 (mantenimiento)",
              "habitaciones libres: " + ", ".join(nums), "102" not in nums and "203" not in nums and "101" in nums)

    h = c.get("/disponibilidad", query_string={"entrada": d(5), "salida": d(7)}).get_data(as_text=True)
    nums = re.findall(r"<tr><td>(\d{3})</td>", h)
    registrar("P10", "RF-02", "La habitación vuelve a estar libre el día de salida de la reserva anterior",
              f"entrada {d(5)} (= salida de RES-0001), salida {d(7)}", "La 102 aparece como libre",
              "habitaciones libres: " + ", ".join(nums), "102" in nums)

    h = c.get("/disponibilidad", query_string={"entrada": d(8), "salida": d(8)}).get_data(as_text=True)
    registrar("P11", "RF-02", "Rechazar rango con salida igual a la entrada", f"entrada {d(8)}, salida {d(8)}",
              "Mensaje de error y sin resultados", mensaje(h), "posterior a la de entrada" in h)

    # ---------------- RF-04 Reservas ----------------
    antes = consulta("SELECT count(*) n FROM reserva")[0]["n"]
    h = post(c, "/reservas/nueva", dict(id_huesped=3, id_habitacion=1, fecha_entrada=d(10), fecha_salida=d(12)))
    fila = consulta("SELECT * FROM reserva WHERE id_habitacion=1 AND fecha_entrada=%s", (d(10),))
    registrar("P12", "RF-04", "Registrar reserva válida", f"huésped 3, hab. 101, {d(10)} a {d(12)}",
              "Se guarda con código y estado pendiente",
              mensaje(h) + (f" | BD: {fila[0]['codigo']} / {fila[0]['estado']}" if fila else " | sin fila"),
              len(fila) == 1 and fila[0]["estado"] == "pendiente")
    h = c.get("/disponibilidad", query_string={"entrada": d(10), "salida": d(12)}).get_data(as_text=True)
    registrar("P13", "RF-02", "Una habitación recién reservada deja de aparecer como disponible",
              f"consulta {d(10)} a {d(12)} tras reservar la 101", "La 101 no aparece",
              "101 listada" if re.search(r"<tr><td>101</td>", h) else "101 no listada",
              not re.search(r"<tr><td>101</td>", h))

    h = post(c, "/reservas/nueva", dict(id_huesped=2, id_habitacion=1, fecha_entrada=d(11), fecha_salida=d(13)))
    n = consulta("SELECT count(*) n FROM reserva WHERE id_habitacion=1")[0]["n"]
    registrar("P14", "RF-04", "Rechazar reserva con fechas solapadas", f"hab. 101, {d(11)} a {d(13)} (solapa con {d(10)}-{d(12)})",
              "Rechaza y no crea la reserva", mensaje(h) + f" | reservas hab. 101 en BD: {n}",
              "ya está reservada" in h and n == 1)

    h = post(c, "/reservas/nueva", dict(id_huesped=2, id_habitacion=1, fecha_entrada=d(12), fecha_salida=d(14)))
    registrar("P15", "RF-04", "Permitir reserva que empieza el día de salida de otra", f"hab. 101, {d(12)} a {d(14)}",
              "Se registra correctamente", mensaje(h), "registrada correctamente" in h)

    h = post(c, "/reservas/nueva", dict(id_huesped=2, id_habitacion=6, fecha_entrada=d(10), fecha_salida=d(12)))
    registrar("P16", "RF-04", "Rechazar reserva de habitación en mantenimiento", "hab. 203 (mantenimiento)",
              "Rechaza con mensaje de mantenimiento", mensaje(h), "mantenimiento" in h and "registrada" not in h)

    h = post(c, "/reservas/nueva", dict(id_huesped=2, id_habitacion=3, fecha_entrada=d(-3), fecha_salida=d(-1)))
    registrar("P17", "RF-04", "Rechazar fecha de entrada en el pasado", f"entrada {d(-3)}",
              "Rechaza la reserva", mensaje(h), "en el pasado" in h)

    h = post(c, "/reservas/nueva", dict(id_huesped=2, id_habitacion=3, fecha_entrada=d(20), fecha_salida=d(18)))
    registrar("P18", "RF-04", "Rechazar salida anterior a la entrada", f"entrada {d(20)}, salida {d(18)}",
              "Rechaza la reserva", mensaje(h), "posterior a la de entrada" in h)

    h = post(c, "/reservas/nueva", dict(id_huesped=2, id_habitacion=3, fecha_entrada=d(20), fecha_salida=d(60)))
    registrar("P19", "RF-04", "Rechazar estadía de más de 30 noches", "40 noches",
              "Rechaza la reserva", mensaje(h), "30 noches" in h)

    h = post(c, "/reservas/nueva", dict(id_huesped=999, id_habitacion=3, fecha_entrada=d(20), fecha_salida=d(22)))
    registrar("P20", "RF-04", "Rechazar reserva sin huésped registrado", "id_huesped 999",
              "Rechaza con mensaje", mensaje(h), "huésped registrado" in h)

    # Concurrencia: dos reservas simultáneas para la misma habitación y fechas
    resultados = []
    barrera = threading.Barrier(2)
    def intento(idh):
        cl = app.test_client(); barrera.wait()
        resultados.append(post(cl, "/reservas/nueva", dict(id_huesped=idh, id_habitacion=5, fecha_entrada=d(30), fecha_salida=d(33))))
    hilos = [threading.Thread(target=intento, args=(i,)) for i in (1, 2)]
    [t.start() for t in hilos]; [t.join() for t in hilos]
    n = consulta("SELECT count(*) n FROM reserva WHERE id_habitacion=5 AND fecha_entrada=%s", (d(30),))[0]["n"]
    registrar("P21", "RNF-03", "Dos reservas simultáneas para la misma habitación y fechas", "2 solicitudes a la vez, hab. 202",
              "Solo una se registra", " / ".join(mensaje(r) for r in resultados) + f" | filas en BD: {n}", n == 1)

    # Actualizar / consultar / eliminar
    idr = consulta("SELECT id_reserva FROM reserva WHERE codigo='RES-0002'")[0]["id_reserva"]
    h = post(c, f"/reservas/{idr}/editar", dict(fecha_entrada=d(1), fecha_salida=d(3), estado="confirmada"))
    est = consulta("SELECT estado FROM reserva WHERE id_reserva=%s", (idr,))[0]["estado"]
    registrar("P22", "RF-04", "Confirmar una reserva pendiente (actualización)", "RES-0002 → confirmada",
              "El estado cambia en PostgreSQL", mensaje(h) + f" | estado en BD: {est}", est == "confirmada")

    id12 = consulta("SELECT id_reserva FROM reserva WHERE id_habitacion=1 AND fecha_entrada=%s", (d(12),))[0]["id_reserva"]
    h = post(c, f"/reservas/{id12}/editar", dict(fecha_entrada=d(11), fecha_salida=d(14), estado="pendiente"))
    registrar("P23", "RF-04", "Rechazar cambio de fechas que se solapa con otra reserva", f"nueva entrada {d(11)} en hab. 101",
              "Rechaza la modificación", mensaje(h), "ya está reservada" in h)

    h = c.get("/reservas", query_string={"codigo": "res-0001"}).get_data(as_text=True)
    registrar("P24", "RF-05", "Consultar estado de una reserva por código", "código RES-0001",
              "Muestra estado, fechas y habitación 102",
              "RES-0001 / confirmada / hab 102" if all(x in h for x in ("RES-0001", "confirmada", "<td>102</td>")) else "no encontrada",
              all(x in h for x in ("RES-0001", "confirmada", "<td>102</td>")) and "RES-0002" not in h)

    h = post(c, f"/reservas/{id12}/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM reserva WHERE id_reserva=%s", (id12,))[0]["n"]
    registrar("P25", "RF-04", "Eliminar una reserva", f"id_reserva {id12}", "La fila desaparece de PostgreSQL",
              mensaje(h) + f" | filas en BD: {quedan}", quedan == 0)

    # ---------------- RF-03 Habitaciones ----------------
    n0 = consulta("SELECT count(*) n FROM habitacion")[0]["n"]
    h = post(c, "/habitaciones/nuevo", dict(numero="301", tipo="suite", capacidad="4",
                                            tarifa_noche="95.50", estado="disponible"))
    fila = consulta("SELECT * FROM habitacion WHERE numero='301'")
    registrar("P26", "RF-03", "Registrar habitación válida", "hab. 301 suite, capacidad 4, tarifa 95.50",
              "Se guarda y aparece en la lista", mensaje(h) + f" | filas en BD: {len(fila)}",
              len(fila) == 1 and "registrada correctamente" in h)

    h = post(c, "/habitaciones/nuevo", dict(numero="301", tipo="doble", capacidad="2",
                                            tarifa_noche="40", estado="disponible"))
    n1 = consulta("SELECT count(*) n FROM habitacion")[0]["n"]
    registrar("P27", "RF-03", "Rechazar número de habitación duplicado", "número 301 (ya existe)",
              "Rechaza el registro; no se crea fila", mensaje(h) + f" | total habitaciones: {n1}",
              "Ya existe una habitación" in h and n1 == n0 + 1)

    h = post(c, "/habitaciones/nuevo", dict(numero="302", tipo="presidencial", capacidad="0",
                                            tarifa_noche="-5", estado="ocupada"))
    registrar("P28", "RF-03", "Rechazar tipo, capacidad y tarifa inválidos", "tipo 'presidencial', capacidad 0, tarifa -5",
              "Rechaza con mensajes de tipo, capacidad y tarifa", mensaje(h),
              "tipo de habitación" in h and "capacidad" in h and "tarifa" in h)

    idhab = fila[0]["id_habitacion"]
    h = post(c, f"/habitaciones/{idhab}/editar", dict(numero="301", tipo="suite", capacidad="3",
                                                      tarifa_noche="99.00", estado="mantenimiento"))
    fila2 = consulta("SELECT capacidad, tarifa_noche, estado FROM habitacion WHERE id_habitacion=%s", (idhab,))[0]
    registrar("P29", "RF-03", "Actualizar habitación (capacidad, tarifa y estado)",
              "capacidad 3, tarifa 99.00, estado mantenimiento",
              "Los cambios se reflejan en PostgreSQL",
              mensaje(h) + f" | BD: {fila2['capacidad']} / {fila2['tarifa_noche']} / {fila2['estado']}",
              fila2["capacidad"] == 3 and fila2["estado"] == "mantenimiento")

    h = post(c, f"/habitaciones/{idhab}/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM habitacion WHERE id_habitacion=%s", (idhab,))[0]["n"]
    registrar("P30", "RF-03", "Eliminar habitación sin reservas", f"id_habitacion {idhab}",
              "La habitación se elimina de la base", mensaje(h) + f" | filas en BD: {quedan}", quedan == 0)

    h = post(c, "/habitaciones/2/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM habitacion WHERE id_habitacion=2")[0]["n"]
    registrar("P31", "RF-03", "Impedir eliminar habitación con reservas", "hab. 102 (tiene reserva RES-0001)",
              "Rechaza la eliminación y conserva la fila", mensaje(h) + f" | filas en BD: {quedan}",
              "tiene reservas" in h and quedan == 1)

    ok = sum(r["resultado"] == "APROBADA" for r in RESULTADOS)
    print(f"\nResumen: {ok}/{len(RESULTADOS)} pruebas aprobadas")
    (RAIZ / "tests" / "resultados_pruebas.json").write_text(json.dumps(RESULTADOS, ensure_ascii=False, indent=1), encoding="utf-8")
    lineas = ["# Resultados de pruebas funcionales", "",
              "| ID | Req. | Descripción | Datos | Esperado | Obtenido | Resultado |", "|---|---|---|---|---|---|---|"]
    for r in RESULTADOS:
        lineas.append("| " + " | ".join(str(r[k]).replace("|", "/") for k in
                      ("id", "requisito", "descripcion", "datos", "esperado", "obtenido", "resultado")) + " |")
    lineas += ["", f"**Resumen:** {ok}/{len(RESULTADOS)} pruebas aprobadas"]
    (RAIZ / "tests" / "resultados_pruebas.md").write_text("\n".join(lineas), encoding="utf-8")
    return 0 if ok == len(RESULTADOS) else 1


if __name__ == "__main__":
    raise SystemExit(main())
