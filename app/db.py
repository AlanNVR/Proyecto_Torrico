"""Conexión PostgreSQL con credenciales indicadas mediante variables de entorno."""
import os
import psycopg
from psycopg.rows import dict_row


def get_connection():
    usuario = os.getenv("DB_USER")
    clave = os.getenv("DB_PASSWORD")
    if not usuario or not clave:
        raise RuntimeError(
            "Configura DB_USER y DB_PASSWORD en las variables de entorno "
            "antes de iniciar el sistema. Consulta README.md."
        )
    return psycopg.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=os.getenv("DB_PORT", "5433"),
        dbname=os.getenv("DB_NAME", "hotel_torrico"),
        user=usuario,
        password=clave,
        row_factory=dict_row,
    )
