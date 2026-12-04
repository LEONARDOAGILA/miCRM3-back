-- ============================================================================
-- LAS DECORACIONES, EN LA PORTADA DEL MÓDULO
-- ============================================================================
-- Un bloque más en `fn_resumen`, para que la tarjeta de Decoraciones enseñe su
-- cuenta como las demás. La función sale de la base tal cual y sólo se le mete
-- esto; no se reescribe nada de lo que ya contaba.
--
-- «en_fecha» NO ES «CUÁNTAS SE VEN»: cuenta las encendidas a las que les tocan
-- las fechas, y de ésas la tienda dibuja UNA sola. La tarjeta lo dice así para
-- que no parezca que se están viendo tres a la vez.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_resumen_con_decoraciones.sql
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

    SELECT count(*) FILTER (WHERE deleted_at IS NULL) INTO n FROM ecommerce.pie_columnas;
    SELECT count(*) FILTER (WHERE deleted_at IS NULL) INTO m FROM ecommerce.pie_enlaces;
    v := v || jsonb_build_object('pie', jsonb_build_object('columnas', n, 'enlaces', m));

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

    IF to_regclass('ecommerce.franjas_detalle') IS NOT NULL THEN
        EXECUTE 'SELECT count(*) FILTER (WHERE fde_eliminado_en IS NULL) FROM ecommerce.franjas_detalle' INTO n;
        v := v || jsonb_build_object('franjas', jsonb_build_object('franjas', n));
    END IF;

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
    v_datos jsonb  := ecommerce.fn_resumen() -> 'data';
    v_clave text;
BEGIN
    IF v_datos -> 'decoraciones' IS NULL THEN
        v_falta := array_append(v_falta, 'la portada no trae las decoraciones');
    ELSIF (v_datos -> 'decoraciones' ->> 'total') IS NULL
       OR (v_datos -> 'decoraciones' ->> 'en_fecha') IS NULL THEN
        v_falta := array_append(v_falta, 'vienen las decoraciones pero sin total o sin en_fecha');
    END IF;

    -- Y NO SE PERDIÓ NADA DE LO QUE YA CONTABA
    FOREACH v_clave IN ARRAY ARRAY['paginas', 'encabezado', 'pie', 'categorias', 'galerias', 'inicio'] LOOP
        IF v_datos -> v_clave IS NULL THEN
            v_falta := array_append(v_falta, 'se perdió ' || v_clave);
        END IF;
    END LOOP;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: la portada cuenta las decoraciones y sigue contando todo lo demás';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
