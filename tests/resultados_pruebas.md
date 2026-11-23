# Resultados de pruebas funcionales

| ID | Req. | Descripción | Datos | Esperado | Obtenido | Resultado |
|---|---|---|---|---|---|---|
| P01 | RF-01 | Registrar huésped con datos válidos | cédula 0102030400, Ana Mora Cedeño, tel 0991234567 | Se guarda el huésped y aparece en la lista | Huésped registrado correctamente. / filas en BD: 1 | APROBADA |
| P02 | RF-01 | Rechazar cédula duplicada | cédula 0102030400 (ya registrada) | Rechaza el registro con mensaje; no se crea fila | Ya existe un huésped registrado con esa cédula. / total huéspedes: 4 | APROBADA |
| P03 | RF-01 | Rechazar cédula con dígito verificador incorrecto | cédula 0102030401 | Rechaza el registro: cédula no válida | La cédula no es válida (10 dígitos y dígito verificador correcto). | APROBADA |
| P04 | RF-01 | Rechazar correo y teléfono con formato inválido | correo 'sin-arroba', teléfono '12' | Rechaza con mensajes de correo y teléfono | El teléfono debe tener entre 7 y 15 dígitos. / El correo electrónico no tiene un formato válido. | APROBADA |
| P05 | RF-01 | Actualizar teléfono de un huésped | nuevo teléfono 0987654321 | El cambio se refleja en PostgreSQL | Huésped actualizado correctamente. / teléfono en BD: 0987654321 | APROBADA |
| P06 | RF-01 | Eliminar huésped sin reservas | id_huesped 4 | El huésped se elimina de la base | Huésped eliminado. / filas en BD: 0 | APROBADA |
| P07 | RF-01 | Impedir eliminar huésped con reservas | id_huesped 1 (tiene reserva RES-0001) | Rechaza la eliminación y conserva la fila | No se puede eliminar: el huésped tiene reservas registradas. / filas en BD: 1 | APROBADA |
| P08 | RNF-01 | Intento de inyección SQL en la búsqueda (consulta parametrizada) | q = ' OR '1'='1 | No devuelve registros ni altera la tabla | lista vacía / huéspedes en BD: 3 | APROBADA |
| P09 | RF-02 | Consultar disponibilidad en un rango con habitaciones ocupadas | entrada 2026-11-25, salida 2026-11-26 | No aparece la 102 (reservada) ni la 203 (mantenimiento) | habitaciones libres: 101, 103, 201, 202 | APROBADA |
| P10 | RF-02 | La habitación vuelve a estar libre el día de salida de la reserva anterior | entrada 2026-11-27 (= salida de RES-0001), salida 2026-11-29 | La 102 aparece como libre | habitaciones libres: 101, 102, 103, 201, 202 | APROBADA |
| P11 | RF-02 | Rechazar rango con salida igual a la entrada | entrada 2026-11-30, salida 2026-11-30 | Mensaje de error y sin resultados | La fecha de salida debe ser posterior a la de entrada. | APROBADA |
| P12 | RF-04 | Registrar reserva válida | huésped 3, hab. 101, 2026-12-02 a 2026-12-04 | Se guarda con código y estado pendiente | Reserva RES-0003 registrada correctamente. / BD: RES-0003 / pendiente | APROBADA |
| P13 | RF-02 | Una habitación recién reservada deja de aparecer como disponible | consulta 2026-12-02 a 2026-12-04 tras reservar la 101 | La 101 no aparece | 101 no listada | APROBADA |
| P14 | RF-04 | Rechazar reserva con fechas solapadas | hab. 101, 2026-12-03 a 2026-12-05 (solapa con 2026-12-02-2026-12-04) | Rechaza y no crea la reserva | La habitación ya está reservada en esas fechas (RES-0003). / reservas hab. 101 en BD: 1 | APROBADA |
| P15 | RF-04 | Permitir reserva que empieza el día de salida de otra | hab. 101, 2026-12-04 a 2026-12-06 | Se registra correctamente | Reserva RES-0004 registrada correctamente. | APROBADA |
| P16 | RF-04 | Rechazar reserva de habitación en mantenimiento | hab. 203 (mantenimiento) | Rechaza con mensaje de mantenimiento | La habitación está en mantenimiento y no puede reservarse. | APROBADA |
| P17 | RF-04 | Rechazar fecha de entrada en el pasado | entrada 2026-11-19 | Rechaza la reserva | La fecha de entrada no puede estar en el pasado. | APROBADA |
| P18 | RF-04 | Rechazar salida anterior a la entrada | entrada 2026-12-12, salida 2026-12-10 | Rechaza la reserva | La fecha de salida debe ser posterior a la de entrada. | APROBADA |
| P19 | RF-04 | Rechazar estadía de más de 30 noches | 40 noches | Rechaza la reserva | La estadía no puede superar 30 noches. | APROBADA |
| P20 | RF-04 | Rechazar reserva sin huésped registrado | id_huesped 999 | Rechaza con mensaje | Debe seleccionar un huésped registrado. | APROBADA |
| P21 | RNF-03 | Dos reservas simultáneas para la misma habitación y fechas | 2 solicitudes a la vez, hab. 202 | Solo una se registra | La habitación acaba de ser reservada por otro usuario en esas fechas. / Reserva RES-0005 registrada correctamente. / filas en BD: 1 | APROBADA |
| P22 | RF-04 | Confirmar una reserva pendiente (actualización) | RES-0002 → confirmada | El estado cambia en PostgreSQL | Reserva actualizada correctamente. / estado en BD: confirmada | APROBADA |
| P23 | RF-04 | Rechazar cambio de fechas que se solapa con otra reserva | nueva entrada 2026-12-03 en hab. 101 | Rechaza la modificación | La habitación ya está reservada en esas fechas (RES-0003). | APROBADA |
| P24 | RF-05 | Consultar estado de una reserva por código | código RES-0001 | Muestra estado, fechas y habitación 102 | RES-0001 / confirmada / hab 102 | APROBADA |
| P25 | RF-04 | Eliminar una reserva | id_reserva 4 | La fila desaparece de PostgreSQL | Reserva eliminada. / filas en BD: 0 | APROBADA |
| P26 | RF-03 | Registrar habitación válida | hab. 301 suite, capacidad 4, tarifa 95.50 | Se guarda y aparece en la lista | Habitación registrada correctamente. / filas en BD: 1 | APROBADA |
| P27 | RF-03 | Rechazar número de habitación duplicado | número 301 (ya existe) | Rechaza el registro; no se crea fila | Ya existe una habitación registrada con ese número. / total habitaciones: 7 | APROBADA |
| P28 | RF-03 | Rechazar tipo, capacidad y tarifa inválidos | tipo 'presidencial', capacidad 0, tarifa -5 | Rechaza con mensajes de tipo, capacidad y tarifa | Debe seleccionar un tipo de habitación válido. / La capacidad debe estar entre 1 y 10 personas. / La tarifa por noche debe ser un número mayor a 0. | APROBADA |
| P29 | RF-03 | Actualizar habitación (capacidad, tarifa y estado) | capacidad 3, tarifa 99.00, estado mantenimiento | Los cambios se reflejan en PostgreSQL | Habitación actualizada correctamente. / BD: 3 / 99.00 / mantenimiento | APROBADA |
| P30 | RF-03 | Eliminar habitación sin reservas | id_habitacion 7 | La habitación se elimina de la base | Habitación eliminada. / filas en BD: 0 | APROBADA |
| P31 | RF-03 | Impedir eliminar habitación con reservas | hab. 102 (tiene reserva RES-0001) | Rechaza la eliminación y conserva la fila | No se puede eliminar: la habitación tiene reservas registradas. Puede cambiar su estado a «mantenimiento» en su lugar. / filas en BD: 1 | APROBADA |

**Resumen:** 31/31 pruebas aprobadas