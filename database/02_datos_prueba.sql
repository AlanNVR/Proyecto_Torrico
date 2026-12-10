-- =====================================================================
-- 04_datos_extension.sql
-- Datos de prueba para la extensión del esquema (semana 7).
-- Ejecutar UNA sola vez, después de 03_extension_esquema.sql y ANTES de
-- crear los disparadores (02_disparadores.sql), porque aquí se cargan
-- reservas con fechas pasadas que los disparadores ya no permitirían.
-- Las fechas son relativas a CURRENT_DATE para que los datos sigan
-- siendo coherentes el día que se ejecuten.
-- =====================================================================

-- Parámetros del sistema
INSERT INTO configuracion (clave, valor, descripcion) VALUES
 ('iva_porcentaje',        15.00, 'Porcentaje de IVA vigente en Ecuador'),
 ('descuento_frecuente',    5.00, 'Descuento (%) para huéspedes frecuentes'),
 ('descuento_vip',         10.00, 'Descuento (%) para huéspedes VIP'),
 ('umbral_frecuente',       3.00, 'Reservas finalizadas para ser huésped frecuente'),
 ('umbral_vip',             5.00, 'Reservas finalizadas para ser huésped VIP'),
 ('max_noches',            30.00, 'Estadía máxima permitida por reserva');

-- Habitaciones adicionales (ids 7, 8 y 9)
INSERT INTO habitacion (numero, tipo, capacidad, tarifa_noche, estado) VALUES
 ('301','familiar',6,110.00,'disponible'),
 ('302','doble',   2, 40.00,'ocupada'),       -- marcada ocupada sin reserva en curso (inconsistencia a detectar)
 ('303','suite',   4, 95.00,'ocupada');

-- Huéspedes adicionales (ids 4 a 10), cédulas con dígito verificador válido
INSERT INTO huesped (cedula, nombres, apellidos, correo, telefono) VALUES
 ('1203456783','José Luis','Cedeño Bravo','jose.cedeno@example.com','0991230001'),
 ('0912345675','Ana Gabriela','Moreira Vélez','ana.moreira@example.com','0991230002'),
 ('1309876546','Pedro Antonio','Macías Zambrano',NULL,'0991230003'),
 ('1706543210','Daniela','Suárez Ortiz','daniela.suarez@example.com','0991230004'),
 ('0801234568','Jorge Enrique','Quiñónez Cortez','jorge.quinonez@example.com','0991230005'),
 ('1104567894','Valeria','Jaramillo Torres','valeria.jaramillo@example.com','0991230006'),
 ('2303456129','Andrés','Chávez Aguilar',NULL,'0991230007');

-- Reservas: históricas, en curso y futuras (ids 3 a 22)
INSERT INTO reserva (codigo, id_huesped, id_habitacion, fecha_entrada, fecha_salida, estado, num_huespedes) VALUES
 ('RES-0003', 1, 1, CURRENT_DATE-120, CURRENT_DATE-117, 'finalizada', 1),
 ('RES-0004', 2, 5, CURRENT_DATE-110, CURRENT_DATE-106, 'finalizada', 2),
 ('RES-0005', 3, 2, CURRENT_DATE-95,  CURRENT_DATE-92,  'finalizada', 2),
 ('RES-0006', 1, 7, CURRENT_DATE-80,  CURRENT_DATE-75,  'finalizada', 5),
 ('RES-0007', 4, 4, CURRENT_DATE-70,  CURRENT_DATE-68,  'finalizada', 3),
 ('RES-0008', 5, 9, CURRENT_DATE-60,  CURRENT_DATE-57,  'finalizada', 2),
 ('RES-0009', 1, 2, CURRENT_DATE-50,  CURRENT_DATE-48,  'finalizada', 2),
 ('RES-0010', 6, 3, CURRENT_DATE-45,  CURRENT_DATE-41,  'cancelada',  2),
 ('RES-0011', 2, 1, CURRENT_DATE-40,  CURRENT_DATE-37,  'finalizada', 1),
 ('RES-0012', 7, 8, CURRENT_DATE-35,  CURRENT_DATE-31,  'finalizada', 2),
 ('RES-0013', 1, 5, CURRENT_DATE-25,  CURRENT_DATE-22,  'finalizada', 3),
 ('RES-0014', 8, 4, CURRENT_DATE-20,  CURRENT_DATE-17,  'finalizada', 2),   -- sin factura
 ('RES-0015', 3, 9, CURRENT_DATE-15,  CURRENT_DATE-12,  'finalizada', 2),   -- sin factura
 ('RES-0016', 9, 7, CURRENT_DATE-10,  CURRENT_DATE-6,   'confirmada', 4),   -- vencida, sin cerrar
 ('RES-0017',10, 2, CURRENT_DATE-5,   CURRENT_DATE-3,   'pendiente',  1),   -- nunca se confirmó
 ('RES-0018', 4, 1, CURRENT_DATE-1,   CURRENT_DATE+2,   'confirmada', 1),   -- en curso (hab. 101 figura disponible)
 ('RES-0019', 5, 9, CURRENT_DATE-2,   CURRENT_DATE+1,   'confirmada', 2),   -- en curso
 ('RES-0020', 6, 3, CURRENT_DATE+3,   CURRENT_DATE+6,   'confirmada', 2),   -- futura en hab. 103
 ('RES-0021', 7, 3, CURRENT_DATE+10,  CURRENT_DATE+12,  'pendiente',  1),   -- futura en hab. 103
 ('RES-0022', 8, 7, CURRENT_DATE+7,   CURRENT_DATE+10,  'confirmada', 4);

-- Total estimado de todas las reservas (noches x tarifa)
UPDATE reserva r
   SET total_estimado = (r.fecha_salida - r.fecha_entrada) * h.tarifa_noche
  FROM habitacion h
 WHERE h.id_habitacion = r.id_habitacion;

-- Servicios adicionales
INSERT INTO servicio (nombre, precio) VALUES
 ('Desayuno',             6.50),
 ('Lavandería',           8.00),
 ('Minibar',              4.00),
 ('Parqueadero',          5.00),
 ('Traslado aeropuerto', 20.00),
 ('Cena a la habitación',12.00);

-- Consumos (fecha dentro de la estadía)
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

-- Facturas de las reservas finalizadas (excepto RES-0014 y RES-0015)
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

-- Detalle de factura: línea de hospedaje + una línea por consumo
INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
SELECT f.id_factura, 'Hospedaje habitación ' || h.numero,
       r.fecha_salida - r.fecha_entrada, h.tarifa_noche, r.total_estimado
FROM factura f JOIN reserva r ON r.id_reserva = f.id_reserva
               JOIN habitacion h ON h.id_habitacion = r.id_habitacion;

INSERT INTO detalle_factura (id_factura, descripcion, cantidad, precio_unitario, subtotal)
SELECT f.id_factura, s.nombre, c.cantidad, c.precio_unitario, c.subtotal
FROM factura f JOIN consumo c ON c.id_reserva = f.id_reserva
               JOIN servicio s ON s.id_servicio = c.id_servicio;

-- Pagos: completos en la mayoría; parciales o nulos para generar saldos
INSERT INTO pago (id_factura, monto, metodo, fecha_pago)
SELECT f.id_factura,
       CASE r.codigo WHEN 'RES-0009' THEN round(f.total / 2, 2)
                     WHEN 'RES-0012' THEN 100.00
                     ELSE f.total END,
       CASE WHEN f.id_factura % 3 = 0 THEN 'transferencia'
            WHEN f.id_factura % 3 = 1 THEN 'tarjeta' ELSE 'efectivo' END,
       f.fecha_emision
FROM factura f JOIN reserva r ON r.id_reserva = f.id_reserva
WHERE r.codigo <> 'RES-0013';                       -- RES-0013 queda sin pagar

UPDATE factura f SET estado = 'pagada'
 WHERE (SELECT COALESCE(sum(p.monto),0) FROM pago p WHERE p.id_factura = f.id_factura) >= f.total;

-- Personal (ids 1 a 6)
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

-- Tareas del personal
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
