"""Cálculo de comprobantes internos. Nunca se aceptan totales enviados por el navegador."""
import re
from decimal import Decimal, ROUND_HALF_UP


def importe(valor):
    valor = valor.strip().replace(",", ".")
    if not re.fullmatch(r"[0-9]{1,8}(?:[.][0-9]{1,2})?", valor):
        raise ValueError("Usa importes no negativos con hasta dos decimales.")
    return Decimal(valor)


def porcentaje(base, tasa):
    return (base * tasa / 100).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


def filas(form, campos, limite):
    columnas = [form.getlist(c) for c in campos]
    if not 1 <= len(columnas[0]) <= limite or len(set(map(len, columnas))) != 1:
        raise ValueError("Revisa las filas incompletas o el límite de filas.")
    return zip(*columnas)


def calcular(form, metodos):
    lineas, pagos = [], []
    subtotal = descuento = iva = Decimal(0)
    for texto, unidades, precio, desc, tasa in filas(
            form, ("descripcion", "cantidad", "precio", "descuento_pct", "iva_pct"), 100):
        texto = texto.strip()
        if not 1 <= len(texto) <= 120 or not re.fullmatch(r"[1-9][0-9]{0,5}", unidades):
            raise ValueError("Cada concepto necesita una descripción y una cantidad entera positiva.")
        precio, desc, tasa = map(importe, (precio, desc, tasa))
        if precio >= 1000000 or desc > 100 or tasa > 100:
            raise ValueError("Revisa el precio y los porcentajes de cada línea.")
        bruto = int(unidades) * precio
        rebaja = porcentaje(bruto, desc)
        neto = bruto - rebaja
        subtotal += bruto
        descuento += rebaja
        iva += porcentaje(neto, tasa)
        lineas.append((texto, int(unidades), precio, neto, desc, tasa))
    total = subtotal - descuento + iva
    if subtotal >= 100000000 or not 0 < total < 100000000:
        raise ValueError("El total debe ser positivo y menor de 100 millones.")
    for metodo, monto in filas(form, ("metodo", "pago"), 10):
        monto = importe(monto)
        if monto:
            if metodo not in metodos:
                raise ValueError("Selecciona la forma de cada pago recibido.")
            pagos.append((monto, metodo))
    if sum(p[0] for p in pagos) > total:
        raise ValueError("Los pagos superan el total de la factura.")
    return lineas, pagos, subtotal, descuento, iva, total
