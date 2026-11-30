-- ============================================================================
-- EL SONIDO DE LAS VENTANAS EMERGENTES DE VÍDEO
-- ============================================================================
-- Leonardo avisó de que el vídeo de la ventana emergente no suena.
--
-- ----------------------------------------------------------------------------
-- POR QUÉ NO SONABA, Y POR QUÉ ESTO NO SE ARREGLA QUITANDO EL «muted»
-- ----------------------------------------------------------------------------
-- NINGÚN NAVEGADOR DEJA QUE UN VÍDEO CON SONIDO EMPIECE SOLO. No es una
-- decisión de la tienda: es una regla de Chrome, Firefox y Safari desde 2018.
-- Si se le quita el `muted`, `play()` devuelve un error, la tienda entiende que
-- el vídeo no arrancó y pasa a la siguiente ventana: el anuncio DESAPARECERÍA
-- en vez de sonar.
--
-- El sonido sólo se puede encender DESPUÉS de que el visitante toque algo. Así
-- que el vídeo sigue empezando mudo y la tienda le pone un BOTÓN DE ALTAVOZ:
-- un clic y suena, que es lo que hacen Instagram, Facebook y YouTube.
--
-- ----------------------------------------------------------------------------
-- LO QUE SE GUARDA AQUÍ
-- ----------------------------------------------------------------------------
-- `sonido`: si este vídeo TIENE sonido. No enciende nada —eso lo decide el
-- visitante—, sólo dice si se le enseña el botón del altavoz. Un vídeo sin
-- pista de audio con un botón de altavoz es una promesa que no se cumple: se
-- pulsa y no pasa nada.
--
-- VIENE EN `true` POR OMISIÓN, y es deliberado: casi todo anuncio lleva voz o
-- música, y el caso raro —el vídeo mudo— se corrige con una palanca en la
-- ficha. Al revés, el que se olvidara de marcarla se quedaría otra vez sin
-- sonido y sin saber por qué.
--
-- SÓLO CUENTA EN LOS VÍDEOS, igual que `repetir`: en una ventana de imagen se
-- guarda y no se mira. No se fuerza a `false` desde la base por la misma razón
-- que `repetir` tampoco: quien cambia una ventana de imagen a vídeo manda el
-- valor que toca en ese mismo guardado.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_ventanas_con_sonido.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LA COLUMNA
-- ----------------------------------------------------------------------------
ALTER TABLE ecommerce.ventanas_emergentes
    ADD COLUMN IF NOT EXISTS sonido boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN ecommerce.ventanas_emergentes.sonido IS
    'Si el vídeo TIENE sonido: sólo decide si la tienda enseña el botón del altavoz. El vídeo siempre empieza mudo (ningún navegador deja otra cosa) y lo enciende el visitante.';


-- ----------------------------------------------------------------------------
-- 2. VALIDACIONES
-- ----------------------------------------------------------------------------
-- La misma de antes con `sonido` añadido. Se repite entera porque
-- CREATE OR REPLACE no sabe de parches.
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
    PERFORM ecommerce.fn_pagina_web_validar_booleano(p_json -> 'sonido', 'sonido');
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
        -- TRUE POR OMISIÓN: casi todo anuncio lleva voz o música, y el vídeo
        -- mudo se corrige con la palanca de la ficha. Al revés, quien no la
        -- marcara se quedaría otra vez sin sonido sin saber por qué.
        'sonido',         coalesce((p_json ->> 'sonido')::boolean, true),
        'segundos',       v_segundos,
        'predeterminada', v_predeterminada,
        'desde',          v_desde,
        'hasta',          v_hasta,
        'activo',         v_activo
    );
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 3. CREAR Y MODIFICAR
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
            repetir, sonido, segundos, predeterminada, desde, hasta, activo, orden)
    VALUES (v_datos ->> 'nombre',
            v_datos ->> 'tipo',
            v_datos ->> 'imagen',
            v_datos ->> 'video',
            v_datos ->> 'presentacion',
            v_datos ->> 'alcance',
            v_datos ->> 'enlace',
            (v_datos ->> 'enlace_nueva')::boolean,
            (v_datos ->> 'repetir')::boolean,
            (v_datos ->> 'sonido')::boolean,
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
           sonido         = (v_datos ->> 'sonido')::boolean,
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


-- ----------------------------------------------------------------------------
-- 4. LO QUE VIAJA A LA TIENDA Y A LA LISTA
-- ----------------------------------------------------------------------------
-- Las dos devuelven TABLE y cambia su forma, así que van con DROP: un
-- CREATE OR REPLACE no puede cambiar el tipo de retorno.
--
-- `fn_ventana_listar` SE BORRA PRIMERO aunque la que cambia de forma sea la
-- otra: lee de `fn_ventanas_de_hoy`, y así no queda un momento en el que mire a
-- una función que ya no está.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS ecommerce.fn_ventana_listar();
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
    sonido       boolean,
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
           -- Sólo cuenta en los vídeos: en una imagen no hay nada que sonar
           e.sonido AND e.tipo = 'video',
           e.segundos::integer,
           e.orden,
           e.id || '-' || to_char((now() AT TIME ZONE 'America/Guayaquil')::date, 'YYYYMMDD')
      FROM elegidas e
     ORDER BY e.orden, e.id;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_ventanas_de_hoy() IS
    'Las ventanas emergentes que salen hoy, EN ORDEN. Las que están en fecha; si no hay ninguna, las predeterminadas.';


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
    sonido         boolean,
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
           v.sonido,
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


-- ----------------------------------------------------------------------------
-- COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_hoy   date := (now() AT TIME ZONE 'America/Guayaquil')::date;
    v_img   text := 'zzprueba0000000000000000000000000000.webp';
    v_vid   text := 'zzprueba0000000000000000000000000000.mp4';
    v_id_v  bigint;
    v_id_m  bigint;
    v_id_i  bigint;
    v_bool  boolean;
BEGIN
    -- La columna existe y es obligatoria
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema = 'ecommerce' AND table_name = 'ventanas_emergentes'
                      AND column_name = 'sonido' AND is_nullable = 'NO') THEN
        v_falta := array_append(v_falta, 'falta la columna sonido, o admite nulos');
    END IF;

    -- ---------- Un vídeo SIN decir nada: con sonido ----------
    v_id_v := ecommerce.fn_ventana_crear(jsonb_build_object(
        'nombre', 'ZZ sonido video por omision', 'tipo', 'video', 'video', v_vid,
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));

    SELECT sonido INTO v_bool FROM ecommerce.fn_ventana_listar() WHERE id = v_id_v;
    IF v_bool IS NOT TRUE THEN
        v_falta := array_append(v_falta,
            'un vídeo sin decir nada tendría que venir CON sonido, y vino ' || coalesce(v_bool::text, 'nulo'));
    END IF;

    SELECT sonido INTO v_bool FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_v;
    IF v_bool IS NOT TRUE THEN
        v_falta := array_append(v_falta, 'a la tienda no le llega que el vídeo tiene sonido');
    END IF;

    -- ---------- Un vídeo mudo a propósito ----------
    v_id_m := ecommerce.fn_ventana_crear(jsonb_build_object(
        'nombre', 'ZZ sonido video mudo', 'tipo', 'video', 'video', v_vid, 'sonido', false,
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));

    SELECT sonido INTO v_bool FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_m;
    IF v_bool IS NOT FALSE THEN
        v_falta := array_append(v_falta, 'el vídeo marcado como mudo llega con sonido');
    END IF;

    -- Y se puede cambiar de opinión
    PERFORM ecommerce.fn_ventana_modificar(v_id_m, jsonb_build_object(
        'nombre', 'ZZ sonido video mudo', 'tipo', 'video', 'video', v_vid, 'sonido', true,
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));
    SELECT sonido INTO v_bool FROM ecommerce.fn_ventana_listar() WHERE id = v_id_m;
    IF v_bool IS NOT TRUE THEN
        v_falta := array_append(v_falta, 'modificar no guardó el sonido');
    END IF;

    -- ---------- UNA IMAGEN NUNCA LLEVA SONIDO a la tienda ----------
    -- Aunque se guarde en true: en una imagen no hay nada que sonar, y un botón
    -- de altavoz encima de una foto es una promesa que no se cumple.
    v_id_i := ecommerce.fn_ventana_crear(jsonb_build_object(
        'nombre', 'ZZ sonido imagen', 'imagen', v_img, 'sonido', true,
        'desde', (v_hoy - 1)::text, 'hasta', (v_hoy + 1)::text));

    SELECT sonido INTO v_bool FROM ecommerce.fn_ventanas_de_hoy() WHERE id = v_id_i;
    IF v_bool IS NOT FALSE THEN
        v_falta := array_append(v_falta, 'a una imagen le llega sonido=true a la tienda');
    END IF;

    -- ---------- Y lo de antes sigue entero ----------
    IF NOT EXISTS (SELECT 1 FROM ecommerce.fn_ventana_listar()
                    WHERE id = v_id_v AND vigencia = 'hoy' AND sale_hoy) THEN
        v_falta := array_append(v_falta, 'el listado perdió la vigencia o el sale_hoy');
    END IF;

    IF (SELECT count(*) FROM ecommerce.fn_ventanas_de_hoy()
         WHERE id IN (v_id_v, v_id_m, v_id_i)) <> 3 THEN
        v_falta := array_append(v_falta, 'las tres de prueba no salen hoy');
    END IF;

    -- ---------- Limpieza: SÓLO lo mío ----------
    DELETE FROM ecommerce.ventanas_emergentes WHERE nombre LIKE 'ZZ sonido%';
    IF EXISTS (SELECT 1 FROM ecommerce.ventanas_emergentes WHERE nombre LIKE 'ZZ sonido%') THEN
        v_falta := array_append(v_falta, 'quedaron ventanas de prueba sin borrar');
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: la columna, que un vídeo viene CON sonido por omisión, que el mudo se respeta, que se puede cambiar, que a una IMAGEN nunca le llega sonido, y que el listado no perdió nada';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
