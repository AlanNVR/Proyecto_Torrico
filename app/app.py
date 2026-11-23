"""Sistema de Gestión y Facturación - Hotel Edificio Torrico.
Módulos implementados: Huéspedes (RF-01), Disponibilidad (RF-02),
Habitaciones (RF-03) y Reservas (RF-04, RF-05)."""
import os
from decimal import Decimal

from flask import Flask, render_template, request, redirect, url_for, flash
import psycopg
from psycopg import errors

from .db import get_connection
from .validators import (validar_huesped, validar_habitacion, parsear_fecha,
                         validar_fechas, TIPOS_HABITACION, ESTADOS_HABITACION)

app = Flask(__name__)
app.secret_key = os.getenv("SECRET_KEY", "dev-torrico")

ESTADOS_RESERVA = ["pendiente", "confirmada", "cancelada", "finalizada"]

# Reglas SQL reutilizables ------------------------------------------------
SQL_HABITACIONES_LIBRES = """
    SELECT h.* FROM habitacion h
    WHERE h.estado <> 'mantenimiento'
      AND NOT EXISTS (
          SELECT 1 FROM reserva r
          WHERE r.id_habitacion = h.id_habitacion
            AND r.estado IN ('pendiente','confirmada')
            AND daterange(r.fecha_entrada, r.fecha_salida, '[)')
                && daterange(%s, %s, '[)'))
    ORDER BY h.numero
"""


@app.route("/")
def inicio():
    with get_connection() as conn:
        resumen = conn.execute("""
            SELECT (SELECT count(*) FROM huesped)    AS huespedes,
                   (SELECT count(*) FROM habitacion) AS habitaciones,
                   (SELECT count(*) FROM habitacion WHERE estado = 'disponible') AS disponibles,
                   (SELECT count(*) FROM reserva WHERE estado IN ('pendiente','confirmada')) AS reservas_activas
        """).fetchone()
    return render_template("inicio.html", r=resumen)


# ------------------------------ HUÉSPEDES (RF-01) ------------------------
@app.route("/huespedes")
def huespedes_listar():
    q = request.args.get("q", "").strip()
    with get_connection() as conn:
        filas = conn.execute(
            """SELECT * FROM huesped
               WHERE %s = '' OR cedula LIKE %s OR nombres ILIKE %s OR apellidos ILIKE %s
               ORDER BY apellidos, nombres""",
            (q, f"%{q}%", f"%{q}%", f"%{q}%")).fetchall()
    return render_template("huespedes_lista.html", huespedes=filas, q=q)


def _datos_huesped(form):
    return {k: form.get(k, "").strip() for k in
            ("cedula", "nombres", "apellidos", "correo", "telefono")}


@app.route("/huespedes/nuevo", methods=["GET", "POST"])
def huesped_crear():
    datos = _datos_huesped(request.form) if request.method == "POST" else {}
    if request.method == "POST":
        errores = validar_huesped(datos)
        if not errores:
            try:
                with get_connection() as conn:
                    conn.execute(
                        """INSERT INTO huesped (cedula, nombres, apellidos, correo, telefono)
                           VALUES (%s,%s,%s,%s,%s)""",
                        (datos["cedula"], datos["nombres"], datos["apellidos"],
                         datos["correo"] or None, datos["telefono"]))
                flash("Huésped registrado correctamente.", "ok")
                return redirect(url_for("huespedes_listar"))
            except errors.UniqueViolation:
                errores.append("Ya existe un huésped registrado con esa cédula.")
        for e in errores:
            flash(e, "error")
    return render_template("huesped_form.html", h=datos, editar=False)


@app.route("/huespedes/<int:id_huesped>/editar", methods=["GET", "POST"])
def huesped_editar(id_huesped):
    with get_connection() as conn:
        actual = conn.execute("SELECT * FROM huesped WHERE id_huesped=%s", (id_huesped,)).fetchone()
        if not actual:
            flash("El huésped no existe.", "error")
            return redirect(url_for("huespedes_listar"))
        if request.method == "POST":
            datos = _datos_huesped(request.form)
            errores = validar_huesped(datos)
            if not errores:
                try:
                    conn.execute(
                        """UPDATE huesped SET cedula=%s, nombres=%s, apellidos=%s,
                           correo=%s, telefono=%s WHERE id_huesped=%s""",
                        (datos["cedula"], datos["nombres"], datos["apellidos"],
                         datos["correo"] or None, datos["telefono"], id_huesped))
                    flash("Huésped actualizado correctamente.", "ok")
                    return redirect(url_for("huespedes_listar"))
                except errors.UniqueViolation:
                    conn.rollback()
                    errores.append("Ya existe otro huésped con esa cédula.")
            for e in errores:
                flash(e, "error")
            actual = datos
    return render_template("huesped_form.html", h=actual, editar=True, id_huesped=id_huesped)


@app.route("/huespedes/<int:id_huesped>/eliminar", methods=["POST"])
def huesped_eliminar(id_huesped):
    try:
        with get_connection() as conn:
            borrados = conn.execute("DELETE FROM huesped WHERE id_huesped=%s", (id_huesped,)).rowcount
        flash("Huésped eliminado." if borrados else "El huésped no existe.", "ok" if borrados else "error")
    except errors.ForeignKeyViolation:
        flash("No se puede eliminar: el huésped tiene reservas registradas.", "error")
    return redirect(url_for("huespedes_listar"))


# --------------------------- HABITACIONES (RF-03) ------------------------
def _datos_habitacion(form):
    return {k: form.get(k, "").strip() for k in
            ("numero", "tipo", "capacidad", "tarifa_noche", "estado")}


@app.route("/habitaciones")
def habitaciones_listar():
    q = request.args.get("q", "").strip()
    with get_connection() as conn:
        filas = conn.execute(
            """SELECT * FROM habitacion
               WHERE %s = '' OR numero ILIKE %s OR tipo ILIKE %s
               ORDER BY numero""",
            (q, f"%{q}%", f"%{q}%")).fetchall()
    return render_template("habitaciones_lista.html", habitaciones=filas, q=q)


@app.route("/habitaciones/nuevo", methods=["GET", "POST"])
def habitacion_crear():
    datos = _datos_habitacion(request.form) if request.method == "POST" else {"estado": "disponible"}
    if request.method == "POST":
        errores = validar_habitacion(datos)
        if not errores:
            try:
                with get_connection() as conn:
                    conn.execute(
                        """INSERT INTO habitacion (numero, tipo, capacidad, tarifa_noche, estado)
                           VALUES (%s,%s,%s,%s,%s)""",
                        (datos["numero"], datos["tipo"], int(datos["capacidad"]),
                         Decimal(datos["tarifa_noche"]), datos["estado"]))
                flash("Habitación registrada correctamente.", "ok")
                return redirect(url_for("habitaciones_listar"))
            except errors.UniqueViolation:
                errores.append("Ya existe una habitación registrada con ese número.")
        for e in errores:
            flash(e, "error")
    return render_template("habitacion_form.html", h=datos, editar=False,
                           tipos=TIPOS_HABITACION, estados=ESTADOS_HABITACION)


@app.route("/habitaciones/<int:id_habitacion>/editar", methods=["GET", "POST"])
def habitacion_editar(id_habitacion):
    with get_connection() as conn:
        actual = conn.execute("SELECT * FROM habitacion WHERE id_habitacion=%s",
                              (id_habitacion,)).fetchone()
        if not actual:
            flash("La habitación no existe.", "error")
            return redirect(url_for("habitaciones_listar"))
        if request.method == "POST":
            datos = _datos_habitacion(request.form)
            errores = validar_habitacion(datos)
            if not errores:
                try:
                    conn.execute(
                        """UPDATE habitacion SET numero=%s, tipo=%s, capacidad=%s,
                           tarifa_noche=%s, estado=%s WHERE id_habitacion=%s""",
                        (datos["numero"], datos["tipo"], int(datos["capacidad"]),
                         Decimal(datos["tarifa_noche"]), datos["estado"], id_habitacion))
                    flash("Habitación actualizada correctamente.", "ok")
                    return redirect(url_for("habitaciones_listar"))
                except errors.UniqueViolation:
                    conn.rollback()
                    errores.append("Ya existe otra habitación con ese número.")
            for e in errores:
                flash(e, "error")
            actual = datos
    return render_template("habitacion_form.html", h=actual, editar=True,
                           id_habitacion=id_habitacion, tipos=TIPOS_HABITACION,
                           estados=ESTADOS_HABITACION)


@app.route("/habitaciones/<int:id_habitacion>/eliminar", methods=["POST"])
def habitacion_eliminar(id_habitacion):
    try:
        with get_connection() as conn:
            borradas = conn.execute("DELETE FROM habitacion WHERE id_habitacion=%s",
                                    (id_habitacion,)).rowcount
        flash("Habitación eliminada." if borradas else "La habitación no existe.",
              "ok" if borradas else "error")
    except errors.ForeignKeyViolation:
        flash("No se puede eliminar: la habitación tiene reservas registradas. "
              "Puede cambiar su estado a «mantenimiento» en su lugar.", "error")
    return redirect(url_for("habitaciones_listar"))


# ------------------------ DISPONIBILIDAD (RF-02) -------------------------
@app.route("/disponibilidad")
def disponibilidad():
    entrada = parsear_fecha(request.args.get("entrada"))
    salida = parsear_fecha(request.args.get("salida"))
    libres, errores = None, []
    if request.args.get("entrada") or request.args.get("salida"):
        errores = validar_fechas(entrada, salida)
        if not errores:
            with get_connection() as conn:
                libres = conn.execute(SQL_HABITACIONES_LIBRES, (entrada, salida)).fetchall()
        for e in errores:
            flash(e, "error")
    return render_template("disponibilidad.html", libres=libres,
                           entrada=request.args.get("entrada", ""),
                           salida=request.args.get("salida", ""))


# --------------------------- RESERVAS (RF-04, RF-05) ---------------------
def _combos(conn):
    return (conn.execute("SELECT id_huesped, cedula, nombres, apellidos FROM huesped ORDER BY apellidos").fetchall(),
            conn.execute("SELECT id_habitacion, numero, tipo, tarifa_noche, estado FROM habitacion ORDER BY numero").fetchall())


def validar_reserva(conn, id_huesped, id_habitacion, entrada, salida, excluir_id=None):
    """Reglas de negocio al apartar una habitación. Devuelve lista de errores."""
    errores = validar_fechas(entrada, salida, permitir_pasado=excluir_id is not None)
    if conn.execute("SELECT 1 FROM huesped WHERE id_huesped=%s", (id_huesped,)).fetchone() is None:
        errores.append("Debe seleccionar un huésped registrado.")
    hab = conn.execute("SELECT estado FROM habitacion WHERE id_habitacion=%s", (id_habitacion,)).fetchone()
    if hab is None:
        errores.append("Debe seleccionar una habitación existente.")
    elif hab["estado"] == "mantenimiento":
        errores.append("La habitación está en mantenimiento y no puede reservarse.")
    if not errores:
        choque = conn.execute(
            """SELECT codigo FROM reserva
               WHERE id_habitacion=%s AND estado IN ('pendiente','confirmada')
                 AND id_reserva IS DISTINCT FROM %s
                 AND daterange(fecha_entrada, fecha_salida,'[)') && daterange(%s,%s,'[)')
               LIMIT 1""", (id_habitacion, excluir_id, entrada, salida)).fetchone()
        if choque:
            errores.append(f"La habitación ya está reservada en esas fechas ({choque['codigo']}).")
    return errores


@app.route("/reservas")
def reservas_listar():
    codigo = request.args.get("codigo", "").strip().upper()
    with get_connection() as conn:
        filas = conn.execute(
            """SELECT r.*, h.numero, g.nombres, g.apellidos,
                      (r.fecha_salida - r.fecha_entrada) * h.tarifa_noche AS total_estimado
               FROM reserva r
               JOIN habitacion h USING (id_habitacion)
               JOIN huesped g USING (id_huesped)
               WHERE %s = '' OR r.codigo = %s
               ORDER BY r.fecha_entrada DESC""", (codigo, codigo)).fetchall()
    return render_template("reservas_lista.html", reservas=filas, codigo=codigo)


@app.route("/reservas/nueva", methods=["GET", "POST"])
def reserva_crear():
    with get_connection() as conn:
        huespedes, habitaciones = _combos(conn)
        f = request.form
        if request.method == "POST":
            try:
                id_h, id_hab = int(f.get("id_huesped", 0)), int(f.get("id_habitacion", 0))
            except ValueError:
                id_h = id_hab = 0
            entrada, salida = parsear_fecha(f.get("fecha_entrada")), parsear_fecha(f.get("fecha_salida"))
            try:
                with conn.transaction():
                    errores = validar_reserva(conn, id_h, id_hab, entrada, salida)
                    if not errores:
                        nuevo = conn.execute("SELECT nextval('reserva_id_reserva_seq') AS n").fetchone()["n"]
                        conn.execute(
                            """INSERT INTO reserva (id_reserva, codigo, id_huesped, id_habitacion,
                                                    fecha_entrada, fecha_salida)
                               VALUES (%s,%s,%s,%s,%s,%s)""",
                            (nuevo, f"RES-{nuevo:04d}", id_h, id_hab, entrada, salida))
                        flash(f"Reserva RES-{nuevo:04d} registrada correctamente.", "ok")
                        return redirect(url_for("reservas_listar"))
            except errors.ExclusionViolation:
                errores = ["La habitación acaba de ser reservada por otro usuario en esas fechas."]
            for e in errores:
                flash(e, "error")
    return render_template("reserva_form.html", huespedes=huespedes, habitaciones=habitaciones,
                           r=request.form, editar=False, estados=ESTADOS_RESERVA)


@app.route("/reservas/<int:id_reserva>/editar", methods=["GET", "POST"])
def reserva_editar(id_reserva):
    with get_connection() as conn:
        actual = conn.execute("SELECT * FROM reserva WHERE id_reserva=%s", (id_reserva,)).fetchone()
        if not actual:
            flash("La reserva no existe.", "error")
            return redirect(url_for("reservas_listar"))
        huespedes, habitaciones = _combos(conn)
        if request.method == "POST":
            f = request.form
            entrada, salida = parsear_fecha(f.get("fecha_entrada")), parsear_fecha(f.get("fecha_salida"))
            estado = f.get("estado", "")
            errores = []
            if estado not in ESTADOS_RESERVA:
                errores.append("Estado de reserva no válido.")
            elif estado in ("pendiente", "confirmada"):
                errores += validar_reserva(conn, actual["id_huesped"], actual["id_habitacion"],
                                           entrada, salida, excluir_id=id_reserva)
            else:
                errores += validar_fechas(entrada, salida, permitir_pasado=True)
            if not errores:
                try:
                    with conn.transaction():
                        conn.execute("""UPDATE reserva SET fecha_entrada=%s, fecha_salida=%s, estado=%s
                                        WHERE id_reserva=%s""", (entrada, salida, estado, id_reserva))
                    flash("Reserva actualizada correctamente.", "ok")
                    return redirect(url_for("reservas_listar"))
                except errors.ExclusionViolation:
                    errores.append("Las nuevas fechas se solapan con otra reserva activa.")
            for e in errores:
                flash(e, "error")
        return render_template("reserva_form.html", huespedes=huespedes, habitaciones=habitaciones,
                               r=actual, editar=True, estados=ESTADOS_RESERVA)


@app.route("/reservas/<int:id_reserva>/eliminar", methods=["POST"])
def reserva_eliminar(id_reserva):
    with get_connection() as conn:
        borradas = conn.execute("DELETE FROM reserva WHERE id_reserva=%s", (id_reserva,)).rowcount
    flash("Reserva eliminada." if borradas else "La reserva no existe.", "ok" if borradas else "error")
    return redirect(url_for("reservas_listar"))


if __name__ == "__main__":
    app.run(debug=True)
