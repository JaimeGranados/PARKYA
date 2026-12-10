# Seguridad y respaldos

## 1. Roles (migración `009_seguridad.sql`)

**Idea:** cada quien puede hacer solo lo que su trabajo necesita (privilegio mínimo). Si alguien roba la clave de la aplicación, no puede borrar pagos; si un analista se equivoca, no puede dañar nada.

| Rol | Quién lo usa | Puede | No puede |
|---|---|---|---|
| `parkya_app` | La aplicación de las sedes: cámaras, caja, empleados. | Leer las tablas; registrar entradas (con `sp_registrar_entrada` o `INSERT` en `sesion`), vehículos temporales e incidencias; registrar salidas con `sp_registrar_salida` (cierra la sesión y crea el pago). | Borrar nada. Cambiar un pago. Cambiar tarifas, planes o sedes. Leer `auditoria_pago`. |
| `parkya_analista` | Quien hace reportes de ingresos y ocupación. | Leer las vistas `v_pagos_analisis` y `v_ocupacion_actual`. | Leer cualquier tabla (sobre todo `cliente`, `empleado`, `vehiculo`). Cambiar datos. |

- Los dos roles son `NOLOGIN` y **no tienen contraseña**: en el repositorio no hay ninguna credencial. En un servidor real se crea un usuario con contraseña (fuera del código) y se le da el rol: `GRANT parkya_app TO usuario_caja;`.
- Las tareas de administración (cambiar tarifas, vender planes, corregir datos) las hace el dueño de la base, no estos roles.
- `parkya_app` solo puede actualizar 3 columnas de `sesion` (`hora_salida`, `valor_cobrado`, `id_empleado_cierre`): justo las que cambia al registrar la salida.

### Vista de acceso restringido: `v_pagos_analisis`

Los pagos con lo que un reporte de ingresos necesita: fecha, monto, método, origen (sesión o suscripción), sede y tipo de vehículo. **No** tiene placa, nombre, documento, teléfono ni correo.

El analista no tiene permiso sobre la tabla `pago` ni sobre `cliente`, pero sí sobre la vista. La vista se ejecuta con los permisos de su dueño, así que el analista ve el resultado sin poder leer las tablas que hay detrás.

```sql
-- Ejemplo de reporte del analista: ingresos por sede este mes
SELECT COALESCE(sede, 'Suscripciones') AS sede, count(*) AS pagos, sum(monto) AS total
FROM v_pagos_analisis
WHERE fecha_pago >= date_trunc('month', CURRENT_DATE)
GROUP BY 1
ORDER BY 1;
```

### Datos personales y cómo se protegen

| Tabla | Columnas personales | Medida |
|---|---|---|
| cliente | nombre, documento, telefono, correo | El analista no puede leer la tabla; solo ve vistas sin estas columnas. |
| empleado | nombre, documento | Igual. |
| vehiculo | placa | Igual. La placa, junto con las sesiones, dice dónde estuvo una persona y a qué hora. |
| todas | — | En el repositorio no hay datos reales: los seeds son inventados. Las copias de la base no se suben al repositorio (`respaldos/` está en `.gitignore`). |

## 2. Respaldos

| Pregunta | Respuesta |
|---|---|
| **¿Con qué?** | `scripts/respaldar.ps1`, que usa `pg_dump -F c` (copia completa y comprimida: tablas, datos, funciones, triggers, vistas y permisos). |
| **¿Cada cuánto?** | Una copia **diaria a las 11:00 p. m.** (después del cierre de caja), programada con el Programador de tareas de Windows. Una copia extra **antes de aplicar cualquier migración nueva**. |
| **¿Cuántas se guardan?** | Las de los últimos **7 días** (el script borra las más viejas). |
| **¿Dónde?** | En un disco distinto al de la base (por ejemplo `D:\respaldos-parkya`) y una copia semanal en la nube de la empresa. **Nunca en el repositorio**: tienen datos personales. |
| **¿Cómo sé que sirve?** | `scripts/probar_restauracion.ps1`: restaura la copia en una base nueva y vacía (`parkya_restaurada`) y compara cuántas filas tiene cada tabla con la original. Evidencia en `evidencia-restauracion.txt`. |

**Por qué diaria:** si el servidor se daña, lo máximo que se pierde es un día de sesiones y pagos, y esos pagos también están en los comprobantes de la caja.

### Comandos

```powershell
./scripts/respaldar.ps1                       # crea respaldos/parkya_AAAA-MM-DD_HHMM.dump
./scripts/probar_restauracion.ps1 | Out-File -Encoding utf8 docs/evidencia-restauracion.txt
```

Restaurar a mano en una base vacía:

```powershell
psql -d postgres -c "CREATE DATABASE parkya_nueva TEMPLATE template0;"
pg_restore -d parkya_nueva respaldos\parkya_2026-12-09_2300.dump
```

Programar la copia diaria (una sola vez, en PowerShell como administrador):

```powershell
$accion = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-File E:\ruta\PARKYA\scripts\respaldar.ps1 -Carpeta D:\respaldos-parkya"
$hora   = New-ScheduledTaskTrigger -Daily -At 11pm
Register-ScheduledTask -TaskName "Respaldo ParkYa" -Action $accion -Trigger $hora
```

La tarea necesita que `psql`/`pg_dump` estén en el PATH y que las variables `PGHOST`, `PGUSER` y `PGPASSWORD` estén definidas para el usuario de Windows que la ejecuta (o un archivo `pgpass.conf`), nunca escritas en el script.
