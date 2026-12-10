-- =====================================================================
-- 03_extension_esquema.sql
-- Hotel Edificio Torrico - Extensión del esquema (semana 7)
-- Ejecutar DESPUÉS de 01_schema.sql y 02_datos_prueba.sql.
-- Incorpora las tablas de los requisitos pendientes:
--   RF-03 historial de cambios de estado de habitaciones
--   RF-06 usuarios y roles del personal
--   RF-07 facturación, detalle y pagos
--   RF-09 labores del personal
--   RNF-03 restricciones CHECK que faltaban en el esquema
-- =====================================================================

-- ---------------------------------------------------------------
-- 1. Restricciones que faltaban en las tablas existentes (RNF-03)
-- ---------------------------------------------------------------
ALTER TABLE habitacion
    ADD CONSTRAINT habitacion_tipo_chk
        CHECK (tipo IN ('simple','doble','triple','suite','familiar')),
    ADD CONSTRAINT habitacion_estado_chk
        CHECK (estado IN ('disponible','ocupada','mantenimiento')),
    ADD CONSTRAINT habitacion_capacidad_chk
        CHECK (capacidad BETWEEN 1 AND 10),
    ADD CONSTRAINT habitacion_tarifa_chk
        CHECK (tarifa_noche > 0 AND tarifa_noche <= 9999.99);

ALTER TABLE reserva
    ADD CONSTRAINT reserva_estado_chk
        CHECK (estado IN ('pendiente','confirmada','cancelada','finalizada'));

-- ---------------------------------------------------------------
-- 2. Columnas nuevas en las tablas existentes
-- ---------------------------------------------------------------
ALTER TABLE habitacion
    ADD COLUMN ultima_limpieza TIMESTAMP;

ALTER TABLE huesped
    ADD COLUMN categoria      VARCHAR(15) NOT NULL DEFAULT 'regular'
        CHECK (categoria IN ('regular','frecuente','vip')),
    ADD COLUMN fecha_registro TIMESTAMP NOT NULL DEFAULT now();

ALTER TABLE reserva
    ADD COLUMN num_huespedes  INT NOT NULL DEFAULT 1 CHECK (num_huespedes BETWEEN 1 AND 10),
    ADD COLUMN total_estimado NUMERIC(10,2),
    ADD COLUMN fecha_registro TIMESTAMP NOT NULL DEFAULT now();

-- ---------------------------------------------------------------
-- 3. Parámetros del sistema (IVA, descuentos)
-- ---------------------------------------------------------------
CREATE TABLE configuracion (
    clave       VARCHAR(40) PRIMARY KEY,
    valor       NUMERIC(10,2) NOT NULL,
    descripcion VARCHAR(150)
);

-- ---------------------------------------------------------------
-- 4. Personal, usuarios y roles (RF-06, RF-09)
-- ---------------------------------------------------------------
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
    id_empleado      INT REFERENCES empleado(id_empleado),      -- NULL = sin asignar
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

-- ---------------------------------------------------------------
-- 5. Servicios adicionales y consumos de la estadía
-- ---------------------------------------------------------------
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

-- ---------------------------------------------------------------
-- 6. Facturación y pagos (RF-07)
-- ---------------------------------------------------------------
CREATE TABLE factura (
    id_factura    SERIAL PRIMARY KEY,
    numero        VARCHAR(17) NOT NULL UNIQUE,          -- 001-001-000000001
    id_reserva    INT NOT NULL REFERENCES reserva(id_reserva),
    id_huesped    INT NOT NULL REFERENCES huesped(id_huesped),
    fecha_emision TIMESTAMP NOT NULL DEFAULT now(),
    subtotal      NUMERIC(10,2) NOT NULL DEFAULT 0,
    descuento     NUMERIC(10,2) NOT NULL DEFAULT 0,
    iva           NUMERIC(10,2) NOT NULL DEFAULT 0,
    total         NUMERIC(10,2) NOT NULL DEFAULT 0,
    estado        VARCHAR(10) NOT NULL DEFAULT 'emitida'
        CHECK (estado IN ('emitida','pagada','anulada')),
    motivo_anulacion VARCHAR(200)
);
-- Una reserva solo puede tener una factura vigente (no anulada)
CREATE UNIQUE INDEX factura_reserva_vigente_uk
    ON factura(id_reserva) WHERE estado <> 'anulada';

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

-- ---------------------------------------------------------------
-- 7. Historial y auditoría (RF-03, riesgo R5)
-- ---------------------------------------------------------------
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

-- ---------------------------------------------------------------
-- 8. Índices de apoyo para reportes
-- ---------------------------------------------------------------
CREATE INDEX reserva_fechas_idx   ON reserva(fecha_entrada, fecha_salida);
CREATE INDEX consumo_reserva_idx  ON consumo(id_reserva);
CREATE INDEX pago_factura_idx     ON pago(id_factura);
CREATE INDEX tarea_estado_idx     ON tarea_personal(estado, fecha_programada);
