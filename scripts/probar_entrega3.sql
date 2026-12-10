-- probar_entrega3.sql
-- Comprueba las piezas de la Entrega 3: funciones, procedimientos, triggers, transaccion
-- y roles (31 pruebas).
-- Cada prueba muestra lo esperado y lo obtenido. No deja datos: todo corre dentro de
-- una transaccion que termina en ROLLBACK.
--
-- Uso (despues de ./scripts/reconstruir.ps1):
--   psql -X -d parkya -f scripts/probar_entrega3.sql

BEGIN;

-- Ejecuta una sentencia y dice si la base la acepto o la rechazo (con el mensaje).
-- Si la rechaza, PostgreSQL deshace solo esa sentencia y la prueba sigue.
CREATE FUNCTION pg_temp.intentar(sentencia TEXT)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
BEGIN
    EXECUTE sentencia;
    RETURN 'ACEPTADO';
EXCEPTION WHEN OTHERS THEN
    RETURN 'RECHAZADO: ' || SQLERRM;
END;
$$;


-- ===== Funciones =====

SELECT '1. Tarifa de carro en Centro hoy' AS prueba, '4500' AS esperado,
       fn_tarifa_vigente(s.id_sede, t.id_tipo_vehiculo, CURRENT_DATE) AS obtenido
FROM sede s, tipo_vehiculo t
WHERE s.nombre = 'ParkYa Centro' AND t.nombre = 'carro';

SELECT '2. Tarifa de carro en Centro hace 200 dias' AS prueba, '4000' AS esperado,
       fn_tarifa_vigente(s.id_sede, t.id_tipo_vehiculo, CURRENT_DATE - 200) AS obtenido
FROM sede s, tipo_vehiculo t
WHERE s.nombre = 'ParkYa Centro' AND t.nombre = 'carro';

-- Verificacion contra un calculo hecho por otro camino: el seed de volumen calculo
-- valor_cobrado con su propia formula. La funcion debe dar lo mismo en todas.
SELECT '3. fn_calcular_cobro = valor_cobrado del seed (sesiones VOL)' AS prueba,
       'todas iguales' AS esperado,
       count(*) FILTER (WHERE fn_calcular_cobro(id_sesion, hora_salida) = valor_cobrado)
         || ' de ' || count(*) AS obtenido
FROM sesion
WHERE placa LIKE 'VOL%';

SELECT '4. Cobro de ABC123 (suscripcion activa)' AS prueba, '0' AS esperado,
       fn_calcular_cobro(id_sesion, now()::timestamp) AS obtenido
FROM sesion
WHERE placa = 'ABC123' AND hora_salida IS NULL;


-- ===== Trigger de validacion (tg_sesion_validar_entrada) =====

SELECT '5. Carro en un espacio de moto' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar($q$INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada)
                           SELECT 'TUV567', id_sede, 'C-02', now() FROM sede WHERE nombre = 'ParkYa Centro'$q$) AS obtenido;

SELECT '6. Camioneta en un espacio en mantenimiento' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar($q$INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada)
                           SELECT 'UVW678', id_sede, 'B-08', now() FROM sede WHERE nombre = 'ParkYa Centro'$q$) AS obtenido;

SELECT '7. Carro en un espacio de carro libre' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar($q$INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada)
                           SELECT 'TUV567', id_sede, 'A-08', now() FROM sede WHERE nombre = 'ParkYa Centro'$q$) AS obtenido;


-- ===== Procedimiento sp_registrar_salida =====

SELECT '8. Salida de QRS345 (paga)' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_salida('QRS345', '90000001', 'efectivo')$q$) AS obtenido;

SELECT '9. QRS345: sesion cerrada y pago igual al valor cobrado' AS prueba,
       'cerrada, pago = valor' AS esperado,
       CASE WHEN ses.hora_salida IS NOT NULL AND p.monto = ses.valor_cobrado
            THEN 'cerrada, pago = valor (' || p.monto || ')'
            ELSE 'MAL' END AS obtenido
FROM sesion ses
JOIN pago p ON p.id_sesion = ses.id_sesion
WHERE ses.placa = 'QRS345'
  AND ses.hora_salida = (SELECT max(hora_salida) FROM sesion WHERE placa = 'QRS345');

SELECT '10. Salida de ABC123 (suscripcion)' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_salida('ABC123', NULL, 'app')$q$) AS obtenido;

SELECT '10b. ABC123: valor 0 y sin pago' AS prueba, 'valor 0, 0 pagos' AS esperado,
       'valor ' || ses.valor_cobrado || ', ' || count(p.id_pago) || ' pagos' AS obtenido
FROM sesion ses
LEFT JOIN pago p ON p.id_sesion = ses.id_sesion
WHERE ses.placa = 'ABC123'
  AND ses.hora_salida = (SELECT max(hora_salida) FROM sesion WHERE placa = 'ABC123')
GROUP BY ses.valor_cobrado;

SELECT '11. Cobrar dos veces a QRS345' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_salida('QRS345', '90000001', 'efectivo')$q$) AS obtenido;

SELECT '12. Empleado de Centro cierra una sesion de Norte' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_salida('HJK789', '90000001', 'tarjeta')$q$) AS obtenido;


-- ===== Transaccion: todo o nada =====
-- El procedimiento cierra la sesion y DESPUES inserta el pago. Con un metodo invalido
-- el pago falla; como todo es una transaccion, el cierre tambien se deshace.

SELECT '13. Salida de KLN012 con metodo de pago invalido' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_salida('KLN012', '90000004', 'bitcoin')$q$) AS obtenido;

SELECT '14. KLN012 sigue adentro (no quedo cerrada sin pago)' AS prueba, '1 sesion abierta' AS esperado,
       count(*) || ' sesion abierta' AS obtenido
FROM sesion
WHERE placa = 'KLN012' AND hora_salida IS NULL;


-- ===== Trigger de auditoria (tg_pago_auditoria) =====

UPDATE pago SET monto = monto + 1000
WHERE id_pago = (SELECT max(id_pago) FROM pago);

DELETE FROM pago
WHERE id_pago = (SELECT max(id_pago) FROM pago);

SELECT '15. Cambio y borrado de un pago quedan auditados' AS prueba,
       'UPDATE, DELETE' AS esperado,
       string_agg(operacion, ', ' ORDER BY id_auditoria) AS obtenido
FROM auditoria_pago;


-- ===== Roles (migracion 009) =====
-- intentar_como cambia de rol solo para esa sentencia (SET LOCAL ROLE) y despues vuelve.
-- Necesita que el usuario de la prueba pueda usar esos roles (por ejemplo, postgres).
CREATE FUNCTION pg_temp.intentar_como(rol TEXT, sentencia TEXT)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
BEGIN
    EXECUTE format('SET LOCAL ROLE %I', rol);
    EXECUTE sentencia;
    RESET ROLE;
    RETURN 'ACEPTADO';
EXCEPTION WHEN OTHERS THEN
    RETURN 'RECHAZADO: ' || SQLERRM;
END;
$$;

SELECT '16. Analista lee la vista de pagos' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar_como('parkya_analista', 'SELECT * FROM v_pagos_analisis') AS obtenido;

SELECT '17. Analista lee la tabla cliente (datos personales)' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar_como('parkya_analista', 'SELECT * FROM cliente') AS obtenido;

SELECT '18. Aplicacion registra una salida' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar_como('parkya_app', $q$CALL sp_registrar_salida('KLN012', '90000004', 'efectivo')$q$) AS obtenido;

SELECT '19. Aplicacion registra una entrada' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar_como('parkya_app', $q$INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada)
                                              SELECT 'LMP123', id_sede, 'B-01', now() FROM sede WHERE nombre = 'ParkYa Centro'$q$) AS obtenido;

SELECT '20. Aplicacion cambia el monto de un pago' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar_como('parkya_app', 'UPDATE pago SET monto = 1 WHERE id_pago = 1') AS obtenido;

SELECT '21. Aplicacion borra una sesion' AS prueba, 'RECHAZADO' AS esperado,
       pg_temp.intentar_como('parkya_app', 'DELETE FROM sesion WHERE id_sesion = 1') AS obtenido;


-- ===== Procedimiento sp_registrar_entrada =====
-- Comprueba que exista lo que recibe y falla con RAISE EXCEPTION y un mensaje claro.
-- (Al llegar aqui ya estan adentro, por las pruebas anteriores: TUV567 en A-08 y LMP123
-- en B-01 de Centro. Siguen adentro desde el seed: DEF456 en B-06 y TMP0001 en B-05.)

SELECT '22. Entrada de BCD234 en A-06 de Centro' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('BCD234', 'ParkYa Centro', 'A-06')$q$) AS obtenido;

SELECT '23. BCD234 quedo con una sesion abierta en A-06' AS prueba, '1 sesion abierta en A-06' AS esperado,
       count(*) || ' sesion abierta en ' || min(numero_espacio) AS obtenido
FROM sesion
WHERE placa = 'BCD234' AND hora_salida IS NULL;

SELECT '24. Vehiculo que no esta registrado' AS prueba, 'RECHAZADO: no esta registrado' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('ZZZ999', 'ParkYa Centro', 'A-05')$q$) AS obtenido;

SELECT '25. Sede que no existe' AS prueba, 'RECHAZADO: no existe la sede' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('GHJ678', 'ParkYa Este', 'A-05')$q$) AS obtenido;

SELECT '26. Espacio que no existe' AS prueba, 'RECHAZADO: no existe' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('GHJ678', 'ParkYa Centro', 'Z-99')$q$) AS obtenido;

SELECT '27. Vehiculo que ya esta adentro' AS prueba, 'RECHAZADO: ya esta adentro' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('DEF456', 'ParkYa Centro', 'B-07')$q$) AS obtenido;

SELECT '28. Espacio ocupado' AS prueba, 'RECHAZADO: esta ocupado' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('GHJ678', 'ParkYa Centro', 'B-05')$q$) AS obtenido;

SELECT '29. Moto en un puesto de carro (lo rechaza el trigger)' AS prueba, 'RECHAZADO: no es del tipo' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_entrada('CDE34F', 'ParkYa Centro', 'A-05')$q$) AS obtenido;

SELECT '30. Salida cerrada por un empleado que no existe' AS prueba, 'RECHAZADO: no existe un empleado' AS esperado,
       pg_temp.intentar($q$CALL sp_registrar_salida('RST456', '99999999', 'efectivo')$q$) AS obtenido;

SELECT '31. Aplicacion registra una entrada con el procedimiento' AS prueba, 'ACEPTADO' AS esperado,
       pg_temp.intentar_como('parkya_app', $q$CALL sp_registrar_entrada('GHJ678', 'ParkYa Centro', 'A-03')$q$) AS obtenido;

ROLLBACK;
