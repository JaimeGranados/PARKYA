-- 009_seguridad.sql
-- Crea: roles parkya_app y parkya_analista, la vista v_pagos_analisis y sus permisos.
-- Depende de: 001 a 008.
-- Explicacion: docs/seguridad-y-respaldos.md
--
-- Los roles son NOLOGIN: no tienen contrasena, asi que ninguna credencial queda en el
-- repositorio. En un servidor real se crea un usuario con LOGIN (y su contrasena fuera
-- del codigo) y se le da el rol:  GRANT parkya_app TO usuario_de_la_app;


-- ---------------------------------------------------------------------------
-- Roles. Los roles son de todo el servidor, no de una base: sobreviven al
-- DROP DATABASE de reconstruir.ps1. Por eso se crean solo si no existen.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'parkya_app') THEN
        CREATE ROLE parkya_app NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'parkya_analista') THEN
        CREATE ROLE parkya_analista NOLOGIN;
    END IF;
END;
$$;


-- ---------------------------------------------------------------------------
-- Vista para el analista: los pagos SIN datos personales.
-- Tiene lo que se necesita para reportes de ingresos (cuanto, cuando, como, en que
-- sede y de que tipo de vehiculo), pero no la placa, ni el nombre, ni el documento.
-- LEFT JOIN: los pagos de suscripcion no tienen sesion (ni sede), y tambien cuentan.
-- ---------------------------------------------------------------------------
CREATE VIEW v_pagos_analisis AS
SELECT p.id_pago,
       p.fecha_pago,
       p.monto,
       p.metodo_pago,
       CASE WHEN p.id_sesion IS NOT NULL THEN 'sesion' ELSE 'suscripcion' END AS origen,
       s.nombre  AS sede,
       tv.nombre AS tipo_vehiculo
FROM pago p
LEFT JOIN sesion ses          ON ses.id_sesion = p.id_sesion
LEFT JOIN sede s              ON s.id_sede = ses.id_sede
LEFT JOIN vehiculo v          ON v.placa = ses.placa
LEFT JOIN tipo_vehiculo tv    ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo;


-- ---------------------------------------------------------------------------
-- parkya_app: lo que usan las camaras, la caja y los empleados en la operacion diaria.
--   * Lee todo lo que necesita para trabajar.
--   * Registra entradas (con el procedimiento o INSERT en sesion), vehiculos temporales
--     e incidencias.
--   * Registra salidas con el procedimiento (UPDATE en sesion, INSERT en pago).
--   * NO puede borrar nada, ni cambiar un pago, ni tocar tarifas o planes.
-- ---------------------------------------------------------------------------
GRANT USAGE ON SCHEMA public TO parkya_app;

GRANT SELECT ON sede, tipo_vehiculo, espacio, tarifa, empleado, plan_suscripcion,
                cliente, cliente_ocasional, cliente_suscriptor, vehiculo, suscripcion,
                sesion, pago, incidencia
      TO parkya_app;

GRANT INSERT ON sesion, vehiculo, incidencia, pago TO parkya_app;
GRANT UPDATE (hora_salida, valor_cobrado, id_empleado_cierre) ON sesion TO parkya_app;

GRANT EXECUTE ON FUNCTION fn_tarifa_vigente(INTEGER, INTEGER, DATE) TO parkya_app;
GRANT EXECUTE ON FUNCTION fn_calcular_cobro(INTEGER, TIMESTAMP) TO parkya_app;
GRANT EXECUTE ON PROCEDURE sp_registrar_entrada(VARCHAR, VARCHAR, VARCHAR) TO parkya_app;
GRANT EXECUTE ON PROCEDURE sp_registrar_salida(VARCHAR, VARCHAR, VARCHAR) TO parkya_app;


-- ---------------------------------------------------------------------------
-- parkya_analista: hace reportes. Solo lee, y solo vistas sin datos personales.
-- No tiene permiso sobre ninguna tabla: la vista se ejecuta con los permisos de su
-- dueno, asi que el analista ve el resultado sin poder leer cliente, vehiculo, etc.
-- ---------------------------------------------------------------------------
GRANT USAGE ON SCHEMA public TO parkya_analista;

GRANT SELECT ON v_pagos_analisis, v_ocupacion_actual TO parkya_analista;
