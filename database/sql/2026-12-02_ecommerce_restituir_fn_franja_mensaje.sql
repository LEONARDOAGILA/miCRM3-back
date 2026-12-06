-- =============================================================================
-- VUELVE `fn_franja_mensaje`: SIN ELLA NO SE PODÍA GUARDAR EL ENCABEZADO
-- =============================================================================
-- Fecha: 02/12/2026
--
-- QUÉ PASABA. Guardar cualquier cosa del encabezado —un color, el logo, una
-- frase del buscador— devolvía «Ocurrió un error al procesar la solicitud».
-- Por dentro:
--
--     ERROR: no existe la función ecommerce.fn_franja_mensaje(jsonb)
--
-- `fn_encabezado_validar_config` la llama para revisar cada mensaje de la
-- franja de arriba, y la función NO ESTABA EN LA BASE. Sí está en el fichero
-- donde se creó (`2026-11-21_ecommerce_mas_tipos_de_letra.sql`), así que en
-- algún momento se perdió: un DROP ... CASCADE o una base que se rehízo a
-- medias. Nada la echaba de menos hasta que alguien guardaba.
--
-- ESTO NO ES UN CAMBIO: es la MISMA definición de aquel fichero, copiada tal
-- cual. Se pone en uno nuevo para que quede la fecha y el porqué.
--
-- Es idempotente: se puede volver a aplicar.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION ecommerce.fn_franja_mensaje(p_mensaje jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
    SELECT jsonb_build_object(
        'texto',            ecommerce.fn_validar_texto(p_mensaje ->> 'texto', 'El texto de un mensaje de la franja', 80, true),
        'texto_color',      ecommerce.fn_validar_color(p_mensaje ->> 'texto_color', 'El color de un texto de la franja'),
        'texto_tamano',     ecommerce.fn_validar_entero(p_mensaje ->> 'texto_tamano', 'El tamaño de un texto de la franja', 8, 48),
        'texto_fuente',     ecommerce.fn_validar_opcion(p_mensaje ->> 'texto_fuente',
                                ARRAY['titulos', 'texto', 'deportiva', 'serif',
                                      'impacto', 'manuscrita', 'elegante', 'gruesa'], 'La letra de un texto de la franja'),
        'destacado',        ecommerce.fn_validar_texto(p_mensaje ->> 'destacado', 'El destacado de un mensaje de la franja', 60),
        'destacado_color',  ecommerce.fn_validar_color(p_mensaje ->> 'destacado_color', 'El color de un destacado de la franja'),
        'destacado_tamano', ecommerce.fn_validar_entero(p_mensaje ->> 'destacado_tamano', 'El tamaño de un destacado de la franja', 8, 48),
        'destacado_fuente', ecommerce.fn_validar_opcion(p_mensaje ->> 'destacado_fuente',
                                ARRAY['titulos', 'texto', 'deportiva', 'serif',
                                      'impacto', 'manuscrita', 'elegante', 'gruesa'], 'La letra de un destacado de la franja'));
$function$;

-- ----------------------------------------------------------------------------
-- LA COMPROBACIÓN
-- ----------------------------------------------------------------------------
-- No vale con que la función exista: lo que estaba roto era GUARDAR, así que
-- se guarda de verdad —el encabezado que mande, con su propia configuración—
-- y se mira que conteste bien.
DO $comprobar$
DECLARE
    v_falta text[] := '{}';
    v_id    bigint;
    v_res   jsonb;
BEGIN
    IF to_regprocedure('ecommerce.fn_franja_mensaje(jsonb)') IS NULL THEN
        RAISE EXCEPTION 'La comprobación falló: la función no quedó creada';
    END IF;

    -- Un mensaje cualquiera, con sus dos partes
    v_res := ecommerce.fn_franja_mensaje(
        '{"texto":"hola","destacado":"ya","texto_color":"#ABCDEF","texto_tamano":"14"}'::jsonb);
    IF (v_res ->> 'texto') IS DISTINCT FROM 'hola' THEN
        v_falta := array_append(v_falta, 'el texto no sale entero');
    END IF;
    IF (v_res ->> 'texto_color') IS DISTINCT FROM '#abcdef' THEN
        v_falta := array_append(v_falta, 'el color no se normaliza a minúsculas');
    END IF;
    IF (v_res ->> 'texto_tamano')::int IS DISTINCT FROM 14 THEN
        v_falta := array_append(v_falta, 'el tamaño no pasa');
    END IF;

    -- Y LO QUE DE VERDAD ESTABA ROTO: guardar el encabezado entero
    v_id := ecommerce.fn_encabezado_vigente_id();
    IF v_id IS NOT NULL THEN
        v_res := ecommerce.fn_encabezado_modificar(
            v_id, (SELECT config FROM ecommerce.encabezado WHERE id = v_id));
        IF NOT COALESCE((v_res ->> 'success')::boolean, false) THEN
            v_falta := array_append(v_falta,
                'guardar el encabezado sigue fallando: ' || COALESCE(v_res ->> 'message', '?'));
        END IF;
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION 'La comprobación falló: %', array_to_string(v_falta, ' | ');
    END IF;

    RAISE NOTICE 'fn_franja_mensaje restituida: el encabezado se vuelve a poder guardar.';
END
$comprobar$;

COMMIT;
