# Entrega 3 — Producto final

Qué se agregó en la Entrega 3, para qué sirve en el negocio y cómo se prueba. Todo está en las migraciones `007`, `008` y `009`; la base se reconstruye desde cero con `./scripts/reconstruir.ps1`.

## Resumen

| Tema del curso | Qué hicimos | Dónde |
|---|---|---|
| Procedimientos almacenados | `sp_registrar_salida` | `migraciones/007_funciones.sql` |
| Funciones | `fn_tarifa_vigente` (SQL), `fn_calcular_cobro` (PL/pgSQL) | `migraciones/007_funciones.sql` |
| Disparadores (triggers) | validación de entrada + auditoría de pagos | `migraciones/008_triggers.sql` |
| Transacciones | la salida de un vehículo es todo o nada | `sp_registrar_salida` + bloque 4 de la demo |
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

## 2. Procedimiento almacenado: `sp_registrar_salida(placa, empleado, metodo)`

- **Pregunta de negocio:** un carro llega a la barrera de salida. ¿Qué tiene que pasar?
- **Pasos:**
  1. Buscar la sesión abierta de esa placa (si no hay, error).
  2. Si cierra un empleado, comprobar que trabaja en esa sede (regla 4 que quedó pendiente en la Entrega 2).
  3. Calcular el valor con `fn_calcular_cobro`.
  4. Cerrar la sesión (hora de salida, valor, empleado).
  5. Si el valor es mayor que 0, registrar el pago.
- **Por qué un procedimiento y no una función:** no responde una pregunta, **hace** una operación (cambia datos). Se llama con `CALL`.
- **Por qué en la base y no en la aplicación:** las cámaras, la caja y el empleado usan el mismo procedimiento; la regla de cobro no se repite en cada programa.

```sql
CALL sp_registrar_salida('QRS345', '90000001', 'efectivo');  -- cierra un empleado
CALL sp_registrar_salida('ABC123', NULL, 'app');             -- cierre automático
```

## 3. Transacción: la salida es todo o nada

Cerrar la sesión y registrar el pago son **una sola operación de negocio**. Un `CALL` corre dentro de una transacción: si cualquier paso falla, PostgreSQL deshace todo.

- **Demostración** (bloque 4 de la demo): `CALL sp_registrar_salida('KLN012', '90000004', 'bitcoin')`. El procedimiento alcanza a cerrar la sesión, pero el pago falla porque `bitcoin` no es un método válido (`ck_pago_metodo`). Después, la sesión de KLN012 **sigue abierta**.
- **¿Qué pasaría sin la transacción?** La sesión quedaría cerrada (el carro "salió") pero sin pago. Ese dinero se pierde, el cierre de caja no cuadra con las sesiones y nadie sabría qué pasó.

## 4. Niveles de aislamiento

Cuando dos personas usan la base al mismo tiempo, el nivel de aislamiento decide qué ve cada una de lo que hace la otra. Usamos dos niveles, cada uno por una razón de negocio. Los pasos exactos están en el bloque 6 de `scripts/demo_entrega3.sql`.

| Nivel | Caso de ParkYa | Qué pasa |
|---|---|---|
| **READ COMMITTED** (el de PostgreSQL por defecto) | Dos cajeros cobran el mismo carro a la vez. | El segundo **espera** a que el primero termine. Después ve que la sesión ya está cerrada y no cobra. El carro paga **una sola vez**. |
| **REPEATABLE READ** | El supervisor hace el cierre de caja mientras siguen saliendo carros. | Durante su transacción, el supervisor ve siempre los mismos pagos: el total no cambia a mitad del reporte. Los pagos nuevos aparecen en el siguiente cierre. |

- **Por qué no usar REPEATABLE READ para todo:** las salidas son operaciones cortas y muy frecuentes; READ COMMITTED basta, y el `AND hora_salida IS NULL` del procedimiento evita el doble cobro. El nivel más estricto solo lo necesita el reporte que suma muchas filas.

## 5. Triggers

### `tg_sesion_validar_entrada` (validación, `BEFORE INSERT` en `sesion`)

- **Reglas del negocio:**
  - Una moto no puede ocupar un puesto de carro (el vehículo debe ser del tipo del espacio).
  - No se abre una sesión en un espacio en mantenimiento.
- **Por qué un trigger y no un CHECK:** un `CHECK` solo ve la fila que se está insertando. Estas reglas necesitan mirar **otras tablas** (`espacio` y `vehiculo`). En la Entrega 2 quedaron anotadas como pendientes justo por eso.
- **Por qué `BEFORE`:** hay que revisar **antes** de guardar, para rechazar la fila.
- **Detalle:** la regla de mantenimiento solo aplica a sesiones abiertas (un carro que entra ahora). Una sesión antigua ya cerrada se puede registrar aunque hoy el espacio esté en arreglo.

### `tg_pago_auditoria` (auditoría, `AFTER UPDATE OR DELETE` en `pago`)

- **Regla del negocio:** los pagos son dinero. Si alguien cambia un monto o borra un pago (por error o por fraude), tiene que quedar registro de qué pasó, cuándo y con qué usuario.
- **Qué guarda:** en `auditoria_pago`, la operación, el monto y el método antes y después, el usuario y la hora.
- **Por qué un trigger:** se ejecuta siempre, sin importar desde dónde se hizo el cambio (pgAdmin, la aplicación, un script). No depende de que alguien "se acuerde" de registrarlo.
- **Por qué `AFTER`:** solo registra lo que de verdad pasó; si el cambio falla, no queda un registro falso.
- **Por qué no audita los `INSERT`:** un pago nuevo ya queda en `pago` con su fecha; lo sospechoso es cambiarlo o borrarlo después.
- La consulta 10 del banco muestra la auditoría.

## 6. Cómo probar todo

```powershell
./scripts/reconstruir.ps1                                    # base desde cero (migraciones 001-009 + seeds)
psql -X -d parkya -f scripts/probar_restricciones.sql        # 16 restricciones de la Entrega 2
psql -X -d parkya -f scripts/probar_entrega3.sql             # 22 pruebas de la Entrega 3 (no deja datos)
psql -X -d parkya -f consultas/banco_consultas.sql           # las 10 consultas
./scripts/respaldar.ps1                                      # copia de la base
./scripts/probar_restauracion.ps1                            # la restaura en una base vacía y compara
```

Para la sustentación: `scripts/demo_entrega3.sql` en pgAdmin, bloque por bloque (este sí cambia datos; reconstruir antes y después).

## 7. Decisiones y compromisos

- **Lo simple primero.** Funciones y triggers usan solo `SELECT ... INTO`, `IF` y `RAISE`. Cada pieza resuelve una regla que el negocio ya tenía, no se agregó nada "para llenar el requisito".
- **Regla 2 sin automatizar** (el plan de una suscripción debe ser del tipo del vehículo). La venta de suscripciones la hace un administrador y pasa pocas veces al día; las entradas y salidas pasan todo el tiempo, por eso esas se protegieron primero.
- **Tarifa del día de entrada.** Si la tarifa cambia mientras el carro está adentro, se cobra la que había cuando entró.
- **`auditoria_pago` sin clave foránea** a `pago`: si la tuviera, borrar un pago borraría (CASCADE) o impediría (RESTRICT) justo lo que queremos auditar.

## 8. Declaración de uso de IA

Usamos un asistente de IA (Claude) durante el proyecto, como permite la guía del curso.

- **Para qué:** proponer borradores de SQL (migraciones, seeds, funciones, triggers, consultas), explicar errores de PostgreSQL, revisar la normalización y ayudar a redactar la documentación.
- **En qué partes:** todas las entregas; en la Entrega 3, las migraciones `007`, `008` y `009`, los scripts de respaldo, los scripts de prueba y demo, y estos documentos.
- **Cómo verificamos:** reconstruimos la base desde cero y ejecutamos todo; cada consulta tiene el número de filas esperado y lo comparamos con un conteo a mano; `fn_calcular_cobro` se comparó contra el cálculo del seed en todas las sesiones de volumen; los scripts `probar_restricciones.sql` y `probar_entrega3.sql` muestran que la base rechaza lo que debe rechazar. Cada integrante revisó y puede explicar el código.
- **Datos:** nunca pegamos datos personales reales en la herramienta; todos los datos del repositorio son inventados.
