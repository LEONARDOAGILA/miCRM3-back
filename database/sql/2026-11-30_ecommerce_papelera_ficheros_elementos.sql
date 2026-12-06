-- ============================================================================
-- AL VACIAR LA PAPELERA, LOS FICHEROS DE LOS ELEMENTOS TAMBIÉN
-- ============================================================================
-- `fn_secciones_papelera_vaciar` borra las secciones de la papelera, y sus
-- elementos se van detrás por la clave foránea en cascada. LAS IMÁGENES DE
-- ESOS ELEMENTOS SE QUEDABAN EN EL DISCO: nadie las reclama, nadie las ve, y
-- en una vitrina de quince tarjetas son quince ficheros por sección borrada.
--
-- No se puede arreglar en PHP solo, porque cuando el controlador recibe la
-- respuesta las filas ya no están y no hay de dónde sacar los nombres. Así
-- que la función los recoge ANTES de borrar y los devuelve en `sueltas`, que
-- es el trato que ya tienen el fondo de una página y las imágenes de un
-- elemento.
--
-- LAS DE LA GALERÍA NO VAN AHÍ, y eso no cambia: ésas salen de la biblioteca
-- compartida y pueden estar en otras diez partes.
--
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_papelera_ficheros_elementos.sql
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_papelera_vaciar(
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
    v_cuantas  integer := 0;
    v_galerias bigint[];
    v_sueltas  jsonb;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.secciones',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_galerias := ARRAY(
        SELECT g.id
          FROM ecommerce.secciones s
          JOIN ecommerce.galerias g ON g.id = s.galeria_id
         WHERE s.deleted_at IS NOT NULL
           AND g.clave = 'inicio_banner_' || g.id
           -- Que no la esté usando otra sección viva, ni una de la tabla vieja
           -- mientras las dos conviven.
           AND NOT EXISTS (SELECT 1 FROM ecommerce.secciones o
                            WHERE o.galeria_id = g.id AND o.deleted_at IS NULL)
           AND NOT EXISTS (SELECT 1 FROM ecommerce.inicio_secciones i
                            WHERE i.galeria_id = g.id));

    -- LOS FICHEROS DE LOS ELEMENTOS, ANTES DE QUE LAS FILAS DESAPAREZCAN.
    -- Se recogen los de las secciones que se van, y sólo los que no estén
    -- también en una sección que se queda: el nombre lo pone el servidor al
    -- azar y no debería repetirse, pero borrar un fichero en uso no se
    -- arregla después.
    SELECT COALESCE(jsonb_agg(DISTINCT f), '[]'::jsonb) INTO v_sueltas
      FROM (
        SELECT e.imagen AS f
          FROM ecommerce.seccion_elementos e
          JOIN ecommerce.secciones s ON s.id = e.seccion_id
         WHERE s.deleted_at IS NOT NULL AND e.imagen IS NOT NULL
         UNION ALL
        SELECT e.imagen_movil
          FROM ecommerce.seccion_elementos e
          JOIN ecommerce.secciones s ON s.id = e.seccion_id
         WHERE s.deleted_at IS NOT NULL AND e.imagen_movil IS NOT NULL
      ) t
     WHERE NOT EXISTS (
        SELECT 1 FROM ecommerce.seccion_elementos o
          JOIN ecommerce.secciones v ON v.id = o.seccion_id
         WHERE v.deleted_at IS NULL
           AND (o.imagen = t.f OR o.imagen_movil = t.f));

    DELETE FROM ecommerce.galerias_imagenes WHERE galeria_id = ANY (v_galerias);

    -- Los elementos se van en cascada con su sección
    DELETE FROM ecommerce.secciones WHERE deleted_at IS NOT NULL;
    GET DIAGNOSTICS v_cuantas = ROW_COUNT;

    DELETE FROM ecommerce.galerias WHERE id = ANY (v_galerias);

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_cuantas = 0 THEN 'La papelera de secciones ya estaba vacía'
                        ELSE format('Borrada(s) %s sección(es) para siempre', v_cuantas) END,
        'data', jsonb_build_object(
            'sueltas',  v_sueltas,
            'secciones', (ecommerce.fn_secciones_papelera_listar() -> 'data')));
END;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta  text[] := ARRAY[]::text[];
    v_pla    bigint;
    v_cont   bigint;
    v_cuerpo bigint;
    v_sec    bigint;
    v_viva   bigint;
    v_json   jsonb;
    v_otros  integer;
    v_cuantas integer;
BEGIN
    SELECT count(*) INTO v_otros FROM ecommerce.secciones WHERE deleted_at IS NOT NULL;

    -- LA PAPELERA PUEDE TENER COSAS DE LEONARDO, y vaciarla de verdad sería
    -- borrarle el trabajo. Pero no probar el vaciado es no probar lo único
    -- que cambia este fichero.
    --
    -- Así que la prueba entera va en un BLOQUE ANIDADO que termina lanzando
    -- una excepción a propósito: en plpgsql eso es una subtransacción, y al
    -- salir se deshace TODO lo que hizo —incluido el borrado de lo que había
    -- en la papelera—. Las variables, en cambio, no se deshacen: son del
    -- lenguaje, no de la base, así que lo que se midió sigue ahí abajo.
    BEGIN
        SELECT id INTO v_pla  FROM ecommerce.plantillas WHERE codigo = 'cinta_marcas';
        SELECT id INTO v_cont FROM ecommerce.plantilla_contenidos
         WHERE plantilla_id = v_pla AND clave = 'logos';
        SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE deleted_at IS NULL ORDER BY id LIMIT 1;

        -- Una que se va a la papelera, con su logo...
        INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible)
        VALUES (v_cuerpo, v_pla, 'ZZ cinta a borrar', 9998, false) RETURNING id INTO v_sec;
        INSERT INTO ecommerce.seccion_elementos (seccion_id, contenido_id, orden, imagen)
        VALUES (v_sec, v_cont, 1, 'zz_se_va.webp');

        -- ...y otra que se queda, con un fichero que por lo que sea se llama igual
        INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible)
        VALUES (v_cuerpo, v_pla, 'ZZ cinta que se queda', 9999, false) RETURNING id INTO v_viva;
        INSERT INTO ecommerce.seccion_elementos (seccion_id, contenido_id, orden, imagen)
        VALUES (v_viva, v_cont, 1, 'zz_se_queda.webp');

        UPDATE ecommerce.secciones SET deleted_at = now() WHERE id = v_sec;

        v_json := ecommerce.fn_secciones_papelera_vaciar(1, 'ZZPRUEBA');

        -- Deshace el bloque entero: lo de Leonardo vuelve a su sitio
        RAISE EXCEPTION 'zz_deshacer';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'zz_deshacer' THEN
            v_falta := array_append(v_falta, 'la prueba reventó: ' || SQLERRM);
        END IF;
    END;

    IF v_json IS NULL THEN
        v_falta := array_append(v_falta, 'el vaciado no llegó a ejecutarse');
    ELSE
        IF NOT (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'no dejó vaciar: ' || (v_json ->> 'message'));
        END IF;

        IF NOT (v_json -> 'data' -> 'sueltas') @> '["zz_se_va.webp"]'::jsonb THEN
            v_falta := array_append(v_falta,
                'el fichero del elemento borrado no salió como suelto, salieron ' ||
                (v_json -> 'data' -> 'sueltas')::text);
        END IF;

        IF (v_json -> 'data' -> 'sueltas') @> '["zz_se_queda.webp"]'::jsonb THEN
            v_falta := array_append(v_falta,
                'iba a borrar el fichero de una sección que NO está en la papelera');
        END IF;

        -- Y la lista de la papelera sigue llegando, ahora dentro de `secciones`
        IF v_json -> 'data' -> 'secciones' IS NULL THEN
            v_falta := array_append(v_falta, 'la respuesta se quedó sin la lista de la papelera');
        END IF;
    END IF;

    -- ---------- Y lo de Leonardo volvió entero ----------
    SELECT count(*) INTO v_cuantas FROM ecommerce.secciones WHERE deleted_at IS NOT NULL;
    IF v_cuantas <> v_otros THEN
        v_falta := array_append(v_falta,
            'la papelera tenía ' || v_otros || ' secciones y ahora tiene ' || v_cuantas ||
            ': LA PRUEBA SE LLEVÓ TRABAJO DE OTRA PERSONA');
    END IF;

    -- Y las dos de prueba no quedaron por ahí
    IF EXISTS (SELECT 1 FROM ecommerce.secciones WHERE nombre LIKE 'ZZ cinta%') THEN
        v_falta := array_append(v_falta, 'quedaron secciones de prueba sin limpiar');
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'Papelera de secciones: los ficheros de los elementos salen para que PHP los borre.';
END;
$comprobar$;

COMMIT;
