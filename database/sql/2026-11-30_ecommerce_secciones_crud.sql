-- ============================================================================
-- ECOMMERCE · LAS SECCIONES DEL MOTOR DE PLANTILLAS, DESDE LA PANTALLA
-- ============================================================================
-- ETAPA 3 (primera mitad): lo que la pantalla del CRM necesita para
-- administrar `ecommerce.secciones`.
--
-- LO QUE CAMBIA DE RAÍZ FRENTE A `inicio_secciones`: una sección SE CREA y SE
-- BORRA. Antes existía porque la tienda sabía pintarla y nacía con el cuerpo;
-- ahora un cuerpo arranca VACÍO y cada sección se añade eligiendo su plantilla
-- del catálogo. De ahí que aquí aparezcan `crear`, `eliminar`, `restaurar` y
-- una papelera de secciones, que antes no tenían sentido.
--
-- NADIE VALIDA CAMPO A CAMPO. `fn_secciones_valores_validar` recorre
-- `plantilla_campos` y aplica a cada valor el validador que le toca por su
-- `tipo`. Añadir un ajuste a una plantilla —o una plantilla entera— no toca
-- este fichero: es una fila más en el catálogo.
--
-- SE GUARDA SÓLO LO CAMBIADO. Un valor vacío no se guarda: lo que falta lo
-- pone el `defecto` de la plantilla vía `ecommerce.fn_campo_valor`. Por eso
-- `valores` suele tener dos o tres claves y no las veinte del catálogo.
--
-- CÓMO SE APLICA
--     psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_secciones_crud.sql
--
-- Se puede volver a aplicar: todo es CREATE OR REPLACE y la comprobación del
-- final crea y borra sus propias filas.
--
-- PARA PROBAR SIN DEJAR RASTRO: cambiar el COMMIT del final por ROLLBACK.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 0. LOS LARGOS QUE LA TIENDA ESPERA
-- ----------------------------------------------------------------------------
-- La semilla de la etapa 1 puso 150 y 250 caracteres al título y al subtítulo,
-- que es lo que caben en un jsonb. Pero el largo de verdad no es el del hueco:
-- es el que la tienda sabe pintar sin que el rótulo se le desarme, y eso eran
-- las columnas `varchar(80)` de la tabla vieja. Se corrige aquí, antes de que
-- la pantalla nueva deje escribir más.
-- ----------------------------------------------------------------------------
UPDATE ecommerce.plantilla_campos SET largo_maximo = 80
 WHERE clave IN ('titulo', 'subtitulo') AND tipo = 'texto' AND largo_maximo <> 80;

UPDATE ecommerce.plantilla_campos SET largo_maximo = 120
 WHERE clave = 'imagen_alt' AND tipo = 'texto' AND largo_maximo <> 120;


-- ----------------------------------------------------------------------------
-- 1. LOS VALORES DE UNA SECCIÓN, VALIDADOS CONTRA SU PLANTILLA
-- ----------------------------------------------------------------------------
-- Entra lo que mandó la pantalla y sale lo que se guarda: cada valor pasado
-- por el validador de su tipo, lo vacío fuera y lo que no está en el catálogo
-- rechazado por su nombre.
--
-- `p_plantilla_id` es la plantilla de la SECCIÓN para `valores` y la de la
-- TARJETA para `valores_tarjeta`: son dos plantillas distintas y cada una
-- valida lo suyo.
--
-- UNA CLAVE QUE NO ESTÁ EN EL CATÁLOGO ES UN ERROR, no algo que se ignora en
-- silencio: si la pantalla manda `rotulo_tamanio` por un dedazo, hay que
-- enterarse, no guardar un ajuste que nadie va a leer nunca.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_valores_validar(
    p_plantilla_id bigint,
    p_valores      jsonb
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_campo  record;
    v_clave  text;
    v_bruto  text;
    v_salida jsonb := '{}'::jsonb;
    v_texto  text;
    v_int    integer;
BEGIN
    IF p_valores IS NULL OR jsonb_typeof(p_valores) <> 'object' THEN
        RETURN '{}'::jsonb;
    END IF;

    FOR v_clave IN SELECT k FROM jsonb_object_keys(p_valores) AS k LOOP
        IF NOT EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                        WHERE c.plantilla_id = p_plantilla_id
                          AND c.contenido_id IS NULL
                          AND c.clave = v_clave) THEN
            RAISE EXCEPTION 'Esta sección no tiene ningún ajuste llamado «%»', v_clave
                  USING ERRCODE = 'P0015';
        END IF;
    END LOOP;

    FOR v_campo IN
        SELECT c.* FROM ecommerce.plantilla_campos c
         WHERE c.plantilla_id = p_plantilla_id AND c.contenido_id IS NULL
         ORDER BY c.orden, c.id
    LOOP
        CONTINUE WHEN NOT (p_valores ? v_campo.clave);

        v_bruto := nullif(btrim(COALESCE(p_valores ->> v_campo.clave, '')), '');

        -- Vacío = «usa el de la plantilla», así que no se guarda. El booleano
        -- es la excepción: un `false` es una decisión, no una ausencia.
        CONTINUE WHEN v_bruto IS NULL AND v_campo.tipo <> 'booleano';

        CASE v_campo.tipo

            WHEN 'texto' THEN
                v_texto := ecommerce.fn_validar_texto(v_bruto, v_campo.etiqueta,
                               COALESCE(v_campo.largo_maximo, 250), v_campo.obligatorio);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'color' THEN
                v_texto := ecommerce.fn_validar_color(v_bruto, v_campo.etiqueta);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'entero' THEN
                v_int := ecommerce.fn_validar_entero(v_bruto, v_campo.etiqueta,
                             v_campo.minimo, v_campo.maximo);
                IF v_int IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_int);
                END IF;

            -- Llega como booleano de json o como el texto 'true'/'false': los
            -- dos valen, y cualquier otra cosa es un error con nombre y
            -- apellido en vez de un `false` silencioso.
            WHEN 'booleano' THEN
                IF jsonb_typeof(p_valores -> v_campo.clave) = 'boolean' THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                    (p_valores -> v_campo.clave)::boolean);
                ELSIF lower(COALESCE(v_bruto, '')) IN ('true', 'false') THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                    lower(v_bruto) = 'true');
                ELSIF v_bruto IS NOT NULL THEN
                    RAISE EXCEPTION '%: «%» no es un sí ni un no', v_campo.etiqueta, v_bruto
                          USING ERRCODE = 'P0015';
                END IF;

            -- Una opción sólo puede ser una de las de la plantilla. La letra
            -- es lo mismo pero su lista vive en la tienda (cada una con su
            -- CSS), así que aquí se admite cualquier nombre corto.
            WHEN 'opcion', 'fuente' THEN
                IF v_campo.opciones IS NOT NULL AND array_length(v_campo.opciones, 1) > 0 THEN
                    v_texto := ecommerce.fn_validar_opcion(v_bruto, v_campo.opciones, v_campo.etiqueta);
                ELSE
                    v_texto := lower(ecommerce.fn_validar_texto(v_bruto, v_campo.etiqueta, 40, false));
                END IF;
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'enlace' THEN
                v_texto := ecommerce.fn_validar_enlace(v_bruto, v_campo.etiqueta, v_campo.obligatorio);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'imagen' THEN
                v_texto := ecommerce.fn_validar_fichero_imagen(v_bruto, v_campo.etiqueta, v_campo.obligatorio);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            -- Se guarda el texto tal como lo manda el navegador
            -- ('AAAA-MM-DDTHH:MM'): la conversión comprueba que sea una fecha
            -- de verdad y se tira, porque quien la lee es la tienda.
            WHEN 'fecha_hora' THEN
                BEGIN
                    PERFORM v_bruto::timestamptz;
                EXCEPTION WHEN OTHERS THEN
                    RAISE EXCEPTION '%: «%» no es una fecha', v_campo.etiqueta, v_bruto
                          USING ERRCODE = 'P0015';
                END;
                v_salida := v_salida || jsonb_build_object(v_campo.clave, v_bruto);

            -- Los de la etapa 5 (el texto con formato, los íconos de una
            -- cinta): viajan enteros y los valida quien los sepa leer.
            WHEN 'texto_formato', 'iconos', 'galeria', 'grupo' THEN
                v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                p_valores -> v_campo.clave);

            ELSE
                RAISE EXCEPTION 'El catálogo tiene un ajuste de tipo «%» que nadie sabe validar (%)',
                      v_campo.tipo, v_campo.clave USING ERRCODE = 'P0015';
        END CASE;
    END LOOP;

    -- UNA REGLA QUE NO ES DE UN CAMPO SINO DE DOS: abrir en otra pestaña sólo
    -- tiene sentido si el enlace sale del sitio. Es la misma que aplicaba la
    -- tabla vieja al guardar; si no estuviera, una sección con el enlace
    -- quitado se quedaría con el «abrir aparte» encendido y sin enlace.
    IF v_salida ? 'imagen_nueva_pestana' THEN
        v_salida := v_salida || jsonb_build_object('imagen_nueva_pestana',
            ecommerce.fn_nueva_pestana(v_salida ->> 'imagen_enlace',
                                       (v_salida -> 'imagen_nueva_pestana')::boolean));
    END IF;

    RETURN v_salida;
END;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_secciones_valores_validar(bigint, jsonb) IS
    'Los valores que manda la pantalla, pasados por el validador que le toca a cada uno según su tipo en plantilla_campos. Lo vacío no vuelve: lo pone el defecto de la plantilla.';


-- ----------------------------------------------------------------------------
-- 2. LO QUE FALTA PARA PODER ENSEÑARSE
-- ----------------------------------------------------------------------------
-- Un campo obligatorio sin valor y sin defecto. Sólo estorba para hacer la
-- sección VISIBLE: oculta es un borrador y se puede dejar a medias.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_falta(
    p_plantilla_id bigint,
    p_valores      jsonb
) RETURNS text
LANGUAGE sql
STABLE
AS $fn$
    SELECT c.etiqueta
      FROM ecommerce.plantilla_campos c
     WHERE c.plantilla_id = p_plantilla_id
       AND c.contenido_id IS NULL
       AND c.obligatorio
       AND nullif(btrim(COALESCE(c.defecto, '')), '') IS NULL
       AND nullif(btrim(COALESCE(p_valores ->> c.clave, '')), '') IS NULL
     ORDER BY c.orden, c.id
     LIMIT 1;
$fn$;


-- ----------------------------------------------------------------------------
-- 3. UNA SECCIÓN ENTERA, PARA EL EDITOR
-- ----------------------------------------------------------------------------
-- La sección con sus valores y SU PLANTILLA al lado: la pantalla dibuja los
-- campos a partir de la plantilla, así que los dos viajan juntos y en un solo
-- viaje.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_json(p_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
        'seccion', jsonb_build_object(
            'id', s.id,
            'cuerpo_id', s.cuerpo_id,
            'cuerpo', c.nombre,
            'plantilla_id', s.plantilla_id,
            'nombre', s.nombre,
            'orden', s.orden,
            'visible', s.visible,
            'vigente', ecommerce.fn_vigente(s.desde, s.hasta),
            'galeria_id', s.galeria_id,
            'galeria_clave', g.clave,
            'grupo_id', s.grupo_id,
            'grupo', gp.nombre,
            'valores', s.valores,
            'valores_tarjeta', s.valores_tarjeta,
            'desde', s.desde,
            'hasta', s.hasta,
            'created_at', s.created_at, 'created_by', s.created_by,
            'updated_at', s.updated_at, 'updated_by', s.updated_by,
            'deleted_at', s.deleted_at, 'deleted_by', s.deleted_by),
        'plantilla', ecommerce.fn_plantilla_json(s.plantilla_id))
      FROM ecommerce.secciones s
      JOIN ecommerce.cuerpos c ON c.id = s.cuerpo_id
      LEFT JOIN ecommerce.galerias g ON g.id = s.galeria_id
      LEFT JOIN ecommerce.grupos_productos gp ON gp.id = s.grupo_id
     WHERE s.id = p_id;
$fn$;


-- ----------------------------------------------------------------------------
-- 4. LAS SECCIONES DE UN CUERPO (el árbol de la pantalla)
-- ----------------------------------------------------------------------------
-- Sin los `valores`: la lista sólo pinta el nombre, el interruptor y de qué
-- está hecha cada una. Los valores se piden al elegir una.
--
-- `cuantas` dice lo que hay dentro de la fuente de cada sección —imágenes de
-- su galería, productos de su grupo— para que la lista avise de las vacías,
-- que son justo las que la tienda se salta.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_listar(p_cuerpo_id bigint DEFAULT NULL::bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'inventarios'
AS $fn$
    WITH elegido AS (
        SELECT c.* FROM ecommerce.cuerpos c
         WHERE c.id = COALESCE(p_cuerpo_id, ecommerce.fn_cuerpo_principal_id())
           AND c.deleted_at IS NULL
    )
    SELECT jsonb_build_object('success', true,
        'message', 'Secciones de la página',
        'data', jsonb_build_object(
            'cuerpo', (SELECT jsonb_build_object('id', e.id, 'nombre', e.nombre, 'ruta', e.ruta,
                                   'principal', e.principal, 'activo', e.activo, 'fijo', e.fijo,
                                   'categoria_id', e.categoria_id, 'marca_id', e.marca_id,
                                   'catalogo', e.catalogo)
                         FROM elegido e),
            'secciones', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                           'id', s.id,
                           'cuerpo_id', s.cuerpo_id,
                           'plantilla_id', s.plantilla_id,
                           'codigo', pl.codigo,
                           'plantilla', pl.nombre,
                           'icono', pl.icono,
                           'fuente', pl.fuente,
                           'con_tarjeta', pl.tarjeta_id IS NOT NULL,
                           'nombre', s.nombre,
                           -- CÓMO SE LLAMA EN LA TIENDA y cuánto aire deja:
                           -- resueltos ya con el defecto de su plantilla. Los
                           -- lee el árbol —para enseñar lo que lee el cliente—
                           -- y el modelado, que dibuja la página a escala y
                           -- necesita el alto de cada una sin pedirlas todas.
                           'titulo', ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'titulo'),
                           'alto', ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'alto'),
                           'orden', s.orden,
                           'visible', s.visible,
                           'vigente', ecommerce.fn_vigente(s.desde, s.hasta),
                           'desde', s.desde,
                           'hasta', s.hasta,
                           'galeria_id', s.galeria_id,
                           'galeria_clave', g.clave,
                           'grupo_id', s.grupo_id,
                           'grupo', gp.nombre,
                           -- Lo que hay dentro de su fuente; null = su fuente
                           -- no es una lista que se pueda contar (el catálogo,
                           -- las categorías de la tienda).
                           'cuantas', CASE pl.fuente
                               WHEN 'galeria' THEN (SELECT count(*) FROM ecommerce.galerias_imagenes i
                                                     WHERE i.galeria_id = s.galeria_id)
                               WHEN 'grupo'   THEN (SELECT count(*) FROM ecommerce.grupos_productos_items it
                                                     JOIN inventarios.productos p ON p.id = it.producto_id
                                                    WHERE it.grupo_id = s.grupo_id AND p.deleted_at IS NULL)
                               ELSE NULL END)
                       ORDER BY s.orden, s.id)
                  FROM elegido e
                  JOIN ecommerce.secciones s ON s.cuerpo_id = e.id AND s.deleted_at IS NULL
                  JOIN ecommerce.plantillas pl ON pl.id = s.plantilla_id
                  LEFT JOIN ecommerce.galerias g ON g.id = s.galeria_id
                  LEFT JOIN ecommerce.grupos_productos gp ON gp.id = s.grupo_id), '[]'::jsonb),
            'plantillas', ecommerce.fn_plantillas_catalogo()))
     WHERE EXISTS (SELECT 1 FROM elegido);
$fn$;

COMMENT ON FUNCTION ecommerce.fn_secciones_listar(bigint) IS
    'El árbol de una página: sus secciones en orden, con de qué está hecha cada una, y el catálogo de plantillas para el botón de añadir.';


-- ----------------------------------------------------------------------------
-- 5. LOS GRUPOS DE PRODUCTOS QUE SE PUEDEN AÑADIR A ESTE CUERPO
-- ----------------------------------------------------------------------------
-- Una sección de productos es un grupo de «Grupos de productos» puesto en una
-- página. El mismo grupo puede salir en varias páginas pero no dos veces en la
-- misma, así que aquí sólo salen los que todavía no están en ésta.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_grupos_disponibles(p_cuerpo_id bigint DEFAULT NULL::bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'inventarios'
AS $fn$
    SELECT jsonb_build_object('success', true,
        'message', 'Grupos de productos que se pueden añadir',
        'data', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', s.id,
                       'nombre', s.nombre,
                       'cuantos', (SELECT count(*)
                                     FROM ecommerce.grupos_productos_items it
                                     JOIN inventarios.productos p ON p.id = it.producto_id
                                    WHERE it.grupo_id = s.id AND p.deleted_at IS NULL),
                       'en_paginas', (SELECT count(*) FROM ecommerce.secciones i
                                       WHERE i.grupo_id = s.id AND i.deleted_at IS NULL))
                   ORDER BY s.orden, s.id)
              FROM ecommerce.grupos_productos s
             WHERE s.deleted_at IS NULL
               AND NOT EXISTS (
                   SELECT 1 FROM ecommerce.secciones i
                    WHERE i.grupo_id = s.id
                      AND i.deleted_at IS NULL
                      AND i.cuerpo_id = COALESCE(p_cuerpo_id, ecommerce.fn_cuerpo_principal_id()))
            ), '[]'::jsonb));
$fn$;


-- ----------------------------------------------------------------------------
-- 5 bis. LA CASILLA DEL CATÁLOGO Y EL ÁRBOL, DE ACUERDO
-- ----------------------------------------------------------------------------
-- EL CATÁLOGO SE PUEDE DECIR DESDE DOS SITIOS: la casilla de la ficha de la
-- página y «+ Añadir sección → Catálogo» en el árbol. Eran dos sitios que no
-- se hablaban: añadir la sección desde el árbol no marcaba la casilla, y
-- entonces el siguiente guardado de la ficha —que manda la casilla apagada—
-- apagaba la sección sin que nadie lo pidiera.
--
-- LA VERDAD ES LA SECCIÓN, y la casilla la refleja: lo que pinta la tienda es
-- la sección, así que la columna se pone al día cada vez que esa sección nace,
-- se enciende, se apaga o se va.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpo_catalogo_al_dia(p_cuerpo_id bigint)
RETURNS void
LANGUAGE sql
AS $fn$
    UPDATE ecommerce.cuerpos c
       SET catalogo = EXISTS (SELECT 1
                                FROM ecommerce.secciones s
                                JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
                               WHERE s.cuerpo_id = c.id AND s.deleted_at IS NULL
                                 AND s.visible AND p.codigo = 'catalogo')
     WHERE c.id = p_cuerpo_id
       AND c.catalogo IS DISTINCT FROM EXISTS (SELECT 1
                                FROM ecommerce.secciones s
                                JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
                               WHERE s.cuerpo_id = c.id AND s.deleted_at IS NULL
                                 AND s.visible AND p.codigo = 'catalogo');
$fn$;

COMMENT ON FUNCTION ecommerce.fn_cuerpo_catalogo_al_dia(bigint) IS
    'Pone la casilla «catalogo» del cuerpo al día con lo que de verdad hay: si tiene o no una sección de catálogo encendida.';


-- ----------------------------------------------------------------------------
-- 6. CREAR UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- Se elige una plantilla del catálogo y la sección nace al final de la página.
-- Lo que hace falta además de la plantilla lo dice `plantillas.fuente`:
--
--     galeria  →  se le crea SU PROPIA galería vacía (un banner nuevo)
--     grupo    →  hay que decir qué grupo de productos, y no puede repetirse
--     resto    →  nada: lo que enseña sale de la tienda
--
-- NACE OCULTA. Una sección recién creada está vacía —sin imágenes, sin
-- productos elegidos—, y la tienda se salta las vacías: encendida parecería
-- estar en la página sin estarlo. Se enciende cuando tenga algo que enseñar.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_crear(
    p_cuerpo_id      bigint,
    p_plantilla_id   bigint,
    p_datos          jsonb   DEFAULT '{}'::jsonb,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'inventarios', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo    bigint := COALESCE(p_cuerpo_id, ecommerce.fn_cuerpo_principal_id());
    v_pagina    text;
    v_plantilla record;
    v_nombre    text;
    v_galeria   bigint := NULL;
    v_grupo     bigint := NULL;
    v_grupo_nom text;
    v_orden     integer;
    v_id        bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT nombre INTO v_pagina FROM ecommerce.cuerpos
     WHERE id = v_cuerpo AND deleted_at IS NULL;
    IF v_pagina IS NULL THEN
        RAISE EXCEPTION 'Esa página no existe' USING ERRCODE = 'P0013';
    END IF;

    SELECT * INTO v_plantilla FROM ecommerce.plantillas WHERE id = p_plantilla_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese tipo de sección no existe' USING ERRCODE = 'P0013';
    END IF;
    IF v_plantilla.alcance <> 'seccion' THEN
        RAISE EXCEPTION '«%» no es un tipo de sección: es el estilo de una tarjeta',
              v_plantilla.nombre USING ERRCODE = 'P0015';
    END IF;
    IF NOT v_plantilla.activo THEN
        RAISE EXCEPTION 'El tipo de sección «%» está apagado', v_plantilla.nombre
              USING ERRCODE = 'P0015';
    END IF;

    -- Sin nombre, el del tipo: «Banner», «Marcas». Se renombra después.
    v_nombre := COALESCE(
        ecommerce.fn_validar_texto(p_datos ->> 'nombre', 'El nombre de la sección', 100, false),
        v_plantilla.nombre);

    IF v_plantilla.fuente = 'grupo' THEN
        v_grupo := nullif(btrim(COALESCE(p_datos ->> 'grupo_id', '')), '')::bigint;
        IF v_grupo IS NULL THEN
            RAISE EXCEPTION 'Hace falta decir qué grupo de productos enseña esta sección'
                  USING ERRCODE = 'P0001';
        END IF;

        SELECT nombre INTO v_grupo_nom FROM ecommerce.grupos_productos
         WHERE id = v_grupo AND deleted_at IS NULL;
        IF v_grupo_nom IS NULL THEN
            RAISE EXCEPTION 'Ese grupo de productos no existe o está en la papelera'
                  USING ERRCODE = 'P0013';
        END IF;

        IF EXISTS (SELECT 1 FROM ecommerce.secciones
                    WHERE cuerpo_id = v_cuerpo AND grupo_id = v_grupo AND deleted_at IS NULL) THEN
            RAISE EXCEPTION '«%» ya está en «%»', v_grupo_nom, v_pagina USING ERRCODE = 'P0015';
        END IF;

        -- El nombre del grupo manda sobre el del tipo: en la lista se busca
        -- «Lo más vendido», no «Productos».
        IF p_datos ->> 'nombre' IS NULL THEN
            v_nombre := v_grupo_nom;
        END IF;

    ELSIF v_plantilla.fuente = 'galeria' THEN
        -- El id se pide antes para meterlo en la clave: así la galería de un
        -- banner se reconoce de un vistazo y nunca choca con otra.
        v_galeria := nextval('ecommerce.galerias_id_seq');
        INSERT INTO ecommerce.galerias (id, clave, nombre, descripcion, tipo, maximo)
        VALUES (v_galeria, 'inicio_banner_' || v_galeria, left(v_nombre, 80),
                'Imágenes de un banner de la tienda (rota; cada imagen con su vigencia).',
                'banner', 10);
    END IF;

    -- El orden es DENTRO de la página: cada una tiene su primera y su última.
    SELECT COALESCE(max(orden), 0) + 1 INTO v_orden
      FROM ecommerce.secciones WHERE cuerpo_id = v_cuerpo AND deleted_at IS NULL;

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible,
                                     galeria_id, grupo_id, valores, valores_tarjeta)
    VALUES (v_cuerpo, p_plantilla_id, v_nombre, v_orden, false,
            v_galeria, v_grupo,
            ecommerce.fn_secciones_valores_validar(p_plantilla_id, p_datos -> 'valores'),
            CASE WHEN v_plantilla.tarjeta_id IS NULL THEN '{}'::jsonb
                 ELSE ecommerce.fn_secciones_valores_validar(v_plantilla.tarjeta_id,
                          p_datos -> 'valores_tarjeta') END)
    RETURNING id INTO v_id;


    -- La casilla del catálogo de la página, al día con lo que de verdad hay
    PERFORM ecommerce.fn_cuerpo_catalogo_al_dia(v_cuerpo);
    RETURN jsonb_build_object('success', true,
        'message', format('«%s» añadida a «%s». Nace oculta: enciéndala cuando tenga qué enseñar',
                          v_nombre, v_pagina),
        'data', jsonb_build_object('id', v_id) || (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7. GUARDAR UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- Nombre, interruptor, vigencia y los valores de los dos lados (la sección y
-- su tarjeta). NI LA GALERÍA NI EL GRUPO SE CAMBIAN AQUÍ: se eligen al crear
-- la sección y son lo que esa sección es. Para enseñar otro grupo se añade
-- otra sección y se quita ésta.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_guardar(
    p_id             bigint,
    p_datos          jsonb,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo    bigint;
    v_plantilla bigint;
    v_tarjeta   bigint;
    v_nombre    text;
    v_visible   boolean;
    v_desde     timestamptz;
    v_hasta     timestamptz;
    v_valores   jsonb;
    v_valores_t jsonb;
    v_falta     text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    -- Campo a campo y no `SELECT * INTO` sobre un registro: sin fila, un
    -- registro sin asignar revienta con 55000 al mirarlo.
    SELECT s.cuerpo_id, s.plantilla_id, pl.tarjeta_id
      INTO v_cuerpo, v_plantilla, v_tarjeta
      FROM ecommerce.secciones s
      JOIN ecommerce.plantillas pl ON pl.id = s.plantilla_id
     WHERE s.id = p_id AND s.deleted_at IS NULL;
    IF v_cuerpo IS NULL THEN
        RAISE EXCEPTION 'Esa sección no existe' USING ERRCODE = 'P0013';
    END IF;

    v_nombre := ecommerce.fn_validar_texto(p_datos ->> 'nombre', 'El nombre de la sección', 100, true);

    v_visible := COALESCE((p_datos ->> 'visible')::boolean, true);

    v_desde := nullif(btrim(COALESCE(p_datos ->> 'desde', '')), '')::timestamptz;
    v_hasta := nullif(btrim(COALESCE(p_datos ->> 'hasta', '')), '')::timestamptz;
    IF v_desde IS NOT NULL AND v_hasta IS NOT NULL AND v_hasta < v_desde THEN
        RAISE EXCEPTION 'Las fechas van al revés: «hasta» es anterior a «desde»'
              USING ERRCODE = 'P0015';
    END IF;

    v_valores   := ecommerce.fn_secciones_valores_validar(v_plantilla, p_datos -> 'valores');
    v_valores_t := CASE WHEN v_tarjeta IS NULL THEN '{}'::jsonb
                        ELSE ecommerce.fn_secciones_valores_validar(v_tarjeta,
                                 p_datos -> 'valores_tarjeta') END;

    -- Oculta puede quedar a medias: es un borrador. Para encenderla tiene que
    -- estar completa.
    IF v_visible THEN
        v_falta := ecommerce.fn_secciones_falta(v_plantilla, v_valores);
        IF v_falta IS NOT NULL THEN
            RAISE EXCEPTION 'Para que la sección se vea hace falta %', v_falta
                  USING ERRCODE = 'P0001';
        END IF;
    END IF;

    UPDATE ecommerce.secciones
       SET nombre          = v_nombre,
           visible         = v_visible,
           desde           = v_desde,
           hasta           = v_hasta,
           valores         = v_valores,
           valores_tarjeta = v_valores_t
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» guardada', v_nombre),
        'data', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7 bis. LA IMAGEN DE UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- VA POR SU PROPIA PUERTA, no con `guardar`: aquélla escribe los valores
-- enteros, así que guardar el rótulo borraría la imagen que se acaba de subir.
-- Con esto sólo se toca la clave `imagen`.
--
-- Devuelve CUÁL ERA LA DE ANTES para que quien llama borre ese fichero del
-- disco: la base no toca ficheros.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_imagen(
    p_id             bigint,
    p_imagen         text,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo    bigint;
    v_plantilla bigint;
    v_nombre    text;
    v_anterior  text;
    v_nueva     text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT cuerpo_id, plantilla_id, nombre, valores ->> 'imagen'
      INTO v_cuerpo, v_plantilla, v_nombre, v_anterior
      FROM ecommerce.secciones WHERE id = p_id AND deleted_at IS NULL;
    IF v_cuerpo IS NULL THEN
        RAISE EXCEPTION 'Esa sección no existe' USING ERRCODE = 'P0013';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                    WHERE c.plantilla_id = v_plantilla AND c.contenido_id IS NULL
                      AND c.clave = 'imagen' AND c.tipo = 'imagen') THEN
        RAISE EXCEPTION '«%» no es una sección que lleve imagen', v_nombre USING ERRCODE = 'P0015';
    END IF;

    v_nueva := ecommerce.fn_validar_fichero_imagen(p_imagen, 'La imagen de la sección', false);

    UPDATE ecommerce.secciones
       SET valores = CASE WHEN v_nueva IS NULL THEN valores - 'imagen'
                          ELSE valores || jsonb_build_object('imagen', v_nueva) END
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_nueva IS NULL THEN format('Imagen quitada de «%s»', v_nombre)
                        ELSE format('Imagen de «%s» guardada', v_nombre) END,
        'data', jsonb_build_object(
            -- El de antes, para que quien llama lo borre del disco; nunca si
            -- es el mismo nombre que acaba de entrar.
            'anterior', CASE WHEN v_anterior IS DISTINCT FROM v_nueva THEN v_anterior END,
            'secciones', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data')));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7 ter. UN SOLO AJUSTE
-- ----------------------------------------------------------------------------
-- Cambia UNA clave de `valores` y no toca las demás. Es para las pantallas que
-- deciden una sola cosa: el MODELADO estira una sección con el ratón y lo
-- único que cambia es su alto, y pasar eso por `guardar` —que escribe los
-- valores enteros— borraría todo lo demás de la sección.
--
-- ES GENÉRICO A PROPÓSITO: la pantalla dice qué clave toca, y la plantilla
-- decide si existe y si el valor vale. Antes esto era `fn_inicio_seccion_alto`,
-- una función para un campo concreto.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_campo(
    p_id             bigint,
    p_clave          text,
    p_valor          text,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo    bigint;
    v_plantilla bigint;
    v_tarjeta   bigint;
    v_nombre    text;
    v_cual      bigint;
    v_limpio    jsonb;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT s.cuerpo_id, s.plantilla_id, pl.tarjeta_id, s.nombre
      INTO v_cuerpo, v_plantilla, v_tarjeta, v_nombre
      FROM ecommerce.secciones s
      JOIN ecommerce.plantillas pl ON pl.id = s.plantilla_id
     WHERE s.id = p_id AND s.deleted_at IS NULL;
    IF v_cuerpo IS NULL THEN
        RAISE EXCEPTION 'Esa sección no existe' USING ERRCODE = 'P0013';
    END IF;

    -- ¿De la sección o de su tarjeta? Lo dice dónde esté la clave.
    IF EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                WHERE c.plantilla_id = v_plantilla AND c.contenido_id IS NULL AND c.clave = p_clave) THEN
        v_cual := v_plantilla;
    ELSIF v_tarjeta IS NOT NULL
      AND EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                   WHERE c.plantilla_id = v_tarjeta AND c.contenido_id IS NULL AND c.clave = p_clave) THEN
        v_cual := v_tarjeta;
    ELSE
        RAISE EXCEPTION '«%» no tiene ningún ajuste llamado «%»', v_nombre, p_clave
              USING ERRCODE = 'P0015';
    END IF;

    -- La imagen va por su propia puerta: ahí hay un fichero en el disco de por
    -- medio, y quien la cambie tiene que saber cuál era la de antes.
    IF p_clave = 'imagen' THEN
        RAISE EXCEPTION 'La imagen de la sección se cambia por su propia puerta'
              USING ERRCODE = 'P0015';
    END IF;

    v_limpio := ecommerce.fn_secciones_valores_validar(v_cual,
                    jsonb_build_object(p_clave, p_valor));

    IF v_cual = v_plantilla THEN
        UPDATE ecommerce.secciones
           SET valores = CASE WHEN v_limpio ? p_clave THEN valores || v_limpio
                              ELSE valores - p_clave END
         WHERE id = p_id;
    ELSE
        UPDATE ecommerce.secciones
           SET valores_tarjeta = CASE WHEN v_limpio ? p_clave THEN valores_tarjeta || v_limpio
                                      ELSE valores_tarjeta - p_clave END
         WHERE id = p_id;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» guardada', v_nombre),
        'data', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 8. EL INTERRUPTOR
-- ----------------------------------------------------------------------------
-- Aparte de `guardar` y a propósito: apagar una sección tiene que funcionar
-- SIEMPRE, aunque le falte algo por corregir. Si el interruptor pasara por el
-- guardado entero, una sección a medias no se podría apagar.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_visible(
    p_id             bigint,
    p_visible        boolean DEFAULT NULL,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo    bigint;
    v_plantilla bigint;
    v_nombre    text;
    v_actual    boolean;
    v_nuevo     boolean;
    v_falta     text;
    v_valores   jsonb;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT cuerpo_id, plantilla_id, nombre, visible, valores
      INTO v_cuerpo, v_plantilla, v_nombre, v_actual, v_valores
      FROM ecommerce.secciones WHERE id = p_id AND deleted_at IS NULL;
    IF v_cuerpo IS NULL THEN
        RAISE EXCEPTION 'Esa sección no existe' USING ERRCODE = 'P0013';
    END IF;

    -- Sin decir nada, alterna: es lo que hace el resto de la casa.
    v_nuevo := COALESCE(p_visible, NOT v_actual);

    IF v_nuevo THEN
        v_falta := ecommerce.fn_secciones_falta(v_plantilla, v_valores);
        IF v_falta IS NOT NULL THEN
            RAISE EXCEPTION 'Para que «%» se vea hace falta %', v_nombre, v_falta
                  USING ERRCODE = 'P0001';
        END IF;
    END IF;

    UPDATE ecommerce.secciones SET visible = v_nuevo WHERE id = p_id;
    -- La casilla del catálogo de la página, al día con lo que de verdad hay
    PERFORM ecommerce.fn_cuerpo_catalogo_al_dia(v_cuerpo);


    RETURN jsonb_build_object('success', true,
        'message', format('«%s» %s', v_nombre,
                          CASE WHEN v_nuevo THEN 'se ve en la tienda' ELSE 'oculta' END),
        'data', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 9. EL ORDEN
-- ----------------------------------------------------------------------------
-- Llegan los ids en el orden en que quedaron al arrastrar. Tienen que ser
-- TODOS los de la página: si falta uno, el orden que se guardaría no es el que
-- se ve, y la que falta se quedaría con su número viejo pisando a otra.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_ordenar(
    p_ids            jsonb,
    p_cuerpo_id      bigint  DEFAULT NULL,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo  bigint := COALESCE(p_cuerpo_id, ecommerce.fn_cuerpo_principal_id());
    v_cuantas integer;
    v_tiene   integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_ids IS NULL OR jsonb_typeof(p_ids) <> 'array' THEN
        RAISE EXCEPTION 'Hace falta la lista de secciones en su nuevo orden' USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_cuantas FROM jsonb_array_elements_text(p_ids);
    SELECT count(*) INTO v_tiene FROM ecommerce.secciones
     WHERE cuerpo_id = v_cuerpo AND deleted_at IS NULL;

    IF v_cuantas <> v_tiene THEN
        RAISE EXCEPTION 'Llegaron % sección(es) y la página tiene %: recargue la pantalla',
              v_cuantas, v_tiene USING ERRCODE = 'P0015';
    END IF;

    -- Todos los ids tienen que ser de ESTA página: un id de otra se colaría
    -- con un orden que allá ya está ocupado.
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(p_ids) AS t(id)
         WHERE NOT EXISTS (SELECT 1 FROM ecommerce.secciones s
                            WHERE s.id = t.id::bigint AND s.cuerpo_id = v_cuerpo
                              AND s.deleted_at IS NULL)) THEN
        RAISE EXCEPTION 'Alguna de esas secciones no es de esta página' USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.secciones s
       SET orden = n.orden
      FROM (SELECT t.id::bigint AS id, t.orden::integer AS orden
              FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS t(id, orden)) n
     WHERE s.id = n.id AND s.cuerpo_id = v_cuerpo AND s.orden <> n.orden;

    RETURN jsonb_build_object('success', true,
        'message', 'Orden guardado',
        'data', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 10. A LA PAPELERA
-- ----------------------------------------------------------------------------
-- Hay que apagarla primero, igual que un cuerpo: borrar lo que el cliente está
-- viendo en ese momento no puede ser un clic.
--
-- La galería de un banner NO se borra aquí: la sección sigue en la papelera y
-- restaurarla tiene que devolverla con sus imágenes.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_eliminar(
    p_id             bigint,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo  bigint;
    v_nombre  text;
    v_visible boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT cuerpo_id, nombre, visible INTO v_cuerpo, v_nombre, v_visible
      FROM ecommerce.secciones WHERE id = p_id AND deleted_at IS NULL;
    IF v_cuerpo IS NULL THEN
        RAISE EXCEPTION 'Esa sección no existe' USING ERRCODE = 'P0013';
    END IF;
    IF v_visible THEN
        RAISE EXCEPTION 'Para eliminar «%», primero apáguela', v_nombre USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.secciones
       SET deleted_at = CURRENT_TIMESTAMP, deleted_by = p_usuario_login
     WHERE id = p_id;
    -- La casilla del catálogo de la página, al día con lo que de verdad hay
    PERFORM ecommerce.fn_cuerpo_catalogo_al_dia(v_cuerpo);


    RETURN jsonb_build_object('success', true,
        'message', format('«%s» enviada a la papelera', v_nombre),
        'data', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 11. VOLVER DE LA PAPELERA
-- ----------------------------------------------------------------------------
-- Vuelve al FINAL de su página y apagada, no al sitio que ocupaba: mientras
-- estaba fuera las demás se movieron, y aparecer de golpe en medio de la
-- página —encendida— no es lo que nadie espera.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_restaurar(
    p_id             bigint,
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuerpo  bigint;
    v_nombre  text;
    v_fecha   timestamptz;
    v_grupo   bigint;
    v_pagina  text;
    v_orden   integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT cuerpo_id, nombre, deleted_at, grupo_id
      INTO v_cuerpo, v_nombre, v_fecha, v_grupo
      FROM ecommerce.secciones WHERE id = p_id;
    IF v_cuerpo IS NULL THEN
        RAISE EXCEPTION 'Esa sección no existe' USING ERRCODE = 'P0013';
    END IF;
    IF v_fecha IS NULL THEN
        RAISE EXCEPTION 'Esa sección no está en la papelera' USING ERRCODE = 'P0019';
    END IF;

    SELECT nombre INTO v_pagina FROM ecommerce.cuerpos
     WHERE id = v_cuerpo AND deleted_at IS NULL;
    IF v_pagina IS NULL THEN
        RAISE EXCEPTION 'La página de «%» está en la papelera: restáurela primero', v_nombre
              USING ERRCODE = 'P0015';
    END IF;

    -- Mientras estaba fuera pudieron poner ese mismo grupo en esta página.
    IF v_grupo IS NOT NULL AND EXISTS (
        SELECT 1 FROM ecommerce.secciones
         WHERE cuerpo_id = v_cuerpo AND grupo_id = v_grupo
           AND deleted_at IS NULL AND id <> p_id) THEN
        RAISE EXCEPTION 'Ese grupo de productos ya volvió a «%» en otra sección: '
                        'quítelo de ahí o borre ésta del todo', v_pagina
              USING ERRCODE = 'P0015';
    END IF;

    SELECT COALESCE(max(orden), 0) + 1 INTO v_orden
      FROM ecommerce.secciones WHERE cuerpo_id = v_cuerpo AND deleted_at IS NULL;

    UPDATE ecommerce.secciones
       SET deleted_at = NULL, deleted_by = NULL, visible = false, orden = v_orden
     WHERE id = p_id;
    -- La casilla del catálogo de la página, al día con lo que de verdad hay
    PERFORM ecommerce.fn_cuerpo_catalogo_al_dia(v_cuerpo);


    RETURN jsonb_build_object('success', true,
        'message', format('«%s» restaurada al final de «%s», apagada', v_nombre, v_pagina),
        'data', (ecommerce.fn_secciones_listar(v_cuerpo) -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 12. LA PAPELERA DE SECCIONES
-- ----------------------------------------------------------------------------
-- De TODAS las páginas cuando no se dice una: es una sola papelera, como la de
-- los cuerpos.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_papelera_listar(p_cuerpo_id bigint DEFAULT NULL::bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $fn$
    SELECT jsonb_build_object('success', true,
        'message', 'Secciones en la papelera',
        'data', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', s.id,
                       'cuerpo_id', s.cuerpo_id,
                       'cuerpo', c.nombre,
                       'cuerpo_en_papelera', c.deleted_at IS NOT NULL,
                       'plantilla', pl.nombre,
                       'icono', pl.icono,
                       'codigo', pl.codigo,
                       'nombre', s.nombre,
                       'galeria_id', s.galeria_id,
                       'grupo', gp.nombre,
                       'deleted_at', s.deleted_at,
                       'deleted_by', s.deleted_by)
                   ORDER BY s.deleted_at DESC, s.id DESC)
              FROM ecommerce.secciones s
              JOIN ecommerce.cuerpos c ON c.id = s.cuerpo_id
              JOIN ecommerce.plantillas pl ON pl.id = s.plantilla_id
              LEFT JOIN ecommerce.grupos_productos gp ON gp.id = s.grupo_id
             WHERE s.deleted_at IS NOT NULL
               AND (p_cuerpo_id IS NULL OR s.cuerpo_id = p_cuerpo_id)), '[]'::jsonb));
$fn$;


-- ----------------------------------------------------------------------------
-- 13. VACIAR LA PAPELERA DE SECCIONES
-- ----------------------------------------------------------------------------
-- Sin ids: vacía la papelera entera, como el resto de las de la casa.
--
-- LAS GALERÍAS DE SUS BANNERS SE VAN A MANO, y en este orden: la sección
-- apunta a la galería y no al revés, así que ningún CASCADE las alcanza y se
-- quedarían para siempre sin dueño y sin pantalla desde donde borrarlas.
--
-- SÓLO LAS QUE NACIERON CON UNA SECCIÓN. Se reconocen porque su clave es
-- exactamente `inicio_banner_<su id>`, que es como las crea `fn_secciones_crear`.
-- Las de clave fija —`inicio_banner`, `inicio_banner_simple`— son sitios del
-- diseño de la tienda y tienen su propia pantalla: ésas no se tocan.
--
-- LOS FICHEROS DE SUS IMÁGENES NO SE BORRAN, y no es un olvido: una imagen de
-- una galería no es de la galería, se eligió de la BIBLIOTECA COMPARTIDA
-- (`ecommerce/imagen`) y puede estar puesta en otras diez partes. Lo que se
-- borra es la fila que dice «esta imagen va en este banner».
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_papelera_vaciar(
    p_usuario_id     bigint  DEFAULT NULL,
    p_usuario_login  varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL,
    p_ip_address     inet    DEFAULT NULL,
    p_user_agent     text    DEFAULT NULL,
    p_request_id     uuid    DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $fn$
DECLARE
    v_cuantas  integer := 0;
    v_galerias bigint[];
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_galerias := ARRAY(
        SELECT g.id
          FROM ecommerce.secciones s
          JOIN ecommerce.galerias g ON g.id = s.galeria_id
         WHERE s.deleted_at IS NOT NULL
           AND g.clave = 'inicio_banner_' || g.id
           -- Que no la esté usando otra sección viva, ni una de la tabla vieja
           -- mientras las dos conviven.
           AND NOT EXISTS (SELECT 1 FROM ecommerce.secciones o
                            WHERE o.galeria_id = g.id AND o.deleted_at IS NULL)
           AND NOT EXISTS (SELECT 1 FROM ecommerce.inicio_secciones i
                            WHERE i.galeria_id = g.id));

    DELETE FROM ecommerce.galerias_imagenes WHERE galeria_id = ANY (v_galerias);

    DELETE FROM ecommerce.secciones WHERE deleted_at IS NOT NULL;
    GET DIAGNOSTICS v_cuantas = ROW_COUNT;

    DELETE FROM ecommerce.galerias WHERE id = ANY (v_galerias);

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_cuantas = 0 THEN 'La papelera de secciones ya estaba vacía'
                        ELSE format('Borrada(s) %s sección(es) para siempre', v_cuantas) END,
        'data', (ecommerce.fn_secciones_papelera_listar() -> 'data'));
END;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta    text[] := ARRAY[]::text[];
    v_cuerpo   bigint;
    v_plantilla bigint;
    v_tarjeta  bigint;
    v_grupo_pl bigint;
    v_id       bigint;
    v_r        jsonb;
    v_json     jsonb;
    v_antes    integer;
    v_texto    text;
    v_galeria  bigint;
BEGIN
    -- ---- Las funciones están ----
    FOREACH v_texto IN ARRAY ARRAY[
        'fn_secciones_valores_validar', 'fn_secciones_falta', 'fn_secciones_json',
        'fn_secciones_listar', 'fn_secciones_grupos_disponibles', 'fn_secciones_crear',
        'fn_secciones_guardar', 'fn_secciones_visible', 'fn_secciones_ordenar',
        'fn_secciones_eliminar', 'fn_secciones_restaurar', 'fn_secciones_papelera_listar',
        'fn_secciones_papelera_vaciar', 'fn_secciones_imagen', 'fn_secciones_campo']
    LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                        WHERE n.nspname = 'ecommerce' AND p.proname = v_texto) THEN
            v_falta := array_append(v_falta, 'no se creó ' || v_texto);
        END IF;
    END LOOP;

    -- ---- Los largos quedaron en los de la tienda ----
    IF EXISTS (SELECT 1 FROM ecommerce.plantilla_campos
                WHERE clave IN ('titulo', 'subtitulo') AND tipo = 'texto' AND largo_maximo <> 80) THEN
        v_falta := array_append(v_falta, 'el titulo o el subtitulo de alguna plantilla no quedo en 80');
    END IF;

    SELECT id INTO v_plantilla FROM ecommerce.plantillas WHERE codigo = 'banner_simple';
    SELECT id INTO v_grupo_pl  FROM ecommerce.plantillas WHERE codigo = 'productos';
    SELECT tarjeta_id INTO v_tarjeta FROM ecommerce.plantillas WHERE id = v_grupo_pl;
    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos
     WHERE deleted_at IS NULL ORDER BY principal DESC, id LIMIT 1;

    IF v_plantilla IS NULL OR v_cuerpo IS NULL OR v_grupo_pl IS NULL THEN
        v_falta := array_append(v_falta, 'falta el catalogo de la etapa 1, o no hay ningun cuerpo');
    ELSE
        -- ---- El validador: lo bueno pasa, lo vacio no se guarda ----
        v_json := ecommerce.fn_secciones_valores_validar(v_plantilla,
                      '{"titulo": "  Hola  ", "subtitulo": "", "segundos": 7, "vista": "CARTELES"}'::jsonb);
        IF v_json ->> 'titulo' <> 'Hola' THEN
            v_falta := array_append(v_falta, 'el validador no recorta los espacios del titulo');
        END IF;
        IF v_json ? 'subtitulo' THEN
            v_falta := array_append(v_falta, 'el validador guarda un subtitulo vacio');
        END IF;
        IF (v_json -> 'segundos') <> to_jsonb(7) THEN
            v_falta := array_append(v_falta, 'el validador no guarda los segundos como numero');
        END IF;
        -- fn_validar_opcion pasa a minusculas: 'CARTELES' es una opcion valida
        IF v_json ->> 'vista' <> 'carteles' THEN
            v_falta := array_append(v_falta, 'el validador no baja la opcion a minusculas');
        END IF;

        -- ---- Lo que no existe en el catalogo revienta ----
        BEGIN
            PERFORM ecommerce.fn_secciones_valores_validar(v_plantilla, '{"rotulo_tamanio": "normal"}'::jsonb);
            v_falta := array_append(v_falta, 'el validador acepta una clave que no esta en el catalogo');
        EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
        END;

        -- ---- Un valor fuera de rango revienta ----
        BEGIN
            PERFORM ecommerce.fn_secciones_valores_validar(v_plantilla, '{"segundos": 900}'::jsonb);
            v_falta := array_append(v_falta, 'el validador acepta 900 segundos (el maximo es 30)');
        EXCEPTION WHEN OTHERS THEN NULL;
        END;

        -- ---- Una opcion que no esta en la lista revienta ----
        BEGIN
            PERFORM ecommerce.fn_secciones_valores_validar(v_plantilla, '{"vista": "espiral"}'::jsonb);
            v_falta := array_append(v_falta, 'el validador acepta una opcion que no esta en la lista');
        EXCEPTION WHEN OTHERS THEN NULL;
        END;

        -- ---- La regla de las dos puntas: sin enlace no se abre aparte ----
        v_json := ecommerce.fn_secciones_valores_validar(v_grupo_pl,
                      '{"imagen_nueva_pestana": true}'::jsonb);
        IF (v_json -> 'imagen_nueva_pestana') <> to_jsonb(false) THEN
            v_falta := array_append(v_falta, 'se abre en otra pestana sin tener enlace');
        END IF;

        -- ================= UNA SECCION DE VERDAD, DE PRINCIPIO A FIN =================
        SELECT count(*) INTO v_antes FROM ecommerce.secciones
         WHERE cuerpo_id = v_cuerpo AND deleted_at IS NULL;

        -- Crear: con fuente 'galeria', se le hace su propia galeria
        v_r := ecommerce.fn_secciones_crear(v_cuerpo, v_plantilla,
                   '{"nombre": "ZZ PRUEBA DEL FICHERO", "valores": {"titulo": "Probando"}}'::jsonb,
                   NULL, 'comprobacion');
        v_id := (v_r -> 'data' ->> 'id')::bigint;
        IF v_id IS NULL THEN
            v_falta := array_append(v_falta, 'crear no devolvio el id de la nueva');
        ELSE
            SELECT galeria_id INTO v_galeria FROM ecommerce.secciones WHERE id = v_id;
            IF v_galeria IS NULL THEN
                v_falta := array_append(v_falta, 'una seccion de galeria nacio sin galeria');
            ELSIF NOT EXISTS (SELECT 1 FROM ecommerce.galerias
                               WHERE id = v_galeria AND clave = 'inicio_banner_' || v_galeria) THEN
                v_falta := array_append(v_falta, 'la galeria de la seccion no tiene la clave que le toca');
            END IF;

            -- Nace OCULTA y al final
            IF EXISTS (SELECT 1 FROM ecommerce.secciones WHERE id = v_id AND visible) THEN
                v_falta := array_append(v_falta, 'la seccion nueva nacio encendida');
            END IF;
            IF (SELECT orden FROM ecommerce.secciones WHERE id = v_id) <> v_antes + 1 THEN
                v_falta := array_append(v_falta, 'la seccion nueva no quedo al final');
            END IF;

            -- Su valor se guardo, y sale junto a su plantilla
            v_json := ecommerce.fn_secciones_json(v_id);
            IF v_json -> 'seccion' -> 'valores' ->> 'titulo' <> 'Probando' THEN
                v_falta := array_append(v_falta, 'el titulo no se guardo al crear');
            END IF;
            IF v_json -> 'plantilla' ->> 'codigo' <> 'banner_simple' THEN
                v_falta := array_append(v_falta, 'fn_secciones_json no trae la plantilla');
            END IF;
            -- Y el defecto de la plantilla se ve aunque no se haya guardado
            IF ecommerce.fn_campo_valor(v_json -> 'seccion' -> 'valores', v_plantilla, 'vista') <> 'rotativo' THEN
                v_falta := array_append(v_falta, 'el defecto de la plantilla no sale en la seccion nueva');
            END IF;

            -- Guardar
            PERFORM ecommerce.fn_secciones_guardar(v_id,
                '{"nombre": "ZZ PRUEBA DEL FICHERO", "visible": true, "valores": {"titulo": "Otro", "alto": "amplia"}}'::jsonb,
                NULL, 'comprobacion');
            IF (SELECT valores ->> 'alto' FROM ecommerce.secciones WHERE id = v_id) <> 'amplia' THEN
                v_falta := array_append(v_falta, 'guardar no escribio el alto');
            END IF;
            IF (SELECT valores ->> 'titulo' FROM ecommerce.secciones WHERE id = v_id) <> 'Otro' THEN
                v_falta := array_append(v_falta, 'guardar no cambio el titulo');
            END IF;

            -- El interruptor, sin decir nada, alterna
            PERFORM ecommerce.fn_secciones_visible(v_id, NULL, NULL, 'comprobacion');
            IF EXISTS (SELECT 1 FROM ecommerce.secciones WHERE id = v_id AND visible) THEN
                v_falta := array_append(v_falta, 'el interruptor no alterna');
            END IF;

            -- Fechas al reves
            BEGIN
                PERFORM ecommerce.fn_secciones_guardar(v_id,
                    '{"nombre": "ZZ PRUEBA DEL FICHERO", "desde": "2027-01-10", "hasta": "2027-01-01"}'::jsonb,
                    NULL, 'comprobacion');
                v_falta := array_append(v_falta, 'se aceptaron las fechas al reves');
            EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
            END;

            -- Sin nombre no se guarda
            BEGIN
                PERFORM ecommerce.fn_secciones_guardar(v_id, '{"nombre": "   "}'::jsonb,
                            NULL, 'comprobacion');
                v_falta := array_append(v_falta, 'se guardo una seccion sin nombre');
            EXCEPTION WHEN OTHERS THEN NULL;
            END;

            -- Sale en el arbol de su cuerpo, con su plantilla y lo que hay dentro
            v_json := ecommerce.fn_secciones_listar(v_cuerpo) -> 'data';
            IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_json -> 'secciones') AS t(s)
                            WHERE (t.s ->> 'id')::bigint = v_id
                              AND t.s ->> 'plantilla' IS NOT NULL
                              AND t.s ->> 'cuantas' = '0') THEN
                v_falta := array_append(v_falta, 'la seccion nueva no sale bien en el arbol');
            END IF;
            IF jsonb_array_length(v_json -> 'plantillas') < 8 THEN
                v_falta := array_append(v_falta, 'el arbol no trae el catalogo de plantillas');
            END IF;

            -- El orden: con una lista incompleta no se guarda nada
            BEGIN
                PERFORM ecommerce.fn_secciones_ordenar(to_jsonb(ARRAY[v_id]), v_cuerpo,
                            NULL, 'comprobacion');
                IF v_antes > 0 THEN
                    v_falta := array_append(v_falta, 'se acepto un orden con secciones de menos');
                END IF;
            EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
            END;

            -- A la papelera y de vuelta
            PERFORM ecommerce.fn_secciones_eliminar(v_id, NULL, 'comprobacion');
            IF NOT EXISTS (SELECT 1 FROM ecommerce.secciones
                            WHERE id = v_id AND deleted_at IS NOT NULL) THEN
                v_falta := array_append(v_falta, 'eliminar no la mando a la papelera');
            END IF;
            IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(
                               ecommerce.fn_secciones_papelera_listar() -> 'data') AS t(s)
                            WHERE (t.s ->> 'id')::bigint = v_id) THEN
                v_falta := array_append(v_falta, 'la eliminada no sale en la papelera');
            END IF;

            PERFORM ecommerce.fn_secciones_restaurar(v_id, NULL, 'comprobacion');
            IF NOT EXISTS (SELECT 1 FROM ecommerce.secciones
                            WHERE id = v_id AND deleted_at IS NULL AND NOT visible) THEN
                v_falta := array_append(v_falta, 'restaurar no la devolvio apagada');
            END IF;

            -- Encendida no se puede eliminar
            PERFORM ecommerce.fn_secciones_visible(v_id, true, NULL, 'comprobacion');
            BEGIN
                PERFORM ecommerce.fn_secciones_eliminar(v_id, NULL, 'comprobacion');
                v_falta := array_append(v_falta, 'se elimino una seccion encendida');
            EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
            END;

            -- ---- Un solo ajuste, sin tocar los demás (lo que hace el modelado) ----
            PERFORM ecommerce.fn_secciones_campo(v_id, 'alto', 'extra', NULL, 'comprobacion');
            IF (SELECT valores ->> 'alto' FROM ecommerce.secciones WHERE id = v_id) <> 'extra' THEN
                v_falta := array_append(v_falta, 'fn_secciones_campo no escribio el alto');
            END IF;
            IF (SELECT valores ->> 'titulo' FROM ecommerce.secciones WHERE id = v_id) <> 'Otro' THEN
                v_falta := array_append(v_falta, 'fn_secciones_campo se llevo por delante el titulo');
            END IF;
            -- Y vacio lo quita, en vez de guardar una cadena vacia
            PERFORM ecommerce.fn_secciones_campo(v_id, 'alto', NULL, NULL, 'comprobacion');
            IF (SELECT valores ? 'alto' FROM ecommerce.secciones WHERE id = v_id) THEN
                v_falta := array_append(v_falta, 'fn_secciones_campo no quita la clave al vaciarla');
            END IF;
            -- Un ajuste que esa plantilla no tiene revienta con su nombre
            BEGIN
                PERFORM ecommerce.fn_secciones_campo(v_id, 'por_pagina', '10', NULL, 'comprobacion');
                v_falta := array_append(v_falta, 'fn_secciones_campo acepto un ajuste de otra plantilla');
            EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
            END;
            -- Se vuelve a dejar el alto como estaba para lo que sigue
            PERFORM ecommerce.fn_secciones_campo(v_id, 'alto', 'amplia', NULL, 'comprobacion');

            -- ---- La imagen va por su puerta, y sólo donde la plantilla la tiene ----
            BEGIN
                PERFORM ecommerce.fn_secciones_imagen(v_id, 'loquesea.jpg', NULL, 'comprobacion');
                v_falta := array_append(v_falta, 'se le puso imagen a un banner, que no la tiene en su plantilla');
            EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
            END;

            -- ---- Que quede auditoria ----
            IF NOT EXISTS (SELECT 1 FROM auditoria.logs_cambios a
                            WHERE a.schema_nombre = 'ecommerce'
                              AND a.tabla_nombre = 'secciones'
                              AND a.registro_id = v_id) THEN
                v_falta := array_append(v_falta, 'la seccion no dejo auditoria');
            END IF;
            -- El usuario tiene que ser el que pasó la función, no «postgres»
            IF NOT EXISTS (SELECT 1 FROM auditoria.logs_cambios a
                            WHERE a.schema_nombre = 'ecommerce'
                              AND a.tabla_nombre = 'secciones'
                              AND a.registro_id = v_id
                              AND a.usuario_login = 'comprobacion') THEN
                v_falta := array_append(v_falta, 'la auditoria de la seccion no lleva el usuario que la toco');
            END IF;

            -- ---- Se va del todo, con su galeria ----
            PERFORM ecommerce.fn_secciones_visible(v_id, false, NULL, 'comprobacion');
            PERFORM ecommerce.fn_secciones_eliminar(v_id, NULL, 'comprobacion');

            -- VACIAR LA PAPELERA BORRA LA PAPELERA ENTERA, y en esta base hay
            -- otra persona probando a la vez: sólo se llama si lo único que
            -- hay ahí es la fila de esta prueba. Si hay más, se limpia la
            -- propia por id y esa parte se da por no probada.
            IF (SELECT count(*) FROM ecommerce.secciones WHERE deleted_at IS NOT NULL) = 1 THEN
                PERFORM ecommerce.fn_secciones_papelera_vaciar(NULL, 'comprobacion');
                IF EXISTS (SELECT 1 FROM ecommerce.secciones WHERE id = v_id) THEN
                    v_falta := array_append(v_falta, 'vaciar la papelera no borro la seccion');
                END IF;
                IF EXISTS (SELECT 1 FROM ecommerce.galerias WHERE id = v_galeria) THEN
                    v_falta := array_append(v_falta, 'vaciar la papelera dejo la galeria huerfana');
                END IF;
            ELSE
                DELETE FROM ecommerce.secciones WHERE id = v_id;
                DELETE FROM ecommerce.galerias WHERE id = v_galeria;
                RAISE NOTICE 'Habia otras secciones en la papelera (de otra persona): vaciarla no se probo, y la fila de la prueba se borro por su id.';
            END IF;
            IF (SELECT count(*) FROM ecommerce.secciones
                 WHERE cuerpo_id = v_cuerpo AND deleted_at IS NULL) <> v_antes THEN
                v_falta := array_append(v_falta, 'la prueba dejo secciones de mas en el cuerpo');
            END IF;
        END IF;

        -- ---- La casilla del catalogo y el arbol, de acuerdo ----
        -- Anadir la seccion de catalogo desde el arbol marca la casilla de la
        -- pagina. Sin esto, el siguiente guardado de la ficha —que manda la
        -- casilla apagada— apagaba la seccion sin que nadie lo pidiera.
        SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'catalogo';
        IF NOT (SELECT catalogo FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
            v_r := ecommerce.fn_secciones_crear(v_cuerpo, v_id,
                       '{"nombre": "ZZ CATALOGO DEL FICHERO"}'::jsonb, NULL, 'comprobacion');
            v_id := (v_r -> 'data' ->> 'id')::bigint;
            IF (SELECT catalogo FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
                v_falta := array_append(v_falta, 'la casilla se marco con la seccion todavia apagada');
            END IF;
            PERFORM ecommerce.fn_secciones_visible(v_id, true, NULL, 'comprobacion');
            IF NOT (SELECT catalogo FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
                v_falta := array_append(v_falta, 'encender la seccion de catalogo no marco la casilla');
            END IF;
            PERFORM ecommerce.fn_secciones_visible(v_id, false, NULL, 'comprobacion');
            IF (SELECT catalogo FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
                v_falta := array_append(v_falta, 'apagar la seccion de catalogo no desmarco la casilla');
            END IF;
            DELETE FROM ecommerce.secciones WHERE id = v_id;
        END IF;

        -- ---- Una seccion de productos sin grupo no se crea ----
        BEGIN
            PERFORM ecommerce.fn_secciones_crear(v_cuerpo, v_grupo_pl, '{}'::jsonb, NULL, 'comprobacion');
            v_falta := array_append(v_falta, 'se creo una seccion de productos sin grupo');
        EXCEPTION WHEN SQLSTATE 'P0001' THEN NULL;
        END;

        -- ---- Una plantilla de tarjeta no es un tipo de seccion ----
        BEGIN
            PERFORM ecommerce.fn_secciones_crear(v_cuerpo, v_tarjeta, '{}'::jsonb, NULL, 'comprobacion');
            v_falta := array_append(v_falta, 'se creo una seccion con la plantilla de la tarjeta');
        EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
        END;
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'La comprobacion fallo:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'Comprobado: las 16 funciones, el validador (recortes, numeros, minusculas, rangos, claves inventadas y la regla del enlace), y una seccion de verdad creada, guardada, apagada, ordenada, eliminada, restaurada y borrada con su galeria. Los largos quedaron en los de la tienda.';
END;
$comprobar$;

COMMIT;
