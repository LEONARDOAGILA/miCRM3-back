-- ============================================================================
-- LA PLANTILLA LE DICE A LA PANTALLA CÓMO SE EDITA
-- ============================================================================
-- `ecommerce.plantillas.ajustes_resueltos` decide dos cosas:
--
--   · en la TIENDA, si la sección viaja con todos sus ajustes resueltos;
--   · en el CRM, CUÁL DE LOS DOS EDITORES se usa —el escrito a mano de las
--     ocho clásicas o el genérico de los trece nuevos—.
--
-- Lo primero funcionaba. Lo segundo no, porque `fn_plantilla_json` no mandaba
-- la columna: la pantalla la leía como `undefined`, entendía «no es del
-- motor» y le pintaba a una cuenta regresiva el editor de las clásicas. Como
-- ésta no tiene ninguna de sus claves, el panel salía CASI VACÍO —el nombre y
-- nada más— y sus cuarenta ajustes no había forma de tocarlos.
--
-- NO DABA NINGÚN ERROR: las dos caras del panel son `@if`, y con las dos
-- falsas no se pinta nada y no se queja nadie. Lo cazó la prueba del
-- navegador al contar los campos del panel.
--
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_plantilla_json_resueltos.sql
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION ecommerce.fn_plantilla_json(p_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
        'id', p.id, 'codigo', p.codigo, 'nombre', p.nombre, 'descripcion', p.descripcion,
        'alcance', p.alcance, 'fuente', p.fuente, 'icono', p.icono, 'orden', p.orden,
        'activo', p.activo,
        -- CUÁL DE LOS DOS EDITORES usa la pantalla, y cómo viaja a la tienda
        'ajustes_resueltos', p.ajustes_resueltos,
        'tarjeta', CASE WHEN p.tarjeta_id IS NULL THEN NULL
                        ELSE ecommerce.fn_plantilla_json(p.tarjeta_id) END,
        'campos', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', c.id, 'clave', c.clave, 'etiqueta', c.etiqueta, 'ayuda', c.ayuda,
                       'tipo', c.tipo, 'minimo', c.minimo, 'maximo', c.maximo,
                       'largo_maximo', c.largo_maximo,
                       'opciones', COALESCE(to_jsonb(c.opciones), '[]'::jsonb),
                       'defecto', c.defecto, 'obligatorio', c.obligatorio,
                       'pestana', c.pestana, 'fondo_seccion', c.fondo_seccion,
                       'contenido_id', c.contenido_id, 'pieza', c.pieza, 'orden', c.orden)
                   ORDER BY c.orden, c.id)
              FROM ecommerce.plantilla_campos c
             WHERE c.plantilla_id = p.id AND c.contenido_id IS NULL), '[]'::jsonb),
        'contenidos', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', k.id, 'clave', k.clave, 'etiqueta', k.etiqueta, 'ayuda', k.ayuda,
                       'tipo', k.tipo, 'minimo', k.minimo, 'maximo', k.maximo,
                       'acepta_movil', k.acepta_movil, 'peso_maximo_kb', k.peso_maximo_kb,
                       'imagen_ancho', k.imagen_ancho, 'imagen_alto', k.imagen_alto,
                       'recomendado_ancho', k.recomendado_ancho, 'recomendado_alto', k.recomendado_alto,
                       'recomendado_movil_ancho', k.recomendado_movil_ancho,
                       'recomendado_movil_alto', k.recomendado_movil_alto,
                       'en_tarjetas', k.en_tarjetas, 'orden', k.orden,
                       'campos', COALESCE((
                           SELECT jsonb_agg(jsonb_build_object(
                                      'id', c2.id, 'clave', c2.clave, 'etiqueta', c2.etiqueta,
                                      'ayuda', c2.ayuda, 'tipo', c2.tipo, 'minimo', c2.minimo,
                                      'maximo', c2.maximo, 'largo_maximo', c2.largo_maximo,
                                      'opciones', COALESCE(to_jsonb(c2.opciones), '[]'::jsonb),
                                      'defecto', c2.defecto, 'obligatorio', c2.obligatorio,
                                      'pieza', c2.pieza, 'orden', c2.orden)
                                  ORDER BY c2.orden, c2.id)
                             FROM ecommerce.plantilla_campos c2
                            WHERE c2.contenido_id = k.id), '[]'::jsonb))
                   ORDER BY k.orden, k.id)
              FROM ecommerce.plantilla_contenidos k
             WHERE k.plantilla_id = p.id), '[]'::jsonb))
      FROM ecommerce.plantillas p
     WHERE p.id = p_id;
$fn$;


-- El catálogo del botón «Añadir sección» también lo manda: así la pantalla
-- puede saber de antemano cómo se va a editar lo que se está eligiendo.
CREATE OR REPLACE FUNCTION ecommerce.fn_plantillas_catalogo()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', p.id, 'codigo', p.codigo, 'nombre', p.nombre,
               'descripcion', p.descripcion, 'fuente', p.fuente, 'icono', p.icono,
               'ajustes_resueltos', p.ajustes_resueltos)
           ORDER BY p.orden, p.id), '[]'::jsonb)
      FROM ecommerce.plantillas p
     WHERE p.alcance = 'seccion' AND p.activo;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_id    bigint;
    v_json  jsonb;
    v_int   integer;
BEGIN
    -- ---------- Un tipo nuevo dice que es del motor ----------
    SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'cuenta_regresiva';
    v_json := ecommerce.fn_plantilla_json(v_id);

    IF NOT (v_json ? 'ajustes_resueltos') THEN
        v_falta := array_append(v_falta, 'la plantilla no manda «ajustes_resueltos»');
    ELSIF NOT (v_json -> 'ajustes_resueltos')::boolean THEN
        v_falta := array_append(v_falta, 'la cuenta regresiva no dice que es del motor');
    END IF;

    -- ---------- Y trae con qué pintar su panel ----------
    IF jsonb_array_length(v_json -> 'campos') < 30 THEN
        v_falta := array_append(v_falta,
            'la cuenta regresiva trae sólo ' || jsonb_array_length(v_json -> 'campos') || ' campos');
    END IF;
    IF jsonb_array_length(v_json -> 'contenidos') <> 1 THEN
        v_falta := array_append(v_falta, 'la cuenta regresiva no trae su lista de fondo');
    END IF;

    -- EL CONTENIDO TRAE SU PESO Y SU MEDIDA: es lo que la pantalla enseña
    -- ANTES de subir, para no decirlo después en un error
    IF (v_json -> 'contenidos' -> 0 ->> 'peso_maximo_kb') IS NULL THEN
        v_falta := array_append(v_falta, 'el contenido no dice cuánto puede pesar');
    END IF;
    IF (v_json -> 'contenidos' -> 0 ->> 'recomendado_ancho') IS NULL THEN
        v_falta := array_append(v_falta, 'el contenido no dice la medida recomendada');
    END IF;

    -- ---------- Y una CLÁSICA dice que NO ----------
    SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'banner_simple';
    v_json := ecommerce.fn_plantilla_json(v_id);
    IF (v_json -> 'ajustes_resueltos')::boolean THEN
        v_falta := array_append(v_falta,
            'una de las ocho clásicas dice que es del motor y cambiaría de editor');
    END IF;

    -- ---------- El catálogo también lo manda ----------
    SELECT count(*) INTO v_int
      FROM jsonb_array_elements(ecommerce.fn_plantillas_catalogo()) e
     WHERE (e -> 'ajustes_resueltos')::boolean;
    IF v_int <> 13 THEN
        v_falta := array_append(v_falta,
            'el catálogo marca ' || v_int || ' tipos como del motor y son 13');
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'fn_plantilla_json: la pantalla ya sabe cuál de los dos editores le toca a cada tipo.';
END;
$comprobar$;

COMMIT;
