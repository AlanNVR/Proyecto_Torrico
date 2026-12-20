# Hotel Edificio Torrico · Resultados de pruebas

**2026-12-20 · Hora local de Guayaquil · 56 de 56 pruebas aprobadas**

| Grupo | Aprobadas | Fallidas |
|---|---:|---:|
| Funcionales con PostgreSQL 17.12 | 49 | 0 |
| Regresión local | 7 | 0 |
| **Total** | **56** | **0** |

Se usaron datos ficticios y bases locales descartables con el instalador consolidado de la versión 005. Los identificadores con sufijo corresponden a casos adicionales. En P36a se provocó un rechazo de la base para comprobar que la salida se revierte correctamente.

La comprobación operativa adicional también pasó. Verificó las 21 habitaciones, las tarifas, los alquileres, la salida anticipada, la factura y la limpieza. Se informa por separado del total de 56 casos.

## Pruebas funcionales

| ID | Requisito | Prueba | Resultado observado | Estado |
|---|---|---|---|---|
| P01 | RF-01 | Registrar huésped con datos válidos | Huésped registrado correctamente.  /  filas en BD: 1 | APROBADA |
| P02 | RF-01 | Rechazar cédula duplicada | Ya existe un huésped registrado con la cédula 0102030400.  /  total huéspedes: 4 | APROBADA |
| P03 | RF-01 | Rechazar cédula con dígito verificador incorrecto | La cédula no es válida (10 dígitos y dígito verificador correcto). | APROBADA |
| P04 | RF-01 | Rechazar correo y teléfono con formato inválido | El teléfono debe tener entre 7 y 15 dígitos.  /  El correo electrónico no tiene un formato válido. | APROBADA |
| P05 | RF-01 | Actualizar teléfono de un huésped | Huésped actualizado correctamente.  /  teléfono en BD: 0987654321 | APROBADA |
| P06 | RF-01 | Eliminar huésped sin reservas | Huésped eliminado.  /  filas en BD: 0 | APROBADA |
| P07 | RF-01 | Impedir eliminar huésped con reservas | No se puede eliminar: el huésped tiene reservas registradas.  /  filas en BD: 1 | APROBADA |
| P08 | RNF-01 | Buscar un apellido con apóstrofo literal | Huéspedes en BD: 3 | APROBADA |
| P09 | RF-02 | Consultar disponibilidad en un rango con habitaciones ocupadas | habitaciones libres: 101, 201, 202 | APROBADA |
| P10 | RF-02 | La habitación vuelve a estar libre el día de salida de la reserva anterior | habitaciones libres: 101, 102, 201, 202 | APROBADA |
| P11 | RF-02 | Rechazar rango con salida igual a la entrada | La fecha de salida debe ser posterior a la de entrada. | APROBADA |
| P12 | RF-04 | Registrar reserva válida | Reserva RES-0003 registrada correctamente.  /  BD: RES-0003 / pendiente | APROBADA |
| P13 | RF-02 | Una habitación recién reservada deja de aparecer como disponible | 101 no listada | APROBADA |
| P14 | RF-04 | Rechazar reserva con fechas solapadas | La habitación ya está reservada en esas fechas (RES-0003).  /  reservas hab. 101 en BD: 1 | APROBADA |
| P15 | RF-04 | Permitir reserva que empieza el día de salida de otra | Reserva RES-0004 registrada correctamente. | APROBADA |
| P16 | RF-04 | Rechazar reserva de habitación en mantenimiento | La habitación está en mantenimiento y no puede reservarse. | APROBADA |
| P17 | RF-04 | Rechazar fecha de entrada en el pasado | La fecha de entrada no puede estar en el pasado.  /  El número de huéspedes debe estar entre 2 y 2 para esa habitación. | APROBADA |
| P18 | RF-04 | Rechazar salida anterior a la entrada | La fecha de salida debe ser posterior a la de entrada.  /  El número de huéspedes debe estar entre 2 y 2 para esa habitación. | APROBADA |
| P19 | RF-04 | Rechazar estadía de más de 30 noches | La estadía no puede superar 30 noches.  /  El número de huéspedes debe estar entre 2 y 2 para esa habitación. | APROBADA |
| P20 | RF-04 | Rechazar reserva sin huésped registrado | Debe seleccionar un huésped registrado.  /  El número de huéspedes debe estar entre 2 y 2 para esa habitación. | APROBADA |
| P21 | RNF-03 | Dos reservas simultáneas para la misma habitación y fechas | La habitación ya está reservada en esas fechas (RES-0005). / Reserva RES-0005 registrada correctamente.  /  filas en BD: 1 | APROBADA |
| P22 | RF-04 | Confirmar una reserva pendiente (actualización) | Reserva RES-0002 actualizada a confirmada.  /  estado en BD: confirmada | APROBADA |
| P23 | RF-04 | Rechazar cambio de fechas que se solapa con otra reserva | La habitación ya está reservada en esas fechas (RES-0003). | APROBADA |
| P24 | RF-05 | Consultar estado de una reserva por código | RES-0001 / confirmada / hab 102 | APROBADA |
| P25 | RF-04 | Eliminar una reserva | Reserva eliminada.  /  filas en BD: 0 | APROBADA |
| P26 | RF-03 | Registrar habitación válida | Habitación registrada correctamente.  /  filas en BD: 1 | APROBADA |
| P27 | RF-03 | Rechazar número de habitación duplicado | Ya existe una habitación registrada con ese número.  /  total habitaciones: 7 | APROBADA |
| P28 | RF-03 | Rechazar tipo, capacidad y tarifa inválidos | Debe seleccionar un tipo de habitación válido.  /  La capacidad debe estar entre 1 y 10 personas.  /  La tarifa por noche debe ser un número mayor a 0. | APROBADA |
| P29 | RF-03 | Actualizar habitación (capacidad, tarifa y estado) | Habitación actualizada correctamente.  /  BD: 1 / 99.00 / mantenimiento | APROBADA |
| P30 | RF-03 | Eliminar habitación sin reservas | Habitación eliminada.  /  filas en BD: 0 | APROBADA |
| P31 | RF-03 | Impedir eliminar habitación con reservas | No se puede eliminar: la habitación tiene reservas registradas. Puede cambiar su estado a «mantenimiento» en su lugar.  /  filas en BD: 1 | APROBADA |
| P32 | RF-06 | Proteger edición del sitio y respetar los roles | El visitante fue enviado al ingreso, recepción al panel y personal a sus tareas. Administración accedió al editor. | APROBADA |
| P33 | Sitio web | Previsualizar sin modificar la portada pública | La vista previa mostró el título de prueba sin modificar la portada pública ni los datos guardados. | APROBADA |
| P34 | Sitio web | Publicar con token y atribuir el cambio al administrador | Se rechazó la publicación sin token y quedó registrada la publicación del administrador. | APROBADA |
| P35 | RF-04 | Impedir consumos adicionales | El sistema rechazó el consumo y la reserva quedó sin cargos adicionales. | APROBADA |
| P36a | RF-09 | Revertir la salida si la regla heredada impide la limpieza | La reserva permaneció confirmada, sin salida real ni tarea de limpieza. | APROBADA |
| P36 | RF-09 | Finalizar estadía y generar una sola tarea de limpieza | Se registraron tres noches y una sola tarea de limpieza tras dos solicitudes de cierre. | APROBADA |
| P36b | RF-07 | Preparar sin emitir y rechazar un sobrepago | El formulario se abrió y el intento de sobrepago dejó la reserva sin factura. | APROBADA |
| P37 | RF-07 | Facturar hospedaje sin duplicar al reintentar | Una factura y una línea. Subtotal USD 135, descuento USD 15, IVA USD 0 y total USD 120. Se conservó el huésped. | APROBADA |
| P38 | RF-07 | Rechazar sobrepago, deduplicar el reintento y cerrar saldo | Se rechazó el sobrepago. El abono repetido de USD 10 dejó USD 110 pendientes. Al pagar el saldo, la factura quedó pagada. | APROBADA |
| P39a | RF-09 | Recepción no puede completar la tarea de otra persona | Recepción no vio la acción y la tarea ajena siguió pendiente tras el intento de cierre. | APROBADA |
| P39 | RF-09 | Asignar limpieza y permitir al responsable completarla | Se registraron la finalización de la tarea y la última limpieza de la habitación. | APROBADA |
| P40 | RF-09 | Solicitar mantenimiento sin duplicar una tarea abierta | Dos solicitudes generaron una sola tarea abierta. Se registró al administrador en el historial. | APROBADA |
| P40a | RF-09 | Recepción inicia y termina su propia tarea y libera la habitación | La tarea pasó a en proceso y la habitación quedó disponible al terminar. | APROBADA |
| P41 | RF-08 | Consultar facturación, cobros y saldo del mes | El reporte mostró el total facturado y cobrado, con saldo cero. Recepción fue redirigida. | APROBADA |
| P42 | RF-09 | Recepción completa su limpieza y libera la habitación | La habitación 1 quedó disponible tras completar la limpieza asignada a recepción. | APROBADA |
| P43 | RF-07 | Un abono inicial de 20 sobre 25 deja 5 sin duplicar el cobro | Factura de USD 25 con IVA cero, un pago de USD 20 y saldo de USD 5 tras dos envíos. | APROBADA |
| P44 | RF-07 | Nueva factura siempre permite emitir sin reserva | Se mostró el formulario sin reserva con la opción de consumidor final. | APROBADA |
| P45 | RF-07 | Factura independiente con dos conceptos, impuestos, descuento y pago dividido | Factura sin reserva ni huésped, subtotal USD 30, descuento USD 1, IVA USD 0,90 y total pagado USD 29,90. Saldo cero. | APROBADA |

## Pruebas de regresión

| ID | Requisito | Prueba | Resultado observado | Estado |
|---|---|---|---|---|
| R01 | Regresión | Acceso y cierre de sesión | Verificación satisfactoria en test_csrf_login_y_logout | APROBADA |
| R02 | Regresión | Cuenta desactivada | Verificación satisfactoria en test_sesion_desactivada | APROBADA |
| R03 | Regresión | Sesión expirada | Verificación satisfactoria en test_sesion_expirada | APROBADA |
| R04 | Regresión | Validación de huésped | Verificación satisfactoria en test_validaciones | APROBADA |
| R05 | Regresión | Detalle de reserva pendiente | Verificación satisfactoria en test_detalle_reserva_sin_consumos | APROBADA |
| R06 | Regresión | Llegada directa | Verificación satisfactoria en test_checkin_directo_desde_pendiente | APROBADA |
| R07 | Regresión | Plantillas y formularios | Verificación satisfactoria en test_plantillas | APROBADA |

## Reproducción

Desde la raíz del proyecto, con las dependencias instaladas, ejecutar cada suite de PostgreSQL en una base vacía diferente cuyo nombre termine en `_pruebas`. Verificar que la conexión apunte a la base local.

- `python -m tests.pruebas_funcionales`
- `python -m unittest tests.test_correcciones -v`
- `python -m tests.pruebas_operativas_reales`

El archivo [resultados_pruebas.json](resultados_pruebas.json) incluye los datos y el resultado esperado de cada caso.
