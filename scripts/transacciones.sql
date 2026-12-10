-- transacciones.sql: tres transacciones del negocio, una que se confirma, una que se
-- deshace con ROLLBACK y una que usa ROLLBACK TO SAVEPOINT. Ademas, que pasa si una
-- sentencia falla dentro de una transaccion.
--
-- OJO: la transaccion 1 y la 3 SI guardan datos. Reconstruir la base antes de correrlo
-- otra vez:  ./scripts/reconstruir.ps1
--
-- Uso:
--   psql -X -d parkya -f scripts/transacciones.sql
--   (sin ON_ERROR_STOP: los errores de los pasos 3c y 4b son parte de la demostracion)
-- En pgAdmin: ejecutar UNA linea a la vez, en orden. Para la transaccion 3, desactivar
-- "Auto rollback on error" (flecha junto al boton Ejecutar), si esta activado; si no,
-- pgAdmin deshace toda la transaccion apenas ocurre el error.


-- ===== Transaccion 1: se CONFIRMA (COMMIT) =====
-- Llega un carro sin placa registrada. Hay que registrar el vehiculo temporal Y abrir
-- su sesion: si solo se hace lo primero, queda un vehiculo "fantasma" que nunca entro.

BEGIN;
INSERT INTO vehiculo (placa, id_tipo_vehiculo, id_cliente)
SELECT 'TMP0003', id_tipo_vehiculo, NULL FROM tipo_vehiculo WHERE nombre = 'carro';
CALL sp_registrar_entrada('TMP0003', 'ParkYa Centro', 'A-08');
COMMIT;

-- Que queda: el vehiculo y su sesion abierta, los dos. Las otras sesiones los ven.
SELECT '1. COMMIT' AS transaccion, v.placa, ses.numero_espacio, ses.hora_entrada, ses.hora_salida
FROM vehiculo v
JOIN sesion ses ON ses.placa = v.placa
WHERE v.placa = 'TMP0003';


-- ===== Transaccion 2: se DESHACE (ROLLBACK) =====
-- El administrador va a subir la tarifa de carro en Centro, pero escribe 45000 en vez
-- de 4500. Lo ve en la consulta de revision y deshace todo.

BEGIN;
UPDATE tarifa SET valor_hora = 45000
WHERE vigencia_hasta IS NULL
  AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro')
  AND id_tipo_vehiculo = (SELECT id_tipo_vehiculo FROM tipo_vehiculo WHERE nombre = 'carro');

-- Dentro de la transaccion el cambio se ve (45000). Ninguna otra sesion lo ve todavia.
SELECT '2. antes del ROLLBACK' AS momento, valor_hora FROM tarifa
WHERE vigencia_hasta IS NULL
  AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro')
  AND id_tipo_vehiculo = (SELECT id_tipo_vehiculo FROM tipo_vehiculo WHERE nombre = 'carro');
ROLLBACK;

-- Que queda: nada. La tarifa sigue en 4500, como si el UPDATE nunca hubiera existido.
SELECT '2. despues del ROLLBACK' AS momento, valor_hora FROM tarifa
WHERE vigencia_hasta IS NULL
  AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro')
  AND id_tipo_vehiculo = (SELECT id_tipo_vehiculo FROM tipo_vehiculo WHERE nombre = 'carro');


-- ===== Transaccion 3: ROLLBACK TO SAVEPOINT =====
-- TMP0003 sale y paga. Despues el empleado intenta reportar una incidencia, pero se
-- equivoca en el tipo. No queremos perder la salida y el pago por un error en la
-- incidencia: el SAVEPOINT marca hasta donde todo estaba bien.

BEGIN;
-- 3a. Salida y pago (lo importante).
CALL sp_registrar_salida('TMP0003', '90000001', 'efectivo');

-- 3b. Punto de guardado: hasta aqui todo esta bien.
SAVEPOINT antes_de_incidencia;

-- 3c. ERROR: 'rayon' no es un tipo de incidencia valido (ck_incidencia_tipo).
INSERT INTO incidencia (id_sesion, id_empleado, tipo_incidencia, descripcion)
SELECT ses.id_sesion, e.id_empleado, 'rayon', 'Rayon en la puerta derecha'
FROM sesion ses, empleado e
WHERE ses.placa = 'TMP0003' AND e.documento = '90000001';

-- 3d. Despues de un error, la transaccion queda ABORTADA: cualquier sentencia da
--     "current transaction is aborted, commands ignored until end of transaction block".
SELECT 'esto no se ejecuta' AS prueba;

-- 3e. Volver al punto de guardado: se deshace solo lo que vino despues (el INSERT
--     fallido) y la transaccion vuelve a funcionar. La salida y el pago siguen ahi.
ROLLBACK TO SAVEPOINT antes_de_incidencia;

-- 3f. Ahora la incidencia con el tipo correcto.
INSERT INTO incidencia (id_sesion, id_empleado, tipo_incidencia, descripcion)
SELECT ses.id_sesion, e.id_empleado, 'dano', 'Rayon en la puerta derecha'
FROM sesion ses, empleado e
WHERE ses.placa = 'TMP0003' AND e.documento = '90000001';
COMMIT;

-- Que queda: la sesion cerrada, su pago y UNA incidencia (la de tipo 'dano').
-- La incidencia mala no existe: se deshizo con el ROLLBACK TO SAVEPOINT.
SELECT '3. SAVEPOINT' AS transaccion, ses.placa, ses.hora_salida, ses.valor_cobrado,
       (SELECT count(*) FROM pago p WHERE p.id_sesion = ses.id_sesion)       AS pagos,
       (SELECT string_agg(i.tipo_incidencia, ', ') FROM incidencia i
         WHERE i.id_sesion = ses.id_sesion)                                  AS incidencias
FROM sesion ses
WHERE ses.placa = 'TMP0003';


-- ===== 4. Que pasa si una sentencia falla y NO hay savepoint =====
-- Se pierde TODA la transaccion, tambien lo que habia salido bien antes del error.

BEGIN;
-- 4a. Este cambio sale bien: el espacio C-03 de Centro pasa a mantenimiento.
UPDATE espacio SET estado = 'mantenimiento'
WHERE numero_espacio = 'C-03'
  AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro');

-- 4b. ERROR: 'cerrado' no es un estado valido (ck_espacio_estado).
UPDATE espacio SET estado = 'cerrado'
WHERE numero_espacio = 'C-04'
  AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro');

-- 4c. La transaccion esta abortada: COMMIT ya no puede guardar nada. PostgreSQL
--     responde ROLLBACK en vez de COMMIT.
COMMIT;

-- Que queda: C-03 sigue 'activo'. El cambio que si habia salido bien (4a) tambien se perdio.
SELECT '4. sin savepoint' AS caso, numero_espacio, estado
FROM espacio
WHERE numero_espacio IN ('C-03', 'C-04')
  AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro')
ORDER BY numero_espacio;
