# Sistema de Gestión Hotelera — Hotel Edificio Torrico

Proyecto integrador de Administración de Bases de Datos de la UTEQ. La aplicación usa Python, Flask, Jinja2, psycopg y PostgreSQL. La conexión puede ser local o a Supabase.

## Flujo de operación

1. **Recepción** registra al huésped, consulta disponibilidad, crea la reserva y registra la llegada y la salida.
2. **Facturación interna** permite emitir con o sin reserva, elegir destinatario, detallar conceptos y registrar pagos parciales o totales.
3. **Tareas** permite a administración asignar la limpieza y al empleado responsable marcarla como completada.
4. **Reporte mensual:** administración consulta noches confirmadas o finalizadas, total facturado, cobrado y saldo al cierre. La ocupación se calcula sobre las habitaciones actualmente registradas. Los importes se toman de facturas vigentes y pagos registrados en PostgreSQL.
5. **Sitio web:** administración modifica portada, presentación, mensajes de servicios y contacto. **Vista previa en otra pestaña** muestra el formulario sobre el diseño público. **Publicar cambios** guarda el contenido y registra el usuario y la fecha en auditoría. Las tarifas de habitaciones y los servicios activos con precio provienen de sus tablas operativas.

La facturación electrónica con el SRI y la integración con una pasarela de pagos quedan para una siguiente etapa.

## Instalación

Requiere Python 3.10 o superior y PostgreSQL 14 o superior. Desde PowerShell, ubicado en la raíz del proyecto:

```powershell
py -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

En una **base nueva** ejecuta una sola vez [database/hotel_torrico.sql](database/hotel_torrico.sql) completo desde el editor SQL de Supabase o con PostgreSQL:

```powershell
psql -v ON_ERROR_STOP=1 -d hotel_torrico -f database/hotel_torrico.sql
```

El instalador crea el esquema `torrico` en una transacción e incluye las versiones 001 a 005, el inventario inicial y el contacto de WhatsApp del script original. Requiere un rol con permiso para crear el esquema y la extensión `btree_gist`. Conecta Flask con el propietario de las tablas y configura `DB_SCHEMA=torrico`. Revisa el contacto y las tarifas antes de publicar.

**Bases existentes.** El instalador se detiene si detecta una instalación previa. No lo uses para actualizar ni restaurar el hotel en producción. La instalación y las pruebas usan únicamente el instalador consolidado y sus datos de prueba.

Configura la conexión en la sesión de PowerShell desde donde iniciarás Flask. Para una instalación local:

```powershell
$env:DB_HOST = "localhost"
$env:DB_PORT = "5433"
$env:DB_NAME = "hotel_torrico"
$env:DB_SCHEMA = "torrico"
$env:DB_USER = "TU_USUARIO"
$env:DB_PASSWORD = "TU_CONTRASEÑA"
$env:SECRET_KEY = "TU_CLAVE_DE_SESION"
```

Ajusta el puerto al de tu servidor. Para Supabase puedes proporcionar la cadena de conexión mediante `DATABASE_URL` en lugar de las variables `DB_*`. En ambos casos configura una clave de sesión propia mediante `SECRET_KEY`. El sitio de desarrollo abre en [127.0.0.1:5000](http://127.0.0.1:5000).

Para crear el primer administrador de una instalación nueva, ejecuta el siguiente comando con la conexión configurada. Introduce los datos y la contraseña cuando se soliciten.

```powershell
& .\.venv\Scripts\python.exe -m flask --app app.app crear-admin
```

Inicia Flask después de crear el administrador.

```powershell
.\.venv\Scripts\python.exe -m flask --app app.app run
```

## Inventario inicial

El inventario inicial contiene 21 habitaciones, con 11 libres, 9 ocupadas y 1 en mantenimiento. Las habitaciones ocupadas o en mantenimiento salen de las búsquedas hasta que recepción las marque como disponibles. La tarifa de cada habitación corresponde al mínimo de huéspedes de su tipo. Cada huésped adicional suma USD 5 por noche al hospedaje.

## Verificación

La administración dispone de fotografías editables, configuración de recargos y vencimiento de pendientes, alquileres mensuales y cobros por período. Recepción cuenta con un calendario operativo por habitación y el registro de llegada. El check-out requiere una llegada registrada y genera un bloqueo de limpieza. Los alquileres inicialmente identificados solo como ocupados conservan ese bloqueo hasta que se registre el contrato correspondiente o se liberen manualmente.

Las pruebas locales sin PostgreSQL se pueden ejecutar con:

```powershell
.\.venv\Scripts\python.exe -m unittest tests.test_correcciones -v
```

Para verificar el inventario real, las tarifas, los bloqueos y la auditoría en una base nueva de pruebas, utiliza `python -m tests.pruebas_operativas_reales`. El ejecutor comprueba que la base sea vacía y que su nombre termine en `_pruebas`.

El seguimiento de la auditoría se encuentra en [seguimiento de correcciones](docs/seguimiento_correcciones.md).

## Facturación y tareas

En **Facturación → Nueva factura** puedes empezar sin reserva o cargar una estadía finalizada sin factura vigente. Elige consumidor final, busca un huésped o escribe los datos del cliente. Revisa los conceptos, las cantidades, los descuentos y el IVA de cada línea (0 % por defecto). Puedes repartir el cobro entre varios métodos. Los pagos parciales dejan un saldo pendiente. La emisión conserva los datos originales de la reserva y los importes de comprobantes anteriores. Este formulario no emite comprobantes electrónicos del SRI.

En **Tareas**, administración asigna el trabajo. Recepción y personal pueden iniciar y completar las tareas que les corresponden. Cuando se completa la última limpieza pendiente, la habitación vuelve a estar disponible.

## Pruebas reproducibles

Para las pruebas funcionales usa otra base vacía con `DB_SCHEMA=torrico`. Esta prueba usa datos ficticios.

Crea una base **vacía y descartable** cuyo nombre termine en `_pruebas`, por ejemplo `hotel_torrico_pruebas`. Configura la conexión para que apunte a esa base. Si tienes definida `DATABASE_URL`, ajusta esa variable porque tiene prioridad sobre `DB_NAME`.

```powershell
$env:DB_SCHEMA = "torrico"
$env:DB_NAME = "hotel_torrico_pruebas"
.\.venv\Scripts\python.exe -B -m tests.pruebas_funcionales
```

El ejecutor comprueba el nombre y que la base esté vacía antes de instalar el esquema y preparar sus datos ficticios. Cada repetición se hace en una base nueva. Los resultados se imprimen en la terminal. Los archivos históricos de resultados P01–P31 se conservan en `tests/`.

Consulta el [informe técnico actualizado](docs/informe.pdf) para ver el alcance de la primera versión y los resultados del cierre operativo.
