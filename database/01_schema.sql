-- Ejecutar dentro de la base de datos hotel_torrico, creada previamente.
-- Este script crea únicamente las tablas, relaciones y restricciones.
CREATE TABLE habitacion (
    id_habitacion SERIAL PRIMARY KEY,
    numero        VARCHAR(10) NOT NULL UNIQUE,
    tipo          VARCHAR(20) NOT NULL,
    capacidad     INT NOT NULL,
    tarifa_noche  NUMERIC(8,2) NOT NULL,
    estado        VARCHAR(20) NOT NULL DEFAULT 'disponible'
);

CREATE TABLE huesped (
    id_huesped SERIAL PRIMARY KEY,
    cedula     VARCHAR(10) NOT NULL UNIQUE,
    nombres    VARCHAR(80) NOT NULL,
    apellidos  VARCHAR(80) NOT NULL,
    correo     VARCHAR(120),
    telefono   VARCHAR(15) NOT NULL
);

CREATE TABLE reserva (
    id_reserva    SERIAL PRIMARY KEY,
    codigo        VARCHAR(12) NOT NULL UNIQUE,
    id_huesped    INT NOT NULL REFERENCES huesped(id_huesped),
    id_habitacion INT NOT NULL REFERENCES habitacion(id_habitacion),
    fecha_entrada DATE NOT NULL,
    fecha_salida  DATE NOT NULL,
    estado        VARCHAR(20) NOT NULL DEFAULT 'pendiente',
    CHECK (fecha_salida > fecha_entrada)
);

-- La extensión btree_gist permite usar una columna entera (id_habitacion)
-- en un índice GiST; viene con postgresql-contrib y en el instalador de Windows.
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Integridad en la propia base: dos reservas activas (pendiente o confirmada)
-- de la misma habitación no pueden solaparse en las fechas.
ALTER TABLE reserva ADD CONSTRAINT reserva_sin_solape
    EXCLUDE USING gist (
        id_habitacion WITH =,
        daterange(fecha_entrada, fecha_salida, '[)') WITH &&
    )
    WHERE (estado IN ('pendiente', 'confirmada'));