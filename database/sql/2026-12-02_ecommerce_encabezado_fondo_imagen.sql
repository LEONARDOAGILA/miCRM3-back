-- =============================================================================
-- LA FILA DEL LOGO PUEDE LLEVAR UNA IMAGEN DE FONDO
-- =============================================================================
-- Fecha: 02/12/2026
--
-- QUÉ FALTABA. La fila del logo (la del buscador y el carrito) sólo se podía
-- pintar de un color, `config -> 'encabezado_fondo'`. Leonardo pidió poder
-- ponerle una imagen: «si no pongo el fondo sale el color como está ahora».
--
-- CÓMO. Una columna nueva, `fondo_imagen`, con el NOMBRE del fichero —la
-- dirección la arma el back, como todas—. Es la imagen de ESA fila; la franja
-- de arriba (la del aviso) sigue siendo sólo color.
--
-- POR QUÉ UNA COLUMNA Y NO UNA CLAVE DEL `config`. Por lo mismo que el logo:
-- `editEncabezado` reescribe el `config` ENTERO, así que una imagen metida ahí
-- se perdería en el primer guardado de colores. Va en su columna y se cambia
-- por su propia puerta.
--
-- EL COLOR NO SE VA: queda debajo. Es lo que se ve mientras la imagen carga,
-- por los bordes si no cubre, y a través de un PNG con transparencia. Sin
-- imagen, la tienda queda exactamente como ahora.
--
-- Es idempotente: se puede volver a aplicar.
-- =============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LA COLUMNA
-- ----------------------------------------------------------------------------
ALTER TABLE ecommerce.encabezado
    ADD COLUMN IF NOT EXISTS fondo_imagen varchar(255);

COMMENT ON COLUMN ecommerce.encabezado.fondo_imagen IS
    'Nombre del fichero de la imagen de fondo de la FILA DEL LOGO (va en img/ecommerce). NULL = sólo el color de config->>encabezado_fondo. La dirección la arma el back.';

-- ----------------------------------------------------------------------------
-- 2. PONERLA Y QUITARLA (misma puerta que el logo)
-- ----------------------------------------------------------------------------
-- Devuelve `anterior` para que el controlador borre del disco el fichero que
-- acaba de dejar de usarse: un fondo reemplazado no lo quiere nadie más, al
-- revés que las imágenes de una galería, que se eligen de una biblioteca
-- compartida.
CREATE OR REPLACE FUNCTION ecommerce.fn_encabezado_fondo_imagen(
    p_id             bigint,
    p_archivo        text,
    p_usuario_id     bigint      DEFAULT NULL,
    p_usuario_login  varchar     DEFAULT NULL,
    p_usuario_nombre varchar     DEFAULT NULL,
    p_ip_address     inet        DEFAULT NULL,
    p_user_agent     text        DEFAULT NULL,
    p_request_id     uuid        DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $function$
DECLARE
    v_id       bigint;
    v_anterior text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.encabezado',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_id := COALESCE(p_id, (SELECT id FROM ecommerce.encabezado WHERE principal));

    SELECT fondo_imagen INTO v_anterior FROM ecommerce.encabezado WHERE id = v_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese encabezado no existe' USING ERRCODE = 'P0013';
    END IF;

    -- CADA ENCABEZADO TIENE EL SUYO, igual que el logo: el de Navidad puede
    -- llevar su fondo y el de siempre ninguno.
    UPDATE ecommerce.encabezado
       SET fondo_imagen = nullif(btrim(COALESCE(p_archivo, '')), '')
     WHERE id = v_id;

    RETURN jsonb_build_object(
        'success', true,
        'message', CASE WHEN p_archivo IS NULL
                        THEN 'Imagen de fondo quitada' ELSE 'Imagen de fondo actualizada' END,
        'anterior', v_anterior,
        'data', (ecommerce.fn_encabezado_obtener(v_id) -> 'data'));
END;
$function$;

-- ----------------------------------------------------------------------------
-- 3. QUE SALGA EN LA FICHA DEL CRM
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_encabezado_obtener(p_id bigint DEFAULT NULL::bigint)
RETURNS jsonb
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $function$
    -- Sin id, el predeterminado: es el que se abre al entrar a la pantalla
    SELECT jsonb_build_object('success', true, 'message', 'Encabezado',
        'data', jsonb_build_object(
            'id',      e.id,
            'nombre',  e.nombre,
            'desde',   to_char(e.desde, 'YYYY-MM-DD"T"HH24:MI'),
            'hasta',   to_char(e.hasta, 'YYYY-MM-DD"T"HH24:MI'),
            'activo',  e.activo,
            'principal', e.principal,
            'manda',   e.id = ecommerce.fn_encabezado_vigente_id(),
            'config',  e.config,
            -- El fichero del logo, o NULL para el de la casa. La dirección la
            -- arma el controlador, como con el resto de imágenes del ecommerce
            'logo',    e.logo,
            -- Y el de la imagen de fondo de la fila del logo, igual: nombre
            -- aquí, dirección en el controlador. NULL = sólo el color
            'fondo_imagen', e.fondo_imagen,
            -- TODOS, para poder cambiar de uno a otro sin otra llamada
            'encabezados', ecommerce.fn_encabezados_listar(),
            -- SU MENÚ: cada encabezado lleva el suyo
            'enlaces', ecommerce.fn_encabezado_enlaces_json(e.id),
            'updated_at', to_char(e.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_by', e.updated_by))
      FROM ecommerce.encabezado e
     WHERE e.id = COALESCE(p_id, (SELECT x.id FROM ecommerce.encabezado x WHERE x.principal),
                                 (SELECT min(x.id) FROM ecommerce.encabezado x));
$function$;

-- ----------------------------------------------------------------------------
-- 4. Y QUE VIAJE A LA TIENDA
-- ----------------------------------------------------------------------------
-- Va AL LADO del logo y no dentro de `config`: el config lo escribe quien
-- edita los colores, y esto es un fichero.
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_publicas()
RETURNS jsonb
LANGUAGE sql
STABLE SECURITY DEFINER
AS $function$
    WITH
    -- EL PIE QUE TOQUE HOY, no el único que había: manda el que esté en fecha
    -- y, si no hay campaña, el predeterminado. Lo decide fn_pie_vigente_id.
    cual AS (SELECT ecommerce.fn_pie_vigente_id() AS pie_id),
    pie AS (SELECT p.* FROM ecommerce.pie p, cual WHERE p.id = cual.pie_id),
    -- Una columna del pie, montada una sola vez y usada por las dos franjas
    columnas AS (
        SELECT c.zona, c.orden, c.id,
               jsonb_build_object(
                   'titulo', c.titulo,
                   'ancho',  c.ancho,
                   'imagen', CASE WHEN nullif(btrim(COALESCE(c.imagen, '')), '') IS NOT NULL
                                  THEN jsonb_build_object(
                                      'archivo',       c.imagen,
                                      'alt',           c.imagen_alt,
                                      'enlace',        c.imagen_enlace,
                                      'nueva_pestana', c.imagen_nueva_pestana)
                             END,
                   -- LOS ELEMENTOS, ANIDADOS Y YA FILTRADOS. Lo que no se ve
                   -- no viaja: ni los apagados, ni los que están fuera de sus
                   -- fechas, ni los enlaces a una página oculta.
                   'items', ecommerce.fn_pie_items_publicos(c.id, NULL)) AS grupo
          FROM ecommerce.pie_columnas c, cual
         WHERE c.pie_id = cual.pie_id AND c.activo AND c.deleted_at IS NULL
    )
    SELECT jsonb_build_array(
        jsonb_build_object(
            'clave', 'header', 'tipo', 'header', 'ubicacion', 'arriba', 'orden', 1, 'titulo', 'Header',
            'config', (SELECT config FROM ecommerce.encabezado WHERE id = ecommerce.fn_encabezado_vigente_id()),
            'logo', (SELECT logo FROM ecommerce.encabezado WHERE id = ecommerce.fn_encabezado_vigente_id()),
            -- La imagen de fondo de la fila del logo. Como el logo: viaja el
            -- nombre del fichero y el back le pone la dirección. NULL = la
            -- fila se pinta sólo con su color, que es como ha ido siempre
            'fondo_imagen', (SELECT fondo_imagen FROM ecommerce.encabezado
                              WHERE id = ecommerce.fn_encabezado_vigente_id()),
            'menu', ecommerce.fn_encabezado_menu_publico(ecommerce.fn_encabezado_vigente_id(), NULL),
            'grupos', '[]'::jsonb),
        jsonb_build_object(
            'clave', 'footer', 'tipo', 'footer', 'ubicacion', 'abajo', 'orden', 1, 'titulo', 'Footer',
            'config', jsonb_build_object(
                'titulo_redes',        (SELECT config ->> 'titulo_redes' FROM pie),
                'titulo_redes_estilo', (SELECT COALESCE(config -> 'titulo_redes_estilo', '{}'::jsonb) FROM pie),
                'descripcion',         (SELECT config ->> 'descripcion' FROM pie),
                -- Los derechos: el texto de la configuración y los enlaces de
                -- la derecha, que son elementos
                'barra_inferior', (SELECT COALESCE(config -> 'barra_inferior', '{}'::jsonb) FROM pie),
                'derechos', ecommerce.fn_pie_items_publicos(NULL, (SELECT id FROM pie)),
                -- LOS COLORES Y LA LETRA. En nulo = los de la tienda, que es
                -- lo normal: lo que no se tocó sigue al diseño.
                'colores', (SELECT COALESCE(config -> 'colores', '{}'::jsonb) FROM pie),
                'fuente',  (SELECT config ->> 'fuente' FROM pie),
                'redes', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                               'icono',  r ->> 'icono',
                               'nombre', r ->> 'nombre',
                               'enlace', r ->> 'enlace'))
                      FROM pie p, jsonb_array_elements(COALESCE(p.config -> 'redes', '[]'::jsonb)) r
                     WHERE (r -> 'activo') = 'true'::jsonb), '[]'::jsonb)),
            'menu', '[]'::jsonb,
            'grupos', COALESCE((SELECT jsonb_agg(c.grupo ORDER BY c.orden, c.id)
                                  FROM columnas c WHERE c.zona = 'arriba'), '[]'::jsonb),
            'grupos_abajo', COALESCE((SELECT jsonb_agg(c.grupo ORDER BY c.orden, c.id)
                                        FROM columnas c WHERE c.zona = 'abajo'), '[]'::jsonb))
    );
$function$;

-- ----------------------------------------------------------------------------
-- 5. Y QUE SE COPIE AL CLONAR UN ENCABEZADO
-- ----------------------------------------------------------------------------
-- Un encabezado de campaña se crea copiando otro: si no se copiara el fondo,
-- el de Navidad nacería con los colores del de siempre pero sin su imagen, y
-- eso se lee como un fallo.
--
-- OJO: el fichero queda COMPARTIDO por los dos. Por eso el controlador, al
-- borrar un encabezado, sólo borra del disco lo que no use ningún otro.
DO $copiar$
DECLARE v_src text;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_src
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'ecommerce' AND p.proname = 'fn_encabezados_crear';

    IF v_src IS NULL THEN
        RAISE EXCEPTION 'No existe fn_encabezados_crear';
    END IF;

    -- Idempotente: si ya copia el fondo, no se toca
    IF position('fondo_imagen' in v_src) = 0 THEN
        v_src := replace(v_src,
            'INSERT INTO ecommerce.encabezado (nombre, config, logo, activo, principal)',
            'INSERT INTO ecommerce.encabezado (nombre, config, logo, fondo_imagen, activo, principal)');
        v_src := replace(v_src,
            'SELECT v_nombre, e.config, e.logo, true, false',
            'SELECT v_nombre, e.config, e.logo, e.fondo_imagen, true, false');

        IF position('e.fondo_imagen' in v_src) = 0 THEN
            RAISE EXCEPTION 'fn_encabezados_crear no tiene el INSERT que se esperaba: hay que copiar el fondo a mano';
        END IF;
        EXECUTE v_src;
    END IF;
END
$copiar$;

-- ----------------------------------------------------------------------------
-- LA COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta text[] := '{}';
    v_n     integer;
    v_id    bigint;
    v_res   jsonb;
BEGIN
    SELECT count(*) INTO v_n
      FROM information_schema.columns
     WHERE table_schema = 'ecommerce' AND table_name = 'encabezado'
       AND column_name = 'fondo_imagen';
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'la columna fondo_imagen no quedó');
    END IF;

    IF to_regprocedure('ecommerce.fn_encabezado_fondo_imagen(bigint,text,bigint,character varying,character varying,inet,text,uuid)') IS NULL THEN
        v_falta := array_append(v_falta, 'la función de poner/quitar no quedó');
    END IF;

    -- La ficha del CRM tiene que traer la clave, aunque venga vacía: sin ella
    -- la pantalla no sabe si hay imagen o no
    v_res := ecommerce.fn_encabezado_obtener(NULL) -> 'data';
    IF NOT (v_res ? 'fondo_imagen') THEN
        v_falta := array_append(v_falta, 'fn_encabezado_obtener no devuelve fondo_imagen');
    END IF;

    -- Y la tienda, lo mismo
    v_res := ecommerce.fn_secciones_publicas() -> 0;
    IF (v_res ->> 'clave') IS DISTINCT FROM 'header' THEN
        v_falta := array_append(v_falta, 'la primera sección pública ya no es el header');
    ELSIF NOT (v_res ? 'fondo_imagen') THEN
        v_falta := array_append(v_falta, 'fn_secciones_publicas no manda fondo_imagen');
    END IF;

    -- Que el logo siga viajando: se reescribió la función entera
    IF NOT (v_res ? 'logo') OR NOT (v_res ? 'config') OR NOT (v_res ? 'menu') THEN
        v_falta := array_append(v_falta, 'al header público le falta logo, config o menu');
    END IF;
    IF jsonb_array_length(ecommerce.fn_secciones_publicas()) <> 2 THEN
        v_falta := array_append(v_falta, 'fn_secciones_publicas ya no devuelve header y footer');
    END IF;
    IF (ecommerce.fn_secciones_publicas() -> 1 ->> 'clave') IS DISTINCT FROM 'footer' THEN
        v_falta := array_append(v_falta, 'el pie se perdió por el camino');
    END IF;

    -- El clonado tiene que copiarlo
    SELECT count(*) INTO v_n
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'ecommerce' AND p.proname = 'fn_encabezados_crear'
       AND pg_get_functiondef(p.oid) ILIKE '%fondo_imagen%';
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'fn_encabezados_crear no copia el fondo al clonar');
    END IF;

    -- Poner y quitar, de verdad, sobre el encabezado que mande
    v_id := ecommerce.fn_encabezado_vigente_id();
    IF v_id IS NOT NULL THEN
        IF (SELECT fondo_imagen FROM ecommerce.encabezado WHERE id = v_id) IS NOT NULL THEN
            RAISE NOTICE 'El encabezado % ya tenía fondo: no se toca.', v_id;
        ELSE
            PERFORM ecommerce.fn_encabezado_fondo_imagen(v_id, 'zz-comprobacion.webp');
            IF (SELECT fondo_imagen FROM ecommerce.encabezado WHERE id = v_id)
               IS DISTINCT FROM 'zz-comprobacion.webp' THEN
                v_falta := array_append(v_falta, 'poner la imagen no la guardó');
            END IF;
            -- Y quitarla deja NULL, no la cadena vacía: la tienda mira si hay
            -- o no, y '' sería «hay una que se llama nada»
            PERFORM ecommerce.fn_encabezado_fondo_imagen(v_id, NULL);
            IF (SELECT fondo_imagen FROM ecommerce.encabezado WHERE id = v_id) IS NOT NULL THEN
                v_falta := array_append(v_falta, 'quitarla no dejó NULL');
            END IF;
        END IF;
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION 'La comprobación falló: %', array_to_string(v_falta, ' | ');
    END IF;

    RAISE NOTICE 'La fila del logo ya puede llevar imagen de fondo.';
END
$comprobar$;

COMMIT;
