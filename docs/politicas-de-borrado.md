# Políticas de borrado

Qué pasa cuando se intenta borrar una fila que otras tablas usan. Cada clave foránea (FK) tiene una de tres políticas:

| Política | Qué hace | Cuándo la usamos |
|---|---|---|
| **RESTRICT** | No deja borrar el padre si tiene hijos. | Cuando el hijo es historia del negocio (dinero, sesiones, contratos). |
| **CASCADE** | Al borrar el padre, borra también los hijos. | Cuando el hijo no tiene sentido sin el padre. |
| **SET NULL** | Al borrar el padre, el hijo se queda pero sin esa referencia. | Cuando el hijo vale por sí mismo y el dato del padre es opcional. |

**Idea general:** en ParkYa casi nada se borra de verdad. Lo que se usa en el día a día es "desactivar": un espacio pasa a `mantenimiento`, una suscripción se cancela con `fecha_cancelacion` y una tarifa se cierra con `vigencia_hasta`. Por eso la mayoría de FK son RESTRICT: protegen el historial.

## Todas las claves foráneas (20)

| Tabla hija → tabla padre | FK | Política | Por qué (negocio) |
|---|---|---|---|
| espacio → sede | `fk_espacio_sede` | RESTRICT | No se borra una sede que tiene espacios: los espacios tienen sesiones y cobros. |
| espacio → tipo_vehiculo | `fk_espacio_tipo_vehiculo` | RESTRICT | Borrar "moto" dejaría espacios sin saber para qué sirven. |
| tarifa → sede | `fk_tarifa_sede` | RESTRICT | Las tarifas son el historial de precios (RF5). |
| tarifa → tipo_vehiculo | `fk_tarifa_tipo_vehiculo` | RESTRICT | Igual: no se pierde el historial de precios. |
| empleado → sede | `fk_empleado_sede` | RESTRICT | Una sede con empleados no se borra; primero se trasladan. |
| plan_suscripcion → tipo_vehiculo | `fk_plan_suscripcion_tipo_vehiculo` | RESTRICT | Un plan siempre es de un tipo de vehículo. |
| cliente_ocasional → cliente | `fk_cliente_ocasional_cliente` | **CASCADE** | El subtipo es parte del mismo cliente: sin cliente no tiene sentido. |
| cliente_suscriptor → cliente | `fk_cliente_suscriptor_cliente` | **CASCADE** | Igual que el anterior. |
| vehiculo → tipo_vehiculo | `fk_vehiculo_tipo_vehiculo` | RESTRICT | Todo vehículo tiene un tipo. |
| vehiculo → cliente | `fk_vehiculo_cliente` | **SET NULL** | Si se borra un cliente, su carro y sus sesiones se quedan (supuesto de la Entrega 1); el carro pasa a "visitante". |
| suscripcion → cliente_suscriptor | `fk_suscripcion_cliente_suscriptor` | RESTRICT | Una suscripción es un contrato pagado: no se borra el cliente que lo firmó. |
| suscripcion → vehiculo | `fk_suscripcion_vehiculo` | RESTRICT | El contrato cubre un carro concreto. |
| suscripcion → plan_suscripcion | `fk_suscripcion_plan` | RESTRICT | No se borra un plan que ya se vendió. |
| sesion → vehiculo | `fk_sesion_vehiculo` | RESTRICT | Las sesiones son el registro de uso y de cobro. |
| sesion → espacio | `fk_sesion_espacio` | RESTRICT | Un espacio con historial no se borra; se pone en `mantenimiento`. |
| sesion → empleado | `fk_sesion_empleado_cierre` | **SET NULL** | Si un empleado se retira, la sesión sigue existiendo; solo se pierde quién la cerró. |
| pago → sesion | `fk_pago_sesion` | RESTRICT | Un pago es dinero: no se borra la sesión que lo explica. |
| pago → suscripcion | `fk_pago_suscripcion` | RESTRICT | Igual, para pagos de suscripción. |
| incidencia → sesion | `fk_incidencia_sesion` | **SET NULL** | La incidencia (un daño, un fraude) se conserva aunque la sesión ya no esté. |
| incidencia → empleado | `fk_incidencia_empleado` | RESTRICT | Toda incidencia debe tener quién la reportó (RF6). |

Resumen: **15 RESTRICT, 2 CASCADE, 3 SET NULL.**

## Casos que conviene saber explicar

- **Borrar un cliente suscriptor con contratos:** el CASCADE intenta borrar su fila en `cliente_suscriptor`, pero el RESTRICT de `suscripcion` lo impide. Resultado: **no se puede borrar**. Es lo que queremos: tiene contratos pagados.
- **Borrar un cliente ocasional:** se borra su fila de `cliente_ocasional` (CASCADE) y sus vehículos quedan sin dueño (SET NULL). Sus sesiones y pagos no se tocan.
- **Borrar un plan ya vendido:** no se puede (lo prueba el caso 15 de `scripts/probar_restricciones.sql`).
- **`auditoria_pago` no tiene FK a `pago`, a propósito.** Si la tuviera con RESTRICT, no se podría borrar un pago; con CASCADE, al borrar el pago se borraría su auditoría, que es justo la evidencia que queremos guardar.
