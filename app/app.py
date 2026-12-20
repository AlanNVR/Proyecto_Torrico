"""Sistema de Gestión y Facturación - Hotel Edificio Torrico.
Sitio público + Login con tabla usuario/empleado + Panel administrativo."""
import hashlib
import hmac
import os
import re
import secrets
import csv
from io import StringIO
from datetime import timedelta
from time import time
from threading import Lock
from decimal import Decimal
from functools import wraps
from uuid import UUID, uuid4

import click
from flask import Flask, abort, render_template, request, redirect, url_for, flash, has_request_context, session, Response
from psycopg import OperationalError, errors
from psycopg.types.json import Jsonb
from werkzeug.security import check_password_hash, generate_password_hash

from .db import get_connection as conectar_bd
from .contenido_publico import CAMPOS_SITIO, contenido_sitio
from .facturacion import calcular
from .validators import (
    validar_huesped,
    validar_habitacion,
    parsear_fecha,
    validar_fechas,
    hoy_hotel,
    cedula_valida,
    TIPOS_HABITACION,
    ESTADOS_HABITACION,
)

app = Flask(__name__, template_folder="template")
app.secret_key = os.getenv("SECRET_KEY") or secrets.token_hex(32)
app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax",
                  SESSION_COOKIE_SECURE=os.getenv("HTTPS_ONLY") == "1",
                  PERMANENT_SESSION_LIFETIME=timedelta(hours=8), MAX_CONTENT_LENGTH=6*1024*1024)
intentos_login = {}
intentos_lock = Lock()

ESTADOS_RESERVA = ["pendiente", "confirmada", "cancelada", "finalizada"]
CATEGORIAS_HUESPED = ["regular", "frecuente", "vip"]
FOTOS_HABITACIONES_PUBLICAS = {
    "simple": "img/habitacion-11.jpg",
    "doble": "img/habitacion-16.jpg",
    "suite": "img/habitacion-7.jpg",
}

DIAS_SEMANA_CORTO = ["Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom"]
MESES_CORTO = [
    "", "ene", "feb", "mar", "abr", "may", "jun",
    "jul", "ago", "sep", "oct", "nov", "dic",
]
MESES_LARGO = [
    "", "enero", "febrero", "marzo", "abril", "mayo", "junio",
    "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
]


def get_connection():
    try:
        conn = conectar_bd()
    except OperationalError as exc:
        if not has_request_context():
            raise
        app.logger.warning("No se pudo conectar a PostgreSQL: %s", exc)
        abort(503)
    if has_request_context() and session.get("nombre_usuario"):
        try:
            conn.execute("SELECT set_config('torrico.usuario', %s, TRUE)", (session["nombre_usuario"],))
        except Exception:
            conn.close()
            raise
    return conn


@app.errorhandler(503)
def base_no_disponible(error):
    return render_template("base_no_disponible.html"), 503


@app.errorhandler(OperationalError)
@app.errorhandler(errors.QueryCanceled)
def error_conexion(error):
    app.logger.warning("Operación PostgreSQL interrumpida: %s", type(error).__name__)
    return base_no_disponible(error)


@app.after_request
def cabeceras_seguras(respuesta):
    respuesta.headers.setdefault("X-Content-Type-Options", "nosniff")
    respuesta.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
    respuesta.headers.setdefault("Referrer-Policy", "strict-origin-when-cross-origin")
    if session.get("usuario_id") or session.get("csrf") or request.method != "GET":
        respuesta.headers["Cache-Control"] = "no-store"
    return respuesta


@app.template_filter("fecha_corta")
def fecha_corta_filter(valor):
    if not valor:
        return "—"
    return f"{valor.day:02d} {MESES_CORTO[valor.month]} {valor.year}"


@app.template_filter("fecha_sin_anio")
def fecha_sin_anio_filter(valor):
    if not valor:
        return "—"
    return f"{valor.day:02d} {MESES_CORTO[valor.month]}"


def login_requerido(vista):
    """Protege las rutas del panel administrativo; la landing pública queda abierta."""
    @wraps(vista)
    def envuelta(*args, **kwargs):
        if not session.get("usuario_id"):
            flash("Inicia sesión para acceder al panel administrativo.", "error")
            return redirect(url_for("login", next=request.path))
        return vista(*args, **kwargs)
    return envuelta


def admin_requerido(vista):
    """Restringe módulos administrativos al rol administrador."""
    @wraps(vista)
    def envuelta(*args, **kwargs):
        if session.get("rol") != "administrador":
            flash("Acceso restringido: solo el administrador puede ver esta sección.", "error")
            return redirect(url_for("inicio"))
        return vista(*args, **kwargs)
    return envuelta


@app.before_request
def limitar_acceso_personal():
    if request.method in {"POST", "PUT", "PATCH", "DELETE"}:
        comprobar_formulario()
    if session.get("usuario_id") and request.endpoint not in {None, "static", "logout"}:
        ahora = time()
        if ahora - session.get("actividad", 0) > 1800 or ahora - session.get("inicio_sesion", 0) > 28800:
            session.clear()
        else:
            with get_connection() as conn:
                usuario = conn.execute("""SELECT u.activo, e.activo AS empleado_activo, u.rol, u.clave_hash
                                           FROM usuario u JOIN empleado e USING (id_empleado)
                                           WHERE id_usuario = %s""", (session["usuario_id"],)).fetchone()
            if (not usuario or not usuario["activo"] or not usuario["empleado_activo"]
                    or usuario["rol"] != session.get("rol")
                    or not hmac.compare_digest(huella_clave(usuario["clave_hash"]), session.get("huella", ""))):
                session.clear()
            else:
                session["actividad"] = ahora
    permitidos = {None, "static", "sitio_publico", "sitio_imagen", "disponibilidad_publica", "calendario_disponibilidad",
                  "disponibilidad_intervalo", "logout", "tareas_listar", "tarea_estado"}
    if session.get("rol") == "personal" and request.endpoint not in permitidos:
        return redirect(url_for("tareas_listar"))


@app.context_processor
def token_formularios():
    def token_csrf():
        if "csrf" not in session:
            session["csrf"] = secrets.token_urlsafe(32)
        return session["csrf"]

    return {"token_csrf": token_csrf}


def comprobar_formulario():
    esperado = session.get("csrf")
    recibido = request.form.get("csrf", "")
    if not esperado or not hmac.compare_digest(esperado.encode(), recibido.encode()):
        abort(400)


def clave_correcta(clave, guardada):
    if "$" in guardada:
        return check_password_hash(guardada, clave)
    return hmac.compare_digest(hashlib.sha256(clave.encode("utf-8")).hexdigest(), guardada)


def huella_clave(clave_hash):
    return hmac.new(app.secret_key.encode() if isinstance(app.secret_key, str) else app.secret_key,
                    clave_hash.encode(), hashlib.sha256).hexdigest()


@app.cli.command("crear-admin")
@click.option("--usuario", prompt="Usuario del panel", default="rtorrico")
@click.option("--cedula", prompt="Cédula del administrador")
@click.option("--nombres", prompt="Nombres")
@click.option("--apellidos", prompt="Apellidos")
@click.password_option("--clave", prompt="Contraseña del panel")
def crear_admin(usuario, cedula, nombres, apellidos, clave):
    """Crea el primer administrador del esquema que usa la aplicación."""
    usuario, cedula, nombres, apellidos = (valor.strip() for valor in (usuario, cedula, nombres, apellidos))
    if not usuario or len(usuario) > 30 or not nombres or len(nombres) > 80 or not apellidos or len(apellidos) > 80:
        raise click.ClickException("Completa el usuario (hasta 30 caracteres), nombres y apellidos (hasta 80).")
    if not cedula_valida(cedula) or len(clave) < 12:
        raise click.ClickException("Ingresa una cédula válida y una contraseña de al menos 12 caracteres.")
    try:
        with get_connection() as conn:
            esquema = conn.execute("SELECT current_schema() AS nombre").fetchone()["nombre"]
            conn.execute("SELECT pg_advisory_xact_lock(778210, 4)")
            if conn.execute("SELECT 1 FROM usuario WHERE rol = 'administrador' LIMIT 1").fetchone():
                raise click.ClickException(f"Ya existe una cuenta de administrador en el esquema {esquema}.")
            empleado = conn.execute("""INSERT INTO empleado (cedula, nombres, apellidos, cargo)
                                       VALUES (%s, %s, %s, 'administrador')
                                       ON CONFLICT (cedula) DO NOTHING RETURNING id_empleado""",
                                    (cedula, nombres, apellidos)).fetchone()
            if not empleado:
                empleado = conn.execute("""SELECT id_empleado FROM empleado
                                           WHERE cedula = %s AND activo AND cargo = 'administrador'""",
                                        (cedula,)).fetchone()
            if not empleado:
                raise click.ClickException("La cédula ya pertenece a un empleado que no está activo como administrador.")
            conn.execute("""INSERT INTO usuario (id_empleado, nombre_usuario, clave_hash, rol)
                            VALUES (%s, %s, %s, 'administrador')""",
                         (empleado["id_empleado"], usuario, generate_password_hash(clave)))
    except errors.UndefinedTable as exc:
        raise click.ClickException("Verifica DB_SCHEMA y la instalación del hotel. Para una base nueva usa database/hotel_torrico.sql.") from exc
    except errors.UniqueViolation as exc:
        raise click.ClickException("El nombre de usuario o el empleado ya está asociado a otra cuenta.") from exc
    click.echo(f"Administrador {usuario} creado en el esquema {esquema}.")


# Consultas apoyadas directamente en vistas, funciones y procedimientos de PostgreSQL


# ------------------------------ SITIO PÚBLICO ----------------------------
@app.route("/")
def sitio_publico():
    return mostrar_sitio()


@app.get("/imagen-sitio/<clave>")
def sitio_imagen(clave):
    archivos = {"portada": "img/edificio_torrico.png", **FOTOS_HABITACIONES_PUBLICAS}
    if clave not in archivos:
        abort(404)
    with get_connection() as conn:
        imagen = conn.execute("SELECT datos,mime FROM sitio_imagen WHERE clave=%s", (clave,)).fetchone()
    if imagen:
        return Response(imagen["datos"], mimetype=imagen["mime"], headers={"Cache-Control": "no-cache"})
    return redirect(url_for("static", filename=archivos[clave]))


@app.post("/sitio-web/imagen")
@login_requerido
@admin_requerido
def sitio_imagen_actualizar():
    clave = request.form.get("clave", "")
    archivo = request.files.get("imagen")
    if clave not in {"portada", *FOTOS_HABITACIONES_PUBLICAS} or not archivo:
        flash("Selecciona una fotografía y su ubicación.", "error")
    else:
        datos = archivo.read(5*1024*1024+1)
        mime = ("image/png" if datos.startswith(b"\x89PNG\r\n\x1a\n") else
                "image/jpeg" if datos.startswith(b"\xff\xd8\xff") else
                "image/webp" if datos.startswith(b"RIFF") and datos[8:12] == b"WEBP" else None)
        if not mime or len(datos) > 5*1024*1024:
            flash("Utiliza una fotografía PNG, JPEG o WebP de hasta 5 MB.", "error")
        else:
            with get_connection() as conn:
                conn.execute("""INSERT INTO sitio_imagen(clave,datos,mime) VALUES (%s,%s,%s)
                             ON CONFLICT(clave) DO UPDATE SET datos=EXCLUDED.datos,mime=EXCLUDED.mime,actualizado_en=now()""",
                             (clave, datos, mime))
            flash("Fotografía del sitio actualizada.", "ok")
    return redirect(url_for("sitio_editar"))


def mostrar_sitio(vista_previa=None):
    with get_connection() as conn:
        habitaciones = conn.execute(
            """SELECT tipo, MIN(tarifa_noche) AS desde, MAX(capacidad) AS max_cap,
                      BOOL_OR(fn_habitacion_disponible(id_habitacion,CURRENT_DATE,CURRENT_DATE+1)) AS disponible
               FROM habitacion
               WHERE tipo = ANY(%s)
               GROUP BY tipo""",
            (list(FOTOS_HABITACIONES_PUBLICAS),),
        ).fetchall()
        contenido = vista_previa if vista_previa is not None else contenido_sitio(conn)
    return render_template("sitio_publico.html", tipos_hab={h["tipo"]: h for h in habitaciones},
                           fotos_hab=FOTOS_HABITACIONES_PUBLICAS, contenido=contenido,
                           vista_previa=vista_previa is not None)


@app.route("/sitio-web", methods=["GET", "POST"])
@login_requerido
@admin_requerido
def sitio_editar():
    if request.method == "POST":
        comprobar_formulario()
        accion = request.form.get("accion")
        if accion not in {"previsualizar", "publicar"}:
            abort(400)
        contenido = {campo: request.form.get(campo, "").strip()
                     for campos in CAMPOS_SITIO.values() for campo, *_ in campos}
        validacion = []
        for campos in CAMPOS_SITIO.values():
            for campo, etiqueta, limite, inicial in campos:
                if len(contenido[campo]) > limite or (inicial and not contenido[campo]):
                    validacion.append(f"Revisa el campo «{etiqueta}» (máximo {limite} caracteres).")
        if contenido["correo"] and not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", contenido["correo"]):
            validacion.append("El correo electrónico no tiene un formato válido.")
        if contenido["whatsapp"] and not re.fullmatch(r"[1-9][0-9]{6,14}", contenido["whatsapp"]):
            validacion.append("Ingresa WhatsApp con código de país, solo con dígitos.")
        if validacion:
            for mensaje in validacion:
                flash(mensaje, "error")
            return render_template("sitio_editar.html", grupos=CAMPOS_SITIO, contenido=contenido), 422
        if accion == "previsualizar":
            return mostrar_sitio(vista_previa=contenido)
        with get_connection() as conn:
            conn.execute("SELECT pg_advisory_xact_lock(778210, 1)")
            anterior = contenido_sitio(conn)
            if anterior != contenido:
                usuario = session["nombre_usuario"]
                conn.execute("""INSERT INTO sitio_publico (id_sitio, contenido, actualizado_por)
                                VALUES (1, %s, %s) ON CONFLICT (id_sitio) DO UPDATE
                                SET contenido = EXCLUDED.contenido,
                                    actualizado_por = EXCLUDED.actualizado_por, actualizado_en = now()""",
                             (Jsonb(contenido), usuario))
                conn.execute("""INSERT INTO auditoria (tabla, operacion, id_registro,
                                                        datos_anteriores, datos_nuevos, usuario)
                                VALUES ('sitio_publico', 'UPDATE', 1, %s, %s, %s)""",
                             (Jsonb(anterior), Jsonb(contenido), usuario))
        flash("Los cambios del sitio web están publicados.", "ok")
        return redirect(url_for("sitio_editar"))
    with get_connection() as conn:
        contenido = contenido_sitio(conn)
        publicacion = conn.execute("SELECT actualizado_por, actualizado_en FROM sitio_publico WHERE id_sitio = 1").fetchone()
    return render_template("sitio_editar.html", grupos=CAMPOS_SITIO, contenido=contenido, publicacion=publicacion)


# ------------------------------ AUTENTICACIÓN ----------------------------
@app.route("/login", methods=["GET", "POST"])
def login():
    if session.get("usuario_id"):
        return redirect(url_for("inicio"))

    usuario_ing = ""
    if request.method == "POST":
        usuario_ing = request.form.get("nombre_usuario", "").strip()
        clave = request.form.get("clave", "")
        origen = request.remote_addr or "local"
        ahora = time()
        with intentos_lock:
            for ip in list(intentos_login):
                if ahora - intentos_login[ip][0] >= 900:
                    del intentos_login[ip]
            inicio, cantidad = intentos_login.get(origen, (ahora, 0))
            if cantidad >= 10:
                flash("Demasiados intentos. Vuelve a intentarlo en unos minutos.", "error")
                return render_template("login.html", usuario=usuario_ing), 429
            intentos_login[origen] = (inicio, cantidad + 1)
        with get_connection() as conn:
            u = conn.execute(
                """SELECT u.id_usuario, u.nombre_usuario, u.clave_hash, u.rol,
                          u.activo AS u_activo, e.activo AS e_activo,
                          e.nombres, e.apellidos
                   FROM usuario u
                   JOIN empleado e USING (id_empleado)
                   WHERE u.nombre_usuario = %s""",
                (usuario_ing,),
            ).fetchone()

            if u and u["u_activo"] and u["e_activo"] and clave_correcta(clave, u["clave_hash"]):
                conn.execute(
                    "UPDATE usuario SET ultimo_acceso = now() WHERE id_usuario = %s",
                    (u["id_usuario"],),
                )
                session.clear()
                session["usuario_id"] = u["id_usuario"]
                session["nombre_usuario"] = u["nombre_usuario"]
                session["nombre_completo"] = f"{u['nombres']} {u['apellidos']}"
                session["rol"] = u["rol"]
                session["inicial"] = (u["nombres"][:1] or "R").upper()
                session["inicio_sesion"] = session["actividad"] = time()
                session["huella"] = huella_clave(u["clave_hash"])
                with intentos_lock:
                    intentos_login.pop(origen, None)

                siguiente = request.args.get("next", "")
                if siguiente.startswith("/") and not siguiente.startswith("//") and "\\" not in siguiente:
                    return redirect(siguiente)
                return redirect(url_for("inicio"))

        flash("Usuario o contraseña incorrectos.", "error")

    return render_template("login.html", usuario=usuario_ing)


@app.post("/logout")
def logout():
    session.clear()
    flash("Sesión cerrada correctamente.", "ok")
    return redirect(url_for("login"))


# ------------------------------ DASHBOARD PANEL --------------------------
@app.route("/panel")
@app.route("/dashboard")
@login_requerido
def inicio():
    hoy = hoy_hotel()
    hoy_texto = f"Hoy · {hoy.day} {MESES_LARGO[hoy.month]}"
    with get_connection() as conn:
        resumen = conn.execute("""
            SELECT (SELECT count(*) FROM habitacion) AS habitaciones,
                   (SELECT count(*) FROM habitacion h WHERE fn_habitacion_disponible(h.id_habitacion,CURRENT_DATE,CURRENT_DATE+1)) AS disponibles,
                   (SELECT count(*) FROM habitacion h WHERE h.estado = 'ocupada' OR
                        EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion=h.id_habitacion AND a.activo AND a.entrada<=CURRENT_DATE AND a.salida>CURRENT_DATE)
                        OR EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion=h.id_habitacion AND r.estado='confirmada' AND r.entrada_real IS NOT NULL)) AS ocupadas,
                   (SELECT count(*) FROM habitacion WHERE estado = 'mantenimiento') AS mantenimiento,
                   (SELECT count(*) FROM habitacion WHERE estado = 'limpieza') AS limpieza,
                   (SELECT count(*) FROM huesped) AS huespedes,
                   (SELECT count(*) FROM reserva WHERE estado IN ('pendiente','confirmada')) AS reservas_activas,
                   (SELECT count(*) FROM reserva) AS reservas_total
        """).fetchone()

        total_hab = max(resumen["habitaciones"] or 1, 1)
        resumen["pct_disponibles"] = round((resumen["disponibles"] / total_hab) * 100)
        resumen["pct_ocupadas"] = round((resumen["ocupadas"] / total_hab) * 100)

        ocupacion_dias = []
        max_oc = 1
        for offset in range(6, -1, -1):
            d = hoy - timedelta(days=offset)
            cnt = conn.execute(
                """SELECT count(DISTINCT id_habitacion) AS c FROM (
                    SELECT id_habitacion FROM reserva WHERE estado IN ('confirmada','finalizada')
                       AND COALESCE((entrada_real AT TIME ZONE 'America/Guayaquil')::date,fecha_entrada) <= %s
                       AND COALESCE((entrada_real AT TIME ZONE 'America/Guayaquil')::date + noches_facturadas,fecha_salida) > %s
                    UNION SELECT id_habitacion FROM alquiler_mensual WHERE activo
                       AND entrada <= %s AND salida > %s
                ) ocupacion""",
                (d, d, d, d),
            ).fetchone()["c"]
            if cnt > max_oc:
                max_oc = cnt
            ocupacion_dias.append({
                "label": DIAS_SEMANA_CORTO[d.weekday()],
                "count": cnt,
                "es_hoy": d == hoy,
            })
        for item in ocupacion_dias:
            pct = round((item["count"] / max_oc) * 100) if max_oc else 0
            item["pct"] = max(pct, 16) if item["count"] > 0 else 10

        actividad = conn.execute(
            """SELECT tabla, operacion, id_registro, usuario, fecha
               FROM auditoria
               ORDER BY fecha DESC
               LIMIT 4"""
        ).fetchall()

        reservas_recientes = conn.execute(
            """SELECT id_reserva, codigo, huesped AS nombres, '' AS apellidos,
                      habitacion AS numero, tipo_habitacion AS tipo_hab,
                      fecha_entrada, fecha_salida, estado
               FROM vw_reservas_detalle
               ORDER BY id_reserva DESC
               LIMIT 5"""
        ).fetchall()
        movimientos = conn.execute("""SELECT codigo, id_reserva, fecha_entrada, fecha_salida, entrada_real
                                      FROM reserva WHERE estado='confirmada'
                                      AND (fecha_entrada BETWEEN %s AND %s OR fecha_salida BETWEEN %s AND %s)
                                      ORDER BY fecha_entrada LIMIT 15""",
                                   (hoy, hoy+timedelta(days=7), hoy, hoy+timedelta(days=7))).fetchall()

    return render_template(
        "inicio.html",
        r=resumen,
        hoy_texto=hoy_texto,
        ocupacion_dias=ocupacion_dias,
        actividad=actividad,
        reservas_recientes=reservas_recientes,
        movimientos=movimientos,
    )


# ------------------------------ HUÉSPEDES (RF-01) ------------------------
@app.route("/huespedes")
@login_requerido
def huespedes_listar():
    q = request.args.get("q", "").strip()
    cat = request.args.get("categoria", "").strip()
    pagina = max(1, min(100000, request.args.get("pagina", 1, type=int)))
    with get_connection() as conn:
        filas = conn.execute(
            """SELECT * FROM huesped
               WHERE (%s = '' OR cedula LIKE %s OR nombres ILIKE %s OR apellidos ILIKE %s)
                 AND (%s = '' OR categoria = %s)
               ORDER BY apellidos, nombres, id_huesped LIMIT 26 OFFSET %s""",
            (q, f"%{q}%", f"%{q}%", f"%{q}%", cat, cat, (pagina-1)*25),
        ).fetchall()
    return render_template(
        "huespedes_lista.html",
        huespedes=filas[:25],
        pagina=pagina, tiene_siguiente=len(filas)>25,
        q=q,
        categoria=cat,
        categorias=CATEGORIAS_HUESPED,
    )


@app.get("/huespedes/<int:id_huesped>")
@login_requerido
def huesped_detalle(id_huesped):
    with get_connection() as conn:
        huesped = conn.execute("SELECT * FROM huesped WHERE id_huesped=%s", (id_huesped,)).fetchone()
        if not huesped:
            abort(404)
        reservas = conn.execute("""SELECT r.*, h.numero, f.id_factura, f.numero AS factura
                                   FROM reserva r JOIN habitacion h USING(id_habitacion)
                                   LEFT JOIN factura f ON f.id_reserva=r.id_reserva AND f.estado<>'anulada'
                                   WHERE r.id_huesped=%s ORDER BY r.fecha_entrada DESC""", (id_huesped,)).fetchall()
        alquileres = conn.execute("SELECT * FROM alquiler_mensual WHERE id_huesped=%s ORDER BY entrada DESC",
                                   (id_huesped,)).fetchall()
    return render_template("huesped_detalle.html", huesped=huesped, reservas=reservas, alquileres=alquileres)


def _datos_huesped(form):
    return {
        k: form.get(k, "").strip()
        for k in ("cedula", "nombres", "apellidos", "correo", "telefono", "categoria")
    }


@app.route("/huespedes/nuevo", methods=["GET", "POST"])
@login_requerido
def huesped_crear():
    datos = _datos_huesped(request.form) if request.method == "POST" else {"categoria": "regular"}
    if request.method == "POST":
        errores = validar_huesped(datos)
        cat = datos.get("categoria") or "regular"
        if cat not in CATEGORIAS_HUESPED:
            cat = "regular"
        if not errores:
            try:
                with get_connection() as conn:
                    conn.execute(
                        "CALL sp_registrar_huesped(%s,%s,%s,%s,%s)",
                        (
                            datos["cedula"],
                            datos["nombres"],
                            datos["apellidos"],
                            datos["correo"] or None,
                            datos["telefono"],
                        ),
                    )
                    if cat != "regular":
                        conn.execute(
                            "UPDATE huesped SET categoria=%s WHERE cedula=%s",
                            (cat, datos["cedula"]),
                        )
                flash("Huésped registrado correctamente.", "ok")
                return redirect(url_for("huespedes_listar"))
            except errors.UniqueViolation:
                errores.append("Ya existe un huésped registrado con esa cédula.")
            except errors.RaiseException as exc:
                errores.append(exc.diag.message_primary)
        for e in errores:
            flash(e, "error")
    return render_template(
        "huesped_form.html",
        h=datos,
        editar=False,
        categorias=CATEGORIAS_HUESPED,
    )


@app.route("/huespedes/<int:id_huesped>/editar", methods=["GET", "POST"])
@login_requerido
def huesped_editar(id_huesped):
    with get_connection() as conn:
        actual = conn.execute(
            "SELECT * FROM huesped WHERE id_huesped=%s", (id_huesped,)
        ).fetchone()
        if not actual:
            flash("El huésped no existe.", "error")
            return redirect(url_for("huespedes_listar"))
        if request.method == "POST":
            datos = _datos_huesped(request.form)
            errores = validar_huesped(datos)
            cat = datos.get("categoria") or "regular"
            if cat not in CATEGORIAS_HUESPED:
                cat = "regular"
            if not errores:
                try:
                    conn.execute(
                        """UPDATE huesped SET cedula=%s, nombres=%s, apellidos=%s,
                           correo=%s, telefono=%s, categoria=%s WHERE id_huesped=%s""",
                        (
                            datos["cedula"],
                            datos["nombres"],
                            datos["apellidos"],
                            datos["correo"] or None,
                            datos["telefono"],
                            cat,
                            id_huesped,
                        ),
                    )
                    flash("Huésped actualizado correctamente.", "ok")
                    return redirect(url_for("huespedes_listar"))
                except errors.UniqueViolation:
                    conn.rollback()
                    errores.append("Ya existe otro huésped con esa cédula.")
            for e in errores:
                flash(e, "error")
            actual = datos
    return render_template(
        "huesped_form.html",
        h=actual,
        editar=True,
        id_huesped=id_huesped,
        categorias=CATEGORIAS_HUESPED,
    )


@app.route("/huespedes/<int:id_huesped>/eliminar", methods=["POST"])
@login_requerido
def huesped_eliminar(id_huesped):
    try:
        with get_connection() as conn:
            borrados = conn.execute(
                "DELETE FROM huesped WHERE id_huesped=%s", (id_huesped,)
            ).rowcount
        flash(
            "Huésped eliminado." if borrados else "El huésped no existe.",
            "ok" if borrados else "error",
        )
    except errors.ForeignKeyViolation:
        flash("No se puede eliminar: el huésped tiene reservas registradas.", "error")
    return redirect(url_for("huespedes_listar"))


# --------------------------- HABITACIONES (RF-03) ------------------------
def _datos_habitacion(form):
    return {
        k: form.get(k, "").strip()
        for k in ("numero", "tipo", "capacidad", "tarifa_noche", "estado")
    }


@app.route("/habitaciones")
@login_requerido
def habitaciones_listar():
    q = request.args.get("q", "").strip()
    tipo = request.args.get("tipo", "").strip()
    estado = request.args.get("estado", "").strip()
    with get_connection() as conn:
        filas = conn.execute(
            """WITH listado AS (
                 SELECT h.*, CASE WHEN h.estado='disponible' AND (
                   EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion=h.id_habitacion AND r.estado='confirmada' AND r.entrada_real IS NOT NULL)
                   OR EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion=h.id_habitacion AND a.activo
                              AND a.entrada<=CURRENT_DATE AND a.salida>CURRENT_DATE))
                   THEN 'ocupada' ELSE h.estado END AS estado_mostrar FROM habitacion h
               ) SELECT * FROM listado
               WHERE (%s = '' OR numero ILIKE %s OR tipo ILIKE %s)
                 AND (%s = '' OR tipo = %s)
                 AND (%s = '' OR estado_mostrar = %s)
               ORDER BY substring(numero FROM '^[0-9]+')::numeric ASC NULLS LAST, numero ASC""",
            (q, f"%{q}%", f"%{q}%", tipo, tipo, estado, estado),
        ).fetchall()
        conteos = conn.execute(
            """WITH estados AS (
                 SELECT CASE WHEN h.estado='disponible' AND (
                   EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion=h.id_habitacion AND r.estado='confirmada' AND r.entrada_real IS NOT NULL)
                   OR EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion=h.id_habitacion AND a.activo
                              AND a.entrada<=CURRENT_DATE AND a.salida>CURRENT_DATE))
                   THEN 'ocupada' ELSE h.estado END estado FROM habitacion h)
               SELECT count(*) AS total,
                      count(*) FILTER (WHERE estado='disponible') AS disponibles,
                      count(*) FILTER (WHERE estado='ocupada') AS ocupadas,
                      count(*) FILTER (WHERE estado = 'mantenimiento') AS mantenimiento,
                      count(*) FILTER (WHERE estado = 'limpieza') AS limpieza
               FROM estados"""
        ).fetchone()
    return render_template(
        "habitaciones_lista.html",
        habitaciones=filas,
        conteos=conteos,
        q=q,
        tipo=tipo,
        estado=estado,
        tipos=TIPOS_HABITACION,
        estados=ESTADOS_HABITACION,
    )


@app.route("/habitaciones/nuevo", methods=["GET", "POST"])
@login_requerido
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
                        (
                            datos["numero"],
                            datos["tipo"],
                            int(datos["capacidad"]),
                            Decimal(datos["tarifa_noche"]),
                            datos["estado"],
                        ),
                    )
                flash("Habitación registrada correctamente.", "ok")
                return redirect(url_for("habitaciones_listar"))
            except errors.UniqueViolation:
                errores.append("Ya existe una habitación registrada con ese número.")
        for e in errores:
            flash(e, "error")
    return render_template(
        "habitacion_form.html",
        h=datos,
        editar=False,
        tipos=TIPOS_HABITACION,
        estados=ESTADOS_HABITACION,
    )


@app.route("/habitaciones/<int:id_habitacion>/editar", methods=["GET", "POST"])
@login_requerido
def habitacion_editar(id_habitacion):
    with get_connection() as conn:
        actual = conn.execute(
            "SELECT * FROM habitacion WHERE id_habitacion=%s", (id_habitacion,)
        ).fetchone()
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
                        (
                            datos["numero"],
                            datos["tipo"],
                            int(datos["capacidad"]),
                            Decimal(datos["tarifa_noche"]),
                            datos["estado"],
                            id_habitacion,
                        ),
                    )
                    flash("Habitación actualizada correctamente.", "ok")
                    return redirect(url_for("habitaciones_listar"))
                except errors.UniqueViolation:
                    conn.rollback()
                    errores.append("Ya existe otra habitación con ese número.")
                except errors.RaiseException as exc:
                    conn.rollback()
                    errores.append(exc.diag.message_primary)
            for e in errores:
                flash(e, "error")
            actual = datos
    return render_template(
        "habitacion_form.html",
        h=actual,
        editar=True,
        id_habitacion=id_habitacion,
        tipos=TIPOS_HABITACION,
        estados=ESTADOS_HABITACION,
    )


@app.route("/habitaciones/<int:id_habitacion>/eliminar", methods=["POST"])
@login_requerido
def habitacion_eliminar(id_habitacion):
    try:
        with get_connection() as conn:
            borradas = conn.execute(
                "DELETE FROM habitacion WHERE id_habitacion=%s", (id_habitacion,)
            ).rowcount
        flash(
            "Habitación eliminada." if borradas else "La habitación no existe.",
            "ok" if borradas else "error",
        )
    except errors.ForeignKeyViolation:
        flash(
            "No se puede eliminar: la habitación tiene reservas registradas. "
            "Puede cambiar su estado a «mantenimiento» en su lugar.",
            "error",
        )
    return redirect(url_for("habitaciones_listar"))


# ------------------------ DISPONIBILIDAD (RF-02) -------------------------
@app.get("/calendario-disponibilidad")
def calendario_disponibilidad():
    desde = parsear_fecha(request.args.get("desde", ""))
    hasta = parsear_fecha(request.args.get("hasta", ""))
    personas = request.args.get("personas", 1, type=int)
    tipo = request.args.get("tipo", "")
    if not desde or not hasta or not 0 < (hasta - desde).days <= 62:
        abort(400)
    if not 1 <= personas <= 10 or (tipo and tipo not in FOTOS_HABITACIONES_PUBLICAS):
        abort(400)
    tipos = [tipo] if tipo else list(FOTOS_HABITACIONES_PUBLICAS)
    with get_connection() as conn:
        filas = conn.execute(
            """SELECT dia::date AS fecha, COUNT(h.id_habitacion) AS libres
               FROM generate_series(%s::date, %s::date - 1, interval '1 day') AS dias(dia)
               LEFT JOIN LATERAL fn_habitaciones_disponibles(dia::date, dia::date + 1, %s) h
                   ON h.tipo = ANY(%s)
               GROUP BY dia ORDER BY dia""",
            (desde, hasta, personas, tipos),
        ).fetchall()
    return {fila["fecha"].isoformat(): fila["libres"] for fila in filas}


@app.get("/disponibilidad-intervalo")
def disponibilidad_intervalo():
    entrada = parsear_fecha(request.args.get("entrada"))
    salida = parsear_fecha(request.args.get("salida"))
    personas = request.args.get("personas", type=int)
    tipo = request.args.get("tipo", "")
    if validar_fechas(entrada, salida) or personas is None or not 1 <= personas <= 10 or (tipo and tipo not in FOTOS_HABITACIONES_PUBLICAS):
        abort(400)
    with get_connection() as conn:
        fila = conn.execute("""SELECT count(*) AS libres FROM fn_habitaciones_disponibles(%s,%s,%s)
                               WHERE tipo = ANY(%s)""",
                            (entrada, salida, personas, [tipo] if tipo else list(FOTOS_HABITACIONES_PUBLICAS))).fetchone()
    return {"libres": fila["libres"]}


@app.get("/consultar-disponibilidad")
def disponibilidad_publica():
    entrada = request.args.get("entrada", "").strip()
    salida = request.args.get("salida", "").strip()
    tipo = request.args.get("tipo", "")
    personas = request.args.get("personas", type=int) if "personas" in request.args else (2 if tipo == "doble" else 1)
    resultados = None
    errores = []
    contenido = {}
    if entrada or salida or "buscar" in request.args:
        fecha_entrada, fecha_salida = parsear_fecha(entrada), parsear_fecha(salida)
        errores = validar_fechas(fecha_entrada, fecha_salida)
        if personas is None or not 1 <= personas <= 10:
            errores.append("Indica entre 1 y 10 huéspedes.")
        if tipo and tipo not in FOTOS_HABITACIONES_PUBLICAS:
            errores.append("Elige un tipo de habitación válido.")
        if tipo == "doble" and personas == 1:
            errores.append("La habitación doble requiere al menos 2 huéspedes.")
        if not errores:
            tipos = [tipo] if tipo else list(FOTOS_HABITACIONES_PUBLICAS)
            with get_connection() as conn:
                resultados = conn.execute(
                    """SELECT tipo, COUNT(*) AS disponibles, MIN(tarifa_noche) AS tarifa,
                              MIN(costo_estadia) AS total
                       FROM fn_habitaciones_disponibles(%s, %s, %s)
                       WHERE tipo = ANY(%s)
                       GROUP BY tipo ORDER BY tarifa, tipo""",
                    (fecha_entrada, fecha_salida, personas, tipos),
                ).fetchall()
                contenido = contenido_sitio(conn)
    return render_template("disponibilidad_publica.html", entrada=entrada, salida=salida,
                           personas=personas, tipo=tipo, fotos=FOTOS_HABITACIONES_PUBLICAS,
                           resultados=resultados, errores=errores, hoy=hoy_hotel(), contenido=contenido)


@app.post("/solicitar-reserva")
def solicitud_reserva_crear():
    return redirect(url_for("disponibilidad_publica"))


@app.get("/solicitudes")
@login_requerido
def solicitudes_listar():
    with get_connection() as conn:
        solicitudes = conn.execute("SELECT * FROM solicitud_reserva ORDER BY estado='pendiente' DESC, creada DESC LIMIT 100").fetchall()
    return render_template("solicitudes.html", solicitudes=solicitudes)


@app.post("/solicitudes/<int:id_solicitud>/estado")
@login_requerido
def solicitud_estado(id_solicitud):
    estado = request.form.get("estado")
    if estado not in {"atendida","descartada"}:
        abort(400)
    with get_connection() as conn:
        conn.execute("UPDATE solicitud_reserva SET estado=%s WHERE id_solicitud=%s AND estado='pendiente'",
                     (estado,id_solicitud))
    return redirect(url_for("solicitudes_listar"))


@app.route("/disponibilidad")
@login_requerido
def disponibilidad():
    entrada_str = request.args.get("entrada", "").strip()
    salida_str = request.args.get("salida", "").strip()
    personas_str = request.args.get("personas", "1").strip()
    try:
        personas = max(1, min(10, int(personas_str)))
    except ValueError:
        personas = 1

    entrada = parsear_fecha(entrada_str)
    salida = parsear_fecha(salida_str)
    libres, errores, noches = None, [], 0
    bloqueadas = []
    if entrada_str or salida_str:
        errores = validar_fechas(entrada, salida)
        if not errores:
            noches = (salida - entrada).days
            with get_connection() as conn:
                libres = conn.execute(
                    """SELECT * FROM fn_habitaciones_disponibles(%s, %s, %s)
                       ORDER BY substring(numero FROM '^[0-9]+')::numeric ASC NULLS LAST, numero ASC""",
                    (entrada, salida, personas),
                ).fetchall()
                ids_libres = [h["id_habitacion"] for h in libres]
                bloqueadas = conn.execute(
                    """SELECT h.numero, h.tipo, h.capacidad,
                              CASE WHEN h.estado = 'mantenimiento' THEN 'Mantenimiento'
                                   WHEN NOT fn_habitacion_disponible(h.id_habitacion,%s,%s) THEN 'Ocupada'
                                   ELSE 'Capacidad no compatible' END AS situacion
                       FROM habitacion h WHERE NOT (h.id_habitacion = ANY(%s))
                       ORDER BY substring(h.numero FROM '^[0-9]+')::numeric NULLS LAST, h.numero""",
                    (entrada, salida, ids_libres),
                ).fetchall()
        for e in errores:
            flash(e, "error")
    with get_connection() as conn:
        huespedes = conn.execute(
            "SELECT id_huesped, cedula, nombres, apellidos FROM huesped ORDER BY apellidos LIMIT 25"
        ).fetchall()
    return render_template(
        "disponibilidad.html",
        libres=libres,
        huespedes=huespedes,
        entrada=entrada_str,
        salida=salida_str,
        personas=personas,
        noches=noches,
        bloqueadas=bloqueadas,
        hoy=hoy_hotel(),
    )


@app.get("/sugerencias/<recurso>")
@login_requerido
def sugerencias(recurso):
    q = request.args.get("q", "").strip()[:100]
    consultas = {
        "huespedes": "SELECT cedula AS valor, nombres || ' ' || apellidos AS etiqueta FROM huesped WHERE cedula ILIKE %s OR nombres ILIKE %s OR apellidos ILIKE %s ORDER BY apellidos LIMIT 12",
        "clientes": "SELECT cedula, concat_ws(' ',nombres,apellidos) AS nombre, telefono, correo FROM huesped WHERE cedula ILIKE %s OR concat_ws(' ',nombres,apellidos) ILIKE %s ORDER BY apellidos LIMIT 12",
        "huespedes_id": "SELECT id_huesped AS valor, cedula || ' — ' || apellidos || ' ' || nombres AS etiqueta FROM huesped WHERE cedula ILIKE %s OR concat_ws(' ',nombres,apellidos) ILIKE %s OR concat_ws(' ',apellidos,nombres) ILIKE %s ORDER BY apellidos LIMIT 12",
        "reservas": "SELECT codigo AS valor, huesped AS etiqueta FROM vw_reservas_detalle WHERE codigo ILIKE %s OR huesped ILIKE %s ORDER BY codigo LIMIT 12",
        "habitaciones": "SELECT numero AS valor, tipo AS etiqueta FROM habitacion WHERE numero ILIKE %s OR tipo ILIKE %s ORDER BY substring(numero FROM '^[0-9]+')::numeric NULLS LAST, numero LIMIT 12",
        "facturas": "SELECT f.numero AS valor, COALESCE(r.codigo,f.destinatario) AS etiqueta FROM factura f LEFT JOIN reserva r USING(id_reserva) WHERE f.numero ILIKE %s OR r.codigo ILIKE %s OR f.destinatario ILIKE %s OR f.identificacion_destinatario ILIKE %s ORDER BY f.numero LIMIT 12",
        "usuarios": "SELECT u.nombre_usuario AS valor, concat_ws(' ',e.nombres,e.apellidos) AS etiqueta FROM usuario u JOIN empleado e USING(id_empleado) WHERE u.nombre_usuario ILIKE %s OR e.nombres ILIKE %s OR e.apellidos ILIKE %s ORDER BY u.nombre_usuario LIMIT 12",
        "auditoria": "SELECT DISTINCT tabla AS valor, 'Tabla' AS etiqueta FROM auditoria WHERE tabla ILIKE %s UNION SELECT DISTINCT usuario AS valor, 'Usuario' AS etiqueta FROM auditoria WHERE usuario ILIKE %s LIMIT 12",
    }
    if recurso not in consultas or session.get("rol") not in ("administrador", "recepcionista"):
        abort(403)
    if recurso in ("usuarios", "auditoria") and session.get("rol") != "administrador":
        abort(403)
    if len(q) < 1:
        return []
    consulta = consultas[recurso]
    with get_connection() as conn:
        return conn.execute(consulta, tuple([f"%{q}%"] * consulta.count("%s"))).fetchall()


# --------------------------- RESERVAS (RF-04, RF-05) ---------------------
def _combos(conn, id_huesped=None):
    return (
        conn.execute(
            """SELECT id_huesped, cedula, nombres, apellidos FROM huesped
               ORDER BY (id_huesped IS NOT DISTINCT FROM %s) DESC, apellidos LIMIT 25""", (id_huesped,)
        ).fetchall(),
        conn.execute(
            "SELECT id_habitacion, numero, tipo, capacidad, tarifa_noche, estado FROM habitacion ORDER BY substring(numero from '^[0-9]+')::int NULLS LAST, numero"
        ).fetchall(),
    )


def validar_reserva(conn, id_huesped, id_habitacion, entrada, salida, num_huespedes=1, excluir_id=None):
    """Reglas de negocio al apartar una habitación. Devuelve lista de errores."""
    errores = validar_fechas(entrada, salida, permitir_pasado=excluir_id is not None)
    if conn.execute("SELECT 1 FROM huesped WHERE id_huesped=%s", (id_huesped,)).fetchone() is None:
        errores.append("Debe seleccionar un huésped registrado.")
    hab = conn.execute(
        "SELECT tipo, estado, capacidad FROM habitacion WHERE id_habitacion=%s", (id_habitacion,)
    ).fetchone()
    if hab is None:
        errores.append("Debe seleccionar una habitación existente.")
    elif hab["estado"] == "mantenimiento":
        errores.append("La habitación está en mantenimiento y no puede reservarse.")
    elif hab["estado"] == "limpieza":
        errores.append("La habitación está pendiente de limpieza.")
    elif hab["estado"] == "ocupada":
        errores.append("La habitación está ocupada y no admite reservas hasta que recepción la libere.")
    elif not (2 if hab["tipo"] == "doble" else 1) <= num_huespedes <= hab["capacidad"]:
        minimo = 2 if hab["tipo"] == "doble" else 1
        errores.append(
            f"El número de huéspedes debe estar entre {minimo} y {hab['capacidad']} para esa habitación."
        )
    if not errores:
        choque = conn.execute(
            """SELECT codigo FROM reserva
               WHERE id_habitacion=%s AND estado IN ('pendiente','confirmada')
                 AND id_reserva IS DISTINCT FROM %s
                 AND daterange(fecha_entrada, fecha_salida,'[)') && daterange(%s,%s,'[)')
               LIMIT 1""",
            (id_habitacion, excluir_id, entrada, salida),
        ).fetchone()
        if choque:
            errores.append(
                f"La habitación ya está reservada en esas fechas ({choque['codigo']})."
            )
    return errores


@app.route("/reservas")
@login_requerido
def reservas_listar():
    q = request.args.get("q", request.args.get("codigo", "")).strip()
    entrada_f = request.args.get("entrada", "").strip()
    estado_f = request.args.get("estado", "").strip()
    with get_connection() as conn:
        conn.execute("SELECT fn_expirar_reservas()")
        filas = conn.execute(
            """SELECT v.id_reserva, v.codigo, v.estado, v.fecha_entrada, v.fecha_salida,
                      v.num_huespedes, v.habitacion AS numero, v.tipo_habitacion AS tipo_hab,
                      v.huesped AS nombres, '' AS apellidos, COALESCE(v.total_estimado, v.noches * v.tarifa_noche, 0) AS total_mostrar,
                      r.entrada_real
               FROM vw_reservas_detalle v JOIN reserva r USING (id_reserva)
               WHERE (%s = '' OR v.codigo ILIKE %s OR v.huesped ILIKE %s)
                 AND (%s = '' OR v.fecha_entrada::text = %s)
                 AND (%s = '' OR v.estado = %s)
               ORDER BY v.fecha_entrada DESC, v.id_reserva DESC""",
            (q, f"%{q}%", f"%{q}%", entrada_f, entrada_f, estado_f, estado_f),
        ).fetchall()
        huespedes, habitaciones = _combos(conn)
    return render_template(
        "reservas_lista.html",
        reservas=filas,
        huespedes=huespedes,
        habitaciones=habitaciones,
        q=q,
        entrada=entrada_f,
        estado=estado_f,
        estados=ESTADOS_RESERVA,
    )


@app.route("/reservas/<int:id_reserva>")
@login_requerido
def reserva_detalle(id_reserva):
    with get_connection() as conn:
        reserva = conn.execute(
            """SELECT r.*, h.numero, h.tipo AS tipo_hab, h.tarifa_noche, h.capacidad,
                      g.cedula, g.nombres, g.apellidos, g.telefono, g.correo, g.categoria,
                      (r.fecha_salida - r.fecha_entrada) AS noches,
                      COALESCE(r.total_estimado, (r.fecha_salida - r.fecha_entrada) * h.tarifa_noche) AS total_mostrar
               FROM reserva r
               JOIN habitacion h USING (id_habitacion)
               JOIN huesped g USING (id_huesped)
               WHERE r.id_reserva = %s""",
            (id_reserva,),
        ).fetchone()
        if not reserva:
            flash("La reserva no existe.", "error")
            return redirect(url_for("reservas_listar"))
        factura = conn.execute("SELECT id_factura, numero FROM factura WHERE id_reserva = %s AND estado <> 'anulada'",
                               (id_reserva,)).fetchone()
    return render_template("reserva_detalle.html", r=reserva, factura=factura)


@app.post("/reservas/<int:id_reserva>/consumos")
@login_requerido
def reserva_consumo(id_reserva):
    flash("El establecimiento no ofrece servicios adicionales.", "error")
    return redirect(url_for("reserva_detalle", id_reserva=id_reserva))


@app.route("/reservas/nueva", methods=["GET", "POST"])
@login_requerido
def reserva_crear():
    if request.method == "GET" and not request.args.get("id_habitacion"):
        return redirect(url_for("disponibilidad"))
    with get_connection() as conn:
        huespedes, habitaciones = _combos(conn, request.form.get("id_huesped", type=int))
        f = request.form
        prefill = {
            "id_habitacion": request.args.get("id_habitacion", ""),
            "fecha_entrada": request.args.get("fecha_entrada", ""),
            "fecha_salida": request.args.get("fecha_salida", ""),
            "num_huespedes": request.args.get("num_huespedes", "1"),
        }
        if request.method == "POST":
            try:
                id_h = int(f.get("id_huesped", 0))
                id_hab = int(f.get("id_habitacion", 0))
                num_h = int(f.get("num_huespedes", 1))
            except ValueError:
                id_h = id_hab = 0
                num_h = 1
            entrada = parsear_fecha(f.get("fecha_entrada"))
            salida = parsear_fecha(f.get("fecha_salida"))
            try:
                with conn.transaction():
                    conn.execute("SELECT pg_advisory_xact_lock(778210, 3)")
                    conn.execute("SELECT fn_expirar_reservas()")
                    errores = validar_reserva(conn, id_h, id_hab, entrada, salida, num_huespedes=num_h)
                    if not errores:
                        ced = conn.execute("SELECT cedula FROM huesped WHERE id_huesped=%s", (id_h,)).fetchone()["cedula"]
                        num = conn.execute("SELECT numero FROM habitacion WHERE id_habitacion=%s", (id_hab,)).fetchone()["numero"]
                        res_sp = conn.execute(
                            "CALL sp_registrar_reserva(%s, %s, %s, %s, %s, NULL)",
                            (ced, num, entrada, salida, num_h),
                        ).fetchone()
                        cod = res_sp["p_codigo"] if res_sp else "RES"
                        flash(f"Reserva {cod} registrada correctamente.", "ok")
                        return redirect(url_for("reservas_listar"))
            except errors.ExclusionViolation:
                errores = ["La habitación acaba de ser reservada por otro usuario en esas fechas."]
            except errors.RaiseException as exc:
                errores = [exc.diag.message_primary]
            for e in errores:
                flash(e, "error")
            prefill = f
    return render_template(
        "reserva_form.html",
        huespedes=huespedes,
        habitaciones=habitaciones,
        r=prefill,
        editar=False,
        estados=ESTADOS_RESERVA,
        hoy=hoy_hotel(),
    )


@app.route("/reservas/<int:id_reserva>/editar", methods=["GET", "POST"])
@login_requerido
def reserva_editar(id_reserva):
    with get_connection() as conn:
        conn.execute("SELECT fn_expirar_reservas()")
        actual = conn.execute(
            "SELECT * FROM reserva WHERE id_reserva=%s", (id_reserva,)
        ).fetchone()
        if not actual:
            flash("La reserva no existe.", "error")
            return redirect(url_for("reservas_listar"))
        if actual["estado"] in {"cancelada", "finalizada"} or actual.get("entrada_real"):
            flash("La reserva está cerrada o la estadía ya comenzó.", "error")
            return redirect(url_for("reserva_detalle", id_reserva=id_reserva))
        huespedes, habitaciones = _combos(conn)
        if request.method == "POST":
            f = request.form
            entrada = parsear_fecha(f.get("fecha_entrada"))
            salida = parsear_fecha(f.get("fecha_salida"))
            estado = actual["estado"]
            try:
                num_h = int(f.get("num_huespedes", actual["num_huespedes"] or 1))
            except ValueError:
                num_h = 1
            errores = []
            if f.get("estado", estado) != estado:
                errores.append("Utiliza las acciones de la reserva para cambiar su estado.")
            elif estado in ("pendiente", "confirmada"):
                errores += validar_reserva(
                    conn,
                    actual["id_huesped"],
                    actual["id_habitacion"],
                    entrada,
                    salida,
                    num_huespedes=num_h,
                    excluir_id=id_reserva,
                )
            else:
                errores += validar_fechas(entrada, salida, permitir_pasado=True)
            if not errores:
                try:
                    with conn.transaction():
                        conn.execute(
                            """UPDATE reserva
                               SET fecha_entrada=%s, fecha_salida=%s, num_huespedes=%s
                               WHERE id_reserva=%s""",
                            (entrada, salida, num_h, id_reserva),
                        )
                    flash("Reserva actualizada correctamente.", "ok")
                    return redirect(url_for("reservas_listar"))
                except errors.ExclusionViolation:
                    errores.append("Las nuevas fechas se solapan con otra reserva activa.")
                except errors.RaiseException as exc:
                    errores.append(exc.diag.message_primary)
            for e in errores:
                flash(e, "error")
        return render_template(
            "reserva_form.html",
            huespedes=huespedes,
            habitaciones=habitaciones,
            r=actual,
            editar=True,
            estados=ESTADOS_RESERVA,
        )


@app.route("/reservas/<int:id_reserva>/eliminar", methods=["POST"])
@login_requerido
def reserva_eliminar(id_reserva):
    try:
        with get_connection() as conn:
            borradas = conn.execute("DELETE FROM reserva WHERE id_reserva=%s AND entrada_real IS NULL", (id_reserva,)).rowcount
        flash("Reserva eliminada." if borradas else "La reserva no existe o ya comenzó.", "ok" if borradas else "error")
    except errors.ForeignKeyViolation:
        flash("La reserva tiene consumos o facturas vinculados.", "error")
    except errors.RaiseException as exc:
        flash(exc.diag.message_primary, "error")
    return redirect(url_for("reservas_listar"))



@app.route("/reservas/<int:id_reserva>/cancelar", methods=["POST"])
@login_requerido
def reserva_cancelar(id_reserva):
    try:
        with get_connection() as conn:
            row = conn.execute("SELECT codigo FROM reserva WHERE id_reserva = %s FOR UPDATE", (id_reserva,)).fetchone()
            if not row:
                flash("La reserva no existe.", "error")
            else:
                conn.execute("CALL sp_cancelar_reserva(%s)", (row["codigo"],))
                flash(f"Reserva {row['codigo']} cancelada correctamente.", "ok")
    except errors.RaiseException as exc:
        flash(str(exc).splitlines()[0], "error")
    return redirect(request.referrer or url_for("reservas_listar"))


@app.route("/reservas/<int:id_reserva>/estado/<nuevo_estado>", methods=["POST"])
@login_requerido
def reserva_cambiar_estado(id_reserva, nuevo_estado):
    sp_map = {
        "confirmada": "sp_confirmar_reserva",
        "finalizada": "sp_checkout_reserva",
        "cancelada": "sp_cancelar_reserva",
    }
    sp = sp_map.get(nuevo_estado)
    if not sp:
        flash("Estado no válido.", "error")
        return redirect(url_for("reservas_listar"))
    try:
        with get_connection() as conn:
            conn.execute("SELECT fn_expirar_reservas()")
            row = conn.execute("SELECT codigo FROM reserva WHERE id_reserva = %s FOR UPDATE", (id_reserva,)).fetchone()
            if not row:
                flash("La reserva no existe.", "error")
            else:
                conn.execute(f"CALL {sp}(%s)", (row["codigo"],))
        if row:
            flash(f"Reserva {row['codigo']} actualizada a {nuevo_estado}.", "ok")
    except errors.RaiseException as exc:
        flash(str(exc).splitlines()[0], "error")
    except errors.CheckViolation as exc:
        app.logger.error("Reserva %s, cambio a %s rechazado por %s.%s",
                         id_reserva, nuevo_estado, exc.diag.table_name, exc.diag.constraint_name)
        if nuevo_estado == "finalizada" and exc.diag.constraint_name == "habitacion_estado_valido":
            flash("No se registró la salida. La base de datos impide pasar la habitación a limpieza. "
                  "Solicita a administración aplicar la migración 003.", "error")
        else:
            flash("No se cambió el estado de la reserva. Administración debe revisar las reglas de la base de datos.", "error")
    return redirect(url_for("reserva_detalle", id_reserva=id_reserva))


@app.post("/reservas/<int:id_reserva>/check-in")
@login_requerido
def reserva_checkin(id_reserva):
    try:
        with get_connection() as conn:
            reserva = conn.execute("SELECT * FROM reserva WHERE id_reserva=%s FOR UPDATE", (id_reserva,)).fetchone()
            if not reserva or reserva["estado"] not in {"pendiente", "confirmada"} or reserva["entrada_real"]:
                flash("Selecciona una reserva pendiente o confirmada sin llegada registrada.", "error")
            elif not reserva["fecha_entrada"] <= hoy_hotel() < reserva["fecha_salida"]:
                flash("El check-in debe realizarse durante el período reservado.", "error")
            else:
                habitacion = conn.execute("SELECT estado FROM habitacion WHERE id_habitacion=%s FOR UPDATE",
                                          (reserva["id_habitacion"],)).fetchone()
                if habitacion["estado"] != "disponible":
                    flash("La habitación no está preparada para recibir al huésped.", "error")
                else:
                    conn.execute("UPDATE reserva SET estado='confirmada', entrada_real=now() WHERE id_reserva=%s", (id_reserva,))
                    flash("Llegada registrada correctamente.", "ok")
    except errors.RaiseException as exc:
        flash(exc.diag.message_primary, "error")
    return redirect(url_for("reserva_detalle", id_reserva=id_reserva))


@app.get("/alquileres")
@login_requerido
def alquileres_listar():
    with get_connection() as conn:
        alquileres = conn.execute("""SELECT a.*, h.numero, g.nombres, g.apellidos
                                    FROM alquiler_mensual a JOIN habitacion h USING (id_habitacion)
                                    JOIN huesped g USING (id_huesped)
                                    ORDER BY a.activo DESC, a.entrada DESC""").fetchall()
        huespedes, habitaciones = _combos(conn)
        cobros = conn.execute("SELECT * FROM cobro_alquiler ORDER BY fecha DESC").fetchall()
    return render_template("alquileres.html", alquileres=alquileres, huespedes=huespedes,
                           habitaciones=habitaciones, hoy=hoy_hotel(), cobros=cobros)


@app.get("/ocupacion")
@login_requerido
def ocupacion_calendario():
    desde = parsear_fecha(request.args.get("desde", "")) or hoy_hotel()
    if desde.year > 9998:
        desde = hoy_hotel()
    dias = [desde + timedelta(days=i) for i in range(14)]
    with get_connection() as conn:
        filas = conn.execute("""SELECT h.numero, d.dia::date AS dia,
            CASE WHEN h.estado='mantenimiento' THEN 'mantenimiento'
                 WHEN h.estado='limpieza' THEN 'limpieza'
                 WHEN EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion=h.id_habitacion AND a.activo
                              AND a.entrada <= d.dia AND a.salida > d.dia) OR h.estado='ocupada' THEN 'ocupada'
                 WHEN NOT fn_habitacion_disponible(h.id_habitacion,d.dia::date,d.dia::date+1) THEN 'reservada'
                 ELSE 'disponible' END AS estado
            FROM habitacion h CROSS JOIN generate_series(%s::date,%s::date,interval '1 day') d(dia)
            ORDER BY substring(h.numero from '^[0-9]+')::int NULLS LAST,h.numero,d.dia""",
                             (dias[0], dias[-1])).fetchall()
    habitaciones = {}
    for fila in filas:
        habitaciones.setdefault(fila["numero"], []).append(fila["estado"])
    return render_template("ocupacion.html", dias=dias, habitaciones=habitaciones,
                           anterior=desde-timedelta(days=14) if desde.year > 1 else desde,
                           siguiente=desde+timedelta(days=14), desde=desde)


@app.post("/alquileres/nuevo")
@login_requerido
def alquiler_crear():
    entrada = parsear_fecha(request.form.get("entrada"))
    salida = parsear_fecha(request.form.get("salida"))
    tarifa = request.form.get("tarifa", "")
    if not entrada or not salida or salida <= entrada or not re.fullmatch(r"[0-9]{1,8}(?:\.[0-9]{1,2})?", tarifa) or Decimal(tarifa) <= 0:
        flash("Indica un período válido y una tarifa mensual positiva.", "error")
    else:
        try:
            with get_connection() as conn:
                conn.execute("SELECT fn_expirar_reservas()")
                conn.execute("""INSERT INTO alquiler_mensual(id_habitacion,id_huesped,entrada,salida,tarifa)
                                VALUES (%s,%s,%s,%s,%s)""",
                             (request.form.get("id_habitacion", type=int), request.form.get("id_huesped", type=int),
                              entrada, salida, Decimal(tarifa)))
                if entrada <= hoy_hotel() < salida:
                    conn.execute("UPDATE habitacion SET estado='disponible' WHERE id_habitacion=%s AND estado='ocupada'",
                                 (request.form.get("id_habitacion", type=int),))
            flash("Alquiler mensual registrado.", "ok")
        except (errors.ExclusionViolation, errors.ForeignKeyViolation, errors.NotNullViolation, errors.RaiseException):
            flash("Revisa la habitación, el huésped y la disponibilidad del período.", "error")
    return redirect(url_for("alquileres_listar"))


@app.post("/alquileres/<int:id_alquiler>/renovar")
@login_requerido
def alquiler_renovar(id_alquiler):
    salida = parsear_fecha(request.form.get("salida"))
    if salida:
        try:
            with get_connection() as conn:
                cambiado = conn.execute("""UPDATE alquiler_mensual SET salida=%s
                                          WHERE id_alquiler=%s AND activo AND salida < %s""",
                                        (salida, id_alquiler, salida)).rowcount
            flash("Alquiler renovado." if cambiado else "Indica una fecha posterior al vencimiento.", "ok" if cambiado else "error")
        except (errors.ExclusionViolation, errors.RaiseException):
            flash("El nuevo período coincide con otra reserva o alquiler.", "error")
    return redirect(url_for("alquileres_listar"))


@app.post("/alquileres/<int:id_alquiler>/cobrar")
@login_requerido
def alquiler_cobrar(id_alquiler):
    periodo = parsear_fecha(request.form.get("periodo", "") + "-01")
    metodo = request.form.get("metodo")
    if periodo and metodo in METODOS_PAGO:
        try:
            with get_connection() as conn:
                cobro = conn.execute("""INSERT INTO cobro_alquiler(id_alquiler,periodo,monto,metodo)
                    SELECT id_alquiler,%s,tarifa,%s FROM alquiler_mensual
                    WHERE id_alquiler=%s AND entrada < %s::date + interval '1 month' AND salida > %s
                    ON CONFLICT (id_alquiler,periodo) DO NOTHING""",
                                     (periodo, metodo, id_alquiler, periodo, periodo)).rowcount
            flash("Cobro mensual registrado." if cobro else "El período ya fue cobrado o está fuera del alquiler.",
                  "ok" if cobro else "error")
        except errors.RaiseException as exc:
            flash(exc.diag.message_primary, "error")
    else:
        flash("Selecciona el mes y el método de pago.", "error")
    return redirect(url_for("alquileres_listar"))


@app.route("/configuracion-operativa", methods=["GET", "POST"])
@login_requerido
@admin_requerido
def configuracion_operativa():
    with get_connection() as conn:
        if request.method == "POST":
            valor = request.form.get("recargo_persona", "")
            horas = request.form.get("horas_pendiente", type=int)
            if re.fullmatch(r"[0-9]{1,4}(?:\.[0-9]{1,2})?", valor) and horas and 1 <= horas <= 168:
                conn.execute("""INSERT INTO configuracion(clave,valor) VALUES ('recargo_persona',%s)
                                ON CONFLICT (clave) DO UPDATE SET valor=EXCLUDED.valor""", (Decimal(valor),))
                conn.execute("""INSERT INTO configuracion(clave,valor) VALUES ('horas_reserva_pendiente',%s)
                               ON CONFLICT (clave) DO UPDATE SET valor=EXCLUDED.valor""", (horas,))
                flash("Tarifa adicional actualizada.", "ok")
            else:
                flash("Ingresa una tarifa válida de hasta dos decimales.", "error")
        datos = {fila["clave"]: fila["valor"] for fila in conn.execute(
            "SELECT clave, valor FROM configuracion WHERE clave IN ('recargo_persona','horas_reserva_pendiente')")}
    return render_template("configuracion_operativa.html", recargo=datos.get("recargo_persona", 5),
                           horas=int(datos.get("horas_reserva_pendiente", 24)))


METODOS_PAGO = {"efectivo": "Efectivo", "tarjeta": "Tarjeta", "transferencia": "Transferencia"}
ESTADOS_TAREA = {"pendiente": "Pendiente", "en_proceso": "En proceso", "completada": "Completada"}


@app.get("/facturas")
@login_requerido
def facturas_listar():
    q = request.args.get("q", "").strip()
    with get_connection() as conn:
        facturas = conn.execute("""SELECT f.*, r.codigo, concat_ws(' ', h.nombres, h.apellidos) AS huesped,
                                          fn_saldo_factura(f.id_factura) AS saldo
                                   FROM factura f LEFT JOIN reserva r USING (id_reserva)
                                   LEFT JOIN huesped h ON h.id_huesped = f.id_huesped
                                   WHERE f.numero ILIKE %s OR r.codigo ILIKE %s OR f.destinatario ILIKE %s OR f.identificacion_destinatario ILIKE %s
                                   ORDER BY f.fecha_emision DESC, f.id_factura DESC""",
                                (f"%{q}%",)*4).fetchall()
    return render_template("facturas_lista.html", facturas=facturas, q=q)


_ESTADIAS_FACTURABLES = """
    SELECT r.id_reserva, r.codigo, r.id_huesped, h.numero, g.cedula, g.telefono, g.correo,
           concat_ws(' ',g.nombres,g.apellidos) AS huesped,
           COALESCE(r.noches_facturadas,r.fecha_salida-r.fecha_entrada) AS noches,
           COALESCE(r.total_estimado,fn_total_reserva(r.id_reserva)) AS hospedaje,
           fn_total_consumos(r.id_reserva) AS consumos
    FROM reserva r JOIN habitacion h USING(id_habitacion) JOIN huesped g USING(id_huesped)
    WHERE r.estado='finalizada' AND NOT EXISTS (
        SELECT 1 FROM factura f WHERE f.id_reserva=r.id_reserva AND f.estado<>'anulada')
"""


def _formulario_factura(seleccion=None):
    with get_connection() as conn:
        pendientes = conn.execute(_ESTADIAS_FACTURABLES + " ORDER BY r.id_reserva DESC").fetchall()
    reserva = next((r for r in pendientes if r["id_reserva"] == seleccion), None)
    if seleccion and not reserva:
        flash("La estadía no está finalizada o ya tiene factura.", "error")
        return redirect(url_for("facturas_listar"))
    form = request.form
    lineas = list(zip(*(form.getlist(k) for k in ("descripcion","cantidad","precio","descuento_pct","iva_pct"))))
    if not lineas:
        lineas = [("", 1, "0.00", 0, 0)]
        if reserva:
            lineas = [(f"Hospedaje habitación {reserva['numero']}", reserva["noches"],
                       f"{reserva['hospedaje']/reserva['noches']:.2f}", 0, 0)]
            if reserva["consumos"]:
                lineas.append(("Consumos históricos", 1, reserva["consumos"], 0, 0))
    pagos = list(zip(form.getlist("metodo"),form.getlist("pago"))) or [("", "0.00")]
    return render_template("factura_nueva.html", pendientes=pendientes, r=reserva, form=form,
                           hoy=hoy_hotel(), metodos=METODOS_PAGO, solicitud=uuid4(),
                           lineas=lineas, pagos=pagos)


@app.get("/facturas/nueva")
@login_requerido
def factura_nueva():
    return _formulario_factura(request.args.get("reserva", type=int))


@app.post("/facturas/nueva", defaults={"id_reserva": None})
@app.post("/reservas/<int:id_reserva>/factura")
@login_requerido
def factura_generar(id_reserva):
    form = request.form
    try:
        try:
            token = UUID(form.get("solicitud", ""))
        except ValueError:
            raise ValueError("Vuelve a abrir el formulario de emisión.") from None
        fecha = parsear_fecha(form.get("fecha", ""))
        if not fecha or fecha > hoy_hotel():
            raise ValueError("Revisa la fecha de emisión. No puede ser futura.")
        nombre = form.get("destinatario", "").strip()
        documento = form.get("identificacion", "").strip()
        if not 2 <= len(nombre) <= 180 or not re.fullmatch(r"[A-Za-z0-9-]{5,20}", documento):
            raise ValueError("Revisa el nombre y la identificación del destinatario.")
        campos = {"establecimiento":100, "punto":50, "direccion":200, "correo":150,
                  "telefono":30, "guia":50, "notas":1000}
        datos = {k:form.get(k,"").strip() for k in campos}
        if any(len(datos[k]) > limite for k,limite in campos.items()) or form.get("confirmar") != "si":
            raise ValueError("Revisa los datos y confirma la emisión.")
        lineas, pagos, subtotal, descuento, iva, total = calcular(form, METODOS_PAGO)
        with get_connection() as conn:
            conn.execute("SELECT pg_advisory_xact_lock(778210, 2)")
            previa = conn.execute("""SELECT id_factura FROM factura WHERE solicitud_emision=%s
                                  OR (id_reserva=%s AND estado<>'anulada')""", (token,id_reserva)).fetchone()
            if previa:
                flash("El comprobante ya existe. No se registraron nuevos pagos.", "ok")
                return redirect(url_for("factura_detalle", id_factura=previa["id_factura"]))
            huesped = None
            if id_reserva is not None:
                r = conn.execute(_ESTADIAS_FACTURABLES + " AND r.id_reserva=%s FOR UPDATE OF r",
                                 (id_reserva,)).fetchone()
                if not r:
                    raise ValueError("Selecciona una estadía finalizada sin factura.")
                huesped = r["id_huesped"]
            factura = conn.execute("""
                INSERT INTO factura(numero,id_reserva,id_huesped,destinatario,identificacion_destinatario,
                                    subtotal,descuento,iva,total,estado,fecha_emision,solicitud_emision,datos_emision)
                SELECT '001-001-' || lpad((COALESCE(max(right(numero,9)::int),0)+1)::text,9,'0'),
                       %s,%s,%s,%s,%s,%s,%s,%s,'emitida',%s::date+localtime,%s,%s
                FROM factura WHERE numero ~ '^001-001-[0-9]{9}$'
                RETURNING id_factura,numero""",
                (id_reserva,huesped,nombre,documento,subtotal,descuento,iva,total,fecha,token,Jsonb(datos))).fetchone()
            with conn.cursor() as cur:
                cur.executemany("""INSERT INTO detalle_factura(id_factura,descripcion,cantidad,precio_unitario,
                                   subtotal,descuento_pct,iva_pct) VALUES (%s,%s,%s,%s,%s,%s,%s)""",
                                [(factura["id_factura"], *linea) for linea in lineas])
            for monto, metodo in pagos:
                conn.execute("CALL sp_registrar_pago(%s,%s,%s)", (factura["numero"],monto,metodo))
        flash("Factura interna emitida.", "ok")
        return redirect(url_for("factura_detalle", id_factura=factura["id_factura"]))
    except ValueError as exc:
        flash(str(exc), "error")
    except errors.RaiseException as exc:
        flash(exc.diag.message_primary, "error")
    except (errors.IntegrityError, errors.DataError) as exc:
        app.logger.error("Emisión rechazada por %s / %s", exc.sqlstate, exc.diag.constraint_name)
        flash("La base rechazó el comprobante. No se registró ningún pago.", "error")
    return _formulario_factura(id_reserva)


@app.get("/facturas/<int:id_factura>")
@login_requerido
def factura_detalle(id_factura):
    with get_connection() as conn:
        factura = conn.execute("""SELECT f.*, r.codigo, h.nombres, h.apellidos, h.cedula,
                                         fn_saldo_factura(f.id_factura) AS saldo
                                  FROM factura f LEFT JOIN reserva r USING (id_reserva)
                                  LEFT JOIN huesped h ON h.id_huesped = f.id_huesped
                                  WHERE f.id_factura = %s""", (id_factura,)).fetchone()
        if not factura:
            abort(404)
        detalles = conn.execute("SELECT * FROM detalle_factura WHERE id_factura = %s ORDER BY id_detalle",
                                (id_factura,)).fetchall()
        pagos = conn.execute("SELECT * FROM pago WHERE id_factura = %s ORDER BY fecha_pago, id_pago",
                             (id_factura,)).fetchall()
    return render_template("factura_detalle.html", factura=factura, detalles=detalles,
                           pagos=pagos, metodos=METODOS_PAGO, solicitud=uuid4())


@app.post("/facturas/<int:id_factura>/pagos")
@login_requerido
def factura_pago(id_factura):
    comprobar_formulario()
    monto = request.form.get("monto", "").strip().replace(",", ".")
    metodo = request.form.get("metodo")
    try:
        solicitud = UUID(request.form.get("solicitud", ""))
    except ValueError:
        abort(400)
    if metodo not in METODOS_PAGO or not re.fullmatch(r"[0-9]{1,8}(?:\.[0-9]{1,2})?", monto) or Decimal(monto) <= 0:
        flash("Ingresa un monto positivo de hasta dos decimales y selecciona el método de pago.", "error")
    else:
        try:
            with get_connection() as conn:
                factura = conn.execute("SELECT numero, estado FROM factura WHERE id_factura = %s FOR UPDATE",
                                       (id_factura,)).fetchone()
                if not factura:
                    abort(404)
                registrado = conn.execute("SELECT id_factura FROM pago WHERE solicitud = %s", (solicitud,)).fetchone()
                if registrado and registrado["id_factura"] == id_factura:
                    flash("Este pago ya está registrado.", "ok")
                elif registrado:
                    abort(400)
                elif factura["estado"] != "emitida":
                    flash("Solo se pueden registrar pagos en facturas emitidas con saldo.", "error")
                else:
                    conn.execute("SELECT set_config('torrico.solicitud_pago', %s, TRUE)", (str(solicitud),))
                    conn.execute("CALL sp_registrar_pago(%s, %s, %s)", (factura["numero"], Decimal(monto), metodo))
                    flash("Pago registrado.", "ok")
        except errors.RaiseException as exc:
            flash(exc.diag.message_primary, "error")
        except errors.UniqueViolation:
            flash("La solicitud de pago ya se utilizó. Revisa los pagos registrados.", "error")
    return redirect(url_for("factura_detalle", id_factura=id_factura))


@app.get("/tareas")
@login_requerido
def tareas_listar():
    rol = session.get("rol")
    estado = request.args.get("estado", "")
    if estado not in ESTADOS_TAREA:
        estado = ""
    with get_connection() as conn:
        tareas = conn.execute("""SELECT t.*, h.numero, concat_ws(' ', e.nombres, e.apellidos) AS responsable,
                                        t.id_empleado = u.id_empleado AS propia
                                 FROM tarea_personal t LEFT JOIN habitacion h USING (id_habitacion)
                                 LEFT JOIN empleado e USING (id_empleado)
                                 JOIN usuario u ON u.id_usuario = %s AND u.activo
                                 WHERE (%s = '' OR t.estado = %s) AND
                                       (%s <> 'personal' OR t.id_empleado = u.id_empleado)
                                 ORDER BY t.estado = 'completada', CASE t.prioridad WHEN 'alta' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END,
                                          t.fecha_limite NULLS LAST, t.fecha_programada, t.id_tarea""",
                              (session["usuario_id"], estado, estado, rol)).fetchall()
        empleados, habitaciones = [], []
        if rol == "administrador":
            empleados = conn.execute("SELECT id_empleado, nombres, apellidos FROM empleado WHERE activo ORDER BY apellidos, nombres").fetchall()
            habitaciones = conn.execute("SELECT id_habitacion, numero FROM habitacion ORDER BY substring(numero from '^[0-9]+')::int NULLS LAST, numero").fetchall()
    return render_template("tareas_lista.html", tareas=tareas, empleados=empleados, habitaciones=habitaciones,
                           estados=ESTADOS_TAREA, estado=estado, rol=rol)


@app.post("/tareas/<int:id_tarea>/asignar")
@login_requerido
@admin_requerido
def tarea_asignar(id_tarea):
    comprobar_formulario()
    empleado = request.form.get("id_empleado", type=int)
    with get_connection() as conn:
        actualizada = conn.execute("""UPDATE tarea_personal SET id_empleado = e.id_empleado
                                      FROM empleado e WHERE id_tarea = %s AND estado <> 'completada'
                                          AND e.id_empleado = %s AND e.activo""", (id_tarea, empleado)).rowcount
    flash("Tarea asignada." if actualizada else "Selecciona un empleado activo y una tarea abierta.",
          "ok" if actualizada else "error")
    return redirect(url_for("tareas_listar"))


@app.post("/tareas/<int:id_tarea>/estado")
@login_requerido
def tarea_estado(id_tarea):
    comprobar_formulario()
    rol = session.get("rol")
    if rol not in {"administrador", "personal", "recepcionista"}:
        abort(403)
    estado = request.form.get("estado")
    if estado not in {"en_proceso", "completada"}:
        abort(400)
    with get_connection() as conn:
        actualizada = conn.execute("""UPDATE tarea_personal SET estado = %s
                                      WHERE id_tarea = %s AND estado <> 'completada' AND
                                            (%s = 'administrador' OR id_empleado = (
                                                SELECT id_empleado FROM usuario WHERE id_usuario = %s AND activo))""",
                                   (estado, id_tarea, rol, session["usuario_id"])).rowcount
    flash("Estado de la tarea actualizado." if actualizada else "La tarea ya está cerrada o no está disponible.",
          "ok" if actualizada else "error")
    return redirect(url_for("tareas_listar"))


@app.post("/tareas/mantenimiento")
@login_requerido
@admin_requerido
def tarea_mantenimiento():
    comprobar_formulario()
    id_habitacion = request.form.get("id_habitacion", type=int)
    descripcion = request.form.get("descripcion", "").strip()
    prioridad = request.form.get("prioridad", "normal")
    limite = parsear_fecha(request.form.get("fecha_limite"))
    if not descripcion or len(descripcion) > 200 or prioridad not in {"baja","normal","alta"}:
        flash("Escribe una descripción de hasta 200 caracteres.", "error")
        return redirect(url_for("tareas_listar"))
    with get_connection() as conn:
        habitacion = conn.execute("SELECT numero, estado FROM habitacion WHERE id_habitacion = %s FOR UPDATE",
                                  (id_habitacion,)).fetchone()
        tarea_abierta = conn.execute("""SELECT 1 FROM tarea_personal WHERE id_habitacion = %s
                                       AND tipo = 'mantenimiento' AND estado <> 'completada' LIMIT 1""",
                                    (id_habitacion,)).fetchone()
        ocupada = conn.execute("""SELECT 1 FROM reserva WHERE id_habitacion=%s AND estado='confirmada'
                                 AND entrada_real IS NOT NULL
                                 UNION ALL SELECT 1 FROM alquiler_mensual WHERE id_habitacion=%s AND activo
                                 AND entrada<=CURRENT_DATE AND salida>CURRENT_DATE LIMIT 1""",
                                (id_habitacion, id_habitacion)).fetchone()
        if not habitacion or habitacion["estado"] == "ocupada" or tarea_abierta or ocupada:
            flash("Selecciona una habitación sin ocupación ni mantenimiento abierto.", "error")
        else:
            conn.execute("CALL sp_enviar_mantenimiento(%s, %s)", (habitacion["numero"], descripcion))
            conn.execute("""UPDATE tarea_personal SET prioridad=%s, fecha_limite=%s
                            WHERE id_habitacion=%s AND tipo='mantenimiento' AND estado<>'completada'""",
                         (prioridad, limite, id_habitacion))
            flash("Tarea de mantenimiento registrada.", "ok")
    return redirect(url_for("tareas_listar"))


@app.get("/reportes")
@login_requerido
@admin_requerido
def reportes_mensuales():
    hoy = hoy_hotel()
    periodo = request.args.get("mes", hoy.strftime("%Y-%m"))
    inicio_mes = parsear_fecha(f"{periodo}-01")
    if not inicio_mes or not 2000 <= inicio_mes.year <= 9998:
        flash("Selecciona un mes válido.", "error")
        return redirect(url_for("reportes_mensuales"))
    fin_mes = (inicio_mes.replace(day=28) + timedelta(days=4)).replace(day=1)
    dias = (fin_mes - inicio_mes).days
    with get_connection() as conn:
        reporte = conn.execute("""WITH periodo AS (SELECT %s::date AS inicio, %s::date AS fin),
                                    cobros AS (
                                        SELECT id_factura, SUM(monto) AS acumulado,
                                               SUM(monto) FILTER (WHERE fecha_pago >= inicio) AS en_mes
                                        FROM pago CROSS JOIN periodo WHERE fecha_pago < fin GROUP BY id_factura
                                    )
                                    SELECT COALESCE(SUM(f.total) FILTER (WHERE f.fecha_emision >= inicio), 0) AS facturado,
                                           COALESCE(SUM(c.en_mes), 0) AS cobrado,
                                           COALESCE(SUM(f.total - COALESCE(c.acumulado, 0)), 0) AS saldo
                                    FROM factura f CROSS JOIN periodo LEFT JOIN cobros c USING (id_factura)
                                    WHERE f.estado <> 'anulada' AND f.fecha_emision < fin""",
                               (inicio_mes, fin_mes)).fetchone()
        ocupacion = conn.execute("""SELECT (SELECT count(*) FROM habitacion) AS habitaciones,
                                    COUNT(*) FILTER (WHERE h.estado <> 'mantenimiento') AS capacidad,
                                    COUNT(*) FILTER (WHERE h.estado <> 'mantenimiento' AND (
                                      EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion=h.id_habitacion
                                          AND COALESCE((r.entrada_real AT TIME ZONE 'America/Guayaquil')::date,r.fecha_entrada) <= d.noche
                                          AND COALESCE((r.entrada_real AT TIME ZONE 'America/Guayaquil')::date + r.noches_facturadas,r.fecha_salida) > d.noche
                                          AND r.estado IN ('confirmada','finalizada'))
                                      OR EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion=h.id_habitacion
                                          AND a.activo AND a.entrada <= d.noche AND a.salida > d.noche))) AS noches,
                                    COUNT(DISTINCT h.id_habitacion) FILTER (WHERE h.estado='ocupada'
                                        AND NOT EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion=h.id_habitacion AND a.activo)) AS bloqueadas
                                    FROM generate_series(%s::timestamp,%s::timestamp,'1 day') d(noche)
                                    CROSS JOIN habitacion h""",
                                 (inicio_mes, fin_mes - timedelta(days=1))).fetchone()
        alquileres_cobrados = conn.execute("SELECT COALESCE(sum(monto),0) AS total FROM cobro_alquiler WHERE fecha >= %s AND fecha < %s",
                                           (inicio_mes, fin_mes)).fetchone()["total"]
        metodos = conn.execute("""SELECT metodo, SUM(monto) AS total FROM (
                  SELECT p.metodo, p.monto FROM pago p JOIN factura f USING(id_factura)
                  WHERE p.fecha_pago >= %s AND p.fecha_pago < %s AND f.estado<>'anulada'
                  UNION ALL SELECT metodo,monto FROM cobro_alquiler WHERE fecha >= %s AND fecha < %s
                  ) ingresos GROUP BY metodo ORDER BY metodo""", (inicio_mes,fin_mes,inicio_mes,fin_mes)).fetchall()
    capacidad = ocupacion["capacidad"]
    porcentaje = 100 * ocupacion["noches"] / capacidad if capacidad else 0
    if request.args.get("exportar") == "csv":
        buffer = StringIO()
        writer = csv.writer(buffer)
        writer.writerow(["Mes", periodo])
        writer.writerow(["Noches registradas", ocupacion["noches"]])
        writer.writerow(["Capacidad comercial estimada", capacidad])
        writer.writerow(["Ocupacion (%)", round(porcentaje, 1)])
        writer.writerow(["Facturado", reporte["facturado"]])
        writer.writerow(["Cobros diarios", reporte["cobrado"]])
        writer.writerow(["Cobros mensuales", alquileres_cobrados])
        writer.writerow(["Saldo", reporte["saldo"]])
        for metodo in metodos:
            writer.writerow([METODOS_PAGO.get(metodo["metodo"],"Otro"),metodo["total"]])
        return Response(buffer.getvalue(), mimetype="text/csv", headers={
            "Content-Disposition": f"attachment; filename=reporte-{inicio_mes:%Y-%m}.csv"})
    return render_template("reportes_mensuales.html", reporte=reporte, ocupacion=ocupacion,
                           porcentaje=porcentaje, capacidad=capacidad, periodo=periodo,
                           alquileres_cobrados=alquileres_cobrados, metodos=metodos)


# ----------------------- USUARIOS Y AUDITORÍA (ADMIN) --------------------
@app.route("/usuarios")
@login_requerido
@admin_requerido
def usuarios_listar():
    q = request.args.get("q", "").strip()
    with get_connection() as conn:
        usuarios = conn.execute(
            """SELECT u.id_usuario, u.nombre_usuario, u.rol, u.activo, u.ultimo_acceso,
                      e.cedula, e.nombres, e.apellidos, e.cargo
               FROM usuario u
               JOIN empleado e USING (id_empleado)
               WHERE u.nombre_usuario ILIKE %s OR e.nombres ILIKE %s OR e.apellidos ILIKE %s
               ORDER BY u.id_usuario""", (f"%{q}%", f"%{q}%", f"%{q}%")
        ).fetchall()
    return render_template("usuarios_lista.html", usuarios=usuarios, q=q)


@app.route("/usuarios/nuevo", methods=["POST"])
@login_requerido
@admin_requerido
def usuario_crear():
    cedula = request.form.get("cedula", "").strip()
    nombres = request.form.get("nombres", "").strip()
    apellidos = request.form.get("apellidos", "").strip()
    telefono = request.form.get("telefono", "").strip() or None
    nombre_usuario = request.form.get("nombre_usuario", "").strip()
    rol = request.form.get("rol", "recepcionista").strip()
    clave = request.form.get("clave", "")

    if rol not in ("administrador", "recepcionista", "personal"):
        rol = "recepcionista"
    cargo = "administrador" if rol == "administrador" else ("recepcionista" if rol == "recepcionista" else "limpieza")

    if not cedula_valida(cedula) or not nombres or not apellidos or not nombre_usuario or len(clave) < 12:
        flash("Completa todos los campos obligatorios (contraseña mínima de 12 caracteres).", "error")
        return redirect(url_for("usuarios_listar"))

    clave_hash = generate_password_hash(clave)
    try:
        with get_connection() as conn:
            with conn.transaction():
                emp = conn.execute(
                    """INSERT INTO empleado (cedula, nombres, apellidos, cargo, telefono)
                       VALUES (%s,%s,%s,%s,%s)
                       ON CONFLICT (cedula) DO UPDATE SET nombres = EXCLUDED.nombres
                       RETURNING id_empleado""",
                    (cedula, nombres, apellidos, cargo, telefono),
                ).fetchone()
                conn.execute(
                    """INSERT INTO usuario (id_empleado, nombre_usuario, clave_hash, rol)
                       VALUES (%s,%s,%s,%s)""",
                    (emp["id_empleado"], nombre_usuario, clave_hash, rol),
                )
        flash(f"Usuario {nombre_usuario} creado correctamente.", "ok")
    except errors.UniqueViolation:
        flash("Ya existe un usuario con ese nombre de usuario o empleado asignado.", "error")
    return redirect(url_for("usuarios_listar"))


@app.route("/usuarios/<int:id_usuario>/estado", methods=["POST"])
@login_requerido
@admin_requerido
def usuario_toggle_estado(id_usuario):
    if id_usuario == session.get("usuario_id"):
        flash("No puedes desactivar tu propio usuario.", "error")
        return redirect(url_for("usuarios_listar"))
    with get_connection() as conn:
        u = conn.execute(
            "UPDATE usuario SET activo = NOT activo WHERE id_usuario = %s RETURNING nombre_usuario, activo",
            (id_usuario,),
        ).fetchone()
    if u:
        estado_txt = "activado" if u["activo"] else "desactivado"
        flash(f"Usuario {u['nombre_usuario']} {estado_txt}.", "ok")
    return redirect(url_for("usuarios_listar"))


@app.route("/usuarios/<int:id_usuario>/clave", methods=["POST"])
@login_requerido
@admin_requerido
def usuario_cambiar_clave(id_usuario):
    clave = request.form.get("clave", "")
    if len(clave) < 12:
        flash("La contraseña debe tener al menos 12 caracteres.", "error")
        return redirect(url_for("usuarios_listar"))
    clave_hash = generate_password_hash(clave)
    with get_connection() as conn:
        u = conn.execute(
            "UPDATE usuario SET clave_hash = %s WHERE id_usuario = %s RETURNING nombre_usuario",
            (clave_hash, id_usuario),
        ).fetchone()
    if u:
        flash(f"Contraseña actualizada para {u['nombre_usuario']}.", "ok")
    return redirect(url_for("usuarios_listar"))


@app.route("/auditoria")
@login_requerido
@admin_requerido
def auditoria_listar():
    q = request.args.get("q", "").strip()
    op = request.args.get("operacion", "").strip().upper()
    with get_connection() as conn:
        registros = conn.execute(
            """SELECT id_auditoria, tabla, operacion, id_registro, usuario, fecha
               FROM auditoria
               WHERE (%s = '' OR tabla ILIKE %s OR usuario ILIKE %s)
                 AND (%s = '' OR operacion = %s)
               ORDER BY fecha DESC
               LIMIT 100""",
            (q, f"%{q}%", f"%{q}%", op, op),
        ).fetchall()
    return render_template("auditoria_lista.html", registros=registros, q=q, operacion=op)


if __name__ == "__main__":
    app.run(debug=True)
