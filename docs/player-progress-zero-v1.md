# SpidoCode 0 · Contrato de progreso V1

La tabla `public.player_progress_zero` pertenece a SpidoCode 0 en el proyecto Supabase `ulivinilxszdyazignbi`. El UUID es el `user.id` de Supabase Auth. El Original conserva sus propios datos en `player_progress` y `player_attempts`. De su servicio se reutiliza el patrón de identificar al usuario y separar lectura, creación y actualización. Cada guardado de SpidoCode 0 incorpora además una revisión.

## Fila inicial

| Campo | Tipo y valor inicial | Origen o regla |
| --- | --- | --- |
| `user_id` | UUID | PK y FK a `auth.users.id` con borrado en cascada al eliminar la cuenta |
| `credits` | INTEGER · `0` | Saldo de tuercas, sin valores negativos |
| `current_milestone_id` | TEXT · `PRIMEROS_PASOS` | Clave estable de la fase que se está jugando |
| `completed_milestones` | JSONB · `[]` | Conjunto de claves estables ya recompensadas |
| `unlocked_blocks` | JSONB · `[]` | Comandos comprados. La paleta base se obtiene de la fase |
| `unlocked_astronauts` | JSONB · `[1]` | IDs de Astros 1–5 |
| `unlocked_stations` | JSONB · `["MESON_PATAS"]` | IDs del catálogo de mejoras |
| `hardware_upgrades` | JSONB · `[]` | IDs del catálogo de hardware |
| `sector_size` | INTEGER · `3` | Sector efectivo de 3, 5 o 7 casillas por lado |
| `checkpoint_state` | JSONB · `{}` | Estado lógico del mundo. El objeto vacío representa únicamente el mundo inicial |
| `schema_version` | INTEGER · `1` | Versión del formato |
| `revision` | BIGINT · `0` | Revisión esperada para la siguiente escritura |
| `created_at`, `updated_at` | TIMESTAMPTZ | La base fija ambas al crear y conserva `created_at` al actualizar |

Las claves actuales, en el orden del juego, son `PRIMEROS_PASOS`, `FRICCION_Y_REPETICION`, `BUCLE_FARMEO`, `OPERADOR_CINTA_5X5`, `ENSAMBLADOR_FINAL_7X7` y `DESPACHO_CONTINUO_COMPUERTA`. Al completar la última fase, su clave permanece como fase activa y también aparece entre las completadas. La base valida la forma general. El servicio futuro valida catálogo, unicidad de listas, prerequisitos y coherencia del snapshot. Debe rechazar versiones o claves desconocidas sin sustituirlas por valores iniciales.

## Checkpoints y restauración

Las transiciones de hito conservan el mundo en ejecución. Restaurar solo la clave perdería, por ejemplo, el insumo de la primera entrega necesario para la segunda, y el ensamblaje que habilita el despacho. El checkpoint V1 guarda una instantánea lógica en un límite seguro. La primera fila usa el mundo original de la escena, con Astro 1, el mesón inicial, la tuerca en la celda `[-1, 1]`, lienzos sin secuencias y los contadores de producción iniciales.

Campos del objeto al capturar una partida iniciada:

| Clave | Datos |
| --- | --- |
| `astronauts` | Objeto por ID de astro desbloqueado, con `cell: [x,z]`, `facing` y `held_piece: string/null` |
| `pieces` | Array de piezas sueltas con `type` y `cell: [x,z]`. Una pieza en mano figura solo en su astro |
| `supply_cells` | Array de celdas `[x,z]` de cajas de suministro, independiente de las piezas presentes. Conserva la fuente de tuercas incluso en la fase final, cuya lista de piezas de inicio está vacía |
| `programs` | Objeto por ID de astro con las secuencias editables. Cada entrada guarda `command` y `parameter` en orden, excluido INICIO |
| `stations` | Estado por ID instalado. Mesones con `input_count` y `output_count`, cinta con `output_count`, bandeja con `stock` y `stored_type`, mesa Spido con `completed_stages` ordenadas y `diagnostic_run`, compuerta con `robots_dispatched` |
| `objectives` | `nuts_collected` y `picked_up_in_milestone` para evidencias que el controlador consulta |

Se captura después de que la acción y sus señales de economía e hitos se hayan asentado. Compras y completitud de hitos se guardan con sus deltas de créditos en la misma fila. Para ejecución continua, el futuro controlador debe poder pausar los ejecutores en un límite de instrucción y drenar movimientos y cinta en tránsito antes de capturar. Si no consigue ese límite a tiempo, conserva el último checkpoint confirmado y comunica que el guardado quedó pendiente. No se serializan tweens, timers, corrutinas, nodos ni instrucciones a medio ejecutar.

Orden de restauración:

1. Validar la fila completa y resolver la clave activa y las completadas contra el catálogo actual. Iniciar la escena con la ejecución detenida y suprimir señales de recompensas, compras, transición y guardado durante la carga.
2. Cargar saldo, completitud y desbloqueos. Configurar la fase, sector, estaciones y astros. Aplicar directamente los efectos de hardware en todos los astros y la cinta, sin invocar el método de compra.
3. Reconstruir las cajas desde `supply_cells` y sustituir las piezas iniciales por las del snapshot sin recrear las cajas a partir de esas piezas. Restaurar celdas, orientaciones y piezas en mano. Restaurar contadores y visuales de las estaciones por asignación de estado, sin invocar métodos de entrega, fabricación, montaje o despacho que emitan créditos. Derivar disponibilidad de salida del stock y reconstruir el visual de las seis etapas de Spido.
4. Restaurar los lienzos usando el catálogo de comandos y sus parámetros, actualizar paleta, pestañas y HUD, y habilitar la interacción en pausa. El jugador decide cuándo ejecutar. No se ejecutan acciones históricas ni se reproduce la celebración de hitos ya completados.

Probar en la fase de implementación especialmente la segunda entrega tras restaurar, la cinta con stock, el montaje parcial, el despacho tras armar seis piezas, y las compras de hardware. Validar además que una restauración del checkpoint no cree dos ejemplares de la tuerca inicial.

## Protocolo del futuro ProgressService

- Operar con la clave publicable y el JWT activo. Incorporar en AuthService una interfaz acotada para obtener cabeceras autenticadas con un token vigente. El servicio no persiste credenciales, ni solicita las del Original ni las escribe en el checkpoint.
- Cargar con GET filtrado por UUID. Solo una respuesta exitosa, con cuerpo válido y exactamente cero filas, autoriza crear con POST de `user_id`. Si otra instancia crea la fila primero, recargar tras la violación de PK. No usar upsert. Una respuesta inválida, 401, error de red o de servidor deja el progreso sin cargar y bloquea nuevas escrituras.
- Agrupar cambios con debounce y mantener una escritura en vuelo por cuenta. Usar PATCH filtrado por `user_id=eq.<uuid>&revision=eq.<esperada>`, enviando el snapshot completo y `revision = esperada + 1`. Pedir `Prefer: return=representation` y exigir una fila con el mismo UUID, versión compatible y revisión siguiente. Manejar BIGINT sin pérdida de precisión.
- PostgreSQL vuelve a evaluar el filtro después de esperar un bloqueo concurrente. El trigger rechaza guardados sin el siguiente número de revisión con SQLSTATE `40001`. Cero filas o ese código fuerzan recarga y resolución explícita. No sumar saldos ni unir snapshots divergentes automáticamente. Ante una respuesta perdida, comprobar por recarga si se confirmó la escritura antes de reintentar con la misma revisión.
- Aplicar reintentos acotados con espera creciente para fallos transitorios. Tras un 401, esperar una sesión vigente del mismo usuario antes de reintentar. Asociar cada petición con UUID y generación de sesión, descartar resultados obsoletos y limpiar la cola si cambia la cuenta. Al cerrar o volver al menú, esperar confirmación de la última revisión o comunicar que quedan cambios pendientes.
- El invitado juega en memoria sin escrituras remotas. RLS aísla cuentas y la revisión protege frente a clientes desactualizados. Con permisos de escritura sobre su propia fila, el cliente puede modificar su progreso. Este contrato no certifica puntuaciones ni reemplaza un servidor de juego autoritativo.

## Seguridad y QA

La migración crea exclusivamente la tabla nueva, sus tres políticas, su trigger y su función invocadora. `authenticated` recibe SELECT, INSERT y UPDATE sujetos a propiedad. `anon` queda sin permisos. Los invitados del juego carecen de JWT autenticado. El contrato presupone que los clientes oficiales no usan cuentas anónimas de Supabase Auth, las cuales emplean un rol diferente del invitado sin sesión.

`supabase/tests/player_progress_zero.sql` usa dos UUID ficticios y revierte sus datos al terminar. Cubre privilegios, aislamiento entre cuentas, fila única, valores iniciales, integridad y rechazo del segundo guardado desde una revisión obsoleta. Ejecutar sobre una base descartable.

El proyecto de producción registró la migración como `20261129164443_create_player_progress_zero`. El archivo versionado usa ese identificador para mantener un historial coherente. La consulta anónima a PostgREST devolvió HTTP 401 y SQLSTATE 42501.

`godot --headless --path . --script res://tests/player_progress_zero.gd` ejecuta las pruebas del servicio con respuestas HTTP simuladas y reconstruye una escena a partir de un checkpoint. Para QA de extremo a extremo con una cuenta de prueba, iniciar sesión, completar el primer hito, adquirir BUCLE, editar un programa y volver al menú. Cerrar el juego, iniciarlo de nuevo, autenticar la misma cuenta y usar CONTINUAR PARTIDA. Comparar saldo, bloques, fase y programa. Repetir con un checkpoint de cinta o ensamblaje, y comprobar que una segunda cuenta y el invitado no vean el progreso de la primera.

El smoke autenticado del 30 de noviembre de 2026 confirmó en producción la creación inicial, el guardado de la revisión 1, el rechazo de una revisión obsoleta y la recuperación del primer hito en un segundo proceso de Godot. El checkpoint de maquinaria y ensamblaje se validó con mocks. Queda pendiente el aislamiento autenticado con una segunda cuenta autorizada.
