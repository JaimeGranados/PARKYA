# Entrega 3 — Producto final

Qué se agregó en la Entrega 3, para qué sirve en el negocio y cómo se prueba. Todo está en las migraciones `007`, `008` y `009`; la base se reconstruye desde cero con `./scripts/reconstruir.ps1`.

## La rúbrica y dónde está cada cosa

| Lo que pide la rúbrica | Dónde está |
|---|---|
| **Consultas con JOIN:** 4 o más con su pregunta; una de tres tablas, una externa que conserva a los que no tienen ninguno, una con la condición de la tabla derecha en el `ON` | `consultas/banco_consultas.sql` (10 consultas, cada una con su pregunta). Tres tablas o más: consulta 1 (5 tablas). Externa: consulta 3 (empleados **sin** incidencias). Condición en el `ON`: consulta 8. Explicación: [`joins.md`](joins.md) |
| **Normalización:** DF y clave de cada tabla, 3FN y BCNF | [`normalizacion.md`](normalizacion.md), tabla por tabla; excepciones E1–E3 explicadas |
| **Procedimientos:** dos o más, con `CALL`, comprueban lo que reciben, `RAISE EXCEPTION`, ningún parámetro con nombre de columna | `sp_registrar_entrada` y `sp_registrar_salida` en `migraciones/007_funciones.sql` (sección 2) |
| **Disparadores:** un `BEFORE` que rechaza y un `AFTER`; por fila o por sentencia; si hay que aplazarlo | `migraciones/008_triggers.sql` (sección 5) |
| **Transacciones:** guion con una que confirma, una con `ROLLBACK` y una con `ROLLBACK TO SAVEPOINT`; qué pasa si una sentencia falla | `scripts/transacciones.sql` (sección 3) |
| **Sustentación:** procedimiento fallando, disparador actuando, transacción deshecha; anomalía con dos usuarios y nivel de aislamiento | `scripts/demo_entrega3.sql` (bloques 2 a 6) y sección 4 |
| **Repositorio:** historial del grupo, sin credenciales, guiones en orden sobre base vacía, declaración de IA | `scripts/reconstruir.ps1` (sección 6), credenciales solo por variables de entorno, sección 8 |

## Resumen

| Tema del curso | Qué hicimos | Dónde |
|---|---|---|
| Procedimientos almacenados | `sp_registrar_entrada`, `sp_registrar_salida` | `migraciones/007_funciones.sql` |
| Funciones | `fn_tarifa_vigente` (SQL), `fn_calcular_cobro` (PL/pgSQL) | `migraciones/007_funciones.sql` |
| Disparadores (triggers) | validación de entrada + auditoría de pagos | `migraciones/008_triggers.sql` |
| Transacciones | la salida es todo o nada + guion con COMMIT, ROLLBACK y SAVEPOINT | `sp_registrar_salida`, `scripts/transacciones.sql`, bloque 4 de la demo |
| Niveles de aislamiento | dos cajeros a la vez; cierre de caja estable | bloque 6 de `scripts/demo_entrega3.sql` |
| JOINs | por qué cada JOIN del banco + consultas 9 y 10 | [`joins.md`](joins.md) |
| Dependencias funcionales y normalización | auditoría tabla por tabla, ahora con `auditoria_pago` | [`normalizacion.md`](normalizacion.md) |
| Políticas de borrado | las 20 FK con su porqué | [`politicas-de-borrado.md`](politicas-de-borrado.md) |
| Diccionario de datos | completo, con funciones, triggers y datos personales | [`diccionario-de-datos.md`](diccionario-de-datos.md) |
| Seguridad (roles) | `parkya_app` y `parkya_analista` + vista sin datos personales | `migraciones/009_seguridad.sql`, [`seguridad-y-respaldos.md`](seguridad-y-respaldos.md) |
| Respaldos | copia diaria con `pg_dump` + restauración probada | `scripts/respaldar.ps1`, `scripts/probar_restauracion.ps1` |

---

## 1. Funciones

### `fn_tarifa_vigente(sede, tipo, fecha)` — función SQL

- **Pregunta de negocio:** ¿cuánto valía la hora en esta sede, para este tipo de vehículo, ese día?
- **Por qué una función:** la tarifa tiene historial (RF5). La regla "la tarifa que regía ese día" se necesita en varios lugares; así se escribe una sola vez.
- **Por qué SQL y no PL/pgSQL:** es una sola consulta, no necesita `IF` ni variables.

### `fn_calcular_cobro(sesion, hora_salida)` — función PL/pgSQL

- **Pregunta de negocio:** si este carro sale ahora, ¿cuánto paga? (RF2)
- **Reglas:**
  1. Si tenía una suscripción activa el día que entró, paga **0**.
  2. Si no, paga **horas × tarifa**. Toda hora empezada se cobra completa (1 h 10 min = 2 horas), mínimo 1.
  3. Se usa la tarifa del **día en que entró**: es el precio que el cliente vio al entrar.
- **Por qué PL/pgSQL:** tiene pasos y decisiones (`IF`), que una consulta sola no expresa bien.
- **Verificación:** la prueba 3 de `scripts/probar_entrega3.sql` compara la función con el `valor_cobrado` que calculó el seed de volumen (otra fórmula, escrita aparte) en las ~50 000 sesiones: deben dar igual en todas.

## 2. Procedimientos almacenados

Los dos son operaciones del negocio que **cambian datos**, por eso son procedimientos y se llaman con `CALL`. Los dos comprueban lo que reciben y, si algo no existe o no tiene sentido, fallan con `RAISE EXCEPTION` y un mensaje claro (no con el error técnico de una clave foránea). Todos los parámetros empiezan con `p_` y las variables con `v_`: así ninguno se llama como una columna y un `WHERE placa = p_placa` no es ambiguo.

### `sp_registrar_entrada(placa, sede, espacio)`

- **Pregunta de negocio:** un carro llega a la barrera de entrada y el sistema le asigna un espacio. ¿Puede entrar?
- **Pasos** (cada uno con su `RAISE EXCEPTION`):
  1. El vehículo está registrado → si no: *"El vehiculo ZZZ999 no esta registrado"*.
  2. La sede existe → *"No existe la sede ..."*.
  3. El espacio existe en esa sede → *"El espacio Z-99 no existe en ..."*.
  4. El vehículo no está ya adentro → *"... ya esta adentro (tiene una sesion abierta)"*.
  5. El espacio está libre → *"El espacio ... esta ocupado"*.
  6. Abre la sesión. Ese `INSERT` dispara `tg_sesion_validar_entrada`, que revisa el tipo del vehículo y el mantenimiento.
- **Por qué revisar si ya existen los índices únicos y las FK:** la FK y el índice también rechazan, pero con un mensaje técnico (`violates foreign key constraint ...`). El procedimiento le dice a la caja **qué** pasó. Las restricciones siguen ahí como red de seguridad: si dos cámaras asignan el mismo espacio en el mismo instante, las dos pasan el paso 5 y el índice `uq_sesion_abierta_espacio` rechaza la segunda.

```sql
CALL sp_registrar_entrada('BCD234', 'ParkYa Centro', 'A-06');
```

### `sp_registrar_salida(placa, empleado, metodo)`

- **Pregunta de negocio:** un carro llega a la barrera de salida. ¿Qué tiene que pasar?
- **Pasos:**
  1. Buscar la sesión abierta de esa placa (si no hay, error).
  2. Si cierra un empleado, comprobar que existe y que trabaja en esa sede (regla 4 que quedó pendiente en la Entrega 2).
  3. Calcular el valor con `fn_calcular_cobro`.
  4. Cerrar la sesión (hora de salida, valor, empleado).
  5. Si el valor es mayor que 0, registrar el pago.
- **Por qué un procedimiento y no una función:** no responde una pregunta, **hace** una operación (cambia datos). Se llama con `CALL`.
- **El método de pago** no se revisa con `RAISE`: lo rechaza el `CHECK` `ck_pago_metodo` al insertar el pago. Lo dejamos así a propósito, porque es el ejemplo de "todo o nada" de la sección 3.
- **Por qué en la base y no en la aplicación:** las cámaras, la caja y el empleado usan el mismo procedimiento; la regla de cobro no se repite en cada programa.

```sql
CALL sp_registrar_salida('QRS345', '90000001', 'efectivo');  -- cierra un empleado
CALL sp_registrar_salida('ABC123', NULL, 'app');             -- cierre automático
```

## 3. Transacciones

Cerrar la sesión y registrar el pago son **una sola operación de negocio**. Un `CALL` corre dentro de una transacción: si cualquier paso falla, PostgreSQL deshace todo.

- **Demostración** (bloque 4 de la demo): `CALL sp_registrar_salida('KLN012', '90000004', 'bitcoin')`. El procedimiento alcanza a cerrar la sesión, pero el pago falla porque `bitcoin` no es un método válido (`ck_pago_metodo`). Después, la sesión de KLN012 **sigue abierta**.
- **¿Qué pasaría sin la transacción?** La sesión quedaría cerrada (el carro "salió") pero sin pago. Ese dinero se pierde, el cierre de caja no cuadra con las sesiones y nadie sabría qué pasó.

### El guion de las tres transacciones: `scripts/transacciones.sql`

| # | Caso del negocio | Cómo termina | Qué queda |
|---|---|---|---|
| 1 | Llega un carro sin placa registrada: se crea el vehículo temporal `TMP0003` **y** se abre su sesión con `sp_registrar_entrada`. | `COMMIT` | Las dos cosas: el vehículo y su sesión abierta. Ya las ven los demás usuarios. |
| 2 | El administrador sube la tarifa de carro en Centro, pero escribe 45 000 en vez de 4 500. Lo ve en la consulta de revisión. | `ROLLBACK` | Nada. La tarifa sigue en 4 500. Mientras duró, ningún otro usuario vio el 45 000. |
| 3 | `TMP0003` sale y paga; después el empleado reporta una incidencia con un tipo que no existe (`'rayon'`). | `SAVEPOINT` → error → `ROLLBACK TO SAVEPOINT` → incidencia correcta → `COMMIT` | La salida, el pago y **una** incidencia (`'dano'`). La incidencia mala no existe. |

### ¿Qué pasa si una sentencia falla dentro de una transacción?

En PostgreSQL, después de un error la transacción queda **abortada**: cualquier sentencia siguiente responde *"current transaction is aborted, commands ignored until end of transaction block"*. Solo quedan dos salidas:

- **`ROLLBACK`** (o un `COMMIT`, que PostgreSQL convierte en `ROLLBACK`): se pierde **toda** la transacción, también lo que había salido bien antes del error. Es el caso 4 del guion: el espacio C-03 que sí se había pasado a mantenimiento vuelve a `activo`.
- **`ROLLBACK TO SAVEPOINT`**: se deshace solo lo que vino después del punto de guardado y la transacción sigue viva. Es la transacción 3: la salida y el pago no se pierden por un error en la incidencia.

Fuera de un `BEGIN`, cada sentencia es su propia transacción (*autocommit*): si falla, solo se pierde esa sentencia. Un `CALL` también es una sola sentencia, por eso un error dentro del procedimiento deshace todo lo que hizo el procedimiento.

## 4. Niveles de aislamiento

Cuando dos personas usan la base al mismo tiempo, el nivel de aislamiento decide qué ve cada una de lo que hace la otra. Usamos dos niveles, cada uno por una razón de negocio. Los pasos exactos están en el bloque 6 de `scripts/demo_entrega3.sql`.

| Nivel | Caso de ParkYa | Anomalía que podría pasar | Qué pasa |
|---|---|---|---|
| **READ COMMITTED** (el de PostgreSQL por defecto) | Dos cajeros cobran el mismo carro a la vez. | **Actualización perdida** (*lost update*): los dos leen "sesión abierta", los dos la cierran y los dos cobran → **doble cobro**. | El segundo **espera** a que el primero termine (la fila está bloqueada). Después PostgreSQL vuelve a evaluar el `WHERE ... AND hora_salida IS NULL` con la fila ya cerrada: no la encuentra y no cobra. El carro paga **una sola vez**. |
| **REPEATABLE READ** | El supervisor hace el cierre de caja mientras siguen saliendo carros. | **Lectura no repetible / fantasma**: el supervisor suma los pagos dos veces en el mismo reporte y la segunda vez aparece un pago nuevo; el total y el detalle no cuadran. | Durante su transacción, el supervisor ve siempre los mismos pagos (una "foto" del inicio): el total no cambia a mitad del reporte. Los pagos nuevos aparecen en el siguiente cierre. |

- **Con REPEATABLE READ en las salidas**, el segundo cajero no esperaría y seguiría: recibiría el error *"could not serialize access due to concurrent update"* y la caja tendría que reintentar. También evita el doble cobro, pero con más errores en la operación más frecuente.
- **Por qué no usar REPEATABLE READ para todo:** las salidas son operaciones cortas y muy frecuentes; READ COMMITTED basta, y el `AND hora_salida IS NULL` del procedimiento evita el doble cobro. El nivel más estricto solo lo necesita el reporte que suma muchas filas.

## 5. Triggers

### `tg_sesion_validar_entrada` (validación, `BEFORE INSERT` en `sesion`)

- **Reglas del negocio:**
  - Una moto no puede ocupar un puesto de carro (el vehículo debe ser del tipo del espacio).
  - No se abre una sesión en un espacio en mantenimiento.
- **Por qué un trigger y no un CHECK:** un `CHECK` solo ve la fila que se está insertando. Estas reglas necesitan mirar **otras tablas** (`espacio` y `vehiculo`). En la Entrega 2 quedaron anotadas como pendientes justo por eso.
- **Por qué `BEFORE`:** hay que revisar **antes** de guardar, para rechazar la fila.
- **Por fila (`FOR EACH ROW`), no por sentencia:** cada fila trae su propio vehículo y su propio espacio (`NEW`). Un trigger por sentencia no ve las filas y se ejecutaría una sola vez aunque entraran 10 carros en un `INSERT`.
- **¿Hay que aplazarlo (`DEFERRABLE`)?** No. La regla se cumple o no con la sola fila, así que se revisa en el momento: el carro que no puede entrar se rechaza ya, no al final de la transacción. Además, en PostgreSQL un trigger `BEFORE` no se puede aplazar (solo los *constraint triggers*, que son `AFTER`).
- **Detalle:** la regla de mantenimiento solo aplica a sesiones abiertas (un carro que entra ahora). Una sesión antigua ya cerrada se puede registrar aunque hoy el espacio esté en arreglo.

### `tg_pago_auditoria` (auditoría, `AFTER UPDATE OR DELETE` en `pago`)

- **Regla del negocio:** los pagos son dinero. Si alguien cambia un monto o borra un pago (por error o por fraude), tiene que quedar registro de qué pasó, cuándo y con qué usuario.
- **Qué guarda:** en `auditoria_pago`, la operación, el monto y el método antes y después, el usuario y la hora.
- **Por qué un trigger:** se ejecuta siempre, sin importar desde dónde se hizo el cambio (pgAdmin, la aplicación, un script). No depende de que alguien "se acuerde" de registrarlo.
- **Por qué `AFTER`:** solo registra lo que de verdad pasó; si el cambio falla, no queda un registro falso.
- **Por qué no audita los `INSERT`:** un pago nuevo ya queda en `pago` con su fecha; lo sospechoso es cambiarlo o borrarlo después.
- **Por fila (`FOR EACH ROW`), no por sentencia:** cada pago cambiado o borrado deja su propio registro con sus valores de antes (`OLD`). Un `DELETE` que borra 5 pagos deja 5 registros. Por sentencia solo sabríamos que "hubo un DELETE", no qué pagos ni por cuánto.
- **¿Hay que aplazarlo?** No. Registra en el momento y dentro de la misma transacción: si la transacción se deshace, el cambio no pasó y su registro también se deshace, que es lo correcto.
- **¿Cuándo sí aplazaríamos un trigger?** Cuando la regla solo se puede revisar al final, con varias filas ya guardadas. Ejemplo: "la suma de los pagos de una sesión es igual al valor cobrado". Si una sesión se paga en dos partes (como la de `BCE123` en los datos), después del primer pago la regla es falsa por un momento; habría que revisarla al `COMMIT` con un `CREATE CONSTRAINT TRIGGER ... DEFERRABLE INITIALLY DEFERRED`. No lo necesitamos.
- La consulta 10 del banco muestra la auditoría.

## 6. Cómo probar todo

```powershell
./scripts/reconstruir.ps1                                    # base desde cero (migraciones 001-009 + seeds)
psql -X -d parkya -f scripts/probar_restricciones.sql        # 16 restricciones de la Entrega 2
psql -X -d parkya -f scripts/probar_entrega3.sql             # 31 pruebas de la Entrega 3 (no deja datos)
psql -X -d parkya -f scripts/transacciones.sql               # las 3 transacciones (SÍ deja datos)
psql -X -d parkya -f consultas/banco_consultas.sql           # las 10 consultas
./scripts/respaldar.ps1                                      # copia de la base
./scripts/probar_restauracion.ps1                            # la restaura en una base vacía y compara
```

Para la sustentación: `scripts/demo_entrega3.sql` en pgAdmin, bloque por bloque (este sí cambia datos; reconstruir antes y después). Al principio del archivo dice en qué bloque está cada cosa que pide la rúbrica.

## 7. Decisiones y compromisos

- **Lo simple primero.** Funciones y triggers usan solo `SELECT ... INTO`, `IF` y `RAISE`. Cada pieza resuelve una regla que el negocio ya tenía, no se agregó nada "para llenar el requisito".
- **Regla 2 sin automatizar** (el plan de una suscripción debe ser del tipo del vehículo). La venta de suscripciones la hace un administrador y pasa pocas veces al día; las entradas y salidas pasan todo el tiempo, por eso esas se protegieron primero.
- **Tarifa del día de entrada.** Si la tarifa cambia mientras el carro está adentro, se cobra la que había cuando entró.
- **`auditoria_pago` sin clave foránea** a `pago`: si la tuviera, borrar un pago borraría (CASCADE) o impediría (RESTRICT) justo lo que queremos auditar.

## 8. Declaración de uso de IA

Usamos un asistente de IA (Claude) durante el proyecto, como permite la guía del curso.

- **Para qué:** proponer borradores de SQL (migraciones, seeds, funciones, triggers, consultas), explicar errores de PostgreSQL, revisar la normalización y ayudar a redactar la documentación.
- **En qué partes:** todas las entregas; en la Entrega 3, las migraciones `007`, `008` y `009`, los scripts de respaldo, los scripts de prueba, demo y transacciones, y estos documentos.
- **Cómo verificamos:** reconstruimos la base desde cero y ejecutamos todo; cada consulta tiene el número de filas esperado y lo comparamos con un conteo a mano; `fn_calcular_cobro` se comparó contra el cálculo del seed en todas las sesiones de volumen; los scripts `probar_restricciones.sql` y `probar_entrega3.sql` muestran que la base rechaza lo que debe rechazar (cada prueba dice lo esperado y lo obtenido); `transacciones.sql` se corrió completo y revisamos qué quedó de cada transacción. Cada integrante revisó y puede explicar el código.
- **Datos:** nunca pegamos datos personales reales en la herramienta; todos los datos del repositorio son inventados.
