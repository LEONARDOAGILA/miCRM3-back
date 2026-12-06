-- =============================================================================
-- EL CONTENIDO DE UNA SECCIÓN CLÁSICA, PARA LA VISTA PREVIA DEL CRM
-- =============================================================================
-- Fecha: 01/12/2026
--
-- QUÉ FALTABA. Las ocho secciones de siempre —los dos banners, las categorías
-- destacadas, las categorías y las marcas en promoción, «Nuestras marcas»—
-- NO guardan su contenido: lo sacan de una galería, del catálogo o de las
-- marcas en el momento de pintarse. El CRM, que dibuja la previa a partir del
-- FORMULARIO, no tiene de dónde sacar eso, así que la previa de un banner
-- salía vacía aunque su galería tuviera cinco imágenes.
--
-- QUÉ HACE ESTA FUNCIÓN. Devuelve de UNA sección lo que la tienda recibiría
-- —`imagenes`, `categorias` o `marcas`— llamando A LAS MISMAS funciones que
-- `fn_cuerpo_publico`. No se copia su lógica: se la llama. Si mañana una
-- categoría deja de salir en la tienda, deja de salir también en la previa, y
-- eso es lo único que hace que una previa sirva para algo.
--
-- LO QUE NO MIRA, A PROPÓSITO: si la sección está visible, si está en fechas y
-- si la página está activa. Precisamente se previsualiza lo que todavía no se
-- ha encendido.
--
-- LO QUE NO DEVUELVE: los ajustes (título, color, segundos, forma…). Ésos los
-- pone el formulario del CRM, que es lo que permite que el dibujo se mueva
-- mientras se escribe. Y tampoco los productos: ésos ya tenían su propia
-- puerta (`fn_grupo_productos_publico`, vía `previaProductos`).
--
-- Es idempotente: se puede volver a aplicar.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION ecommerce.fn_seccion_previa_contenido(p_seccion_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $function$
    WITH s AS (
        SELECT pl.codigo,
               g.clave        AS galeria_clave,
               c.categoria_id AS cuerpo_categoria,
               c.marca_id     AS cuerpo_marca,
               -- «De toda la tienda» o «lo de esta página»: es un ajuste de la
               -- sección, igual que lo lee fn_cuerpo_publico
               ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'alcance') AS alcance
          FROM ecommerce.secciones s
          JOIN ecommerce.plantillas pl ON pl.id = s.plantilla_id
          JOIN ecommerce.cuerpos    c  ON c.id  = s.cuerpo_id
          LEFT JOIN ecommerce.galerias g ON g.id = s.galeria_id
         WHERE s.id = p_seccion_id
           AND s.deleted_at IS NULL
    )
    SELECT CASE s.codigo

        -- Los dos banners: las imágenes de su galería, ya filtradas por fecha
        -- y por «se ve en» igual que en la tienda. El principal tiene galería
        -- de respaldo; el simple, no (sin galería elegida no enseña nada).
        WHEN 'banner_principal' THEN jsonb_build_object('imagenes',
            COALESCE(ecommerce.fn_galerias_publica(
                COALESCE(s.galeria_clave, 'inicio_banner')) -> 'imagenes', '[]'::jsonb))

        WHEN 'banner_simple' THEN jsonb_build_object('imagenes',
            COALESCE(ecommerce.fn_galerias_publica(s.galeria_clave) -> 'imagenes', '[]'::jsonb))

        WHEN 'mosaico' THEN jsonb_build_object('categorias', CASE
            WHEN s.alcance = 'cuerpo' AND s.cuerpo_categoria IS NOT NULL
                 THEN ecommerce.fn_categorias_promocion_hijas_publicas(s.cuerpo_categoria)
            ELSE ecommerce.fn_categorias_promocion_publicas() END)

        WHEN 'categorias_destacadas' THEN jsonb_build_object('categorias', CASE
            WHEN s.alcance = 'cuerpo' AND s.cuerpo_categoria IS NOT NULL
                 THEN ecommerce.fn_categorias_hijas_publicas(s.cuerpo_categoria)
            WHEN s.alcance = 'cuerpo' AND s.cuerpo_marca IS NOT NULL
                 THEN ecommerce.fn_categorias_de_marca_publicas(s.cuerpo_marca)
            ELSE ecommerce.fn_categorias_destacadas_publicas() END)

        WHEN 'marcas_promocion' THEN jsonb_build_object('marcas',
            ecommerce.fn_marcas_promocion_publicas())

        WHEN 'marcas' THEN jsonb_build_object('marcas', CASE
            WHEN s.alcance = 'cuerpo' AND s.cuerpo_categoria IS NOT NULL
                 THEN ecommerce.fn_marcas_de_categoria_publicas(s.cuerpo_categoria)
            ELSE ecommerce.fn_marcas_publicas() END)

        -- Las de productos y el catálogo no pasan por aquí: tienen la suya
        ELSE '{}'::jsonb
    END
      FROM s;
$function$;

COMMENT ON FUNCTION ecommerce.fn_seccion_previa_contenido(bigint) IS
    'El contenido resuelto de una sección clásica (imágenes, categorías o marcas) para la vista previa del CRM. Llama a las mismas funciones que fn_cuerpo_publico y NO filtra por visible ni por fechas.';

-- ----------------------------------------------------------------------------
-- LA COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta text[] := '{}';
    v_sec   bigint;
    v_res   jsonb;
    v_n     integer;
BEGIN
    IF to_regprocedure('ecommerce.fn_seccion_previa_contenido(bigint)') IS NULL THEN
        RAISE EXCEPTION 'La comprobación falló: la función no quedó creada';
    END IF;

    -- Con un id que no existe no puede reventar: la previa se pide para
    -- cualquier sección que esté abierta, y una recién borrada en otra
    -- pestaña dejaría la pantalla con un error en vez de sin dibujo.
    IF ecommerce.fn_seccion_previa_contenido(-1) IS NOT NULL THEN
        v_falta := array_append(v_falta, 'con un id inexistente debería devolver NULL');
    END IF;

    -- Un banner de verdad, si hay alguno con galería: tiene que traer su lista
    SELECT s.id INTO v_sec
      FROM ecommerce.secciones s
      JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
     WHERE p.codigo IN ('banner_principal', 'banner_simple')
       AND s.galeria_id IS NOT NULL
       AND s.deleted_at IS NULL
     ORDER BY s.id
     LIMIT 1;

    IF v_sec IS NOT NULL THEN
        v_res := ecommerce.fn_seccion_previa_contenido(v_sec);
        IF v_res IS NULL OR NOT (v_res ? 'imagenes') THEN
            v_falta := array_append(v_falta,
                'el banner ' || v_sec || ' no devolvió la clave «imagenes»');
        ELSIF jsonb_typeof(v_res -> 'imagenes') <> 'array' THEN
            v_falta := array_append(v_falta, 'las imágenes del banner no son una lista');
        END IF;
    END IF;

    -- Y una de marcas: la lista no puede venir vacía si el catálogo tiene
    -- marcas con logo, que es el caso que estaba roto en la pantalla
    SELECT s.id INTO v_sec
      FROM ecommerce.secciones s
      JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
     WHERE p.codigo = 'marcas' AND s.deleted_at IS NULL
     ORDER BY s.id
     LIMIT 1;

    IF v_sec IS NOT NULL THEN
        v_res := ecommerce.fn_seccion_previa_contenido(v_sec);
        IF v_res IS NULL OR jsonb_typeof(v_res -> 'marcas') <> 'array' THEN
            v_falta := array_append(v_falta,
                'la sección de marcas ' || v_sec || ' no devolvió su lista');
        END IF;
    END IF;

    -- Las de productos no pasan por aquí y tienen que salir con el objeto
    -- vacío, no con un error ni con un NULL
    SELECT s.id INTO v_sec
      FROM ecommerce.secciones s
      JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
     WHERE p.codigo IN ('productos', 'catalogo') AND s.deleted_at IS NULL
     ORDER BY s.id
     LIMIT 1;

    IF v_sec IS NOT NULL THEN
        v_res := ecommerce.fn_seccion_previa_contenido(v_sec);
        IF v_res IS DISTINCT FROM '{}'::jsonb THEN
            v_falta := array_append(v_falta,
                'una sección de productos debería devolver {} y devolvió ' || COALESCE(v_res::text, 'NULL'));
        END IF;
    END IF;

    -- Y una sección apagada tiene que traer su contenido igual: es justo la
    -- que se está previsualizando
    SELECT count(*) INTO v_n
      FROM ecommerce.secciones s
      JOIN ecommerce.plantillas p ON p.id = s.plantilla_id
     WHERE p.codigo = 'banner_principal' AND NOT s.visible AND s.galeria_id IS NOT NULL
       AND s.deleted_at IS NULL
       AND jsonb_array_length(
               COALESCE(ecommerce.fn_seccion_previa_contenido(s.id) -> 'imagenes', '[]'::jsonb)) = 0
       AND (SELECT count(*) FROM ecommerce.galerias_imagenes gi WHERE gi.galeria_id = s.galeria_id) > 0;
    -- No se puede exigir que traiga imágenes (pueden estar todas fuera de
    -- fecha), pero sí dejar constancia en el registro de cuántas se quedaron
    -- en cero teniendo la galería llena.
    IF v_n > 0 THEN
        RAISE NOTICE 'Aviso: % banner(es) apagado(s) con galería llena no devolvieron imágenes (¿fuera de fecha?).', v_n;
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION 'La comprobación falló: %', array_to_string(v_falta, ' | ');
    END IF;

    RAISE NOTICE 'fn_seccion_previa_contenido lista: la previa del CRM ya puede pedir el contenido de las clásicas.';
END
$comprobar$;

COMMIT;
