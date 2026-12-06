-- ============================================================================
-- LA FICHA DE UNA SECCIÓN TRAE SUS ELEMENTOS
-- ============================================================================
-- `fn_secciones_json` devuelve la sección con SU PLANTILLA al lado, que es lo
-- que la pantalla necesita para dibujar los campos. Con la etapa 5 eso ya no
-- basta: la plantilla dice QUÉ LISTAS tiene el tipo (`contenidos`), pero no
-- qué hay dentro de ellas en esta sección concreta.
--
-- Sin esto, abrir una cinta de marcas enseña el hueco de los logos vacío
-- aunque tenga diez, y el primero que se añada sería el número uno otra vez.
--
-- VAN EN EL MISMO VIAJE y no en una petición aparte: la pantalla no puede
-- pintar la sección sin ellos, así que pedirlos después sería enseñar la
-- sección a medias durante un parpadeo, y dos sitios donde puede fallar la
-- carga en vez de uno.
--
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_seccion_json_con_elementos.sql
-- ============================================================================

BEGIN;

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
            -- El producto del giro 360, con su nombre para la pantalla
            'producto_id', s.producto_id,
            'producto', pr.nombre,
            'valores', s.valores,
            'valores_tarjeta', s.valores_tarjeta,
            'desde', s.desde,
            'hasta', s.hasta,
            'created_at', s.created_at, 'created_by', s.created_by,
            'updated_at', s.updated_at, 'updated_by', s.updated_by,
            'deleted_at', s.deleted_at, 'deleted_by', s.deleted_by),
        'plantilla', ecommerce.fn_plantilla_json(s.plantilla_id),
        -- LO QUE HAY DENTRO DE SUS LISTAS. La plantilla dice cuáles tiene;
        -- esto, qué hay en ellas.
        'elementos', ecommerce.fn_elementos_json(s.id))
      FROM ecommerce.secciones s
      JOIN ecommerce.cuerpos c ON c.id = s.cuerpo_id
      LEFT JOIN ecommerce.galerias g ON g.id = s.galeria_id
      LEFT JOIN ecommerce.grupos_productos gp ON gp.id = s.grupo_id
      LEFT JOIN inventarios.productos pr ON pr.id = s.producto_id
     WHERE s.id = p_id;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_pla   bigint;
    v_cont  bigint;
    v_cuerpo bigint;
    v_sec   bigint;
    v_json  jsonb;
    v_otra  bigint;
BEGIN
    -- ---------- Las que ya existen no perdieron nada ----------
    SELECT id INTO v_otra FROM ecommerce.secciones WHERE deleted_at IS NULL ORDER BY id LIMIT 1;
    IF v_otra IS NOT NULL THEN
        v_json := ecommerce.fn_secciones_json(v_otra);

        IF v_json -> 'seccion' IS NULL OR v_json -> 'plantilla' IS NULL THEN
            v_falta := array_append(v_falta, 'la ficha perdió la sección o su plantilla');
        END IF;
        IF v_json -> 'elementos' IS NULL THEN
            v_falta := array_append(v_falta, 'la ficha no trae la lista de elementos');
        ELSIF jsonb_typeof(v_json -> 'elementos') <> 'array' THEN
            v_falta := array_append(v_falta, 'los elementos no salieron como lista');
        END IF;
        IF NOT (v_json -> 'seccion' ? 'producto_id') THEN
            v_falta := array_append(v_falta, 'la ficha no trae el producto del giro');
        END IF;
    END IF;

    -- ---------- Y una con elementos los enseña ----------
    SELECT id INTO v_pla  FROM ecommerce.plantillas WHERE codigo = 'cinta_marcas';
    SELECT id INTO v_cont FROM ecommerce.plantilla_contenidos
     WHERE plantilla_id = v_pla AND clave = 'logos';
    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE deleted_at IS NULL ORDER BY id LIMIT 1;

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible)
    VALUES (v_cuerpo, v_pla, 'ZZ ficha con elementos', 9999, false) RETURNING id INTO v_sec;

    INSERT INTO ecommerce.seccion_elementos (seccion_id, contenido_id, orden, imagen, valores)
    VALUES (v_sec, v_cont, 1, 'zz_uno.webp', '{"alt": "ZZ uno"}'::jsonb),
           (v_sec, v_cont, 2, 'zz_dos.webp', '{"alt": "ZZ dos"}'::jsonb);

    v_json := ecommerce.fn_secciones_json(v_sec);

    IF jsonb_array_length(v_json -> 'elementos') <> 2 THEN
        v_falta := array_append(v_falta,
            'la ficha devolvió ' || jsonb_array_length(v_json -> 'elementos') || ' elementos y hay 2');
    ELSIF (v_json -> 'elementos' -> 0 ->> 'imagen') <> 'zz_uno.webp' THEN
        v_falta := array_append(v_falta, 'los elementos no salieron en orden');
    ELSIF (v_json -> 'elementos' -> 0 ->> 'contenido') <> 'logos' THEN
        v_falta := array_append(v_falta, 'el elemento no dice de qué lista es');
    ELSIF (v_json -> 'elementos' -> 0 -> 'valores' ->> 'alt') <> 'ZZ uno' THEN
        v_falta := array_append(v_falta, 'el elemento no trae sus valores crudos');
    END IF;

    -- La limpieza: sólo lo mío, por id
    DELETE FROM ecommerce.seccion_elementos WHERE seccion_id = v_sec;
    DELETE FROM ecommerce.secciones WHERE id = v_sec;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'fn_secciones_json: la ficha trae sus elementos y el producto del giro.';
END;
$comprobar$;

COMMIT;
