# Sistema de Gestión y Facturación — Hotel Edificio Torrico

**Primera versión funcional del proyecto integrador** de Administración de Bases de Datos (UTEQ, Ingeniería de Software, quinto semestre A).

## Funcionalidades implementadas

| Módulo | Requisito | Operaciones |
|---|---|---|
| Huéspedes | RF-01 | Registrar, buscar, consultar, actualizar y eliminar; validación de cédula ecuatoriana (módulo 10), correo y teléfono en Python. |
| Disponibilidad | RF-02 | Consultar las habitaciones libres para un intervalo de fechas. |
| Habitaciones | RF-03 | Registrar, buscar, actualizar y eliminar; validar tipo, capacidad, tarifa y estado. No se pueden eliminar habitaciones con reservas. |
| Reservas | RF-04 y RF-05 | Registrar, consultar por código, actualizar y eliminar; validar fechas y evitar solapamientos de reservas activas. |

Para etapas posteriores se planifican autenticación y roles (RF-06), facturación/SRI (RF-07), reportes mensuales (RF-08), labores del personal (RF-09) y pagos en línea.

## Tecnologías

- Python 3.10 o superior, Flask 3 y psycopg 3.
- PostgreSQL 14 o superior (el entorno utilizado por el equipo es compatible con PostgreSQL 16).
- HTML, Jinja2 y CSS para la interfaz web.
- Documentación en LaTeX y PDF.

## Estructura del repositorio

```text
Proyecto_Torrico/
├── app/                  # Flask, plantillas HTML y estilos
├── database/
│   ├── 01_schema.sql     # Tablas, claves y protección contra solapamiento
│   └── 02_datos_prueba.sql
├── tests/                # Pruebas y resultados registrados (P01–P31)
├── docs/                 # Informe, evidencias y capturas
├── requirements.txt
├── README.md
└── .gitignore
```

## Preparación del entorno

El proyecto **no incluye contraseñas en el código**. Utiliza el usuario y la contraseña de tu instalación de PostgreSQL, como los configurados en DBeaver.

### 1. Comprobar la conexión a PostgreSQL

En DBeaver, verifica que el servidor esté iniciado y que puedas conectarte. En la instalación mostrada por el equipo, PostgreSQL se encuentra en `localhost:5433` y la base se llama `hotel_torrico`. Si tu servidor está en `5432` o en otro puerto, utiliza ese valor en el paso 3.

**Si `hotel_torrico` ya existe con las tablas y datos que quieres conservar:** no vuelvas a crear la base ni ejecutes los scripts de inicialización. Continúa directamente con el paso 3.

**Si estás preparando una instalación nueva:** conéctate desde DBeaver a la base administrativa `postgres` con un usuario autorizado y ejecuta:

```sql
CREATE DATABASE hotel_torrico;
```

Si ya existe la base, no vuelvas a ejecutar esa sentencia. Después abre un editor SQL **conectado a `hotel_torrico`**, ejecuta íntegramente `database/01_schema.sql` y, a continuación, `database/02_datos_prueba.sql`.

- `01_schema.sql` **solo crea el esquema** dentro de la base que ya seleccionaste; no crea la base de datos.
- `02_datos_prueba.sql` inserta datos ficticios; no se debe ejecutar repetidamente sobre una base que ya contiene esos registros.
- El esquema requiere la extensión `btree_gist` para impedir reservas activas superpuestas. Si tu usuario no puede crearla, solicita que la habiliten en la base `hotel_torrico`.

También puedes hacerlo por terminal si tienes `psql` disponible, utilizando **tu usuario** y el **puerto correspondiente**:

```powershell
psql -h localhost -p 5433 -U TU_USUARIO -d hotel_torrico -v ON_ERROR_STOP=1 -f database/01_schema.sql
psql -h localhost -p 5433 -U TU_USUARIO -d hotel_torrico -v ON_ERROR_STOP=1 -f database/02_datos_prueba.sql
```

### 2. Instalar Python y las dependencias (PowerShell, desde la raíz del repositorio)

```powershell
py -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

En Linux/macOS se puede utilizar `python3 -m venv .venv`, activar el entorno e instalar con `pip install -r requirements.txt`.

### 3. Configurar la conexión (PowerShell)

Ejecuta estas líneas **en la misma terminal desde la que iniciarás Flask**, reemplazando `TU_USUARIO` y `TU_CONTRASEÑA` por las credenciales de tu servidor PostgreSQL:

```powershell
$env:DB_HOST = "localhost"
$env:DB_PORT = "5433"
$env:DB_NAME = "hotel_torrico"
$env:DB_USER = "TU_USUARIO"
$env:DB_PASSWORD = "TU_CONTRASEÑA"
$env:SECRET_KEY = "clave-local-para-pruebas"
```

**Nota:** `5433` coincide con el entorno que se ve en DBeaver; ajusta a `5432` si ese es el puerto de tu servidor. La aplicación obtiene usuario y contraseña exclusivamente de estas variables; no hay credenciales publicadas en `app/db.py`. Estas variables son temporales para la sesión actual de PowerShell. **No compartas ni subas las credenciales.**

En Linux/macOS, usa instrucciones `export` separadas:

```bash
export DB_HOST=localhost
export DB_PORT=5433
export DB_NAME=hotel_torrico
export DB_USER=TU_USUARIO
export DB_PASSWORD=TU_CONTRASEÑA
export SECRET_KEY=clave-local-para-pruebas
```

### 4. Ejecutar la aplicación

Desde la carpeta raíz, en la misma terminal donde configuraste las variables:

```powershell
.\.venv\Scripts\python.exe -m flask --app app.app run --debug
```

Abre http://127.0.0.1:5000 en tu navegador. En Linux/macOS, si tienes activado el entorno virtual, usa `python -m flask --app app.app run --debug`.

### 5. Ejecutar las pruebas funcionales (solo en una base descartable)

**Advertencia:** las pruebas **borran y recrean** las tablas `reserva`, `huesped` y `habitacion` en la base indicada por `DB_NAME`. **No las ejecutes sobre la base que contiene tus datos actuales.** Crea una base independiente (por ejemplo, `hotel_torrico_pruebas`), configúrala como `DB_NAME` y ejecuta:

```powershell
$env:DB_NAME = "hotel_torrico_pruebas"
.\.venv\Scripts\python.exe -m tests.pruebas_funcionales
```

Primero debes crear esa base vacía, conectándote como un usuario con permisos para hacerlo:

```sql
CREATE DATABASE hotel_torrico_pruebas;
```

Las pruebas reconstruyen las tres tablas y cargan datos de ejemplo. Los archivos `tests/resultados_pruebas.json` y `tests/resultados_pruebas.md` contienen los resultados registrados por el equipo.

## Notas técnicas

- Las consultas de la aplicación utilizan parámetros (`%s`).
- PostgreSQL aplica claves primarias, claves foráneas, unicidad, la comprobación de fechas de reserva y una restricción `EXCLUDE USING gist` para impedir reservas activas solapadas.
- La aplicación valida además en Python la cédula ecuatoriana, el correo, el teléfono y algunos datos de habitaciones; **estas comprobaciones no están todas duplicadas como restricciones `CHECK` en `01_schema.sql`**.
- La estructura presentada corresponde a la primera versión funcional del proyecto. Las funcionalidades de autenticación y facturación se planifican para etapas posteriores.
