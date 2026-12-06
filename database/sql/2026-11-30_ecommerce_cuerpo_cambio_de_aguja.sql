-- ============================================================================
-- ECOMMERCE · EL CAMBIO DE AGUJA: LA TIENDA PASA AL MOTOR DE PLANTILLAS
-- ============================================================================
-- ETAPA 3 (segunda mitad). Hasta ahora la tienda leía `inicio_secciones` y el
-- motor estaba al lado sin que nadie lo mirara. Aquí se cambia la aguja:
--
--     fn_cuerpo_publico          ← el cuerpo de la gemela (lee `secciones`)
--     fn_cuerpo_sembrar          → NO CREA NADA: una página nace vacía
--     fn_cuerpo_catalogo_sincronizar, fn_cuerpos_json, fn_cuerpos_eliminar,
--     fn_cuerpos_papelera_vaciar, fn_cuerpos_guardar
--                                → todas pasan a `secciones`
--
-- LA PRUEBA ES LA MISMA DE LA ETAPA 2, PERO AL REVÉS: antes de tocar nada se
-- guarda en una tabla temporal lo que la tienda recibe HOY en cada página, y al
-- final se exige que la función nueva devuelva exactamente eso. Si una página
-- cambia aunque sea en un byte, el fichero entero se va atrás.
--
-- LO QUE NO SE TOCA: `inicio_secciones` sigue en su sitio con sus datos y sus
-- funciones. Nadie la lee desde la tienda, pero mientras no se jubile (etapa 4)
-- es la red de seguridad: si algo saliera mal, volver atrás es volver a poner
-- el cuerpo viejo en esta función, y los datos están.
--
-- CÓMO SE APLICA
--     psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_cuerpo_cambio_de_aguja.sql
--
-- PARA PROBAR SIN DEJAR RASTRO: cambiar el COMMIT del final por ROLLBACK.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 0. LO QUE LA TIENDA RECIBE HOY
-- ----------------------------------------------------------------------------
-- Página por página, antes de cambiar nada. La comprobación del final compara
-- contra esto. El NULL de la lista es la portada: la tienda la pide sin ruta.
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE antes_de_la_aguja ON COMMIT DROP AS
SELECT r.ruta, ecommerce.fn_cuerpo_publico(r.ruta) AS json
  FROM (SELECT c.ruta FROM ecommerce.cuerpos c WHERE c.deleted_at IS NULL
         UNION ALL SELECT NULL) r;


-- ----------------------------------------------------------------------------
-- 1. LA FUNCIÓN QUE LEE LA TIENDA
-- ----------------------------------------------------------------------------
-- Cuerpo idéntico al de `fn_cuerpo_publico_nuevo`, que la etapa 2 dejó probada
-- contra la vieja. Lo único que cambia frente a la de ayer es de dónde salen
-- los valores: en vez de 45 columnas, `fn_campo_valor(valores, plantilla,
-- clave)`, que resuelve el valor guardado o el de fábrica de la plantilla.
--
-- LOS `COALESCE` DE LA VIEJA NO ESTÁN, y no es un descuido: 'rotativo',
-- 'circulo', 'tienda', 'normal' e 'imagen' son ahora el valor de fábrica del
-- campo en el catálogo. Cambiar uno allí lo cambia en la tienda y en la
-- pantalla a la vez, que es lo que se quería ganar.
--
-- LOS NÚMEROS SE CONVIERTEN A MANO (`::smallint`): `fn_campo_valor` devuelve
-- texto, y un '5' en el json no es lo mismo que un 5.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpo_publico(p_ruta text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    WITH elegido AS (
        SELECT c.*
          FROM ecommerce.cuerpos c
         WHERE c.deleted_at IS NULL AND c.activo
           AND CASE WHEN nullif(btrim(COALESCE(p_ruta, '')), '') IS NULL
                    THEN c.principal
                    ELSE c.ruta = lower(btrim(p_ruta)) END
    ),
    visibles AS (
        SELECT pl.codigo, s.orden, s.grupo_id, g.clave AS galeria_clave,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'disposicion')  AS disposicion,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'vista')        AS banner_vista,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'segundos')::smallint   AS segundos,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'por_pagina')::smallint AS por_pagina,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'forma')        AS forma,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'alcance')      AS alcance,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'titulo')       AS titulo,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'subtitulo')    AS subtitulo,
               ecommerce.fn_rotulo_estilo(
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'rotulo_tamano'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'rotulo_color'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'rotulo_fuente')) AS estilo,
               -- Los de la tarjeta salen de SU plantilla, que es otra
               ecommerce.fn_botones_colores(
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_favorito_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_favorito_texto'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_carrito_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_carrito_texto'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_whatsapp_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_whatsapp_texto'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_tarjeta_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'boton_tarjeta_texto')) AS botones,
               ecommerce.fn_tarjeta_colores(
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'tarjeta_fondo_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'tarjeta_borde_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'descuento_color'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'descuento_texto'),
                   -- La cinta de la esquina es de la SECCIÓN, no de la tarjeta
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'etiqueta'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'etiqueta_color'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'etiqueta_texto'),
                   ecommerce.fn_campo_valor(s.valores_tarjeta, pl.tarjeta_id, 'tarjeta_sombra')) AS tarjeta,
               ecommerce.fn_seccion_imagen(
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'disposicion'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'imagen'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'imagen_alt'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'imagen_enlace'),
                   ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'imagen_nueva_pestana')::boolean) AS imagen,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'alto')        AS alto,
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'alto_imagen') AS alto_imagen,
               e.categoria_id, e.marca_id
          FROM elegido e
          JOIN ecommerce.secciones s ON s.cuerpo_id = e.id AND s.deleted_at IS NULL
          JOIN ecommerce.plantillas pl ON pl.id = s.plantilla_id
          LEFT JOIN ecommerce.galerias g ON g.id = s.galeria_id
         WHERE s.visible AND ecommerce.fn_vigente(s.desde, s.hasta)
           AND ecommerce.fn_inicio_seccion_viva(s.grupo_id)
    ),
    armadas AS (
        SELECT v.orden, v.titulo, v.subtitulo, v.estilo, v.alto,
               CASE
                   WHEN v.codigo = 'productos' THEN
                        jsonb_build_object('clave', 'productos',
                            'id', v.grupo_id,
                            'segundos', v.segundos,
                            'por_pagina', v.por_pagina,
                            'botones', v.botones,
                            'tarjeta', v.tarjeta,
                            'imagen', v.imagen) || pag.datos
                   WHEN v.codigo = 'banner_principal' THEN
                        jsonb_build_object('clave', v.codigo,
                            'alto_imagen', v.alto_imagen,
                            'segundos', v.segundos,
                            'por_pagina', v.por_pagina,
                            'imagenes', COALESCE(ecommerce.fn_galerias_publica(
                                COALESCE(v.galeria_clave, 'inicio_banner')) -> 'imagenes', '[]'::jsonb))
                   WHEN v.codigo = 'banner_simple' THEN
                        jsonb_build_object('clave', 'banner_simple',
                            'vista', v.banner_vista,
                            'alto_imagen', v.alto_imagen,
                            'segundos', v.segundos,
                            'por_pagina', v.por_pagina,
                            'imagenes', COALESCE(ecommerce.fn_galerias_publica(v.galeria_clave) -> 'imagenes', '[]'::jsonb))
                   WHEN v.codigo = 'mosaico' THEN
                        jsonb_build_object('clave', v.codigo,
                            'categorias', CASE
                                WHEN v.alcance = 'cuerpo' AND v.categoria_id IS NOT NULL
                                     THEN ecommerce.fn_categorias_promocion_hijas_publicas(v.categoria_id)
                                ELSE ecommerce.fn_categorias_promocion_publicas() END)
                   WHEN v.codigo = 'categorias_destacadas' THEN
                        jsonb_build_object('clave', v.codigo,
                            'forma', v.forma,
                            'categorias', CASE
                                WHEN v.alcance = 'cuerpo' AND v.categoria_id IS NOT NULL
                                     THEN ecommerce.fn_categorias_hijas_publicas(v.categoria_id)
                                WHEN v.alcance = 'cuerpo' AND v.marca_id IS NOT NULL
                                     THEN ecommerce.fn_categorias_de_marca_publicas(v.marca_id)
                                ELSE ecommerce.fn_categorias_destacadas_publicas() END)
                   WHEN v.codigo = 'marcas_promocion' THEN
                        jsonb_build_object('clave', v.codigo,
                            'marcas', ecommerce.fn_marcas_promocion_publicas())
                   WHEN v.codigo = 'marcas' THEN
                        jsonb_build_object('clave', v.codigo,
                            'marcas', CASE
                                WHEN v.alcance = 'cuerpo' AND v.categoria_id IS NOT NULL
                                     THEN ecommerce.fn_marcas_de_categoria_publicas(v.categoria_id)
                                ELSE ecommerce.fn_marcas_publicas() END)
                   WHEN v.codigo = 'catalogo' THEN
                        jsonb_build_object('clave', 'catalogo',
                            'por_pagina', v.por_pagina,
                            'botones', v.botones,
                            'tarjeta', v.tarjeta)
                   ELSE NULL
               END AS seccion
          FROM visibles v
          LEFT JOIN LATERAL (
              SELECT CASE
                  WHEN v.grupo_id IS NULL THEN NULL
                  WHEN v.disposicion = 'paginada' THEN (
                      SELECT jsonb_build_object(
                                 'productos',     p.pagina -> 'productos',
                                 'total',         p.pagina -> 'total',
                                 'por_pagina',    p.pagina -> 'por_pagina',
                                 'ultima_pagina', p.pagina -> 'ultima_pagina',
                                 'facetas',       p.pagina -> 'opciones' -> 'facetas')
                        FROM (SELECT ecommerce.fn_tienda_productos(jsonb_build_object(
                                         'seccion_productos', v.grupo_id,
                                         'per_page',   COALESCE(v.por_pagina, 12))) AS pagina) p)
                  ELSE jsonb_build_object('productos',
                           ecommerce.fn_grupo_productos_publico(v.grupo_id))
              END AS datos
          ) pag ON true
    )
    SELECT jsonb_build_object(
        'cuerpo', (SELECT jsonb_build_object(
                       'id',          e.id,
                       'ruta',        e.ruta,
                       'url',         CASE WHEN e.principal THEN '/' ELSE '/' || e.ruta END,
                       'principal',   e.principal,
                       'titulo',      e.titulo,
                       'descripcion', e.descripcion,
                       'fondo',       e.fondo,
                       'catalogo',    e.catalogo,
                       'categoria_id', e.categoria_id,
                       'categoria',   (SELECT COALESCE(w.nombre_web, c.nombre)
                                         FROM inventarios.categorias c
                                         LEFT JOIN ecommerce.categorias_web w ON w.categoria_id = c.id
                                        WHERE c.id = e.categoria_id),
                       'categoria_ruta', inventarios.fn_categoria_ruta(e.categoria_id),
                       'categorias_base', to_jsonb(ecommerce.fn_categorias_rama(e.categoria_id)),
                       'marca_id',    e.marca_id,
                       'marca',       (SELECT m.nombre FROM inventarios.marcas m WHERE m.id = e.marca_id))
                     FROM elegido e),
        'secciones', COALESCE((
            SELECT jsonb_agg(
                       a.seccion || jsonb_build_object('titulo', a.titulo, 'subtitulo', a.subtitulo,
                                                       'estilo', a.estilo, 'alto', a.alto)
                       ORDER BY a.orden)
              FROM armadas a
             WHERE a.seccion IS NOT NULL
               AND (a.seccion -> 'imagenes'   IS NULL OR jsonb_array_length(a.seccion -> 'imagenes') > 0)
               AND (a.seccion -> 'categorias' IS NULL OR jsonb_array_length(a.seccion -> 'categorias') > 0)
               AND (a.seccion -> 'marcas'     IS NULL OR jsonb_array_length(a.seccion -> 'marcas') > 0)
               AND (a.seccion -> 'productos'  IS NULL OR jsonb_array_length(a.seccion -> 'productos') > 0)
            ), '[]'::jsonb))
     WHERE EXISTS (SELECT 1 FROM elegido);
$fn$;

COMMENT ON FUNCTION ecommerce.fn_cuerpo_publico(text) IS
    'Una página de la tienda entera: su cuerpo y sus secciones visibles en orden. Lee el motor de plantillas (ecommerce.secciones) desde el 30/11/2026.';


-- ----------------------------------------------------------------------------
-- 2. UNA PÁGINA NUEVA NACE VACÍA
-- ----------------------------------------------------------------------------
-- ESTO ES EL CAMBIO QUE SE PIDIÓ. Antes, crear una página copiaba las
-- secciones de fábrica del principal y las dejaba apagadas: había que entrar a
-- apagar lo que no se usaba, y la lista enseñaba seis cosas que no estaban en
-- la página. Ahora nace sin nada y se añade sección por sección.
--
-- LA FUNCIÓN SE QUEDA aunque no haga nada, porque `fn_cuerpos_guardar` la
-- llama y su valor de vuelta es el que decide el mensaje de «creado». Borrarla
-- sería tocar dos funciones para que una no haga nada.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpo_sembrar(p_cuerpo_id bigint)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $fn$
    SELECT 0;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_cuerpo_sembrar(bigint) IS
    'Ya no siembra nada: desde el 30/11/2026 una página nace vacía y las secciones se añaden una a una.';


-- ----------------------------------------------------------------------------
-- 3. LA CASILLA DEL CATÁLOGO
-- ----------------------------------------------------------------------------
-- Es un atajo de la ficha del cuerpo: lo mismo que añadir una sección de tipo
-- «Catálogo», pero a mano de quien crea la página. Pasa a `secciones`.
--
-- SE APAGA, NO SE BORRA: borrarla se llevaría los colores que se le hubieran
-- puesto, y volver a marcar la casilla los daría por perdidos sin decir nada.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpo_catalogo_sincronizar(p_cuerpo_id bigint, p_quiere boolean)
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE
    v_plantilla bigint;
    v_seccion   bigint;
    v_orden     integer;
BEGIN
    SELECT id INTO v_plantilla FROM ecommerce.plantillas WHERE codigo = 'catalogo';
    IF v_plantilla IS NULL THEN
        RAISE EXCEPTION 'El catálogo de plantillas no tiene el tipo «catalogo»' USING ERRCODE = 'P0013';
    END IF;

    SELECT id INTO v_seccion FROM ecommerce.secciones
     WHERE cuerpo_id = p_cuerpo_id AND plantilla_id = v_plantilla AND deleted_at IS NULL
     ORDER BY orden, id LIMIT 1;

    IF COALESCE(p_quiere, false) THEN
        IF v_seccion IS NOT NULL THEN
            UPDATE ecommerce.secciones SET visible = true WHERE id = v_seccion;
        ELSE
            -- Al final de lo que haya: es la parte larga de la página, y
            -- encima de las secciones de productos las dejaría sin ver.
            SELECT COALESCE(max(orden), 0) + 1 INTO v_orden
              FROM ecommerce.secciones WHERE cuerpo_id = p_cuerpo_id AND deleted_at IS NULL;

            INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible)
            VALUES (p_cuerpo_id, v_plantilla, 'Catálogo', v_orden, true);
        END IF;
    ELSE
        UPDATE ecommerce.secciones SET visible = false
         WHERE cuerpo_id = p_cuerpo_id AND plantilla_id = v_plantilla AND deleted_at IS NULL;
    END IF;
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 4. CUÁNTAS SECCIONES TIENE UNA PÁGINA
-- ----------------------------------------------------------------------------
-- Pasa a contar `secciones`, y cuenta DOS cosas: cuántas tiene y cuántas se
-- ven. La pantalla enseña «3/7», que es lo que de verdad hay en la página; con
-- un solo número no se distingue una página llena de una llena de apagadas.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_json(p_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
        'id',           c.id,
        'nombre',       c.nombre,
        'ruta',         c.ruta,
        'principal',    c.principal,
        -- La dirección de verdad, armada aquí: el principal vive en la raíz y
        -- que lo sepan la pantalla y la tienda por separado es pedir que un
        -- día una de las dos se olvide.
        'url',          CASE WHEN c.principal THEN '/' ELSE '/' || c.ruta END,
        -- Lo decide el servidor, como `fija` en las secciones
        'destino',      CASE WHEN c.principal              THEN 'inicio'
                             WHEN c.categoria_id IS NOT NULL THEN 'categoria'
                             WHEN c.marca_id IS NOT NULL     THEN 'marca'
                             ELSE 'libre' END,
        'categoria_id', c.categoria_id,
        -- Con su ruta entera («Vehículos > Movilidad»): fuera del árbol, el
        -- nombre suelto no dice de qué categoría se habla
        'categoria',    inventarios.fn_categoria_ruta(c.categoria_id),
        'marca_id',     c.marca_id,
        'marca',        (SELECT m.nombre FROM inventarios.marcas m WHERE m.id = c.marca_id),
        'titulo',       c.titulo,
        'descripcion',  c.descripcion,
        'fondo',        c.fondo,
        'catalogo',     c.catalogo,
        'activo',       c.activo,
        'secciones',    (SELECT count(*) FROM ecommerce.secciones s
                          WHERE s.cuerpo_id = c.id AND s.deleted_at IS NULL
                            AND ecommerce.fn_inicio_seccion_viva(s.grupo_id)),
        'visibles',     (SELECT count(*) FROM ecommerce.secciones s
                          WHERE s.cuerpo_id = c.id AND s.deleted_at IS NULL AND s.visible
                            AND ecommerce.fn_inicio_seccion_viva(s.grupo_id)),
        'estado',       CASE WHEN c.deleted_at IS NOT NULL THEN 'papelera'
                             WHEN NOT c.activo             THEN 'oculto'
                             WHEN c.principal              THEN 'principal'
                             ELSE 'visible' END,
        'deleted_at',   to_char(c.deleted_at, 'YYYY-MM-DD HH24:MI'),
        'deleted_by',   c.deleted_by,
        'updated_at',   to_char(c.updated_at, 'YYYY-MM-DD HH24:MI'),
        'updated_by',   c.updated_by)
      FROM ecommerce.cuerpos c
     WHERE c.id = p_id;
$fn$;


-- ----------------------------------------------------------------------------
-- 5. BORRAR UNA PÁGINA
-- ----------------------------------------------------------------------------
-- Igual que antes; lo único que cambia es qué tabla se cuenta para el mensaje.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_eliminar(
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
    v_nombre    text;
    v_principal boolean;
    v_fijo      boolean;
    v_cuantas   integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.cuerpos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT nombre, principal, fijo INTO v_nombre, v_principal, v_fijo
      FROM ecommerce.cuerpos WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese cuerpo no existe' USING ERRCODE = 'P0013';
    END IF;
    IF v_principal THEN
        RAISE EXCEPTION 'No se puede borrar el cuerpo principal: es la página de entrada de la tienda'
              USING ERRCODE = 'P0015';
    END IF;

    -- Las páginas que la tienda necesita tampoco: /shop es el destino de
    -- los enlaces del menú, del buscador y de todos los filtros.
    IF v_fijo THEN
        RAISE EXCEPTION 'No se puede borrar «%»: la tienda la necesita para funcionar', v_nombre
              USING ERRCODE = 'P0015';
    END IF;

    SELECT count(*) INTO v_cuantas FROM ecommerce.secciones
     WHERE cuerpo_id = p_id AND deleted_at IS NULL;

    -- A la papelera, con sus secciones intactas: restaurar lo devuelve entero
    UPDATE ecommerce.cuerpos
       SET deleted_at = CURRENT_TIMESTAMP, deleted_by = p_usuario_login
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE v_cuantas
            WHEN 0 THEN format('Cuerpo «%s» enviado a la papelera', v_nombre)
            WHEN 1 THEN format('Cuerpo «%s» enviado a la papelera con su sección', v_nombre)
            ELSE format('Cuerpo «%s» enviado a la papelera con sus %s secciones', v_nombre, v_cuantas) END,
        'data', ecommerce.fn_cuerpos_json(p_id));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 6. VACIAR LA PAPELERA DE PÁGINAS
-- ----------------------------------------------------------------------------
-- Borra las dos tablas de secciones mientras conviven: la nueva porque es la
-- que manda, y la vieja porque sus filas siguen apuntando al cuerpo con una
-- clave foránea y el DELETE del cuerpo fallaría.
--
-- LAS GALERÍAS DE SUS BANNERS SE VAN A MANO y en este orden: la sección apunta
-- a la galería y no al revés, así que ningún CASCADE las alcanza y se quedarían
-- para siempre sin dueño y sin pantalla desde donde borrarlas.
--
-- En órdenes seguidas y no en un WITH con varios DELETE: las ramas de un WITH
-- se ejecutan en el orden que quiera el motor, y aquí el orden es lo único que
-- impide que la galería se vaya antes que quien la referencia.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_papelera_vaciar(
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
    v_cuerpos   integer := 0;
    v_secciones integer := 0;
    v_galerias  bigint[];
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.cuerpos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT count(*) INTO v_secciones FROM ecommerce.secciones s
      JOIN ecommerce.cuerpos c ON c.id = s.cuerpo_id
     WHERE c.deleted_at IS NOT NULL;

    -- Sólo las galerías que nacieron con una sección: su clave es exactamente
    -- `inicio_banner_<su id>`. Las de clave fija —`inicio_banner`,
    -- `inicio_banner_simple`— son sitios del diseño de la tienda y tienen su
    -- propia pantalla.
    v_galerias := ARRAY(
        SELECT DISTINCT g.id
          FROM ecommerce.galerias g
          JOIN ecommerce.cuerpos c ON c.deleted_at IS NOT NULL
         WHERE g.clave = 'inicio_banner_' || g.id
           AND (EXISTS (SELECT 1 FROM ecommerce.secciones s
                         WHERE s.galeria_id = g.id AND s.cuerpo_id = c.id)
             OR EXISTS (SELECT 1 FROM ecommerce.inicio_secciones i
                         WHERE i.galeria_id = g.id AND i.cuerpo_id = c.id))
           -- Que no la esté usando además una sección de una página que se queda
           AND NOT EXISTS (SELECT 1 FROM ecommerce.secciones s2
                            JOIN ecommerce.cuerpos c2 ON c2.id = s2.cuerpo_id
                           WHERE s2.galeria_id = g.id AND c2.deleted_at IS NULL)
           AND NOT EXISTS (SELECT 1 FROM ecommerce.inicio_secciones i2
                            JOIN ecommerce.cuerpos c2 ON c2.id = i2.cuerpo_id
                           WHERE i2.galeria_id = g.id AND c2.deleted_at IS NULL));

    DELETE FROM ecommerce.galerias_imagenes WHERE galeria_id = ANY (v_galerias);

    DELETE FROM ecommerce.secciones s
     USING ecommerce.cuerpos c
     WHERE c.id = s.cuerpo_id AND c.deleted_at IS NOT NULL;

    DELETE FROM ecommerce.inicio_secciones s
     USING ecommerce.cuerpos c
     WHERE c.id = s.cuerpo_id AND c.deleted_at IS NOT NULL;

    DELETE FROM ecommerce.galerias WHERE id = ANY (v_galerias);

    DELETE FROM ecommerce.cuerpos WHERE deleted_at IS NOT NULL;
    GET DIAGNOSTICS v_cuerpos = ROW_COUNT;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_cuerpos = 0 THEN 'La papelera ya estaba vacía'
                        ELSE format('Borrados %s cuerpo(s) con sus %s sección(es)', v_cuerpos, v_secciones) END,
        'data', (ecommerce.fn_cuerpos_papelera_listar() -> 'data'));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7. GUARDAR UNA PÁGINA
-- ----------------------------------------------------------------------------
-- Igual que antes en todo menos en una línea: el atajo de «crear la página ya
-- con un grupo de productos dentro» pasa a `fn_secciones_crear`, y la sección
-- queda encendida porque un grupo que ya tiene productos se puede enseñar.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_guardar(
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
    v_id        bigint := p_id;
    v_nombre    text;
    v_ruta      text;
    v_categoria bigint;
    v_marca     bigint;
    v_principal boolean := false;
    v_fijo      boolean := false;
    v_ruta_vieja text;
    v_sembradas integer := 0;
    v_seccion_productos bigint;
    v_seccion_nombre text;
    v_nueva     bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.cuerpos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_id IS NOT NULL THEN
        SELECT principal, fijo, ruta INTO v_principal, v_fijo, v_ruta_vieja
          FROM ecommerce.cuerpos
         WHERE id = p_id AND deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Ese cuerpo no existe' USING ERRCODE = 'P0013';
        END IF;
    END IF;

    v_nombre    := btrim(COALESCE(p_datos ->> 'nombre', ''));
    v_ruta      := lower(btrim(COALESCE(p_datos ->> 'ruta', '')));
    v_categoria := nullif(btrim(COALESCE(p_datos ->> 'categoria_id', '')), '')::bigint;
    v_marca     := nullif(btrim(COALESCE(p_datos ->> 'marca_id', '')), '')::bigint;

    -- LA SECCIÓN CON LA QUE NACE LA PÁGINA, si eligieron uno al crearla.
    -- Es un atajo, igual que la casilla del catálogo: lo mismo se puede hacer
    -- después en el editor de secciones, pero una página recién creada está
    -- vacía y es justo el momento en que se le quiere meter algo.
    v_seccion_productos := nullif(btrim(COALESCE(p_datos ->> 'seccion_productos_id', '')), '')::bigint;

    -- El principal no apunta a nada, y se dice aquí para que el mensaje
    -- explique qué hacer; la tabla lo prohíbe igual por si entra por otro lado
    IF v_principal AND (v_categoria IS NOT NULL OR v_marca IS NOT NULL) THEN
        RAISE EXCEPTION 'El cuerpo principal es la entrada de la tienda: no puede ser además la página de una categoría o de una marca'
              USING ERRCODE = 'P0015';
    END IF;

    -- Una página fija no se muda: /shop es a donde apuntan el menú, el
    -- buscador y cada filtro, y moverla los rompería todos de golpe. Lo
    -- demás —nombre, título, fondo, secciones— se cambia con libertad.
    IF v_fijo AND v_ruta IS DISTINCT FROM v_ruta_vieja THEN
        RAISE EXCEPTION '«%» es una página que la tienda necesita: su dirección «/%» no se puede cambiar',
              v_nombre, v_ruta_vieja USING ERRCODE = 'P0015';
    END IF;

    PERFORM ecommerce.fn_cuerpos_validar(p_id, v_nombre, v_ruta, v_categoria, v_marca);

    IF p_id IS NULL THEN
        INSERT INTO ecommerce.cuerpos (nombre, ruta, categoria_id, marca_id, titulo, descripcion, fondo,
                                       catalogo, activo)
        VALUES (v_nombre, v_ruta, v_categoria, v_marca,
                ecommerce.fn_validar_texto(p_datos ->> 'titulo', 'El título de la página', 120),
                nullif(btrim(COALESCE(p_datos ->> 'descripcion', '')), ''),
                ecommerce.fn_validar_color(p_datos ->> 'fondo', 'El fondo de la página'),
                COALESCE((p_datos ->> 'catalogo')::boolean, false),
                COALESCE((p_datos ->> 'activo')::boolean, true))
        RETURNING id INTO v_id;

        -- VACÍA. Las secciones se añaden una a una desde el editor.
        v_sembradas := ecommerce.fn_cuerpo_sembrar(v_id);

        -- SÓLO AL CREAR. En una página que ya existe esto sería un segundo
        -- sitio donde decir lo que dice el editor de secciones, y el mismo
        -- grupo dos veces en la misma página lo rechaza la base.
        --
        -- Y SI EL GRUPO NO EXISTE, LA PÁGINA NO SE CREA: `crear` revienta y se
        -- va todo. Es lo que se quiere: una página que se pidió con productos
        -- y nace vacía es peor que un error.
        IF v_seccion_productos IS NOT NULL THEN
            v_nueva := (ecommerce.fn_secciones_crear(v_id,
                            (SELECT id FROM ecommerce.plantillas WHERE codigo = 'productos'),
                            jsonb_build_object('grupo_id', v_seccion_productos),
                            p_usuario_id, p_usuario_login, p_usuario_nombre,
                            p_ip_address, p_user_agent, p_request_id)
                        -> 'data' ->> 'id')::bigint;

            -- Encendida: una sección nueva nace apagada porque está vacía, y
            -- ésta no lo está — trae el grupo que se pidió.
            PERFORM ecommerce.fn_secciones_visible(v_nueva, true,
                p_usuario_id, p_usuario_login, p_usuario_nombre,
                p_ip_address, p_user_agent, p_request_id);

            SELECT nombre INTO v_seccion_nombre
              FROM ecommerce.grupos_productos WHERE id = v_seccion_productos;
        END IF;
    ELSE
        UPDATE ecommerce.cuerpos
           SET nombre       = v_nombre,
               ruta         = v_ruta,
               categoria_id = v_categoria,
               marca_id     = v_marca,
               titulo       = ecommerce.fn_validar_texto(p_datos ->> 'titulo', 'El título de la página', 120),
               descripcion  = nullif(btrim(COALESCE(p_datos ->> 'descripcion', '')), ''),
               -- El fondo de ESTA página; vacío, blanco
               fondo        = ecommerce.fn_validar_color(p_datos ->> 'fondo', 'El fondo de la página'),
               catalogo     = COALESCE((p_datos ->> 'catalogo')::boolean, false),
               -- El principal no se puede apagar: la tienda se quedaría sin
               -- página de entrada
               activo       = CASE WHEN principal THEN true
                                   ELSE COALESCE((p_datos ->> 'activo')::boolean, true) END
         WHERE id = p_id;
    END IF;

    -- El catálogo es una SECCIÓN; la casilla sólo la crea o la apaga
    PERFORM ecommerce.fn_cuerpo_catalogo_sincronizar(
        v_id, COALESCE((p_datos ->> 'catalogo')::boolean, false));

    RETURN jsonb_build_object('success', true,
        'message', CASE
            WHEN p_id IS NOT NULL THEN format('Cuerpo «%s» guardado', v_nombre)
            WHEN v_seccion_nombre IS NOT NULL
                THEN format('Cuerpo «%s» creado con «%s» dentro', v_nombre, v_seccion_nombre)
            ELSE format('Cuerpo «%s» creado, vacío: añádale secciones', v_nombre) END,
        'data', ecommerce.fn_cuerpos_json(v_id));
END;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta   text[] := ARRAY[]::text[];
    v_fila    record;
    v_cuantas integer := 0;
    v_cambia  text;
    v_cuerpo  bigint;
    v_id      bigint;
    v_antes   integer;
BEGIN
    -- ================= LO QUE LA TIENDA RECIBE, PÁGINA POR PÁGINA =================
    -- La prueba de todo el fichero: el json de ANTES contra el de AHORA.
    FOR v_fila IN SELECT a.ruta, a.json AS antes,
                         ecommerce.fn_cuerpo_publico(a.ruta) AS ahora
                    FROM antes_de_la_aguja a
    LOOP
        v_cuantas := v_cuantas + 1;
        IF v_fila.antes IS DISTINCT FROM v_fila.ahora THEN
            -- Qué cambió, no sólo que cambió: con veinte secciones, «distinto»
            -- no sirve para nada.
            SELECT string_agg(k, ', ') INTO v_cambia
              FROM (SELECT jsonb_object_keys(COALESCE(v_fila.antes, '{}'::jsonb)) AS k) t
             WHERE COALESCE(v_fila.antes, '{}'::jsonb) -> k
                   IS DISTINCT FROM COALESCE(v_fila.ahora, '{}'::jsonb) -> k;
            v_falta := array_append(v_falta, format(
                'la pagina %s cambio (en: %s); antes %s secciones, ahora %s',
                COALESCE(v_fila.ruta, '(la portada)'),
                COALESCE(v_cambia, 'toda la respuesta'),
                jsonb_array_length(COALESCE(v_fila.antes -> 'secciones', '[]'::jsonb)),
                jsonb_array_length(COALESCE(v_fila.ahora -> 'secciones', '[]'::jsonb))));
        END IF;
    END LOOP;

    IF v_cuantas = 0 THEN
        v_falta := array_append(v_falta, 'no se comparo ninguna pagina');
    END IF;

    -- ---- La portada tiene que traer algo: si sale vacia, algo se rompio ----
    IF jsonb_array_length(COALESCE(ecommerce.fn_cuerpo_publico(NULL) -> 'secciones', '[]'::jsonb)) = 0 THEN
        v_falta := array_append(v_falta, 'la portada de la tienda salio sin secciones');
    END IF;

    -- ---- Una ruta que no existe sigue devolviendo nada (el 404 de la tienda) ----
    IF ecommerce.fn_cuerpo_publico('zz-no-existe-esta-ruta') IS NOT NULL THEN
        v_falta := array_append(v_falta, 'una ruta inventada devolvio algo');
    END IF;

    -- ================= UNA PAGINA NUEVA NACE VACIA =================
    PERFORM ecommerce.fn_cuerpos_guardar(NULL,
        '{"nombre": "ZZ PRUEBA DE LA AGUJA", "ruta": "zz-prueba-de-la-aguja", "activo": false}'::jsonb,
        NULL, 'comprobacion');
    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE ruta = 'zz-prueba-de-la-aguja';
    IF v_cuerpo IS NULL THEN
        v_falta := array_append(v_falta, 'no se creo la pagina de prueba');
    ELSE
        IF EXISTS (SELECT 1 FROM ecommerce.secciones WHERE cuerpo_id = v_cuerpo) THEN
            v_falta := array_append(v_falta, 'la pagina nueva nacio con secciones: fn_cuerpo_sembrar sigue sembrando');
        END IF;
        IF EXISTS (SELECT 1 FROM ecommerce.inicio_secciones WHERE cuerpo_id = v_cuerpo) THEN
            v_falta := array_append(v_falta, 'la pagina nueva sembro en la tabla vieja');
        END IF;
        IF (ecommerce.fn_cuerpos_json(v_cuerpo) ->> 'secciones') <> '0'
           OR (ecommerce.fn_cuerpos_json(v_cuerpo) ->> 'visibles') <> '0' THEN
            v_falta := array_append(v_falta, 'la cuenta de secciones de una pagina vacia no es 0/0');
        END IF;

        -- ---- La casilla del catalogo crea la seccion en la tabla nueva ----
        PERFORM ecommerce.fn_cuerpos_guardar(v_cuerpo,
            '{"nombre": "ZZ PRUEBA DE LA AGUJA", "ruta": "zz-prueba-de-la-aguja", "activo": false, "catalogo": true}'::jsonb,
            NULL, 'comprobacion');
        IF NOT EXISTS (SELECT 1 FROM ecommerce.secciones s
                        JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
                       WHERE s.cuerpo_id = v_cuerpo AND p.codigo = 'catalogo' AND s.visible) THEN
            v_falta := array_append(v_falta, 'la casilla del catalogo no creo su seccion encendida');
        END IF;

        -- ---- Y al desmarcarla se APAGA, no se borra ----
        PERFORM ecommerce.fn_cuerpos_guardar(v_cuerpo,
            '{"nombre": "ZZ PRUEBA DE LA AGUJA", "ruta": "zz-prueba-de-la-aguja", "activo": false, "catalogo": false}'::jsonb,
            NULL, 'comprobacion');
        IF NOT EXISTS (SELECT 1 FROM ecommerce.secciones s
                        JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
                       WHERE s.cuerpo_id = v_cuerpo AND p.codigo = 'catalogo' AND NOT s.visible) THEN
            v_falta := array_append(v_falta, 'al desmarcar el catalogo su seccion no quedo apagada');
        END IF;

        -- ---- Eliminar la pagina cuenta las secciones de la tabla nueva ----
        IF (ecommerce.fn_cuerpos_eliminar(v_cuerpo, NULL, 'comprobacion') ->> 'message')
           NOT LIKE '%con su sección%' THEN
            v_falta := array_append(v_falta, 'el mensaje de eliminar no conto la seccion nueva');
        END IF;

        -- ---- Se limpia por su id, nunca la papelera entera: hay otra
        --      persona probando en esta misma base ----
        DELETE FROM ecommerce.secciones WHERE cuerpo_id = v_cuerpo;
        DELETE FROM ecommerce.cuerpos WHERE id = v_cuerpo;
    END IF;

    -- ---- Y una pagina con un grupo dentro, por el atajo ----
    SELECT id INTO v_id FROM ecommerce.grupos_productos WHERE deleted_at IS NULL ORDER BY id LIMIT 1;
    IF v_id IS NOT NULL THEN
        PERFORM ecommerce.fn_cuerpos_guardar(NULL,
            jsonb_build_object('nombre', 'ZZ PRUEBA CON GRUPO', 'ruta', 'zz-prueba-con-grupo',
                               'activo', false, 'seccion_productos_id', v_id),
            NULL, 'comprobacion');
        SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE ruta = 'zz-prueba-con-grupo';
        IF v_cuerpo IS NULL THEN
            v_falta := array_append(v_falta, 'no se creo la pagina con grupo');
        ELSE
            IF NOT EXISTS (SELECT 1 FROM ecommerce.secciones
                            WHERE cuerpo_id = v_cuerpo AND grupo_id = v_id AND visible) THEN
                v_falta := array_append(v_falta, 'el atajo no dejo la seccion de productos encendida');
            END IF;
            DELETE FROM ecommerce.secciones WHERE cuerpo_id = v_cuerpo;
            DELETE FROM ecommerce.cuerpos WHERE id = v_cuerpo;
        END IF;
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'La comprobacion fallo:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'Comprobado: las % paginas de la tienda devuelven EXACTAMENTE el mismo json que antes de cambiar la aguja, la portada sigue con secciones y una ruta inventada sigue sin devolver nada. Una pagina nueva nace VACIA, la casilla del catalogo crea y apaga su seccion en la tabla nueva, y el atajo del grupo de productos tambien. inicio_secciones intacta.', v_cuantas;
END;
$comprobar$;

COMMIT;
