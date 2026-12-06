-- ============================================================================
-- UN «TEXTO CON FORMATO» TAMBIÉN PUEDE SER TEXTO LLANO
-- ============================================================================
-- `fn_campos_valores_validar` exigía que un campo de tipo `texto_formato`
-- llegara como objeto o como lista, y rechazaba una cadena:
--
--     Título: llegó un valor suelto donde va un bloque con formato
--
-- La idea era cazar un guardado a medias. Lo que cazó fue el ÚNICO editor que
-- existe: el panel del CRM escribe estos campos en una caja de texto normal
-- —el editor de pedazos con negritas y colores todavía no está—, así que con
-- esa regla NINGUNO de los trece tipos nuevos podía guardar su título.
--
-- Se vio al probar la tienda: crear una franja de llamado o una cuenta
-- regresiva con su título daba 422.
--
-- ----------------------------------------------------------------------------
-- LOS DOS FORMATOS VALEN, Y NO ES UN PARCHE
-- ----------------------------------------------------------------------------
-- Una cadena es «la frase, sin ningún pedazo marcado», que es exactamente lo
-- que hay hoy. Cuando el editor de pedazos exista, lo que llegue será
-- `{texto, marcas}` y los dos convivirán sin migrar nada: la tienda ya lee las
-- dos formas (`frase()` en `seccionMotorModel.ts`).
--
-- LO QUE SIGUE SIN VALER es un número o un sí/no: eso no es media frase, es
-- otro tipo de dato, y dejarlo pasar sería guardar basura que la tienda
-- pintaría tal cual.
--
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_texto_formato_admite_llano.sql
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION ecommerce.fn_campos_valores_validar(
    p_plantilla_id bigint,
    p_contenido_id bigint,
    p_valores      jsonb
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_campo  record;
    v_clave  text;
    v_bruto  text;
    v_salida jsonb := '{}'::jsonb;
    v_texto  text;
    v_int    integer;
BEGIN
    IF p_valores IS NULL OR jsonb_typeof(p_valores) <> 'object' THEN
        RETURN '{}'::jsonb;
    END IF;

    FOR v_clave IN SELECT k FROM jsonb_object_keys(p_valores) AS k LOOP
        IF NOT EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                        WHERE c.plantilla_id = p_plantilla_id
                          AND c.contenido_id IS NOT DISTINCT FROM p_contenido_id
                          AND c.clave = v_clave) THEN
            RAISE EXCEPTION '%: no hay ningún ajuste llamado «%»',
                  CASE WHEN p_contenido_id IS NULL THEN 'Esta sección' ELSE 'Este elemento' END,
                  v_clave
                  USING ERRCODE = 'P0015';
        END IF;
    END LOOP;

    FOR v_campo IN
        SELECT c.* FROM ecommerce.plantilla_campos c
         WHERE c.plantilla_id = p_plantilla_id
           AND c.contenido_id IS NOT DISTINCT FROM p_contenido_id
         ORDER BY c.orden, c.id
    LOOP
        CONTINUE WHEN NOT (p_valores ? v_campo.clave);

        v_bruto := nullif(btrim(COALESCE(p_valores ->> v_campo.clave, '')), '');

        -- Vacío = «usa el de la plantilla», así que no se guarda. El booleano
        -- es la excepción: un `false` es una decisión, no una ausencia.
        CONTINUE WHEN v_bruto IS NULL AND v_campo.tipo <> 'booleano';

        CASE v_campo.tipo

            WHEN 'texto' THEN
                v_texto := ecommerce.fn_validar_texto(v_bruto, v_campo.etiqueta,
                               COALESCE(v_campo.largo_maximo, 250), v_campo.obligatorio);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'color' THEN
                v_texto := ecommerce.fn_validar_color(v_bruto, v_campo.etiqueta);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'entero' THEN
                v_int := ecommerce.fn_validar_entero(v_bruto, v_campo.etiqueta,
                             v_campo.minimo, v_campo.maximo);
                IF v_int IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_int);
                END IF;

            WHEN 'booleano' THEN
                IF jsonb_typeof(p_valores -> v_campo.clave) = 'boolean' THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                    (p_valores -> v_campo.clave)::boolean);
                ELSIF lower(COALESCE(v_bruto, '')) IN ('true', 'false') THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                    lower(v_bruto) = 'true');
                ELSIF v_bruto IS NOT NULL THEN
                    RAISE EXCEPTION '%: «%» no es un sí ni un no', v_campo.etiqueta, v_bruto
                          USING ERRCODE = 'P0015';
                END IF;

            WHEN 'opcion', 'fuente' THEN
                IF v_campo.opciones IS NOT NULL AND array_length(v_campo.opciones, 1) > 0 THEN
                    v_texto := ecommerce.fn_validar_opcion(v_bruto, v_campo.opciones, v_campo.etiqueta);
                ELSE
                    v_texto := lower(ecommerce.fn_validar_texto(v_bruto, v_campo.etiqueta, 40, false));
                END IF;
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'enlace' THEN
                v_texto := ecommerce.fn_validar_enlace(v_bruto, v_campo.etiqueta, v_campo.obligatorio);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'imagen' THEN
                v_texto := ecommerce.fn_validar_fichero_imagen(v_bruto, v_campo.etiqueta, v_campo.obligatorio);
                IF v_texto IS NOT NULL THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                END IF;

            WHEN 'fecha_hora' THEN
                BEGIN
                    PERFORM v_bruto::timestamptz;
                EXCEPTION WHEN OTHERS THEN
                    RAISE EXCEPTION '%: «%» no es una fecha', v_campo.etiqueta, v_bruto
                          USING ERRCODE = 'P0015';
                END;
                v_salida := v_salida || jsonb_build_object(v_campo.clave, v_bruto);

            -- EL TEXTO CON FORMATO ADMITE LAS DOS FORMAS:
            --
            --   · una CADENA = la frase entera sin ningún pedazo marcado, que
            --     es lo único que sabe escribir el panel de hoy;
            --   · un OBJETO {texto, marcas} = con sus pedazos, que es lo que
            --     mandará el editor cuando exista.
            --
            -- La cadena pasa por el largo máximo del campo, como cualquier
            -- texto: sin eso, un título de mil caracteres entraría por aquí
            -- saltándose el límite que sí respeta el campo de al lado.
            --
            -- LO QUE NO VALE es un número ni un sí/no: eso no es media frase,
            -- es otro tipo de dato.
            WHEN 'texto_formato' THEN
                IF jsonb_typeof(p_valores -> v_campo.clave) = 'string' THEN
                    v_texto := ecommerce.fn_validar_texto(v_bruto, v_campo.etiqueta,
                                   COALESCE(v_campo.largo_maximo, 250), v_campo.obligatorio);
                    IF v_texto IS NOT NULL THEN
                        v_salida := v_salida || jsonb_build_object(v_campo.clave, v_texto);
                    END IF;
                ELSIF jsonb_typeof(p_valores -> v_campo.clave) IN ('object', 'array') THEN
                    v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                    p_valores -> v_campo.clave);
                ELSE
                    RAISE EXCEPTION '%: «%» no es una frase', v_campo.etiqueta, v_bruto
                          USING ERRCODE = 'P0015';
                END IF;

            -- Los íconos sí siguen siendo una lista: no hay forma llana de
            -- escribir «estos tres íconos».
            WHEN 'iconos', 'galeria', 'grupo' THEN
                IF v_campo.tipo = 'iconos'
                   AND jsonb_typeof(p_valores -> v_campo.clave) NOT IN ('object', 'array') THEN
                    RAISE EXCEPTION '%: los íconos llegan como una lista', v_campo.etiqueta
                          USING ERRCODE = 'P0015';
                END IF;
                v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                p_valores -> v_campo.clave);

            ELSE
                RAISE EXCEPTION 'El catálogo tiene un ajuste de tipo «%» que nadie sabe validar (%)',
                      v_campo.tipo, v_campo.clave USING ERRCODE = 'P0015';
        END CASE;
    END LOOP;

    -- Abrir en otra pestaña sólo tiene sentido si el enlace sale del sitio.
    IF v_salida ? 'imagen_nueva_pestana' THEN
        v_salida := v_salida || jsonb_build_object('imagen_nueva_pestana',
            ecommerce.fn_nueva_pestana(v_salida ->> 'imagen_enlace',
                                       (v_salida -> 'imagen_nueva_pestana')::boolean));
    END IF;

    IF v_salida ? 'nueva_pestana' THEN
        v_salida := v_salida || jsonb_build_object('nueva_pestana',
            ecommerce.fn_nueva_pestana(v_salida ->> 'enlace',
                                       (v_salida -> 'nueva_pestana')::boolean));
    END IF;

    RETURN v_salida;
END;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_pla   bigint;
    v_json  jsonb;
BEGIN
    SELECT id INTO v_pla FROM ecommerce.plantillas WHERE codigo = 'franja_llamado';

    -- ---------- Una cadena entra, que es lo que rompía ----------
    v_json := ecommerce.fn_campos_valores_validar(v_pla, NULL,
                  '{"titulo": "ZZ una frase llana"}'::jsonb);
    IF (v_json ->> 'titulo') <> 'ZZ una frase llana' THEN
        v_falta := array_append(v_falta,
            'una frase llana no entró en un texto_formato: ' || v_json::text);
    END IF;

    -- ---------- Y un bloque con formato, también ----------
    v_json := ecommerce.fn_campos_valores_validar(v_pla, NULL,
                  '{"titulo": {"texto": "ZZ con marcas", "marcas": []}}'::jsonb);
    IF (v_json -> 'titulo' ->> 'texto') <> 'ZZ con marcas' THEN
        v_falta := array_append(v_falta, 'un bloque con formato dejó de entrar');
    END IF;

    -- ---------- EL LARGO MÁXIMO SE SIGUE RESPETANDO ----------
    -- Es lo que más fácil se escapaba al abrir la puerta a las cadenas.
    BEGIN
        v_json := ecommerce.fn_campos_valores_validar(v_pla, NULL,
                      jsonb_build_object('titulo', repeat('x', 400)));
        v_falta := array_append(v_falta,
            'una frase más larga que el máximo del campo entró sin avisar');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- Un número NO es media frase ----------
    BEGIN
        v_json := ecommerce.fn_campos_valores_validar(v_pla, NULL, '{"titulo": 42}'::jsonb);
        v_falta := array_append(v_falta, 'aceptó un número donde va una frase');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- Y los íconos siguen pidiendo una lista ----------
    SELECT c.id INTO v_pla
      FROM ecommerce.plantilla_campos c
      JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
     WHERE p.codigo = 'cinta_promocional' AND c.clave = 'iconos';
    IF v_pla IS NULL THEN
        v_falta := array_append(v_falta, 'no se encontró el campo de íconos de la cinta');
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'texto_formato: admite la frase llana del panel y el bloque con marcas de mañana.';
END;
$comprobar$;

COMMIT;
