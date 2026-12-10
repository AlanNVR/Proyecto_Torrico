-- =====================================================================
-- HOTEL EDIFICIO TORRICO - SCRIPT COMPLETO Y LIMPIO PARA SUPABASE / GITHUB
-- Incluye:
--   * Esquema completo de 14 tablas (sin ALTER TABLE posteriores)
--   * Indices de apoyo e integridad
--   * Datos iniciales de prueba
--   * 50 elementos programables (10 funciones, 10 triggers, 10 cursores,
--     10 vistas y 10 procedimientos almacenados)
-- Ejecutar UNA SOLA VEZ en una base de datos/proyecto limpio en Supabase.
-- =====================================================================

BEGIN;

-- Asegura que PostgreSQL encuentre los operadores de btree_gist en Supabase.
SET LOCAL search_path TO public, extensions;

-- ---------------------------------------------------------------------
-- 0. Comprobacion previa: evitar instalaciones sobre tablas existentes.
-- ---------------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_tables
        WHERE schemaname = 'public'
          AND tablename IN (
              'habitacion', 'huesped', 'reserva', 'configuracion',
              'empleado', 'usuario', 'tarea_personal', 'servicio',
              'consumo', 'factura', 'detalle_factura', 'pago',
              'historial_estado_habitacion', 'auditoria'
          )
    ) THEN
        RAISE EXCEPTION
            'Instalacion cancelada: ya existen una o mas tablas de Hotel Torrico en public. Use una base limpia o revise la instalacion existente.';
    END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 1. Extension necesaria para la restriccion de reservas sin solapamiento
-- ---------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;

-- ---------------------------------------------------------------------
-- 2. ESQUEMA COMPLETO DE LAS 14 TABLAS
-- ---------------------------------------------------------------------
CREATE TABLE habitacion (
    id_habitacion   SERIAL PRIMARY KEY,
    numero          VARCHAR(10) NOT NULL UNIQUE,
    tipo            VARCHAR(20) NOT NULL,
    capacidad       INT NOT NULL,
    tarifa_noche    NUMERIC(8,2) NOT NULL,
    estado          VARCHAR(20) NOT NULL DEFAULT 'disponible',
    ultima_limpieza TIMESTAMP,
    CONSTRAINT habitacion_tipo_chk
        CHECK (tipo IN ('simple','doble','triple','suite','familiar')),
    CONSTRAINT habitacion_estado_chk
        CHECK (estado IN ('disponible','ocupada','mantenimiento')),
    CONSTRAINT habitacion_capacidad_chk
        CHECK (capacidad BETWEEN 1 AND 10),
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
        WHERE (estado IN ('pendiente', 'confirmada'))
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
    fecha_completada TIMESTAMP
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
    id_reserva       INT NOT NULL REFERENCES reserva(id_reserva),
    id_huesped       INT NOT NULL REFERENCES huesped(id_huesped),
    fecha_emision    TIMESTAMP NOT NULL DEFAULT now(),
    subtotal         NUMERIC(10,2) NOT NULL DEFAULT 0,
    descuento        NUMERIC(10,2) NOT NULL DEFAULT 0,
    iva              NUMERIC(10,2) NOT NULL DEFAULT 0,
    total            NUMERIC(10,2) NOT NULL DEFAULT 0,
    estado           VARCHAR(10) NOT NULL DEFAULT 'emitida'
        CHECK (estado IN ('emitida','pagada','anulada')),
    motivo_anulacion VARCHAR(200)
);

CREATE TABLE detalle_factura (
    id_detalle      SERIAL PRIMARY KEY,
    id_factura      INT NOT NULL REFERENCES factura(id_factura) ON DELETE CASCADE,
    descripcion     VARCHAR(120) NOT NULL,
    cantidad        INT NOT NULL CHECK (cantidad > 0),
    precio_unitario NUMERIC(8,2) NOT NULL,
    subtotal        NUMERIC(10,2) NOT NULL
);

CREATE TABLE pago (
    id_pago    SERIAL PRIMARY KEY,
    id_factura INT NOT NULL REFERENCES factura(id_factura),
    monto      NUMERIC(10,2) NOT NULL CHECK (monto > 0),
    metodo     VARCHAR(15) NOT NULL
        CHECK (metodo IN ('efectivo','tarjeta','transferencia')),
    fecha_pago TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE historial_estado_habitacion (
    id_historial    SERIAL PRIMARY KEY,
    id_habitacion   INT NOT NULL REFERENCES habitacion(id_habitacion),
    estado_anterior VARCHAR(20) NOT NULL,
    estado_nuevo    VARCHAR(20) NOT NULL,
    usuario         VARCHAR(60) NOT NULL,
    fecha_cambio    TIMESTAMP NOT NULL DEFAULT now()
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

-- ---------------------------------------------------------------------
-- 3. INDICES DE APOYO PARA REPORTES E INTEGRIDAD
-- ---------------------------------------------------------------------
CREATE UNIQUE INDEX factura_reserva_vigente_uk
    ON factura(id_reserva) WHERE estado <> 'anulada';
CREATE INDEX reserva_fechas_idx  ON reserva(fecha_entrada, fecha_salida);
CREATE INDEX consumo_reserva_idx ON consumo(id_reserva);
CREATE INDEX pago_factura_idx    ON pago(id_factura);
CREATE INDEX tarea_estado_idx    ON tarea_personal(estado, fecha_programada);

-- ---------------------------------------------------------------------
-- 4. DATOS INICIALES DEL SISTEMA
-- ---------------------------------------------------------------------
INSERT INTO configuracion (clave, valor, descripcion) VALUES
 ('iva_porcentaje',        15.00, 'Porcentaje de IVA vigente en Ecuador'),
 ('descuento_frecuente',    5.00, 'Descuento (%) para huéspedes frecuentes'),
 ('descuento_vip',         10.00, 'Descuento (%) para huéspedes VIP'),
 ('umbral_frecuente',       3.00, 'Reservas finalizadas para ser huésped frecuente'),
 ('umbral_vip',             5.00, 'Reservas finalizadas para ser huésped VIP'),
 ('max_noches',            30.00, 'Estadía máxima permitida por reserva');

INSERT INTO habitacion (numero, tipo, capacidad, tarifa_noche, estado) VALUES
 ('101','simple',  1,  25.00,'disponible'),
 ('102','doble',   2,  40.00,'disponible'),
 ('103','doble',   2,  40.00,'disponible'),
 ('201','triple',  3,  55.00,'disponible'),
 ('202','suite',   4,  90.00,'disponible'),
 ('203','simple',  1,  25.00,'mantenimiento'),
 ('301','familiar',6, 110.00,'disponible'),
 ('302','doble',   2,  40.00,'ocupada'),
 ('303','suite',   4,  95.00,'ocupada');

INSERT INTO huesped (cedula, nombres, apellidos, correo, telefono) VALUES
 ('1712345675','María Fernanda','Loor Intriago','maria.loor@example.com','0991112233'),
 ('0923456784','Carlos Andrés','Zambrano Vera','carlos.zambrano@example.com','0984445566'),
 ('1304567892','Lucía','Pazmiño Mero',NULL,'0967778899'),
 ('1203456783','José Luis','Cedeño Bravo','jose.cedeno@example.com','0991230001'),
 ('0912345675','Ana Gabriela','Moreira Vélez','ana.moreira@example.com','0991230002'),
 ('1309876546','Pedro Antonio','Macías Zambrano',NULL,'0991230003'),
 ('1706543210','Daniela','Suárez Ortiz','daniela.suarez@example.com','0991230004'),
 ('0801234568','Jorge Enrique','Quiñónez Cortez','jorge.quinonez@example.com','0991230005'),
 ('1104567894','Valeria','Jaramillo Torres','valeria.jaramillo@example.com','0991230006'),
 ('2303456129','Andrés','Chávez Aguilar',NULL,'0991230007');

INSERT INTO reserva (codigo, id_huesped, id_habitacion, fecha_entrada, fecha_salida, estado, num_huespedes) VALUES
 ('RES-0001', 1, 2, CURRENT_DATE + 2,  CURRENT_DATE + 5,   'confirmada', 1),
 ('RES-0002', 2, 4, CURRENT_DATE + 1,  CURRENT_DATE + 3,   'pendiente',  1),
 ('RES-0003', 1, 1, CURRENT_DATE-120,  CURRENT_DATE-117,   'finalizada', 1),
 ('RES-0004', 2, 5, CURRENT_DATE-110,  CURRENT_DATE-106,   'finalizada', 2),
 ('RES-0005', 3, 2, CURRENT_DATE-95,   CURRENT_DATE-92,    'finalizada', 2),
 ('RES-0006', 1, 7, CURRENT_DATE-80,   CURRENT_DATE-75,    'finalizada', 5),
 ('RES-0007', 4, 4, CURRENT_DATE-70,   CURRENT_DATE-68,    'finalizada', 3),
 ('RES-0008', 5, 9, CURRENT_DATE-60,   CURRENT_DATE-57,    'finalizada', 2),
 ('RES-0009', 1, 2, CURRENT_DATE-50,   CURRENT_DATE-48,    'finalizada', 2),
 ('RES-0010', 6, 3, CURRENT_DATE-45,   CURRENT_DATE-41,    'cancelada',  2),
 ('RES-0011', 2, 1, CURRENT_DATE-40,   CURRENT_DATE-37,    'finalizada', 1),
 ('RES-0012', 7, 8, CURRENT_DATE-35,   CURRENT_DATE-31,    'finalizada', 2),
 ('RES-0013', 1, 5, CURRENT_DATE-25,   CURRENT_DATE-22,    'finalizada', 3),
 ('RES-0014', 8, 4, CURRENT_DATE-20,   CURRENT_DATE-17,    'finalizada', 2),
 ('RES-0015', 3, 9, CURRENT_DATE-15,   CURRENT_DATE-12,    'finalizada', 2),
 ('RES-0016', 9, 7, CURRENT_DATE-10,   CURRENT_DATE-6,    'confirmada', 4),
 ('RES-0017',10, 2, CURRENT_DATE-5,    CURRENT_DATE-3,    'pendiente',  1),
 ('RES-0018', 4, 1, CURRENT_DATE-1,    CURRENT_DATE+2,    'confirmada', 1),
 ('RES-0019', 5, 9, CURRENT_DATE-2,    CURRENT_DATE+1,    'confirmada', 2),
 ('RES-0020', 6, 3, CURRENT_DATE+3,    CURRENT_DATE+6,    'confirmada', 2),
 ('RES-0021', 7, 3, CURRENT_DATE+10,   CURRENT_DATE+12,   'pendiente',  1),
 ('RES-0022', 8, 7, CURRENT_DATE+7,    CURRENT_DATE+10,   'confirmada', 4);

UPDATE reserva r
   SET total_estimado = (r.fecha_salida - r.fecha_entrada) * h.tarifa_noche
  FROM habitacion h
 WHERE h.id_habitacion = r.id_habitacion;

INSERT INTO servicio (nombre, precio) VALUES
 ('Desayuno',             6.50),
 ('Lavandería',           8.00),
 ('Minibar',              4.00),
 ('Parqueadero',          5.00),
 ('Traslado aeropuerto', 20.00),
 ('Cena a la habitación',12.00);

INSERT INTO consumo (id_reserva, id_servicio, cantidad, precio_unitario, subtotal, fecha)
SELECT r.id_reserva, s.id_servicio, c.cantidad, s.precio, s.precio * c.cantidad,
       r.fecha_entrada + TIME '20:00'
FROM (VALUES
  ('RES-0003','Desayuno',3), ('RES-0003','Parqueadero',3),
  ('RES-0004','Desayuno',8), ('RES-0004','Cena a la habitación',2),
  ('RES-0006','Desayuno',15),('RES-0006','Traslado aeropuerto',2),('RES-0006','Lavandería',2),
  ('RES-0008','Minibar',4),
  ('RES-0011','Desayuno',3), ('RES-0011','Lavandería',1),
  ('RES-0013','Desayuno',9), ('RES-0013','Minibar',3),
  ('RES-0014','Parqueadero',3),
  ('RES-0015','Desayuno',6), ('RES-0015','Traslado aeropuerto',1),
  ('RES-0018','Desayuno',1), ('RES-0018','Lavandería',1),
  ('RES-0019','Minibar',2),  ('RES-0019','Cena a la habitación',1)
) AS c(codigo, servicio, cantidad)
JOIN reserva  r ON r.codigo = c.codigo
JOIN servicio s ON s.nombre = c.servicio;

INSERT INTO factura (numero, id_reserva, id_huesped, fecha_emision, subtotal, descuento, iva, total, estado)
SELECT '001-001-' || lpad(row_number() OVER (ORDER BY r.id_reserva)::text, 9, '0'),
       r.id_reserva, r.id_huesped, r.fecha_salida + TIME '12:00',
       x.subtotal, 0, round(x.subtotal * 0.15, 2), round(x.subtotal * 1.15, 2), 'emitida'
FROM reserva r
CROSS JOIN LATERAL (
    SELECT r.total_estimado
         + COALESCE((SELECT sum(c.subtotal) FROM consumo c WHERE c.id_reserva = r.id_reserva), 0) AS subtotal
) x
WHERE r.estado = 'finalizada' AND r.codigo NOT IN ('RES-0014','RES-0015');

INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
SELECT f.id_factura, 'Hospedaje habitación ' || h.numero,
       r.fecha_salida - r.fecha_entrada, h.tarifa_noche, r.total_estimado
FROM factura f JOIN reserva r ON r.id_reserva = f.id_reserva
               JOIN habitacion h ON h.id_habitacion = r.id_habitacion;

INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
SELECT f.id_factura, s.nombre, c.cantidad, c.precio_unitario, c.subtotal
FROM factura f JOIN consumo c ON c.id_reserva = f.id_reserva
               JOIN servicio s ON s.id_servicio = c.id_servicio;

INSERT INTO pago (id_factura, monto, metodo, fecha_pago)
SELECT f.id_factura,
       CASE r.codigo WHEN 'RES-0009' THEN round(f.total / 2, 2)
                     WHEN 'RES-0012' THEN 100.00
                     ELSE f.total END,
       CASE WHEN f.id_factura % 3 = 0 THEN 'transferencia'
            WHEN f.id_factura % 3 = 1 THEN 'tarjeta' ELSE 'efectivo' END,
       f.fecha_emision
FROM factura f JOIN reserva r ON r.id_reserva = f.id_reserva
WHERE r.codigo <> 'RES-0013';

UPDATE factura f SET estado = 'pagada'
 WHERE (SELECT COALESCE(sum(p.monto),0) FROM pago p WHERE p.id_factura = f.id_factura) >= f.total;

INSERT INTO empleado (cedula, nombres, apellidos, cargo, telefono, fecha_ingreso) VALUES
 ('1219876503','Rosa Elena','Torrico Vera','administrador','0981110001', CURRENT_DATE-900),
 ('1302223332','Kevin','Alcívar Mendoza','recepcionista','0981110002', CURRENT_DATE-400),
 ('0924681356','Mónica','Palma Ruiz','recepcionista','0981110003', CURRENT_DATE-200),
 ('1713579249','Luis Alberto','Mero Cevallos','limpieza','0981110004', CURRENT_DATE-500),
 ('1201112222','Carmen','Vera Loor','limpieza','0981110005', CURRENT_DATE-150),
 ('0915554448','Héctor','Salazar Pin','mantenimiento','0981110006', CURRENT_DATE-300);

INSERT INTO usuario (id_empleado, nombre_usuario, clave_hash, rol, ultimo_acceso) VALUES
 (1, 'rtorrico', encode(sha256('Admin2026*'::bytea), 'hex'), 'administrador', now() - INTERVAL '1 day'),
 (2, 'kalcivar', encode(sha256('Recep2026*'::bytea), 'hex'), 'recepcionista', now() - INTERVAL '2 hours'),
 (3, 'mpalma',   encode(sha256('Recep2026#'::bytea), 'hex'), 'recepcionista', NULL);

INSERT INTO tarea_personal (id_empleado, id_habitacion, tipo, descripcion, fecha_programada, estado, fecha_completada) VALUES
 (4, 2,  'limpieza',      'Limpieza tras salida de RES-0009',  CURRENT_DATE-48, 'completada', (CURRENT_DATE-48) + TIME '15:00'),
 (5, 8,  'limpieza',      'Limpieza tras salida de RES-0012',  CURRENT_DATE-31, 'completada', (CURRENT_DATE-31) + TIME '14:30'),
 (6, 6,  'mantenimiento', 'Reparar aire acondicionado',        CURRENT_DATE-3,  'en_proceso', NULL),
 (4, 9,  'limpieza',      'Limpieza diaria suite 303',         CURRENT_DATE,    'pendiente',  NULL),
 (NULL, 1, 'limpieza',    'Limpieza diaria habitación 101',    CURRENT_DATE,    'pendiente',  NULL),
 (NULL, 4, 'limpieza',    'Preparar habitación para RES-0002', CURRENT_DATE,    'pendiente',  NULL),
 (NULL, 2, 'limpieza',    'Preparar habitación para RES-0001', CURRENT_DATE+1,  'pendiente',  NULL),
 (2, NULL, 'recepcion',   'Confirmar llegada de RES-0002',     CURRENT_DATE,    'pendiente',  NULL);

UPDATE habitacion SET ultima_limpieza = (CURRENT_DATE-48) + TIME '15:00' WHERE numero = '102';
UPDATE habitacion SET ultima_limpieza = (CURRENT_DATE-31) + TIME '14:30' WHERE numero = '302';

-- =====================================================================
-- FUNCIONES DEFINIDAS POR EL USUARIO (F01 - F10)
-- =====================================================================

-- =====================================================================
-- HOTEL EDIFICIO TORRICO - 01_funciones.sql
-- 10 Funciones Definidas por el Usuario (F01 - F10)
-- Base de datos: PostgreSQL (Supabase)
-- =====================================================================

-- ---------------------------------------------------------------------
-- F01: fn_validar_cedula(p_cedula VARCHAR) -> BOOLEAN
-- Valida una cédula ecuatoriana de 10 dígitos mediante módulo 10.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_validar_cedula(p_cedula VARCHAR)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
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

-- ---------------------------------------------------------------------
-- F02: fn_total_reserva(p_id_reserva INT) -> NUMERIC
-- Calcula el costo de hospedaje (noches * tarifa_noche) de una reserva.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_total_reserva(p_id_reserva INT)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total NUMERIC(10,2);
BEGIN
    SELECT (r.fecha_salida - r.fecha_entrada) * h.tarifa_noche
      INTO v_total
      FROM reserva r
      JOIN habitacion h ON h.id_habitacion = r.id_habitacion
     WHERE r.id_reserva = p_id_reserva;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la reserva con ID %.', p_id_reserva;
    END IF;

    RETURN ROUND(v_total, 2);
END;
$$;

-- ---------------------------------------------------------------------
-- F03: fn_habitacion_disponible(p_id_habitacion INT, p_entrada DATE, p_salida DATE) -> BOOLEAN
-- Indica si una habitación está libre y operativa en un rango de fechas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_habitacion_disponible(
    p_id_habitacion INT,
    p_entrada       DATE,
    p_salida        DATE
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_estado VARCHAR(20);
    v_cruce  BOOLEAN;
BEGIN
    IF p_salida <= p_entrada THEN
        RETURN FALSE;
    END IF;

    SELECT estado INTO v_estado
      FROM habitacion
     WHERE id_habitacion = p_id_habitacion;

    IF NOT FOUND OR v_estado = 'mantenimiento' THEN
        RETURN FALSE;
    END IF;

    SELECT EXISTS (
        SELECT 1
          FROM reserva r
         WHERE r.id_habitacion = p_id_habitacion
           AND r.estado IN ('pendiente', 'confirmada')
           AND daterange(r.fecha_entrada, r.fecha_salida, '[)')
               && daterange(p_entrada, p_salida, '[)')
    ) INTO v_cruce;

    RETURN NOT v_cruce;
END;
$$;

-- ---------------------------------------------------------------------
-- F04: fn_habitaciones_disponibles(p_entrada DATE, p_salida DATE, p_capacidad INT) -> TABLE
-- Lista habitaciones disponibles con capacidad suficiente y costo total.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_habitaciones_disponibles(
    p_entrada   DATE,
    p_salida    DATE,
    p_capacidad INT DEFAULT 1
)
RETURNS TABLE (
    id_habitacion INT,
    numero        VARCHAR(10),
    tipo          VARCHAR(20),
    capacidad     INT,
    tarifa_noche  NUMERIC(8,2),
    noches        INT,
    costo_estadia NUMERIC(10,2)
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_noches INT;
BEGIN
    IF p_salida <= p_entrada THEN
        RAISE EXCEPTION 'La fecha de salida (%) debe ser posterior a la entrada (%).', p_salida, p_entrada;
    END IF;

    v_noches := p_salida - p_entrada;

    RETURN QUERY
    SELECT h.id_habitacion,
           h.numero,
           h.tipo,
           h.capacidad,
           h.tarifa_noche,
           v_noches,
           ROUND(v_noches * h.tarifa_noche, 2) AS costo_estadia
      FROM habitacion h
     WHERE h.capacidad >= p_capacidad
       AND fn_habitacion_disponible(h.id_habitacion, p_entrada, p_salida)
     ORDER BY h.tarifa_noche ASC, h.numero ASC;
END;
$$;

-- ---------------------------------------------------------------------
-- F05: fn_total_consumos(p_id_reserva INT) -> NUMERIC
-- Suma los subtotales de servicios adicionales consumidos en una reserva.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_total_consumos(p_id_reserva INT)
RETURNS NUMERIC(10,2)
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(SUM(subtotal), 0.00)::NUMERIC(10,2)
      FROM consumo
     WHERE id_reserva = p_id_reserva;
$$;

-- ---------------------------------------------------------------------
-- F06: fn_porcentaje_descuento(p_id_huesped INT) -> NUMERIC
-- Devuelve el porcentaje de descuento según la categoría del huésped.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_porcentaje_descuento(p_id_huesped INT)
RETURNS NUMERIC(5,2)
LANGUAGE plpgsql
STABLE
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

-- ---------------------------------------------------------------------
-- F07: fn_calcular_iva(p_monto NUMERIC) -> NUMERIC
-- Calcula el IVA usando el porcentaje configurado en la tabla configuracion.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_calcular_iva(p_monto NUMERIC)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql
STABLE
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

-- ---------------------------------------------------------------------
-- F08: fn_tasa_ocupacion(p_inicio DATE, p_fin DATE) -> NUMERIC
-- Calcula el porcentaje de ocupación del hotel en un periodo dado.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_tasa_ocupacion(p_inicio DATE, p_fin DATE)
RETURNS NUMERIC(5,2)
LANGUAGE plpgsql
STABLE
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

-- ---------------------------------------------------------------------
-- F09: fn_generar_codigo_reserva() -> VARCHAR
-- Genera el siguiente código correlativo con formato RES-0000.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_generar_codigo_reserva()
RETURNS VARCHAR(12)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_max_num INT;
BEGIN
    SELECT COALESCE(
        MAX(substring(codigo FROM 'RES-([0-9]+)')::INT),
        0
    )
      INTO v_max_num
      FROM reserva
     WHERE codigo ~ '^RES-[0-9]+$';

    RETURN 'RES-' || lpad((v_max_num + 1)::TEXT, 4, '0');
END;
$$;

-- ---------------------------------------------------------------------
-- F10: fn_saldo_factura(p_id_factura INT) -> NUMERIC
-- Retorna el saldo pendiente de una factura (total menos pagos).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_saldo_factura(p_id_factura INT)
RETURNS NUMERIC(10,2)
LANGUAGE plpgsql
STABLE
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

-- =====================================================================
-- DISPARADORES / TRIGGERS (T01 - T10)
-- =====================================================================

-- =====================================================================
-- HOTEL EDIFICIO TORRICO - 02_disparadores.sql
-- 10 Disparadores (Triggers) y sus funciones asociadas (T01 - T10)
-- Base de datos: PostgreSQL (Supabase)
-- Prerrequisito: Haber ejecutado 01_funciones.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- T01: trg_huesped_validar_cedula (BEFORE INSERT OR UPDATE ON huesped)
-- Valida la cédula ecuatoriana usando F01 y normaliza el correo.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_huesped_validar_cedula()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_huesped_validar_cedula ON huesped;
CREATE TRIGGER trg_huesped_validar_cedula
    BEFORE INSERT OR UPDATE ON huesped
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_huesped_validar_cedula();

-- ---------------------------------------------------------------------
-- T02: trg_reserva_validar_reglas (BEFORE INSERT ON reserva)
-- Valida fecha no pasada, máximo de noches, habitación operativa y capacidad.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_reserva_validar_reglas()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_reserva_validar_reglas ON reserva;
CREATE TRIGGER trg_reserva_validar_reglas
    BEFORE INSERT ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_validar_reglas();

-- ---------------------------------------------------------------------
-- T03: trg_reserva_completar_datos (BEFORE INSERT OR UPDATE OF fecha_entrada, fecha_salida ON reserva)
-- Genera código automático si viene vacío (F09) y recalcula total_estimado.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_reserva_completar_datos()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_tarifa NUMERIC(8,2);
BEGIN
    IF TG_OP = 'INSERT' AND (NEW.codigo IS NULL OR btrim(NEW.codigo) = '') THEN
        NEW.codigo := fn_generar_codigo_reserva();
    END IF;

    SELECT tarifa_noche INTO v_tarifa
      FROM habitacion
     WHERE id_habitacion = NEW.id_habitacion;

    NEW.total_estimado := ROUND((NEW.fecha_salida - NEW.fecha_entrada) * v_tarifa, 2);
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_reserva_completar_datos ON reserva;
CREATE TRIGGER trg_reserva_completar_datos
    BEFORE INSERT OR UPDATE OF fecha_entrada, fecha_salida, id_habitacion ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_completar_datos();

-- ---------------------------------------------------------------------
-- T04: trg_habitacion_historial_estado (AFTER UPDATE OF estado ON habitacion)
-- Registra cada cambio de estado en historial_estado_habitacion.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_habitacion_historial_estado()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.estado IS DISTINCT FROM NEW.estado THEN
        INSERT INTO historial_estado_habitacion (
            id_habitacion, estado_anterior, estado_nuevo, usuario
        ) VALUES (
            NEW.id_habitacion, OLD.estado, NEW.estado, current_user
        );
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_habitacion_historial_estado ON habitacion;
CREATE TRIGGER trg_habitacion_historial_estado
    AFTER UPDATE OF estado ON habitacion
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_habitacion_historial_estado();

-- ---------------------------------------------------------------------
-- T05: trg_reserva_finalizada_limpieza (AFTER UPDATE OF estado ON reserva)
-- Crea automáticamente una tarea de limpieza al finalizar una reserva.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_reserva_finalizada_limpieza()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_reserva_finalizada_limpieza ON reserva;
CREATE TRIGGER trg_reserva_finalizada_limpieza
    AFTER UPDATE OF estado ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_finalizada_limpieza();

-- ---------------------------------------------------------------------
-- T06: trg_reserva_proteger_cerradas (BEFORE UPDATE OR DELETE ON reserva)
-- Impide modificar reservas cerradas o eliminar reservas facturadas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_reserva_proteger_cerradas()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_reserva_proteger_cerradas ON reserva;
CREATE TRIGGER trg_reserva_proteger_cerradas
    BEFORE UPDATE OR DELETE ON reserva
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_reserva_proteger_cerradas();

-- ---------------------------------------------------------------------
-- T07: trg_auditoria_huesped (AFTER INSERT OR UPDATE OR DELETE ON huesped)
-- Registra en la tabla auditoria las operaciones sobre huesped en JSONB.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_auditoria_huesped()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO auditoria (tabla, operacion, id_registro, datos_anteriores, datos_nuevos, usuario)
        VALUES ('huesped', 'INSERT', NEW.id_huesped, NULL, to_jsonb(NEW), current_user);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO auditoria (tabla, operacion, id_registro, datos_anteriores, datos_nuevos, usuario)
        VALUES ('huesped', 'UPDATE', NEW.id_huesped, to_jsonb(OLD), to_jsonb(NEW), current_user);
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO auditoria (tabla, operacion, id_registro, datos_anteriores, datos_nuevos, usuario)
        VALUES ('huesped', 'DELETE', OLD.id_huesped, to_jsonb(OLD), NULL, current_user);
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_auditoria_huesped ON huesped;
CREATE TRIGGER trg_auditoria_huesped
    AFTER INSERT OR UPDATE OR DELETE ON huesped
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_auditoria_huesped();

-- ---------------------------------------------------------------------
-- T08: trg_consumo_completar (BEFORE INSERT ON consumo)
-- Toma precio vigente del servicio, calcula subtotal y valida reserva confirmada.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_consumo_completar()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_consumo_completar ON consumo;
CREATE TRIGGER trg_consumo_completar
    BEFORE INSERT ON consumo
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_consumo_completar();

-- ---------------------------------------------------------------------
-- T09: trg_pago_actualizar_factura (AFTER INSERT ON pago)
-- Impide pagos en facturas anuladas o por encima del saldo; marca pagada.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_pago_actualizar_factura()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_pago_actualizar_factura ON pago;
CREATE TRIGGER trg_pago_actualizar_factura
    AFTER INSERT ON pago
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_pago_actualizar_factura();

-- ---------------------------------------------------------------------
-- T10: trg_tarea_completada (BEFORE UPDATE OF estado ON tarea_personal)
-- Registra fecha_completada y actualiza ultima_limpieza de la habitación.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_tarea_completada()
RETURNS TRIGGER
LANGUAGE plpgsql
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

DROP TRIGGER IF EXISTS trg_tarea_completada ON tarea_personal;
CREATE TRIGGER trg_tarea_completada
    BEFORE UPDATE OF estado ON tarea_personal
    FOR EACH ROW
    EXECUTE FUNCTION fn_trg_tarea_completada();

-- =====================================================================
-- CURSORES EXPLICITOS (C01 - C10)
-- =====================================================================

-- =====================================================================
-- HOTEL EDIFICIO TORRICO - 03_cursores.sql
-- 10 Procesos con Cursores Explícitos en PL/pgSQL (C01 - C10)
-- Base de datos: PostgreSQL (Supabase)
-- Nota: Devuelven tablas de resultados para evidenciar cada fila en Supabase.
-- =====================================================================

-- ---------------------------------------------------------------------
-- C01: cur_actualizar_categoria_huespedes()
-- Recorre huéspedes, cuenta reservas finalizadas y actualiza categoría.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_actualizar_categoria_huespedes()
RETURNS TABLE (
    id_huesped         INT,
    huesped            TEXT,
    reservas_finaliz   INT,
    categoria_anterior VARCHAR(15),
    categoria_nueva    VARCHAR(15),
    actualizado        BOOLEAN
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C02: cur_cerrar_reservas_vencidas()
-- Finaliza reservas confirmadas cuya salida ya pasó y cancela pendientes vencidas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_cerrar_reservas_vencidas()
RETURNS TABLE (
    codigo          VARCHAR(12),
    fecha_salida    DATE,
    estado_anterior VARCHAR(20),
    estado_nuevo    VARCHAR(20),
    accion          TEXT
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C03: cur_asignar_tareas_limpieza()
-- Asigna tareas de limpieza sin responsable al empleado con menor carga.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_asignar_tareas_limpieza()
RETURNS TABLE (
    id_tarea      INT,
    habitacion    VARCHAR(10),
    descripcion   VARCHAR(200),
    asignado_a    TEXT,
    carga_actual  INT
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C04: cur_estado_cuenta_huesped(p_cedula VARCHAR)
-- Recorre facturas y pagos en orden cronológico calculando saldo acumulado.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_estado_cuenta_huesped(p_cedula VARCHAR)
RETURNS TABLE (
    fecha_movimiento TIMESTAMP,
    tipo_movimiento  TEXT,
    referencia       TEXT,
    cargo            NUMERIC(10,2),
    abono            NUMERIC(10,2),
    saldo_acumulado  NUMERIC(10,2)
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C05: cur_detectar_inconsistencias_habitaciones()
-- Compara el estado registrado de cada habitación frente a reservas activas hoy.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_detectar_inconsistencias_habitaciones()
RETURNS TABLE (
    numero_habitacion VARCHAR(10),
    estado_actual     VARCHAR(20),
    reserva_activa    VARCHAR(12),
    diagnostico       TEXT
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C06: cur_facturar_reservas_pendientes()
-- Factura por lotes las reservas finalizadas sin factura vigente.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_facturar_reservas_pendientes()
RETURNS TABLE (
    codigo_reserva VARCHAR(12),
    numero_factura VARCHAR(17),
    total_factura  NUMERIC(10,2),
    resultado      TEXT
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C07: cur_reubicar_reservas(p_numero_hab VARCHAR)
-- Reubica reservas futuras de una habitación hacia otras libres del mismo tipo.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_reubicar_reservas(p_numero_hab VARCHAR)
RETURNS TABLE (
    codigo_reserva   VARCHAR(12),
    habitacion_orig  VARCHAR(10),
    habitacion_nueva VARCHAR(10),
    estado_proceso   TEXT
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C08: cur_distribuir_pago(p_cedula VARCHAR, p_monto NUMERIC, p_metodo VARCHAR)
-- Reparte un abono entre las facturas pendientes de un huésped, de la más antigua a la más nueva.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_distribuir_pago(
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

-- ---------------------------------------------------------------------
-- C09: cur_ingresos_mensuales(p_anio INT)
-- Calcula ingresos facturados por mes y su variación frente al mes anterior.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_ingresos_mensuales(p_anio INT)
RETURNS TABLE (
    mes              INT,
    nombre_mes       TEXT,
    total_facturado  NUMERIC(10,2),
    variacion_monto  NUMERIC(10,2),
    variacion_pct    NUMERIC(6,2)
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- C10: cur_cierre_mensual(p_anio INT, p_mes INT)
-- Prorratea noches e ingresos de reservas que cruzan límites del mes indicado.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cur_cierre_mensual(p_anio INT, p_mes INT)
RETURNS TABLE (
    codigo_reserva      VARCHAR(12),
    habitacion          VARCHAR(10),
    noches_en_mes       INT,
    tarifa_noche        NUMERIC(8,2),
    ingreso_prorrateado NUMERIC(10,2),
    acumulado_mes       NUMERIC(10,2)
)
LANGUAGE plpgsql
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

-- =====================================================================
-- VISTAS / VIEWS (V01 - V10)
-- =====================================================================

-- =====================================================================
-- HOTEL EDIFICIO TORRICO - 04_vistas.sql
-- 10 Vistas SQL para consultas operativas y reportes (V01 - V10)
-- Base de datos: PostgreSQL (Supabase)
-- =====================================================================

-- ---------------------------------------------------------------------
-- V01: vw_reservas_detalle
-- Consolida cada reserva con datos del huésped, habitación, noches y total.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_reservas_detalle AS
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

-- ---------------------------------------------------------------------
-- V02: vw_habitaciones_hoy
-- Muestra el estado operativo real de cada habitación al día de hoy.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_habitaciones_hoy AS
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

-- ---------------------------------------------------------------------
-- V03: vw_ocupacion_mensual
-- Resume cantidad de reservas y noches vendidas por mes y año.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_ocupacion_mensual AS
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

-- ---------------------------------------------------------------------
-- V04: vw_ingresos_mensuales
-- Consolida subtotal, descuento, IVA, total facturado y total cobrado por mes.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_ingresos_mensuales AS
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

-- ---------------------------------------------------------------------
-- V05: vw_huespedes_frecuentes
-- Ranking de huéspedes por estadías finalizadas, noches y gasto facturado.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_huespedes_frecuentes AS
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

-- ---------------------------------------------------------------------
-- V06: vw_facturas_pendientes
-- Lista facturas emitidas con saldo por cobrar y días transcurridos.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_facturas_pendientes AS
SELECT f.id_factura,
       f.numero,
       f.fecha_emision::DATE AS fecha_emision,
       (CURRENT_DATE - f.fecha_emision::DATE) AS dias_antiguedad,
       r.codigo AS codigo_reserva,
       hu.cedula,
       hu.nombres || ' ' || hu.apellidos AS huesped,
       f.total,
       COALESCE(SUM(p.monto), 0.00) AS abonado,
       ROUND(f.total - COALESCE(SUM(p.monto), 0.00), 2) AS saldo_pendiente
  FROM factura f
  JOIN reserva r ON r.id_reserva = f.id_reserva
  JOIN huesped hu ON hu.id_huesped = f.id_huesped
  LEFT JOIN pago p ON p.id_factura = f.id_factura
 WHERE f.estado = 'emitida'
 GROUP BY f.id_factura, f.numero, f.fecha_emision, r.codigo, hu.cedula, hu.nombres, hu.apellidos, f.total
HAVING ROUND(f.total - COALESCE(SUM(p.monto), 0.00), 2) > 0
 ORDER BY f.fecha_emision ASC;

-- ---------------------------------------------------------------------
-- V07: vw_tareas_pendientes
-- Muestra las tareas abiertas (pendientes o en proceso) del personal.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_tareas_pendientes AS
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

-- ---------------------------------------------------------------------
-- V08: vw_ranking_servicios
-- Ordena los servicios adicionales por demanda e ingresos generados.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_ranking_servicios AS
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

-- ---------------------------------------------------------------------
-- V09: vw_movimientos_hoy
-- Llegadas (check-in) y salidas (check-out) previstas para la fecha actual.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_movimientos_hoy AS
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

-- ---------------------------------------------------------------------
-- V10: vw_historial_habitaciones
-- Presenta los cambios de estado registrados en historial_estado_habitacion.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_historial_habitaciones AS
SELECT he.id_historial,
       h.numero AS habitacion,
       h.tipo,
       he.estado_anterior,
       he.estado_nuevo,
       he.usuario,
       he.fecha_cambio
  FROM historial_estado_habitacion he
  JOIN habitacion h ON h.id_habitacion = he.id_habitacion
 ORDER BY he.fecha_cambio DESC, he.id_historial DESC;

-- =====================================================================
-- PROCEDIMIENTOS ALMACENADOS (P01 - P10)
-- =====================================================================

-- =====================================================================
-- HOTEL EDIFICIO TORRICO - 05_procedimientos.sql
-- 10 Procedimientos Almacenados en PL/pgSQL (P01 - P10)
-- Base de datos: PostgreSQL (Supabase)
-- Prerrequisito: Haber ejecutado 01_funciones.sql y 02_disparadores.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- P01: sp_registrar_huesped
-- Registra un huésped nuevo verificando que la cédula no exista.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_huesped(
    p_cedula    VARCHAR,
    p_nombres   VARCHAR,
    p_apellidos VARCHAR,
    p_correo    VARCHAR,
    p_telefono  VARCHAR
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM huesped WHERE cedula = p_cedula) THEN
        RAISE EXCEPTION 'Ya existe un huésped registrado con la cédula %.', p_cedula;
    END IF;

    INSERT INTO huesped (cedula, nombres, apellidos, correo, telefono)
    VALUES (p_cedula, p_nombres, p_apellidos, p_correo, p_telefono);
END;
$$;

-- ---------------------------------------------------------------------
-- P02: sp_registrar_reserva
-- Valida huésped, habitación y disponibilidad, y crea la reserva.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_reserva(
    p_cedula      VARCHAR,
    p_numero_hab  VARCHAR,
    p_entrada     DATE,
    p_salida      DATE,
    p_personas    INT,
    INOUT p_codigo VARCHAR DEFAULT NULL
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P03: sp_confirmar_reserva
-- Cambia el estado de una reserva de 'pendiente' a 'confirmada'.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_confirmar_reserva(p_codigo VARCHAR)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P04: sp_cancelar_reserva
-- Cancela una reserva activa siempre que no tenga factura vigente.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_cancelar_reserva(p_codigo VARCHAR)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P05: sp_checkout_reserva
-- Finaliza la estadía confirmada y libera la habitación (dispara T05).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_checkout_reserva(p_codigo VARCHAR)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P06: sp_registrar_consumo
-- Registra un servicio adicional consumido en una reserva confirmada.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_consumo(
    p_codigo_reserva VARCHAR,
    p_servicio       VARCHAR,
    p_cantidad       INT
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P07: sp_generar_factura
-- Crea factura y detalles (hospedaje + consumos) aplicando descuento e IVA.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_generar_factura(
    p_codigo_reserva VARCHAR,
    INOUT p_numero   VARCHAR DEFAULT NULL
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P08: sp_registrar_pago
-- Registra un pago sobre una factura identificándola por su número.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_pago(
    p_numero_factura VARCHAR,
    p_monto          NUMERIC,
    p_metodo         VARCHAR
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P09: sp_anular_factura
-- Anula una factura emitida siempre que no registre pagos.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_anular_factura(
    p_numero_factura VARCHAR,
    p_motivo         VARCHAR
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- P10: sp_enviar_mantenimiento
-- Cambia la habitación a 'mantenimiento' y crea la tarea al técnico disponible.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_enviar_mantenimiento(
    p_numero_hab  VARCHAR,
    p_descripcion VARCHAR
)
LANGUAGE plpgsql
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

-- ---------------------------------------------------------------------
-- FIN DE LA INSTALACION COMPLETA
-- ---------------------------------------------------------------------
COMMIT;