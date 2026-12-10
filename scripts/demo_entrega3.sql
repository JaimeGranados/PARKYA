-- demo_entrega3.sql: guion para la demo en vivo de la Entrega 3 (pgAdmin, base parkya).
-- Cada bloque: seleccionarlo con el mouse y presionar F5.
--
-- OJO: esta demo SI cambia datos (registra salidas y pagos). Antes de empezar, y al
-- terminar, reconstruir la base:  ./scripts/reconstruir.ps1
-- Para una prueba automatica que no deja datos: scripts/probar_entrega3.sql
--
-- Lo que la rubrica pide ver en la demostracion, y donde esta:
--   * un procedimiento fallando ........ bloque 3 (3d y 3g: RAISE EXCEPTION con mensaje claro)
--   * un disparador actuando ........... bloque 2 (BEFORE rechaza) y bloque 5 (AFTER audita)
--   * una transaccion deshecha ......... bloque 4 (4a: el CALL se deshace; 4c: ROLLBACK;
--                                        4d: ROLLBACK TO SAVEPOINT)
--   * dos usuarios a la vez ............ bloque 6 (anomalia y nivel de aislamiento)


-- ===== Bloque 1. Funciones =====
-- 1a. Cuanto vale la hora de carro en ParkYa Centro hoy y hace 200 dias? (4500 y 4000)
SELECT fn_tarifa_vigente(s.id_sede, t.id_tipo_vehiculo, CURRENT_DATE)       AS hoy,
       fn_tarifa_vigente(s.id_sede, t.id_tipo_vehiculo, CURRENT_DATE - 200) AS hace_200_dias
FROM sede s, tipo_vehiculo t
WHERE s.nombre = 'ParkYa Centro' AND t.nombre = 'carro';

-- 1b. Cuanto pagaria cada vehiculo parqueado si saliera ya? (consulta 9 del banco)
SELECT ses.placa, s.nombre AS sede, ses.hora_entrada,
       fn_calcular_cobro(ses.id_sesion, now()::timestamp) AS pagaria_ahora
FROM sesion ses
JOIN sede s ON s.id_sede = ses.id_sede
WHERE ses.hora_salida IS NULL
ORDER BY pagaria_ahora DESC;


-- ===== Bloque 2. Trigger de validacion: la base no deja entrar mal un vehiculo =====
-- Ejecutar UNA linea a la vez. Cada una debe dar ERROR con el mensaje del trigger.

-- 2a. Un carro (TUV567) en un puesto de moto (C-02) -> "no es del tipo del espacio"
INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada) SELECT 'TUV567', id_sede, 'C-02', now() FROM sede WHERE nombre = 'ParkYa Centro';

-- 2b. Una camioneta (UVW678) en B-08, que esta en mantenimiento -> "esta en mantenimiento"
INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada) SELECT 'UVW678', id_sede, 'B-08', now() FROM sede WHERE nombre = 'ParkYa Centro';


-- ===== Bloque 3. Procedimiento: registrar la salida de un vehiculo =====
-- 3a. QRS345 sale y paga en efectivo. Mensaje: "Salida de QRS345: valor cobrado ..."
CALL sp_registrar_salida('QRS345', '90000001', 'efectivo');

-- 3b. Quedo la sesion cerrada y su pago, con el mismo valor:
SELECT ses.placa, ses.hora_salida, ses.valor_cobrado, p.monto, p.metodo_pago
FROM sesion ses
JOIN pago p ON p.id_sesion = ses.id_sesion
WHERE ses.placa = 'QRS345'
ORDER BY ses.hora_salida DESC
LIMIT 1;

-- 3c. ABC123 tiene suscripcion activa: sale con valor 0 y no se crea pago.
CALL sp_registrar_salida('ABC123', NULL, 'app');

-- 3d. Intentar cobrar otra vez a QRS345 -> ERROR "no tiene una sesion abierta"
--     (el procedimiento comprueba lo que recibe y falla con RAISE EXCEPTION)
CALL sp_registrar_salida('QRS345', '90000001', 'efectivo');

-- 3e. Segundo procedimiento: entra BCD234 al espacio A-06 de Centro.
--     Mensaje: "Entrada de BCD234 en ParkYa Centro A-06"
CALL sp_registrar_entrada('BCD234', 'ParkYa Centro', 'A-06');

-- 3f. Quedo su sesion abierta:
SELECT placa, numero_espacio, hora_entrada, hora_salida
FROM sesion
WHERE placa = 'BCD234' AND hora_salida IS NULL;

-- 3g. Fallas del procedimiento, cada una con su mensaje (ejecutar UNA linea a la vez):
CALL sp_registrar_entrada('ZZZ999', 'ParkYa Centro', 'A-05');   -- "no esta registrado"
CALL sp_registrar_entrada('BCD234', 'ParkYa Centro', 'A-05');   -- "ya esta adentro"
CALL sp_registrar_entrada('GHJ678', 'ParkYa Centro', 'A-06');   -- "esta ocupado"

-- 3h. El procedimiento y el trigger juntos: el procedimiento deja pasar a la moto CDE34F,
--     pero al hacer el INSERT el trigger la rechaza: "no es del tipo del espacio".
CALL sp_registrar_entrada('CDE34F', 'ParkYa Centro', 'A-05');


-- ===== Bloque 4. Transaccion: todo o nada =====
-- 4a. KLN012 sale con un metodo de pago que no existe. El procedimiento alcanza a cerrar
--     la sesion, pero el INSERT del pago falla (ck_pago_metodo) -> ERROR.
CALL sp_registrar_salida('KLN012', '90000004', 'bitcoin');

-- 4b. La sesion de KLN012 sigue ABIERTA: el cierre tambien se deshizo.
--     Sin transaccion, el carro figuraria como "salio" y nadie habria pagado.
SELECT placa, hora_entrada, hora_salida, valor_cobrado
FROM sesion
WHERE placa = 'KLN012' AND hora_salida IS NULL;

-- Las tres transacciones de la rubrica (version completa y comentada:
-- scripts/transacciones.sql). Ejecutar UNA linea a la vez.

-- 4b. Transaccion que se CONFIRMA: vehiculo temporal + su entrada, juntos.
BEGIN;
INSERT INTO vehiculo (placa, id_tipo_vehiculo, id_cliente) SELECT 'TMP0003', id_tipo_vehiculo, NULL FROM tipo_vehiculo WHERE nombre = 'carro';
CALL sp_registrar_entrada('TMP0003', 'ParkYa Centro', 'A-08');
COMMIT;
SELECT placa, numero_espacio, hora_entrada FROM sesion WHERE placa = 'TMP0003';   -- quedo todo

-- 4c. Transaccion que se DESHACE: tarifa de 45000 por error.
BEGIN;
UPDATE tarifa SET valor_hora = 45000 WHERE vigencia_hasta IS NULL AND id_sede = (SELECT id_sede FROM sede WHERE nombre = 'ParkYa Centro') AND id_tipo_vehiculo = (SELECT id_tipo_vehiculo FROM tipo_vehiculo WHERE nombre = 'carro');
SELECT fn_tarifa_vigente(s.id_sede, t.id_tipo_vehiculo, CURRENT_DATE) FROM sede s, tipo_vehiculo t WHERE s.nombre = 'ParkYa Centro' AND t.nombre = 'carro';   -- 45000 (solo aqui)
ROLLBACK;
SELECT fn_tarifa_vigente(s.id_sede, t.id_tipo_vehiculo, CURRENT_DATE) FROM sede s, tipo_vehiculo t WHERE s.nombre = 'ParkYa Centro' AND t.nombre = 'carro';   -- 4500 otra vez

-- 4d. ROLLBACK TO SAVEPOINT: la salida de TMP0003 se queda, la incidencia mala no.
--     En pgAdmin: desactivar "Auto rollback on error" antes de este bloque, si esta activo.
BEGIN;
CALL sp_registrar_salida('TMP0003', '90000001', 'efectivo');
SAVEPOINT antes_de_incidencia;
INSERT INTO incidencia (id_sesion, id_empleado, tipo_incidencia, descripcion) SELECT ses.id_sesion, e.id_empleado, 'rayon', 'Rayon en la puerta' FROM sesion ses, empleado e WHERE ses.placa = 'TMP0003' AND e.documento = '90000001';   -- ERROR: tipo invalido
SELECT 1;   -- ERROR "current transaction is aborted": despues de un error no corre nada
ROLLBACK TO SAVEPOINT antes_de_incidencia;
INSERT INTO incidencia (id_sesion, id_empleado, tipo_incidencia, descripcion) SELECT ses.id_sesion, e.id_empleado, 'dano', 'Rayon en la puerta' FROM sesion ses, empleado e WHERE ses.placa = 'TMP0003' AND e.documento = '90000001';
COMMIT;
SELECT ses.placa, ses.hora_salida, ses.valor_cobrado, i.tipo_incidencia FROM sesion ses LEFT JOIN incidencia i ON i.id_sesion = ses.id_sesion WHERE ses.placa = 'TMP0003';   -- cerrada, pagada, 1 incidencia 'dano'


-- ===== Bloque 5. Trigger de auditoria =====
-- 5a. Alguien le baja el monto al pago de QRS345 y despues lo borra.
UPDATE pago SET monto = 1000
WHERE id_sesion = (SELECT id_sesion FROM sesion WHERE placa = 'QRS345' ORDER BY hora_salida DESC NULLS LAST LIMIT 1);

DELETE FROM pago
WHERE id_sesion = (SELECT id_sesion FROM sesion WHERE placa = 'QRS345' ORDER BY hora_salida DESC NULLS LAST LIMIT 1);

-- 5b. Quedo todo registrado: que paso, el monto antes y despues, el usuario y la hora.
SELECT * FROM auditoria_pago ORDER BY id_auditoria;


-- ===== Bloque 6. Niveles de aislamiento (dos ventanas de pgAdmin) =====
-- Abrir DOS Query Tool sobre parkya: ventana A y ventana B. Ejecutar los pasos en orden.
--
-- Caso 1. Dos cajeros cobran el mismo carro al mismo tiempo (READ COMMITTED, el normal).
--   Anomalia que podria pasar: ACTUALIZACION PERDIDA (lost update) -> doble cobro. Los
--   dos leen "sesion abierta", los dos la cierran y los dos registran un pago.
--   La evita: el bloqueo de la fila + "AND hora_salida IS NULL" en el UPDATE. En READ
--   COMMITTED, cuando B por fin puede seguir, PostgreSQL vuelve a evaluar el WHERE con la
--   fila ya confirmada por A. (Con REPEATABLE READ, B fallaria con "could not serialize
--   access due to concurrent update" y la caja tendria que reintentar.)
--
--   [A] BEGIN;
--   [A] CALL sp_registrar_salida('RST456', '90000004', 'efectivo');
--         (A cerro la sesion pero todavia no confirma)
--   [B] CALL sp_registrar_salida('RST456', '90000005', 'tarjeta');
--         (B se queda ESPERANDO: la fila de la sesion esta bloqueada por A)
--   [A] COMMIT;
--   [B]   -> ERROR "La sesion de RST456 ya fue cerrada por otra caja"
--
--   Resultado: RST456 pago una sola vez. Por eso el UPDATE del procedimiento tiene
--   "AND hora_salida IS NULL": cuando B por fin puede seguir, vuelve a mirar la fila,
--   ve que ya esta cerrada y no cobra.
--
-- Caso 2. Cierre de caja mientras siguen entrando pagos (REPEATABLE READ).
--   Anomalia que podria pasar: LECTURA NO REPETIBLE / FANTASMA. El supervisor suma los
--   pagos dos veces en el mismo reporte y la segunda vez aparece un pago nuevo: el total
--   y el detalle no cuadran. La evita REPEATABLE READ (toda la transaccion ve la misma foto).
--
--   [A] BEGIN ISOLATION LEVEL REPEATABLE READ;
--   [A] SELECT count(*), sum(monto) FROM pago WHERE fecha_pago >= CURRENT_DATE;
--   [B] CALL sp_registrar_salida('KLN012', '90000004', 'efectivo');
--         (un pago nuevo de hoy, ya confirmado)
--   [A] SELECT count(*), sum(monto) FROM pago WHERE fecha_pago >= CURRENT_DATE;
--         -> el MISMO total que antes: el reporte no cambia a mitad del cierre
--   [A] COMMIT;
--   [A] SELECT count(*), sum(monto) FROM pago WHERE fecha_pago >= CURRENT_DATE;
--         -> ahora si aparece el pago de KLN012
--
--   Con READ COMMITTED (sin la primera linea de A), el segundo SELECT ya mostraria el
--   pago nuevo: dos partes del mismo reporte no cuadrarian entre si.


-- ===== Bloque 7. Roles: cada quien ve y hace solo lo suyo =====
-- Ejecutar UNA linea a la vez, en orden.

-- 7a. Ponerse en el lugar del analista.
SET ROLE parkya_analista;

-- 7b. Ingresos por sede este mes: funciona (vista sin datos personales).
SELECT COALESCE(sede, 'Suscripciones') AS sede, count(*) AS pagos, sum(monto) AS total FROM v_pagos_analisis WHERE fecha_pago >= date_trunc('month', CURRENT_DATE) GROUP BY 1 ORDER BY 1;

-- 7c. Ver los clientes -> ERROR "permission denied for table cliente"
SELECT nombre, documento, telefono FROM cliente;

-- 7d. Ahora como la aplicacion: cambiar un pago -> ERROR "permission denied for table pago"
SET ROLE parkya_app;
UPDATE pago SET monto = 1 WHERE id_pago = 1;

-- 7e. Volver al usuario normal (IMPORTANTE antes de seguir).
RESET ROLE;
