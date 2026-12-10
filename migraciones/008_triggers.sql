-- 008_triggers.sql
-- Crea: tabla auditoria_pago y dos triggers:
--   tg_sesion_validar_entrada  (validacion, sobre sesion)
--   tg_pago_auditoria          (auditoria, sobre pago)
-- Depende de: 001_catalogos.sql, 002_clientes_vehiculos.sql, 003_operacion.sql.
-- Explicacion de cada trigger: docs/entrega-3.md


-- ---------------------------------------------------------------------------
-- Trigger 1 (validacion): al entrar un vehiculo, revisar el espacio.
-- Reglas pendientes desde la Entrega 2 (un CHECK no puede mirar otra tabla):
--   * El vehiculo debe ser del mismo tipo que el espacio (una moto no ocupa un puesto de carro).
--   * No se abre una sesion en un espacio en mantenimiento.
-- La regla de mantenimiento solo aplica a sesiones abiertas (un carro que entra ahora);
-- una sesion historica ya cerrada se puede cargar aunque hoy el espacio este en arreglo.
-- ---------------------------------------------------------------------------
CREATE FUNCTION fn_validar_entrada_sesion()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_tipo_espacio  INTEGER;
    v_estado        VARCHAR(20);
    v_tipo_vehiculo INTEGER;
BEGIN
    SELECT id_tipo_vehiculo, estado
    INTO v_tipo_espacio, v_estado
    FROM espacio
    WHERE id_sede = NEW.id_sede
      AND numero_espacio = NEW.numero_espacio;

    SELECT id_tipo_vehiculo
    INTO v_tipo_vehiculo
    FROM vehiculo
    WHERE placa = NEW.placa;

    -- Si el espacio o el vehiculo no existen, las variables quedan NULL, estos IF no
    -- se cumplen y la clave foranea es la que rechaza la fila.
    IF v_tipo_espacio <> v_tipo_vehiculo THEN
        RAISE EXCEPTION 'El vehiculo % no es del tipo del espacio %', NEW.placa, NEW.numero_espacio;
    END IF;

    IF NEW.hora_salida IS NULL AND v_estado = 'mantenimiento' THEN
        RAISE EXCEPTION 'El espacio % esta en mantenimiento', NEW.numero_espacio;
    END IF;

    RETURN NEW;
END;
$$;

-- BEFORE: hay que revisar antes de guardar, para poder rechazar la fila.
-- FOR EACH ROW: cada fila trae su propio vehiculo y su propio espacio (NEW); un trigger
--   por sentencia no ve las filas y se ejecutaria una sola vez aunque entren 10 carros.
-- Sin aplazar (no DEFERRABLE): la regla se cumple o no con la sola fila, asi que se
--   revisa en el momento. En PostgreSQL un trigger BEFORE ni siquiera se puede aplazar.
CREATE TRIGGER tg_sesion_validar_entrada
BEFORE INSERT ON sesion
FOR EACH ROW
EXECUTE FUNCTION fn_validar_entrada_sesion();


-- ---------------------------------------------------------------------------
-- Trigger 2 (auditoria): todo cambio o borrado de un pago queda registrado.
-- Por que: los pagos son dinero. Si alguien cambia un monto o borra un pago (error o
-- fraude), el negocio tiene que saber que paso, cuando y con que usuario.
-- ---------------------------------------------------------------------------

-- id_pago no es clave foranea a proposito: si el pago se borra, su registro de
-- auditoria debe quedarse (con RESTRICT no se podria borrar el pago; con CASCADE se
-- perderia justo la evidencia).
CREATE TABLE auditoria_pago (
    id_auditoria    INTEGER GENERATED ALWAYS AS IDENTITY,
    id_pago         INTEGER       NOT NULL,
    operacion       VARCHAR(10)   NOT NULL,
    monto_anterior  NUMERIC(10,2) NOT NULL,
    monto_nuevo     NUMERIC(10,2),
    metodo_anterior VARCHAR(20)   NOT NULL,
    metodo_nuevo    VARCHAR(20),
    usuario         VARCHAR(60)   NOT NULL DEFAULT current_user,
    fecha           TIMESTAMP     NOT NULL DEFAULT now(),
    CONSTRAINT pk_auditoria_pago PRIMARY KEY (id_auditoria),
    CONSTRAINT ck_auditoria_pago_operacion CHECK (operacion IN ('UPDATE', 'DELETE'))
);

CREATE FUNCTION fn_auditar_pago()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        INSERT INTO auditoria_pago (id_pago, operacion, monto_anterior, monto_nuevo,
                                    metodo_anterior, metodo_nuevo)
        VALUES (OLD.id_pago, 'UPDATE', OLD.monto, NEW.monto,
                OLD.metodo_pago, NEW.metodo_pago);
    ELSE
        INSERT INTO auditoria_pago (id_pago, operacion, monto_anterior, metodo_anterior)
        VALUES (OLD.id_pago, 'DELETE', OLD.monto, OLD.metodo_pago);
    END IF;

    RETURN NULL;  -- trigger AFTER: el valor de retorno no se usa
END;
$$;

-- AFTER: solo registra lo que de verdad paso (si el cambio falla, no queda registro).
-- FOR EACH ROW: cada pago cambiado o borrado deja su propia fila con sus valores
--   anteriores (OLD). Un DELETE que borra 5 pagos deja 5 registros.
-- Sin aplazar: se registra en el momento y dentro de la misma transaccion. Si la
--   transaccion se deshace (ROLLBACK), el cambio no paso y su registro tambien se deshace.
CREATE TRIGGER tg_pago_auditoria
AFTER UPDATE OR DELETE ON pago
FOR EACH ROW
EXECUTE FUNCTION fn_auditar_pago();
