-- ============================================================================
-- VENTANAS EMERGENTES DE LA TIENDA
-- ============================================================================
-- La publicidad que salta al entrar a la tienda. Viene de la pantalla
-- «Publicidad de inicio» del proyecto de la oficina (crm), pero NO es una
-- copia: allá las funciones no están en fichero —sólo viven en su base, que es
-- otra— así que esto se escribe con el molde de aquí, y encima hace tres cosas
-- que allá no se pueden hacer.
--
-- ----------------------------------------------------------------------------
-- LAS TRES DIFERENCIAS CON LA OFICINA (lo que pidió Leonardo el 29/11/2026)
-- ----------------------------------------------------------------------------
-- 1. ADEMÁS DE IMÁGENES, VÍDEOS. `tipo` dice cuál de los dos es y el CHECK
--    obliga a que esté el fichero de ese tipo y SÓLO ése: una ventana de vídeo
--    con una imagen colgando sería un fichero que nadie sirve y que la limpieza
--    de la papelera no sabría si borrar.
--
-- 2. SALEN VARIAS, UNA DETRÁS DE OTRA, EN EL ORDEN CONFIGURADO. Esto es el
--    cambio GRANDE respecto de la oficina, donde sale UNA y por eso allá dos
--    activas no pueden tener fechas que se cruzen. AQUÍ CRUZARSE ES LO NORMAL:
--    todas las que estén en fecha salen, en `orden`. Esa validación de allá
--    desaparece a propósito; si alguien la echa de menos, no es un olvido.
--
-- 3. CADA UNA ELIGE CÓMO SE ENSEÑA (`presentacion`): `modal` es la cajita
--    centrada de siempre, `completa` ocupa toda la pantalla. Allá es siempre
--    modal.
--
-- ----------------------------------------------------------------------------
-- CUÁLES SALEN HOY
-- ----------------------------------------------------------------------------
-- `fn_ventanas_de_hoy()` devuelve la LISTA, no una fila:
--
--   · Si hay alguna encendida a la que le tocan las fechas → ésas, en `orden`.
--   · Si no hay ninguna en fecha → las marcadas `predeterminada`, en `orden`.
--
-- LA PREDETERMINADA ES UN RESPALDO, no un «sale siempre»: el día que haya una
-- campaña en fecha, la predeterminada NO sale. Es lo mismo que en la oficina,
-- sólo que allá puede haber una sola y aquí varias (no hay índice único sobre
-- `predeterminada`, y eso es deliberado: si salen varias en orden, el respaldo
-- también puede ser una secuencia).
--
-- ----------------------------------------------------------------------------
-- OTRAS DECISIONES
-- ----------------------------------------------------------------------------
-- · LA CLAVE SE LLAMA `id`, NO `ven_id` como en la oficina. No es cosmética:
--   `auditoria.fn_auditar_cambios()` graba `NEW.id` A PELO, así que una tabla
--   con la clave prefijada NO SE PUEDE AUDITAR.
--
-- · LAS FECHAS SON `date` Y PUEDEN SER NULAS. Una campaña es de días enteros, y
--   la predeterminada no tiene fechas. Se reutiliza `fn_decoracion_fecha` para
--   convertirlas: es del mismo esquema y hace exactamente esto —texto a `date`
--   diciendo qué campo venía mal—, así que escribir otra igual sería tener dos
--   sitios donde arreglar el mismo mensaje. Aquí NO hay `anual`: una promoción
--   no se repite sola cada año, y si hace falta se añade como en decoraciones.
--
-- · EN LA BASE VA SÓLO EL NOMBRE DEL FICHERO, nunca la dirección: la arma PHP
--   (`ImagenesDelEcommerce` / `VideosDelEcommerce`) al leer. Mover el CRM de
--   máquina es cambiar APP_URL y nada más.
--
-- · LAS OPCIONES VAN EN MINÚSCULA (`imagen`, `video`, `modal`, `completa`),
--   como todo este esquema y como exige `fn_validar_opcion`. En la oficina las
--   constantes están en mayúsculas.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_ventanas_emergentes.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LA TABLA
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.ventanas_emergentes (
    id             bigserial    PRIMARY KEY,
    nombre         varchar(100) NOT NULL,
    -- 'imagen' o 'video': dice cuál de las dos columnas de fichero va llena
    tipo           varchar(10)  NOT NULL DEFAULT 'imagen',
    imagen         varchar(200) NULL,
    video          varchar(200) NULL,
    -- 'modal' = cajita centrada; 'completa' = toda la pantalla
    presentacion   varchar(10)  NOT NULL DEFAULT 'modal',
    -- 'inicio' sólo en la portada; 'tienda' en cualquier página
    alcance        varchar(10)  NOT NULL DEFAULT 'inicio',
    -- A dónde lleva al pulsarla (opcional)
    enlace         varchar(250) NULL,
    enlace_nueva   boolean      NOT NULL DEFAULT false,
    -- Sólo para vídeo: al acabar vuelve a empezar (y entonces hay que cerrarla)
    repetir        boolean      NOT NULL DEFAULT false,
    -- NULL = se queda hasta que la cierren; con número, se va sola a los N
    segundos       smallint     NULL,
    -- Respaldo: sale sólo los días en que ninguna está en fecha
    predeterminada boolean      NOT NULL DEFAULT false,
    desde          date         NULL,
    hasta          date         NULL,
    activo         boolean      NOT NULL DEFAULT true,
    orden          integer      NOT NULL DEFAULT 0,
    created_at     timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at     timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by     varchar(100),
    updated_by     varchar(100),
    deleted_at     timestamptz,
    deleted_by     varchar(100)
);

COMMENT ON TABLE ecommerce.ventanas_emergentes IS
    'Ventanas emergentes de la tienda (imagen o vídeo). Salen VARIAS, en orden: las que diga fn_ventanas_de_hoy().';

COMMENT ON COLUMN ecommerce.ventanas_emergentes.predeterminada IS
    'Respaldo: sale sólo los días en que ninguna otra está en fecha. Pueden ser varias (a diferencia del CRM de la oficina).';

ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ventanas_emergentes_tipo_check;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ventanas_emergentes_tipo_check
    CHECK (tipo IN ('imagen', 'video'));

ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ventanas_emergentes_presentacion_check;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ventanas_emergentes_presentacion_check
    CHECK (presentacion IN ('modal', 'completa'));

ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ventanas_emergentes_alcance_check;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ventanas_emergentes_alcance_check
    CHECK (alcance IN ('inicio', 'tienda'));

-- EL FICHERO QUE TOCA, Y SÓLO ÉSE. Si quedaran los dos, al cambiar de tipo
-- habría un fichero huérfano que la limpieza de la papelera vería como usado.
ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ck_ventanas_emergentes_fichero;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ck_ventanas_emergentes_fichero CHECK (
       (tipo = 'imagen' AND imagen IS NOT NULL AND video  IS NULL)
    OR (tipo = 'video'  AND video  IS NOT NULL AND imagen IS NULL));

-- Menos de 3 segundos no se llega a leer; más de 300 ya es «hasta que la
-- cierren», que se guarda como NULL.
ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ventanas_emergentes_segundos_check;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ventanas_emergentes_segundos_check
    CHECK (segundos IS NULL OR segundos BETWEEN 3 AND 300);

-- Las dos fechas o ninguna: media vigencia no significa nada.
ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ck_ventanas_emergentes_fechas;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ck_ventanas_emergentes_fechas
    CHECK ((desde IS NULL) = (hasta IS NULL) AND (desde IS NULL OR hasta >= desde));

-- LA PREDETERMINADA NO LLEVA FECHAS: es el respaldo de los días sin campaña, y
-- darle fechas sería decir dos cosas distintas sobre cuándo sale.
ALTER TABLE ecommerce.ventanas_emergentes DROP CONSTRAINT IF EXISTS ck_ventanas_emergentes_predeterminada;
ALTER TABLE ecommerce.ventanas_emergentes ADD CONSTRAINT ck_ventanas_emergentes_predeterminada
    CHECK (NOT predeterminada OR (desde IS NULL AND hasta IS NULL));

-- Dos ventanas con el mismo nombre se confunden en la lista. Las de la papelera
-- no cuentan: así se puede reutilizar el nombre de una borrada.
DROP INDEX IF EXISTS ecommerce.ux_ventanas_emergentes_nombre;
CREATE UNIQUE INDEX ux_ventanas_emergentes_nombre
    ON ecommerce.ventanas_emergentes (lower(btrim(nombre)))
 WHERE deleted_at IS NULL;

-- NO HAY ÍNDICE ÚNICO SOBRE `predeterminada`, al contrario que en la oficina:
-- aquí salen varias en orden, así que el respaldo también puede ser una
-- secuencia de varias.

DROP INDEX IF EXISTS ecommerce.ix_ventanas_emergentes_vivas;
CREATE INDEX ix_ventanas_emergentes_vivas
    ON ecommerce.ventanas_emergentes (orden, id)
 WHERE deleted_at IS NULL;

-- Los tres de siempre. `_audit` es el que escribe en auditoria.logs_cambios, y
-- lee de quién fue el cambio del contexto que pone fn_contexto_auditoria.
DROP TRIGGER IF EXISTS trg_ventanas_emergentes_audit ON ecommerce.ventanas_emergentes;
CREATE TRIGGER trg_ventanas_emergentes_audit
    AFTER INSERT OR DELETE OR UPDATE ON ecommerce.ventanas_emergentes
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_auditar_cambios();

DROP TRIGGER IF EXISTS trg_ventanas_emergentes_updated_at ON ecommerce.ventanas_emergentes;
CREATE TRIGGER trg_ventanas_emergentes_updated_at
    BEFORE UPDATE ON ecommerce.ventanas_emergentes
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_update_updated_at_column();

DROP TRIGGER IF EXISTS trg_ventanas_emergentes_users ON ecommerce.ventanas_emergentes;
CREATE TRIGGER trg_ventanas_emergentes_users
    BEFORE INSERT OR UPDATE ON ecommerce.ventanas_emergentes
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_set_audit_users();


-- ----------------------------------------------------------------------------
-- 2. EL FICHERO DE VÍDEO
-- ----------------------------------------------------------------------------
-- La hermana de `fn_validar_fichero_imagen`, que ya existe. QUE SEA UN VÍDEO DE
-- VERDAD no se puede comprobar aquí: esto sólo mira el nombre. Quien mira las
-- primeras letras del fichero es PHP, que es el único que lo tiene delante.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_validar_fichero_video(
    p_valor      text,
    p_etiqueta   text,
    p_obligatorio boolean DEFAULT false
) RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $fn$
DECLARE
    v text := btrim(coalesce(p_valor, ''));
BEGIN
    IF v = '' THEN
        IF p_obligatorio THEN
            RAISE EXCEPTION '%: hace falta elegir el vídeo', p_etiqueta USING ERRCODE = 'P0001';
        END IF;
        RETURN NULL;
    END IF;

    IF v !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,196}\.(mp4|webm)$' THEN
        RAISE EXCEPTION '%: tiene que ser un fichero de vídeo mp4 o webm', p_etiqueta
              USING ERRCODE = 'P0015';
    END IF;

    RETURN v;
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 3. ¿LE TOCAN LAS FECHAS HOY?
-- ----------------------------------------------------------------------------
-- «Hoy» es hoy EN ECUADOR, no en la zona del servidor: si no, entre las 19:00 y
-- la medianoche la campaña se adelantaría o se atrasaría un día.
--
-- SIN FECHAS DEVUELVE false, no true: una ventana sin fechas es la
-- predeterminada, y ésa sale por el otro camino (el respaldo), no por éste.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_toca_hoy(p_desde date, p_hasta date)
RETURNS boolean
LANGUAGE sql
STABLE
AS $fn$
    SELECT p_desde IS NOT NULL
       AND p_hasta IS NOT NULL
       AND (now() AT TIME ZONE 'America/Guayaquil')::date BETWEEN p_desde AND p_hasta;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_ventana_toca_hoy(date, date) IS
    'Si la campaña incluye el día de hoy en Ecuador. Sin fechas devuelve false: eso es una predeterminada y sale por el respaldo.';


-- ----------------------------------------------------------------------------
-- 4. EN QUÉ ESTADO ESTÁ (la columna de la lista)
-- ----------------------------------------------------------------------------
-- «apagada» gana a todo: si está apagada no importa que las fechas le toquen.
-- «predeterminada» NO significa que se esté viendo —sólo sale los días sin
-- campaña—; eso lo dice `sale_hoy` del listado, que es otra pregunta.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_vigencia(
    p_desde          date,
    p_hasta          date,
    p_activo         boolean,
    p_predeterminada boolean
) RETURNS text
LANGUAGE sql
STABLE
AS $fn$
    SELECT CASE
               WHEN NOT coalesce(p_activo, true)                             THEN 'apagada'
               WHEN ecommerce.fn_ventana_toca_hoy(p_desde, p_hasta)          THEN 'hoy'
               WHEN coalesce(p_predeterminada, false)                        THEN 'predeterminada'
               WHEN p_hasta IS NULL                                          THEN 'sin_fechas'
               WHEN p_hasta < (now() AT TIME ZONE 'America/Guayaquil')::date THEN 'vencida'
               ELSE 'programada'
           END;
$fn$;


-- ----------------------------------------------------------------------------
-- 5. LAS QUE SALEN HOY (lo que pide la tienda)
-- ----------------------------------------------------------------------------
-- LA LISTA, no una fila, y en el orden configurado: es el cambio grande
-- respecto de la oficina. Las que están en fecha; y si no hay ninguna, las
-- predeterminadas.
--
-- `clave` identifica esta salida (id + día). Hoy la tienda no la guarda —la ✕
-- no se recuerda entre recargas— pero es lo que haría falta si algún día se
-- quiere que una ventana cerrada no vuelva a salir ese día.
--
-- VA ANTES DE LOS LISTADOS A PROPÓSITO: los de abajo son `LANGUAGE sql`, y ésas
-- se validan al crearse. Definida después, el fichero no se podría ejecutar de
-- una vez.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS ecommerce.fn_ventanas_de_hoy();
CREATE OR REPLACE FUNCTION ecommerce.fn_ventanas_de_hoy()
RETURNS TABLE(
    id           bigint,
    nombre       text,
    tipo         text,
    imagen       text,
    video        text,
    presentacion text,
    alcance      text,
    enlace       text,
    enlace_nueva boolean,
    repetir      boolean,
    segundos     integer,
    orden        integer,
    clave        text
)
LANGUAGE sql
STABLE
AS $fn$
    WITH vivas AS (
        SELECT v.*
          FROM ecommerce.ventanas_emergentes v
         WHERE v.deleted_at IS NULL
           AND v.activo
    ),
    en_fecha AS (
        SELECT * FROM vivas WHERE ecommerce.fn_ventana_toca_hoy(desde, hasta)
    ),
    elegidas AS (
        SELECT * FROM en_fecha
         UNION ALL
        -- El respaldo: sólo si hoy no hay ninguna campaña en fecha
        SELECT * FROM vivas
         WHERE predeterminada
           AND NOT EXISTS (SELECT 1 FROM en_fecha)
    )
    SELECT e.id,
           e.nombre::text,
           e.tipo::text,
           e.imagen::text,
           e.video::text,
           e.presentacion::text,
           e.alcance::text,
           e.enlace::text,
           e.enlace_nueva,
           e.repetir,
           e.segundos::integer,
           e.orden,
           e.id || '-' || to_char((now() AT TIME ZONE 'America/Guayaquil')::date, 'YYYYMMDD')
      FROM elegidas e
     ORDER BY e.orden, e.id;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_ventanas_de_hoy() IS
    'Las ventanas emergentes que salen hoy, EN ORDEN. Las que están en fecha; si no hay ninguna, las predeterminadas.';


-- ----------------------------------------------------------------------------
-- 6. VALIDACIONES
-- ----------------------------------------------------------------------------
-- Una sola función que recibe el json del controlador, revienta con un mensaje
-- en castellano si algo no cuadra, y devuelve los valores ya limpios para que
-- crear y modificar no los repitan.
--
-- LOS CÓDIGOS SON LOS DE LA CASA: P0001 falta un dato, P0015 valor inválido.
--
-- NO SE COMPRUEBA QUE LAS FECHAS NO SE CRUCEN CON LAS DE OTRA, y en la oficina
-- sí: allá sale UNA y dos candidatas serían un empate sin resolver; aquí salen
-- todas en orden, así que cruzarse es lo normal.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_validaciones(p_json jsonb)
RETURNS jsonb
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_nombre         text;
    v_tipo           text;
    v_imagen         text;
    v_video          text;
    v_presentacion   text;
    v_alcance        text;
    v_enlace         text;
    v_segundos       integer;
    v_desde          date;
    v_hasta          date;
    v_predeterminada boolean;
    v_activo         boolean;
BEGIN
    v_nombre := ecommerce.fn_validar_texto(p_json ->> 'nombre', 'El nombre', 100, true);

    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'predeterminada', 'predeterminada');
    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'activo', 'activo');
    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'repetir', 'repetir');
    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'enlace_nueva', 'enlace_nueva');

    v_predeterminada := coalesce((p_json ->> 'predeterminada')::boolean, false);
    v_activo         := coalesce((p_json ->> 'activo')::boolean, true);

    -- fn_validar_opcion pasa a minúsculas y devuelve NULL si viene vacío
    v_tipo := coalesce(
        ecommerce.fn_validar_opcion(p_json ->> 'tipo', ARRAY['imagen', 'video'], 'El tipo'),
        'imagen');

    v_presentacion := coalesce(
        ecommerce.fn_validar_opcion(p_json ->> 'presentacion', ARRAY['modal', 'completa'], 'Cómo se enseña'),
        'modal');

    v_alcance := coalesce(
        ecommerce.fn_validar_opcion(p_json ->> 'alcance', ARRAY['inicio', 'tienda'], 'Dónde sale'),
        'inicio');

    -- EL FICHERO QUE TOCA, Y EL OTRO A NULO. Si se dejara el otro, al cambiar
    -- de tipo quedaría un fichero que nadie sirve y que la limpieza de la
    -- papelera vería como usado.
    IF v_tipo = 'video' THEN
        v_video  := ecommerce.fn_validar_fichero_video(p_json ->> 'video', 'El vídeo', true);
        v_imagen := NULL;
    ELSE
        v_imagen := ecommerce.fn_validar_fichero_imagen(p_json ->> 'imagen', 'La imagen', true);
        v_video  := NULL;
    END IF;

    v_enlace := ecommerce.fn_validar_enlace(p_json ->> 'enlace', 'El enlace', false);

    -- Sin segundos = hasta que la cierren. Con segundos, entre 3 y 300.
    IF nullif(btrim(coalesce(p_json ->> 'segundos', '')), '') IS NULL THEN
        v_segundos := NULL;
    ELSE
        v_segundos := ecommerce.fn_validar_entero(p_json ->> 'segundos', 'Los segundos', 3, 300);
    END IF;

    v_desde := ecommerce.fn_decoracion_fecha(p_json ->> 'desde', 'desde');
    v_hasta := ecommerce.fn_decoracion_fecha(p_json ->> 'hasta', 'hasta');

    -- LA PREDETERMINADA NO LLEVA FECHAS: no es «sale siempre», es el respaldo de
    -- los días en que ninguna está en fecha.
    IF v_predeterminada THEN
        IF v_desde IS NOT NULL OR v_hasta IS NOT NULL THEN
            RAISE EXCEPTION 'La ventana predeterminada no lleva fechas: sale los días en que ninguna otra está en fecha.'
                  USING ERRCODE = 'P0015';
        END IF;
    ELSE
        IF (v_desde IS NULL) <> (v_hasta IS NULL) THEN
            RAISE EXCEPTION 'Ponga las dos fechas o ninguna.' USING ERRCODE = 'P0015';
        END IF;

        -- Encendida y sin fechas no saldría NUNCA (no está en fecha y no es el
        -- respaldo): eso no es lo que nadie quiere decir, así que se avisa.
        IF v_desde IS NULL AND v_activo THEN
            RAISE EXCEPTION 'Elija las fechas, o márquela como predeterminada: encendida y sin fechas no saldría nunca.'
                  USING ERRCODE = 'P0001';
        END IF;

        IF v_desde IS NOT NULL AND v_hasta < v_desde THEN
            RAISE EXCEPTION 'La fecha «hasta» no puede ser anterior a la fecha «desde».' USING ERRCODE = 'P0015';
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'nombre',         v_nombre,
        'tipo',           v_tipo,
        'imagen',         v_imagen,
        'video',          v_video,
        'presentacion',   v_presentacion,
        'alcance',        v_alcance,
        'enlace',         v_enlace,
        'enlace_nueva',   coalesce((p_json ->> 'enlace_nueva')::boolean, false),
        'repetir',        coalesce((p_json ->> 'repetir')::boolean, false),
        'segundos',       v_segundos,
        'predeterminada', v_predeterminada,
        'desde',          v_desde,
        'hasta',          v_hasta,
        'activo',         v_activo
    );
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7. CREAR, MODIFICAR Y APAGAR
-- ----------------------------------------------------------------------------
-- Todas reciben el contexto de auditoría al final y lo primero que hacen es
-- dejarlo puesto: así el disparador graba de quién fue el cambio en vez de
-- apuntar a «postgres».
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_crear(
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
    v_datos jsonb := ecommerce.fn_ventana_validaciones(p_json);
    v_id    bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes
                WHERE deleted_at IS NULL AND lower(btrim(nombre)) = lower(btrim(v_datos ->> 'nombre'))) THEN
        RAISE EXCEPTION 'Ya existe una ventana con ese nombre.' USING ERRCODE = 'P0015';
    END IF;

    INSERT INTO ecommerce.ventanas_emergentes
           (nombre, tipo, imagen, video, presentacion, alcance, enlace, enlace_nueva,
            repetir, segundos, predeterminada, desde, hasta, activo, orden)
    VALUES (v_datos ->> 'nombre',
            v_datos ->> 'tipo',
            v_datos ->> 'imagen',
            v_datos ->> 'video',
            v_datos ->> 'presentacion',
            v_datos ->> 'alcance',
            v_datos ->> 'enlace',
            (v_datos ->> 'enlace_nueva')::boolean,
            (v_datos ->> 'repetir')::boolean,
            (v_datos ->> 'segundos')::smallint,
            (v_datos ->> 'predeterminada')::boolean,
            (v_datos ->> 'desde')::date,
            (v_datos ->> 'hasta')::date,
            (v_datos ->> 'activo')::boolean,
            (SELECT coalesce(max(orden), 0) + 1
               FROM ecommerce.ventanas_emergentes WHERE deleted_at IS NULL))
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$fn$;


CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_modificar(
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
    v_datos jsonb := ecommerce.fn_ventana_validaciones(p_json);
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    -- El nombre, libre o suyo
    IF EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes
                WHERE deleted_at IS NULL AND id <> p_id
                  AND lower(btrim(nombre)) = lower(btrim(v_datos ->> 'nombre'))) THEN
        RAISE EXCEPTION 'Ya existe otra ventana con ese nombre.' USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.ventanas_emergentes
       SET nombre         = v_datos ->> 'nombre',
           tipo           = v_datos ->> 'tipo',
           imagen         = v_datos ->> 'imagen',
           video          = v_datos ->> 'video',
           presentacion   = v_datos ->> 'presentacion',
           alcance        = v_datos ->> 'alcance',
           enlace         = v_datos ->> 'enlace',
           enlace_nueva   = (v_datos ->> 'enlace_nueva')::boolean,
           repetir        = (v_datos ->> 'repetir')::boolean,
           segundos       = (v_datos ->> 'segundos')::smallint,
           predeterminada = (v_datos ->> 'predeterminada')::boolean,
           desde          = (v_datos ->> 'desde')::date,
           hasta          = (v_datos ->> 'hasta')::date,
           activo         = (v_datos ->> 'activo')::boolean
     WHERE id = p_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La ventana no existe o está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    RETURN p_id;
END;
$fn$;


-- Sin p_activo alterna; con él, lo deja como se diga. Devuelve cómo quedó.
--
-- APAGAR NO REVALIDA NADA, y eso es a propósito: una ventana guardada antes de
-- que existiera alguna regla tiene que poder apagarse igual. Encenderla sí
-- comprueba lo único que la haría inútil —encendida, sin fechas y sin ser el
-- respaldo no saldría nunca—, porque eso no se vería en ninguna parte.
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_activar(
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
    v_fila   record;
    v_quiere boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT * INTO v_fila FROM ecommerce.ventanas_emergentes
     WHERE id = p_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La ventana no existe o está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    v_quiere := coalesce(p_activo, NOT v_fila.activo);

    IF v_quiere AND NOT v_fila.predeterminada AND v_fila.desde IS NULL THEN
        RAISE EXCEPTION 'Esta ventana no tiene fechas y no es la predeterminada: ábrala y póngale fechas antes de encenderla.'
              USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.ventanas_emergentes
       SET activo = v_quiere
     WHERE id = p_id AND deleted_at IS NULL;

    RETURN v_quiere;
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 8. PAPELERA
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_eliminar(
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
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    UPDATE ecommerce.ventanas_emergentes
       SET deleted_at = CURRENT_TIMESTAMP,
           deleted_by = coalesce(p_usuario_login, current_user)
     WHERE id = p_id AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La ventana no existe o ya está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    PERFORM ecommerce.fn_ventana_reordenar();
END;
$fn$;


-- Varias de una vez, como el resto de las papeleras de la casa. Devuelve
-- cuántas volvieron.
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_restaurar(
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
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_ids IS NULL OR array_length(p_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'No se indicó qué ventana restaurar.' USING ERRCODE = 'P0001';
    END IF;

    FOREACH v_id IN ARRAY p_ids LOOP
        SELECT nombre INTO v_nombre
          FROM ecommerce.ventanas_emergentes WHERE id = v_id AND deleted_at IS NOT NULL;

        IF v_nombre IS NULL THEN
            RAISE EXCEPTION 'La ventana % no está en la papelera (puede que otro usuario ya la restaurara).', v_id
                  USING ERRCODE = 'P0019';
        END IF;

        -- EL NOMBRE PUDO QUEDAR OCUPADO mientras ésta estaba en la papelera: el
        -- índice único lo diría con un error que no se entiende.
        IF EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes
                    WHERE deleted_at IS NULL AND lower(btrim(nombre)) = lower(btrim(v_nombre))) THEN
            RAISE EXCEPTION 'Ya hay una ventana llamada «%»: cámbiele el nombre a esa antes de restaurar ésta.', v_nombre
                  USING ERRCODE = 'P0015';
        END IF;

        UPDATE ecommerce.ventanas_emergentes
           SET deleted_at = NULL,
               deleted_by = NULL,
               orden      = (SELECT coalesce(max(orden), 0) + 1
                               FROM ecommerce.ventanas_emergentes WHERE deleted_at IS NULL)
         WHERE id = v_id;

        v_cuantas := v_cuantas + 1;
    END LOOP;

    RETURN v_cuantas;
END;
$fn$;


-- Vacía la papelera ENTERA y devuelve los ficheros que quedaron sin dueño, para
-- que PHP los borre del disco. No lleva ids, igual que el resto de la casa.
--
-- DEVUELVE LOS FICHEROS Y NO SÓLO LA CUENTA porque el disco lo toca PHP: la
-- base no sabe borrar un fichero, y PHP no sabe qué ficheros quedaron libres
-- sin volver a preguntar. Se devuelve sólo lo que NINGUNA fila viva usa: la
-- misma imagen puede estar en dos ventanas.
DROP FUNCTION IF EXISTS ecommerce.fn_ventana_papelera_vaciar(bigint, character varying, character varying, inet, text, uuid);
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_papelera_vaciar(
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_cuantas  integer;
    v_imagenes text[];
    v_videos   text[];
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    WITH borradas AS (
        DELETE FROM ecommerce.ventanas_emergentes
         WHERE deleted_at IS NOT NULL
        RETURNING imagen, video
    )
    SELECT count(*),
           array_remove(array_agg(DISTINCT imagen), NULL),
           array_remove(array_agg(DISTINCT video), NULL)
      INTO v_cuantas, v_imagenes, v_videos
      FROM borradas;

    -- Sólo lo que ya no usa NINGUNA fila viva
    SELECT array_remove(array_agg(f), NULL) INTO v_imagenes
      FROM unnest(coalesce(v_imagenes, ARRAY[]::text[])) f
     WHERE NOT EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes WHERE imagen = f);

    SELECT array_remove(array_agg(f), NULL) INTO v_videos
      FROM unnest(coalesce(v_videos, ARRAY[]::text[])) f
     WHERE NOT EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes WHERE video = f);

    RETURN jsonb_build_object(
        'cuantas',  coalesce(v_cuantas, 0),
        'imagenes', coalesce(to_jsonb(v_imagenes), '[]'::jsonb),
        'videos',   coalesce(to_jsonb(v_videos),   '[]'::jsonb)
    );
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 9. ORDEN
-- ----------------------------------------------------------------------------
-- AQUÍ EL ORDEN ES LO QUE VE EL CLIENTE, no estética: es el orden en que las
-- ventanas se le van enseñando una detrás de otra.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_reordenar()
RETURNS void
LANGUAGE plpgsql
AS $fn$
BEGIN
    WITH seguidas AS (
        SELECT id, row_number() OVER (ORDER BY orden, id) AS nuevo
          FROM ecommerce.ventanas_emergentes
         WHERE deleted_at IS NULL
    )
    UPDATE ecommerce.ventanas_emergentes v
       SET orden = s.nuevo
      FROM seguidas s
     WHERE v.id = s.id AND v.orden <> s.nuevo;
END;
$fn$;


-- La lista entera en el orden nuevo, no sólo la que se movió.
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_ordenar(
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
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.ventanas_emergentes',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_ids IS NULL OR array_length(p_ids, 1) IS NULL THEN
        RAISE EXCEPTION 'No se indicó el orden.' USING ERRCODE = 'P0001';
    END IF;

    UPDATE ecommerce.ventanas_emergentes v
       SET orden = x.posicion
      FROM (SELECT id, row_number() OVER () AS posicion FROM unnest(p_ids) AS id) x
     WHERE v.id = x.id AND v.deleted_at IS NULL;

    PERFORM ecommerce.fn_ventana_reordenar();
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 10. LISTADOS DEL CRM
-- ----------------------------------------------------------------------------
-- Sin paginación, como las decoraciones y las páginas informativas: son unas
-- pocas y la rejilla ordena y filtra en el navegador más rápido que pidiendo
-- páginas.
--
-- `sale_hoy` NO ES LO MISMO QUE `vigencia`: una predeterminada dice
-- vigencia='predeterminada' siempre, pero sale_hoy sólo los días en que ninguna
-- campaña está en fecha. Y una apagada a la que le tocan las fechas dice
-- vigencia='apagada' y toca_hoy=true, que es justo lo que la pantalla tiene que
-- poder enseñar.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS ecommerce.fn_ventana_listar();
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_listar()
RETURNS TABLE(
    id             bigint,
    nombre         text,
    tipo           text,
    imagen         text,
    video          text,
    presentacion   text,
    alcance        text,
    enlace         text,
    enlace_nueva   boolean,
    repetir        boolean,
    segundos       integer,
    predeterminada boolean,
    desde          text,
    hasta          text,
    activo         boolean,
    orden          integer,
    vigencia       text,
    toca_hoy       boolean,
    sale_hoy       boolean,
    created_at     text,
    updated_at     text,
    created_by     text,
    updated_by     text
)
LANGUAGE sql
STABLE
AS $fn$
    WITH las_de_hoy AS (SELECT h.id AS id FROM ecommerce.fn_ventanas_de_hoy() h)
    SELECT v.id,
           v.nombre::text,
           v.tipo::text,
           v.imagen::text,
           v.video::text,
           v.presentacion::text,
           v.alcance::text,
           v.enlace::text,
           v.enlace_nueva,
           v.repetir,
           v.segundos::integer,
           v.predeterminada,
           to_char(v.desde, 'YYYY-MM-DD'),
           to_char(v.hasta, 'YYYY-MM-DD'),
           v.activo,
           v.orden,
           ecommerce.fn_ventana_vigencia(v.desde, v.hasta, v.activo, v.predeterminada),
           ecommerce.fn_ventana_toca_hoy(v.desde, v.hasta),
           v.id IN (SELECT id FROM las_de_hoy),
           ecommerce.fn_pagina_web_fecha_texto(v.created_at),
           ecommerce.fn_pagina_web_fecha_texto(v.updated_at),
           v.created_by::text,
           v.updated_by::text
      FROM ecommerce.ventanas_emergentes v
     WHERE v.deleted_at IS NULL
     ORDER BY v.orden, v.id;
$fn$;


DROP FUNCTION IF EXISTS ecommerce.fn_ventana_papelera_listar();
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_papelera_listar()
RETURNS TABLE(
    id         bigint,
    nombre     text,
    tipo       text,
    imagen     text,
    video      text,
    deleted_at text,
    deleted_by text
)
LANGUAGE sql
STABLE
AS $fn$
    SELECT v.id, v.nombre::text, v.tipo::text, v.imagen::text, v.video::text,
           ecommerce.fn_pagina_web_fecha_texto(v.deleted_at), v.deleted_by::text
      FROM ecommerce.ventanas_emergentes v
     WHERE v.deleted_at IS NOT NULL
     ORDER BY v.deleted_at DESC, v.id;
$fn$;


-- Lo que llenan los combos del formulario. Va en la base y no en el front para
-- que las listas no se puedan desincronizar de los CHECK. Lo que NO está aquí
-- son los pesos y las extensiones de los ficheros: ésos los sabe PHP, que es
-- quien los comprueba, y el controlador los añade a esta respuesta.
CREATE OR REPLACE FUNCTION ecommerce.fn_ventana_catalogos()
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
AS $fn$
    SELECT jsonb_build_object(
        'tipos', jsonb_build_array(
            jsonb_build_object('id', 'imagen', 'nombre', 'Imagen'),
            jsonb_build_object('id', 'video',  'nombre', 'Vídeo')
        ),
        'presentaciones', jsonb_build_array(
            jsonb_build_object('id', 'modal',    'nombre', 'Ventana centrada'),
            jsonb_build_object('id', 'completa', 'nombre', 'Toda la pantalla')
        ),
        'alcances', jsonb_build_array(
            jsonb_build_object('id', 'inicio', 'nombre', 'Sólo el inicio'),
            jsonb_build_object('id', 'tienda', 'nombre', 'Toda la tienda')
        ),
        'segundos_min', 3,
        'segundos_max', 300
    );
$fn$;


-- ----------------------------------------------------------------------------
-- COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta  text[] := ARRAY[]::text[];
    v_hoy    date := (now() AT TIME ZONE 'America/Guayaquil')::date;
    v_img    text := 'zzprueba0000000000000000000000000000.webp';
    v_vid    text := 'zzprueba0000000000000000000000000000.mp4';
    v_id_a   bigint;
    v_id_b   bigint;
    v_id_pre bigint;
    v_texto  text;
    v_bool   boolean;
    v_int    integer;
    v_ids    bigint[];
BEGIN
    -- ---------- ¿le tocan las fechas? ----------
    IF NOT ecommerce.fn_ventana_toca_hoy(v_hoy - 2, v_hoy + 2) THEN
        v_falta := array_append(v_falta, 'un rango que incluye hoy dice que no toca');
    END IF;
    IF ecommerce.fn_ventana_toca_hoy(v_hoy + 5, v_hoy + 9) THEN
        v_falta := array_append(v_falta, 'un rango futuro dice que toca hoy');
    END IF;
    -- SIN FECHAS ES false, no true: eso es la predeterminada y sale por el respaldo
    IF ecommerce.fn_ventana_toca_hoy(NULL, NULL) THEN
        v_falta := array_append(v_falta, 'sin fechas dice que toca hoy');
    END IF;

    -- ---------- Validaciones ----------
    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba sin fichero', 'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'dejó crear una ventana de imagen sin imagen');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba video con imagen', 'tipo', 'video', 'imagen', v_img,
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó una ventana de vídeo a la que le dieron una imagen');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- Un .exe disfrazado de vídeo
    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba video raro', 'tipo', 'video', 'video', 'cosa.exe',
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó un fichero de vídeo que no es mp4 ni webm');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba presentacion rara', 'imagen', v_img, 'presentacion', 'flotante',
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó una presentación que no está en el catálogo');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba 1 segundo', 'imagen', v_img, 'segundos', 1,
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó 1 segundo, y el mínimo son 3');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba fechas al reves', 'imagen', v_img,
            'desde', (v_hoy + 5)::text, 'hasta', v_hoy::text));
        v_falta := array_append(v_falta, 'aceptó «hasta» anterior a «desde»');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba media fecha', 'imagen', v_img, 'desde', v_hoy::text));
        v_falta := array_append(v_falta, 'aceptó una sola fecha de las dos');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- Encendida, sin fechas y sin ser el respaldo: no saldría nunca
    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba sin fechas', 'imagen', v_img));
        v_falta := array_append(v_falta, 'dejó crear una encendida sin fechas que no saldría nunca');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- La predeterminada CON fechas tampoco
    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba predeterminada con fechas', 'imagen', v_img, 'predeterminada', true,
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó una predeterminada con fechas');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- Un enlace que no vale
    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', 'ZZ prueba enlace raro', 'imagen', v_img, 'enlace', 'javascript:alert(1)',
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'aceptó un enlace javascript:');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- Lo que sí se guarda ----------
    v_id_a := ecommerce.fn_ventana_crear(jsonb_build_object(
        'nombre', 'ZZ prueba campana imagen', 'imagen', v_img, 'presentacion', 'modal',
        'enlace', '/shop', 'segundos', 10,
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));

    v_id_b := ecommerce.fn_ventana_crear(jsonb_build_object(
        'nombre', 'ZZ prueba campana video', 'tipo', 'video', 'video', v_vid,
        'presentacion', 'completa', 'alcance', 'tienda', 'repetir', true,
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));

    v_id_pre := ecommerce.fn_ventana_crear(jsonb_build_object(
        'nombre', 'ZZ prueba respaldo', 'imagen', v_img, 'predeterminada', true));

    -- FECHAS QUE SE CRUZAN: AQUÍ VALEN. En la oficina esto es un error; aquí
    -- salen las dos, una detrás de otra.
    IF NOT EXISTS (SELECT 1 FROM ecommerce.fn_ventana_listar() WHERE id = v_id_a)
       OR NOT EXISTS (SELECT 1 FROM ecommerce.fn_ventana_listar() WHERE id = v_id_b) THEN
        v_falta := array_append(v_falta, 'no se guardaron las dos campañas con fechas cruzadas');
    END IF;

    -- ---------- SALEN VARIAS, EN ORDEN ----------
    SELECT array_agg(id ORDER BY orden) INTO v_ids
      FROM ecommerce.fn_ventanas_de_hoy() WHERE id IN (v_id_a, v_id_b, v_id_pre);

    IF v_ids IS DISTINCT FROM ARRAY[v_id_a, v_id_b] THEN
        v_falta := array_append(v_falta,
            'las de hoy deberían ser las dos campañas en orden y salió ' || coalesce(v_ids::text, 'nada'));
    END IF;

    -- Y EL RESPALDO NO SALE mientras haya campaña en fecha
    IF EXISTS (SELECT 1 FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_pre) THEN
        v_falta := array_append(v_falta, 'la predeterminada sale habiendo campañas en fecha');
    END IF;

    -- El orden se puede cambiar, y cambia lo que ve el cliente
    PERFORM ecommerce.fn_ventana_ordenar(ARRAY[v_id_b, v_id_a]);
    SELECT array_agg(id ORDER BY orden) INTO v_ids
      FROM ecommerce.fn_ventanas_de_hoy() WHERE id IN (v_id_a, v_id_b);
    IF v_ids IS DISTINCT FROM ARRAY[v_id_b, v_id_a] THEN
        v_falta := array_append(v_falta,
            'ordenar no cambió el orden en que salen: ' || coalesce(v_ids::text, 'nada'));
    END IF;

    -- Lo que viaja de cada una
    SELECT presentacion INTO v_texto FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_b;
    IF v_texto IS DISTINCT FROM 'completa' THEN
        v_falta := array_append(v_falta, 'la de pantalla completa no viaja como «completa»');
    END IF;

    SELECT clave INTO v_texto FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_a;
    IF v_texto IS DISTINCT FROM (v_id_a || '-' || to_char(v_hoy, 'YYYYMMDD')) THEN
        v_falta := array_append(v_falta, 'la clave del día no es id-AAAAMMDD: ' || coalesce(v_texto, 'nada'));
    END IF;

    -- ---------- El respaldo, cuando no hay campaña ----------
    PERFORM ecommerce.fn_ventana_activar(v_id_a, false);
    PERFORM ecommerce.fn_ventana_activar(v_id_b, false);

    -- Las de Leonardo pueden estar en fecha: sólo se mira que la mía salga si
    -- no hay ninguna, y que no salga si hay alguna
    IF EXISTS (SELECT 1 FROM ecommerce.fn_ventanas_de_hoy() WHERE id NOT IN (v_id_pre)) THEN
        IF EXISTS (SELECT 1 FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_pre) THEN
            v_falta := array_append(v_falta, 'el respaldo sale aunque hay otras en fecha');
        END IF;
    ELSIF NOT EXISTS (SELECT 1 FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_pre) THEN
        v_falta := array_append(v_falta, 'sin ninguna en fecha, el respaldo tampoco sale');
    END IF;

    -- Apagada: se ve que le tocaba
    SELECT vigencia INTO v_texto
      FROM ecommerce.fn_ventana_listar() WHERE id = v_id_a;
    IF v_texto IS DISTINCT FROM 'apagada' THEN
        v_falta := array_append(v_falta, 'la apagada no dice vigencia=apagada, dice ' || coalesce(v_texto, '?'));
    END IF;
    SELECT toca_hoy INTO v_bool FROM ecommerce.fn_ventana_listar() WHERE id = v_id_a;
    IF NOT v_bool THEN
        v_falta := array_append(v_falta, 'la apagada debería decir toca_hoy=true');
    END IF;
    SELECT sale_hoy INTO v_bool FROM ecommerce.fn_ventana_listar() WHERE id = v_id_a;
    IF v_bool THEN
        v_falta := array_append(v_falta, 'una apagada dice que sale hoy');
    END IF;

    -- Y al volver a encenderla, alternando, vuelve a salir
    IF NOT ecommerce.fn_ventana_activar(v_id_a) THEN
        v_falta := array_append(v_falta, 'activar sin decirle el valor no alternó a encendida');
    END IF;

    -- ---------- Encender una que no saldría nunca se avisa ----------
    -- Se fabrica el caso a mano: por las funciones no se puede llegar a él
    UPDATE ecommerce.ventanas_emergentes
       SET activo = false, predeterminada = false, desde = NULL, hasta = NULL
     WHERE id = v_id_pre;
    BEGIN
        PERFORM ecommerce.fn_ventana_activar(v_id_pre, true);
        v_falta := array_append(v_falta, 'dejó encender una sin fechas que no saldría nunca');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- Nombre repetido, cambiando mayúsculas y espacios ----------
    BEGIN
        PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
            'nombre', '  zz PRUEBA campana IMAGEN  ', 'imagen', v_img,
            'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        v_falta := array_append(v_falta, 'dejó repetir el nombre');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- Papelera ----------
    PERFORM ecommerce.fn_ventana_eliminar(v_id_b);
    IF EXISTS (SELECT 1 FROM ecommerce.fn_ventana_listar() WHERE id = v_id_b) THEN
        v_falta := array_append(v_falta, 'la eliminada sigue en el listado');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ecommerce.fn_ventana_papelera_listar() WHERE id = v_id_b) THEN
        v_falta := array_append(v_falta, 'la eliminada no aparece en la papelera');
    END IF;

    IF ecommerce.fn_ventana_restaurar(ARRAY[v_id_b]) <> 1 THEN
        v_falta := array_append(v_falta, 'restaurar no dijo que volviera una');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ecommerce.fn_ventana_listar() WHERE id = v_id_b) THEN
        v_falta := array_append(v_falta, 'no volvió al listado al restaurarla');
    END IF;

    BEGIN
        PERFORM ecommerce.fn_ventana_restaurar(ARRAY[v_id_b]);
        v_falta := array_append(v_falta, 'dejó restaurar una que no estaba en la papelera');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- LA AUDITORÍA SE ESTÁ ESCRIBIENDO ----------
    -- Es la razón de que la clave se llame `id` y no `ven_id` como en la
    -- oficina: si el disparador no graba, la pantalla de auditoría no tendría
    -- nada que enseñar.
    SELECT count(*) INTO v_int
      FROM auditoria.logs_cambios
     WHERE tabla_nombre = 'ventanas_emergentes' AND registro_id::text = v_id_a::text;
    IF v_int = 0 THEN
        v_falta := array_append(v_falta, 'no se grabó ni un movimiento en auditoria.logs_cambios');
    END IF;

    -- Y el usuario del contexto llega
    PERFORM ecommerce.fn_ventana_activar(v_id_a, false, 99999, 'zzprueba', 'ZZ Prueba', NULL, 'comprobacion', NULL);
    SELECT usuario_login INTO v_texto
      FROM auditoria.logs_cambios
     WHERE tabla_nombre = 'ventanas_emergentes' AND registro_id::text = v_id_a::text
     ORDER BY id DESC LIMIT 1;
    IF v_texto IS DISTINCT FROM 'zzprueba' THEN
        v_falta := array_append(v_falta,
            'la auditoría no recogió el usuario del contexto: puso ' || coalesce(v_texto, 'nada'));
    END IF;

    -- ---------- Vaciar la papelera: sólo que exista ----------
    -- NO SE LLAMA DE VERDAD: borra la papelera ENTERA y ahí puede haber
    -- ventanas de Leonardo.
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'ecommerce' AND p.proname = 'fn_ventana_papelera_vaciar') THEN
        v_falta := array_append(v_falta, 'falta fn_ventana_papelera_vaciar');
    END IF;

    -- ---------- Catálogos ----------
    -- CADA OPCIÓN DEL CATÁLOGO TIENE QUE PASAR EL CHECK: si alguien añade una
    -- al catálogo y se olvida del CHECK, el combo ofrecería algo que no se
    -- guarda.
    FOR v_texto IN SELECT e ->> 'id' FROM jsonb_array_elements(ecommerce.fn_ventana_catalogos() -> 'presentaciones') e LOOP
        BEGIN
            PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
                'nombre', 'ZZ prueba presentacion ' || v_texto, 'imagen', v_img, 'presentacion', v_texto,
                'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        EXCEPTION WHEN others THEN
            v_falta := array_append(v_falta,
                'el catálogo ofrece la presentación «' || v_texto || '» pero no se puede guardar: ' || SQLERRM);
        END;
    END LOOP;

    FOR v_texto IN SELECT e ->> 'id' FROM jsonb_array_elements(ecommerce.fn_ventana_catalogos() -> 'alcances') e LOOP
        BEGIN
            PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
                'nombre', 'ZZ prueba alcance ' || v_texto, 'imagen', v_img, 'alcance', v_texto,
                'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        EXCEPTION WHEN others THEN
            v_falta := array_append(v_falta,
                'el catálogo ofrece el alcance «' || v_texto || '» pero no se puede guardar: ' || SQLERRM);
        END;
    END LOOP;

    FOR v_texto IN SELECT e ->> 'id' FROM jsonb_array_elements(ecommerce.fn_ventana_catalogos() -> 'tipos') e LOOP
        BEGIN
            PERFORM ecommerce.fn_ventana_crear(jsonb_build_object(
                'nombre', 'ZZ prueba tipo ' || v_texto, 'tipo', v_texto,
                'imagen', v_img, 'video', v_vid,
                'desde', v_hoy::text, 'hasta', (v_hoy + 1)::text));
        EXCEPTION WHEN others THEN
            v_falta := array_append(v_falta,
                'el catálogo ofrece el tipo «' || v_texto || '» pero no se puede guardar: ' || SQLERRM);
        END;
    END LOOP;

    -- ---------- Limpieza: SÓLO lo mío ----------
    -- Por el nombre 'ZZ prueba%': Leonardo prueba en paralelo sobre esta misma
    -- base, así que nada de vaciar la tabla.
    DELETE FROM ecommerce.ventanas_emergentes WHERE nombre LIKE 'ZZ prueba%';
    IF EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes WHERE nombre LIKE 'ZZ prueba%') THEN
        v_falta := array_append(v_falta, 'quedaron ventanas de prueba sin borrar');
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: fechas, el fichero que toca por tipo, las validaciones, el nombre repetido, QUE SALEN VARIAS EN ORDEN, el respaldo, apagar y encender, la papelera, LA AUDITORÍA CON SU USUARIO, y los catálogos (2 tipos + 2 presentaciones + 2 alcances)';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
