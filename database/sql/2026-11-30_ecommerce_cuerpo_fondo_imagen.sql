-- ============================================================================
-- ECOMMERCE · EL FONDO DE UNA PÁGINA: UNA IMAGEN PARA PC Y OTRA PARA CELULAR
-- ============================================================================
-- Hasta hoy el fondo de una página era un COLOR y nada más. Ahora puede ser
-- una imagen, y dos: la de PC es horizontal y la de celular vertical, porque
-- una foto pensada para 1920 × 1080 en un móvil se ve recortada por el centro
-- y no se reconoce.
--
--     fondo_imagen        la de PC. Queda FIJA detrás de las secciones
--     fondo_imagen_movil  la de celular; sin ella, se usa la de PC
--     fondo_transparente  si las secciones dejan verla
--
-- POR QUÉ HACE FALTA LO TERCERO: las piezas de la tienda traen su propio fondo
-- —la franja de la miga de pan, el gris de la rejilla de productos, las
-- tarjetas—, y entre todas tapan la página entera. Una imagen de fondo sin
-- esto no se vería en ninguna parte. Con la palanca encendida, esas piezas se
-- vuelven transparentes y la imagen se ve a través de ellas.
--
-- LA DIFERENCIA CON LA OFICINA. Allá esto son DOS palancas —«fondo global» y
-- «transparente»— porque cada sección suya tiene su propio color de fondo y el
-- de la página lo manda callar. Aquí el color de la página SIEMPRE lo usan
-- todas las secciones (es lo que hace `--ae-fondo-elegido` en la tienda), así
-- que la primera palanca no decidiría nada: sólo queda la segunda.
--
-- LAS IMÁGENES NO VIAJAN CON `fn_cuerpos_guardar`, igual que la de una
-- sección: aquélla escribe la fila entera y guardar el nombre de la página
-- borraría el fondo que se acaba de subir.
--
-- CÓMO SE APLICA
--     psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_cuerpo_fondo_imagen.sql
--
-- PARA PROBAR SIN DEJAR RASTRO: cambiar el COMMIT del final por ROLLBACK.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LAS TRES COLUMNAS
-- ----------------------------------------------------------------------------
ALTER TABLE ecommerce.cuerpos
    ADD COLUMN IF NOT EXISTS fondo_imagen       varchar(200),
    ADD COLUMN IF NOT EXISTS fondo_imagen_movil varchar(200),
    ADD COLUMN IF NOT EXISTS fondo_transparente boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN ecommerce.cuerpos.fondo_imagen IS
    'El fondo de la página en PC (horizontal). Sólo el nombre del fichero; la dirección la arma el back.';
COMMENT ON COLUMN ecommerce.cuerpos.fondo_imagen_movil IS
    'El fondo en celular (vertical). Sin él se usa el de PC.';
COMMENT ON COLUMN ecommerce.cuerpos.fondo_transparente IS
    'Si las secciones dejan ver la imagen de fondo en vez de taparla con su propio color.';

-- LA DE CELULAR NECESITA LA DE PC. Es un reemplazo, no una imagen suelta: sin
-- la de PC, la página se quedaría sin fondo en computadora y con uno en el
-- móvil, que no es lo que nadie quiere y cuesta entender al mirarlo.
ALTER TABLE ecommerce.cuerpos DROP CONSTRAINT IF EXISTS ck_cuerpos_fondo_movil;
ALTER TABLE ecommerce.cuerpos ADD CONSTRAINT ck_cuerpos_fondo_movil
    CHECK (fondo_imagen_movil IS NULL OR fondo_imagen IS NOT NULL);


-- ----------------------------------------------------------------------------
-- 2. SUBIR O QUITAR UNA DE LAS DOS
-- ----------------------------------------------------------------------------
-- Por su propia puerta: `fn_cuerpos_guardar` escribe la fila entera, así que
-- guardar el nombre de la página borraría el fondo.
--
-- Devuelve CUÁL ERA EL DE ANTES para que quien llama borre ese fichero del
-- disco: la base no toca ficheros.
--
-- QUITAR LA DE PC SE LLEVA LA DE CELULAR, porque la de celular no puede
-- quedarse sola (lo dice el CHECK de arriba). Se hace aquí y se avisa en el
-- mensaje, en vez de dejar que el CHECK reviente con un error que no explica
-- nada.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_cuerpos_fondo_imagen(
    p_id             bigint,
    p_cual           text,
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
    v_nombre   text;
    v_cual     text := lower(btrim(COALESCE(p_cual, '')));
    v_nueva    text;
    v_pc       text;
    v_movil    text;
    v_sueltas  text[] := ARRAY[]::text[];
    v_mensaje  text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.cuerpos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF v_cual NOT IN ('pc', 'movil') THEN
        RAISE EXCEPTION 'El fondo es «pc» o «movil», no «%»', p_cual USING ERRCODE = 'P0015';
    END IF;

    SELECT nombre, fondo_imagen, fondo_imagen_movil
      INTO v_nombre, v_pc, v_movil
      FROM ecommerce.cuerpos WHERE id = p_id AND deleted_at IS NULL;
    IF v_nombre IS NULL THEN
        RAISE EXCEPTION 'Esa página no existe' USING ERRCODE = 'P0013';
    END IF;

    v_nueva := ecommerce.fn_validar_fichero_imagen(p_imagen, 'El fondo de la página', false);

    IF v_cual = 'pc' THEN
        IF v_nueva IS NULL THEN
            -- La de celular no puede quedarse sola: se va con ella
            IF v_pc IS DISTINCT FROM NULL THEN v_sueltas := array_append(v_sueltas, v_pc); END IF;
            IF v_movil IS NOT NULL THEN v_sueltas := array_append(v_sueltas, v_movil); END IF;
            UPDATE ecommerce.cuerpos
               SET fondo_imagen = NULL, fondo_imagen_movil = NULL, fondo_transparente = false
             WHERE id = p_id;
            v_mensaje := CASE WHEN v_movil IS NULL
                              THEN format('Fondo de «%s» quitado', v_nombre)
                              ELSE format('Fondo de «%s» quitado, y con él el de celular', v_nombre) END;
        ELSE
            IF v_pc IS DISTINCT FROM v_nueva AND v_pc IS NOT NULL THEN
                v_sueltas := array_append(v_sueltas, v_pc);
            END IF;
            UPDATE ecommerce.cuerpos SET fondo_imagen = v_nueva WHERE id = p_id;
            v_mensaje := format('Fondo de «%s» guardado', v_nombre);
        END IF;
    ELSE
        IF v_nueva IS NOT NULL AND v_pc IS NULL THEN
            RAISE EXCEPTION 'Suba primero el fondo de PC: el de celular lo reemplaza, no va solo'
                  USING ERRCODE = 'P0015';
        END IF;
        IF v_movil IS DISTINCT FROM v_nueva AND v_movil IS NOT NULL THEN
            v_sueltas := array_append(v_sueltas, v_movil);
        END IF;
        UPDATE ecommerce.cuerpos SET fondo_imagen_movil = v_nueva WHERE id = p_id;
        v_mensaje := CASE WHEN v_nueva IS NULL
                          THEN format('Fondo de celular de «%s» quitado', v_nombre)
                          ELSE format('Fondo de celular de «%s» guardado', v_nombre) END;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', v_mensaje,
        'data', jsonb_build_object(
            -- Los que se quedaron sin dueño, para que quien llama los borre
            'sueltas', COALESCE(to_jsonb(v_sueltas), '[]'::jsonb),
            'cuerpo', ecommerce.fn_cuerpos_json(p_id)));
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 3. LA FICHA DE UN CUERPO, CON SU FONDO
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
        -- EL FONDO EN IMAGEN. Sólo el nombre del fichero: la dirección la arma
        -- el back, así que mover el CRM de máquina es cambiar APP_URL y nada más.
        'fondo_imagen',       c.fondo_imagen,
        'fondo_imagen_movil', c.fondo_imagen_movil,
        'fondo_transparente', c.fondo_transparente,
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
-- 4. GUARDAR: LA PALANCA SÍ, LAS IMÁGENES NO
-- ----------------------------------------------------------------------------
-- Lo único que cambia frente a la de la mañana es `fondo_transparente`, que es
-- una decisión como el color y viaja con el resto. Las imágenes van por su
-- propia puerta.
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
                                       fondo_transparente, catalogo, activo)
        VALUES (v_nombre, v_ruta, v_categoria, v_marca,
                ecommerce.fn_validar_texto(p_datos ->> 'titulo', 'El título de la página', 120),
                nullif(btrim(COALESCE(p_datos ->> 'descripcion', '')), ''),
                ecommerce.fn_validar_color(p_datos ->> 'fondo', 'El fondo de la página'),
                -- Nace apagada: una página sin imagen no tiene nada que dejar ver
                COALESCE((p_datos ->> 'fondo_transparente')::boolean, false),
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
               -- Si las secciones dejan ver la imagen. Sin imagen no decide
               -- nada, y se apaga sola para que la ficha no mienta.
               fondo_transparente = CASE WHEN fondo_imagen IS NULL THEN false
                                         ELSE COALESCE((p_datos ->> 'fondo_transparente')::boolean, false) END,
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


-- ----------------------------------------------------------------------------
-- 5. LO QUE RECIBE LA TIENDA
-- ----------------------------------------------------------------------------
-- Tres claves más en el objeto `cuerpo`. El resto no se toca: esto se escribe
-- a partir de la función que dejó el cambio de aguja de esta mañana.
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
    'Una página de la tienda entera: su cuerpo —con su fondo, en color y en imagen— y sus secciones visibles en orden. Lee el motor de plantillas desde el 30/11/2026.';


-- ----------------------------------------------------------------------------
-- 6. VACIAR LA PAPELERA SE LLEVA LOS FONDOS
-- ----------------------------------------------------------------------------
-- El fichero de un fondo SÍ es de su página —se subió ahí y por ninguna otra
-- puerta—, al revés que las imágenes de una galería, que se eligen de la
-- biblioteca compartida. Así que al borrar la página de verdad, su fondo se
-- queda sin dueño y hay que decirlo para que quien llama lo borre del disco.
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
    v_fondos    text[];
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.cuerpos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT count(*) INTO v_secciones FROM ecommerce.secciones s
      JOIN ecommerce.cuerpos c ON c.id = s.cuerpo_id
     WHERE c.deleted_at IS NOT NULL;

    -- Los fondos de las que se van, si no los está usando además una que se
    -- queda (no debería: el nombre lo pone el servidor al azar, pero clonar
    -- una página algún día podría repetirlo).
    v_fondos := ARRAY(
        SELECT DISTINCT f.fichero
          FROM ecommerce.cuerpos c
          CROSS JOIN LATERAL (VALUES (c.fondo_imagen), (c.fondo_imagen_movil)) AS f(fichero)
         WHERE c.deleted_at IS NOT NULL
           AND f.fichero IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM ecommerce.cuerpos o
                            WHERE o.deleted_at IS NULL
                              AND f.fichero IN (o.fondo_imagen, o.fondo_imagen_movil)));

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
        'data', jsonb_build_object(
            -- Los ficheros de fondo que se quedaron sin dueño, para que quien
            -- llama los borre del disco
            'sueltas', COALESCE(to_jsonb(v_fondos), '[]'::jsonb),
            'papelera', (ecommerce.fn_cuerpos_papelera_listar() -> 'data')));
END;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta  text[] := ARRAY[]::text[];
    v_cuerpo bigint;
    v_json   jsonb;
    v_r      jsonb;
BEGIN
    -- ---- Las columnas estan ----
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema = 'ecommerce' AND table_name = 'cuerpos'
                      AND column_name IN ('fondo_imagen', 'fondo_imagen_movil', 'fondo_transparente')
                   HAVING count(*) = 3) THEN
        v_falta := array_append(v_falta, 'faltan columnas de fondo en ecommerce.cuerpos');
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                    WHERE n.nspname = 'ecommerce' AND p.proname = 'fn_cuerpos_fondo_imagen') THEN
        v_falta := array_append(v_falta, 'no se creo fn_cuerpos_fondo_imagen');
    END IF;

    -- ================= UNA PAGINA DE PRUEBA, APAGADA =================
    PERFORM ecommerce.fn_cuerpos_guardar(NULL,
        '{"nombre": "ZZ PRUEBA FONDO", "ruta": "zz-prueba-fondo", "activo": false}'::jsonb,
        NULL, 'comprobacion');
    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE ruta = 'zz-prueba-fondo';
    IF v_cuerpo IS NULL THEN
        v_falta := array_append(v_falta, 'no se creo la pagina de prueba');
    ELSE
        -- ---- Nace sin fondo y sin transparencia ----
        v_json := ecommerce.fn_cuerpos_json(v_cuerpo);
        IF v_json ->> 'fondo_imagen' IS NOT NULL
           OR (v_json -> 'fondo_transparente') <> to_jsonb(false) THEN
            v_falta := array_append(v_falta, 'la pagina nueva no nacio sin fondo');
        END IF;

        -- ---- La de celular NO puede ir sola ----
        BEGIN
            PERFORM ecommerce.fn_cuerpos_fondo_imagen(v_cuerpo, 'movil', 'zzmovil.webp',
                        NULL, 'comprobacion');
            v_falta := array_append(v_falta, 'se acepto un fondo de celular sin el de PC');
        EXCEPTION WHEN SQLSTATE 'P0015' THEN NULL;
        END;

        -- ---- La de PC se guarda ----
        PERFORM ecommerce.fn_cuerpos_fondo_imagen(v_cuerpo, 'pc', 'zzpc.webp', NULL, 'comprobacion');
        IF (SELECT fondo_imagen FROM ecommerce.cuerpos WHERE id = v_cuerpo) <> 'zzpc.webp' THEN
            v_falta := array_append(v_falta, 'no se guardo el fondo de PC');
        END IF;

        -- ---- Y ahora si la de celular ----
        PERFORM ecommerce.fn_cuerpos_fondo_imagen(v_cuerpo, 'movil', 'zzmovil.webp',
                    NULL, 'comprobacion');
        IF (SELECT fondo_imagen_movil FROM ecommerce.cuerpos WHERE id = v_cuerpo) <> 'zzmovil.webp' THEN
            v_falta := array_append(v_falta, 'no se guardo el fondo de celular');
        END IF;

        -- ---- Cambiar una devuelve la de antes, para borrarla del disco ----
        v_r := ecommerce.fn_cuerpos_fondo_imagen(v_cuerpo, 'pc', 'zzpc2.webp', NULL, 'comprobacion');
        IF NOT (v_r -> 'data' -> 'sueltas' @> '["zzpc.webp"]'::jsonb) THEN
            v_falta := array_append(v_falta, 'cambiar el fondo no devolvio el fichero de antes');
        END IF;

        -- ---- La palanca se guarda, y se apaga sola sin imagen ----
        PERFORM ecommerce.fn_cuerpos_guardar(v_cuerpo,
            '{"nombre": "ZZ PRUEBA FONDO", "ruta": "zz-prueba-fondo", "activo": false, "fondo_transparente": true}'::jsonb,
            NULL, 'comprobacion');
        IF NOT (SELECT fondo_transparente FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
            v_falta := array_append(v_falta, 'no se guardo la palanca de transparencia');
        END IF;

        -- ---- Y guardar NO se lleva por delante las imagenes ----
        IF (SELECT fondo_imagen FROM ecommerce.cuerpos WHERE id = v_cuerpo) <> 'zzpc2.webp' THEN
            v_falta := array_append(v_falta, 'guardar la pagina borro su fondo');
        END IF;

        -- ---- Quitar la de PC se lleva la de celular Y apaga la palanca ----
        v_r := ecommerce.fn_cuerpos_fondo_imagen(v_cuerpo, 'pc', NULL, NULL, 'comprobacion');
        IF (SELECT fondo_imagen IS NOT NULL OR fondo_imagen_movil IS NOT NULL OR fondo_transparente
              FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
            v_falta := array_append(v_falta, 'quitar el fondo de PC no lo dejo todo limpio');
        END IF;
        IF jsonb_array_length(v_r -> 'data' -> 'sueltas') <> 2 THEN
            v_falta := array_append(v_falta, 'quitar el fondo no devolvio los dos ficheros');
        END IF;
        IF (v_r ->> 'message') NOT LIKE '%el de celular%' THEN
            v_falta := array_append(v_falta, 'el mensaje no avisa de que se llevo el de celular');
        END IF;

        -- ---- Y sin imagen, la palanca no se puede encender ----
        PERFORM ecommerce.fn_cuerpos_guardar(v_cuerpo,
            '{"nombre": "ZZ PRUEBA FONDO", "ruta": "zz-prueba-fondo", "activo": false, "fondo_transparente": true}'::jsonb,
            NULL, 'comprobacion');
        IF (SELECT fondo_transparente FROM ecommerce.cuerpos WHERE id = v_cuerpo) THEN
            v_falta := array_append(v_falta, 'se encendio la transparencia sin imagen de fondo');
        END IF;

        -- ================= LO QUE RECIBE LA TIENDA =================
        PERFORM ecommerce.fn_cuerpos_fondo_imagen(v_cuerpo, 'pc', 'zzpc.webp', NULL, 'comprobacion');
        PERFORM ecommerce.fn_cuerpos_guardar(v_cuerpo,
            '{"nombre": "ZZ PRUEBA FONDO", "ruta": "zz-prueba-fondo", "activo": true, "fondo_transparente": true}'::jsonb,
            NULL, 'comprobacion');

        v_json := ecommerce.fn_cuerpo_publico('zz-prueba-fondo') -> 'cuerpo';
        IF v_json ->> 'fondo_imagen' <> 'zzpc.webp' THEN
            v_falta := array_append(v_falta, 'la tienda no recibe el fondo de PC');
        END IF;
        IF (v_json -> 'fondo_transparente') <> to_jsonb(true) THEN
            v_falta := array_append(v_falta, 'la tienda no recibe la transparencia');
        END IF;

        -- Se limpia por su id, nunca la papelera entera
        DELETE FROM ecommerce.secciones WHERE cuerpo_id = v_cuerpo;
        DELETE FROM ecommerce.cuerpos WHERE id = v_cuerpo;
    END IF;

    -- ---- Las paginas de verdad siguen recibiendo lo suyo ----
    v_json := ecommerce.fn_cuerpo_publico(NULL);
    IF v_json IS NULL OR jsonb_array_length(v_json -> 'secciones') = 0 THEN
        v_falta := array_append(v_falta, 'la portada de la tienda salio vacia');
    END IF;
    IF NOT (v_json -> 'cuerpo' ? 'fondo_imagen') THEN
        v_falta := array_append(v_falta, 'la portada no trae la clave del fondo');
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'La comprobacion fallo:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'Comprobado: las tres columnas, que la de celular no va sin la de PC, que cambiar un fondo devuelve el fichero de antes, que quitar el de PC se lleva el de celular y apaga la transparencia, que guardar la pagina NO borra sus fondos, que sin imagen la transparencia no se enciende, y que la tienda recibe las tres claves. La portada sigue entera.';
END;
$comprobar$;

COMMIT;
