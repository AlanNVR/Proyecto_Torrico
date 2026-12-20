"""Conexión PostgreSQL/Supabase mediante DATABASE_URL o variables de entorno."""
import os
import psycopg
from psycopg.rows import dict_row


def get_connection():
    schema = os.getenv("DB_SCHEMA", "public").strip() or "public"
    opciones = f"-c search_path={schema},extensions -c timezone=America/Guayaquil -c statement_timeout=15000"

    database_url = os.getenv("DATABASE_URL")
    if database_url:
        if "sslmode=" not in database_url and "supabase" in database_url:
            sep = "&" if "?" in database_url else "?"
            database_url = f"{database_url}{sep}sslmode=require"
        return psycopg.connect(database_url, options=opciones, connect_timeout=5, row_factory=dict_row)

    usuario = os.getenv("DB_USER")
    clave = os.getenv("DB_PASSWORD")
    if not usuario or not clave:
        raise RuntimeError(
            "Configura DATABASE_URL (Supabase) o DB_USER y DB_PASSWORD en las "
            "variables de entorno antes de iniciar el sistema."
        )

    host = os.getenv("DB_HOST", "localhost")
    default_ssl = "require" if "supabase" in host else "prefer"
    sslmode = os.getenv("DB_SSLMODE", default_ssl)

    return psycopg.connect(
        host=host,
        port=os.getenv("DB_PORT", "5433"),
        dbname=os.getenv("DB_NAME", "hotel_torrico"),
        user=usuario,
        password=clave,
        sslmode=sslmode,
        options=opciones,
        connect_timeout=5,
        row_factory=dict_row,
    )
