"""Validaciones de entrada (capa de aplicación). La base de datos repite las
reglas críticas mediante CHECK, UNIQUE y EXCLUDE para garantizar integridad."""
import re
from datetime import datetime
from decimal import Decimal, InvalidOperation
from zoneinfo import ZoneInfo

MAX_NOCHES = 30
ZONA_HOTEL = ZoneInfo("America/Guayaquil")


def hoy_hotel():
    return datetime.now(ZONA_HOTEL).date()


def cedula_valida(cedula: str) -> bool:
    """Algoritmo módulo 10 de la cédula ecuatoriana.
    Valida la estructura matemática; no confirma que la persona exista."""
    if not (isinstance(cedula, str) and re.fullmatch(r"[0-9]{10}", cedula)):
        return False
    provincia = int(cedula[:2])
    if not (1 <= provincia <= 24 or provincia == 30):
        return False
    if int(cedula[2]) >= 6:
        return False
    total = 0
    for i, coef in enumerate([2, 1, 2, 1, 2, 1, 2, 1, 2]):
        p = int(cedula[i]) * coef
        total += p - 9 if p > 9 else p
    return (10 - total % 10) % 10 == int(cedula[9])


def validar_huesped(datos: dict) -> list:
    errores = []
    if not cedula_valida(datos.get("cedula", "")):
        errores.append("La cédula no es válida (10 dígitos y dígito verificador correcto).")
    if not datos.get("nombres", "").strip():
        errores.append("Los nombres son obligatorios.")
    if not datos.get("apellidos", "").strip():
        errores.append("Los apellidos son obligatorios.")
    if len(datos.get("nombres", "")) > 80 or len(datos.get("apellidos", "")) > 80:
        errores.append("Los nombres y apellidos admiten hasta 80 caracteres.")
    if len(datos.get("telefono", "")) > 15 or not re.fullmatch(r"\+?[0-9]{7,15}", datos.get("telefono", "")):
        errores.append("El teléfono debe tener entre 7 y 15 dígitos.")
    correo = datos.get("correo", "")
    if correo and (len(correo) > 120 or not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", correo)):
        errores.append("El correo electrónico no tiene un formato válido.")
    return errores


def parsear_fecha(texto: str):
    try:
        return datetime.strptime(texto, "%Y-%m-%d").date()
    except (ValueError, TypeError):
        return None


TIPOS_HABITACION = ["simple", "doble", "suite"]
ESTADOS_HABITACION = ["disponible", "ocupada", "mantenimiento", "limpieza"]


def validar_habitacion(datos: dict) -> list:
    """Reglas de una habitación: número, tipo, capacidad, tarifa y estado."""
    errores = []
    if not re.fullmatch(r"[0-9]{1,4}[A-Za-z]?", datos.get("numero", "")):
        errores.append("El número de habitación debe contener solo dígitos y hasta una letra final (ej. 101 o 101A).")
    if datos.get("tipo") not in TIPOS_HABITACION:
        errores.append("Debe seleccionar un tipo de habitación válido.")
    try:
        capacidad = int(datos.get("capacidad", ""))
        if not (1 <= capacidad <= 10):
            errores.append("La capacidad debe estar entre 1 y 10 personas.")
        elif datos.get("tipo") == "doble" and not 2 <= capacidad <= 4:
            errores.append("La capacidad de una habitación doble debe estar entre 2 y 4 personas.")
        elif datos.get("tipo") in ("simple", "suite") and capacidad > 2:
            errores.append("La capacidad de una habitación simple o suite debe estar entre 1 y 2 personas.")
    except ValueError:
        errores.append("La capacidad debe ser un número entero entre 1 y 10.")
    try:
        tarifa = Decimal(datos.get("tarifa_noche", ""))
        if not tarifa.is_finite() or tarifa <= 0:
            errores.append("La tarifa por noche debe ser un número mayor a 0.")
        elif tarifa > Decimal("9999.99"):
            errores.append("La tarifa por noche no puede superar 9999.99.")
    except InvalidOperation:
        errores.append("La tarifa por noche debe ser un número válido.")
    if datos.get("estado") not in ESTADOS_HABITACION:
        errores.append("Debe seleccionar un estado válido.")
    return errores


def validar_fechas(entrada, salida, permitir_pasado=False) -> list:
    errores = []
    if entrada is None or salida is None:
        return ["Debe indicar fechas de entrada y salida válidas."]
    if salida <= entrada:
        errores.append("La fecha de salida debe ser posterior a la de entrada.")
    if not permitir_pasado and entrada < hoy_hotel():
        errores.append("La fecha de entrada no puede estar en el pasado.")
    if (salida - entrada).days > MAX_NOCHES:
        errores.append(f"La estadía no puede superar {MAX_NOCHES} noches.")
    return errores
