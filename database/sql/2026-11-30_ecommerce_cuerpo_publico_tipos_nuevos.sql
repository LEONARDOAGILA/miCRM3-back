-- ============================================================================
-- LA TIENDA RECIBE LOS TIPOS NUEVOS                   (ETAPA 5, el enchufe)
-- ============================================================================
-- El catálogo ya tiene los trece tipos y las tres tarjetas, y el CRM ya puede
-- crear secciones de ésos. Pero `fn_cuerpo_publico` todavía no sabe mandarlas:
-- su `CASE` sólo conoce las ocho de siempre y devuelve NULL para lo demás, así
-- que una sección de un tipo nuevo se queda fuera del json SIN DECIR NADA.
--
-- Esto añade la rama que faltaba. Es un fichero aparte del catálogo a
-- propósito: sembrar tipos es inofensivo —nadie los usa todavía—, pero tocar
-- la función que sirve la tienda entera no lo es, y así se puede volver atrás
-- de una sin perder el catálogo.
--
-- ----------------------------------------------------------------------------
-- CÓMO QUEDA
-- ----------------------------------------------------------------------------
--   · `ajustes_resueltos = false` (las ocho clásicas): EXACTAMENTE IGUAL que
--     antes. Mismo `CASE`, mismos campos, mismo orden de claves. La
--     comprobación lo demuestra página por página comparando el json entero.
--
--   · `ajustes_resueltos = true` (los trece nuevos): salen por
--     `fn_seccion_nueva_publica`, con todos sus ajustes resueltos, sus
--     elementos agrupados y —si toca— los productos de su grupo o las fotos
--     de su giro.
--
-- ----------------------------------------------------------------------------
-- CUÁNDO UNA SECCIÓN NUEVA NO SALE
-- ----------------------------------------------------------------------------
-- Las clásicas ya se saltaban solas cuando estaban vacías (una galería sin
-- imágenes, un grupo sin productos). Los tipos nuevos tienen su propia forma
-- de estar vacíos: LES FALTAN ELEMENTOS. Una cinta de marcas sin logos es una
-- franja de color de borde a borde, y una vitrina sin tarjetas es un título
-- flotando. `fn_seccion_completa` mira, contenido por contenido, que haya al
-- menos el mínimo que pide el catálogo.
--
-- NO ES LO MISMO QUE `fn_secciones_falta`, que mira los campos obligatorios al
-- ENCENDER la sección desde el CRM. Ésta mira lo que hay AHORA, que puede
-- haber cambiado después (alguien borró los logos) sin que nadie vuelva a
-- pasar por el interruptor.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_cuerpo_publico_tipos_nuevos.sql
-- ============================================================================

BEGIN;

-- La foto de antes, para la prueba del final
CREATE TEMP TABLE antes_del_enchufe ON COMMIT DROP AS
SELECT r.ruta, ecommerce.fn_cuerpo_publico(r.ruta) AS json
  FROM (SELECT c.ruta FROM ecommerce.cuerpos c WHERE c.deleted_at IS NULL
         UNION ALL SELECT NULL) r;


-- ----------------------------------------------------------------------------
-- 1. ¿TIENE LO QUE HACE FALTA PARA ENSEÑARSE?
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_seccion_completa(p_seccion_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
AS $fn$
    SELECT NOT EXISTS (
        SELECT 1
          FROM ecommerce.secciones s
          JOIN ecommerce.plantilla_contenidos k ON k.plantilla_id = s.plantilla_id
         WHERE s.id = p_seccion_id
           AND k.minimo > 0
           AND (SELECT count(*) FROM ecommerce.seccion_elementos e
                 WHERE e.seccion_id = s.id AND e.contenido_id = k.id) < k.minimo);
$fn$;

COMMENT ON FUNCTION ecommerce.fn_seccion_completa(bigint) IS
    'Si la sección tiene al menos el mínimo de elementos que pide cada contenido de su plantilla. Lo mira la tienda ANTES de pintarla, por si los borraron después de encenderla.';


-- ----------------------------------------------------------------------------
-- 2. LA FUNCIÓN PÚBLICA, CON LA RAMA NUEVA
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
        SELECT s.id AS seccion_id, pl.codigo, pl.ajustes_resueltos,
               s.plantilla_id, s.valores, pl.tarjeta_id, s.valores_tarjeta,
               s.orden, s.grupo_id, s.producto_id, g.clave AS galeria_clave,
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
           -- LOS TIPOS NUEVOS, ADEMÁS, TIENEN QUE TENER SUS ELEMENTOS. Para
           -- las ocho clásicas esto es siempre cierto: no tienen contenidos.
           AND ecommerce.fn_seccion_completa(s.id)
    ),
    armadas AS (
        SELECT v.orden, v.titulo, v.subtitulo, v.estilo, v.alto, v.ajustes_resueltos,
               CASE
                   -- ---------- LOS TIPOS DE LA ETAPA 5 ----------
                   WHEN v.ajustes_resueltos THEN
                        ecommerce.fn_seccion_nueva_publica(
                            v.seccion_id, v.codigo, v.plantilla_id, v.valores,
                            v.tarjeta_id, v.valores_tarjeta, v.grupo_id, v.producto_id)

                   -- ---------- LAS OCHO DE SIEMPRE, INTACTAS ----------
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
                  WHEN v.ajustes_resueltos THEN NULL   -- los nuevos traen los suyos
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
                       -- EL FONDO EN IMAGEN. Viaja el nombre del fichero y el
                       -- back lo convierte en dirección, como el resto de las
                       -- imágenes de la tienda.
                       'fondo_imagen',       e.fondo_imagen,
                       'fondo_imagen_movil', e.fondo_imagen_movil,
                       -- Y si las secciones la dejan ver. Sin imagen no decide
                       -- nada: se manda `false` para que la tienda no tenga que
                       -- mirar las dos cosas.
                       'fondo_transparente', e.fondo_transparente AND e.fondo_imagen IS NOT NULL,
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
                       -- EL RÓTULO SUELTO SÓLO LO LLEVAN LAS CLÁSICAS. Los
                       -- tipos nuevos tienen su título y su subtítulo CON
                       -- FORMATO dentro de `ajustes`, y añadir aquí otro
                       -- `titulo` plano al lado sería tener dos títulos
                       -- distintos para la misma sección.
                       CASE WHEN a.ajustes_resueltos THEN a.seccion
                            ELSE a.seccion || jsonb_build_object(
                                     'titulo', a.titulo, 'subtitulo', a.subtitulo,
                                     'estilo', a.estilo, 'alto', a.alto) END
                       ORDER BY a.orden)
              FROM armadas a
             WHERE a.seccion IS NOT NULL
               AND (a.seccion -> 'imagenes'   IS NULL OR jsonb_array_length(a.seccion -> 'imagenes') > 0)
               AND (a.seccion -> 'categorias' IS NULL OR jsonb_array_length(a.seccion -> 'categorias') > 0)
               AND (a.seccion -> 'marcas'     IS NULL OR jsonb_array_length(a.seccion -> 'marcas') > 0)
               AND (a.seccion -> 'productos'  IS NULL OR jsonb_array_length(a.seccion -> 'productos') > 0)
               -- Un 360 sin sus fotos no se pinta: el visor se quedaría negro
               AND (a.seccion -> 'giro'       IS NULL OR jsonb_array_length(a.seccion -> 'giro') = 36)
            ), '[]'::jsonb))
     WHERE EXISTS (SELECT 1 FROM elegido);
$fn$;

COMMENT ON FUNCTION ecommerce.fn_cuerpo_publico(text) IS
    'Una página de la tienda entera. Las ocho secciones clásicas se arman campo por campo; los trece tipos de la etapa 5 viajan con sus ajustes resueltos y sus elementos.';


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta    text[] := ARRAY[]::text[];
    v_ruta     text;
    v_json     jsonb;
    v_cuerpo   bigint;
    v_pla      bigint;
    v_cont     bigint;
    v_sec      bigint;
    v_el       bigint;
    v_sec_json jsonb;
    v_int      integer;
BEGIN
    -- ---------- LO PRIMERO: las ocho páginas, igual que antes ----------
    FOR v_ruta, v_json IN SELECT a.ruta, a.json FROM antes_del_enchufe a LOOP
        IF ecommerce.fn_cuerpo_publico(v_ruta) IS DISTINCT FROM v_json THEN
            v_falta := array_append(v_falta,
                'la página «' || COALESCE(v_ruta, '(la principal)') || '» cambió de json');
        END IF;
    END LOOP;

    -- ---------- Y ahora una sección de un tipo nuevo, de verdad ----------
    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos
     WHERE deleted_at IS NULL AND activo AND principal LIMIT 1;

    SELECT id INTO v_pla FROM ecommerce.plantillas WHERE codigo = 'cinta_marcas';
    SELECT id INTO v_cont FROM ecommerce.plantilla_contenidos
     WHERE plantilla_id = v_pla AND clave = 'logos';

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible, valores)
    VALUES (v_cuerpo, v_pla, 'ZZ cinta de prueba', 9999, true,
            '{"velocidad": 120, "color_fondo": "#112233"}'::jsonb)
    RETURNING id INTO v_sec;

    -- SIN LOGOS NO SALE. Es el mínimo del contenido, y es lo que evita una
    -- franja de color de borde a borde sin nada dentro.
    SELECT count(*) INTO v_int
      FROM jsonb_array_elements(ecommerce.fn_cuerpo_publico(NULL) -> 'secciones') e
     WHERE (e ->> 'clave') = 'cinta_marcas';
    IF v_int <> 0 THEN
        v_falta := array_append(v_falta, 'una cinta sin logos salió en la tienda');
    END IF;

    -- Con un logo sí
    v_json := ecommerce.fn_elemento_crear(v_sec, v_cont,
                  '{"imagen": "zz_logo.webp", "valores": {"alt": "ZZ marca"}}'::jsonb, 1, 'ZZPRUEBA');
    IF NOT (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'no dejó poner el logo: ' || (v_json ->> 'message'));
    END IF;
    v_el := (v_json -> 'data' ->> 'id')::bigint;

    SELECT e INTO v_sec_json
      FROM jsonb_array_elements(ecommerce.fn_cuerpo_publico(NULL) -> 'secciones') e
     WHERE (e ->> 'clave') = 'cinta_marcas';

    IF v_sec_json IS NULL THEN
        v_falta := array_append(v_falta, 'con su logo, la cinta sigue sin llegar a la tienda');
    ELSE
        -- Los ajustes: lo guardado y lo de fábrica, cada uno con su tipo
        IF (v_sec_json -> 'ajustes' ->> 'velocidad')::integer <> 120 THEN
            v_falta := array_append(v_falta, 'la velocidad guardada no llegó a la tienda');
        END IF;
        IF (v_sec_json -> 'ajustes' ->> 'color_fondo') <> '#112233' THEN
            v_falta := array_append(v_falta, 'el color guardado no llegó a la tienda');
        END IF;
        IF (v_sec_json -> 'ajustes' ->> 'separacion')::integer <> 48 THEN
            v_falta := array_append(v_falta, 'la separación de fábrica no llegó a la tienda');
        END IF;
        IF jsonb_typeof(v_sec_json -> 'ajustes' -> 'pausar') <> 'boolean' THEN
            v_falta := array_append(v_falta, 'un booleano llegó como texto a la tienda');
        END IF;

        -- Los elementos, agrupados por la clave de su contenido
        IF v_sec_json -> 'elementos' -> 'logos' IS NULL THEN
            v_falta := array_append(v_falta, 'los logos no llegaron agrupados bajo «logos»');
        ELSIF (v_sec_json -> 'elementos' -> 'logos' -> 0 ->> 'imagen') <> 'zz_logo.webp' THEN
            v_falta := array_append(v_falta, 'el fichero del logo no llegó');
        ELSIF (v_sec_json -> 'elementos' -> 'logos' -> 0 ->> 'alt') <> 'ZZ marca' THEN
            v_falta := array_append(v_falta, 'el texto alternativo del logo no llegó');
        ELSIF NOT (v_sec_json -> 'elementos' -> 'logos' -> 0 -> 'visible')::boolean THEN
            v_falta := array_append(v_falta, 'el «se ve» de fábrica del logo no llegó como sí');
        END IF;

        -- Y NO lleva el rótulo suelto de las clásicas
        IF v_sec_json ? 'estilo' THEN
            v_falta := array_append(v_falta,
                'un tipo nuevo llegó con el «estilo» del rótulo de las clásicas');
        END IF;
    END IF;

    -- ---------- Un tipo que come de un grupo trae sus productos ----------
    DELETE FROM ecommerce.seccion_elementos WHERE seccion_id = v_sec;
    DELETE FROM ecommerce.secciones WHERE id = v_sec;

    SELECT id INTO v_pla FROM ecommerce.plantillas WHERE codigo = 'productos_carrusel';

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible, grupo_id)
    SELECT v_cuerpo, v_pla, 'ZZ carrusel de prueba', 9999, true, g.id
      FROM ecommerce.grupos_productos g WHERE g.deleted_at IS NULL ORDER BY g.id LIMIT 1
    RETURNING id INTO v_sec;

    IF v_sec IS NOT NULL THEN
        SELECT e INTO v_sec_json
          FROM jsonb_array_elements(ecommerce.fn_cuerpo_publico(NULL) -> 'secciones') e
         WHERE (e ->> 'clave') = 'productos_carrusel';

        IF v_sec_json IS NULL THEN
            -- Puede ser que el grupo esté vacío, y entonces saltársela es lo
            -- correcto. Se distingue para no dar por buena una cosa por la otra.
            IF EXISTS (SELECT 1 FROM ecommerce.secciones s
                        WHERE s.id = v_sec
                          AND jsonb_array_length(ecommerce.fn_grupo_productos_publico(s.grupo_id)) > 0) THEN
                v_falta := array_append(v_falta,
                    'un carrusel con productos en su grupo no llegó a la tienda');
            END IF;
        ELSE
            IF v_sec_json -> 'productos' IS NULL THEN
                v_falta := array_append(v_falta, 'el carrusel llegó sin los productos de su grupo');
            END IF;
            IF v_sec_json -> 'tarjeta' IS NULL THEN
                v_falta := array_append(v_falta, 'el carrusel llegó sin los ajustes de su tarjeta');
            ELSIF NOT (v_sec_json -> 'tarjeta' ? 'tarjeta_sombra') THEN
                v_falta := array_append(v_falta, 'los ajustes de la tarjeta no son los de su plantilla');
            END IF;
            IF (v_sec_json -> 'ajustes' ->> 'texto_ver_todo') <> 'Ver todo' THEN
                v_falta := array_append(v_falta, 'el «Ver todo» de fábrica no llegó');
            END IF;
        END IF;

        DELETE FROM ecommerce.secciones WHERE id = v_sec;
    END IF;

    -- ---------- Y, con todo borrado, las páginas vuelven a ser las de antes ----------
    FOR v_ruta, v_json IN SELECT a.ruta, a.json FROM antes_del_enchufe a LOOP
        IF ecommerce.fn_cuerpo_publico(v_ruta) IS DISTINCT FROM v_json THEN
            v_falta := array_append(v_falta,
                'tras la limpieza, la página «' || COALESCE(v_ruta, '(la principal)') ||
                '» no volvió a ser la de antes');
        END IF;
    END LOOP;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'fn_cuerpo_publico: los trece tipos nuevos llegan a la tienda y las ocho de siempre no se movieron.';
END;
$comprobar$;

COMMIT;
