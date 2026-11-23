-- Datos de prueba (cédulas con dígito verificador válido)
INSERT INTO habitacion (numero, tipo, capacidad, tarifa_noche, estado) VALUES
 ('101','simple',1, 25.00,'disponible'),
 ('102','doble', 2, 40.00,'disponible'),
 ('103','doble', 2, 40.00,'disponible'),
 ('201','triple',3, 55.00,'disponible'),
 ('202','suite', 4, 90.00,'disponible'),
 ('203','simple',1, 25.00,'mantenimiento');

INSERT INTO huesped (cedula, nombres, apellidos, correo, telefono) VALUES
 ('1712345675','María Fernanda','Loor Intriago','maria.loor@example.com','0991112233'),
 ('0923456784','Carlos Andrés','Zambrano Vera','carlos.zambrano@example.com','0984445566'),
 ('1304567892','Lucía','Pazmiño Mero',NULL,'0967778899');

INSERT INTO reserva (codigo, id_huesped, id_habitacion, fecha_entrada, fecha_salida, estado) VALUES
 ('RES-0001', 1, 2, CURRENT_DATE + 2, CURRENT_DATE + 5, 'confirmada'),
 ('RES-0002', 2, 4, CURRENT_DATE + 1, CURRENT_DATE + 3, 'pendiente');
