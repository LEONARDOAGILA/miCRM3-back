-- ============================================================================
-- LA PORTADA DEL MÓDULO, CON LA FICHA DEL PRODUCTO
-- ============================================================================
-- Donde `fn_resumen` contaba las FRANJAS de la ficha ahora cuenta el DISEÑO
-- de la ficha: esa tabla se jubiló el 29/11/2026 y sus filas son cintas de un
-- diseño (ver 2026-11-29_ecommerce_detalle_producto.sql).
--
-- La función sale de la base tal cual y sólo se le cambia ese bloque; no se
-- reescribe nada de lo que ya contaba.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_resumen_detalle.sql
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION ecommerce.fn_resumen()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
AS $function$
DECLARE
    v jsonb := '{}'::jsonb;
    n bigint;
    m bigint;
BEGIN
    -- ---------- Lo ya migrado ----------
    SELECT count(*) FILTER (WHERE deleted_at IS NULL),
           count(*) FILTER (WHERE deleted_at IS NULL AND NOT activo)
      INTO n, m FROM ecommerce.paginas_informativas;
    v := v || jsonb_build_object('paginas', jsonb_build_object('total', n, 'ocultas', m));

    SELECT count(*) FILTER (WHERE deleted_at IS NULL),
           count(*) FILTER (WHERE deleted_at IS NULL AND NOT activo)
      INTO n, m FROM ecommerce.encabezado_enlaces
     WHERE encabezado_id = ecommerce.fn_encabezado_vigente_id();
    v := v || jsonb_build_object('encabezado', jsonb_build_object('enlaces', n, 'ocultos', m));

    -- EL PIE QUE MANDA HOY. Con varios pies, contar los de todos sumaría
    -- cinco copias de las mismas columnas y no diría nada.
    SELECT count(*) INTO n FROM ecommerce.pie_columnas
     WHERE pie_id = ecommerce.fn_pie_vigente_id() AND deleted_at IS NULL;
    SELECT count(*) INTO m FROM ecommerce.pie_elementos e
      LEFT JOIN ecommerce.pie_columnas c ON c.id = e.columna_id
     WHERE e.deleted_at IS NULL
       AND (c.id IS NULL OR c.deleted_at IS NULL)
       AND COALESCE(e.pie_id, c.pie_id) = ecommerce.fn_pie_vigente_id();
    v := v || jsonb_build_object('pie', jsonb_build_object(
            'columnas', n, 'elementos', m,
            'pies', (SELECT count(*) FROM ecommerce.pie)));

    SELECT count(*) FILTER (WHERE estado = 'visible'), count(*)
      INTO n, m FROM ecommerce.fn_categorias_web_estado();
    v := v || jsonb_build_object('categorias', jsonb_build_object('visibles', n, 'total', m));

    SELECT count(*) INTO n FROM ecommerce.galerias;
    SELECT count(*) FILTER (WHERE deleted_at IS NULL) INTO m FROM ecommerce.galerias_imagenes;
    v := v || jsonb_build_object('galerias', jsonb_build_object('galerias', n, 'imagenes', m));

    SELECT count(*) FILTER (WHERE activo), count(*)
      INTO n, m FROM ecommerce.inicio_secciones
     WHERE ecommerce.fn_inicio_seccion_viva(grupo_productos_id);
    v := v || jsonb_build_object('inicio', jsonb_build_object('visibles', n, 'total', m));

    -- Decoraciones de temporada. «hoy» es cuántas están saliendo, que como
    -- mucho es una: la base elige una sola aunque varias estén en fecha.
    SELECT count(*) FILTER (WHERE deleted_at IS NULL),
           count(*) FILTER (WHERE deleted_at IS NULL AND activo
                              AND ecommerce.fn_decoracion_toca_hoy(desde, hasta, anual))
      INTO n, m FROM ecommerce.decoraciones;
    v := v || jsonb_build_object('decoraciones', jsonb_build_object('total', n, 'en_fecha', m));

    -- ---------- Lo que todavía lee de las tablas viejas ----------
    -- Cuando se migre cada una, esta parte se cambia por la nueva. Mientras
    -- tanto, `to_regclass` evita que la portada entera reviente.
    IF to_regclass('ecommerce.sucursal') IS NOT NULL THEN
        EXECUTE 'SELECT count(*) FILTER (WHERE suc_eliminado_en IS NULL) FROM ecommerce.sucursal' INTO n;
        EXECUTE 'SELECT count(*) FILTER (WHERE sci_eliminado_en IS NULL) FROM ecommerce.sucursal_ciudad' INTO m;
        v := v || jsonb_build_object('sucursales', jsonb_build_object('tiendas', n, 'ciudades', m));
    END IF;

    IF to_regclass('ecommerce.pagina_marca') IS NOT NULL THEN
        EXECUTE 'SELECT count(*) FILTER (WHERE pma_eliminado_en IS NULL) FROM ecommerce.pagina_marca' INTO n;
        v := v || jsonb_build_object('paginas_marca', jsonb_build_object('paginas', n));
    END IF;

    -- LA FICHA DEL PRODUCTO. Donde estaban las franjas: esa tabla se jubiló
    -- el 29/11/2026 y sus filas son ahora cintas de un diseño de ficha.
    -- Se cuentan las del diseño QUE MANDA HOY, no las de todos: sumar los de
    -- cinco diseños contaría cinco copias de lo mismo.
    SELECT count(*) INTO n FROM ecommerce.detalle_producto_cintas
     WHERE detalle_id = ecommerce.fn_detalle_vigente_id() AND deleted_at IS NULL;
    SELECT count(*) INTO m FROM ecommerce.detalle_producto_bloques
     WHERE detalle_id = ecommerce.fn_detalle_vigente_id() AND NOT visible;
    v := v || jsonb_build_object('ficha', jsonb_build_object(
            'cintas', n, 'ocultos', m,
            'disenos', (SELECT count(*) FROM ecommerce.detalle_producto)));

    IF to_regclass('ecommerce.bloque_producto') IS NOT NULL THEN
        EXECUTE 'SELECT count(*) FILTER (WHERE bpr_eliminado_en IS NULL) FROM ecommerce.bloque_producto' INTO n;
        v := v || jsonb_build_object('bloques', jsonb_build_object('bloques', n));
    END IF;

    -- El catálogo sale de inventarios, que es de otro módulo
    SELECT count(*) FILTER (WHERE deleted_at IS NULL) INTO n FROM inventarios.productos;
    SELECT count(*) FILTER (WHERE deleted_at IS NULL) INTO m FROM inventarios.marcas;
    v := v || jsonb_build_object('productos', jsonb_build_object('productos', n),
                                 'marcas_tienda', jsonb_build_object('marcas', m));

    v := v || jsonb_build_object('grupos_productos', jsonb_build_object(
            'grupos', (SELECT count(*) FROM ecommerce.grupos_productos
                             WHERE deleted_at IS NULL),
            'productos',  (SELECT count(*) FROM ecommerce.grupos_productos_items i
                             JOIN ecommerce.grupos_productos s ON s.id = i.grupo_id
                             JOIN inventarios.productos p ON p.id = i.producto_id
                            WHERE s.deleted_at IS NULL AND p.deleted_at IS NULL)));
    RETURN jsonb_build_object('success', true, 'message', 'Resumen de la página web', 'data', v);
END;
$function$;

-- ----------------------------------------------------------------------------
-- COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    -- OJO: fn_resumen devuelve {success, message, data} y los conteos cuelgan
    -- de `data`, no de la raíz.
    v_datos jsonb := ecommerce.fn_resumen() -> 'data';
    v_clave text;
BEGIN
    IF v_datos -> 'ficha' IS NULL THEN
        v_falta := array_append(v_falta, 'la portada no trae la ficha del producto');
    ELSIF (v_datos -> 'ficha' ->> 'cintas') IS NULL
       OR (v_datos -> 'ficha' ->> 'disenos') IS NULL THEN
        v_falta := array_append(v_falta, 'la ficha viene sin cintas o sin diseños');
    END IF;

    IF v_datos ? 'franjas' THEN
        v_falta := array_append(v_falta, 'la portada sigue contando las franjas jubiladas');
    END IF;

    -- Y NO SE PERDIÓ NADA DE LO QUE YA CONTABA
    FOREACH v_clave IN ARRAY ARRAY['paginas', 'encabezado', 'pie', 'categorias',
                                   'galerias', 'inicio', 'decoraciones', 'productos'] LOOP
        IF v_datos -> v_clave IS NULL THEN
            v_falta := array_append(v_falta, 'se perdió ' || v_clave);
        END IF;
    END LOOP;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: la portada cuenta la ficha y sigue contando todo lo demás';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
