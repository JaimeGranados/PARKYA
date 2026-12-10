# JOINs: cuál usamos y por qué

Un JOIN une filas de dos tablas por una columna en común (casi siempre una clave foránea). La pregunta que nos hacemos para elegir es una sola:

> **¿Quiero ver también las filas que no tienen pareja en la otra tabla?**
> - No → `JOIN` (INNER JOIN).
> - Sí → `LEFT JOIN`, dejando a la izquierda la tabla de la que no quiero perder filas.

## Lo que pide la rúbrica

| Pide | Consulta | Pregunta del negocio |
|---|---|---|
| Una de tres tablas (o más) | **1** (5 tablas: pago, sesion, sede, vehiculo, tipo_vehiculo) | ¿Cuánto se facturó por sede y tipo de vehículo en los últimos 30 días? |
| Una externa que conserva a los que no tienen ninguno | **3** (`LEFT JOIN incidencia ... IS NULL`) | ¿Qué empleados no han reportado ninguna incidencia? |
| Una con la condición sobre la tabla de la derecha en el `ON` | **8** (`LEFT JOIN suscripcion ON ... AND fechas`) | De los vehículos parqueados ahora, ¿cuáles cubre una suscripción y cuáles pagan? |
| Una más (cuatro o más) | **2**, **10** y las demás | Historial de un cliente; pagos cambiados o borrados. |

## Los JOINs del banco de consultas

| Consulta | JOIN | Por qué ese |
|---|---|---|
| 1. Facturación por sede y tipo | `JOIN` (5 tablas) | Solo nos interesan pagos de sesiones; todo pago de sesión tiene sesión, sede y vehículo. |
| 2. Historial de un cliente | `JOIN` + `LEFT JOIN empleado` + `LEFT JOIN pagos` | Hay sesiones con cierre automático (sin empleado) y sesiones cubiertas (sin pago). Con `JOIN` esas sesiones desaparecerían del historial. |
| 3. Empleados sin incidencias | `LEFT JOIN incidencia ... WHERE i.id_incidencia IS NULL` | Patrón "los que no tienen": el LEFT JOIN deja al empleado aunque no tenga incidencias y el `IS NULL` se queda solo con esos. |
| 4. Clientes frecuentes sin suscripción | `JOIN` + `NOT EXISTS` | Solo interesan clientes con sesiones (`JOIN`). "Sin suscripción activa" es una pregunta de sí o no, por eso `NOT EXISTS`. |
| 5. Ocupación por sede (vista) | `LEFT JOIN espacio` y `LEFT JOIN sesion` | Un espacio libre no tiene sesión abierta; con `JOIN` los libres no se contarían. |
| 6. Tarifa de hace 200 días | `CROSS JOIN` | Queremos **todas** las combinaciones sede × tipo de vehículo (3 × 3 = 9), aunque alguna no tenga tarifa. |
| 7. Suscripciones por vencer | `JOIN` | Toda suscripción tiene cliente y plan. |
| 8. Vehículos adentro: cubiertos o pagan | `LEFT JOIN suscripcion` (condiciones en el `ON`) | Los que **no** tienen suscripción son los que pagan; con `JOIN` desaparecerían. Si las fechas van en el `WHERE`, el LEFT JOIN se vuelve un JOIN normal. |
| 9. Cuánto pagaría cada vehículo adentro | `JOIN` | Toda sesión abierta tiene sede y vehículo. |
| 10. Pagos cambiados o borrados | `LEFT JOIN pago` | Un pago **borrado** ya no está en `pago`; con `JOIN` se perdería justo el caso más importante de la auditoría. |

## Errores que evitamos

- **Totales inflados por unir antes de sumar** (consulta 2): una sesión con dos pagos aparecería dos veces. Por eso los pagos se suman primero en una subconsulta y después se unen.
- **LEFT JOIN que se vuelve JOIN** (consulta 8): una condición sobre la tabla de la derecha puesta en el `WHERE` elimina las filas que no tienen pareja.
