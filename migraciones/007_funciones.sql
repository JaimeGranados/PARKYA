-- 007_funciones.sql
-- Crea: fn_tarifa_vigente, fn_calcular_cobro y los procedimientos sp_registrar_entrada
--       y sp_registrar_salida.
-- Regla de nombres: todo parametro empieza con p_ y toda variable con v_, para que
-- ninguno se llame como una columna (WHERE placa = p_placa no es ambiguo).
-- Depende de: 001_catalogos.sql, 002_clientes_vehiculos.sql, 003_operacion.sql.
-- Explicacion de cada pieza: docs/entrega-3.md


-- ---------------------------------------------------------------------------
-- Funcion 1 (SQL): cuanto vale la hora en una sede, para un tipo de vehiculo, en una fecha.
-- Por que: el precio cambia con el tiempo (tarifa guarda el historial) y varias partes
-- del sistema necesitan "el precio de ese dia". Asi la regla se escribe una sola vez.
-- Devuelve NULL si ese dia no habia tarifa.
-- ---------------------------------------------------------------------------
CREATE FUNCTION fn_tarifa_vigente(p_id_sede INTEGER,
                                  p_id_tipo_vehiculo INTEGER,
                                  p_fecha DATE)
RETURNS NUMERIC
LANGUAGE sql
AS $$
    SELECT valor_hora
    FROM tarifa
    WHERE id_sede = p_id_sede
      AND id_tipo_vehiculo = p_id_tipo_vehiculo
      AND vigencia_desde <= p_fecha
      AND (vigencia_hasta IS NULL OR vigencia_hasta > p_fecha);
$$;


-- ---------------------------------------------------------------------------
-- Funcion 2 (PL/pgSQL): cuanto se le cobra a una sesion si sale a la hora indicada.
-- Reglas del negocio (RF2):
--   1. Si el vehiculo tenia una suscripcion activa el dia que entro, no paga (0).
--   2. Si no, paga horas x tarifa. Toda hora empezada se cobra completa (minimo 1).
--   3. Se usa la tarifa del dia en que entro (el precio que vio al entrar).
-- ---------------------------------------------------------------------------
CREATE FUNCTION fn_calcular_cobro(p_id_sesion INTEGER, p_hora_salida TIMESTAMP)
RETURNS NUMERIC
LANGUAGE plpgsql
AS $$
DECLARE
    v_placa        VARCHAR(10);
    v_id_sede      INTEGER;
    v_hora_entrada TIMESTAMP;
    v_id_tipo      INTEGER;
    v_valor_hora   NUMERIC;
    v_horas        INTEGER;
BEGIN
    -- Datos de la sesion y tipo del vehiculo.
    SELECT s.placa, s.id_sede, s.hora_entrada, v.id_tipo_vehiculo
    INTO v_placa, v_id_sede, v_hora_entrada, v_id_tipo
    FROM sesion s
    JOIN vehiculo v ON v.placa = s.placa
    WHERE s.id_sesion = p_id_sesion;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la sesion %', p_id_sesion;
    END IF;

    -- Regla 1: suscripcion activa (no cancelada) el dia de entrada.
    IF EXISTS (SELECT 1
               FROM suscripcion
               WHERE placa = v_placa
                 AND fecha_cancelacion IS NULL
                 AND v_hora_entrada::date BETWEEN fecha_inicio AND fecha_fin) THEN
        RETURN 0;
    END IF;

    -- Regla 2: horas redondeadas hacia arriba, minimo 1.
    v_horas := ceil(extract(epoch FROM (p_hora_salida - v_hora_entrada)) / 3600);
    IF v_horas < 1 THEN
        v_horas := 1;
    END IF;

    -- Regla 3: tarifa del dia de entrada.
    v_valor_hora := fn_tarifa_vigente(v_id_sede, v_id_tipo, v_hora_entrada::date);
    IF v_valor_hora IS NULL THEN
        RAISE EXCEPTION 'No hay tarifa vigente para la sesion %', p_id_sesion;
    END IF;

    RETURN v_horas * v_valor_hora;
END;
$$;


-- ---------------------------------------------------------------------------
-- Procedimiento 1: registrar la entrada de un vehiculo (RF1).
-- La camara lee la placa y el sistema le asigna un espacio. Antes de abrir la sesion
-- revisa que todo lo que recibe exista y tenga sentido; si no, falla con un mensaje
-- claro (RAISE EXCEPTION) en vez del error tecnico de una clave foranea.
--   1. El vehiculo esta registrado.
--   2. La sede existe.
--   3. El espacio existe en esa sede.
--   4. El vehiculo no esta ya adentro (no tiene otra sesion abierta).
--   5. El espacio esta libre.
-- Despues el INSERT dispara tg_sesion_validar_entrada (migracion 008), que revisa el
-- tipo del vehiculo contra el del espacio y que el espacio no este en mantenimiento.
--
-- Si dos camaras asignan el mismo espacio en el mismo instante, las dos pasan el paso 5;
-- el indice unico uq_sesion_abierta_espacio rechaza la segunda.
--
-- Ejemplo: CALL sp_registrar_entrada('BCD234', 'ParkYa Centro', 'A-06');
-- ---------------------------------------------------------------------------
CREATE PROCEDURE sp_registrar_entrada(p_placa VARCHAR,
                                      p_nombre_sede VARCHAR,
                                      p_numero_espacio VARCHAR)
LANGUAGE plpgsql
AS $$
DECLARE
    v_id_sede INTEGER;
BEGIN
    -- 1. El vehiculo debe estar registrado.
    IF NOT EXISTS (SELECT 1 FROM vehiculo WHERE placa = p_placa) THEN
        RAISE EXCEPTION 'El vehiculo % no esta registrado', p_placa;
    END IF;

    -- 2. La sede debe existir.
    SELECT id_sede
    INTO v_id_sede
    FROM sede
    WHERE nombre = p_nombre_sede;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe la sede %', p_nombre_sede;
    END IF;

    -- 3. El espacio debe existir en esa sede.
    IF NOT EXISTS (SELECT 1
                   FROM espacio
                   WHERE id_sede = v_id_sede
                     AND numero_espacio = p_numero_espacio) THEN
        RAISE EXCEPTION 'El espacio % no existe en %', p_numero_espacio, p_nombre_sede;
    END IF;

    -- 4. El vehiculo no puede estar ya adentro.
    IF EXISTS (SELECT 1
               FROM sesion
               WHERE placa = p_placa
                 AND hora_salida IS NULL) THEN
        RAISE EXCEPTION 'El vehiculo % ya esta adentro (tiene una sesion abierta)', p_placa;
    END IF;

    -- 5. El espacio debe estar libre.
    IF EXISTS (SELECT 1
               FROM sesion
               WHERE id_sede = v_id_sede
                 AND numero_espacio = p_numero_espacio
                 AND hora_salida IS NULL) THEN
        RAISE EXCEPTION 'El espacio % de % esta ocupado', p_numero_espacio, p_nombre_sede;
    END IF;

    -- 6. Abrir la sesion. Aqui actua el trigger de validacion (tipo y mantenimiento).
    INSERT INTO sesion (placa, id_sede, numero_espacio, hora_entrada)
    VALUES (p_placa, v_id_sede, p_numero_espacio, now());

    RAISE NOTICE 'Entrada de % en % %', p_placa, p_nombre_sede, p_numero_espacio;
END;
$$;


-- ---------------------------------------------------------------------------
-- Procedimiento 2: registrar la salida de un vehiculo (RF2, RF3 y RF9).
-- Hace 3 cosas que van JUNTAS: calcular el valor, cerrar la sesion y registrar el pago.
-- Un CALL es una sola transaccion: si algo falla (por ejemplo, un metodo de pago
-- invalido), PostgreSQL deshace todo y la sesion sigue abierta. Nunca queda un carro
-- "que salio" sin su pago.
--
-- p_documento_empleado NULL = cierre automatico (la camara leyo la placa).
-- Ejemplo: CALL sp_registrar_salida('QRS345', '90000001', 'efectivo');
-- ---------------------------------------------------------------------------
CREATE PROCEDURE sp_registrar_salida(p_placa VARCHAR,
                                     p_documento_empleado VARCHAR,
                                     p_metodo_pago VARCHAR)
LANGUAGE plpgsql
AS $$
DECLARE
    v_id_sesion   INTEGER;
    v_id_sede     INTEGER;
    v_id_empleado INTEGER;
    v_sede_empleado INTEGER;
    v_hora_salida TIMESTAMP := now();
    v_valor       NUMERIC;
BEGIN
    -- 1. Buscar la sesion abierta del vehiculo.
    SELECT id_sesion, id_sede
    INTO v_id_sesion, v_id_sede
    FROM sesion
    WHERE placa = p_placa
      AND hora_salida IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El vehiculo % no tiene una sesion abierta', p_placa;
    END IF;

    -- 2. El empleado que cierra debe existir y trabajar en la sede de la sesion.
    IF p_documento_empleado IS NOT NULL THEN
        SELECT id_empleado, id_sede
        INTO v_id_empleado, v_sede_empleado
        FROM empleado
        WHERE documento = p_documento_empleado;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'No existe un empleado con documento %', p_documento_empleado;
        END IF;

        IF v_sede_empleado <> v_id_sede THEN
            RAISE EXCEPTION 'El empleado % no trabaja en la sede de esta sesion', p_documento_empleado;
        END IF;
    END IF;

    -- 3. Calcular el valor.
    v_valor := fn_calcular_cobro(v_id_sesion, v_hora_salida);

    -- 4. Cerrar la sesion. "AND hora_salida IS NULL" evita cobrar dos veces si otra
    --    caja la cerro al mismo tiempo (ver demo de aislamiento en docs/entrega-3.md).
    UPDATE sesion
    SET hora_salida        = v_hora_salida,
        valor_cobrado      = v_valor,
        id_empleado_cierre = v_id_empleado
    WHERE id_sesion = v_id_sesion
      AND hora_salida IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La sesion de % ya fue cerrada por otra caja', p_placa;
    END IF;

    -- 5. Registrar el pago (si la cubre una suscripcion, el valor es 0 y no hay pago).
    IF v_valor > 0 THEN
        INSERT INTO pago (id_sesion, monto, metodo_pago, fecha_pago)
        VALUES (v_id_sesion, v_valor, p_metodo_pago, v_hora_salida);
    END IF;

    RAISE NOTICE 'Salida de %: valor cobrado %', p_placa, v_valor;
END;
$$;
