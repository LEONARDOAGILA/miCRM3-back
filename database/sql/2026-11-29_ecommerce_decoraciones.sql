-- ============================================================================
-- DECORACIONES DE TEMPORADA DE LA TIENDA
-- ============================================================================
-- Nieve en diciembre, corazones en febrero, calabazas en octubre: una capa de
-- partículas que cae encima de la página en ciertas fechas. La base decide cuál
-- toca hoy; la tienda sólo la dibuja.
--
-- Viene del proyecto de la oficina (`crm`), pero NO es una copia: allá las
-- funciones no están en fichero —sólo viven en su base, que es otra— así que
-- esto se escribe con el molde de aquí. Lo que se trajo es el diseño y el motor
-- de dibujo del canvas.
--
-- ----------------------------------------------------------------------------
-- LAS DECISIONES QUE HAY AQUÍ
-- ----------------------------------------------------------------------------
-- 1. LA CLAVE SE LLAMA `id`, NO `dec_id`. No es cosmética:
--    `auditoria.fn_auditar_cambios()` graba `NEW.id` A PELO, así que una tabla
--    con la clave prefijada NO SE PUEDE AUDITAR. Es exactamente por eso que
--    `franjas_detalle` (fde_id) es la única tabla de `ecommerce` sin los tres
--    disparadores. Con `id` la auditoría sale gratis y la pantalla de
--    auditoría puede leerla con `auditoria.fn_auditoria_listar_paginado`.
--
-- 2. LAS FECHAS SON `date`, NO `timestamptz`. Una temporada es de días enteros
--    («del 1 al 26 de diciembre»), no de horas, y `anual` necesita comparar
--    sólo día y mes. Por eso esta familia NO usa `fn_pagina_web_vigencia`:
--    lleva su propia `fn_decoracion_toca_hoy`, que sabe de años que dan la
--    vuelta.
--
-- 3. LAS OPCIONES VAN EN MINÚSCULA (`nieve`, `confeti`, `black_friday`), como
--    todo este esquema y como exige `fn_validar_opcion`, que además pasa el
--    valor a minúsculas. En la oficina están en MAYÚSCULAS: si algún día se
--    comparan payloads de los dos sitios, ésta es la diferencia.
--
-- 4. CADA DECORACIÓN ELIGE DÓNDE SALE (`alcance`): `inicio` sólo en la portada,
--    `tienda` en cualquier página. En la oficina es siempre sólo el inicio.
--
-- 5. ESTAS FUNCIONES DEVUELVEN `TABLE` Y ESCALARES, no el
--    `jsonb_build_object('message', …, 'data', …)` que usan los cuerpos, las
--    categorías y las galerías. Es a propósito y no cambia nada de fuera:
--    `ApiResponder` arma la misma respuesta HTTP en los dos casos, así que el
--    front no distingue. Lo que cambia es dónde vive el texto del mensaje —en
--    el controlador, no en el SQL— y que los listados se leen con `DB::select`
--    en vez de `json_decode`. Los errores sí van como en toda la casa: una
--    excepción con su SQLSTATE (P0001 falta un dato, P0013 no existe, P0015
--    valor inválido, P0019 no está en la papelera) que
--    `traducirErrorPostgres` convierte en 422/404 con el mensaje tal cual.
--
-- ----------------------------------------------------------------------------
-- CUÁL SE ENSEÑA SI VARIAS TOCAN HOY
-- ----------------------------------------------------------------------------
-- Sólo se dibuja UNA. Gana la que NO se repite cada año y, entre iguales, la de
-- orden más bajo. Así una decoración puntual («Black Friday de este año») tapa
-- a la recurrente («Navidad, todos los años») sin tener que apagar la otra.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK al
-- final del todo.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_decoraciones.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LA TABLA
-- ----------------------------------------------------------------------------
-- Mismo molde que `paginas_informativas`: clave `id`, columnas de negocio sin
-- prefijo, y el juego de auditoría de la casa (`created_*`, `updated_*`,
-- `deleted_*`) con sus tres disparadores.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.decoraciones (
    id         bigserial    PRIMARY KEY,
    nombre     varchar(100) NOT NULL,
    efecto     varchar(20)  NOT NULL,
    intensidad varchar(10)  NOT NULL DEFAULT 'normal',
    -- NULL = todo el tiempo. Con número, deja de salir a los N segundos de entrar.
    segundos   smallint     NULL,
    alcance    varchar(10)  NOT NULL DEFAULT 'inicio',
    desde      date         NOT NULL,
    hasta      date         NOT NULL,
    -- Sólo cuentan el día y el mes: no hay que crearla de nuevo cada año.
    anual      boolean      NOT NULL DEFAULT false,
    activo     boolean      NOT NULL DEFAULT true,
    orden      integer      NOT NULL DEFAULT 0,
    created_at timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by varchar(100),
    updated_by varchar(100),
    deleted_at timestamptz,
    deleted_by varchar(100)
);

COMMENT ON TABLE ecommerce.decoraciones IS
    'Decoraciones de temporada de la tienda (nieve, confeti, corazones...). Sólo se dibuja una: la que diga fn_decoracion_hoy.';

ALTER TABLE ecommerce.decoraciones DROP CONSTRAINT IF EXISTS decoraciones_efecto_check;
ALTER TABLE ecommerce.decoraciones ADD CONSTRAINT decoraciones_efecto_check CHECK (efecto IN
    ('nieve', 'confeti', 'corazones', 'flores', 'corbatas', 'halloween', 'serpentinas', 'destellos', 'black_friday'));

ALTER TABLE ecommerce.decoraciones DROP CONSTRAINT IF EXISTS decoraciones_intensidad_check;
ALTER TABLE ecommerce.decoraciones ADD CONSTRAINT decoraciones_intensidad_check
    CHECK (intensidad IN ('poca', 'normal', 'mucha'));

ALTER TABLE ecommerce.decoraciones DROP CONSTRAINT IF EXISTS decoraciones_alcance_check;
ALTER TABLE ecommerce.decoraciones ADD CONSTRAINT decoraciones_alcance_check
    CHECK (alcance IN ('inicio', 'tienda'));

-- Menos de 5 segundos no se llega a ver; más de 60 ya es «todo el tiempo», que
-- se guarda como NULL.
ALTER TABLE ecommerce.decoraciones DROP CONSTRAINT IF EXISTS decoraciones_segundos_check;
ALTER TABLE ecommerce.decoraciones ADD CONSTRAINT decoraciones_segundos_check
    CHECK (segundos IS NULL OR segundos BETWEEN 5 AND 60);

-- Dos decoraciones con el mismo nombre se confunden en la lista. Las de la
-- papelera no cuentan: así se puede reutilizar el nombre de una borrada.
DROP INDEX IF EXISTS ecommerce.ux_decoraciones_nombre;
CREATE UNIQUE INDEX ux_decoraciones_nombre
    ON ecommerce.decoraciones (lower(btrim(nombre)))
 WHERE deleted_at IS NULL;

DROP INDEX IF EXISTS ecommerce.ix_decoraciones_vivas;
CREATE INDEX ix_decoraciones_vivas
    ON ecommerce.decoraciones (orden, id)
 WHERE deleted_at IS NULL;

-- Los tres de siempre. `_audit` es el que escribe en auditoria.logs_cambios, y
-- lee de quién fue el cambio del contexto que pone fn_contexto_auditoria.
DROP TRIGGER IF EXISTS trg_decoraciones_audit ON ecommerce.decoraciones;
CREATE TRIGGER trg_decoraciones_audit
    AFTER INSERT OR DELETE OR UPDATE ON ecommerce.decoraciones
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_auditar_cambios();

DROP TRIGGER IF EXISTS trg_decoraciones_updated_at ON ecommerce.decoraciones;
CREATE TRIGGER trg_decoraciones_updated_at
    BEFORE UPDATE ON ecommerce.decoraciones
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_update_updated_at_column();

DROP TRIGGER IF EXISTS trg_decoraciones_users ON ecommerce.decoraciones;
CREATE TRIGGER trg_decoraciones_users
    BEFORE INSERT OR UPDATE ON ecommerce.decoraciones
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_set_audit_users();


-- ----------------------------------------------------------------------------
-- 2. UNA FECHA DEL FORMULARIO
-- ----------------------------------------------------------------------------
-- Aparte porque el mensaje tiene que decir QUÉ campo venía mal, y en la casa no
-- hay conversor a `date` (fn_pagina_web_convertir_fecha devuelve timestamptz).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_fecha(p_valor text, p_campo text)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v_texto text := btrim(coalesce(p_valor, ''));
BEGIN
    IF v_texto = '' THEN
        RETURN NULL;
    END IF;

    RETURN v_texto::date;
EXCEPTION
    WHEN others THEN
        RAISE EXCEPTION 'La fecha «%» no es válida.', p_campo USING ERRCODE = 'P0015';
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 3. ¿TOCA HOY?
-- ----------------------------------------------------------------------------
-- «Hoy» es hoy EN ECUADOR, no en la zona del servidor: si no, entre las 19:00 y
-- la medianoche la decoración se adelantaría o se atrasaría un día.
--
-- CON `anual` SÓLO CUENTAN DÍA Y MES, y el rango puede dar la vuelta al año:
-- del 28/12 al 02/01 es un rango válido de seis días, y entonces la comparación
-- es al revés (hoy >= desde O hoy <= hasta).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_toca_hoy(
    p_desde date,
    p_hasta date,
    p_anual boolean
) RETURNS boolean
LANGUAGE sql
STABLE
AS $fn$
    WITH h AS (SELECT (now() AT TIME ZONE 'America/Guayaquil')::date AS hoy)
    SELECT CASE
               WHEN p_desde IS NULL OR p_hasta IS NULL THEN false
               WHEN NOT coalesce(p_anual, false) THEN
                   (SELECT hoy FROM h) BETWEEN p_desde AND p_hasta
               -- Rango dentro del mismo año (01/12 → 26/12)
               WHEN to_char(p_desde, 'MMDD') <= to_char(p_hasta, 'MMDD') THEN
                   (SELECT to_char(hoy, 'MMDD') FROM h) BETWEEN to_char(p_desde, 'MMDD') AND to_char(p_hasta, 'MMDD')
               -- Rango que cruza el fin de año (28/12 → 02/01)
               ELSE
                   (SELECT to_char(hoy, 'MMDD') FROM h) >= to_char(p_desde, 'MMDD')
                OR (SELECT to_char(hoy, 'MMDD') FROM h) <= to_char(p_hasta, 'MMDD')
           END;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_decoracion_toca_hoy(date, date, boolean) IS
    'Si la temporada incluye el día de hoy en Ecuador. Con p_anual compara sólo día y mes, y admite rangos que cruzan el fin de año.';


-- ----------------------------------------------------------------------------
-- 4. EN QUÉ ESTADO ESTÁ (la columna de la lista)
-- ----------------------------------------------------------------------------
-- Etiquetas en minúscula, como `fn_pagina_web_vigencia`. «apagada» gana a todo:
-- si está apagada no importa que las fechas le toquen.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_vigencia(
    p_desde  date,
    p_hasta  date,
    p_anual  boolean,
    p_activo boolean
) RETURNS text
LANGUAGE sql
STABLE
AS $fn$
    SELECT CASE
               WHEN NOT coalesce(p_activo, true)                               THEN 'apagada'
               WHEN ecommerce.fn_decoracion_toca_hoy(p_desde, p_hasta, p_anual) THEN 'hoy'
               -- Las anuales nunca vencen: si no es hoy, ya le llegará su fecha
               WHEN coalesce(p_anual, false)                                   THEN 'programada'
               WHEN p_hasta < (now() AT TIME ZONE 'America/Guayaquil')::date   THEN 'vencida'
               ELSE 'programada'
           END;
$fn$;


-- ----------------------------------------------------------------------------
-- 5. VALIDACIONES
-- ----------------------------------------------------------------------------
-- Una sola función que recibe el json del controlador, revienta con un mensaje
-- en castellano si algo no cuadra, y devuelve los valores ya limpios para que
-- crear y modificar no los repitan.
--
-- LOS CÓDIGOS SON LOS DE LA CASA: P0001 falta un dato, P0015 valor inválido.
-- CuerpoController los convierte en 422 y manda el mensaje tal cual al usuario.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_validaciones(p_json jsonb)
RETURNS jsonb
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_nombre     text := nullif(btrim(coalesce(p_json ->> 'nombre', '')), '');
    v_efecto     text;
    v_intensidad text;
    v_alcance    text;
    v_segundos   integer;
    v_desde      date;
    v_hasta      date;
    v_anual      boolean;
BEGIN
    IF v_nombre IS NULL THEN
        RAISE EXCEPTION 'Debe escribir el nombre de la decoración.' USING ERRCODE = 'P0001';
    END IF;
    IF length(v_nombre) > 100 THEN
        RAISE EXCEPTION 'El nombre no puede pasar de 100 caracteres.' USING ERRCODE = 'P0015';
    END IF;

    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'anual', 'anual');
    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'activo', 'activo');
    v_anual := coalesce((p_json ->> 'anual')::boolean, false);

    -- fn_validar_opcion pasa a minúsculas y devuelve NULL si viene vacío
    v_efecto := ecommerce.fn_validar_opcion(p_json ->> 'efecto',
        ARRAY['nieve', 'confeti', 'corazones', 'flores', 'corbatas', 'halloween', 'serpentinas', 'destellos', 'black_friday'],
        'El efecto');
    IF v_efecto IS NULL THEN
        RAISE EXCEPTION 'Debe elegir el efecto de la decoración.' USING ERRCODE = 'P0001';
    END IF;

    v_intensidad := coalesce(
        ecommerce.fn_validar_opcion(p_json ->> 'intensidad', ARRAY['poca', 'normal', 'mucha'], 'La intensidad'),
        'normal');

    v_alcance := coalesce(
        ecommerce.fn_validar_opcion(p_json ->> 'alcance', ARRAY['inicio', 'tienda'], 'Dónde sale'),
        'inicio');

    -- Sin segundos = todo el tiempo. Con segundos, entre 5 y 60.
    IF nullif(btrim(coalesce(p_json ->> 'segundos', '')), '') IS NULL THEN
        v_segundos := NULL;
    ELSE
        v_segundos := ecommerce.fn_validar_entero(p_json ->> 'segundos', 'Los segundos', 5, 60);
    END IF;

    v_desde := ecommerce.fn_decoracion_fecha(p_json ->> 'desde', 'desde');
    v_hasta := ecommerce.fn_decoracion_fecha(p_json ->> 'hasta', 'hasta');

    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Debe elegir desde qué día sale la decoración.' USING ERRCODE = 'P0001';
    END IF;
    IF v_hasta IS NULL THEN
        RAISE EXCEPTION 'Debe elegir hasta qué día sale la decoración.' USING ERRCODE = 'P0001';
    END IF;

    -- SI SE REPITE CADA AÑO EL ORDEN DE LAS FECHAS NO MANDA: del 28/12 al 02/01
    -- es un rango bueno aunque «hasta» sea anterior a «desde». Lo que no puede
    -- es pasar de un año, porque entonces saldría siempre y el campo no
    -- significaría nada.
    IF v_anual THEN
        IF v_hasta - v_desde >= 365 THEN
            RAISE EXCEPTION 'Si se repite cada año, el rango de fechas no puede pasar de un año.' USING ERRCODE = 'P0015';
        END IF;
    ELSIF v_hasta < v_desde THEN
        RAISE EXCEPTION 'La fecha «hasta» no puede ser anterior a la fecha «desde».' USING ERRCODE = 'P0015';
    END IF;

    RETURN jsonb_build_object(
        'nombre',     v_nombre,
        'efecto',     v_efecto,
        'intensidad', v_intensidad,
        'segundos',   v_segundos,
        'alcance',    v_alcance,
        'desde',      v_desde,
        'hasta',      v_hasta,
        'anual',      v_anual,
        'activo',     coalesce((p_json ->> 'activo')::boolean, true)
    );
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 6. CREAR, MODIFICAR Y APAGAR
-- ----------------------------------------------------------------------------
-- Todas reciben el contexto de auditoría al final y lo primero que hacen es
-- dejarlo puesto: así el disparador graba de quién fue el cambio en vez de
-- apuntar a «postgres».
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_crear(
    p_json           jsonb,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_datos jsonb := ecommerce.fn_decoracion_validaciones(p_json);
    v_id    bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF EXISTS (SELECT 1 FROM ecommerce.decoraciones
                WHERE deleted_at IS NULL AND lower(btrim(nombre)) = lower(btrim(v_datos ->> 'nombre'))) THEN
        RAISE EXCEPTION 'Ya existe una decoración con ese nombre.' USING ERRCODE = 'P0015';
    END IF;

    INSERT INTO ecommerce.decoraciones
           (nombre, efecto, intensidad, segundos, alcance, desde, hasta, anual, activo, orden)
    VALUES (v_datos ->> 'nombre',
            v_datos ->> 'efecto',
            v_datos ->> 'intensidad',
            (v_datos ->> 'segundos')::smallint,
            v_datos ->> 'alcance',
            (v_datos ->> 'desde')::date,
            (v_datos ->> 'hasta')::date,
            (v_datos ->> 'anual')::boolean,
            (v_datos ->> 'activo')::boolean,
            (SELECT coalesce(max(orden), 0) + 1 FROM ecommerce.decoraciones WHERE deleted_at IS NULL))
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$fn$;


CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_modificar(
    p_id             bigint,
    p_json           jsonb,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS bigint
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_datos jsonb := ecommerce.fn_decoracion_validaciones(p_json);
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    -- El nombre, libre o suyo
    IF EXISTS (SELECT 1 FROM ecommerce.decoraciones
                WHERE deleted_at IS NULL AND id <> p_id
                  AND lower(btrim(nombre)) = lower(btrim(v_datos ->> 'nombre'))) THEN
        RAISE EXCEPTION 'Ya existe otra decoración con ese nombre.' USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.decoraciones
       SET nombre     = v_datos ->> 'nombre',
           efecto     = v_datos ->> 'efecto',
           intensidad = v_datos ->> 'intensidad',
           segundos   = (v_datos ->> 'segundos')::smallint,
           alcance    = v_datos ->> 'alcance',
           desde      = (v_datos ->> 'desde')::date,
           hasta      = (v_datos ->> 'hasta')::date,
           anual      = (v_datos ->> 'anual')::boolean,
           activo     = (v_datos ->> 'activo')::boolean
     WHERE id = p_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La decoración no existe o está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    RETURN p_id;
END;
$fn$;


-- Sin p_activo alterna; con él, lo deja como se diga. Devuelve cómo quedó.
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_activar(
    p_id             bigint,
    p_activo         boolean            DEFAULT NULL,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS boolean
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_activo boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    UPDATE ecommerce.decoraciones
       SET activo = coalesce(p_activo, NOT activo)
     WHERE id = p_id AND deleted_at IS NULL
    RETURNING activo INTO v_activo;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La decoración no existe o está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    RETURN v_activo;
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7. PAPELERA
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_eliminar(
    p_id             bigint,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql
AS $fn$
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    UPDATE ecommerce.decoraciones
       SET deleted_at = CURRENT_TIMESTAMP,
           deleted_by = coalesce(p_usuario_login, current_user)
     WHERE id = p_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La decoración no existe o ya está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    PERFORM ecommerce.fn_decoracion_reordenar();
END;
$fn$;


-- Varias de una vez, como el resto de las papeleras de la casa. Devuelve
-- cuántas volvieron.
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_restaurar(
    p_ids            bigint[],
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS integer
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_cuantas integer := 0;
    v_id      bigint;
    v_nombre  text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_ids IS NULL OR array_length(p_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'No se indicó qué decoración restaurar.' USING ERRCODE = 'P0001';
    END IF;

    FOREACH v_id IN ARRAY p_ids LOOP
        SELECT nombre INTO v_nombre
          FROM ecommerce.decoraciones WHERE id = v_id AND deleted_at IS NOT NULL;

        IF v_nombre IS NULL THEN
            RAISE EXCEPTION 'La decoración % no está en la papelera (puede que otro usuario ya la restaurara).', v_id
                  USING ERRCODE = 'P0019';
        END IF;

        -- EL NOMBRE PUDO QUEDAR OCUPADO mientras ésta estaba en la papelera: el
        -- índice único lo diría con un error que no se entiende.
        IF EXISTS (SELECT 1 FROM ecommerce.decoraciones
                    WHERE deleted_at IS NULL AND lower(btrim(nombre)) = lower(btrim(v_nombre))) THEN
            RAISE EXCEPTION 'Ya hay una decoración llamada «%»: cámbiele el nombre a esa antes de restaurar ésta.', v_nombre
                  USING ERRCODE = 'P0015';
        END IF;

        UPDATE ecommerce.decoraciones
           SET deleted_at = NULL,
               deleted_by = NULL,
               orden      = (SELECT coalesce(max(orden), 0) + 1 FROM ecommerce.decoraciones WHERE deleted_at IS NULL)
         WHERE id = v_id;

        v_cuantas := v_cuantas + 1;
    END LOOP;

    RETURN v_cuantas;
END;
$fn$;


-- Vacía la papelera ENTERA y devuelve cuántas borró. No lleva ids, igual que el
-- resto de la casa: quien la llama ya sabe lo que hace.
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_papelera_vaciar(
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS integer
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_cuantas integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    WITH borradas AS (
        DELETE FROM ecommerce.decoraciones WHERE deleted_at IS NOT NULL RETURNING 1
    )
    SELECT count(*) INTO v_cuantas FROM borradas;

    RETURN v_cuantas;
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 8. ORDEN
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_reordenar()
RETURNS void
LANGUAGE plpgsql
AS $fn$
BEGIN
    WITH seguidas AS (
        SELECT id, row_number() OVER (ORDER BY orden, id) AS nuevo
          FROM ecommerce.decoraciones
         WHERE deleted_at IS NULL
    )
    UPDATE ecommerce.decoraciones d
       SET orden = s.nuevo
      FROM seguidas s
     WHERE d.id = s.id AND d.orden <> s.nuevo;
END;
$fn$;


-- La lista entera en el orden nuevo, no sólo la que se movió.
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_ordenar(
    p_ids            bigint[],
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql
AS $fn$
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.decoraciones',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_ids IS NULL OR array_length(p_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'No se indicó el orden.' USING ERRCODE = 'P0001';
    END IF;

    UPDATE ecommerce.decoraciones d
       SET orden = x.posicion
      FROM (SELECT id, row_number() OVER () AS posicion FROM unnest(p_ids) AS id) x
     WHERE d.id = x.id AND d.deleted_at IS NULL;

    PERFORM ecommerce.fn_decoracion_reordenar();
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 9. LA DE HOY (lo que pide la tienda)
-- ----------------------------------------------------------------------------
-- Una fila o ninguna. `clave` identifica esta temporada (id + año): hoy la
-- tienda no la usa —la ✕ no se recuerda— pero es lo que haría falta si algún
-- día se quiere recordar que el visitante la cerró.
--
-- VA ANTES DEL LISTADO A PROPÓSITO: `fn_decoracion_listar` es `LANGUAGE sql`, y
-- ésas se validan al crearse. Definida después, el fichero no se podría
-- ejecutar de una vez.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_hoy()
RETURNS TABLE(
    id         bigint,
    efecto     text,
    intensidad text,
    segundos   integer,
    alcance    text,
    clave      text
)
LANGUAGE sql
STABLE
AS $fn$
    SELECT d.id,
           d.efecto::text,
           d.intensidad::text,
           d.segundos::integer,
           d.alcance::text,
           d.id || '-' || to_char((now() AT TIME ZONE 'America/Guayaquil')::date, 'YYYY')
      FROM ecommerce.decoraciones d
     WHERE d.deleted_at IS NULL
       AND d.activo
       AND ecommerce.fn_decoracion_toca_hoy(d.desde, d.hasta, d.anual)
     -- La puntual tapa a la de todos los años; después, la de orden más bajo
     ORDER BY d.anual, d.orden, d.id
     LIMIT 1;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_decoracion_hoy() IS
    'La decoración que toca hoy, o ninguna fila. Sólo una: gana la que no se repite cada año y, entre iguales, la de orden más bajo.';


-- ----------------------------------------------------------------------------
-- 10. LISTADOS DEL CRM
-- ----------------------------------------------------------------------------
-- Sin paginación, como las páginas informativas: son unas pocas decoraciones y
-- la rejilla ordena y filtra en el navegador más rápido que pidiendo páginas.
--
-- `toca_hoy` va aparte de `vigencia` porque son dos preguntas distintas: «¿le
-- toca por fechas?» y «¿se está viendo?». Una apagada a la que le tocan las
-- fechas dice vigencia='apagada' y toca_hoy=true, y eso es justo lo que la
-- pantalla tiene que poder enseñar.
-- ----------------------------------------------------------------------------
-- El DROP es porque cambió la forma de la tabla que devuelve: CREATE OR REPLACE
-- no puede cambiar el tipo de retorno, y sin esto el fichero no se puede volver
-- a aplicar.
DROP FUNCTION IF EXISTS ecommerce.fn_decoracion_listar();
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_listar()
RETURNS TABLE(
    id           bigint,
    nombre       text,
    efecto       text,
    intensidad   text,
    segundos     integer,
    alcance      text,
    desde        text,
    hasta        text,
    anual        boolean,
    activo       boolean,
    orden        integer,
    vigencia     text,
    toca_hoy     boolean,
    es_la_de_hoy boolean,
    created_at   text,
    updated_at   text,
    created_by   text,
    updated_by   text
)
LANGUAGE sql
STABLE
AS $fn$
    WITH la_de_hoy AS (SELECT h.id AS id FROM ecommerce.fn_decoracion_hoy() h)
    SELECT d.id,
           d.nombre::text,
           d.efecto::text,
           d.intensidad::text,
           d.segundos::integer,
           d.alcance::text,
           to_char(d.desde, 'YYYY-MM-DD'),
           to_char(d.hasta, 'YYYY-MM-DD'),
           d.anual,
           d.activo,
           d.orden,
           ecommerce.fn_decoracion_vigencia(d.desde, d.hasta, d.anual, d.activo),
           ecommerce.fn_decoracion_toca_hoy(d.desde, d.hasta, d.anual),
           d.id = (SELECT id FROM la_de_hoy),
           ecommerce.fn_pagina_web_fecha_texto(d.created_at),
           ecommerce.fn_pagina_web_fecha_texto(d.updated_at),
           d.created_by::text,
           d.updated_by::text
      FROM ecommerce.decoraciones d
     WHERE d.deleted_at IS NULL
     ORDER BY d.orden, d.id;
$fn$;


CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_papelera_listar()
RETURNS TABLE(
    id         bigint,
    nombre     text,
    efecto     text,
    deleted_at text,
    deleted_by text
)
LANGUAGE sql
STABLE
AS $fn$
    SELECT d.id, d.nombre::text, d.efecto::text,
           ecommerce.fn_pagina_web_fecha_texto(d.deleted_at), d.deleted_by::text
      FROM ecommerce.decoraciones d
     WHERE d.deleted_at IS NOT NULL
     ORDER BY d.deleted_at DESC, d.id;
$fn$;


-- Lo que necesitan los combos del formulario. Va en la base y no en el front
-- para que la lista de efectos no se pueda desincronizar del CHECK.
CREATE OR REPLACE FUNCTION ecommerce.fn_decoracion_catalogos()
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
AS $fn$
    SELECT jsonb_build_object(
        'efectos', jsonb_build_array(
            jsonb_build_object('id', 'nieve',        'nombre', 'Nieve'),
            jsonb_build_object('id', 'confeti',      'nombre', 'Confeti'),
            jsonb_build_object('id', 'corazones',    'nombre', 'Corazones'),
            jsonb_build_object('id', 'flores',       'nombre', 'Flores'),
            jsonb_build_object('id', 'corbatas',     'nombre', 'Corbatas'),
            jsonb_build_object('id', 'halloween',    'nombre', 'Halloween'),
            jsonb_build_object('id', 'serpentinas',  'nombre', 'Serpentinas'),
            jsonb_build_object('id', 'destellos',    'nombre', 'Destellos'),
            jsonb_build_object('id', 'black_friday', 'nombre', 'Black Friday')
        ),
        'intensidades', jsonb_build_array(
            jsonb_build_object('id', 'poca',   'nombre', 'Poca'),
            jsonb_build_object('id', 'normal', 'nombre', 'Normal'),
            jsonb_build_object('id', 'mucha',  'nombre', 'Mucha')
        ),
        'alcances', jsonb_build_array(
            jsonb_build_object('id', 'inicio', 'nombre', 'Sólo el inicio'),
            jsonb_build_object('id', 'tienda', 'nombre', 'Toda la tienda')
        ),
        'segundos_min', 5,
        'segundos_max', 60
    );
$fn$;


-- ----------------------------------------------------------------------------
-- COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta   text[] := ARRAY[]::text[];
    v_hoy     date := (now() AT TIME ZONE 'America/Guayaquil')::date;
    v_otroano date := (v_hoy - interval '3 years')::date;
    v_id_a    bigint;
    v_id_b    bigint;
    v_texto   text;
    v_bool    boolean;
    v_int     integer;
    v_fila    record;
BEGIN
    -- ---------- ¿toca hoy? ----------
    IF NOT ecommerce.fn_decoracion_toca_hoy(v_hoy - 2, v_hoy + 2, false) THEN
        v_falta := array_append(v_falta, 'un rango que incluye hoy dice que no toca');
    END IF;
    IF ecommerce.fn_decoracion_toca_hoy(v_hoy + 5, v_hoy + 9, false) THEN
        v_falta := array_append(v_falta, 'un rango futuro dice que toca hoy');
    END IF;

    -- Anual: el mismo día y mes de otro año tiene que seguir tocando
    IF NOT ecommerce.fn_decoracion_toca_hoy(v_otroano, v_otroano + 1, true) THEN
        v_falta := array_append(v_falta, 'una anual de otro año no reconoce el día de hoy');
    END IF;
    -- Y la misma, SIN ser anual, no debe tocar (era hace tres años)
    IF ecommerce.fn_decoracion_toca_hoy(v_otroano, v_otroano + 1, false) THEN
        v_falta := array_append(v_falta, 'un rango de hace tres años dice que toca hoy sin ser anual');
    END IF;

    -- Anual que cruza el fin de año, con fechas fijas (no con hoy)
    IF to_char(v_hoy, 'MMDD') BETWEEN '1230' AND '1231' OR to_char(v_hoy, 'MMDD') BETWEEN '0101' AND '0102' THEN
        IF NOT ecommerce.fn_decoracion_toca_hoy(DATE '2026-12-30', DATE '2027-01-02', true) THEN
            v_falta := array_append(v_falta, 'el rango que cruza el año no reconoce hoy');
        END IF;
    ELSE
        IF ecommerce.fn_decoracion_toca_hoy(DATE '2026-12-30', DATE '2027-01-02', true) THEN
            v_falta := array_append(v_falta, 'el rango que cruza el año dice que toca y hoy no está dentro');
        END IF;
    END IF;

    -- ---------- Validaciones ----------
    BEGIN
        PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
            'nombre', 'ZZ prueba efecto raro', 'efecto', 'purpurina',
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó un efecto que no está en el catálogo');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
            'nombre', 'ZZ prueba sin efecto', 'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'dejó crear una decoración sin efecto');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
            'nombre', 'ZZ prueba 2 segundos', 'efecto', 'nieve', 'segundos', 2,
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó 2 segundos, y el mínimo son 5');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
            'nombre', 'ZZ prueba fechas al reves', 'efecto', 'nieve',
            'desde', (v_hoy + 5)::text, 'hasta', v_hoy::text));
        v_falta := array_append(v_falta, 'aceptó «hasta» anterior a «desde» en una que no se repite');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- Y LAS MISMAS FECHAS AL REVÉS, SIENDO ANUAL, SÍ VALEN (el caso 28/12 → 02/01)
    v_id_a := ecommerce.fn_decoracion_crear(jsonb_build_object(
        'nombre', 'ZZ prueba anual que cruza', 'efecto', 'nieve', 'anual', true,
        'desde', '2026-12-28', 'hasta', '2027-01-02'));
    IF v_id_a IS NULL THEN
        v_falta := array_append(v_falta, 'no pudo crear la anual que cruza el fin de año');
    END IF;

    -- Nombre repetido, cambiando mayúsculas y espacios
    BEGIN
        PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
            'nombre', '  zz PRUEBA anual QUE cruza  ', 'efecto', 'confeti',
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'dejó repetir el nombre');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- La de hoy: quién gana ----------
    -- Una puntual que toca hoy, creada DESPUÉS (y por tanto con orden más alto)
    v_id_b := ecommerce.fn_decoracion_crear(jsonb_build_object(
        'nombre', 'ZZ prueba puntual de hoy', 'efecto', 'corazones', 'intensidad', 'mucha',
        'segundos', 20, 'alcance', 'tienda',
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));

    -- Y una anual que también toca hoy, para que compitan
    PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
        'nombre', 'ZZ prueba anual de hoy', 'efecto', 'flores', 'anual', true,
        'desde', v_otroano::text, 'hasta', (v_otroano + 1)::text));

    SELECT count(*) INTO v_int FROM ecommerce.fn_decoracion_hoy();
    IF v_int <> 1 THEN
        v_falta := array_append(v_falta, 'fn_decoracion_hoy devolvió ' || v_int || ' filas y tiene que devolver una');
    END IF;

    SELECT * INTO v_fila FROM ecommerce.fn_decoracion_hoy();
    IF v_fila.id IS DISTINCT FROM v_id_b THEN
        v_falta := array_append(v_falta,
            'la de hoy debería ser la puntual (' || v_id_b || ') y salió ' || coalesce(v_fila.id::text, 'ninguna'));
    END IF;

    IF v_fila.efecto IS DISTINCT FROM 'corazones'
       OR v_fila.intensidad IS DISTINCT FROM 'mucha'
       OR v_fila.alcance IS DISTINCT FROM 'tienda'
       OR v_fila.segundos IS DISTINCT FROM 20
       OR v_fila.clave IS DISTINCT FROM (v_id_b || '-' || to_char(v_hoy, 'YYYY')) THEN
        v_falta := array_append(v_falta, 'la de hoy no trae el efecto, la intensidad, el alcance, los segundos o la clave que se guardaron');
    END IF;

    -- ---------- Apagada no sale, pero se ve que le tocaba ----------
    PERFORM ecommerce.fn_decoracion_activar(v_id_b, false);
    SELECT id INTO v_int FROM ecommerce.fn_decoracion_hoy();
    IF v_int = v_id_b THEN
        v_falta := array_append(v_falta, 'una decoración apagada sigue saliendo como la de hoy');
    END IF;

    SELECT vigencia, toca_hoy INTO v_texto, v_bool FROM ecommerce.fn_decoracion_listar() WHERE id = v_id_b;
    IF v_texto IS DISTINCT FROM 'apagada' OR NOT v_bool THEN
        v_falta := array_append(v_falta,
            'la apagada debería decir vigencia=apagada y toca_hoy=true, y dice '
            || coalesce(v_texto, '?') || '/' || coalesce(v_bool::text, '?'));
    END IF;

    -- Y al volver a encenderla, alternando, vuelve a ser la de hoy
    IF NOT ecommerce.fn_decoracion_activar(v_id_b) THEN
        v_falta := array_append(v_falta, 'activar sin decirle el valor no alternó a encendida');
    END IF;

    -- ---------- Papelera ----------
    PERFORM ecommerce.fn_decoracion_eliminar(v_id_a);
    IF EXISTS (SELECT 1 FROM ecommerce.fn_decoracion_listar() WHERE id = v_id_a) THEN
        v_falta := array_append(v_falta, 'la eliminada sigue en el listado');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ecommerce.fn_decoracion_papelera_listar() WHERE id = v_id_a) THEN
        v_falta := array_append(v_falta, 'la eliminada no aparece en la papelera');
    END IF;

    IF ecommerce.fn_decoracion_restaurar(ARRAY[v_id_a]) <> 1 THEN
        v_falta := array_append(v_falta, 'restaurar no dijo que volviera una');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ecommerce.fn_decoracion_listar() WHERE id = v_id_a) THEN
        v_falta := array_append(v_falta, 'no volvió al listado al restaurarla');
    END IF;

    -- Restaurar algo que no está en la papelera avisa
    BEGIN
        PERFORM ecommerce.fn_decoracion_restaurar(ARRAY[v_id_a]);
        v_falta := array_append(v_falta, 'dejó restaurar una que no estaba en la papelera');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- LA AUDITORÍA SE ESTÁ ESCRIBIENDO ----------
    -- Es la razón de que la clave se llame `id`: si el disparador no graba,
    -- esto sale en cero y la pantalla de auditoría no tendría nada que enseñar.
    SELECT count(*) INTO v_int
      FROM auditoria.logs_cambios
     WHERE tabla_nombre = 'decoraciones' AND registro_id::text = v_id_b::text;
    IF v_int = 0 THEN
        v_falta := array_append(v_falta, 'no se grabó ni un movimiento en auditoria.logs_cambios');
    END IF;

    -- Y el usuario del contexto llega: se pasó 'zzprueba' al apagarla
    PERFORM ecommerce.fn_decoracion_activar(v_id_b, false, 99999, 'zzprueba', 'ZZ Prueba', NULL, 'comprobacion', NULL);
    SELECT usuario_login INTO v_texto
      FROM auditoria.logs_cambios
     WHERE tabla_nombre = 'decoraciones' AND registro_id::text = v_id_b::text
     ORDER BY id DESC LIMIT 1;
    IF v_texto IS DISTINCT FROM 'zzprueba' THEN
        v_falta := array_append(v_falta,
            'la auditoría no recogió el usuario del contexto: puso ' || coalesce(v_texto, 'nada'));
    END IF;

    -- ---------- Vaciar la papelera: sólo que exista ----------
    -- NO SE LLAMA DE VERDAD: borra la papelera ENTERA y ahí puede haber
    -- decoraciones de Leonardo. Lo único que se comprueba es que está creada.
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'ecommerce' AND p.proname = 'fn_decoracion_papelera_vaciar') THEN
        v_falta := array_append(v_falta, 'falta fn_decoracion_papelera_vaciar');
    END IF;

    -- ---------- Catálogos ----------
    IF jsonb_array_length(ecommerce.fn_decoracion_catalogos() -> 'efectos') <> 9 THEN
        v_falta := array_append(v_falta, 'los catálogos no traen los 9 efectos');
    END IF;

    -- CADA EFECTO DEL CATÁLOGO TIENE QUE PASAR EL CHECK: si alguien añade uno al
    -- catálogo y se olvida del CHECK, el combo ofrecería algo que no se guarda.
    FOR v_texto IN SELECT e ->> 'id' FROM jsonb_array_elements(ecommerce.fn_decoracion_catalogos() -> 'efectos') e LOOP
        BEGIN
            PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
                'nombre', 'ZZ prueba efecto ' || v_texto, 'efecto', v_texto,
                'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        EXCEPTION WHEN others THEN
            v_falta := array_append(v_falta, 'el catálogo ofrece «' || v_texto || '» pero no se puede guardar: ' || SQLERRM);
        END;
    END LOOP;

    -- Y lo mismo con las intensidades y los alcances
    FOR v_texto IN SELECT e ->> 'id' FROM jsonb_array_elements(ecommerce.fn_decoracion_catalogos() -> 'intensidades') e LOOP
        BEGIN
            PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
                'nombre', 'ZZ prueba intensidad ' || v_texto, 'efecto', 'nieve', 'intensidad', v_texto,
                'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        EXCEPTION WHEN others THEN
            v_falta := array_append(v_falta, 'la intensidad «' || v_texto || '» del catálogo no se puede guardar: ' || SQLERRM);
        END;
    END LOOP;

    FOR v_texto IN SELECT e ->> 'id' FROM jsonb_array_elements(ecommerce.fn_decoracion_catalogos() -> 'alcances') e LOOP
        BEGIN
            PERFORM ecommerce.fn_decoracion_crear(jsonb_build_object(
                'nombre', 'ZZ prueba alcance ' || v_texto, 'efecto', 'nieve', 'alcance', v_texto,
                'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        EXCEPTION WHEN others THEN
            v_falta := array_append(v_falta, 'el alcance «' || v_texto || '» del catálogo no se puede guardar: ' || SQLERRM);
        END;
    END LOOP;

    -- ---------- Limpieza: SÓLO lo mío ----------
    -- Por id, de las que empiezan por 'ZZ prueba': Leonardo prueba en paralelo
    -- sobre esta misma base.
    DELETE FROM ecommerce.decoraciones WHERE nombre LIKE 'ZZ prueba%';
    IF EXISTS (SELECT 1 FROM ecommerce.decoraciones WHERE nombre LIKE 'ZZ prueba%') THEN
        v_falta := array_append(v_falta, 'quedaron decoraciones de prueba sin borrar');
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: fechas (incluido el rango que cruza el año), validaciones, nombre repetido, quién gana hoy, apagada, papelera, LA AUDITORÍA CON SU USUARIO, y los 9 efectos + 3 intensidades + 2 alcances del catálogo';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
