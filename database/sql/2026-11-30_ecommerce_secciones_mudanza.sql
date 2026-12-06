-- ============================================================================
-- LA MUDANZA DE LAS SECCIONES AL MOTOR  (ETAPA 2 de 5)
-- ============================================================================
-- Pasa lo que hay en `ecommerce.inicio_secciones` —una fila por sección, con
-- sus 45 columnas— a `ecommerce.secciones`, donde lo que no es estructura vive
-- en un jsonb.
--
-- LA TIENDA NO SE ENTERA DE ESTA ETAPA. Sigue leyendo `fn_cuerpo_publico`, que
-- sigue leyendo la tabla vieja. Las dos conviven hasta la etapa 3.
--
-- ----------------------------------------------------------------------------
-- LA PRUEBA, QUE ES LO IMPORTANTE DE ESTE FICHERO
-- ----------------------------------------------------------------------------
-- Se crea `fn_cuerpo_publico_nuevo`, que arma EL MISMO json desde las tablas
-- nuevas, y la comprobación del final exige que para CADA CUERPO las dos
-- funciones devuelvan exactamente lo mismo. Si una coma cambia, el fichero no
-- se aplica.
--
-- Es la única manera honesta de cambiar de modelo debajo de una tienda que
-- está publicada: no «revisé que se vea igual», sino «el servidor manda los
-- mismos bytes».
--
-- ----------------------------------------------------------------------------
-- SE PUEDE VOLVER A EJECUTAR
-- ----------------------------------------------------------------------------
-- `secciones.origen_id` apunta a la fila vieja de la que salió cada una, así
-- que una segunda pasada no duplica nada: actualiza lo que cambió y añade lo
-- que Leonardo haya creado mientras tanto. Esa columna se va en la etapa 4,
-- cuando la tabla vieja se jubile.
--
-- ----------------------------------------------------------------------------
-- QUÉ SE GUARDA EN `valores`
-- ----------------------------------------------------------------------------
-- TODO LO QUE NO ERA NULO, aunque coincida con el valor de fábrica de la
-- plantilla. El modelo dice «sólo lo cambiado», y lo correcto para una sección
-- nueva es eso; pero en la mudanza no se puede saber si un `alto = 'normal'`
-- guardado es «lo dejé como estaba» o «elegí normal a propósito», y tirarlo
-- cambiaría el significado de una decisión de alguien. Sale el mismo json en
-- los dos casos.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_secciones_mudanza.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. DE DÓNDE SALIÓ CADA UNA
-- ----------------------------------------------------------------------------
ALTER TABLE ecommerce.secciones
    ADD COLUMN IF NOT EXISTS origen_id bigint NULL;

COMMENT ON COLUMN ecommerce.secciones.origen_id IS
    'La fila de inicio_secciones de la que salió. Sólo para la mudanza: se quita al jubilar aquella tabla (etapa 4).';

DROP INDEX IF EXISTS ecommerce.ux_secciones_origen;
CREATE UNIQUE INDEX ux_secciones_origen ON ecommerce.secciones (origen_id)
 WHERE origen_id IS NOT NULL;


-- ----------------------------------------------------------------------------
-- 2. QUÉ PLANTILLA LE TOCA A CADA SECCIÓN VIEJA
-- ----------------------------------------------------------------------------
-- EL ORDEN DE LAS PREGUNTAS ES EL MISMO QUE EL DEL `CASE` de
-- `fn_cuerpo_publico`, y eso no es casualidad: si aquí se preguntara primero
-- por la clave y allá primero por el grupo, una sección rara se mudaría a una
-- plantilla y la tienda la estaría pintando como otra.
--
--   1. ¿Tiene grupo de productos?  -> productos  (su clave es `grupo_7`,
--      fabricada por el servidor: no hay lista donde buscarla)
--   2. ¿Es la clave `banner_principal`? -> banner_principal
--   3. ¿Tiene galería?             -> banner_simple  (sus claves son
--      `banner_42`, `banner_144`…, una por banner)
--   4. Si no, su clave es el código de la plantilla.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_plantilla_de_la_vieja(
    p_clave      text,
    p_galeria_id bigint,
    p_grupo_id   bigint
) RETURNS text
LANGUAGE sql
IMMUTABLE
AS $fn$
    SELECT CASE
               WHEN p_grupo_id IS NOT NULL        THEN 'productos'
               WHEN p_clave = 'banner_principal'  THEN 'banner_principal'
               WHEN p_galeria_id IS NOT NULL      THEN 'banner_simple'
               ELSE p_clave
           END;
$fn$;


-- ----------------------------------------------------------------------------
-- 3. LA MUDANZA
-- ----------------------------------------------------------------------------
INSERT INTO ecommerce.secciones
       (cuerpo_id, plantilla_id, nombre, orden, visible, galeria_id, grupo_id,
        valores, valores_tarjeta, desde, hasta, origen_id,
        created_at, created_by, updated_at, updated_by)
SELECT s.cuerpo_id,
       p.id,
       -- El nombre nunca puede quedar vacío: es con lo que se la reconoce en la
       -- lista. Si la vieja no lo tiene, se usa el de su plantilla.
       COALESCE(nullif(btrim(COALESCE(s.nombre, '')), ''), p.nombre),
       s.orden,
       s.activo,
       s.galeria_id,
       s.grupo_productos_id,
       -- ---------- Los valores: todo lo que no era nulo ----------
       jsonb_strip_nulls(
           -- Lo que llevan todas
           jsonb_build_object(
               'titulo',        nullif(btrim(COALESCE(s.titulo, '')), ''),
               'subtitulo',     nullif(btrim(COALESCE(s.subtitulo, '')), ''),
               'rotulo_tamano', nullif(btrim(COALESCE(s.rotulo_tamano, '')), ''),
               'rotulo_color',  nullif(btrim(COALESCE(s.rotulo_color, '')), ''),
               'rotulo_fuente', nullif(btrim(COALESCE(s.rotulo_fuente, '')), ''),
               'alto',          nullif(btrim(COALESCE(s.alto, '')), ''))
           -- Y lo propio de cada plantilla. Se mete SÓLO si la plantilla tiene
           -- ese campo: así un `forma` en una sección de marcas —que no puede
           -- haberlo elegido nadie— no se arrastra a los valores nuevos.
           || CASE WHEN p.codigo IN ('banner_principal', 'banner_simple') THEN
                   jsonb_build_object(
                       'alto_imagen', nullif(btrim(COALESCE(s.alto_imagen, '')), ''),
                       'segundos',    s.segundos)
                   ELSE '{}'::jsonb END
           || CASE WHEN p.codigo = 'banner_simple' THEN
                   jsonb_build_object('vista', nullif(btrim(COALESCE(s.banner_vista, '')), ''))
                   ELSE '{}'::jsonb END
           || CASE WHEN p.codigo = 'categorias_destacadas' THEN
                   jsonb_build_object('forma', nullif(btrim(COALESCE(s.forma, '')), ''))
                   ELSE '{}'::jsonb END
           || CASE WHEN p.codigo IN ('categorias_destacadas', 'mosaico', 'marcas') THEN
                   jsonb_build_object('alcance', nullif(btrim(COALESCE(s.alcance, '')), ''))
                   ELSE '{}'::jsonb END
           || CASE WHEN p.codigo = 'productos' THEN
                   jsonb_build_object(
                       'disposicion',          nullif(btrim(COALESCE(s.disposicion, '')), ''),
                       'segundos',             s.segundos,
                       'por_pagina',           s.por_pagina,
                       'imagen',               nullif(btrim(COALESCE(s.imagen, '')), ''),
                       'imagen_alt',           nullif(btrim(COALESCE(s.imagen_alt, '')), ''),
                       'imagen_enlace',        nullif(btrim(COALESCE(s.imagen_enlace, '')), ''),
                       'imagen_nueva_pestana', s.imagen_nueva_pestana,
                       'etiqueta',             nullif(btrim(COALESCE(s.etiqueta, '')), ''),
                       'etiqueta_color',       nullif(btrim(COALESCE(s.etiqueta_color, '')), ''),
                       'etiqueta_texto',       nullif(btrim(COALESCE(s.etiqueta_texto, '')), ''))
                   ELSE '{}'::jsonb END
           || CASE WHEN p.codigo = 'catalogo' THEN
                   jsonb_build_object('por_pagina', s.por_pagina)
                   ELSE '{}'::jsonb END),
       -- ---------- Los de la tarjeta ----------
       -- LA CINTA DE LA ESQUINA (`etiqueta`) NO ESTÁ AQUÍ y sí en los valores de
       -- la sección: dice «NUEVO» o «-20%» de ESTOS productos, no de cómo se
       -- dibuja una tarjeta. Las demás son de la tarjeta y se comparten.
       CASE WHEN p.codigo IN ('productos', 'catalogo') THEN
            jsonb_strip_nulls(jsonb_build_object(
                'boton_favorito_color', nullif(btrim(COALESCE(s.boton_favorito_color, '')), ''),
                'boton_favorito_texto', nullif(btrim(COALESCE(s.boton_favorito_texto, '')), ''),
                'boton_carrito_color',  nullif(btrim(COALESCE(s.boton_carrito_color, '')), ''),
                'boton_carrito_texto',  nullif(btrim(COALESCE(s.boton_carrito_texto, '')), ''),
                'boton_whatsapp_color', nullif(btrim(COALESCE(s.boton_whatsapp_color, '')), ''),
                'boton_whatsapp_texto', nullif(btrim(COALESCE(s.boton_whatsapp_texto, '')), ''),
                'boton_tarjeta_color',  nullif(btrim(COALESCE(s.boton_tarjeta_color, '')), ''),
                'boton_tarjeta_texto',  nullif(btrim(COALESCE(s.boton_tarjeta_texto, '')), ''),
                'tarjeta_fondo_color',  nullif(btrim(COALESCE(s.tarjeta_fondo_color, '')), ''),
                'tarjeta_borde_color',  nullif(btrim(COALESCE(s.tarjeta_borde_color, '')), ''),
                'descuento_color',      nullif(btrim(COALESCE(s.descuento_color, '')), ''),
                'descuento_texto',      nullif(btrim(COALESCE(s.descuento_texto, '')), ''),
                'tarjeta_sombra',       nullif(btrim(COALESCE(s.tarjeta_sombra, '')), '')))
            ELSE '{}'::jsonb END,
       s.desde,
       s.hasta,
       s.id,
       s.created_at, s.created_by, s.updated_at, s.updated_by
  FROM ecommerce.inicio_secciones s
  JOIN ecommerce.plantillas p
    ON p.codigo = ecommerce.fn_plantilla_de_la_vieja(s.clave, s.galeria_id, s.grupo_productos_id)
  JOIN ecommerce.cuerpos c ON c.id = s.cuerpo_id
    ON CONFLICT (origen_id) WHERE origen_id IS NOT NULL DO UPDATE
   SET plantilla_id    = EXCLUDED.plantilla_id,
       nombre          = EXCLUDED.nombre,
       orden           = EXCLUDED.orden,
       visible         = EXCLUDED.visible,
       galeria_id      = EXCLUDED.galeria_id,
       grupo_id        = EXCLUDED.grupo_id,
       valores         = EXCLUDED.valores,
       valores_tarjeta = EXCLUDED.valores_tarjeta,
       desde           = EXCLUDED.desde,
       hasta           = EXCLUDED.hasta;


-- ----------------------------------------------------------------------------
-- 4. EL MISMO JSON, DESDE LAS TABLAS NUEVAS
-- ----------------------------------------------------------------------------
-- Gemela de `fn_cuerpo_publico`. Mismas ramas, mismo orden, mismos filtros; lo
-- único que cambia es de dónde salen los valores: en vez de 45 columnas,
-- `fn_campo_valor(valores, plantilla, clave)`.
--
-- LOS `COALESCE` DE LA VIEJA DESAPARECEN y no es un descuido: `'rotativo'`,
-- `'circulo'`, `'tienda'`, `'normal'` e `'imagen'` son ahora el valor de
-- fábrica del campo en la plantilla, así que los pone `fn_campo_valor`. Si
-- alguien cambia uno en el catálogo, cambia en los dos sitios a la vez — que
-- es justo lo que se quería ganar.
--
-- LOS NÚMEROS SE CONVIERTEN A MANO (`::smallint`): `fn_campo_valor` devuelve
-- texto, y un `'5'` en el json no es lo mismo que un `5`. La comprobación del
-- final lo caza, que para eso está.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpo_publico_nuevo(p_ruta text DEFAULT NULL::text)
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

COMMENT ON FUNCTION ecommerce.fn_cuerpo_publico_nuevo(text) IS
    'La gemela de fn_cuerpo_publico leyendo del motor de plantillas. Mientras dure la mudanza, las dos tienen que devolver exactamente lo mismo.';


-- ----------------------------------------------------------------------------
-- COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta    text[] := ARRAY[]::text[];
    v_int      integer;
    v_viejas   integer;
    v_nuevas   integer;
    v_ruta     text;
    v_viejo    jsonb;
    v_nuevo    jsonb;
    v_cuantos  integer := 0;
    v_fila     record;
BEGIN
    -- ---------- Se mudaron TODAS ----------
    SELECT count(*) INTO v_viejas FROM ecommerce.inicio_secciones;
    SELECT count(*) INTO v_nuevas FROM ecommerce.secciones WHERE origen_id IS NOT NULL;
    IF v_viejas <> v_nuevas THEN
        v_falta := array_append(v_falta,
            'hay ' || v_viejas || ' secciones viejas y se mudaron ' || v_nuevas);
    END IF;

    -- Ninguna se quedó sin plantilla (el JOIN la habría dejado fuera)
    SELECT count(*) INTO v_int
      FROM ecommerce.inicio_secciones s
     WHERE NOT EXISTS (SELECT 1 FROM ecommerce.secciones n WHERE n.origen_id = s.id);
    IF v_int > 0 THEN
        v_falta := array_append(v_falta, v_int || ' secciones viejas no encontraron plantilla');
    END IF;

    -- Y ninguna perdió su cuerpo, su orden o su interruptor
    SELECT count(*) INTO v_int
      FROM ecommerce.inicio_secciones s
      JOIN ecommerce.secciones n ON n.origen_id = s.id
     WHERE n.cuerpo_id IS DISTINCT FROM s.cuerpo_id
        OR n.orden     IS DISTINCT FROM s.orden
        OR n.visible   IS DISTINCT FROM s.activo
        OR n.desde     IS DISTINCT FROM s.desde
        OR n.hasta     IS DISTINCT FROM s.hasta
        OR n.galeria_id IS DISTINCT FROM s.galeria_id
        OR n.grupo_id   IS DISTINCT FROM s.grupo_productos_id;
    IF v_int > 0 THEN
        v_falta := array_append(v_falta, v_int || ' secciones se mudaron con algo cambiado');
    END IF;

    -- Ninguna se quedó sin nombre
    IF EXISTS (SELECT 1 FROM ecommerce.secciones
                WHERE origen_id IS NOT NULL AND btrim(COALESCE(nombre, '')) = '') THEN
        v_falta := array_append(v_falta, 'alguna sección se mudó sin nombre');
    END IF;

    -- ---------- LA PRUEBA DE VERDAD: EL MISMO JSON, CUERPO POR CUERPO ----------
    FOR v_fila IN
        SELECT NULL::text AS ruta, 'el principal (sin ruta)' AS cual
         UNION ALL
        SELECT c.ruta, 'el cuerpo «' || c.nombre || '»'
          FROM ecommerce.cuerpos c WHERE c.deleted_at IS NULL
         ORDER BY 1 NULLS FIRST
    LOOP
        v_viejo := ecommerce.fn_cuerpo_publico(v_fila.ruta);
        v_nuevo := ecommerce.fn_cuerpo_publico_nuevo(v_fila.ruta);
        v_cuantos := v_cuantos + 1;

        IF v_viejo IS DISTINCT FROM v_nuevo THEN
            -- Se dice EN QUÉ se diferencian, no sólo que no son iguales: con
            -- un json de 60 KB, «son distintos» no sirve para arreglarlo.
            v_falta := array_append(v_falta,
                v_fila.cual || ': el json NO es idéntico ('
                || CASE
                     WHEN (v_viejo -> 'cuerpo') IS DISTINCT FROM (v_nuevo -> 'cuerpo')
                          THEN 'cambia la cabecera del cuerpo'
                     WHEN jsonb_array_length(COALESCE(v_viejo -> 'secciones', '[]'::jsonb))
                          <> jsonb_array_length(COALESCE(v_nuevo -> 'secciones', '[]'::jsonb))
                          THEN 'manda '
                               || jsonb_array_length(COALESCE(v_nuevo -> 'secciones', '[]'::jsonb))
                               || ' secciones en vez de '
                               || jsonb_array_length(COALESCE(v_viejo -> 'secciones', '[]'::jsonb))
                     ELSE 'cambia el contenido de alguna sección: '
                          || COALESCE((SELECT string_agg(DISTINCT k, ', ')
                                         FROM jsonb_array_elements(v_viejo -> 'secciones') WITH ORDINALITY a(sv, i)
                                         JOIN jsonb_array_elements(v_nuevo -> 'secciones') WITH ORDINALITY b(sn, j)
                                           ON i = j
                                        CROSS JOIN LATERAL jsonb_object_keys(sv) k
                                        WHERE sv -> k IS DISTINCT FROM sn -> k), '?')
                   END || ')');
        END IF;
    END LOOP;

    IF v_cuantos < 2 THEN
        v_falta := array_append(v_falta, 'no se compararon cuerpos: la prueba no probó nada');
    END IF;

    -- ---------- Y la tabla vieja sigue intacta ----------
    IF (SELECT count(*) FROM ecommerce.inicio_secciones) <> v_viejas THEN
        v_falta := array_append(v_falta, 'la mudanza tocó inicio_secciones');
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: se mudaron las % secciones con su cuerpo, su orden, su interruptor y su vigencia, y el json público sale IDÉNTICO en los % cuerpos comparados. inicio_secciones intacta.',
                     v_nuevas, v_cuantos;
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
