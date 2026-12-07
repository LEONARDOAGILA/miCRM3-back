-- ============================================================================
-- ECOMMERCE · CLONAR UNA PÁGINA ENTERA, CON SUS SECCIONES
-- ============================================================================
-- Hasta hoy una página nueva nacía vacía y había que montarla sección a
-- sección. Armar «Navidad 2027» a partir de «Navidad 2026» era repetir a mano
-- quince secciones con sus colores, sus textos y sus imágenes.
--
-- QUÉ SE COPIA
--     la ficha        nombre y dirección los pone quien clona; el resto
--                     —título, texto, fondo, si está activa— sale del origen
--     el fondo        las dos imágenes (PC y celular), ya copiadas en disco
--     las secciones   las que se elijan, en su orden, con sus `valores`, los
--                     de su tarjeta, sus fechas, su grupo, su producto y si
--                     estaban encendidas
--     las galerías    un banner lleva galería propia: se crea una nueva y se
--                     copian sus filas, para que quitar una imagen en una
--                     página no la quite en la otra. Los FICHEROS de esas
--                     filas sí se comparten: salen de la biblioteca de
--                     imágenes de la tienda, que es una sola y de la que no
--                     se borra nunca
--     los elementos   las filas de `seccion_elementos` con sus dos imágenes
--
-- LOS FICHEROS SE COPIAN DE VERDAD, no se comparten. Compartir el nombre
-- saldría gratis hoy y rompería mañana: `fn_secciones_imagen` devuelve la
-- imagen anterior para que el controlador la borre del disco, y no mira si
-- otra sección la está usando. Cambiar la imagen del banner del origen dejaría
-- la copia con un hueco. Quien copia una página espera dos páginas
-- independientes.
--
-- CÓMO SE REPARTE EL TRABAJO. El disco no lo toca PostgreSQL, así que son dos
-- viajes y el orden importa:
--
--     1. `fn_cuerpos_clonar_ficheros`  dice qué ficheros hacen falta
--     2. PHP los copia con un nombre nuevo cada uno
--     3. `fn_cuerpos_clonar`           inserta ya con los nombres nuevos
--
-- Si el tercer paso falla, no queda ni media página en la base: lo único que
-- sobra son las copias del disco, y de ésas se encarga el controlador.
--
-- EL CATÁLOGO NO SE TOCA A MANO: la casilla de la página es un reflejo de si
-- hay una sección de catálogo encendida, así que se copian las secciones y
-- `fn_cuerpo_catalogo_al_dia` pone la casilla donde toque.
--
-- CÓMO SE APLICA
--     psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-12-06_ecommerce_cuerpo_clonar.sql
--
-- PARA PROBAR SIN DEJAR RASTRO: cambiar el COMMIT del final por ROLLBACK.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. UN NOMBRE DE FICHERO, TRADUCIDO
-- ----------------------------------------------------------------------------
-- El mapa lo arma PHP después de copiar: { "viejo.webp": "nuevo.webp" }. Lo
-- que no esté en el mapa se queda como está —si PHP no pudo copiar un fichero
-- es mejor una copia que apunta al original que una copia rota—.
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_clonar_fichero(p_nombre text, p_mapa jsonb)
RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN p_nombre IS NULL THEN NULL
                ELSE COALESCE(p_mapa ->> p_nombre, p_nombre) END;
$$;

-- ----------------------------------------------------------------------------
-- 2. LOS `valores` DE UNA SECCIÓN, CON LOS FICHEROS TRADUCIDOS
-- ----------------------------------------------------------------------------
-- Se traduce TODO valor de texto que esté en el mapa, sin mirar de qué clave
-- cuelga. Se podría preguntar a `plantilla_campos` cuáles son de tipo imagen,
-- pero el nombre de un fichero son cuarenta caracteres al azar: no se va a
-- parecer al texto de un título. Y así un campo de imagen nuevo no hay que
-- acordarse de añadirlo aquí.
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_clonar_valores(p_valores jsonb, p_mapa jsonb)
RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE
        WHEN p_valores IS NULL OR jsonb_typeof(p_valores) <> 'object' THEN COALESCE(p_valores, '{}'::jsonb)
        WHEN p_mapa IS NULL OR p_mapa = '{}'::jsonb THEN p_valores
        ELSE COALESCE((SELECT jsonb_object_agg(k,
                 CASE WHEN jsonb_typeof(v) = 'string' AND p_mapa ? (v #>> '{}')
                      THEN to_jsonb(p_mapa ->> (v #>> '{}')) ELSE v END)
               FROM jsonb_each(p_valores) e(k, v)), '{}'::jsonb)
    END;
$$;

-- ----------------------------------------------------------------------------
-- 3. QUÉ SECCIONES SE COPIAN, Y EN QUÉ ORDEN
-- ----------------------------------------------------------------------------
-- Sin lista, todas las de la página. Con lista, las que diga y EN EL ORDEN QUE
-- LAS DIGA: la pantalla las manda en el suyo, y una copia reordenada no es la
-- misma página.
--
-- Cada id tiene que ser de ESA página y estar viva: una sección de otra página
-- colada en la lista se copiaría igual y nadie se enteraría.
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_clonar_secciones(p_origen bigint, p_secciones jsonb)
RETURNS bigint[]
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_ids bigint[];
BEGIN
    IF p_secciones IS NULL OR jsonb_typeof(p_secciones) <> 'array' THEN
        SELECT array_agg(s.id ORDER BY s.orden, s.id) INTO v_ids
          FROM ecommerce.secciones s
         WHERE s.cuerpo_id = p_origen AND s.deleted_at IS NULL;
        RETURN COALESCE(v_ids, '{}'::bigint[]);
    END IF;

    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_secciones) e(v)
                WHERE jsonb_typeof(e.v) NOT IN ('number', 'string')
                   OR (e.v #>> '{}') !~ '^\d{1,18}$') THEN
        RAISE EXCEPTION 'La lista de secciones a copiar no es válida' USING ERRCODE = 'P0015';
    END IF;

    SELECT array_agg((e.v #>> '{}')::bigint ORDER BY e.n) INTO v_ids
      FROM jsonb_array_elements(p_secciones) WITH ORDINALITY e(v, n);
    v_ids := COALESCE(v_ids, '{}'::bigint[]);

    IF cardinality(v_ids) <> (SELECT count(DISTINCT x) FROM unnest(v_ids) x) THEN
        RAISE EXCEPTION 'Hay una sección repetida en la lista a copiar' USING ERRCODE = 'P0015';
    END IF;

    IF EXISTS (SELECT 1 FROM unnest(v_ids) x
                WHERE NOT EXISTS (SELECT 1 FROM ecommerce.secciones s
                                   WHERE s.id = x AND s.cuerpo_id = p_origen
                                     AND s.deleted_at IS NULL)) THEN
        RAISE EXCEPTION 'Alguna de las secciones a copiar no es de esa página o ya no existe'
              USING ERRCODE = 'P0013';
    END IF;

    RETURN v_ids;
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. QUÉ FICHEROS HACEN FALTA PARA LA COPIA
-- ----------------------------------------------------------------------------
-- Los nombres, sin repetir. Todos viven en la misma carpeta de imágenes del
-- ecommerce, así que no hace falta decir de qué clase es cada uno.
--
-- VA ANTES DE CREAR NADA: PHP los copia y pasa el mapa a `fn_cuerpos_clonar`,
-- que inserta ya con los nombres nuevos. El orden al revés —insertar y después
-- renombrar— dejaría la copia apuntando a los ficheros del original en el
-- hueco entre las dos llamadas.
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_clonar_ficheros(p_origen bigint,
                                                                p_secciones jsonb DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_ids    bigint[];
    v_nombre text;
    v_lista  jsonb;
BEGIN
    SELECT nombre INTO v_nombre FROM ecommerce.cuerpos
     WHERE id = p_origen AND deleted_at IS NULL;
    IF v_nombre IS NULL THEN
        RAISE EXCEPTION 'Esa página no existe' USING ERRCODE = 'P0013';
    END IF;

    v_ids := ecommerce.fn_cuerpos_clonar_secciones(p_origen, p_secciones);

    SELECT COALESCE(jsonb_agg(DISTINCT f), '[]'::jsonb) INTO v_lista
      FROM (
        -- El fondo de la página
        SELECT c.fondo_imagen AS f FROM ecommerce.cuerpos c WHERE c.id = p_origen
        UNION ALL
        SELECT c.fondo_imagen_movil FROM ecommerce.cuerpos c WHERE c.id = p_origen
        UNION ALL
        -- La imagen que vive en los `valores` de la sección (su clave es
        -- «imagen», pero se mira cualquier valor de texto: ver más abajo)
        SELECT v #>> '{}'
          FROM ecommerce.secciones s, jsonb_each(s.valores) e(k, v)
         WHERE s.id = ANY (v_ids) AND jsonb_typeof(v) = 'string'
           AND (v #>> '{}') ~ '^[A-Za-z0-9]{10,}\.(jpg|jpeg|png|webp|gif)$'
        UNION ALL
        SELECT v #>> '{}'
          FROM ecommerce.secciones s, jsonb_each(s.valores_tarjeta) e(k, v)
         WHERE s.id = ANY (v_ids) AND jsonb_typeof(v) = 'string'
           AND (v #>> '{}') ~ '^[A-Za-z0-9]{10,}\.(jpg|jpeg|png|webp|gif)$'
        UNION ALL
        -- Las de los elementos
        SELECT el.imagen FROM ecommerce.seccion_elementos el WHERE el.seccion_id = ANY (v_ids)
        UNION ALL
        SELECT el.imagen_movil FROM ecommerce.seccion_elementos el WHERE el.seccion_id = ANY (v_ids)
        -- LAS DE LA GALERÍA DE UN BANNER NO SE COPIAN, Y ES A PROPÓSITO: ésas
        -- salen de la biblioteca de imágenes de la tienda
        -- (`storage/app/ecommerce/imagenes`), que es una sola para toda la
        -- página web y de la que NO SE BORRA NUNCA —una imagen puede estar
        -- puesta en tres pantallas y citada dentro del HTML de otras dos—. El
        -- nombre se comparte sin riesgo, y copiarlas sería llenar la
        -- biblioteca de duplicados que nadie reconoce. La FILA sí se copia, y
        -- la galería es nueva: quitar la imagen en una página no la quita en
        -- la otra, que es lo que de verdad importa.
      ) t
     WHERE f IS NOT NULL AND btrim(f) <> '';

    RETURN jsonb_build_object('success', true,
        'message', format('%s fichero(s) que copiar de «%s»', jsonb_array_length(v_lista), v_nombre),
        'data', jsonb_build_object('ficheros', v_lista, 'secciones', to_jsonb(v_ids)));
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. LA COPIA
-- ----------------------------------------------------------------------------
-- `p_datos` es el formulario (nombre, ruta, título, texto, fondo, activo) más
-- dos cosas de la copia:
--
--     secciones   los ids a copiar, en su orden; sin ella, todas
--     ficheros    { "viejo.webp": "nuevo.webp" }, lo que PHP ya copió
--
-- LA FICHA SE GUARDA POR LA PUERTA DE SIEMPRE (`fn_cuerpos_guardar`): ahí
-- viven la dirección única, las direcciones que la tienda no deja usar y la
-- regla de que el principal no apunta a nada. Una segunda puerta sería una
-- segunda copia de esas reglas, y la que se olvidara sería ésta.
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_clonar(
    p_origen         bigint,
    p_datos          jsonb,
    p_usuario_id     bigint      DEFAULT NULL,
    p_usuario_login  varchar     DEFAULT NULL,
    p_usuario_nombre varchar     DEFAULT NULL,
    p_ip_address     inet        DEFAULT NULL,
    p_user_agent     text        DEFAULT NULL,
    p_request_id     uuid        DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE
    v_origen   ecommerce.cuerpos%ROWTYPE;
    v_ids      bigint[];
    v_mapa     jsonb := COALESCE(p_datos -> 'ficheros', '{}'::jsonb);
    v_datos    jsonb;
    v_nuevo    bigint;
    v_s        ecommerce.secciones%ROWTYPE;
    v_nueva    bigint;
    v_galeria  bigint;
    v_cuantas  integer := 0;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.cuerpos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT * INTO v_origen FROM ecommerce.cuerpos
     WHERE id = p_origen AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Esa página no existe' USING ERRCODE = 'P0013';
    END IF;

    v_ids := ecommerce.fn_cuerpos_clonar_secciones(p_origen, p_datos -> 'secciones');

    -- Lo que no venga en el formulario, del origen. La COPIA NUNCA ES LA
    -- PRINCIPAL ni es fija aunque lo sea el origen: de principal hay una, y
    -- las fijas son las que la tienda necesita, que ya están todas.
    --
    -- Y NACE SIN CATÁLOGO: la casilla la pone después `fn_cuerpo_catalogo_al_dia`
    -- mirando las secciones que se copiaron. Si se mandara aquí en true,
    -- `fn_cuerpos_guardar` crearía una sección de catálogo y la copia de la del
    -- origen sería la segunda.
    v_datos := jsonb_build_object(
                   'titulo',             v_origen.titulo,
                   'descripcion',        v_origen.descripcion,
                   'fondo',              v_origen.fondo,
                   'activo',             v_origen.activo)
               || (COALESCE(p_datos, '{}'::jsonb) - 'secciones' - 'ficheros'
                                                  - 'seccion_productos_id')
               || jsonb_build_object('catalogo', false);

    v_nuevo := (ecommerce.fn_cuerpos_guardar(NULL, v_datos,
                    p_usuario_id, p_usuario_login, p_usuario_nombre,
                    p_ip_address, p_user_agent, p_request_id) -> 'data' ->> 'id')::bigint;

    -- EL FONDO EN IMAGEN NO VIAJA EN `fn_cuerpos_guardar` —ésa escribe la fila
    -- entera y por eso las imágenes van por su propia puerta—, así que aquí se
    -- pone a mano, ya con los ficheros copiados.
    UPDATE ecommerce.cuerpos
       SET fondo_imagen       = ecommerce.fn_cuerpos_clonar_fichero(v_origen.fondo_imagen, v_mapa),
           fondo_imagen_movil = ecommerce.fn_cuerpos_clonar_fichero(v_origen.fondo_imagen_movil, v_mapa),
           -- Sin imagen no decide nada, igual que al guardar
           fondo_transparente = v_origen.fondo_transparente AND v_origen.fondo_imagen IS NOT NULL
     WHERE id = v_nuevo;

    -- ---- Las secciones, en el orden pedido ----
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    FOR v_s IN
        SELECT s.* FROM unnest(v_ids) WITH ORDINALITY x(id, n)
          JOIN ecommerce.secciones s ON s.id = x.id
         ORDER BY x.n
    LOOP
        -- UNA GALERÍA NUEVA PARA EL BANNER COPIADO. Compartir la del origen
        -- sería que añadir una imagen en una página la enseñara en la otra, y
        -- que vaciar la papelera de una se llevara la galería de las dos.
        v_galeria := NULL;
        IF v_s.galeria_id IS NOT NULL THEN
            v_galeria := nextval('ecommerce.galerias_id_seq');
            INSERT INTO ecommerce.galerias (id, clave, nombre, descripcion, tipo, mostrar, maximo)
            SELECT v_galeria, 'inicio_banner_' || v_galeria, g.nombre, g.descripcion,
                   g.tipo, g.mostrar, g.maximo
              FROM ecommerce.galerias g WHERE g.id = v_s.galeria_id;

            INSERT INTO ecommerce.galerias_imagenes
                   (galeria_id, imagen, imagen_movil, nombre, enlace, nueva_pestana, mostrar_en,
                    desde, hasta, titulo, subtitulo, color, boton, orden, activo)
            SELECT v_galeria,
                   ecommerce.fn_cuerpos_clonar_fichero(i.imagen, v_mapa),
                   ecommerce.fn_cuerpos_clonar_fichero(i.imagen_movil, v_mapa),
                   i.nombre, i.enlace, i.nueva_pestana, i.mostrar_en,
                   i.desde, i.hasta, i.titulo, i.subtitulo, i.color, i.boton, i.orden, i.activo
              FROM ecommerce.galerias_imagenes i
             WHERE i.galeria_id = v_s.galeria_id AND i.deleted_at IS NULL
             ORDER BY i.orden, i.id;
        END IF;

        v_cuantas := v_cuantas + 1;

        INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible,
                                         galeria_id, grupo_id, producto_id,
                                         valores, valores_tarjeta, desde, hasta)
        VALUES (v_nuevo, v_s.plantilla_id, v_s.nombre, v_cuantas, v_s.visible,
                v_galeria, v_s.grupo_id, v_s.producto_id,
                ecommerce.fn_cuerpos_clonar_valores(v_s.valores, v_mapa),
                ecommerce.fn_cuerpos_clonar_valores(v_s.valores_tarjeta, v_mapa),
                v_s.desde, v_s.hasta)
        RETURNING id INTO v_nueva;

        -- LOS ELEMENTOS VAN CON SU SECCIÓN: no son una galería compartida,
        -- son las filas de esta sección (las tarjetas de una vitrina, los
        -- pasos de una cinta).
        INSERT INTO ecommerce.seccion_elementos (seccion_id, contenido_id, orden,
                                                 imagen, imagen_movil, grupo_id, producto_id, valores)
        SELECT v_nueva, el.contenido_id, el.orden,
               ecommerce.fn_cuerpos_clonar_fichero(el.imagen, v_mapa),
               ecommerce.fn_cuerpos_clonar_fichero(el.imagen_movil, v_mapa),
               el.grupo_id, el.producto_id,
               ecommerce.fn_cuerpos_clonar_valores(el.valores, v_mapa)
          FROM ecommerce.seccion_elementos el
         WHERE el.seccion_id = v_s.id
         ORDER BY el.orden, el.id;
    END LOOP;

    -- La casilla del catálogo, al día con lo que de verdad se copió
    PERFORM ecommerce.fn_cuerpo_catalogo_al_dia(v_nuevo);

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_cuantas = 0
                        THEN format('«%s» copiada de «%s», sin secciones',
                                    v_datos ->> 'nombre', v_origen.nombre)
                        ELSE format('«%s» copiada de «%s» con %s sección(es)',
                                    v_datos ->> 'nombre', v_origen.nombre, v_cuantas) END,
        'data', ecommerce.fn_cuerpos_json(v_nuevo));
END;
$$;

COMMENT ON FUNCTION ecommerce.fn_cuerpos_clonar(bigint, jsonb, bigint, varchar, varchar, inet, text, uuid)
IS 'Copia una página con las secciones que se le digan. Los ficheros los copia PHP antes y los pasa en p_datos->ficheros.';

-- ----------------------------------------------------------------------------
-- 6. COMPROBACIÓN
-- ----------------------------------------------------------------------------
-- Clona una página de verdad —con un banner, su galería, una sección con
-- elementos y una imagen en los valores— y mira que la copia tenga lo suyo y
-- no lo del original. Todo se borra al final del bloque.
DO $comprobar$
DECLARE
    v_falta      text[] := '{}';
    v_origen     bigint;
    v_copia      bigint;
    v_pl_banner  bigint;
    v_pl_vitrina bigint;
    v_s_banner   bigint;
    v_s_vitrina  bigint;
    v_galeria    bigint;
    v_ficheros   jsonb;
    v_resultado  jsonb;
    v_copia_gal  bigint;
    v_n          integer;
    v_txt        text;
    v_contenido  bigint;
BEGIN
    SELECT id INTO v_pl_banner  FROM ecommerce.plantillas WHERE codigo = 'banner_simple';
    SELECT id INTO v_pl_vitrina FROM ecommerce.plantillas WHERE codigo = 'vitrina_imagenes';
    SELECT id INTO v_contenido FROM ecommerce.plantilla_contenidos WHERE plantilla_id = v_pl_vitrina LIMIT 1;
    IF v_pl_banner IS NULL OR v_pl_vitrina IS NULL OR v_contenido IS NULL THEN
        RAISE EXCEPTION 'Faltan las plantillas con las que se comprueba';
    END IF;

    -- ---- Una página de origen, con lo que puede llevar dentro ----
    INSERT INTO ecommerce.cuerpos (nombre, ruta, titulo, descripcion, fondo,
                                   fondo_imagen, fondo_transparente, catalogo, activo)
    VALUES ('ZZ prueba clonar', 'zz-prueba-clonar', 'Un titulo', 'Un texto', '#eef4ff',
            'ZZPRUEBAFONDO0000000000000000000000000.webp', true, false, true)
    RETURNING id INTO v_origen;

    v_galeria := nextval('ecommerce.galerias_id_seq');
    INSERT INTO ecommerce.galerias (id, clave, nombre, descripcion, tipo, maximo)
    VALUES (v_galeria, 'inicio_banner_' || v_galeria, 'ZZ galeria', 'prueba', 'banner', 10);
    INSERT INTO ecommerce.galerias_imagenes (galeria_id, imagen, nombre, orden, activo)
    VALUES (v_galeria, 'ZZPRUEBABANNER000000000000000000000000.webp', 'una', 1, true);

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible, galeria_id, valores)
    VALUES (v_origen, v_pl_banner, 'ZZ banner', 1, true, v_galeria,
            jsonb_build_object('imagen', 'ZZPRUEBAIMAGEN000000000000000000000000.webp',
                               'titulo', 'No soy un fichero'))
    RETURNING id INTO v_s_banner;

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible, valores)
    VALUES (v_origen, v_pl_vitrina, 'ZZ vitrina', 2, false, '{}'::jsonb)
    RETURNING id INTO v_s_vitrina;

    INSERT INTO ecommerce.seccion_elementos (seccion_id, contenido_id, orden, imagen, valores)
    VALUES (v_s_vitrina, v_contenido, 1, 'ZZPRUEBAELEMENTO00000000000000000000000.webp',
            jsonb_build_object('texto', 'hola'));

    -- ---- 1. Los ficheros que hacen falta ----
    v_ficheros := ecommerce.fn_cuerpos_clonar_ficheros(v_origen, NULL) -> 'data' -> 'ficheros';
    -- Tres y no cuatro: la imagen de la galería sale de la biblioteca compartida
    IF jsonb_array_length(v_ficheros) <> 3 THEN
        v_falta := array_append(v_falta, 'los ficheros a copiar no son los tres: '
                                         || v_ficheros::text);
    END IF;

    -- ---- 2. La copia, con el mapa de ficheros que habría hecho PHP ----
    v_resultado := ecommerce.fn_cuerpos_clonar(v_origen,
        jsonb_build_object(
            'nombre', 'ZZ prueba clonar (copia)',
            'ruta',   'zz-prueba-clonar-copia',
            'ficheros', jsonb_build_object(
                'ZZPRUEBAFONDO0000000000000000000000000.webp',    'NUEVOFONDO.webp',
                'ZZPRUEBAIMAGEN000000000000000000000000.webp',    'NUEVAIMAGEN.webp',
                'ZZPRUEBAELEMENTO00000000000000000000000.webp',   'NUEVOELEMENTO.webp')),
        NULL, 'comprobacion');
    v_copia := (v_resultado -> 'data' ->> 'id')::bigint;

    IF v_copia IS NULL OR v_copia = v_origen THEN
        RAISE EXCEPTION 'La copia no se creó: %', v_resultado::text;
    END IF;

    -- ---- La ficha ----
    SELECT count(*) INTO v_n FROM ecommerce.cuerpos
     WHERE id = v_copia AND nombre = 'ZZ prueba clonar (copia)' AND ruta = 'zz-prueba-clonar-copia'
       AND titulo = 'Un titulo' AND descripcion = 'Un texto' AND fondo = '#eef4ff'
       AND fondo_imagen = 'NUEVOFONDO.webp' AND fondo_transparente AND NOT principal AND NOT fijo;
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'la ficha de la copia no salió del origen');
    END IF;

    -- ---- Las secciones ----
    SELECT count(*) INTO v_n FROM ecommerce.secciones WHERE cuerpo_id = v_copia AND deleted_at IS NULL;
    IF v_n <> 2 THEN
        v_falta := array_append(v_falta, 'la copia no tiene las dos secciones, tiene ' || v_n);
    END IF;

    SELECT count(*) INTO v_n FROM ecommerce.secciones
     WHERE cuerpo_id = v_copia AND nombre = 'ZZ banner' AND orden = 1 AND visible
       AND valores ->> 'imagen' = 'NUEVAIMAGEN.webp'
       AND valores ->> 'titulo' = 'No soy un fichero';
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'el banner copiado no tiene su imagen nueva (y el texto intacto)');
    END IF;

    -- ---- La galería: suya, no la del origen ----
    SELECT galeria_id INTO v_copia_gal FROM ecommerce.secciones
     WHERE cuerpo_id = v_copia AND nombre = 'ZZ banner';
    IF v_copia_gal IS NULL OR v_copia_gal = v_galeria THEN
        v_falta := array_append(v_falta, 'el banner copiado comparte la galería del original');
    ELSE
        SELECT count(*) INTO v_n FROM ecommerce.galerias_imagenes
         WHERE galeria_id = v_copia_gal
           AND imagen = 'ZZPRUEBABANNER000000000000000000000000.webp';
        IF v_n <> 1 THEN
            v_falta := array_append(v_falta, 'la galería copiada no trae su imagen (que se comparte, no se copia)');
        END IF;
        SELECT clave INTO v_txt FROM ecommerce.galerias WHERE id = v_copia_gal;
        IF v_txt IS DISTINCT FROM 'inicio_banner_' || v_copia_gal THEN
            v_falta := array_append(v_falta, 'la galería copiada no tiene su propia clave');
        END IF;
    END IF;

    -- ---- Los elementos ----
    SELECT count(*) INTO v_n
      FROM ecommerce.seccion_elementos el
      JOIN ecommerce.secciones s ON s.id = el.seccion_id
     WHERE s.cuerpo_id = v_copia AND el.imagen = 'NUEVOELEMENTO.webp'
       AND el.valores ->> 'texto' = 'hola';
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'el elemento no se copió con su imagen nueva');
    END IF;

    -- ---- Y el original sigue como estaba ----
    SELECT count(*) INTO v_n FROM ecommerce.secciones
     WHERE cuerpo_id = v_origen AND galeria_id = v_galeria
       AND valores ->> 'imagen' = 'ZZPRUEBAIMAGEN000000000000000000000000.webp';
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'clonar le cambió algo al original');
    END IF;

    -- ---- Una lista de secciones inventada no cuela ----
    BEGIN
        PERFORM ecommerce.fn_cuerpos_clonar(v_origen,
            jsonb_build_object('nombre', 'ZZ no', 'ruta', 'zz-no',
                               'secciones', jsonb_build_array(v_s_banner, 999999999)),
            NULL, 'comprobacion');
        v_falta := array_append(v_falta, 'se copió una sección que no es de esa página');
    EXCEPTION WHEN SQLSTATE 'P0013' THEN NULL;
    END;

    -- ---- Copiando sólo una, se copia sólo una ----
    v_resultado := ecommerce.fn_cuerpos_clonar(v_origen,
        jsonb_build_object('nombre', 'ZZ prueba clonar (media)', 'ruta', 'zz-prueba-clonar-media',
                           'secciones', jsonb_build_array(v_s_vitrina)),
        NULL, 'comprobacion');
    SELECT count(*) INTO v_n FROM ecommerce.secciones
     WHERE cuerpo_id = (v_resultado -> 'data' ->> 'id')::bigint AND deleted_at IS NULL;
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'eligiendo una sección se copiaron ' || v_n);
    END IF;

    -- ---- Limpieza: sólo lo de esta comprobación ----
    DELETE FROM ecommerce.seccion_elementos el
     USING ecommerce.secciones s
     WHERE s.id = el.seccion_id AND s.cuerpo_id IN (v_origen, v_copia,
           (v_resultado -> 'data' ->> 'id')::bigint);
    DELETE FROM ecommerce.galerias_imagenes
     WHERE galeria_id IN (SELECT galeria_id FROM ecommerce.secciones
                           WHERE cuerpo_id IN (v_origen, v_copia) AND galeria_id IS NOT NULL);
    DELETE FROM ecommerce.secciones
     WHERE cuerpo_id IN (v_origen, v_copia, (v_resultado -> 'data' ->> 'id')::bigint);
    DELETE FROM ecommerce.galerias WHERE id IN (v_galeria, v_copia_gal);
    DELETE FROM ecommerce.cuerpos
     WHERE id IN (v_origen, v_copia, (v_resultado -> 'data' ->> 'id')::bigint);

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'La comprobacion fallo:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'Comprobado: una página clonada con su fondo, su banner con galería propia, sus elementos y sus ficheros traducidos; el original intacto, y la lista de secciones validada.';
END;
$comprobar$;

COMMIT;
