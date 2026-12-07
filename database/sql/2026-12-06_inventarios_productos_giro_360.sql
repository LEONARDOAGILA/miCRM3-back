-- =============================================================================
-- LA LISTA DE PRODUCTOS DICE SI TIENEN GIRO 360° (Y SI ESTÁ A MEDIAS)
-- =============================================================================
-- Fecha: 06/12/2026
--
-- POR QUÉ. Las 36 fotos del giro se suben desde la pestaña «Giro 360°» de la
-- ficha del producto. Con eso, la pantalla suelta de giros deja de hacer
-- falta para editar… pero se lleva lo único que daba: ver DE UN VISTAZO
-- quién tiene giro y, sobre todo, **quién lo tiene a medias**.
--
-- Y un giro a medias es invisible: la tienda no ofrece la sección y no avisa
-- a nadie. Así que el aviso se pone donde ya se buscan los productos: en su
-- lista, con su columna y su filtro.
--
-- QUÉ SE AÑADE:
--   · `giro_360` en `fn_productos_json` — cuántas de las 36 lleva.
--   · El filtro de la cabecera, POR LO QUE SE VE EN LA CELDA («Completo»,
--     «12 de 36»), igual que el impuesto y la palanca de la web.
--
-- SE PARCHEAN LAS FUNCIONES, NO SE REESCRIBEN: las dos son largas y de otro
-- asunto; copiarlas enteras aquí es la manera de perder por el camino algo
-- que cambió ayer. Si el trozo que se busca no está, la aplicación FALLA en
-- vez de dejarlo a medias.
--
-- Es idempotente: se puede volver a aplicar.
-- =============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. EL CONTADOR, EN LA FILA DEL PRODUCTO
-- ----------------------------------------------------------------------------
DO $json$
DECLARE
    v_src   text;
    v_busca text := '''num_imagenes'',    (SELECT COUNT(*) FROM inventarios.productos_imagenes i WHERE i.producto_id = p.id),';
    v_pone  text;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_src
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'inventarios' AND p.proname = 'fn_productos_json';

    IF v_src IS NULL THEN
        RAISE EXCEPTION 'No existe inventarios.fn_productos_json';
    END IF;

    IF position('giro_360' in v_src) > 0 THEN
        RAISE NOTICE 'fn_productos_json ya traía giro_360: no se toca.';
        RETURN;
    END IF;

    IF position(v_busca in v_src) = 0 THEN
        RAISE EXCEPTION 'fn_productos_json no tiene la línea de num_imagenes que se esperaba: hay que añadir giro_360 a mano';
    END IF;

    -- CUÁNTAS DE LAS 36, no un sí/no: «a medias» es el estado que hay que
    -- poder ver, y un booleano lo escondería. 0 = no tiene.
    v_pone := v_busca || E'\n        ''giro_360'',        (SELECT COUNT(*) FROM ecommerce.productos_360 g WHERE g.producto_id = p.id),';

    EXECUTE replace(v_src, v_busca, v_pone);
END
$json$;

-- ----------------------------------------------------------------------------
-- 2. EL FILTRO DE LA CABECERA
-- ----------------------------------------------------------------------------
DO $filtro$
DECLARE
    v_src   text;
    v_busca text;
    v_pone  text;
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_src
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'inventarios' AND p.proname = 'fn_productos_listar_paginado';

    IF v_src IS NULL THEN
        RAISE EXCEPTION 'No existe inventarios.fn_productos_listar_paginado';
    END IF;

    IF position('giro_360' in v_src) > 0 THEN
        RAISE NOTICE 'fn_productos_listar_paginado ya filtraba por giro_360: no se toca.';
        RETURN;
    END IF;

    v_busca := '           AND (p_filtros->''updated_by''       IS NULL OR ventas.fn_filtro_texto(p.updated_by,       p_filtros->''updated_by''))';

    IF position(v_busca in v_src) = 0 THEN
        RAISE EXCEPTION 'fn_productos_listar_paginado no tiene el filtro de updated_by que se esperaba';
    END IF;

    -- POR LO QUE SE VE EN LA CELDA, como el impuesto y la palanca de la web:
    -- quien escribe «completo» en la cabecera busca lo que está leyendo, no
    -- un 36. Y «de 36» saca justo los que van a medias.
    v_pone := '           AND (p_filtros->''giro_360''         IS NULL OR ventas.fn_filtro_texto('
           || E'\n                   CASE (SELECT COUNT(*) FROM ecommerce.productos_360 g WHERE g.producto_id = p.id)'
           || E'\n                        WHEN 0  THEN ''''          -- sin giro: la celda va vacía'
           || E'\n                        WHEN 36 THEN ''Completo'''
           || E'\n                        ELSE (SELECT COUNT(*) FROM ecommerce.productos_360 g WHERE g.producto_id = p.id)::text || '' de 36'''
           || E'\n                   END, p_filtros->''giro_360''))'
           || E'\n' || v_busca;

    EXECUTE replace(v_src, v_busca, v_pone);
END
$filtro$;

-- ----------------------------------------------------------------------------
-- LA COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta text[] := '{}';
    v_n     integer;
    v_prod  bigint;
    v_res   jsonb;
BEGIN
    -- El contador tiene que salir en la fila, y con el número de verdad
    SELECT p.id INTO v_prod
      FROM inventarios.productos p
     WHERE p.deleted_at IS NULL
     ORDER BY (SELECT count(*) FROM ecommerce.productos_360 g WHERE g.producto_id = p.id) DESC,
              p.id
     LIMIT 1;

    IF v_prod IS NOT NULL THEN
        v_res := inventarios.fn_productos_json(v_prod);
        IF NOT (v_res ? 'giro_360') THEN
            v_falta := array_append(v_falta, 'fn_productos_json no devuelve giro_360');
        ELSE
            SELECT count(*) INTO v_n FROM ecommerce.productos_360 WHERE producto_id = v_prod;
            IF (v_res ->> 'giro_360')::int <> v_n THEN
                v_falta := array_append(v_falta,
                    'giro_360 dice ' || (v_res ->> 'giro_360') || ' y son ' || v_n);
            END IF;
        END IF;

        -- Y lo que ya había tiene que seguir: se reescribió la función entera
        IF NOT (v_res ? 'num_imagenes') OR NOT (v_res ? 'codigo') OR NOT (v_res ? 'precio') THEN
            v_falta := array_append(v_falta, 'a la fila del producto le falta algo de lo de antes');
        END IF;
    END IF;

    -- EL FILTRO, con la forma que le llega de verdad (`op`/`valor`, que es a
    -- lo que el back traduce lo de ag-Grid). Con la forma equivocada el
    -- filtro se ignora EN SILENCIO y la comprobación pasaría sin probar nada.
    SELECT count(*) INTO v_n
      FROM inventarios.productos p
     WHERE p.deleted_at IS NULL
       AND (SELECT count(*) FROM ecommerce.productos_360 g WHERE g.producto_id = p.id)
           BETWEEN 1 AND 35;

    v_res := inventarios.fn_productos_listar_paginado(
                 1, 5, '', NULL, NULL,
                 '{"giro_360": {"op": "contains", "valor": "de 36"}}'::jsonb);
    IF COALESCE((v_res -> 'meta' ->> 'total')::bigint, -1) <> v_n THEN
        v_falta := array_append(v_falta,
            'el filtro «de 36» saca ' || COALESCE(v_res -> 'meta' ->> 'total', '?')
            || ' y a medias hay ' || v_n);
    END IF;

    -- Y los completos no pueden salir en «a medias»
    SELECT count(*) INTO v_n
      FROM inventarios.productos p
     WHERE p.deleted_at IS NULL
       AND (SELECT count(*) FROM ecommerce.productos_360 g WHERE g.producto_id = p.id) = 36;

    v_res := inventarios.fn_productos_listar_paginado(
                 1, 5, '', NULL, NULL,
                 '{"giro_360": {"op": "contains", "valor": "Completo"}}'::jsonb);
    IF COALESCE((v_res -> 'meta' ->> 'total')::bigint, -1) <> v_n THEN
        v_falta := array_append(v_falta,
            'el filtro «Completo» saca ' || COALESCE(v_res -> 'meta' ->> 'total', '?')
            || ' y completos hay ' || v_n);
    END IF;

    -- Y sin filtro tiene que seguir trayendo la primera página entera
    v_res := inventarios.fn_productos_listar_paginado(1, 5, '');
    IF COALESCE((v_res -> 'meta' ->> 'total')::bigint, 0) = 0 THEN
        v_falta := array_append(v_falta, 'la lista de productos se quedó vacía');
    END IF;
    IF jsonb_array_length(COALESCE(v_res -> 'data', '[]'::jsonb)) = 0 THEN
        v_falta := array_append(v_falta, 'la primera página no trae filas');
    END IF;
    IF NOT ((v_res -> 'data' -> 0) ? 'giro_360') THEN
        v_falta := array_append(v_falta, 'las filas de la lista no traen giro_360');
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION 'La comprobación falló: %', array_to_string(v_falta, ' | ');
    END IF;

    RAISE NOTICE 'La lista de productos ya dice cómo va el giro 360 de cada uno.';
END
$comprobar$;

COMMIT;
