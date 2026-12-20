"""Integración de inventario real; requiere una base vacía cuyo nombre termine en _pruebas."""
from pathlib import Path
from datetime import timedelta
from psycopg import errors

from app.db import get_connection
from app.validators import hoy_hotel

RAIZ = Path(__file__).resolve().parent.parent


def ejecutar():
    with get_connection() as conn:
        conn.autocommit = True
        nombre = conn.execute("SELECT current_database() AS nombre").fetchone()["nombre"]
        tablas = conn.execute("SELECT 1 FROM pg_tables WHERE schemaname = current_schema() LIMIT 1").fetchone()
        if not nombre.endswith("_pruebas") or tablas:
            raise RuntimeError("Utiliza una base nueva, descartable y vacía con nombre terminado en _pruebas.")
        sql = (RAIZ / "database" / "hotel_torrico.sql").read_text(encoding="utf-8")
        conn.execute(sql)
        conn.execute("SET search_path TO torrico, extensions")
        assert conn.execute("SELECT array_agg(version ORDER BY version) AS v FROM migracion_sistema").fetchone()["v"] == [1,2,3,4,5]
        for tabla in ("huesped", "reserva", "factura", "usuario", "empleado", "pago", "tarea_personal"):
            assert not conn.execute(f"SELECT 1 FROM {tabla} LIMIT 1").fetchone()
        try:
            conn.execute(sql)
        except errors.RaiseException as exc:
            conn.rollback()
            assert "Instalación cancelada" in str(exc)
        else:
            raise AssertionError("Se permitió repetir la instalación")
        conteos = conn.execute("SELECT estado,count(*) AS cantidad FROM habitacion GROUP BY estado").fetchall()
        assert {f["estado"]: f["cantidad"] for f in conteos} == {
            "disponible": 11, "ocupada": 9, "mantenimiento": 1}
        hoy = hoy_hotel()
        entrada, salida = hoy + timedelta(days=5), hoy + timedelta(days=7)
        disponibles = conn.execute("SELECT numero,costo_estadia FROM fn_habitaciones_disponibles(%s,%s,2)",
                                    (entrada,salida)).fetchall()
        assert next(f["costo_estadia"] for f in disponibles if f["numero"] == "2") == 50
        assert next(f["costo_estadia"] for f in disponibles if f["numero"] == "16") == 40
        hab = conn.execute("SELECT id_habitacion FROM habitacion WHERE numero='2'").fetchone()["id_habitacion"]
        huesped = conn.execute("""INSERT INTO huesped(cedula,nombres,apellidos,telefono)
            VALUES ('1712345675','Cliente','Prueba','0991112233') RETURNING id_huesped""").fetchone()["id_huesped"]
        conn.execute("""INSERT INTO alquiler_mensual(id_habitacion,id_huesped,entrada,salida,tarifa)
                        VALUES (%s,%s,%s,%s,100)""", (hab,huesped,entrada,salida+timedelta(days=30)))
        assert not conn.execute("SELECT fn_habitacion_disponible(%s,%s,%s) AS libre",
                                (hab,entrada,salida)).fetchone()["libre"]
        assert conn.execute("SELECT count(*) AS cantidad FROM auditoria WHERE tabla='alquiler_mensual'").fetchone()["cantidad"] >= 1
        # Registrar llegada desde pendiente y finalizar una habitación reservada por cinco noches.
        hab_diaria = conn.execute("SELECT id_habitacion FROM habitacion WHERE numero='8'").fetchone()["id_habitacion"]
        reserva = conn.execute("""INSERT INTO reserva(codigo,id_huesped,id_habitacion,fecha_entrada,fecha_salida,num_huespedes)
                      VALUES ('RES-TEST',%s,%s,%s,%s,2) RETURNING id_reserva""",
                     (huesped,hab_diaria,hoy,hoy+timedelta(days=5))).fetchone()["id_reserva"]
        conn.execute("UPDATE reserva SET estado='confirmada', entrada_real=now() WHERE id_reserva=%s",(reserva,))
        conn.execute("CALL sp_checkout_reserva('RES-TEST')")
        actual = conn.execute("SELECT estado,noches_facturadas,total_estimado FROM reserva WHERE id_reserva=%s",(reserva,)).fetchone()
        assert actual == {"estado":"finalizada","noches_facturadas":1,"total_estimado":25}
        conn.execute("CALL sp_generar_factura('RES-TEST', NULL)")
        linea = conn.execute("""SELECT d.cantidad,d.precio_unitario,d.subtotal
                        FROM detalle_factura d JOIN factura f USING(id_factura)
                        WHERE f.id_reserva=%s""",(reserva,)).fetchone()
        assert linea == {"cantidad":1,"precio_unitario":25,"subtotal":25}
        # Caso de la habitación 2: una persona y una noche, con salida el día de llegada.
        corta = conn.execute("""INSERT INTO reserva(codigo,id_huesped,id_habitacion,fecha_entrada,fecha_salida,num_huespedes)
                    VALUES ('RES-QA02',%s,%s,%s,%s,1) RETURNING id_reserva""",
                    (huesped,hab,hoy,hoy+timedelta(days=1))).fetchone()["id_reserva"]
        conn.execute("UPDATE reserva SET estado='confirmada', entrada_real=now() WHERE id_reserva=%s", (corta,))
        conn.execute("CALL sp_checkout_reserva('RES-QA02')")
        cierre = conn.execute("""SELECT r.estado,r.noches_facturadas,r.total_estimado,h.estado AS habitacion
                    FROM reserva r JOIN habitacion h USING(id_habitacion)
                    WHERE r.id_reserva=%s AND r.salida_real IS NOT NULL""", (corta,)).fetchone()
        assert cierre == {"estado":"finalizada","noches_facturadas":1,"total_estimado":20,"habitacion":"limpieza"}
        assert conn.execute("""SELECT count(*) AS n FROM tarea_personal WHERE id_habitacion=%s
                    AND tipo='limpieza' AND estado<>'completada'""", (hab,)).fetchone()["n"] == 1
        assert not conn.execute("SELECT 1 FROM servicio WHERE activo LIMIT 1").fetchone()
        print("Inventario, tarifas, alquileres, salida anticipada y factura verificados.")


if __name__ == "__main__":
    ejecutar()
