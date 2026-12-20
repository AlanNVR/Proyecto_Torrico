"""Regresiones de seguridad y validación que no requieren PostgreSQL."""
import re
import unittest
from datetime import date, timedelta
from decimal import Decimal
from pathlib import Path
from time import time
from unittest.mock import MagicMock, patch

from app.app import app, huella_clave
from app.validators import cedula_valida, validar_huesped


class Correcciones(unittest.TestCase):
    def setUp(self):
        self.cliente = app.test_client()

    def test_csrf_login_y_logout(self):
        self.assertEqual(self.cliente.get("/login").status_code, 200)
        self.assertEqual(self.cliente.post("/login", data={}).status_code, 400)
        self.assertEqual(self.cliente.get("/logout").status_code, 405)
        self.assertEqual(self.cliente.post("/logout", data={}).status_code, 400)

    def test_sesion_desactivada(self):
        with self.cliente.session_transaction() as sesion:
            sesion.update(usuario_id=5, rol="administrador", actividad=time(),
                          inicio_sesion=time(), huella=huella_clave("hash"))
        conexion = MagicMock()
        conexion.__enter__.return_value = conexion
        conexion.execute.return_value.fetchone.return_value = {
            "activo": False, "empleado_activo": True, "rol": "administrador", "clave_hash": "hash"
        }
        with patch("app.app.get_connection", return_value=conexion):
            self.assertEqual(self.cliente.get("/dashboard").status_code, 302)
        with self.cliente.session_transaction() as sesion:
            self.assertNotIn("usuario_id", sesion)

    def test_sesion_expirada(self):
        with self.cliente.session_transaction() as sesion:
            sesion.update(usuario_id=5, rol="administrador", inicio_sesion=time(), actividad=time()-3600)
        self.assertEqual(self.cliente.get("/dashboard").status_code, 302)

    def test_validaciones(self):
        self.assertFalse(cedula_valida("²"*10))
        datos = dict(cedula="1706361696", nombres="Prueba", apellidos="Prueba", telefono="++++++++")
        self.assertTrue(validar_huesped(datos))
        datos["telefono"] = "+593991234567"
        self.assertFalse(validar_huesped(datos))

    def test_detalle_reserva_sin_consumos(self):
        with self.cliente.session_transaction() as sesion:
            sesion.update(usuario_id=5, rol="administrador", actividad=time(),
                          inicio_sesion=time(), huella=huella_clave("hash"))
        reserva = dict(id_reserva=3, codigo="RES-0003", estado="pendiente",
                       numero="2", tipo_hab="simple", capacidad=2,
                       fecha_entrada=date.today(), fecha_salida=date.today()+timedelta(days=1),
                       noches=1, num_huespedes=1, total_mostrar=Decimal("20.00"),
                       cedula="0102030400", nombres="Prueba", apellidos="Prueba",
                       categoria="regular", telefono="0991111111", correo=None,
                       entrada_real=None, salida_real=None)
        conexion = MagicMock()
        conexion.__enter__.return_value = conexion
        conexion.execute.return_value.fetchone.side_effect = [
            {"activo": True, "empleado_activo": True, "rol": "administrador", "clave_hash": "hash"},
            reserva, None]
        conexion.execute.return_value.fetchall.side_effect = [[], []]
        with patch("app.app.get_connection", return_value=conexion):
            respuesta = self.cliente.get("/reservas/3")
        self.assertEqual(respuesta.status_code, 200)
        self.assertIn("Registrar check-in", respuesta.get_data(as_text=True))
        self.assertNotIn("Consumos adicionales", respuesta.get_data(as_text=True))

    def test_checkin_directo_desde_pendiente(self):
        with self.cliente.session_transaction() as sesion:
            sesion.update(usuario_id=5, rol="administrador", actividad=time(),
                          inicio_sesion=time(), huella=huella_clave("hash"), csrf="prueba")
        from app.validators import hoy_hotel
        hoy = hoy_hotel()
        conexion = MagicMock()
        conexion.__enter__.return_value = conexion
        conexion.execute.return_value.fetchone.side_effect = [
            {"activo": True, "empleado_activo": True, "rol": "administrador", "clave_hash": "hash"},
            {"estado":"pendiente", "entrada_real":None, "fecha_entrada":hoy,
             "fecha_salida":hoy+timedelta(days=3), "id_habitacion":8},
            {"estado":"disponible"}]
        with patch("app.app.get_connection", return_value=conexion):
            respuesta = self.cliente.post("/reservas/3/check-in", data={"csrf":"prueba"})
        self.assertEqual(respuesta.status_code, 302)
        self.assertTrue(any("SET estado='confirmada', entrada_real=now()" in llamada.args[0]
                            for llamada in conexion.execute.call_args_list))

    def test_plantillas(self):
        for nombre in app.jinja_env.list_templates():
            app.jinja_env.get_template(nombre)
        for archivo in Path("app/template").glob("*.html"):
            for formulario in re.findall(r'<form\b[^>]*method="post"[^>]*>.*?</form>',
                                         archivo.read_text(encoding="utf-8"), re.S):
                self.assertIn('name="csrf"', formulario, str(archivo))


if __name__ == "__main__":
    unittest.main()
