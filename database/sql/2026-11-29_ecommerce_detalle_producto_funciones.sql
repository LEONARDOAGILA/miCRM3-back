-- ============================================================================
-- LAS FUNCIONES DEL DISEÑO DE LA FICHA DEL PRODUCTO
-- ============================================================================
-- Va DESPUÉS de 2026-11-29_ecommerce_detalle_producto.sql, que es el que crea
-- las tablas y trae las franjas que había.
--
-- Son las mismas del pie con otro nombre: `fn_detalle_cual`,
-- `fn_detalle_vigente_id`, `fn_detalles_crear/guardar/activar/principal/
-- eliminar`… y por lo mismo —el encabezado, el pie y ahora la ficha hacen lo
-- MISMO (varios, con fechas y uno de reserva), y tres maneras distintas de
-- hacerlo serían tres cosas que aprender.
--
-- ----------------------------------------------------------------------------
-- Y AQUÍ SE JUBILA `ecommerce.franjas_detalle`, al final del fichero: primero
-- se arreglan las dos funciones que la nombraban (`fn_resumen` y
-- `fn_pagina_web_proximo_cambio`) y después se borran sus once funciones y la
-- tabla. Sus filas ya están copiadas como cintas por el fichero anterior.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_detalle_producto_funciones.sql
-- ============================================================================

BEGIN;

-- ============================================================================
-- CUÁL ES EL DISEÑO
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cual(p_id bigint DEFAULT NULL)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    SELECT COALESCE(p_id,
                    (SELECT d.id FROM ecommerce.detalle_producto d WHERE d.principal),
                    (SELECT min(d.id) FROM ecommerce.detalle_producto d));
$$;

-- El que la tienda está pintando AHORA. La misma regla del encabezado y del
-- pie: gana la campaña que esté en fecha (la que empezó más tarde) y, si no
-- hay ninguna, el predeterminado.
CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_vigente_id()
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    SELECT COALESCE(
        (SELECT d.id
           FROM ecommerce.detalle_producto d
          WHERE d.activo AND ecommerce.fn_vigente(d.desde, d.hasta)
          ORDER BY CASE WHEN d.desde IS NOT NULL OR d.hasta IS NOT NULL THEN 0 ELSE 1 END,
                   d.desde DESC NULLS LAST,
                   d.principal DESC,
                   d.id DESC
          LIMIT 1),
        (SELECT d.id FROM ecommerce.detalle_producto d WHERE d.principal),
        (SELECT min(d.id) FROM ecommerce.detalle_producto d));
$$;

-- ============================================================================
-- LAS FILAS DE UNA CINTA
-- ============================================================================
-- Devuelve las filas limpias, o revienta diciendo qué está mal.
--
-- ES LO QUE DARÍAN GRATIS TRES TABLAS (filas, piezas, iconos) y por eso está
-- escrito con cuidado: `filas` es un jsonb porque esos tres niveles se leen y
-- se escriben SIEMPRE juntos desde una sola pantalla, pero eso no quita que
-- haya que comprobar la forma. Sin esto, un fallo de la pantalla deja en la
-- base una cinta que la tienda no sabe pintar.
CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cinta_validar_filas(p_filas jsonb)
RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    v_salida jsonb := '[]'::jsonb;
    v_fila   jsonb;
    v_pieza  jsonb;
    v_piezas jsonb;
    v_trozo  jsonb;
    v_trozos jsonb;
    v_icono  jsonb;
    v_iconos jsonb;
    v_texto  text;
    v_nombre text;
    v_n      integer;
BEGIN
    IF p_filas IS NULL OR jsonb_typeof(p_filas) <> 'array' THEN
        RAISE EXCEPTION 'Las filas de la cinta no tienen la forma esperada' USING ERRCODE = 'P0015';
    END IF;

    -- DOS FILAS COMO MUCHO: la cinta es una franja baja dentro de la columna
    -- de compra, y con tres deja de ser una franja
    IF jsonb_array_length(p_filas) > 2 THEN
        RAISE EXCEPTION 'Una cinta admite dos filas como mucho' USING ERRCODE = 'P0015';
    END IF;

    FOR v_fila IN SELECT * FROM jsonb_array_elements(p_filas) LOOP
        IF jsonb_typeof(v_fila) <> 'array' THEN
            RAISE EXCEPTION 'Cada fila de la cinta es una lista de piezas' USING ERRCODE = 'P0015';
        END IF;
        IF jsonb_array_length(v_fila) > 10 THEN
            RAISE EXCEPTION 'Una fila admite diez piezas como mucho' USING ERRCODE = 'P0015';
        END IF;

        v_piezas := '[]'::jsonb;

        FOR v_pieza IN SELECT * FROM jsonb_array_elements(v_fila) LOOP
            IF COALESCE(v_pieza ->> 'tipo', 'frase') = 'frase' THEN
                v_trozos := '[]'::jsonb;

                IF jsonb_typeof(v_pieza -> 'trozos') <> 'array' THEN
                    RAISE EXCEPTION 'Una frase de la cinta necesita sus trozos' USING ERRCODE = 'P0015';
                END IF;

                FOR v_trozo IN SELECT * FROM jsonb_array_elements(v_pieza -> 'trozos') LOOP
                    v_texto := ecommerce.fn_validar_texto(v_trozo ->> 'texto',
                                   'El texto de la cinta', 120, true);
                    v_trozos := v_trozos || jsonb_build_array(jsonb_build_object(
                        'texto',   v_texto,
                        'negrita', COALESCE((v_trozo -> 'negrita') = 'true'::jsonb, false)));
                END LOOP;

                -- Una frase sin nada escrito no se guarda: en la tienda sería
                -- un hueco, y en la pantalla una fila que no se entiende
                IF jsonb_array_length(v_trozos) = 0 THEN
                    CONTINUE;
                END IF;

                v_piezas := v_piezas || jsonb_build_array(jsonb_build_object(
                    'tipo',   'frase',
                    'trozos', v_trozos,
                    'tamano', COALESCE(ecommerce.fn_validar_entero(v_pieza ->> 'tamano',
                                  'El tamaño de la frase', 10, 40), 18),
                    'color',  ecommerce.fn_validar_color(v_pieza ->> 'color', 'El color de la frase')));

            ELSIF v_pieza ->> 'tipo' = 'iconos' THEN
                v_iconos := '[]'::jsonb;

                IF jsonb_typeof(v_pieza -> 'iconos') <> 'array' THEN
                    RAISE EXCEPTION 'Un grupo de iconos necesita su lista' USING ERRCODE = 'P0015';
                END IF;
                IF jsonb_array_length(v_pieza -> 'iconos') > 8 THEN
                    RAISE EXCEPTION 'Un grupo admite ocho iconos como mucho' USING ERRCODE = 'P0015';
                END IF;

                FOR v_icono IN SELECT * FROM jsonb_array_elements(v_pieza -> 'iconos') LOOP
                    -- O UN DIBUJO DE LA TIENDA O UNA IMAGEN SUBIDA, no las dos:
                    -- con las dos no se sabría cuál pintar
                    IF nullif(btrim(COALESCE(v_icono ->> 'imagen', '')), '') IS NOT NULL THEN
                        v_iconos := v_iconos || jsonb_build_array(jsonb_build_object(
                            'imagen', ecommerce.fn_validar_fichero_imagen(v_icono ->> 'imagen',
                                          'El logo de la cinta', true)));
                    ELSE
                        v_nombre := ecommerce.fn_validar_texto(v_icono ->> 'icono',
                                        'El icono de la cinta', 40, true);
                        IF v_nombre !~ '^[a-z0-9_-]+$' THEN
                            RAISE EXCEPTION 'El icono «%» sólo admite letras minúsculas, números y guiones',
                                  v_nombre USING ERRCODE = 'P0015';
                        END IF;
                        v_iconos := v_iconos || jsonb_build_array(jsonb_build_object(
                            'icono', v_nombre,
                            'color', ecommerce.fn_validar_color(v_icono ->> 'color', 'El color del icono')));
                    END IF;
                END LOOP;

                IF jsonb_array_length(v_iconos) = 0 THEN
                    CONTINUE;
                END IF;

                v_piezas := v_piezas || jsonb_build_array(jsonb_build_object(
                    'tipo',   'iconos',
                    'iconos', v_iconos,
                    'alto',   COALESCE(ecommerce.fn_validar_entero(v_pieza ->> 'alto',
                                  'El alto de los iconos', 12, 60), 24)));
            ELSE
                RAISE EXCEPTION 'En una cinta sólo caben frases y grupos de iconos' USING ERRCODE = 'P0015';
            END IF;
        END LOOP;

        v_salida := v_salida || jsonb_build_array(v_piezas);
    END LOOP;

    -- Sin ninguna fila, una vacía: la cinta existe y se le escribe después
    IF jsonb_array_length(v_salida) = 0 THEN
        v_salida := '[[]]'::jsonb;
    END IF;

    RETURN v_salida;
END;
$$;

-- ============================================================================
-- LEER
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_bloques_json(p_detalle_id bigint)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id',      b.id,
               'tipo',    b.tipo,
               'orden',   b.orden,
               'visible', b.visible,
               'color',            b.color,
               'color_secundario', b.color_secundario,
               'tamano',           b.tamano,
               'mayusculas',       b.mayusculas,
               'tachado_visible',  b.tachado_visible,
               'redondeo',         b.redondeo,
               'disposicion',      b.disposicion,
               'principal_texto',        b.principal_texto,
               'principal_borde',        b.principal_borde,
               'principal_hover_fondo',  b.principal_hover_fondo,
               'principal_hover_texto',  b.principal_hover_texto,
               'principal_hover_borde',  b.principal_hover_borde,
               'secundario_fondo',       b.secundario_fondo,
               'secundario_borde',       b.secundario_borde,
               'secundario_hover_fondo', b.secundario_hover_fondo,
               'secundario_hover_texto', b.secundario_hover_texto,
               'secundario_hover_borde', b.secundario_hover_borde)
           ORDER BY b.orden, b.id), '[]'::jsonb)
      FROM ecommerce.detalle_producto_bloques b
     WHERE b.detalle_id = p_detalle_id;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cintas_json(p_detalle_id bigint)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id',           c.id,
               'orden',        c.orden,
               'visible',      c.visible,
               'movimiento',   c.movimiento,
               'velocidad',    c.velocidad,
               'fondo',        c.fondo,
               'borde_color',  c.borde_color,
               'borde_grosor', c.borde_grosor,
               'relleno',      c.relleno,
               'fuente',       c.fuente,
               'filas',        c.filas)
           ORDER BY c.orden, c.id), '[]'::jsonb)
      FROM ecommerce.detalle_producto_cintas c
     WHERE c.detalle_id = p_detalle_id AND c.deleted_at IS NULL;
$$;

-- El diseño entero, para la pantalla de administración.
CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_obtener(p_id bigint DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT jsonb_build_object('success', true, 'message', 'Diseño de la ficha',
        'data', jsonb_build_object(
            'id',        d.id,
            'nombre',    d.nombre,
            'desde',     to_char(d.desde, 'YYYY-MM-DD"T"HH24:MI'),
            'hasta',     to_char(d.hasta, 'YYYY-MM-DD"T"HH24:MI'),
            'activo',    d.activo,
            'principal', d.principal,
            'estado',    CASE
                WHEN NOT d.activo THEN 'oculto'
                WHEN d.desde IS NOT NULL AND CURRENT_TIMESTAMP < d.desde THEN 'programado'
                WHEN d.hasta IS NOT NULL AND CURRENT_TIMESTAMP > d.hasta THEN 'terminado'
                ELSE 'visible' END,
            -- Si es el que la tienda está pintando ahora mismo
            'manda',     d.id = ecommerce.fn_detalle_vigente_id(),
            'bloques',   ecommerce.fn_detalle_bloques_json(d.id),
            'cintas',    ecommerce.fn_detalle_cintas_json(d.id),
            'updated_at', to_char(d.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_by', d.updated_by))
      FROM ecommerce.detalle_producto d WHERE d.id = ecommerce.fn_detalle_cual(p_id);
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalles_listar()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    SELECT jsonb_build_object('success', true, 'message', 'Diseños de la ficha',
        'data', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id',        d.id,
                       'nombre',    d.nombre,
                       'desde',     to_char(d.desde, 'YYYY-MM-DD"T"HH24:MI'),
                       'hasta',     to_char(d.hasta, 'YYYY-MM-DD"T"HH24:MI'),
                       'activo',    d.activo,
                       'principal', d.principal,
                       'estado',    CASE
                           WHEN NOT d.activo THEN 'oculto'
                           WHEN d.desde IS NOT NULL AND CURRENT_TIMESTAMP < d.desde THEN 'programado'
                           WHEN d.hasta IS NOT NULL AND CURRENT_TIMESTAMP > d.hasta THEN 'terminado'
                           ELSE 'visible' END,
                       'manda',     d.id = ecommerce.fn_detalle_vigente_id(),
                       'ocultos',   (SELECT count(*) FROM ecommerce.detalle_producto_bloques b
                                      WHERE b.detalle_id = d.id AND NOT b.visible),
                       'cintas',    (SELECT count(*) FROM ecommerce.detalle_producto_cintas c
                                      WHERE c.detalle_id = d.id AND c.deleted_at IS NULL),
                       'updated_at', to_char(d.updated_at, 'YYYY-MM-DD HH24:MI'),
                       'updated_by', d.updated_by)
                   ORDER BY d.principal DESC, d.desde NULLS FIRST, d.id)
              FROM ecommerce.detalle_producto d), '[]'::jsonb));
$$;

-- ============================================================================
-- LOS DISEÑOS
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_detalles_crear(
    p_nombre text,
    p_copiar_de bigint DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_nombre text;
    v_de     bigint;
    v_id     bigint;
    v_cintas integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_nombre := ecommerce.fn_validar_texto(p_nombre, 'El nombre del diseño', 60, true);

    IF EXISTS (SELECT 1 FROM ecommerce.detalle_producto
                WHERE lower(btrim(nombre)) = lower(v_nombre)) THEN
        RAISE EXCEPTION 'Ya hay un diseño que se llama «%»', v_nombre USING ERRCODE = 'P0015';
    END IF;

    -- NACE COPIANDO a otro, el predeterminado mientras no se diga: uno en
    -- blanco saldría sin cintas y con los seis bloques sin tocar, y lo
    -- primero que habría que hacer es escribirlo todo otra vez
    v_de := COALESCE(p_copiar_de, (SELECT id FROM ecommerce.detalle_producto WHERE principal));

    IF NOT EXISTS (SELECT 1 FROM ecommerce.detalle_producto WHERE id = v_de) THEN
        RAISE EXCEPTION 'El diseño del que se quiere copiar no existe' USING ERRCODE = 'P0013';
    END IF;

    INSERT INTO ecommerce.detalle_producto (nombre, activo, principal)
    VALUES (v_nombre, true, false)
    RETURNING id INTO v_id;

    -- Los seis bloques con su pinta
    INSERT INTO ecommerce.detalle_producto_bloques
           (detalle_id, tipo, orden, visible, color, color_secundario, tamano, mayusculas,
            tachado_visible, redondeo, disposicion,
            principal_texto, principal_borde, principal_hover_fondo, principal_hover_texto,
            principal_hover_borde, secundario_fondo, secundario_borde, secundario_hover_fondo,
            secundario_hover_texto, secundario_hover_borde)
    SELECT v_id, b.tipo, b.orden, b.visible, b.color, b.color_secundario, b.tamano, b.mayusculas,
           b.tachado_visible, b.redondeo, b.disposicion,
           b.principal_texto, b.principal_borde, b.principal_hover_fondo, b.principal_hover_texto,
           b.principal_hover_borde, b.secundario_fondo, b.secundario_borde, b.secundario_hover_fondo,
           b.secundario_hover_texto, b.secundario_hover_borde
      FROM ecommerce.detalle_producto_bloques b WHERE b.detalle_id = v_de;

    -- Y las cintas vivas
    INSERT INTO ecommerce.detalle_producto_cintas
           (detalle_id, orden, visible, movimiento, velocidad, fondo, borde_color,
            borde_grosor, relleno, fuente, filas)
    SELECT v_id, c.orden, c.visible, c.movimiento, c.velocidad, c.fondo, c.borde_color,
           c.borde_grosor, c.relleno, c.fuente, c.filas
      FROM ecommerce.detalle_producto_cintas c
     WHERE c.detalle_id = v_de AND c.deleted_at IS NULL;
    GET DIAGNOSTICS v_cintas = ROW_COUNT;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» creado, copiando el de «%s»%s. Ponle sus fechas',
                          v_nombre,
                          (SELECT nombre FROM ecommerce.detalle_producto WHERE id = v_de),
                          CASE WHEN v_cintas > 0 THEN format(' con sus %s cintas', v_cintas) ELSE '' END),
        'id', v_id,
        'data', (ecommerce.fn_detalle_obtener(v_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalles_guardar(
    p_id bigint, p_datos jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_nombre    text;
    v_desde     timestamptz;
    v_hasta     timestamptz;
    v_activo    boolean;
    v_principal boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT principal INTO v_principal FROM ecommerce.detalle_producto WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese diseño no existe' USING ERRCODE = 'P0013';
    END IF;

    v_nombre := ecommerce.fn_validar_texto(p_datos ->> 'nombre', 'El nombre del diseño', 60, true);
    v_desde  := nullif(btrim(COALESCE(p_datos ->> 'desde', '')), '')::timestamptz;
    v_hasta  := nullif(btrim(COALESCE(p_datos ->> 'hasta', '')), '')::timestamptz;
    v_activo := COALESCE((p_datos ->> 'activo')::boolean, true);

    IF EXISTS (SELECT 1 FROM ecommerce.detalle_producto
                WHERE lower(btrim(nombre)) = lower(v_nombre) AND id <> p_id) THEN
        RAISE EXCEPTION 'Ya hay otro diseño que se llama «%»', v_nombre USING ERRCODE = 'P0015';
    END IF;

    IF v_desde IS NOT NULL AND v_hasta IS NOT NULL AND v_hasta < v_desde THEN
        RAISE EXCEPTION 'Las fechas van al revés: «hasta» es anterior a «desde»' USING ERRCODE = 'P0015';
    END IF;

    -- EL PREDETERMINADO NI SE APAGA NI LLEVA FECHAS: es el que se ve cuando
    -- no hay ninguna campaña, así que sin él la ficha se quedaría sin diseño
    IF v_principal AND NOT v_activo THEN
        RAISE EXCEPTION 'El predeterminado no se puede apagar: nombra predeterminado a otro primero'
            USING ERRCODE = 'P0016';
    END IF;
    IF v_principal AND (v_desde IS NOT NULL OR v_hasta IS NOT NULL) THEN
        RAISE EXCEPTION 'El predeterminado no lleva fechas: vale siempre, y por eso es el de reserva'
            USING ERRCODE = 'P0016';
    END IF;

    UPDATE ecommerce.detalle_producto
       SET nombre = v_nombre, desde = v_desde, hasta = v_hasta, activo = v_activo
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true, 'message', format('«%s» guardado', v_nombre),
                              'data', (ecommerce.fn_detalle_obtener(p_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalles_activar(
    p_id bigint, p_activo boolean DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_fila   record;
    v_activo boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT * INTO v_fila FROM ecommerce.detalle_producto WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese diseño no existe' USING ERRCODE = 'P0013';
    END IF;

    v_activo := COALESCE(p_activo, NOT v_fila.activo);

    IF v_fila.principal AND NOT v_activo THEN
        RAISE EXCEPTION 'El predeterminado no se puede apagar: nombra predeterminado a otro primero'
            USING ERRCODE = 'P0016';
    END IF;

    UPDATE ecommerce.detalle_producto SET activo = v_activo WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» %s', v_fila.nombre,
                          CASE WHEN v_activo THEN 'encendido' ELSE 'apagado' END),
        'data', (ecommerce.fn_detalle_obtener(p_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalles_principal(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_nombre text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT nombre INTO v_nombre FROM ecommerce.detalle_producto WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese diseño no existe' USING ERRCODE = 'P0013';
    END IF;

    UPDATE ecommerce.detalle_producto SET principal = false WHERE principal AND id <> p_id;
    UPDATE ecommerce.detalle_producto
       SET principal = true, activo = true, desde = NULL, hasta = NULL
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» es el predeterminado', v_nombre),
        'data', (ecommerce.fn_detalle_obtener(p_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalles_eliminar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_fila   record;
    v_cintas integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT * INTO v_fila FROM ecommerce.detalle_producto WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese diseño no existe' USING ERRCODE = 'P0013';
    END IF;

    IF v_fila.principal THEN
        RAISE EXCEPTION 'El predeterminado no se borra: nombra predeterminado a otro primero'
            USING ERRCODE = 'P0016';
    END IF;

    -- NO HAY PAPELERA PARA UN DISEÑO ENTERO, igual que en el encabezado y en
    -- el pie: lo que se pierde es un puñado de colores y una copia de las
    -- cintas. La papelera SÍ existe para las cintas de una en una, que es
    -- donde se borra por error.
    DELETE FROM ecommerce.detalle_producto_cintas WHERE detalle_id = p_id;
    GET DIAGNOSTICS v_cintas = ROW_COUNT;
    DELETE FROM ecommerce.detalle_producto_bloques WHERE detalle_id = p_id;
    DELETE FROM ecommerce.detalle_producto WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» borrado%s', v_fila.nombre,
                          CASE WHEN v_cintas > 0 THEN format(', con sus %s cintas', v_cintas) ELSE '' END),
        'data', (ecommerce.fn_detalle_obtener(NULL) -> 'data'));
END;
$$;

-- ============================================================================
-- LOS BLOQUES
-- ============================================================================
-- No se crean ni se borran: son siempre los mismos seis. Lo que se guarda es
-- su pinta, si se ven y en qué orden van.

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_bloques_guardar(
    p_id bigint, p_datos jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_detalle bigint;
    v_tipo    text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_bloques',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT detalle_id, tipo INTO v_detalle, v_tipo
      FROM ecommerce.detalle_producto_bloques WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese bloque no existe' USING ERRCODE = 'P0013';
    END IF;

    -- LOS TOPES SON LOS DE CADA CAMPO, y van aquí y no en la pantalla: un
    -- nombre de producto a 80 px rompe la ficha en el celular
    UPDATE ecommerce.detalle_producto_bloques
       SET visible          = COALESCE((p_datos ->> 'visible')::boolean, visible),
           color            = ecommerce.fn_validar_color(p_datos ->> 'color', 'El color'),
           color_secundario = ecommerce.fn_validar_color(p_datos ->> 'color_secundario', 'El color secundario'),
           tamano           = ecommerce.fn_validar_entero(p_datos ->> 'tamano', 'El tamaño', 10, 60),
           mayusculas       = CASE WHEN p_datos ? 'mayusculas'
                                   THEN (p_datos -> 'mayusculas') = 'true'::jsonb END,
           tachado_visible  = CASE WHEN p_datos ? 'tachado_visible'
                                   THEN (p_datos -> 'tachado_visible') = 'true'::jsonb END,
           redondeo         = ecommerce.fn_validar_entero(p_datos ->> 'redondeo', 'El redondeo', 0, 24),
           disposicion      = ecommerce.fn_validar_opcion(p_datos ->> 'disposicion',
                                  ARRAY['lado', 'debajo'], 'La posición de los botones'),
           principal_texto        = ecommerce.fn_validar_color(p_datos ->> 'principal_texto', 'El texto del botón'),
           principal_borde        = ecommerce.fn_validar_color(p_datos ->> 'principal_borde', 'El borde del botón'),
           principal_hover_fondo  = ecommerce.fn_validar_color(p_datos ->> 'principal_hover_fondo', 'El fondo al pasar'),
           principal_hover_texto  = ecommerce.fn_validar_color(p_datos ->> 'principal_hover_texto', 'El texto al pasar'),
           principal_hover_borde  = ecommerce.fn_validar_color(p_datos ->> 'principal_hover_borde', 'El borde al pasar'),
           secundario_fondo       = ecommerce.fn_validar_color(p_datos ->> 'secundario_fondo', 'El fondo del segundo botón'),
           secundario_borde       = ecommerce.fn_validar_color(p_datos ->> 'secundario_borde', 'El borde del segundo botón'),
           secundario_hover_fondo = ecommerce.fn_validar_color(p_datos ->> 'secundario_hover_fondo', 'El fondo del segundo al pasar'),
           secundario_hover_texto = ecommerce.fn_validar_color(p_datos ->> 'secundario_hover_texto', 'El texto del segundo al pasar'),
           secundario_hover_borde = ecommerce.fn_validar_color(p_datos ->> 'secundario_hover_borde', 'El borde del segundo al pasar')
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true, 'message', 'Bloque guardado',
                              'data', (ecommerce.fn_detalle_obtener(v_detalle) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_bloques_activar(
    p_id bigint, p_visible boolean DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_detalle bigint;
    v_tipo    text;
    v_actual  boolean;
    v_visible boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_bloques',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT detalle_id, tipo, visible INTO v_detalle, v_tipo, v_actual
      FROM ecommerce.detalle_producto_bloques WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese bloque no existe' USING ERRCODE = 'P0013';
    END IF;

    v_visible := COALESCE(p_visible, NOT v_actual);

    -- EL PRECIO Y LOS BOTONES NO SE ESCONDEN: una ficha sin precio o sin
    -- manera de comprar no es una ficha, y esconderlos se parece demasiado a
    -- un error de la pantalla como para dejarlo pasar sin decir nada
    IF NOT v_visible AND v_tipo IN ('precio', 'botones') THEN
        RAISE EXCEPTION 'El precio y los botones de compra no se pueden esconder' USING ERRCODE = 'P0016';
    END IF;

    UPDATE ecommerce.detalle_producto_bloques SET visible = v_visible WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_visible THEN 'El bloque se muestra' ELSE 'El bloque se oculta' END,
        'data', (ecommerce.fn_detalle_obtener(v_detalle) -> 'data'));
END;
$$;

-- ============================================================================
-- EL ORDEN (bloques y cintas)
-- ============================================================================
CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_ordenar(
    p_que text, p_ids jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_n       integer;
    v_detalle bigint;
BEGIN
    IF p_que NOT IN ('bloques', 'cintas') THEN
        RAISE EXCEPTION 'Sólo se pueden ordenar bloques o cintas' USING ERRCODE = 'P0015';
    END IF;
    IF jsonb_typeof(p_ids) <> 'array' THEN
        RAISE EXCEPTION 'Se esperaba la lista en el orden nuevo' USING ERRCODE = 'P0015';
    END IF;

    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_' || p_que,
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_que = 'bloques' THEN
        SELECT detalle_id INTO v_detalle FROM ecommerce.detalle_producto_bloques
         WHERE id = (p_ids ->> 0)::bigint;

        UPDATE ecommerce.detalle_producto_bloques b SET orden = t.posicion
          FROM (SELECT valor::bigint AS id, ordinalidad::integer AS posicion
                  FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS x(valor, ordinalidad)) t
         WHERE b.id = t.id;
    ELSE
        SELECT detalle_id INTO v_detalle FROM ecommerce.detalle_producto_cintas
         WHERE id = (p_ids ->> 0)::bigint;

        UPDATE ecommerce.detalle_producto_cintas c SET orden = t.posicion
          FROM (SELECT valor::bigint AS id, ordinalidad::integer AS posicion
                  FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS x(valor, ordinalidad)) t
         WHERE c.id = t.id AND c.deleted_at IS NULL;
    END IF;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('success', true,
        'message', CASE v_n WHEN 1 THEN 'Movido' ELSE format('%s reordenados', v_n) END,
        'data', (ecommerce.fn_detalle_obtener(v_detalle) -> 'data'));
END;
$$;

-- ============================================================================
-- LAS CINTAS
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cintas_guardar(
    p_id bigint, p_datos jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_id      bigint := p_id;
    v_detalle bigint;
    v_filas   jsonb;
    v_n       integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_cintas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_id IS NULL THEN
        v_detalle := ecommerce.fn_detalle_cual((p_datos ->> 'detalle_id')::bigint);
        IF NOT EXISTS (SELECT 1 FROM ecommerce.detalle_producto WHERE id = v_detalle) THEN
            RAISE EXCEPTION 'Ese diseño no existe' USING ERRCODE = 'P0013';
        END IF;

        -- DIEZ POR DISEÑO, como en la oficina: son franjas dentro de la
        -- columna de compra, y a partir de ahí tapan el producto
        SELECT count(*) INTO v_n FROM ecommerce.detalle_producto_cintas
         WHERE detalle_id = v_detalle AND deleted_at IS NULL;
        IF v_n >= 10 THEN
            RAISE EXCEPTION 'El diseño ya tiene diez cintas, que es el tope' USING ERRCODE = 'P0015';
        END IF;
    ELSE
        SELECT detalle_id INTO v_detalle FROM ecommerce.detalle_producto_cintas
         WHERE id = p_id AND deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Esa cinta no existe' USING ERRCODE = 'P0013';
        END IF;
    END IF;

    -- Las filas sólo se tocan si vienen: guardar el color de fondo no puede
    -- llevarse por delante lo que está escrito dentro
    v_filas := CASE WHEN p_datos ? 'filas'
                    THEN ecommerce.fn_detalle_cinta_validar_filas(p_datos -> 'filas') END;

    IF p_id IS NULL THEN
        INSERT INTO ecommerce.detalle_producto_cintas
               (detalle_id, orden, visible, movimiento, velocidad, fondo, borde_color,
                borde_grosor, relleno, fuente, filas)
        VALUES (v_detalle,
                (SELECT COALESCE(max(orden), 0) + 1 FROM ecommerce.detalle_producto_cintas
                  WHERE detalle_id = v_detalle AND deleted_at IS NULL),
                COALESCE((p_datos ->> 'visible')::boolean, true),
                COALESCE((p_datos ->> 'movimiento')::boolean, false),
                ecommerce.fn_validar_entero(p_datos ->> 'velocidad', 'La velocidad', 20, 200),
                ecommerce.fn_validar_color(p_datos ->> 'fondo', 'El fondo de la cinta'),
                ecommerce.fn_validar_color(p_datos ->> 'borde_color', 'El color del borde'),
                ecommerce.fn_validar_entero(p_datos ->> 'borde_grosor', 'El grosor del borde', 0, 8),
                ecommerce.fn_validar_entero(p_datos ->> 'relleno', 'El espacio de la cinta', 0, 40),
                ecommerce.fn_validar_opcion(p_datos ->> 'fuente',
                    ARRAY['titulos', 'texto', 'deportiva', 'impacto',
                          'manuscrita', 'elegante', 'gruesa'], 'La letra de la cinta'),
                COALESCE(v_filas, '[[]]'::jsonb))
        RETURNING id INTO v_id;
    ELSE
        UPDATE ecommerce.detalle_producto_cintas
           SET visible      = COALESCE((p_datos ->> 'visible')::boolean, visible),
               movimiento   = COALESCE((p_datos ->> 'movimiento')::boolean, movimiento),
               velocidad    = ecommerce.fn_validar_entero(p_datos ->> 'velocidad', 'La velocidad', 20, 200),
               fondo        = ecommerce.fn_validar_color(p_datos ->> 'fondo', 'El fondo de la cinta'),
               borde_color  = ecommerce.fn_validar_color(p_datos ->> 'borde_color', 'El color del borde'),
               borde_grosor = ecommerce.fn_validar_entero(p_datos ->> 'borde_grosor', 'El grosor del borde', 0, 8),
               relleno      = ecommerce.fn_validar_entero(p_datos ->> 'relleno', 'El espacio de la cinta', 0, 40),
               fuente       = ecommerce.fn_validar_opcion(p_datos ->> 'fuente',
                                  ARRAY['titulos', 'texto', 'deportiva', 'impacto',
                                        'manuscrita', 'elegante', 'gruesa'], 'La letra de la cinta'),
               filas        = COALESCE(v_filas, filas)
         WHERE id = v_id;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN p_id IS NULL THEN 'Cinta creada' ELSE 'Cinta guardada' END,
        'id', v_id,
        'data', (ecommerce.fn_detalle_obtener(v_detalle) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cintas_eliminar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_detalle bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_cintas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT detalle_id INTO v_detalle FROM ecommerce.detalle_producto_cintas
     WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Esa cinta no existe' USING ERRCODE = 'P0013';
    END IF;

    UPDATE ecommerce.detalle_producto_cintas
       SET deleted_at = CURRENT_TIMESTAMP, deleted_by = p_usuario_login WHERE id = p_id;

    RETURN jsonb_build_object('success', true, 'message', 'La cinta va a la papelera',
                              'data', (ecommerce.fn_detalle_obtener(v_detalle) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cintas_papelera(p_detalle_id bigint DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT jsonb_build_object('success', true, 'message', 'Papelera de cintas',
        'data', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', c.id,
                       -- Lo primero que se lee de la cinta, para reconocerla:
                       -- un id no le dice nada a nadie
                       'texto', COALESCE((
                           SELECT string_agg(t ->> 'texto', ' ')
                             FROM jsonb_array_elements(c.filas) f,
                                  jsonb_array_elements(f) p,
                                  jsonb_array_elements(COALESCE(p -> 'trozos', '[]'::jsonb)) t), 'Cinta'),
                       'deleted_at', to_char(c.deleted_at, 'YYYY-MM-DD HH24:MI:SS'),
                       'deleted_by', c.deleted_by)
                   ORDER BY c.deleted_at DESC)
              FROM ecommerce.detalle_producto_cintas c
             WHERE c.deleted_at IS NOT NULL
               AND c.detalle_id = ecommerce.fn_detalle_cual(p_detalle_id)), '[]'::jsonb));
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cintas_restaurar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_detalle bigint;
    v_n       integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_cintas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT detalle_id INTO v_detalle FROM ecommerce.detalle_producto_cintas
     WHERE id = p_id AND deleted_at IS NOT NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Esa cinta no está en la papelera' USING ERRCODE = 'P0019';
    END IF;

    SELECT count(*) INTO v_n FROM ecommerce.detalle_producto_cintas
     WHERE detalle_id = v_detalle AND deleted_at IS NULL;
    IF v_n >= 10 THEN
        RAISE EXCEPTION 'El diseño ya tiene diez cintas: quite una antes de restaurar ésta'
              USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.detalle_producto_cintas
       SET deleted_at = NULL, deleted_by = NULL WHERE id = p_id;

    RETURN jsonb_build_object('success', true, 'message', 'Cinta restaurada',
                              'data', (ecommerce.fn_detalle_obtener(v_detalle) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_cintas_vaciar(
    p_detalle_id bigint DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_detalle bigint := ecommerce.fn_detalle_cual(p_detalle_id);
    v_n       integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.detalle_producto_cintas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    DELETE FROM ecommerce.detalle_producto_cintas
     WHERE deleted_at IS NOT NULL AND detalle_id = v_detalle;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('success', true,
        'message', format('Papelera vaciada: %s cinta(s)', v_n),
        'data', jsonb_build_object('cintas', v_n));
END;
$$;

-- ============================================================================
-- LO QUE VE LA TIENDA
-- ============================================================================
-- El diseño que toque hoy: los bloques VISIBLES en su orden y las cintas
-- visibles con sus filas. Lo que no se ve no viaja.
CREATE OR REPLACE FUNCTION ecommerce.fn_detalle_publico()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    WITH cual AS (SELECT ecommerce.fn_detalle_vigente_id() AS id)
    SELECT jsonb_build_object(
        'bloques', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'tipo',  b.tipo,
                       -- SÓLO LO QUE SE ELIGIÓ: las claves en nulo se caen y
                       -- la tienda usa las suyas, así que lo que nadie tocó
                       -- sigue al diseño de la tienda
                       'estilo', jsonb_strip_nulls(jsonb_build_object(
                           'color',            b.color,
                           'color_secundario', b.color_secundario,
                           'tamano',           b.tamano,
                           'mayusculas',       CASE WHEN b.mayusculas THEN true END,
                           'tachado_visible',  b.tachado_visible,
                           'redondeo',         b.redondeo,
                           'disposicion',      b.disposicion,
                           'principal_texto',        b.principal_texto,
                           'principal_borde',        b.principal_borde,
                           'principal_hover_fondo',  b.principal_hover_fondo,
                           'principal_hover_texto',  b.principal_hover_texto,
                           'principal_hover_borde',  b.principal_hover_borde,
                           'secundario_fondo',       b.secundario_fondo,
                           'secundario_borde',       b.secundario_borde,
                           'secundario_hover_fondo', b.secundario_hover_fondo,
                           'secundario_hover_texto', b.secundario_hover_texto,
                           'secundario_hover_borde', b.secundario_hover_borde)))
                   ORDER BY b.orden, b.id)
              FROM ecommerce.detalle_producto_bloques b, cual
             WHERE b.detalle_id = cual.id AND b.visible), '[]'::jsonb),
        'cintas', COALESCE((
            SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                       'movimiento',   c.movimiento,
                       'velocidad',    c.velocidad,
                       'fondo',        c.fondo,
                       'borde_color',  c.borde_color,
                       'borde_grosor', c.borde_grosor,
                       'relleno',      c.relleno,
                       'fuente',       c.fuente,
                       'filas',        c.filas))
                   ORDER BY c.orden, c.id)
              FROM ecommerce.detalle_producto_cintas c, cual
             WHERE c.detalle_id = cual.id AND c.visible AND c.deleted_at IS NULL
               -- Una cinta sin nada escrito no se pinta: sería una franja de
               -- color sin motivo
               AND EXISTS (SELECT 1 FROM jsonb_array_elements(c.filas) f
                            WHERE jsonb_array_length(f) > 0)), '[]'::jsonb));
$$;

-- ============================================================================
-- JUBILAR `ecommerce.franjas_detalle`
-- ============================================================================
-- Primero lo que la nombraba, después ella.
--
-- `fn_resumen` NO hace falta tocarla: mira la tabla con `to_regclass` y la
-- consulta con EXECUTE, justo para esto. Cuando la tabla deje de estar, su
-- bloque se salta solo. (La tarjeta de la ficha se le añade en el fichero
-- 2026-11-29_ecommerce_resumen_detalle.sql.)
--
-- `fn_pagina_web_proximo_cambio` SÍ la nombraba, y SE BORRA en vez de
-- arreglarla. No es una decisión a la ligera:
--
--   · no la llama NADIE —ni PHP, ni otra función—, y
--   · YA ESTABA ROTA: nombra `ecommerce.galeria_imagen` y
--     `ecommerce.inicio_seccion`, que se borraron en migraciones anteriores,
--     así que cualquiera que la llamara se llevaba un 42P01 desde entonces.
--
-- Arreglarla habría sido inventarle un cuerpo nuevo —decidir qué fechas
-- cuentan hoy— sin que nadie lo haya pedido ni nada que lo pruebe. Si algún
-- día hace falta «cuándo cambia sola la página web», se escribe entonces,
-- mirando lo que haya entonces.

DROP FUNCTION IF EXISTS ecommerce.fn_pagina_web_proximo_cambio();

-- Sus once funciones, POR NOMBRE y no una a una con su firma: escribir doce
-- `DROP FUNCTION` con sus parámetros es copiar doce firmas que ya no se van a
-- volver a leer, y basta con que una no case para dejar la función viva.
DO $$
DECLARE
    v_f record;
BEGIN
    FOR v_f IN
        SELECT p.oid::regprocedure::text AS firma
          FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'ecommerce' AND p.proname LIKE 'fn_franja%'
    LOOP
        EXECUTE 'DROP FUNCTION IF EXISTS ' || v_f.firma;
        RAISE NOTICE 'Borrada %', v_f.firma;
    END LOOP;
END
$$;

DROP TABLE IF EXISTS ecommerce.franjas_detalle;

-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_id    bigint;
    v_pub   jsonb;
    v_n     integer;
BEGIN
    v_id := ecommerce.fn_detalle_vigente_id();
    IF v_id IS NULL THEN
        v_falta := array_append(v_falta, 'no hay diseño vigente');
    END IF;

    -- Lo que lee la pantalla
    IF (ecommerce.fn_detalle_obtener(NULL) -> 'data' -> 'bloques') IS NULL THEN
        v_falta := array_append(v_falta, 'el diseño no trae sus bloques');
    END IF;
    SELECT count(*) INTO v_n
      FROM jsonb_array_elements(ecommerce.fn_detalle_obtener(NULL) -> 'data' -> 'bloques');
    IF v_n <> 6 THEN
        v_falta := array_append(v_falta, format('la pantalla recibe %s bloques y deberían ser 6', v_n));
    END IF;

    -- Lo que lee la tienda
    v_pub := ecommerce.fn_detalle_publico();
    IF jsonb_typeof(v_pub -> 'bloques') <> 'array' THEN
        v_falta := array_append(v_falta, 'la tienda no recibe los bloques');
    END IF;
    IF jsonb_typeof(v_pub -> 'cintas') <> 'array' THEN
        v_falta := array_append(v_falta, 'la tienda no recibe las cintas');
    END IF;
    -- Las dos franjas que se trajeron tienen que llegar como cintas
    SELECT count(*) INTO v_n FROM jsonb_array_elements(v_pub -> 'cintas');
    IF v_n < 1 THEN
        v_falta := array_append(v_falta, 'las cintas traídas de las franjas no llegan a la tienda');
    END IF;

    -- EL VALIDADOR DE LAS FILAS, puesto a prueba de verdad
    BEGIN
        PERFORM ecommerce.fn_detalle_cinta_validar_filas('[[],[],[]]'::jsonb);
        v_falta := array_append(v_falta, 'aceptó una cinta de tres filas');
    EXCEPTION WHEN sqlstate 'P0015' THEN NULL;
    END;
    BEGIN
        PERFORM ecommerce.fn_detalle_cinta_validar_filas(
            '[[{"tipo":"video","url":"x"}]]'::jsonb);
        v_falta := array_append(v_falta, 'aceptó una pieza de un tipo que no existe');
    EXCEPTION WHEN sqlstate 'P0015' THEN NULL;
    END;
    BEGIN
        PERFORM ecommerce.fn_detalle_cinta_validar_filas(
            '[[{"tipo":"iconos","iconos":[{"icono":"MAL ICONO"}]}]]'::jsonb);
        v_falta := array_append(v_falta, 'aceptó un icono con mayúsculas y espacios');
    EXCEPTION WHEN sqlstate 'P0015' THEN NULL;
    END;
    -- Y que lo bueno pase, con sus valores por defecto puestos
    IF (ecommerce.fn_detalle_cinta_validar_filas(
            '[[{"tipo":"frase","trozos":[{"texto":"Hola","negrita":true}]}]]'::jsonb)
        -> 0 -> 0 ->> 'tamano') <> '18' THEN
        v_falta := array_append(v_falta, 'el tamaño por defecto de una frase no es 18');
    END IF;

    -- El precio y los botones no se esconden
    BEGIN
        PERFORM ecommerce.fn_detalle_bloques_activar(
            (SELECT id FROM ecommerce.detalle_producto_bloques
              WHERE detalle_id = v_id AND tipo = 'precio'), false);
        v_falta := array_append(v_falta, 'dejó esconder el precio');
    EXCEPTION WHEN sqlstate 'P0016' THEN NULL;
    END;

    -- Y la tabla vieja ya no está
    IF to_regclass('ecommerce.franjas_detalle') IS NOT NULL THEN
        v_falta := array_append(v_falta, 'franjas_detalle sigue existiendo');
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'ecommerce' AND p.proname LIKE 'fn_franja%') THEN
        v_falta := array_append(v_falta, 'quedan funciones fn_franja_*');
    END IF;
    -- Y NADIE LA NOMBRA YA, salvo `fn_resumen`, que la mira con `to_regclass`
    -- y la consulta con EXECUTE: su bloque se salta solo ahora que la tabla no
    -- está, y el fichero del resumen le quita la mención del todo
    IF EXISTS (SELECT 1 FROM pg_proc
                WHERE prosrc LIKE '%franjas_detalle%' AND proname <> 'fn_resumen') THEN
        v_falta := array_append(v_falta,
            'alguna función sigue nombrando franjas_detalle: ' ||
            (SELECT string_agg(proname, ', ') FROM pg_proc
              WHERE prosrc LIKE '%franjas_detalle%' AND proname <> 'fn_resumen'));
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: el diseño de la ficha se lee, la tienda lo recibe y las franjas se jubilaron';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
