"""Campos editoriales y textos iniciales de la página pública."""

CAMPOS_SITIO = {
    "Portada": (
        ("portada_intro", "Texto superior", 80, "Estancia con calidez en Quevedo"),
        ("portada_titulo", "Título principal", 100, "Un lugar para descansar de verdad"),
        ("portada_texto", "Descripción", 300, "Bienvenido al Hotel Edificio Torrico. Disfruta comodidad, atención cercana y una estadía pensada para que te sientas como en casa."),
        ("boton_habitaciones", "Botón de habitaciones", 35, "Conocer habitaciones"),
        ("boton_servicios", "Botón de comodidades", 35, "Ver comodidades"),
    ),
    "Sobre el hotel": (
        ("hotel_titulo", "Título de presentación", 100, "Hospitalidad que se siente cercana"),
        ("hotel_texto", "Presentación", 400, "En Edificio Torrico te recibimos con una atención cercana y espacios cómodos para que disfrutes tu estadía y quieras volver."),
        ("descanso", "Mensaje de descanso", 140, "Espacios cómodos para recargar energías."),
        ("atencion", "Mensaje de atención", 140, "Servicio de calidad, con las tres B: bueno, bonito y barato."),
        ("ubicacion_mensaje", "Mensaje de ubicación", 140, "Tu punto de partida en Quevedo."),
    ),
    "Comodidades incluidas": (
        ("servicios_intro", "Presentación de comodidades", 220, "Disfruta las comodidades incluidas en tu estadía."),
        ("recepcion", "Recepción", 140, "Atención cercana durante tu visita."),
        ("wifi", "Wi-Fi", 140, "Conectividad para trabajar o descansar."),
        ("ducha", "Ducha", 140, "Agua caliente para tus noches frías."),
        ("estacionamiento", "Estacionamiento", 140, "Consulta disponibilidad al reservar."),
    ),
    "Contacto": (
        ("direccion", "Dirección", 140, "Vía a Valencia y Salvador Allende"),
        ("telefono", "Teléfono", 30, "0969917848"),
        ("ubicacion", "Ciudad y provincia", 100, "Quevedo, Los Ríos, Ecuador"),
        ("whatsapp", "Número de WhatsApp", 15, ""),
        ("correo", "Correo electrónico", 120, ""),
        ("horarios", "Horarios", 120, ""),
    ),
}


def contenido_sitio(conn):
    contenido = {campo: inicial for campos in CAMPOS_SITIO.values()
                 for campo, _, _, inicial in campos}
    fila = conn.execute("SELECT contenido FROM sitio_publico WHERE id_sitio = 1").fetchone()
    if fila:
        contenido.update(fila["contenido"])
    return contenido
