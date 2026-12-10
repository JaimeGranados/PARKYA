-- demo_entrega3.sql: guion para la demo en vivo de la Entrega 3 (pgAdmin, base parkya).
-- Cada bloque: seleccionarlo con el mouse y presionar F5.
--
-- OJO: esta demo SI cambia datos (registra salidas y pagos). Antes de empezar, y al
-- terminar, reconstruir la base:  ./scripts/reconstruir.ps1
-- Para una prueba automatica que no deja datos: scripts/probar_entrega3.sql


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
CALL sp_registrar_salida('QRS345', '90000001', 'efectivo');


-- ===== Bloque 4. Transaccion: todo o nada =====
-- 4a. KLN012 sale con un metodo de pago que no existe. El procedimiento alcanza a cerrar
--     la sesion, pero el INSERT del pago falla (ck_pago_metodo) -> ERROR.
CALL sp_registrar_salida('KLN012', '90000004', 'bitcoin');

-- 4b. La sesion de KLN012 sigue ABIERTA: el cierre tambien se deshizo.
--     Sin transaccion, el carro figuraria como "salio" y nadie habria pagado.
SELECT placa, hora_entrada, hora_salida, valor_cobrado
FROM sesion
WHERE placa = 'KLN012' AND hora_salida IS NULL;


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
