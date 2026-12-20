"""Pruebas contra una base PostgreSQL nueva cuyo nombre termine en _pruebas."""
import os
import re
from decimal import Decimal
import threading
from datetime import timedelta
from pathlib import Path
from uuid import uuid4

from app.app import app
from app.contenido_publico import CAMPOS_SITIO
from app.db import get_connection
from app.validators import cedula_valida, hoy_hotel

RAIZ = Path(__file__).resolve().parent.parent
RESULTADOS = []
HOY = hoy_hotel()
d = lambda n: (HOY + timedelta(days=n)).isoformat()


def preparar_bd():
    os.environ["DB_SCHEMA"] = "torrico"
    with get_connection() as conn:
        conn.autocommit = True
        nombre = conn.execute("SELECT current_database() AS nombre").fetchone()["nombre"]
        tablas = conn.execute("SELECT 1 FROM pg_tables WHERE schemaname = 'public' LIMIT 1").fetchone()
        if not nombre.endswith("_pruebas") or tablas:
            raise RuntimeError("Usa una base nueva y vacía cuyo nombre termine en _pruebas.")
        conn.execute((RAIZ / "database" / "hotel_torrico.sql").read_text(encoding="utf-8"))
        conn.execute("SET search_path TO torrico, extensions")
        conn.execute((RAIZ / "tests" / "datos_pruebas.sql").read_text(encoding="utf-8"))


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
    with c.session_transaction() as sesion:
        data = {"csrf": sesion.get("csrf", ""), **data}
    return c.post(url, data=data, follow_redirects=True).get_data(as_text=True)


def cliente(nombre="prueba_admin"):
    c = app.test_client()
    c.get("/login")
    with c.session_transaction() as sesion:
        csrf = sesion["csrf"]
    respuesta = c.post("/login", data={"nombre_usuario": nombre, "clave": "PruebasTorrico2026", "csrf": csrf})
    assert respuesta.status_code == 302, f"Fallo al iniciar sesión como {nombre}"
    with c.session_transaction() as sesion:
        assert sesion["nombre_usuario"] == nombre
        sesion["csrf"] = "token-pruebas"
    return c


def probar_flujo_actual(admin):
    def comprobar(pid, req, descripcion, ok):
        registrar(pid, req, descripcion, "Datos de prueba", "Flujo autorizado y persistido",
                  "Verificado en la respuesta y en BD" if ok else "Resultado inesperado", ok)

    recepcion = cliente("prueba_recepcion")
    personal = cliente("prueba_personal")
    anonimo = app.test_client()
    comprobar("P32", "RF-06", "Proteger edición del sitio y respetar los roles",
              anonimo.get("/sitio-web").location.startswith("/login")
              and recepcion.get("/sitio-web").location.endswith("/dashboard")
              and personal.get("/facturas").location.endswith("/tareas")
              and admin.get("/sitio-web").status_code == 200)

    contenido = {campo: inicial for campos in CAMPOS_SITIO.values() for campo, _, _, inicial in campos}
    contenido["portada_titulo"] = "Portada Torrico de prueba"
    sitio_anterior = consulta("SELECT * FROM sitio_publico ORDER BY id_sitio")
    vista = post(admin, "/sitio-web", {**contenido, "accion": "previsualizar"})
    comprobar("P33", "Sitio web", "Previsualizar sin modificar la portada pública",
              contenido["portada_titulo"] in vista and "Vista previa del sitio web" in vista
              and contenido["portada_titulo"] not in anonimo.get("/").get_data(as_text=True)
              and consulta("SELECT * FROM sitio_publico ORDER BY id_sitio") == sitio_anterior)

    sin_token = admin.post("/sitio-web", data={**contenido, "accion": "publicar"})
    post(admin, "/sitio-web", {**contenido, "accion": "publicar"})
    actor = consulta("SELECT usuario FROM auditoria WHERE tabla = 'sitio_publico'")
    comprobar("P34", "Sitio web", "Publicar con token y atribuir el cambio al administrador",
              sin_token.status_code == 400 and actor == [{"usuario": "prueba_admin"}]
              and contenido["portada_titulo"] in anonimo.get("/").get_data(as_text=True))

    servicio = 1  # Intento de consumo desde un formulario antiguo.
    consumo = post(recepcion, "/reservas/1/consumos", {"id_servicio": servicio, "cantidad": 2})
    comprobar("P35", "RF-04", "Impedir consumos adicionales",
              "no ofrece servicios adicionales" in consumo
              and not consulta("SELECT subtotal FROM consumo WHERE id_reserva = 1"))

    salida_anticipada = post(recepcion, "/reservas/1/estado/finalizada", {})
    assert "check-in" in salida_anticipada
    # Simular el paso de tres noches únicamente en la base descartable.
    with get_connection() as conn:
        conn.execute("ALTER TABLE reserva DISABLE TRIGGER trg_guardar_reserva_operativa")
        conn.execute("""UPDATE reserva SET fecha_entrada=CURRENT_DATE-3, fecha_salida=CURRENT_DATE,
                        entrada_real=now()-interval '3 days' WHERE id_reserva=1""")
        conn.execute("ALTER TABLE reserva ENABLE TRIGGER trg_guardar_reserva_operativa")
        # Reproducir la restricción heredada de Supabase en esta base descartable.
        conn.execute("""ALTER TABLE habitacion ADD CONSTRAINT habitacion_estado_valido
                        CHECK (estado IN ('disponible','ocupada','mantenimiento'))""")
    rechazo = post(recepcion, "/reservas/1/estado/finalizada", {})
    comprobar("P36a", "RF-09", "Revertir la salida si la regla heredada impide la limpieza",
              "No se registró la salida" in rechazo
              and consulta("SELECT 1 FROM reserva WHERE id_reserva=1 AND estado='confirmada' AND salida_real IS NULL")
              and not consulta("SELECT 1 FROM tarea_personal WHERE descripcion LIKE %s", ("%RES-0001",)))
    with get_connection() as conn:
        conn.execute("ALTER TABLE habitacion DROP CONSTRAINT habitacion_estado_valido")
    post(recepcion, "/reservas/1/estado/finalizada", {})
    post(recepcion, "/reservas/1/estado/finalizada", {})
    tareas = consulta("SELECT id_tarea FROM tarea_personal WHERE descripcion LIKE %s", ("%RES-0001",))
    comprobar("P36", "RF-09", "Finalizar estadía y generar una sola tarea de limpieza",
              len(tareas) == 1 and bool(consulta("""SELECT 1 FROM reserva r JOIN habitacion h USING(id_habitacion)
                  WHERE r.id_reserva=1 AND r.estado='finalizada' AND r.salida_real IS NOT NULL
                    AND h.estado='limpieza' AND r.noches_facturadas=3""")))

    formulario = recepcion.get("/facturas/nueva?reserva=1").get_data(as_text=True)
    datos = dict(destinatario="Empresa de prueba", identificacion="1234567890001",
                 descripcion="Hospedaje habitación 102", precio="67.50", cantidad="2", descuento_pct="11.11",
                 iva_pct="0", pago="0", metodo="", confirmar="si", fecha=d(0), solicitud=str(uuid4()))
    post(recepcion, "/reservas/1/factura", {**datos, "pago":"121", "metodo":"efectivo"})
    comprobar("P36b", "RF-07", "Preparar sin emitir y rechazar un sobrepago",
              "Emitir factura interna" in formulario and not consulta("SELECT 1 FROM factura WHERE id_reserva=1"))
    post(recepcion, "/reservas/1/factura", datos)
    factura = consulta("SELECT * FROM factura WHERE id_reserva = 1")[0]
    post(recepcion, "/reservas/1/factura", datos)
    id_factura = factura["id_factura"]
    comprobar("P37", "RF-07", "Facturar hospedaje sin duplicar al reintentar",
              factura["subtotal"] == 135 and factura["descuento"] == 15
              and factura["iva"] == 0 and factura["total"] == 120
              and factura["destinatario"] == datos["destinatario"] and factura["id_huesped"] == 1
              and len(consulta("SELECT id_factura FROM factura WHERE id_reserva = 1")) == 1
              and len(consulta("SELECT id_detalle FROM detalle_factura WHERE id_factura = %s", (id_factura,))) == 1)

    ruta_pago = f"/facturas/{id_factura}/pagos"
    post(recepcion, ruta_pago, {"monto": str(factura["total"] + 1), "metodo": "efectivo", "solicitud": str(uuid4())})
    sin_sobrepago = not consulta("SELECT id_pago FROM pago WHERE id_factura = %s", (id_factura,))
    abono = {"monto": "10", "metodo": "efectivo", "solicitud": str(uuid4())}
    post(recepcion, ruta_pago, abono)
    post(recepcion, ruta_pago, abono)
    saldo = consulta("SELECT fn_saldo_factura(%s) AS saldo", (id_factura,))[0]["saldo"]
    post(recepcion, ruta_pago, {"monto": str(saldo), "metodo": "transferencia", "solicitud": str(uuid4())})
    comprobar("P38", "RF-07", "Rechazar sobrepago, deduplicar el reintento y cerrar saldo",
              sin_sobrepago and saldo == factura["total"] - 10
              and consulta("SELECT estado FROM factura WHERE id_factura = %s", (id_factura,))[0]["estado"] == "pagada")

    tarea = tareas[0]["id_tarea"]
    descripcion = "Limpieza automática tras salida de reserva RES-0001"
    previa = personal.get("/tareas").get_data(as_text=True)
    post(admin, f"/tareas/{tarea}/asignar", {"id_empleado": 3})
    asignada = personal.get("/tareas").get_data(as_text=True)
    ruta_estado = f"/tareas/{tarea}/estado"
    ajena = recepcion.get("/tareas").get_data(as_text=True)
    post(recepcion, ruta_estado, {"estado": "completada"})
    comprobar("P39a", "RF-09", "Recepción no puede completar la tarea de otra persona",
              ruta_estado not in ajena and consulta("SELECT estado FROM tarea_personal WHERE id_tarea=%s",
                                                   (tarea,))[0]["estado"] == "pendiente")
    post(personal, f"/tareas/{tarea}/estado", {"estado": "completada"})
    comprobar("P39", "RF-09", "Asignar limpieza y permitir al responsable completarla",
              descripcion not in previa and descripcion in asignada
              and consulta("SELECT fecha_completada FROM tarea_personal WHERE id_tarea = %s", (tarea,))[0]["fecha_completada"] is not None
              and consulta("SELECT ultima_limpieza FROM habitacion WHERE id_habitacion = 2")[0]["ultima_limpieza"] is not None)

    for _ in range(2):
        post(admin, "/tareas/mantenimiento", {"id_habitacion": 3, "descripcion": "Revisar aire acondicionado"})
    comprobar("P40", "RF-09", "Solicitar mantenimiento sin duplicar una tarea abierta",
              len(consulta("SELECT id_tarea FROM tarea_personal WHERE id_habitacion = 3 AND tipo = 'mantenimiento'")) == 1
              and consulta("SELECT estado FROM habitacion WHERE id_habitacion = 3")[0]["estado"] == "mantenimiento"
              and consulta("SELECT usuario FROM historial_estado_habitacion WHERE id_habitacion = 3")[0]["usuario"] == "prueba_admin")

    mantenimiento = consulta("SELECT id_tarea FROM tarea_personal WHERE id_habitacion=3 AND tipo='mantenimiento'")[0]["id_tarea"]
    post(admin, f"/tareas/{mantenimiento}/asignar", {"id_empleado": 2})
    ruta = f"/tareas/{mantenimiento}/estado"
    propia = recepcion.get("/tareas").get_data(as_text=True)
    iniciada = post(recepcion, ruta, {"estado": "en_proceso"})
    post(recepcion, ruta, {"estado": "completada"})
    comprobar("P40a", "RF-09", "Recepción inicia y termina su propia tarea y libera la habitación",
              ruta in propia and "En proceso" in iniciada and "Completar" in iniciada
              and consulta("SELECT estado FROM habitacion WHERE id_habitacion=3")[0]["estado"] == "disponible")

    reporte = admin.get("/reportes").get_data(as_text=True)
    comprobar("P41", "RF-08", "Consultar facturación, cobros y saldo del mes",
              "Reporte mensual" in reporte and reporte.count(f"${factura['total']:.2f}") == 2
              and "$0.00" in reporte and recepcion.get("/reportes").status_code == 302)

    # Recepción también puede encargarse de la limpieza sin perder su rol.
    with get_connection() as conn:
        reserva = conn.execute("""INSERT INTO reserva(codigo,id_huesped,id_habitacion,fecha_entrada,
                                  fecha_salida,num_huespedes) VALUES ('RES-QA',2,1,current_date,
                                  current_date+1,1) RETURNING id_reserva""").fetchone()["id_reserva"]
    post(recepcion, f"/reservas/{reserva}/check-in", {})
    post(recepcion, f"/reservas/{reserva}/estado/finalizada", {})
    limpieza = consulta("SELECT id_tarea FROM tarea_personal WHERE descripcion LIKE %s", ("%RES-QA",))[0]["id_tarea"]
    post(admin, f"/tareas/{limpieza}/asignar", {"id_empleado":2})
    post(recepcion, f"/tareas/{limpieza}/estado", {"estado":"en_proceso"})
    post(recepcion, f"/tareas/{limpieza}/estado", {"estado":"completada"})
    comprobar("P42", "RF-09", "Recepción completa su limpieza y libera la habitación",
              consulta("SELECT estado FROM habitacion WHERE id_habitacion=1")[0]["estado"] == "disponible")
    datos.update(solicitud=str(uuid4()), cantidad="1", precio="25", descuento_pct="0", pago="20", metodo="efectivo")
    for _ in range(2):
        post(recepcion, f"/reservas/{reserva}/factura", datos)
    resumen = consulta("""SELECT total,iva,fn_saldo_factura(id_factura) AS saldo,
                        (SELECT count(*) FROM pago p WHERE p.id_factura=f.id_factura) AS pagos
                        FROM factura f WHERE id_reserva=%s""", (reserva,))
    comprobar("P43", "RF-07", "Un abono inicial de 20 sobre 25 deja 5 sin duplicar el cobro",
              resumen == [{"total":25,"iva":0,"saldo":5,"pagos":1}])

    libre = recepcion.get("/facturas/nueva").get_data(as_text=True)
    comprobar("P44","RF-07","Nueva factura siempre permite emitir sin reserva",
              'id="emision"' in libre and "Consumidor final" in libre)
    datos.update(solicitud=str(uuid4()), destinatario="Cliente manual", descripcion=["Estancia","Hospedaje"],
                 cantidad=["1","2"], precio=["20","5"], descuento_pct=["0","10"], iva_pct=["0","10"],
                 metodo=["efectivo","tarjeta"], pago=["20","9.90"], notas="Prueba manual")
    for _ in range(2):
        detalle = post(recepcion,"/facturas/nueva",datos)
    manual = consulta("""SELECT subtotal,descuento,iva,total,estado,fn_saldo_factura(id_factura) saldo
                         FROM factura WHERE id_reserva IS NULL AND id_huesped IS NULL""")
    comprobar("P45","RF-07","Factura independiente con dos conceptos, impuestos, descuento y pago dividido",
              manual == [dict(subtotal=30,descuento=1,iva=Decimal('0.90'),total=Decimal('29.90'),estado='pagada',saldo=0)]
              and "Prueba manual" in detalle and "Cliente manual" in recepcion.get("/facturas?q=manual").get_data(as_text=True))


def main():
    preparar_bd()
    app.testing = True
    c = cliente()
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

    busqueda = "O'Connor"
    h = c.get("/huespedes", query_string={"q": busqueda}).get_data(as_text=True)
    total = consulta("SELECT count(*) n FROM huesped")[0]["n"]
    registrar("P08", "RNF-01", "Buscar un apellido con apóstrofo literal",
              busqueda, "No devuelve registros ni altera la tabla",
              f"Huéspedes en BD: {total}", "No se encontraron huéspedes" in h and total == 3)

    # ---------------- RF-02 Disponibilidad ----------------
    # Seed: hab 102 reservada (hoy+2 a hoy+5), hab 201 reservada (hoy+1 a hoy+3), hab 203 en mantenimiento
    h = c.get("/disponibilidad", query_string={"entrada": d(3), "salida": d(4)}).get_data(as_text=True)
    nums = re.findall(r"Habitación (\d{3})</span>", h)
    registrar("P09", "RF-02", "Consultar disponibilidad en un rango con habitaciones ocupadas",
              f"entrada {d(3)}, salida {d(4)}", "No aparece la 102 (reservada) ni la 203 (mantenimiento)",
              "habitaciones libres: " + ", ".join(nums), "102" not in nums and "203" not in nums and "101" in nums)

    h = c.get("/disponibilidad", query_string={"entrada": d(5), "salida": d(7)}).get_data(as_text=True)
    nums = re.findall(r"Habitación (\d{3})</span>", h)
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
              "101 listada" if "Habitación 101</span>" in h else "101 no listada",
              "Habitación 101</span>" not in h)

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
        cl = cliente()
        barrera.wait(timeout=10)
        resultados.append(post(cl, "/reservas/nueva", dict(id_huesped=idh, id_habitacion=5, fecha_entrada=d(30), fecha_salida=d(33))))
    hilos = [threading.Thread(target=intento, args=(i,)) for i in (1, 2)]
    for hilo in hilos:
        hilo.start()
    for hilo in hilos:
        hilo.join()
    n = consulta("SELECT count(*) n FROM reserva WHERE id_habitacion=5 AND fecha_entrada=%s", (d(30),))[0]["n"]
    registrar("P21", "RNF-03", "Dos reservas simultáneas para la misma habitación y fechas", "2 solicitudes a la vez, hab. 202",
              "Solo una se registra", " / ".join(mensaje(r) for r in resultados) + f" | filas en BD: {n}",
              n == 1 and len(resultados) == 2 and sum("registrada correctamente" in mensaje(r) for r in resultados) == 1
              and any("ya está reservada" in mensaje(r) or "acaba de ser reservada" in mensaje(r) for r in resultados))

    # Actualizar / consultar / eliminar
    idr = consulta("SELECT id_reserva FROM reserva WHERE codigo='RES-0002'")[0]["id_reserva"]
    h = post(c, f"/reservas/{idr}/estado/confirmada", {})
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
              "RES-0001 / confirmada / hab 102" if all(x in h for x in ("RES-0001", "confirmada", "<td>102 ·")) else "no encontrada",
              all(x in h for x in ("RES-0001", "confirmada", "<td>102 ·")) and "RES-0002" not in h)

    h = post(c, f"/reservas/{id12}/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM reserva WHERE id_reserva=%s", (id12,))[0]["n"]
    registrar("P25", "RF-04", "Eliminar una reserva", f"id_reserva {id12}", "La fila desaparece de PostgreSQL",
              mensaje(h) + f" | filas en BD: {quedan}", quedan == 0)

    # ---------------- RF-03 Habitaciones ----------------
    n0 = consulta("SELECT count(*) n FROM habitacion")[0]["n"]
    h = post(c, "/habitaciones/nuevo", dict(numero="301", tipo="suite", capacidad="2",
                                            tarifa_noche="95.50", estado="disponible"))
    fila = consulta("SELECT * FROM habitacion WHERE numero='301'")
    registrar("P26", "RF-03", "Registrar habitación válida", "hab. 301 suite, capacidad 2, tarifa 95.50",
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
    h = post(c, f"/habitaciones/{idhab}/editar", dict(numero="301", tipo="suite", capacidad="1",
                                                      tarifa_noche="99.00", estado="mantenimiento"))
    fila2 = consulta("SELECT capacidad, tarifa_noche, estado FROM habitacion WHERE id_habitacion=%s", (idhab,))[0]
    registrar("P29", "RF-03", "Actualizar habitación (capacidad, tarifa y estado)",
              "capacidad 1, tarifa 99.00, estado mantenimiento",
              "Los cambios se reflejan en PostgreSQL",
              mensaje(h) + f" | BD: {fila2['capacidad']} / {fila2['tarifa_noche']} / {fila2['estado']}",
              fila2["capacidad"] == 1 and fila2["estado"] == "mantenimiento")

    h = post(c, f"/habitaciones/{idhab}/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM habitacion WHERE id_habitacion=%s", (idhab,))[0]["n"]
    registrar("P30", "RF-03", "Eliminar habitación sin reservas", f"id_habitacion {idhab}",
              "La habitación se elimina de la base", mensaje(h) + f" | filas en BD: {quedan}", quedan == 0)

    h = post(c, "/habitaciones/2/eliminar", {})
    quedan = consulta("SELECT count(*) n FROM habitacion WHERE id_habitacion=2")[0]["n"]
    registrar("P31", "RF-03", "Impedir eliminar habitación con reservas", "hab. 102 (tiene reserva RES-0001)",
              "Rechaza la eliminación y conserva la fila", mensaje(h) + f" | filas en BD: {quedan}",
              "tiene reservas" in h and quedan == 1)

    probar_flujo_actual(c)
    ok = sum(r["resultado"] == "APROBADA" for r in RESULTADOS)
    print(f"\nResumen: {ok}/{len(RESULTADOS)} pruebas aprobadas")
    return 0 if ok == len(RESULTADOS) else 1


if __name__ == "__main__":
    raise SystemExit(main())
