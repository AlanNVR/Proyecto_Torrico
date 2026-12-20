-- HOTEL EDIFICIO TORRICO  |  Instalación completa  |  Versión 005
-- PostgreSQL 14+ / Supabase. Ejecutar el archivo entero en una base nueva.
-- La aplicación debe usar DB_SCHEMA=torrico. Crear el primer administrador desde Flask.
-- No contiene cuentas, contraseñas, huéspedes ni operaciones de ejemplo.
-- Los estados de las habitaciones son los iniciales, no una copia de producción.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL TIME ZONE 'America/Guayaquil';
SELECT pg_advisory_xact_lock(778210, 10);

DO $$
BEGIN
    IF EXISTS (SELECT FROM pg_class WHERE relnamespace = to_regnamespace('torrico'))
       OR to_regclass('public.reserva') IS NOT NULL
       OR to_regclass('public.habitacion') IS NOT NULL THEN
        RAISE EXCEPTION 'Instalación cancelada. Utiliza una base nueva sin tablas del hotel.';
    END IF;
END $$;

CREATE SCHEMA IF NOT EXISTS torrico;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;
SET LOCAL search_path = torrico, extensions, pg_temp;

-- ======================================================================
-- 01. Tablas y reglas de integridad
-- ======================================================================

CREATE TABLE habitacion (
    id_habitacion   SERIAL PRIMARY KEY,
    numero          VARCHAR(10) NOT NULL UNIQUE,
    tipo            VARCHAR(20) NOT NULL,
    capacidad       INT NOT NULL,
    tarifa_noche    NUMERIC(8,2) NOT NULL,
    estado          VARCHAR(20) NOT NULL DEFAULT 'disponible',
    ultima_limpieza TIMESTAMP,
    CONSTRAINT habitacion_tipo_chk
        CHECK (tipo IN ('simple','doble','suite')),
    CONSTRAINT habitacion_estado_chk
        CHECK (estado IN ('disponible','ocupada','mantenimiento','limpieza')),
    CONSTRAINT habitacion_capacidad_chk
        CHECK ((tipo IN ('simple','suite') AND capacidad BETWEEN 1 AND 2)
            OR (tipo = 'doble' AND capacidad BETWEEN 2 AND 4)),
    CONSTRAINT habitacion_tarifa_chk
        CHECK (tarifa_noche > 0 AND tarifa_noche <= 9999.99)
);

CREATE TABLE huesped (
    id_huesped     SERIAL PRIMARY KEY,
    cedula         VARCHAR(10) NOT NULL UNIQUE,
    nombres        VARCHAR(80) NOT NULL,
    apellidos      VARCHAR(80) NOT NULL,
    correo         VARCHAR(120),
    telefono       VARCHAR(15) NOT NULL,
    categoria      VARCHAR(15) NOT NULL DEFAULT 'regular'
        CHECK (categoria IN ('regular','frecuente','vip')),
    fecha_registro TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE reserva (
    id_reserva     SERIAL PRIMARY KEY,
    codigo         VARCHAR(12) NOT NULL UNIQUE,
    id_huesped     INT NOT NULL REFERENCES huesped(id_huesped),
    id_habitacion  INT NOT NULL REFERENCES habitacion(id_habitacion),
    fecha_entrada  DATE NOT NULL,
    fecha_salida   DATE NOT NULL,
    estado         VARCHAR(20) NOT NULL DEFAULT 'pendiente',
    num_huespedes  INT NOT NULL DEFAULT 1 CHECK (num_huespedes BETWEEN 1 AND 10),
    total_estimado NUMERIC(10,2),
    fecha_registro TIMESTAMP NOT NULL DEFAULT now(),
    CHECK (fecha_salida > fecha_entrada),
    CONSTRAINT reserva_estado_chk
        CHECK (estado IN ('pendiente','confirmada','cancelada','finalizada')),
    CONSTRAINT reserva_sin_solape
        EXCLUDE USING gist (
            id_habitacion WITH =,
            daterange(fecha_entrada, fecha_salida, '[)') WITH &&
        )
        WHERE (estado IN ('pendiente', 'confirmada')),
    entrada_real TIMESTAMPTZ,
    salida_real TIMESTAMPTZ,
    vence_pendiente TIMESTAMPTZ,
    noches_facturadas INT CHECK (noches_facturadas > 0)
);

CREATE TABLE configuracion (
    clave       VARCHAR(40) PRIMARY KEY,
    valor       NUMERIC(10,2) NOT NULL,
    descripcion VARCHAR(150)
);

CREATE TABLE empleado (
    id_empleado   SERIAL PRIMARY KEY,
    cedula        VARCHAR(10) NOT NULL UNIQUE,
    nombres       VARCHAR(80) NOT NULL,
    apellidos     VARCHAR(80) NOT NULL,
    cargo         VARCHAR(20) NOT NULL
        CHECK (cargo IN ('administrador','recepcionista','limpieza','mantenimiento')),
    telefono      VARCHAR(15),
    fecha_ingreso DATE NOT NULL DEFAULT CURRENT_DATE,
    activo        BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE usuario (
    id_usuario     SERIAL PRIMARY KEY,
    id_empleado    INT NOT NULL UNIQUE REFERENCES empleado(id_empleado),
    nombre_usuario VARCHAR(30) NOT NULL UNIQUE,
    clave_hash     VARCHAR(255) NOT NULL,
    rol            VARCHAR(20) NOT NULL
        CHECK (rol IN ('administrador','recepcionista','personal')),
    activo         BOOLEAN NOT NULL DEFAULT TRUE,
    ultimo_acceso  TIMESTAMP
);

CREATE TABLE tarea_personal (
    id_tarea         SERIAL PRIMARY KEY,
    id_empleado      INT REFERENCES empleado(id_empleado),
    id_habitacion    INT REFERENCES habitacion(id_habitacion),
    tipo             VARCHAR(20) NOT NULL
        CHECK (tipo IN ('limpieza','mantenimiento','recepcion')),
    descripcion      VARCHAR(200),
    fecha_programada DATE NOT NULL DEFAULT CURRENT_DATE,
    estado           VARCHAR(15) NOT NULL DEFAULT 'pendiente'
        CHECK (estado IN ('pendiente','en_proceso','completada')),
    fecha_creacion   TIMESTAMP NOT NULL DEFAULT now(),
    fecha_completada TIMESTAMP,
    prioridad VARCHAR(10) NOT NULL DEFAULT 'normal' CHECK (prioridad IN ('baja','normal','alta')),
    fecha_limite DATE
);

CREATE TABLE servicio (
    id_servicio SERIAL PRIMARY KEY,
    nombre      VARCHAR(60) NOT NULL UNIQUE,
    precio      NUMERIC(8,2) NOT NULL CHECK (precio > 0),
    activo      BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE consumo (
    id_consumo      SERIAL PRIMARY KEY,
    id_reserva      INT NOT NULL REFERENCES reserva(id_reserva),
    id_servicio     INT NOT NULL REFERENCES servicio(id_servicio),
    cantidad        INT NOT NULL CHECK (cantidad > 0),
    precio_unitario NUMERIC(8,2) NOT NULL,
    subtotal        NUMERIC(10,2) NOT NULL,
    fecha           TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE factura (
    id_factura       SERIAL PRIMARY KEY,
    numero           VARCHAR(17) NOT NULL UNIQUE,
    id_reserva       INT REFERENCES reserva(id_reserva),
    id_huesped       INT REFERENCES huesped(id_huesped),
    fecha_emision    TIMESTAMP NOT NULL DEFAULT now(),
    subtotal         NUMERIC(10,2) NOT NULL DEFAULT 0,
    descuento        NUMERIC(10,2) NOT NULL DEFAULT 0,
    iva              NUMERIC(10,2) NOT NULL DEFAULT 0,
    total            NUMERIC(10,2) NOT NULL DEFAULT 0,
    estado           VARCHAR(10) NOT NULL DEFAULT 'emitida'
        CHECK (estado IN ('emitida','pagada','anulada')),
    motivo_anulacion VARCHAR(200),
    destinatario VARCHAR(180),
    identificacion_destinatario VARCHAR(20),
    solicitud_emision UUID,
    datos_emision JSONB,
    CONSTRAINT factura_origen_chk CHECK (
        (id_reserva IS NOT NULL AND id_huesped IS NOT NULL) OR
        (id_reserva IS NULL AND solicitud_emision IS NOT NULL AND
         destinatario IS NOT NULL AND identificacion_destinatario IS NOT NULL)
    )
);

CREATE TABLE detalle_factura (
    id_detalle      SERIAL PRIMARY KEY,
    id_factura      INT NOT NULL REFERENCES factura(id_factura) ON DELETE CASCADE,
    descripcion     VARCHAR(120) NOT NULL,
    cantidad        INT NOT NULL CHECK (cantidad > 0),
    precio_unitario NUMERIC(8,2) NOT NULL,
    subtotal        NUMERIC(10,2) NOT NULL,
    descuento_pct NUMERIC(5,2) CHECK (descuento_pct BETWEEN 0 AND 100),
    iva_pct NUMERIC(5,2) CHECK (iva_pct BETWEEN 0 AND 100)
);

CREATE TABLE pago (
    id_pago    SERIAL PRIMARY KEY,
    id_factura INT NOT NULL REFERENCES factura(id_factura),
    monto      NUMERIC(10,2) NOT NULL CHECK (monto > 0),
    metodo     VARCHAR(15) NOT NULL
        CHECK (metodo IN ('efectivo','tarjeta','transferencia')),
    fecha_pago TIMESTAMP NOT NULL DEFAULT now(),
    solicitud UUID DEFAULT NULLIF(current_setting('torrico.solicitud_pago', TRUE), '')::UUID
);

CREATE TABLE historial_estado_habitacion (
    id_historial    SERIAL PRIMARY KEY,
    id_habitacion   INT REFERENCES habitacion(id_habitacion) ON DELETE SET NULL,
    estado_anterior VARCHAR(20) NOT NULL,
    estado_nuevo    VARCHAR(20) NOT NULL,
    usuario         VARCHAR(60) NOT NULL,
    fecha_cambio    TIMESTAMP NOT NULL DEFAULT now(),
    numero_habitacion VARCHAR(10)
);

CREATE TABLE auditoria (
    id_auditoria     SERIAL PRIMARY KEY,
    tabla            VARCHAR(40) NOT NULL,
    operacion        VARCHAR(10) NOT NULL,
    id_registro      INT,
    datos_anteriores JSONB,
    datos_nuevos     JSONB,
    usuario          VARCHAR(60) NOT NULL,
    fecha            TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE sitio_publico (
    id_sitio SMALLINT PRIMARY KEY CHECK (id_sitio = 1),
    contenido JSONB NOT NULL CHECK (jsonb_typeof(contenido) = 'object'),
    actualizado_por VARCHAR(60) NOT NULL,
    actualizado_en TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE migracion_sistema (
    version INT PRIMARY KEY, instalada TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE sitio_imagen (
    clave text PRIMARY KEY CHECK (clave IN ('portada','simple','doble','suite')),
    datos bytea NOT NULL CHECK (octet_length(datos) BETWEEN 1 AND 5242880),
    mime text NOT NULL CHECK (mime IN ('image/jpeg','image/png','image/webp')),
    actualizado_en timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE solicitud_reserva (
    id_solicitud SERIAL PRIMARY KEY,
    nombre VARCHAR(120) NOT NULL,
    telefono VARCHAR(15) NOT NULL,
    entrada DATE NOT NULL, salida DATE NOT NULL CHECK (salida > entrada),
    personas INT NOT NULL CHECK (personas BETWEEN 1 AND 4),
    tipo VARCHAR(20) NOT NULL CHECK (tipo IN ('simple','doble','suite')),
    estado VARCHAR(20) NOT NULL DEFAULT 'pendiente' CHECK (estado IN ('pendiente','atendida','descartada')),
    creada TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE alquiler_mensual (
    id_alquiler SERIAL PRIMARY KEY,
    id_habitacion INT NOT NULL REFERENCES habitacion(id_habitacion),
    id_huesped INT NOT NULL REFERENCES huesped(id_huesped),
    entrada DATE NOT NULL, salida DATE NOT NULL CHECK (salida > entrada),
    tarifa NUMERIC(10,2) NOT NULL CHECK (tarifa > 0),
    activo BOOLEAN NOT NULL DEFAULT true,
    creado TIMESTAMPTZ NOT NULL DEFAULT now(),
    EXCLUDE USING gist (id_habitacion WITH =, daterange(entrada, salida, '[)') WITH &&) WHERE (activo)
);

CREATE TABLE cobro_alquiler (
    id_cobro SERIAL PRIMARY KEY,
    id_alquiler INT NOT NULL REFERENCES alquiler_mensual(id_alquiler),
    periodo DATE NOT NULL,
    monto NUMERIC(10,2) NOT NULL CHECK (monto > 0),
    metodo VARCHAR(20) NOT NULL CHECK (metodo IN ('efectivo','tarjeta','transferencia')),
    fecha TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(id_alquiler, periodo)
);

-- ======================================================================
-- 02. Índices y acceso a las tablas
-- ======================================================================

CREATE UNIQUE INDEX factura_reserva_vigente_uk
    ON factura(id_reserva) WHERE estado <> 'anulada';
CREATE INDEX reserva_fechas_idx  ON reserva(fecha_entrada, fecha_salida);
CREATE INDEX consumo_reserva_idx ON consumo(id_reserva);
CREATE INDEX pago_factura_idx    ON pago(id_factura);
CREATE INDEX tarea_estado_idx ON tarea_personal(estado, fecha_programada);
CREATE UNIQUE INDEX pago_solicitud_uk ON pago(solicitud) WHERE solicitud IS NOT NULL;
CREATE UNIQUE INDEX factura_solicitud_emision_uk ON factura(solicitud_emision);

-- Flask se conecta con el rol propietario. No se concede acceso público por la API.
ALTER TABLE habitacion ENABLE ROW LEVEL SECURITY;
ALTER TABLE huesped ENABLE ROW LEVEL SECURITY;
ALTER TABLE reserva ENABLE ROW LEVEL SECURITY;
ALTER TABLE configuracion ENABLE ROW LEVEL SECURITY;
ALTER TABLE empleado ENABLE ROW LEVEL SECURITY;
ALTER TABLE usuario ENABLE ROW LEVEL SECURITY;
ALTER TABLE tarea_personal ENABLE ROW LEVEL SECURITY;
ALTER TABLE servicio ENABLE ROW LEVEL SECURITY;
ALTER TABLE consumo ENABLE ROW LEVEL SECURITY;
ALTER TABLE factura ENABLE ROW LEVEL SECURITY;
ALTER TABLE detalle_factura ENABLE ROW LEVEL SECURITY;
ALTER TABLE pago ENABLE ROW LEVEL SECURITY;
ALTER TABLE historial_estado_habitacion ENABLE ROW LEVEL SECURITY;
ALTER TABLE auditoria ENABLE ROW LEVEL SECURITY;
ALTER TABLE sitio_publico ENABLE ROW LEVEL SECURITY;
ALTER TABLE migracion_sistema ENABLE ROW LEVEL SECURITY;
ALTER TABLE sitio_imagen ENABLE ROW LEVEL SECURITY;
ALTER TABLE solicitud_reserva ENABLE ROW LEVEL SECURITY;
ALTER TABLE alquiler_mensual ENABLE ROW LEVEL SECURITY;
ALTER TABLE cobro_alquiler ENABLE ROW LEVEL SECURITY;

-- ======================================================================
-- 03. Parámetros iniciales, contacto e inventario
-- ======================================================================

INSERT INTO configuracion (clave, valor, descripcion) VALUES
 ('iva_porcentaje',         0.00, 'IVA predeterminado de facturación interna'),
 ('descuento_frecuente',    5.00, 'Descuento (%) para huéspedes frecuentes'),
 ('descuento_vip',         10.00, 'Descuento (%) para huéspedes VIP'),
 ('umbral_frecuente',       3.00, 'Reservas finalizadas para ser huésped frecuente'),
 ('umbral_vip',             5.00, 'Reservas finalizadas para ser huésped VIP'),
 ('max_noches',            30.00, 'Estadía máxima permitida por reserva'),
 ('recargo_persona',       5.00, 'Recargo por huésped adicional y noche'),
 ('horas_reserva_pendiente', 24, 'Vigencia de reservas pendientes en horas'),
 ('inventario_real_instalado', 1, 'Inventario inicial cargado'),
 ('whatsapp_inicial_configurado', 1, 'Contacto inicial configurado');

INSERT INTO sitio_publico (id_sitio, contenido, actualizado_por)
VALUES (1, jsonb_build_object('whatsapp', '593991496659'), 'configuracion');

INSERT INTO habitacion (numero, tipo, capacidad, tarifa_noche, estado) VALUES
    ('1',   'suite',  2, 20, 'ocupada'),
    ('2',   'simple', 2, 20, 'disponible'),
    ('3',   'simple', 2, 20, 'ocupada'),
    ('4',   'simple', 2, 20, 'ocupada'),
    ('5',   'simple', 2, 20, 'mantenimiento'),
    ('6',   'suite',  2, 20, 'ocupada'),
    ('7',   'suite',  2, 20, 'ocupada'),
    ('8',   'simple', 2, 20, 'disponible'),
    ('9',   'simple', 2, 20, 'disponible'),
    ('10',  'simple', 2, 20, 'ocupada'),
    ('11',  'simple', 2, 20, 'disponible'),
    ('12',  'simple', 2, 20, 'disponible'),
    ('13',  'simple', 2, 20, 'ocupada'),
    ('14',  'simple', 2, 20, 'disponible'),
    ('15',  'simple', 2, 20, 'disponible'),
    ('16',  'doble',  4, 20, 'disponible'),
    ('17',  'suite',  2, 20, 'disponible'),
    ('101', 'simple', 2, 20, 'ocupada'),
    ('102', 'simple', 2, 20, 'disponible'),
    ('103', 'simple', 2, 20, 'ocupada'),
    ('104', 'suite',  2, 20, 'disponible');

-- ======================================================================
-- 04. Funciones de consulta, cálculo y validación
-- ======================================================================

CREATE FUNCTION fn_validar_cedula(p_cedula VARCHAR)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_prov   INT;
    v_tercer INT;
    v_suma   INT := 0;
    v_dig    INT;
    v_coef   INT;
    v_verif  INT;
    i        INT;
BEGIN
    IF p_cedula IS NULL OR p_cedula !~ '^[0-9]{10}$' THEN
        RETURN FALSE;
    END IF;

    v_prov := substring(p_cedula, 1, 2)::INT;
    IF NOT ((v_prov BETWEEN 1 AND 24) OR v_prov = 30) THEN
        RETURN FALSE;
    END IF;

    v_tercer := substring(p_cedula, 3, 1)::INT;
    IF v_tercer >= 6 THEN
        RETURN FALSE;
    END IF;

    FOR i IN 1..9 LOOP
        v_dig := substring(p_cedula, i, 1)::INT;
        v_coef := CASE WHEN i % 2 = 1 THEN 2 ELSE 1 END;
        v_dig := v_dig * v_coef;
        IF v_dig >= 10 THEN
            v_dig := v_dig - 9;
        END IF;
        v_suma := v_suma + v_dig;
    END LOOP;

    v_verif := (10 - (v_suma % 10)) % 10;
    RETURN v_verif = substring(p_cedula, 10, 1)::INT;
END;
$$;

CREATE FUNCTION fn_total_reserva(p_id_reserva INT)
RETURNS NUMERIC(10,2) LANGUAGE plpgsql STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    total NUMERIC(10,2);
BEGIN
    SELECT COALESCE(r.total_estimado, (r.fecha_salida - r.fecha_entrada)
            * fn_tarifa_por_ocupacion(h.tipo, h.tarifa_noche, r.num_huespedes))
    INTO total FROM reserva r JOIN habitacion h USING (id_habitacion)
    WHERE r.id_reserva = p_id_reserva;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva con ID %.', p_id_reserva;
    END IF;
    RETURN total;
END;
$$;

CREATE FUNCTION fn_habitacion_disponible(p_id_habitacion INT, p_entrada DATE, p_salida DATE)
RETURNS BOOLEAN LANGUAGE SQL STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
 SELECT p_salida > p_entrada AND EXISTS (
   SELECT 1 FROM habitacion h WHERE h.id_habitacion = p_id_habitacion AND h.estado = 'disponible'
 ) AND NOT EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion = p_id_habitacion
     AND (r.estado='confirmada' OR (r.estado='pendiente' AND (r.vence_pendiente IS NULL OR r.vence_pendiente > now() OR CURRENT_DATE < r.fecha_salida
       OR EXISTS (SELECT 1 FROM factura f WHERE f.id_reserva=r.id_reserva AND f.estado<>'anulada'))))
     AND r.fecha_entrada < p_salida AND (r.fecha_salida > p_entrada
       OR (r.estado='confirmada' AND r.entrada_real IS NOT NULL AND r.fecha_salida <= CURRENT_DATE)))
 AND NOT EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion = p_id_habitacion AND a.activo
     AND a.entrada < p_salida AND a.salida > p_entrada)
 AND NOT EXISTS (SELECT 1 FROM tarea_personal t WHERE t.id_habitacion = p_id_habitacion
     AND t.tipo = 'limpieza' AND t.estado <> 'completada' AND p_entrada <= CURRENT_DATE);
$$;

CREATE FUNCTION fn_habitaciones_disponibles(p_entrada DATE, p_salida DATE, p_capacidad INT DEFAULT 1)
RETURNS TABLE (id_habitacion INT, numero VARCHAR(10), tipo VARCHAR(20), capacidad INT,
               tarifa_noche NUMERIC(8,2), noches INT, costo_estadia NUMERIC(10,2))
LANGUAGE plpgsql STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF p_salida <= p_entrada THEN
        RAISE EXCEPTION 'La fecha de salida debe ser posterior a la de entrada.';
    END IF;
    RETURN QUERY
    SELECT h.id_habitacion, h.numero::VARCHAR(10), h.tipo::VARCHAR(20), h.capacidad, precio.tarifa,
           p_salida - p_entrada, (p_salida - p_entrada) * precio.tarifa
    FROM habitacion h
    CROSS JOIN LATERAL (SELECT fn_tarifa_por_ocupacion(h.tipo, h.tarifa_noche, p_capacidad) AS tarifa) precio
    WHERE p_capacidad BETWEEN fn_minimo_huespedes(h.tipo) AND h.capacidad
      AND fn_habitacion_disponible(h.id_habitacion, p_entrada, p_salida)
    ORDER BY precio.tarifa, h.numero;
END;
$$;

CREATE FUNCTION fn_total_consumos(p_id_reserva INT)
RETURNS NUMERIC(10,2)
LANGUAGE sql
STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
    SELECT COALESCE(SUM(subtotal), 0.00)::NUMERIC(10,2)
      FROM consumo
     WHERE id_reserva = p_id_reserva;
$$;

CREATE FUNCTION fn_porcentaje_descuento(p_id_huesped INT)
RETURNS NUMERIC(5,2)
LANGUAGE plpgsql
STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_categoria VARCHAR(15);
    v_desc      NUMERIC(5,2) := 0.00;
BEGIN
    SELECT categoria INTO v_categoria
      FROM huesped
     WHERE id_huesped = p_id_huesped;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el huésped con ID %.', p_id_huesped;
    END IF;

    IF v_categoria = 'vip' THEN
        SELECT COALESCE(valor, 10.00) INTO v_desc
          FROM configuracion WHERE clave = 'descuento_vip';
    ELSIF v_categoria = 'frecuente' THEN
        SELECT COALESCE(valor, 5.00) INTO v_desc
          FROM configuracion WHERE clave = 'descuento_frecuente';
    ELSE
        v_desc := 0.00;
    END IF;

    RETURN COALESCE(v_desc, 0.00);
END;
$$;

CREATE FUNCTION fn_calcular_iva(p_monto NUMERIC)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql
STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_iva_pct NUMERIC(5,2);
BEGIN
    IF p_monto < 0 THEN
        RAISE EXCEPTION 'El monto base para calcular IVA no puede ser negativo.';
    END IF;

    SELECT COALESCE(valor, 15.00) INTO v_iva_pct
      FROM configuracion
     WHERE clave = 'iva_porcentaje';

    RETURN ROUND(p_monto * (COALESCE(v_iva_pct, 15.00) / 100.0), 2);
END;
$$;

CREATE FUNCTION fn_tasa_ocupacion(p_inicio DATE, p_fin DATE)
RETURNS NUMERIC(5,2)
LANGUAGE plpgsql
STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_dias           INT;
    v_hab_operativas INT;
    v_noches_disp    INT;
    v_noches_ocup    INT;
BEGIN
    IF p_fin < p_inicio THEN
        RAISE EXCEPTION 'La fecha fin (%) debe ser mayor o igual a la fecha inicio (%).', p_fin, p_inicio;
    END IF;

    v_dias := (p_fin - p_inicio) + 1;

    SELECT COUNT(*) INTO v_hab_operativas
      FROM habitacion
     WHERE estado <> 'mantenimiento';

    v_noches_disp := v_dias * v_hab_operativas;
    IF v_noches_disp = 0 THEN
        RETURN 0.00;
    END IF;

    SELECT COALESCE(SUM(
        GREATEST(0, LEAST(r.fecha_salida, p_fin + 1) - GREATEST(r.fecha_entrada, p_inicio))
    ), 0)
      INTO v_noches_ocup
      FROM reserva r
     WHERE r.estado IN ('confirmada', 'finalizada')
       AND r.fecha_entrada <= p_fin
       AND r.fecha_salida > p_inicio;

    RETURN ROUND((v_noches_ocup::NUMERIC / v_noches_disp) * 100.0, 2);
END;
$$;

CREATE FUNCTION fn_generar_codigo_reserva()
RETURNS VARCHAR(12) LANGUAGE plpgsql VOLATILE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    siguiente TEXT;
BEGIN
    PERFORM pg_advisory_xact_lock(778210, 3);
    SELECT (COALESCE(MAX(substring(codigo FROM 'RES-([0-9]+)')::INT), 0) + 1)::TEXT
      INTO siguiente FROM reserva WHERE codigo ~ '^RES-[0-9]+$';
    RETURN 'RES-' || lpad(siguiente, GREATEST(4, length(siguiente)), '0');
END;
$$;

CREATE FUNCTION fn_saldo_factura(p_id_factura INT)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql
STABLE
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_total   NUMERIC(10,2);
    v_estado  VARCHAR(10);
    v_pagado  NUMERIC(10,2);
BEGIN
    SELECT total, estado INTO v_total, v_estado
      FROM factura
     WHERE id_factura = p_id_factura;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la factura con ID %.', p_id_factura;
    END IF;

    IF v_estado = 'anulada' THEN
        RETURN 0.00;
    END IF;

    SELECT COALESCE(SUM(monto), 0.00) INTO v_pagado
      FROM pago
     WHERE id_factura = p_id_factura;

    RETURN GREATEST(0.00, ROUND(v_total - v_pagado, 2));
END;
$$;

CREATE FUNCTION fn_minimo_huespedes(p_tipo TEXT)
RETURNS INT LANGUAGE SQL IMMUTABLE STRICT
SET search_path = torrico, extensions, pg_temp
AS $$
    SELECT CASE WHEN p_tipo = 'doble' THEN 2 ELSE 1 END;
$$;

CREATE FUNCTION fn_tarifa_por_ocupacion(p_tipo TEXT, p_base NUMERIC, p_personas INT)
RETURNS NUMERIC LANGUAGE SQL STABLE STRICT
SET search_path = torrico, extensions, pg_temp
AS $$
    SELECT p_base + COALESCE((SELECT valor FROM configuracion WHERE clave = 'recargo_persona'), 5)
        * GREATEST(0, p_personas - CASE WHEN p_tipo = 'doble' THEN 2 ELSE 1 END);
$$;

CREATE FUNCTION fn_expirar_reservas() RETURNS INT LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE cantidad int;
BEGIN
    UPDATE reserva r SET estado='cancelada'
    WHERE r.estado='pendiente' AND r.vence_pendiente <= now() AND CURRENT_DATE >= r.fecha_salida
      AND NOT EXISTS (SELECT 1 FROM factura f WHERE f.id_reserva=r.id_reserva AND f.estado <> 'anulada');
    GET DIAGNOSTICS cantidad = ROW_COUNT;
    RETURN cantidad;
END $$;

-- ======================================================================
-- 05. Funciones de los disparadores
-- ======================================================================

CREATE FUNCTION fn_trg_huesped_validar_cedula()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF NOT fn_validar_cedula(NEW.cedula) THEN
        RAISE EXCEPTION 'La cédula % no es válida según el algoritmo módulo 10.', NEW.cedula;
    END IF;

    IF NEW.correo IS NOT NULL THEN
        NEW.correo := lower(btrim(NEW.correo));
    END IF;

    NEW.nombres   := btrim(NEW.nombres);
    NEW.apellidos := btrim(NEW.apellidos);
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_reserva_validar_reglas()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_capacidad  INT;
    v_estado_hab VARCHAR(20);
    v_max_noches INT;
    v_noches     INT;
BEGIN
    IF NEW.fecha_entrada < CURRENT_DATE THEN
        RAISE EXCEPTION 'No se puede registrar una reserva con fecha de entrada en el pasado (%).', NEW.fecha_entrada;
    END IF;

    SELECT COALESCE(valor::INT, 30) INTO v_max_noches
      FROM configuracion
     WHERE clave = 'max_noches';

    v_noches := NEW.fecha_salida - NEW.fecha_entrada;
    IF v_noches > COALESCE(v_max_noches, 30) THEN
        RAISE EXCEPTION 'La estadía de % noches excede el máximo permitido (% noches).', v_noches, COALESCE(v_max_noches, 30);
    END IF;

    SELECT capacidad, estado INTO v_capacidad, v_estado_hab
      FROM habitacion
     WHERE id_habitacion = NEW.id_habitacion;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La habitación con ID % no existe.', NEW.id_habitacion;
    END IF;

    IF v_estado_hab = 'mantenimiento' THEN
        RAISE EXCEPTION 'La habitación % se encuentra en mantenimiento y no admite reservas.', NEW.id_habitacion;
    END IF;

    IF NEW.num_huespedes > v_capacidad THEN
        RAISE EXCEPTION 'El número de huéspedes (%) supera la capacidad de la habitación (%).', NEW.num_huespedes, v_capacidad;
    END IF;

    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_reserva_completar_datos()
RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    hab habitacion%ROWTYPE;
    minimo INT;
    mismos_datos BOOLEAN := FALSE;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        mismos_datos := (NEW.id_habitacion, NEW.fecha_entrada, NEW.fecha_salida, NEW.num_huespedes)
            IS NOT DISTINCT FROM (OLD.id_habitacion, OLD.fecha_entrada, OLD.fecha_salida, OLD.num_huespedes);
        IF mismos_datos AND (NEW.estado = OLD.estado OR NEW.estado NOT IN ('pendiente', 'confirmada')) THEN
            RETURN NEW;
        END IF;
    END IF;
    IF TG_OP = 'INSERT' AND (NEW.codigo IS NULL OR btrim(NEW.codigo) = '') THEN
        NEW.codigo := fn_generar_codigo_reserva();
    END IF;

    SELECT * INTO STRICT hab FROM habitacion WHERE id_habitacion = NEW.id_habitacion FOR SHARE;
    minimo := fn_minimo_huespedes(hab.tipo);
    IF NEW.num_huespedes NOT BETWEEN minimo AND hab.capacidad THEN
        RAISE EXCEPTION 'Esta habitación admite entre % y % huéspedes.', minimo, hab.capacidad;
    END IF;
    IF NEW.estado IN ('pendiente', 'confirmada') AND hab.estado <> 'disponible' THEN
        RAISE EXCEPTION 'La habitación % está en estado % y no admite reservas.', hab.numero, hab.estado;
    END IF;

    IF NOT mismos_datos THEN
        NEW.total_estimado := (NEW.fecha_salida - NEW.fecha_entrada)
            * fn_tarifa_por_ocupacion(hab.tipo, hab.tarifa_noche, NEW.num_huespedes);
    END IF;
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_habitacion_historial_estado()
RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF OLD.estado IS DISTINCT FROM NEW.estado THEN
        INSERT INTO historial_estado_habitacion
            (id_habitacion, numero_habitacion, estado_anterior, estado_nuevo, usuario)
        VALUES (NEW.id_habitacion, NEW.numero, OLD.estado, NEW.estado,
                COALESCE(NULLIF(current_setting('torrico.usuario', TRUE), ''), current_user));
    END IF;
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_reserva_finalizada_limpieza()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF NEW.estado = 'finalizada' AND OLD.estado <> 'finalizada' THEN
        INSERT INTO tarea_personal (
            id_empleado, id_habitacion, tipo, descripcion, fecha_programada, estado
        ) VALUES (
            NULL,
            NEW.id_habitacion,
            'limpieza',
            'Limpieza automática tras salida de reserva ' || NEW.codigo,
            CURRENT_DATE,
            'pendiente'
        );
    END IF;
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_reserva_proteger_cerradas()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF OLD.estado IN ('cancelada', 'finalizada') THEN
        RAISE EXCEPTION 'No se puede % la reserva % porque su estado es %.',
            CASE WHEN TG_OP = 'DELETE' THEN 'eliminar' ELSE 'modificar' END,
            OLD.codigo, OLD.estado;
    END IF;

    IF TG_OP = 'DELETE' THEN
        IF EXISTS (
            SELECT 1 FROM factura
             WHERE id_reserva = OLD.id_reserva
               AND estado <> 'anulada'
        ) THEN
            RAISE EXCEPTION 'No se puede eliminar la reserva % porque tiene una factura vigente.', OLD.codigo;
        END IF;
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_auditoria_huesped()
RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    actor VARCHAR(60) := COALESCE(NULLIF(current_setting('torrico.usuario', TRUE), ''), current_user);
BEGIN
    IF TG_OP = 'DELETE' THEN
        INSERT INTO auditoria (tabla, operacion, id_registro, datos_anteriores, usuario)
        VALUES ('huesped', TG_OP, OLD.id_huesped, to_jsonb(OLD), actor);
        RETURN OLD;
    END IF;
    INSERT INTO auditoria (tabla, operacion, id_registro, datos_anteriores, datos_nuevos, usuario)
    VALUES ('huesped', TG_OP, NEW.id_huesped,
            CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) END, to_jsonb(NEW), actor);
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_consumo_completar()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_precio     NUMERIC(8,2);
    v_activo     BOOLEAN;
    v_est_res    VARCHAR(20);
BEGIN
    SELECT estado INTO v_est_res
      FROM reserva
     WHERE id_reserva = NEW.id_reserva;

    IF NOT FOUND OR v_est_res <> 'confirmada' THEN
        RAISE EXCEPTION 'Solo se permiten consumos en reservas con estado confirmada.';
    END IF;

    SELECT precio, activo INTO v_precio, v_activo
      FROM servicio
     WHERE id_servicio = NEW.id_servicio;

    IF NOT FOUND OR NOT v_activo THEN
        RAISE EXCEPTION 'El servicio con ID % no existe o está inactivo.', NEW.id_servicio;
    END IF;

    NEW.precio_unitario := v_precio;
    NEW.subtotal        := ROUND(v_precio * NEW.cantidad, 2);
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_pago_actualizar_factura()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_total        NUMERIC(10,2);
    v_estado       VARCHAR(10);
    v_total_pagado NUMERIC(10,2);
BEGIN
    SELECT total, estado INTO v_total, v_estado
      FROM factura
     WHERE id_factura = NEW.id_factura;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la factura con ID %.', NEW.id_factura;
    END IF;

    IF v_estado = 'anulada' THEN
        RAISE EXCEPTION 'No se pueden registrar pagos sobre una factura anulada.';
    END IF;

    SELECT COALESCE(SUM(monto), 0.00) INTO v_total_pagado
      FROM pago
     WHERE id_factura = NEW.id_factura;

    IF v_total_pagado > v_total THEN
        RAISE EXCEPTION 'El pago de % excede el saldo pendiente de la factura (total: %, acumulado: %).',
            NEW.monto, v_total, v_total_pagado;
    END IF;

    IF v_total_pagado >= v_total THEN
        UPDATE factura
           SET estado = 'pagada'
         WHERE id_factura = NEW.id_factura;
    END IF;

    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_tarea_completada()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF NEW.estado = 'completada' AND OLD.estado <> 'completada' THEN
        NEW.fecha_completada := COALESCE(NEW.fecha_completada, now());

        IF NEW.tipo = 'limpieza' AND NEW.id_habitacion IS NOT NULL THEN
            UPDATE habitacion
               SET ultima_limpieza = NEW.fecha_completada
             WHERE id_habitacion = NEW.id_habitacion;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE FUNCTION fn_trg_precio_hospedaje()
RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE noches_reales INT;
BEGIN
    SELECT r.noches_facturadas INTO noches_reales
    FROM factura f JOIN reserva r USING (id_reserva)
    WHERE f.id_factura=NEW.id_factura;
    NEW.cantidad := COALESCE(noches_reales, NEW.cantidad);
    NEW.precio_unitario := ROUND(NEW.subtotal / NEW.cantidad,2);
    RETURN NEW;
END $$;

CREATE FUNCTION fn_guardar_alquiler() RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    PERFORM 1 FROM habitacion WHERE id_habitacion = NEW.id_habitacion FOR UPDATE;
    IF NEW.activo AND EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion = NEW.id_habitacion
      AND r.estado IN ('pendiente','confirmada') AND r.fecha_entrada < NEW.salida AND r.fecha_salida > NEW.entrada) THEN
        RAISE EXCEPTION 'Existe una reserva diaria durante el periodo seleccionado.';
    END IF;
    IF NEW.activo AND EXISTS (SELECT 1 FROM habitacion WHERE id_habitacion = NEW.id_habitacion AND estado IN ('mantenimiento','limpieza')) THEN
        RAISE EXCEPTION 'La habitación está en mantenimiento o limpieza.';
    END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION fn_guardar_reserva_operativa() RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE tarifa_acordada NUMERIC;
BEGIN
    PERFORM 1 FROM habitacion WHERE id_habitacion = NEW.id_habitacion FOR UPDATE;
    IF TG_OP = 'INSERT' AND NEW.estado = 'pendiente' THEN
        NEW.vence_pendiente := (NEW.fecha_entrada::timestamp AT TIME ZONE 'America/Guayaquil') + make_interval(hours => COALESCE((SELECT valor::int FROM configuracion WHERE clave='horas_reserva_pendiente'),24));
    END IF;
    IF TG_OP = 'INSERT' AND NEW.estado IN ('cancelada','finalizada') THEN
        RAISE EXCEPTION 'Una nueva reserva debe estar pendiente o confirmada.';
    END IF;
    IF NEW.estado IN ('pendiente','confirmada') THEN
        IF NEW.fecha_salida - NEW.fecha_entrada > 30 THEN
            RAISE EXCEPTION 'Una reserva diaria admite hasta 30 noches.';
        END IF;
        IF EXISTS (SELECT 1 FROM alquiler_mensual a WHERE a.id_habitacion = NEW.id_habitacion AND a.activo
            AND a.entrada < NEW.fecha_salida AND a.salida > NEW.fecha_entrada) THEN
            RAISE EXCEPTION 'La habitación tiene un alquiler mensual en esas fechas.';
        END IF;
        IF NEW.fecha_entrada <= CURRENT_DATE AND EXISTS (SELECT 1 FROM tarea_personal t
            WHERE t.id_habitacion = NEW.id_habitacion AND t.tipo = 'limpieza' AND t.estado <> 'completada') THEN
            RAISE EXCEPTION 'La habitación está pendiente de limpieza.';
        END IF;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF NEW.entrada_real IS DISTINCT FROM OLD.entrada_real THEN
            IF OLD.estado NOT IN ('pendiente','confirmada') OR OLD.entrada_real IS NOT NULL OR NEW.entrada_real IS NULL OR NEW.estado <> 'confirmada'
               OR CURRENT_DATE < NEW.fecha_entrada OR CURRENT_DATE >= NEW.fecha_salida THEN
                RAISE EXCEPTION 'La llegada solo se registra una vez durante el período reservado.';
            END IF;
            IF EXISTS (SELECT 1 FROM reserva r WHERE r.id_habitacion=NEW.id_habitacion
                       AND r.id_reserva<>NEW.id_reserva AND r.estado='confirmada' AND r.entrada_real IS NOT NULL) THEN
                RAISE EXCEPTION 'La habitación todavía tiene un huésped alojado.';
            END IF;
        END IF;
        IF NEW.estado IS DISTINCT FROM OLD.estado THEN
            IF NEW.estado = 'cancelada' AND (OLD.entrada_real IS NOT NULL OR EXISTS (
                SELECT 1 FROM factura WHERE id_reserva = OLD.id_reserva AND estado <> 'anulada')) THEN
                RAISE EXCEPTION 'No se puede cancelar una reserva iniciada o con factura vigente.';
            ELSIF NEW.estado = 'confirmada' AND OLD.estado <> 'pendiente' THEN
                RAISE EXCEPTION 'Solo se pueden confirmar reservas pendientes.';
            ELSIF NEW.estado = 'finalizada' THEN
                IF OLD.estado <> 'confirmada' OR OLD.entrada_real IS NULL THEN
                    RAISE EXCEPTION 'Registra el check-in antes de finalizar la estadía.';
                END IF;
                NEW.salida_real := now();
                NEW.noches_facturadas := GREATEST(1,
                    (NEW.salida_real AT TIME ZONE 'America/Guayaquil')::date -
                    (OLD.entrada_real AT TIME ZONE 'America/Guayaquil')::date);
                SELECT COALESCE(OLD.total_estimado / NULLIF(OLD.fecha_salida - OLD.fecha_entrada,0),
                    fn_tarifa_por_ocupacion(h.tipo,h.tarifa_noche,OLD.num_huespedes))
                INTO STRICT tarifa_acordada FROM habitacion h WHERE h.id_habitacion=OLD.id_habitacion;
                NEW.total_estimado := ROUND(tarifa_acordada * NEW.noches_facturadas,2);
            ELSIF NEW.estado = 'pendiente' THEN
                RAISE EXCEPTION 'No se puede revertir una reserva al estado pendiente.';
            END IF;
        END IF;
        IF OLD.entrada_real IS NOT NULL AND (NEW.fecha_entrada, NEW.fecha_salida, NEW.id_habitacion, NEW.num_huespedes)
            IS DISTINCT FROM (OLD.fecha_entrada, OLD.fecha_salida, OLD.id_habitacion, OLD.num_huespedes) THEN
            RAISE EXCEPTION 'La estadía ya inició. Los cambios requieren una operación específica.';
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION fn_bloquear_limpieza() RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF OLD.estado <> 'finalizada' AND NEW.estado = 'finalizada' THEN
        UPDATE habitacion SET estado='limpieza' WHERE id_habitacion=NEW.id_habitacion AND estado <> 'mantenimiento';
    END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION fn_liberar_habitacion_tarea() RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF NEW.estado='completada' AND OLD.estado<>'completada' AND NEW.id_habitacion IS NOT NULL
      AND NEW.tipo IN ('limpieza','mantenimiento')
      AND NOT EXISTS (SELECT 1 FROM tarea_personal WHERE id_habitacion=NEW.id_habitacion
                      AND tipo=NEW.tipo AND estado<>'completada') THEN
        UPDATE habitacion SET estado='disponible'
        WHERE id_habitacion=NEW.id_habitacion AND estado=NEW.tipo;
    END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION fn_proteger_habitacion_operativa() RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF NEW.estado='disponible' AND OLD.estado IN ('limpieza','mantenimiento')
       AND EXISTS (SELECT 1 FROM tarea_personal WHERE id_habitacion=NEW.id_habitacion AND tipo=OLD.estado
                   AND estado<>'completada') THEN
        RAISE EXCEPTION 'Completa la tarea abierta antes de liberar esta habitación.';
    END IF;
    IF (NEW.tipo,NEW.capacidad) IS DISTINCT FROM (OLD.tipo,OLD.capacidad) AND EXISTS (
        SELECT 1 FROM reserva r WHERE r.id_habitacion=NEW.id_habitacion AND r.estado IN ('pendiente','confirmada')
        AND r.num_huespedes NOT BETWEEN CASE WHEN NEW.tipo='doble' THEN 2 ELSE 1 END AND NEW.capacidad
    ) THEN
        RAISE EXCEPTION 'La capacidad es incompatible con una reserva vigente.';
    END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION fn_auditoria_operativa() RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE anterior jsonb; nuevo jsonb; registro int;
BEGIN
    IF TG_OP <> 'INSERT' THEN anterior := to_jsonb(OLD) - 'clave_hash'; END IF;
    IF TG_OP <> 'DELETE' THEN nuevo := to_jsonb(NEW) - 'clave_hash'; END IF;
    IF TG_TABLE_NAME='usuario' AND TG_OP='UPDATE' THEN
        IF to_jsonb(OLD)->>'clave_hash' IS DISTINCT FROM to_jsonb(NEW)->>'clave_hash' THEN
            nuevo := nuevo || jsonb_build_object('clave_modificada', true);
        END IF;
    END IF;
    registro := COALESCE((nuevo->>TG_ARGV[0])::int, (anterior->>TG_ARGV[0])::int);
    IF anterior IS DISTINCT FROM nuevo THEN
        INSERT INTO auditoria(tabla,operacion,id_registro,datos_anteriores,datos_nuevos,usuario)
        VALUES (TG_TABLE_NAME,TG_OP,registro,anterior,nuevo,COALESCE(NULLIF(current_setting('torrico.usuario',true),''),current_user));
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;

-- ======================================================================
-- 06. Procesos con cursores
-- ======================================================================

CREATE FUNCTION cur_actualizar_categoria_huespedes()
RETURNS TABLE (
    id_huesped         INT,
    huesped            TEXT,
    reservas_finaliz   INT,
    categoria_anterior VARCHAR(15),
    categoria_nueva    VARCHAR(15),
    actualizado        BOOLEAN
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    cur_huespedes CURSOR FOR
        SELECT h.id_huesped,
               h.nombres || ' ' || h.apellidos AS nombre_completo,
               h.categoria,
               COUNT(r.id_reserva) FILTER (WHERE r.estado = 'finalizada')::INT AS total_fin
          FROM huesped h
          LEFT JOIN reserva r ON r.id_huesped = h.id_huesped
         GROUP BY h.id_huesped, h.nombres, h.apellidos, h.categoria
         ORDER BY h.id_huesped;
    reg               RECORD;
    v_umbral_frec     INT;
    v_umbral_vip      INT;
    v_nueva_cat       VARCHAR(15);
BEGIN
    SELECT COALESCE(valor::INT, 3) INTO v_umbral_frec FROM configuracion WHERE clave = 'umbral_frecuente';
    SELECT COALESCE(valor::INT, 5) INTO v_umbral_vip  FROM configuracion WHERE clave = 'umbral_vip';

    OPEN cur_huespedes;
    LOOP
        FETCH cur_huespedes INTO reg;
        EXIT WHEN NOT FOUND;

        IF reg.total_fin >= v_umbral_vip THEN
            v_nueva_cat := 'vip';
        ELSIF reg.total_fin >= v_umbral_frec THEN
            v_nueva_cat := 'frecuente';
        ELSE
            v_nueva_cat := 'regular';
        END IF;

        IF v_nueva_cat <> reg.categoria THEN
            UPDATE huesped SET categoria = v_nueva_cat WHERE huesped.id_huesped = reg.id_huesped;
        END IF;

        id_huesped         := reg.id_huesped;
        huesped            := reg.nombre_completo;
        reservas_finaliz   := reg.total_fin;
        categoria_anterior := reg.categoria;
        categoria_nueva    := v_nueva_cat;
        actualizado        := (v_nueva_cat <> reg.categoria);
        RETURN NEXT;
    END LOOP;
    CLOSE cur_huespedes;
END;
$$;

CREATE FUNCTION cur_cerrar_reservas_vencidas()
RETURNS TABLE (
    codigo          VARCHAR(12),
    fecha_salida    DATE,
    estado_anterior VARCHAR(20),
    estado_nuevo    VARCHAR(20),
    accion          TEXT
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    cur_vencidas CURSOR FOR
        SELECT r.id_reserva, r.codigo, r.id_habitacion, r.fecha_entrada, r.fecha_salida, r.estado
          FROM reserva r
         WHERE (r.estado = 'confirmada' AND r.fecha_salida < CURRENT_DATE)
            OR (r.estado = 'pendiente'  AND r.fecha_entrada < CURRENT_DATE)
         ORDER BY r.fecha_salida;
    reg RECORD;
BEGIN
    OPEN cur_vencidas;
    LOOP
        FETCH cur_vencidas INTO reg;
        EXIT WHEN NOT FOUND;

        codigo          := reg.codigo;
        fecha_salida    := reg.fecha_salida;
        estado_anterior := reg.estado;

        IF reg.estado = 'confirmada' THEN
            UPDATE reserva SET estado = 'finalizada' WHERE id_reserva = reg.id_reserva;
            UPDATE habitacion SET estado = 'disponible'
             WHERE id_habitacion = reg.id_habitacion AND estado = 'ocupada';
            estado_nuevo := 'finalizada';
            accion       := 'Check-out automático y habitación liberada';
        ELSE
            UPDATE reserva SET estado = 'cancelada' WHERE id_reserva = reg.id_reserva;
            estado_nuevo := 'cancelada';
            accion       := 'Cancelada por no presentación (no-show)';
        END IF;

        RETURN NEXT;
    END LOOP;
    CLOSE cur_vencidas;
END;
$$;

CREATE FUNCTION cur_asignar_tareas_limpieza()
RETURNS TABLE (
    id_tarea      INT,
    habitacion    VARCHAR(10),
    descripcion   VARCHAR(200),
    asignado_a    TEXT,
    carga_actual  INT
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    cur_tareas CURSOR FOR
        SELECT t.id_tarea, COALESCE(h.numero, 'N/A') AS num_hab, t.descripcion
          FROM tarea_personal t
          LEFT JOIN habitacion h ON h.id_habitacion = t.id_habitacion
         WHERE t.tipo = 'limpieza'
           AND t.estado = 'pendiente'
           AND t.id_empleado IS NULL
         ORDER BY t.fecha_programada ASC, t.id_tarea ASC;
    reg          RECORD;
    v_id_emp     INT;
    v_nom_emp    TEXT;
    v_carga      INT;
BEGIN
    OPEN cur_tareas;
    LOOP
        FETCH cur_tareas INTO reg;
        EXIT WHEN NOT FOUND;

        SELECT e.id_empleado,
               e.nombres || ' ' || e.apellidos,
               COUNT(tp.id_tarea)::INT
          INTO v_id_emp, v_nom_emp, v_carga
          FROM empleado e
          LEFT JOIN tarea_personal tp
            ON tp.id_empleado = e.id_empleado
           AND tp.estado IN ('pendiente', 'en_proceso')
         WHERE e.cargo = 'limpieza'
           AND e.activo = TRUE
         GROUP BY e.id_empleado, e.nombres, e.apellidos
         ORDER BY COUNT(tp.id_tarea) ASC, e.id_empleado ASC
         LIMIT 1;

        IF v_id_emp IS NOT NULL THEN
            UPDATE tarea_personal
               SET id_empleado = v_id_emp
             WHERE tarea_personal.id_tarea = reg.id_tarea;

            id_tarea     := reg.id_tarea;
            habitacion   := reg.num_hab;
            descripcion  := reg.descripcion;
            asignado_a   := v_nom_emp;
            carga_actual := v_carga + 1;
            RETURN NEXT;
        END IF;
    END LOOP;
    CLOSE cur_tareas;
END;
$$;

CREATE FUNCTION cur_estado_cuenta_huesped(p_cedula VARCHAR)
RETURNS TABLE (
    fecha_movimiento TIMESTAMP,
    tipo_movimiento  TEXT,
    referencia       TEXT,
    cargo            NUMERIC(10,2),
    abono            NUMERIC(10,2),
    saldo_acumulado  NUMERIC(10,2)
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_huesped INT;
    v_saldo      NUMERIC(10,2) := 0.00;
    cur_movs CURSOR(c_id_huesped INT) FOR
        SELECT f.fecha_emision AS fecha_mov,
               'FACTURA' AS tipo,
               f.numero::TEXT AS ref,
               f.total AS monto_cargo,
               0.00::NUMERIC(10,2) AS monto_abono
          FROM factura f
         WHERE f.id_huesped = c_id_huesped
           AND f.estado <> 'anulada'
        UNION ALL
        SELECT p.fecha_pago AS fecha_mov,
               'PAGO (' || p.metodo || ')' AS tipo,
               f.numero::TEXT AS ref,
               0.00::NUMERIC(10,2) AS monto_cargo,
               p.monto AS monto_abono
          FROM pago p
          JOIN factura f ON f.id_factura = p.id_factura
         WHERE f.id_huesped = c_id_huesped
           AND f.estado <> 'anulada'
         ORDER BY fecha_mov ASC, tipo ASC;
    reg RECORD;
BEGIN
    SELECT id_huesped INTO v_id_huesped FROM huesped WHERE cedula = p_cedula;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe huésped con cédula %.', p_cedula;
    END IF;

    OPEN cur_movs(v_id_huesped);
    LOOP
        FETCH cur_movs INTO reg;
        EXIT WHEN NOT FOUND;

        v_saldo := ROUND(v_saldo + reg.monto_cargo - reg.monto_abono, 2);

        fecha_movimiento := reg.fecha_mov;
        tipo_movimiento  := reg.tipo;
        referencia       := reg.ref;
        cargo            := reg.monto_cargo;
        abono            := reg.monto_abono;
        saldo_acumulado  := v_saldo;
        RETURN NEXT;
    END LOOP;
    CLOSE cur_movs;
END;
$$;

CREATE FUNCTION cur_detectar_inconsistencias_habitaciones()
RETURNS TABLE (
    numero_habitacion VARCHAR(10),
    estado_actual     VARCHAR(20),
    reserva_activa    VARCHAR(12),
    diagnostico       TEXT
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    cur_habs CURSOR FOR
        SELECT h.id_habitacion, h.numero, h.estado
          FROM habitacion h
         ORDER BY h.numero;
    reg         RECORD;
    v_cod_res   VARCHAR(12);
BEGIN
    OPEN cur_habs;
    LOOP
        FETCH cur_habs INTO reg;
        EXIT WHEN NOT FOUND;

        SELECT r.codigo INTO v_cod_res
          FROM reserva r
         WHERE r.id_habitacion = reg.id_habitacion
           AND r.estado = 'confirmada'
           AND CURRENT_DATE >= r.fecha_entrada
           AND CURRENT_DATE < r.fecha_salida
         LIMIT 1;

        numero_habitacion := reg.numero;
        estado_actual     := reg.estado;
        reserva_activa    := COALESCE(v_cod_res, 'Ninguna');

        IF reg.estado = 'mantenimiento' AND v_cod_res IS NOT NULL THEN
            diagnostico := 'INCONSISTENCIA: En mantenimiento con reserva confirmada vigente';
            RETURN NEXT;
        ELSIF reg.estado = 'disponible' AND v_cod_res IS NOT NULL THEN
            diagnostico := 'INCONSISTENCIA: Marcada disponible pero tiene huésped en curso';
            RETURN NEXT;
        ELSIF reg.estado = 'ocupada' AND v_cod_res IS NULL THEN
            diagnostico := 'INCONSISTENCIA: Marcada ocupada sin reserva confirmada para hoy';
            RETURN NEXT;
        ELSE
            diagnostico := 'OK: Estado coherente con la ocupación actual';
            RETURN NEXT;
        END IF;
    END LOOP;
    CLOSE cur_habs;
END;
$$;

CREATE FUNCTION cur_facturar_reservas_pendientes()
RETURNS TABLE (
    codigo_reserva VARCHAR(12),
    numero_factura VARCHAR(17),
    total_factura  NUMERIC(10,2),
    resultado      TEXT
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    cur_pend CURSOR FOR
        SELECT r.id_reserva, r.codigo, r.id_huesped, r.total_estimado,
               r.fecha_salida - r.fecha_entrada AS noches,
               h.numero AS num_hab, h.tarifa_noche
          FROM reserva r
          JOIN habitacion h ON h.id_habitacion = r.id_habitacion
         WHERE r.estado = 'finalizada'
           AND NOT EXISTS (
               SELECT 1 FROM factura f
                WHERE f.id_reserva = r.id_reserva
                  AND f.estado <> 'anulada'
           )
         ORDER BY r.id_reserva;
    reg          RECORD;
    v_sec        INT;
    v_num_fac    VARCHAR(17);
    v_id_fac     INT;
    v_hosp       NUMERIC(10,2);
    v_cons       NUMERIC(10,2);
    v_sub        NUMERIC(10,2);
    v_desc_pct   NUMERIC(5,2);
    v_desc       NUMERIC(10,2);
    v_iva        NUMERIC(10,2);
    v_tot        NUMERIC(10,2);
BEGIN
    OPEN cur_pend;
    LOOP
        FETCH cur_pend INTO reg;
        EXIT WHEN NOT FOUND;

        BEGIN
            SELECT COALESCE(MAX(substring(numero FROM '001-001-([0-9]+)')::INT), 0) + 1
              INTO v_sec
              FROM factura
             WHERE numero ~ '^001-001-[0-9]+$';

            v_num_fac  := '001-001-' || lpad(v_sec::TEXT, 9, '0');
            v_hosp     := COALESCE(reg.total_estimado, fn_total_reserva(reg.id_reserva));
            v_cons     := fn_total_consumos(reg.id_reserva);
            v_sub      := ROUND(v_hosp + v_cons, 2);
            v_desc_pct := fn_porcentaje_descuento(reg.id_huesped);
            v_desc     := ROUND(v_sub * (v_desc_pct / 100.0), 2);
            v_iva      := fn_calcular_iva(v_sub - v_desc);
            v_tot      := ROUND((v_sub - v_desc) + v_iva, 2);

            INSERT INTO factura (numero, id_reserva, id_huesped, subtotal, descuento, iva, total, estado)
            VALUES (v_num_fac, reg.id_reserva, reg.id_huesped, v_sub, v_desc, v_iva, v_tot, 'emitida')
            RETURNING id_factura INTO v_id_fac;

            INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
            VALUES (v_id_fac, 'Hospedaje habitación ' || reg.num_hab, reg.noches, reg.tarifa_noche, v_hosp);

            INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
            SELECT v_id_fac, s.nombre, c.cantidad, c.precio_unitario, c.subtotal
              FROM consumo c
              JOIN servicio s ON s.id_servicio = c.id_servicio
             WHERE c.id_reserva = reg.id_reserva;

            codigo_reserva := reg.codigo;
            numero_factura := v_num_fac;
            total_factura  := v_tot;
            resultado      := 'Facturada correctamente';
            RETURN NEXT;
        EXCEPTION WHEN OTHERS THEN
            codigo_reserva := reg.codigo;
            numero_factura := NULL;
            total_factura  := 0.00;
            resultado      := 'Error: ' || SQLERRM;
            RETURN NEXT;
        END;
    END LOOP;
    CLOSE cur_pend;
END;
$$;

CREATE FUNCTION cur_reubicar_reservas(p_numero_hab VARCHAR)
RETURNS TABLE (
    codigo_reserva   VARCHAR(12),
    habitacion_orig  VARCHAR(10),
    habitacion_nueva VARCHAR(10),
    estado_proceso   TEXT
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_orig INT;
    v_tipo    VARCHAR(20);
    cur_futuras CURSOR(c_id_hab INT) FOR
        SELECT r.id_reserva, r.codigo, r.fecha_entrada, r.fecha_salida, r.num_huespedes
          FROM reserva r
         WHERE r.id_habitacion = c_id_hab
           AND r.estado IN ('pendiente', 'confirmada')
           AND r.fecha_entrada >= CURRENT_DATE
         ORDER BY r.fecha_entrada ASC;
    reg         RECORD;
    v_id_dest   INT;
    v_num_dest  VARCHAR(10);
BEGIN
    SELECT id_habitacion, tipo INTO v_id_orig, v_tipo
      FROM habitacion WHERE numero = p_numero_hab;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la habitación %.', p_numero_hab;
    END IF;

    OPEN cur_futuras(v_id_orig);
    LOOP
        FETCH cur_futuras INTO reg;
        EXIT WHEN NOT FOUND;

        SELECT h.id_habitacion, h.numero
          INTO v_id_dest, v_num_dest
          FROM habitacion h
         WHERE h.id_habitacion <> v_id_orig
           AND h.tipo = v_tipo
           AND h.capacidad >= reg.num_huespedes
           AND fn_habitacion_disponible(h.id_habitacion, reg.fecha_entrada, reg.fecha_salida)
         ORDER BY h.numero ASC
         LIMIT 1;

        codigo_reserva  := reg.codigo;
        habitacion_orig := p_numero_hab;

        IF v_id_dest IS NOT NULL THEN
            UPDATE reserva
               SET id_habitacion = v_id_dest
             WHERE id_reserva = reg.id_reserva;
            habitacion_nueva := v_num_dest;
            estado_proceso   := 'Reubicada exitosamente';
        ELSE
            habitacion_nueva := NULL;
            estado_proceso   := 'Sin habitación alternativa disponible';
        END IF;
        RETURN NEXT;
    END LOOP;
    CLOSE cur_futuras;
END;
$$;

CREATE FUNCTION cur_distribuir_pago(
    p_cedula VARCHAR,
    p_monto  NUMERIC,
    p_metodo VARCHAR DEFAULT 'transferencia'
)
RETURNS TABLE (
    numero_factura VARCHAR(17),
    saldo_anterior NUMERIC(10,2),
    monto_aplicado NUMERIC(10,2),
    saldo_restante NUMERIC(10,2),
    estado_factura VARCHAR(10)
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_huesped INT;
    v_restante   NUMERIC(10,2) := ROUND(p_monto, 2);
    cur_facturas CURSOR(c_id_huesped INT) FOR
        SELECT f.id_factura, f.numero
          FROM factura f
         WHERE f.id_huesped = c_id_huesped
           AND f.estado = 'emitida'
         ORDER BY f.fecha_emision ASC, f.id_factura ASC;
    reg          RECORD;
    v_saldo_act  NUMERIC(10,2);
    v_aplicar    NUMERIC(10,2);
BEGIN
    IF p_monto <= 0 THEN
        RAISE EXCEPTION 'El monto a distribuir debe ser mayor a cero.';
    END IF;

    SELECT id_huesped INTO v_id_huesped FROM huesped WHERE cedula = p_cedula;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe huésped con cédula %.', p_cedula;
    END IF;

    OPEN cur_facturas(v_id_huesped);
    LOOP
        EXIT WHEN v_restante <= 0;
        FETCH cur_facturas INTO reg;
        EXIT WHEN NOT FOUND;

        v_saldo_act := fn_saldo_factura(reg.id_factura);
        IF v_saldo_act > 0 THEN
            v_aplicar := LEAST(v_restante, v_saldo_act);

            INSERT INTO pago (id_factura, monto, metodo)
            VALUES (reg.id_factura, v_aplicar, p_metodo);

            v_restante := ROUND(v_restante - v_aplicar, 2);

            numero_factura := reg.numero;
            saldo_anterior := v_saldo_act;
            monto_aplicado := v_aplicar;
            saldo_restante := fn_saldo_factura(reg.id_factura);
            SELECT f.estado INTO estado_factura FROM factura f WHERE f.id_factura = reg.id_factura;
            RETURN NEXT;
        END IF;
    END LOOP;
    CLOSE cur_facturas;
END;
$$;

CREATE FUNCTION cur_ingresos_mensuales(p_anio INT)
RETURNS TABLE (
    mes              INT,
    nombre_mes       TEXT,
    total_facturado  NUMERIC(10,2),
    variacion_monto  NUMERIC(10,2),
    variacion_pct    NUMERIC(6,2)
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    cur_meses CURSOR FOR
        SELECT m.num_mes,
               COALESCE(SUM(f.total), 0.00)::NUMERIC(10,2) AS tot
          FROM generate_series(1, 12) AS m(num_mes)
          LEFT JOIN factura f
            ON EXTRACT(YEAR FROM f.fecha_emision)::INT = p_anio
           AND EXTRACT(MONTH FROM f.fecha_emision)::INT = m.num_mes
           AND f.estado <> 'anulada'
         GROUP BY m.num_mes
         ORDER BY m.num_mes;
    reg         RECORD;
    v_anterior  NUMERIC(10,2) := NULL;
BEGIN
    OPEN cur_meses;
    LOOP
        FETCH cur_meses INTO reg;
        EXIT WHEN NOT FOUND;

        mes             := reg.num_mes;
        nombre_mes      := initcap(btrim(to_char(make_date(p_anio, reg.num_mes, 1), 'TMMonth')));
        total_facturado := reg.tot;

        IF v_anterior IS NULL THEN
            variacion_monto := 0.00;
            variacion_pct   := 0.00;
        ELSE
            variacion_monto := ROUND(reg.tot - v_anterior, 2);
            variacion_pct   := CASE WHEN v_anterior = 0 THEN 0.00
                                    ELSE ROUND(((reg.tot - v_anterior) / v_anterior) * 100.0, 2)
                               END;
        END IF;

        v_anterior := reg.tot;
        RETURN NEXT;
    END LOOP;
    CLOSE cur_meses;
END;
$$;

CREATE FUNCTION cur_cierre_mensual(p_anio INT, p_mes INT)
RETURNS TABLE (
    codigo_reserva      VARCHAR(12),
    habitacion          VARCHAR(10),
    noches_en_mes       INT,
    tarifa_noche        NUMERIC(8,2),
    ingreso_prorrateado NUMERIC(10,2),
    acumulado_mes       NUMERIC(10,2)
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_inicio_mes DATE := make_date(p_anio, p_mes, 1);
    v_fin_mes    DATE := (make_date(p_anio, p_mes, 1) + INTERVAL '1 month')::DATE;
    v_acum       NUMERIC(10,2) := 0.00;
    cur_cierre CURSOR FOR
        SELECT r.codigo,
               h.numero,
               h.tarifa_noche,
               GREATEST(0, LEAST(r.fecha_salida, v_fin_mes) - GREATEST(r.fecha_entrada, v_inicio_mes))::INT AS noches_mes
          FROM reserva r
          JOIN habitacion h ON h.id_habitacion = r.id_habitacion
         WHERE r.estado IN ('confirmada', 'finalizada')
           AND r.fecha_entrada < v_fin_mes
           AND r.fecha_salida > v_inicio_mes
         ORDER BY r.fecha_entrada ASC;
    reg RECORD;
BEGIN
    OPEN cur_cierre;
    LOOP
        FETCH cur_cierre INTO reg;
        EXIT WHEN NOT FOUND;

        IF reg.noches_mes > 0 THEN
            codigo_reserva      := reg.codigo;
            habitacion          := reg.numero;
            noches_en_mes       := reg.noches_mes;
            tarifa_noche        := reg.tarifa_noche;
            ingreso_prorrateado := ROUND(reg.noches_mes * reg.tarifa_noche, 2);
            v_acum              := ROUND(v_acum + ingreso_prorrateado, 2);
            acumulado_mes       := v_acum;
            RETURN NEXT;
        END IF;
    END LOOP;
    CLOSE cur_cierre;
END;
$$;

-- ======================================================================
-- 07. Procedimientos almacenados
-- ======================================================================

CREATE PROCEDURE sp_registrar_huesped(
    p_cedula    VARCHAR,
    p_nombres   VARCHAR,
    p_apellidos VARCHAR,
    p_correo    VARCHAR,
    p_telefono  VARCHAR
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM huesped WHERE cedula = p_cedula) THEN
        RAISE EXCEPTION 'Ya existe un huésped registrado con la cédula %.', p_cedula;
    END IF;

    INSERT INTO huesped (cedula, nombres, apellidos, correo, telefono)
    VALUES (p_cedula, p_nombres, p_apellidos, p_correo, p_telefono);
END;
$$;

CREATE PROCEDURE sp_registrar_reserva(
    p_cedula      VARCHAR,
    p_numero_hab  VARCHAR,
    p_entrada     DATE,
    p_salida      DATE,
    p_personas    INT,
    INOUT p_codigo VARCHAR DEFAULT NULL
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_huesped INT;
    v_id_hab     INT;
BEGIN
    SELECT id_huesped INTO v_id_huesped
      FROM huesped WHERE cedula = p_cedula;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe huésped con cédula %.', p_cedula;
    END IF;

    SELECT id_habitacion INTO v_id_hab
      FROM habitacion WHERE numero = p_numero_hab;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la habitación %.', p_numero_hab;
    END IF;

    IF NOT fn_habitacion_disponible(v_id_hab, p_entrada, p_salida) THEN
        RAISE EXCEPTION 'La habitación % no está disponible del % al %.', p_numero_hab, p_entrada, p_salida;
    END IF;

    IF p_codigo IS NULL OR btrim(p_codigo) = '' THEN
        p_codigo := fn_generar_codigo_reserva();
    END IF;

    INSERT INTO reserva (codigo, id_huesped, id_habitacion, fecha_entrada, fecha_salida, estado, num_huespedes)
    VALUES (p_codigo, v_id_huesped, v_id_hab, p_entrada, p_salida, 'pendiente', p_personas);
END;
$$;

CREATE PROCEDURE sp_confirmar_reserva(p_codigo VARCHAR)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_estado VARCHAR(20);
BEGIN
    SELECT estado INTO v_estado
      FROM reserva WHERE codigo = p_codigo;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva %.', p_codigo;
    END IF;

    IF v_estado <> 'pendiente' THEN
        RAISE EXCEPTION 'Solo se pueden confirmar reservas pendientes (estado actual: %).', v_estado;
    END IF;

    UPDATE reserva
       SET estado = 'confirmada'
     WHERE codigo = p_codigo;
END;
$$;

CREATE PROCEDURE sp_cancelar_reserva(p_codigo VARCHAR)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_res INT;
    v_estado VARCHAR(20);
BEGIN
    SELECT id_reserva, estado INTO v_id_res, v_estado
      FROM reserva WHERE codigo = p_codigo;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva %.', p_codigo;
    END IF;

    IF v_estado NOT IN ('pendiente', 'confirmada') THEN
        RAISE EXCEPTION 'La reserva % no puede cancelarse en estado %.', p_codigo, v_estado;
    END IF;

    IF EXISTS (SELECT 1 FROM factura WHERE id_reserva = v_id_res AND estado <> 'anulada') THEN
        RAISE EXCEPTION 'La reserva % ya tiene una factura vigente y no puede cancelarse.', p_codigo;
    END IF;

    UPDATE reserva
       SET estado = 'cancelada'
     WHERE id_reserva = v_id_res;
END;
$$;

CREATE PROCEDURE sp_checkout_reserva(p_codigo VARCHAR)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_res INT;
    v_id_hab INT;
    v_estado VARCHAR(20);
BEGIN
    SELECT id_reserva, id_habitacion, estado
      INTO v_id_res, v_id_hab, v_estado
      FROM reserva WHERE codigo = p_codigo;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva %.', p_codigo;
    END IF;

    IF v_estado <> 'confirmada' THEN
        RAISE EXCEPTION 'Solo se puede hacer check-out de reservas confirmadas (estado: %).', v_estado;
    END IF;

    UPDATE reserva
       SET estado = 'finalizada'
     WHERE id_reserva = v_id_res;

    UPDATE habitacion
       SET estado = 'disponible'
     WHERE id_habitacion = v_id_hab AND estado = 'ocupada';
END;
$$;

CREATE PROCEDURE sp_registrar_consumo(
    p_codigo_reserva VARCHAR,
    p_servicio       VARCHAR,
    p_cantidad       INT
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_res  INT;
    v_id_serv INT;
BEGIN
    SELECT id_reserva INTO v_id_res FROM reserva WHERE codigo = p_codigo_reserva;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva %.', p_codigo_reserva;
    END IF;

    SELECT id_servicio INTO v_id_serv FROM servicio WHERE lower(nombre) = lower(p_servicio);
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe el servicio %.', p_servicio;
    END IF;

    INSERT INTO consumo (id_reserva, id_servicio, cantidad, precio_unitario, subtotal)
    VALUES (v_id_res, v_id_serv, p_cantidad, 0, 0);
END;
$$;

CREATE PROCEDURE sp_generar_factura(
    p_codigo_reserva VARCHAR,
    INOUT p_numero   VARCHAR DEFAULT NULL
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_res   INT;
    v_id_hues  INT;
    v_estado   VARCHAR(20);
    v_noches   INT;
    v_num_hab  VARCHAR(10);
    v_tarifa   NUMERIC(8,2);
    v_hosp     NUMERIC(10,2);
    v_cons     NUMERIC(10,2);
    v_sub      NUMERIC(10,2);
    v_desc_pct NUMERIC(5,2);
    v_desc     NUMERIC(10,2);
    v_iva      NUMERIC(10,2);
    v_tot      NUMERIC(10,2);
    v_sec      INT;
    v_id_fac   INT;
BEGIN
    SELECT r.id_reserva, r.id_huesped, r.estado,
           (r.fecha_salida - r.fecha_entrada), h.numero, h.tarifa_noche
      INTO v_id_res, v_id_hues, v_estado, v_noches, v_num_hab, v_tarifa
      FROM reserva r
      JOIN habitacion h ON h.id_habitacion = r.id_habitacion
     WHERE r.codigo = p_codigo_reserva;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva %.', p_codigo_reserva;
    END IF;

    IF v_estado <> 'finalizada' THEN
        RAISE EXCEPTION 'La reserva % debe estar finalizada para facturarse.', p_codigo_reserva;
    END IF;

    IF EXISTS (SELECT 1 FROM factura WHERE id_reserva = v_id_res AND estado <> 'anulada') THEN
        RAISE EXCEPTION 'La reserva % ya cuenta con una factura vigente.', p_codigo_reserva;
    END IF;

    IF p_numero IS NULL OR btrim(p_numero) = '' THEN
        SELECT COALESCE(MAX(substring(numero FROM '001-001-([0-9]+)')::INT), 0) + 1
          INTO v_sec
          FROM factura
         WHERE numero ~ '^001-001-[0-9]+$';
        p_numero := '001-001-' || lpad(v_sec::TEXT, 9, '0');
    END IF;

    v_hosp     := fn_total_reserva(v_id_res);
    v_cons     := fn_total_consumos(v_id_res);
    v_sub      := ROUND(v_hosp + v_cons, 2);
    v_desc_pct := fn_porcentaje_descuento(v_id_hues);
    v_desc     := ROUND(v_sub * (v_desc_pct / 100.0), 2);
    v_iva      := fn_calcular_iva(v_sub - v_desc);
    v_tot      := ROUND((v_sub - v_desc) + v_iva, 2);

    INSERT INTO factura (numero, id_reserva, id_huesped, subtotal, descuento, iva, total, estado)
    VALUES (p_numero, v_id_res, v_id_hues, v_sub, v_desc, v_iva, v_tot, 'emitida')
    RETURNING id_factura INTO v_id_fac;

    INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
    VALUES (v_id_fac, 'Hospedaje habitación ' || v_num_hab, v_noches, v_tarifa, v_hosp);

    INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
    SELECT v_id_fac, s.nombre, c.cantidad, c.precio_unitario, c.subtotal
      FROM consumo c
      JOIN servicio s ON s.id_servicio = c.id_servicio
     WHERE c.id_reserva = v_id_res;
END;
$$;

CREATE PROCEDURE sp_registrar_pago(
    p_numero_factura VARCHAR,
    p_monto          NUMERIC,
    p_metodo         VARCHAR
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_fac INT;
BEGIN
    SELECT id_factura INTO v_id_fac
      FROM factura WHERE numero = p_numero_factura;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la factura %.', p_numero_factura;
    END IF;

    INSERT INTO pago (id_factura, monto, metodo)
    VALUES (v_id_fac, p_monto, p_metodo);
END;
$$;

CREATE PROCEDURE sp_anular_factura(
    p_numero_factura VARCHAR,
    p_motivo         VARCHAR
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_fac INT;
    v_estado VARCHAR(10);
BEGIN
    SELECT id_factura, estado INTO v_id_fac, v_estado
      FROM factura WHERE numero = p_numero_factura;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la factura %.', p_numero_factura;
    END IF;

    IF v_estado = 'anulada' THEN
        RAISE EXCEPTION 'La factura % ya se encuentra anulada.', p_numero_factura;
    END IF;

    IF EXISTS (SELECT 1 FROM pago WHERE id_factura = v_id_fac) THEN
        RAISE EXCEPTION 'No se puede anular la factura % porque ya tiene pagos registrados.', p_numero_factura;
    END IF;

    UPDATE factura
       SET estado = 'anulada',
           motivo_anulacion = p_motivo
     WHERE id_factura = v_id_fac;
END;
$$;

CREATE PROCEDURE sp_enviar_mantenimiento(
    p_numero_hab  VARCHAR,
    p_descripcion VARCHAR
)
LANGUAGE plpgsql
SET search_path = torrico, extensions, pg_temp
AS $$
DECLARE
    v_id_hab INT;
    v_id_tec INT;
BEGIN
    SELECT id_habitacion INTO v_id_hab
      FROM habitacion WHERE numero = p_numero_hab;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la habitación %.', p_numero_hab;
    END IF;

    SELECT e.id_empleado INTO v_id_tec
      FROM empleado e
     WHERE e.cargo = 'mantenimiento' AND e.activo = TRUE
     ORDER BY e.id_empleado ASC
     LIMIT 1;

    UPDATE habitacion
       SET estado = 'mantenimiento'
     WHERE id_habitacion = v_id_hab;

    INSERT INTO tarea_personal (
        id_empleado, id_habitacion, tipo, descripcion, fecha_programada, estado
    ) VALUES (
        v_id_tec, v_id_hab, 'mantenimiento', p_descripcion, CURRENT_DATE, 'pendiente'
    );
END;
$$;

-- ======================================================================
-- 08. Disparadores y auditoría
-- ======================================================================

CREATE TRIGGER trg_huesped_validar_cedula
    BEFORE INSERT OR UPDATE ON huesped
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_huesped_validar_cedula();

CREATE TRIGGER trg_reserva_validar_reglas
    BEFORE INSERT ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_validar_reglas();

CREATE TRIGGER trg_reserva_completar_datos
    BEFORE INSERT OR UPDATE OF fecha_entrada, fecha_salida, id_habitacion, num_huespedes, estado ON reserva
    FOR EACH ROW EXECUTE FUNCTION fn_trg_reserva_completar_datos();

CREATE TRIGGER trg_habitacion_historial_estado
    AFTER UPDATE OF estado ON habitacion
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_habitacion_historial_estado();

CREATE TRIGGER trg_reserva_finalizada_limpieza
    AFTER UPDATE OF estado ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_finalizada_limpieza();

CREATE TRIGGER trg_reserva_proteger_cerradas
    BEFORE UPDATE OR DELETE ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_proteger_cerradas();

CREATE TRIGGER trg_auditoria_huesped
    AFTER INSERT OR UPDATE OR DELETE ON huesped
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_auditoria_huesped();

CREATE TRIGGER trg_consumo_completar
    BEFORE INSERT ON consumo
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_consumo_completar();

CREATE TRIGGER trg_pago_actualizar_factura
    AFTER INSERT ON pago
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_pago_actualizar_factura();

CREATE TRIGGER trg_tarea_completada
    BEFORE UPDATE OF estado ON tarea_personal
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_tarea_completada();

CREATE TRIGGER trg_precio_hospedaje BEFORE INSERT ON detalle_factura FOR EACH ROW
WHEN (NEW.descuento_pct IS NULL AND NEW.descripcion LIKE 'Hospedaje habitación %' AND NEW.cantidad > 0)
EXECUTE FUNCTION fn_trg_precio_hospedaje();

CREATE TRIGGER trg_guardar_alquiler BEFORE INSERT OR UPDATE ON alquiler_mensual FOR EACH ROW EXECUTE FUNCTION fn_guardar_alquiler();

CREATE TRIGGER trg_guardar_reserva_operativa BEFORE INSERT OR UPDATE ON reserva FOR EACH ROW EXECUTE FUNCTION fn_guardar_reserva_operativa();

CREATE TRIGGER trg_bloquear_limpieza AFTER UPDATE OF estado ON reserva FOR EACH ROW EXECUTE FUNCTION fn_bloquear_limpieza();

CREATE TRIGGER trg_liberar_habitacion_tarea AFTER UPDATE OF estado ON tarea_personal
FOR EACH ROW EXECUTE FUNCTION fn_liberar_habitacion_tarea();

CREATE TRIGGER trg_proteger_habitacion_operativa BEFORE UPDATE ON habitacion
FOR EACH ROW EXECUTE FUNCTION fn_proteger_habitacion_operativa();

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON reserva
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_reserva');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON habitacion
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_habitacion');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON factura
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_factura');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON pago
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_pago');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON usuario
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_usuario');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON tarea_personal
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_tarea');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON alquiler_mensual
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_alquiler');

CREATE TRIGGER trg_auditoria_operativa AFTER INSERT OR UPDATE OR DELETE ON cobro_alquiler
    FOR EACH ROW EXECUTE FUNCTION fn_auditoria_operativa('id_cobro');

-- ======================================================================
-- 09. Vistas de operación y reportes
-- ======================================================================

CREATE VIEW vw_reservas_detalle AS
SELECT r.id_reserva,
       r.codigo,
       r.estado,
       r.fecha_entrada,
       r.fecha_salida,
       (r.fecha_salida - r.fecha_entrada) AS noches,
       r.num_huespedes,
       h.numero AS habitacion,
       h.tipo AS tipo_habitacion,
       h.tarifa_noche,
       hu.cedula,
       hu.nombres || ' ' || hu.apellidos AS huesped,
       hu.categoria AS categoria_huesped,
       r.total_estimado
  FROM reserva r
  JOIN huesped hu ON hu.id_huesped = r.id_huesped
  JOIN habitacion h ON h.id_habitacion = r.id_habitacion;

CREATE VIEW vw_habitaciones_hoy AS
SELECT h.id_habitacion,
       h.numero,
       h.tipo,
       h.capacidad,
       h.tarifa_noche,
       h.estado AS estado_habitacion,
       h.ultima_limpieza,
       r.codigo AS reserva_activa,
       hu.nombres || ' ' || hu.apellidos AS huesped_actual,
       r.fecha_salida AS salida_prevista
  FROM habitacion h
  LEFT JOIN reserva r
    ON r.id_habitacion = h.id_habitacion
   AND r.estado = 'confirmada'
   AND CURRENT_DATE >= r.fecha_entrada
   AND CURRENT_DATE < r.fecha_salida
  LEFT JOIN huesped hu ON hu.id_huesped = r.id_huesped
 ORDER BY h.numero;

CREATE VIEW vw_ocupacion_mensual AS
SELECT EXTRACT(YEAR FROM r.fecha_entrada)::INT AS anio,
       EXTRACT(MONTH FROM r.fecha_entrada)::INT AS mes,
       to_char(date_trunc('month', r.fecha_entrada), 'YYYY-MM') AS periodo,
       COUNT(*) AS total_reservas,
       COUNT(*) FILTER (WHERE r.estado = 'cancelada') AS reservas_canceladas,
       COALESCE(SUM(r.fecha_salida - r.fecha_entrada)
           FILTER (WHERE r.estado IN ('confirmada', 'finalizada')), 0) AS noches_vendidas,
       COALESCE(SUM(r.total_estimado)
           FILTER (WHERE r.estado IN ('confirmada', 'finalizada')), 0.00) AS ingreso_hospedaje
  FROM reserva r
 GROUP BY 1, 2, 3
 ORDER BY anio DESC, mes DESC;

CREATE VIEW vw_ingresos_mensuales AS
SELECT to_char(date_trunc('month', f.fecha_emision), 'YYYY-MM') AS periodo,
       COUNT(f.id_factura) AS facturas_emitidas,
       COALESCE(SUM(f.subtotal), 0.00) AS subtotal_bruto,
       COALESCE(SUM(f.descuento), 0.00) AS total_descuentos,
       COALESCE(SUM(f.iva), 0.00) AS total_iva,
       COALESCE(SUM(f.total), 0.00) AS total_facturado,
       COALESCE(SUM(p.pagado), 0.00) AS total_cobrado
  FROM factura f
  LEFT JOIN (
      SELECT id_factura, SUM(monto) AS pagado
        FROM pago
       GROUP BY id_factura
  ) p ON p.id_factura = f.id_factura
 WHERE f.estado <> 'anulada'
 GROUP BY 1
 ORDER BY 1 DESC;

CREATE VIEW vw_huespedes_frecuentes AS
SELECT hu.id_huesped,
       hu.cedula,
       hu.nombres || ' ' || hu.apellidos AS huesped,
       hu.categoria,
       COUNT(DISTINCT r.id_reserva) FILTER (WHERE r.estado = 'finalizada') AS estadias_finalizadas,
       COALESCE(SUM(r.fecha_salida - r.fecha_entrada)
           FILTER (WHERE r.estado = 'finalizada'), 0) AS noches_acumuladas,
       COALESCE(SUM(f.total) FILTER (WHERE f.estado <> 'anulada'), 0.00) AS gasto_total
  FROM huesped hu
  LEFT JOIN reserva r ON r.id_huesped = hu.id_huesped
  LEFT JOIN factura f ON f.id_reserva = r.id_reserva
 GROUP BY hu.id_huesped, hu.cedula, hu.nombres, hu.apellidos, hu.categoria
 ORDER BY estadias_finalizadas DESC, gasto_total DESC;

CREATE VIEW vw_facturas_pendientes AS
SELECT f.id_factura,
       f.numero,
       f.fecha_emision::DATE AS fecha_emision,
       (CURRENT_DATE - f.fecha_emision::DATE) AS dias_antiguedad,
       r.codigo AS codigo_reserva,
       COALESCE(f.identificacion_destinatario,hu.cedula) AS cedula,
       COALESCE(f.destinatario,hu.nombres || ' ' || hu.apellidos) AS huesped,
       f.total,
       COALESCE(SUM(p.monto), 0.00) AS abonado,
       ROUND(f.total - COALESCE(SUM(p.monto), 0.00), 2) AS saldo_pendiente
  FROM factura f
  LEFT JOIN reserva r ON r.id_reserva = f.id_reserva
  LEFT JOIN huesped hu ON hu.id_huesped = f.id_huesped
  LEFT JOIN pago p ON p.id_factura = f.id_factura
 WHERE f.estado = 'emitida'
 GROUP BY f.id_factura, f.numero, f.fecha_emision, r.codigo, hu.cedula, hu.nombres, hu.apellidos, f.total
HAVING ROUND(f.total - COALESCE(SUM(p.monto), 0.00), 2) > 0
 ORDER BY f.fecha_emision ASC;

CREATE VIEW vw_tareas_pendientes AS
SELECT t.id_tarea,
       t.tipo,
       t.estado,
       t.fecha_programada,
       COALESCE(h.numero, 'General') AS habitacion,
       COALESCE(e.nombres || ' ' || e.apellidos, 'Sin asignar') AS responsable,
       t.descripcion
  FROM tarea_personal t
  LEFT JOIN habitacion h ON h.id_habitacion = t.id_habitacion
  LEFT JOIN empleado e ON e.id_empleado = t.id_empleado
 WHERE t.estado IN ('pendiente', 'en_proceso')
 ORDER BY t.fecha_programada ASC, t.id_tarea ASC;

CREATE VIEW vw_ranking_servicios AS
SELECT s.id_servicio,
       s.nombre AS servicio,
       s.precio AS precio_vigente,
       COUNT(c.id_consumo) AS veces_solicitado,
       COALESCE(SUM(c.cantidad), 0) AS unidades_vendidas,
       COALESCE(SUM(c.subtotal), 0.00) AS ingreso_total
  FROM servicio s
  LEFT JOIN consumo c ON c.id_servicio = s.id_servicio
 GROUP BY s.id_servicio, s.nombre, s.precio
 ORDER BY ingreso_total DESC, unidades_vendidas DESC;

CREATE VIEW vw_movimientos_hoy AS
SELECT CASE
           WHEN r.fecha_entrada = CURRENT_DATE THEN 'LLEGADA (Check-in)'
           ELSE 'SALIDA (Check-out)'
       END AS tipo_movimiento,
       r.codigo,
       r.estado,
       h.numero AS habitacion,
       hu.nombres || ' ' || hu.apellidos AS huesped,
       hu.telefono,
       r.fecha_entrada,
       r.fecha_salida
  FROM reserva r
  JOIN habitacion h ON h.id_habitacion = r.id_habitacion
  JOIN huesped hu ON hu.id_huesped = r.id_huesped
 WHERE r.estado IN ('pendiente', 'confirmada')
   AND (r.fecha_entrada = CURRENT_DATE OR r.fecha_salida = CURRENT_DATE)
 ORDER BY tipo_movimiento, h.numero;

CREATE VIEW vw_historial_habitaciones AS
SELECT he.id_historial,
       COALESCE(he.numero_habitacion,h.numero) AS habitacion,
       h.tipo,
       he.estado_anterior,
       he.estado_nuevo,
       he.usuario,
       he.fecha_cambio
  FROM historial_estado_habitacion he
  LEFT JOIN habitacion h ON h.id_habitacion = he.id_habitacion
 ORDER BY he.fecha_cambio DESC, he.id_historial DESC;

-- ======================================================================
-- 10. Registro y verificación de la instalación
-- ======================================================================

INSERT INTO migracion_sistema (version) VALUES (1), (2), (3), (4), (5);

DO $$
BEGIN
    IF (SELECT count(*) FROM habitacion) <> 21 THEN
        RAISE EXCEPTION 'El inventario inicial debe contener 21 habitaciones.';
    END IF;
END $$;

SELECT current_schema() AS esquema,
       (SELECT max(version) FROM migracion_sistema) AS version,
       count(*) AS habitaciones,
       count(*) FILTER (WHERE estado='disponible') AS disponibles,
       count(*) FILTER (WHERE estado='ocupada') AS ocupadas,
       count(*) FILTER (WHERE estado='mantenimiento') AS mantenimiento
FROM habitacion;

COMMIT;
