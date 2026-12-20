-- Solo sobre la base vacía inicializada por el ejecutor funcional.
BEGIN;
SET LOCAL search_path = torrico, extensions;
DO $$
BEGIN
    IF right(current_database(), 8) <> '_pruebas' OR EXISTS (SELECT 1 FROM usuario)
       OR EXISTS (SELECT 1 FROM huesped) OR EXISTS (SELECT 1 FROM reserva) THEN
        RAISE EXCEPTION 'Solo para instalaciones descartables vacías de pruebas.';
    END IF;
END $$;
TRUNCATE reserva, habitacion, huesped, empleado, auditoria RESTART IDENTITY CASCADE;

INSERT INTO habitacion (numero, tipo, capacidad, tarifa_noche, estado) VALUES
 ('101', 'simple', 1, 25, 'disponible'), ('102', 'simple', 2, 40, 'disponible'),
 ('103', 'doble', 2, 40, 'disponible'), ('201', 'simple', 2, 55, 'disponible'),
 ('202', 'suite', 2, 90, 'disponible'), ('203', 'simple', 1, 25, 'mantenimiento');

INSERT INTO huesped (cedula, nombres, apellidos, telefono) VALUES
 ('1712345675', 'María', 'Loor', '0991112233'), ('0923456784', 'Carlos', 'Zambrano', '0984445566'),
 ('1304567892', 'Lucía', 'Pazmiño', '0967778899');

INSERT INTO reserva (codigo, id_huesped, id_habitacion, fecha_entrada, fecha_salida, estado) VALUES
 ('RES-0001', 1, 2, CURRENT_DATE+2, CURRENT_DATE+5, 'confirmada'),
 ('RES-0002', 2, 4, CURRENT_DATE+1, CURRENT_DATE+3, 'pendiente');

INSERT INTO empleado (cedula, nombres, apellidos, cargo) VALUES
 ('1219876503', 'Prueba', 'Administración', 'administrador'),
 ('1302223332', 'Prueba', 'Recepción', 'recepcionista'),
 ('1713579249', 'Prueba', 'Limpieza', 'limpieza');

INSERT INTO usuario (id_empleado, nombre_usuario, clave_hash, rol) VALUES
 (1, 'prueba_admin', encode(sha256('PruebasTorrico2026'::bytea), 'hex'), 'administrador'),
 (2, 'prueba_recepcion', encode(sha256('PruebasTorrico2026'::bytea), 'hex'), 'recepcionista'),
 (3, 'prueba_personal', encode(sha256('PruebasTorrico2026'::bytea), 'hex'), 'personal');
COMMIT;
