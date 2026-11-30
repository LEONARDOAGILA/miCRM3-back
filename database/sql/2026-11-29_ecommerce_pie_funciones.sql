-- ============================================================================
-- LAS FUNCIONES DEL PIE NUEVO
-- ============================================================================
-- Va DESPUÉS de 2026-11-29_ecommerce_pie_varios_y_elementos.sql, que es el que
-- crea las columnas y las tablas que esto usa.
--
-- Son las mismas de siempre reescritas para lo nuevo, más las del nivel de
-- arriba (varios pies) y las de los elementos. Las del encabezado son el
-- molde: donde aquí se lee `fn_pie_cual`, `fn_pie_vigente_id`,
-- `fn_pies_crear`… la de al lado se llama igual con «encabezado», hace lo
-- mismo y está probada desde el 01/11/2026.
--
-- ----------------------------------------------------------------------------
-- CUATRO DECISIONES QUE NO SE VEN EN EL CÓDIGO:
--
-- 1. UN ELEMENTO SE GUARDA CON `p_datos jsonb`, no con veinte parámetros. Hay
--    cuatro tipos y cada uno usa un puñado distinto de campos; con parámetros
--    sueltos, añadir un tipo mañana obliga a cambiar la firma, y con ella el
--    controlador y la pantalla. Es lo que ya hace `fn_encabezados_guardar`.
--
-- 2. LA DIRECCIÓN DE UN ENLACE PASA A SER OPCIONAL. Antes era obligatoria
--    («en el pie no hay desplegables»), y eso era verdad hasta hoy: ahora un
--    enlace puede tener sub-enlaces y se construye de arriba abajo, igual que
--    en el encabezado. Un elemento sin dirección y sin hijos no se pinta en la
--    tienda, y la pantalla lo dice en su fila.
--
-- 3. LOS COLORES Y LA LETRA VIVEN EN `config`, no en columnas. Así
--    `fn_pies_crear` los copia de un pie a otro gratis —igual que el
--    encabezado copia los suyos— y añadir un color mañana no es una migración.
--
-- 4. LAS REDES DE LA CAJA DE MARCA SE QUEDAN DONDE ESTÁN (`config -> redes`).
--    La tienda las pinta en un sitio propio, con su título, y eso ya funciona.
--    Las franjas de iconos nuevas son para lo otro: los logos de bancos y
--    tarjetas, que hasta hoy estaban escritos en el código de la tienda.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_pie_funciones.sql
-- ============================================================================

BEGIN;

-- ============================================================================
-- LAS VIEJAS QUE CAMBIAN DE FIRMA
-- ============================================================================
-- PostgreSQL admite dos funciones con el mismo nombre y distintos parámetros,
-- así que sin estos DROP quedarían las dos vivas: la nueva y una vieja que
-- nombra `pie_enlaces`, que ya no existe. El día que alguien la llame, 42P01.
DROP FUNCTION IF EXISTS ecommerce.fn_pie_obtener();
DROP FUNCTION IF EXISTS ecommerce.fn_pie_modificar(jsonb, bigint, varchar, varchar, inet, text, uuid);
DROP FUNCTION IF EXISTS ecommerce.fn_pie_papelera_listar();
DROP FUNCTION IF EXISTS ecommerce.fn_pie_papelera_vaciar(bigint, varchar, varchar, inet, text, uuid);
DROP FUNCTION IF EXISTS ecommerce.fn_pie_ordenar(text, jsonb, bigint, varchar, varchar, inet, text, uuid);
DROP FUNCTION IF EXISTS ecommerce.fn_pie_restaurar(text, bigint, bigint, varchar, varchar, inet, text, uuid);
DROP FUNCTION IF EXISTS ecommerce.fn_pie_columnas_guardar(bigint, varchar, boolean, varchar, varchar, boolean, bigint, varchar, varchar, inet, text, uuid, text);
-- Y las de los enlaces, que ahora son elementos
DROP FUNCTION IF EXISTS ecommerce.fn_pie_enlaces_guardar(bigint, bigint, varchar, varchar, varchar, boolean, boolean, bigint, varchar, varchar, inet, text, uuid);
DROP FUNCTION IF EXISTS ecommerce.fn_pie_enlaces_eliminar(bigint, bigint, varchar, varchar, inet, text, uuid);

-- ============================================================================
-- CUÁL ES EL PIE
-- ============================================================================

-- El que se está editando: el que digan, el predeterminado, o el primero que
-- haya. Es `fn_encabezado_cual` con otro nombre.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_cual(p_id bigint DEFAULT NULL)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    SELECT COALESCE(p_id,
                    (SELECT p.id FROM ecommerce.pie p WHERE p.principal),
                    (SELECT min(p.id) FROM ecommerce.pie p));
$$;

-- El que la tienda está pintando AHORA. La regla, escrita una sola vez:
--
--   grupo 0  los que tienen fechas y están en ellas: una campaña
--   grupo 1  los que no tienen ninguna: valen siempre
--
-- Dentro del 0 gana el que empezó más tarde (una campaña corta metida dentro
-- de una larga es la que se quiso para esos días); dentro del 1, el
-- predeterminado. Y si no queda ninguno, el predeterminado igual: la tienda
-- tiene que pintar un pie siempre.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_vigente_id()
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    SELECT COALESCE(
        (SELECT p.id
           FROM ecommerce.pie p
          WHERE p.activo AND ecommerce.fn_vigente(p.desde, p.hasta)
          ORDER BY CASE WHEN p.desde IS NOT NULL OR p.hasta IS NOT NULL THEN 0 ELSE 1 END,
                   p.desde DESC NULLS LAST,
                   p.principal DESC,
                   p.id DESC
          LIMIT 1),
        (SELECT p.id FROM ecommerce.pie p WHERE p.principal),
        (SELECT min(p.id) FROM ecommerce.pie p));
$$;

-- ============================================================================
-- LA CONFIGURACIÓN: REDES, DERECHOS, COLORES Y LETRA
-- ============================================================================
-- Devuelve SÓLO las claves que recibe, y por eso `fn_pie_modificar` puede
-- hacer `config || …`: la pantalla guarda las redes sin tocar los colores de
-- la otra pestaña, y al revés.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_validar_config(p_config jsonb)
RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    v_salida jsonb := '{}'::jsonb;
    v_barra  jsonb;
    v_redes  jsonb;
    v_lista  jsonb := '[]'::jsonb;
    v_red    jsonb;
    v_activo boolean;
    v_icono  text;
    v_nombre text;
    v_enlace text;
    v_estilo jsonb;
    v_col    jsonb;
    v_clave  text;
    v_fuente text;
BEGIN
    IF p_config IS NULL OR jsonb_typeof(p_config) <> 'object' THEN
        RAISE EXCEPTION 'La configuración del pie no tiene la forma esperada' USING ERRCODE = 'P0015';
    END IF;

    -- ---------- El título de la sección de redes ----------
    IF p_config ? 'titulo_redes' THEN
        v_salida := v_salida || jsonb_build_object('titulo_redes',
            ecommerce.fn_validar_texto(p_config ->> 'titulo_redes', 'El título de las redes', 60, false));
    END IF;

    IF p_config ? 'titulo_redes_estilo' THEN
        v_estilo := COALESCE(p_config -> 'titulo_redes_estilo', '{}'::jsonb);
        IF jsonb_typeof(v_estilo) <> 'object' THEN
            RAISE EXCEPTION 'El estilo del título no tiene la forma esperada' USING ERRCODE = 'P0015';
        END IF;

        v_salida := v_salida || jsonb_build_object('titulo_redes_estilo', jsonb_build_object(
            'tamano', ecommerce.fn_validar_entero(v_estilo ->> 'tamano', 'El tamaño del título', 10, 60),
            'color',  ecommerce.fn_validar_color(v_estilo ->> 'color', 'El color del título'),
            'fuente', ecommerce.fn_validar_opcion(v_estilo ->> 'fuente',
                          ARRAY['titulos', 'texto', 'deportiva',
                                'impacto', 'manuscrita', 'elegante', 'gruesa'], 'La letra del título')));
    END IF;

    -- ---------- La descripción de la caja de marca ----------
    IF p_config ? 'descripcion' THEN
        v_salida := v_salida || jsonb_build_object('descripcion',
            ecommerce.fn_validar_texto(p_config ->> 'descripcion', 'La descripción de la marca', 500, false));
    END IF;

    -- ---------- Las redes ----------
    IF p_config ? 'redes' THEN
        v_redes := COALESCE(p_config -> 'redes', '[]'::jsonb);
        IF jsonb_typeof(v_redes) <> 'array' THEN
            RAISE EXCEPTION 'Las redes sociales deben venir en una lista' USING ERRCODE = 'P0015';
        END IF;

        FOR v_red IN SELECT * FROM jsonb_array_elements(v_redes) LOOP
            -- Una fila APAGADA puede estar a medias: se guarda lo escrito y se
            -- termina otro día. Encendida se le exige todo, porque va a salir.
            v_activo := COALESCE((v_red -> 'activo') = 'true'::jsonb, false);

            v_icono := ecommerce.fn_validar_texto(v_red ->> 'icono', 'El icono del enlace', 30, v_activo);
            IF v_icono IS NOT NULL AND v_icono !~ '^[a-z0-9_-]+$' THEN
                RAISE EXCEPTION 'El icono «%» sólo admite letras minúsculas, números y guiones', v_icono
                      USING ERRCODE = 'P0015';
            END IF;

            v_nombre := ecommerce.fn_validar_texto(v_red ->> 'nombre', 'El nombre del enlace', 40, v_activo);
            v_enlace := ecommerce.fn_validar_enlace(v_red ->> 'enlace',
                            format('El enlace «%s»', COALESCE(v_nombre, v_icono, 'sin nombre')), v_activo);

            v_lista := v_lista || jsonb_build_array(jsonb_build_object(
                'icono', v_icono, 'nombre', v_nombre, 'enlace', v_enlace, 'activo', v_activo));
        END LOOP;

        v_salida := v_salida || jsonb_build_object('redes', v_lista);
    END IF;

    -- ---------- La franja de los derechos ----------
    -- SÓLO EL TEXTO Y SI SE VE. Los enlaces de la derecha son elementos desde
    -- el 29/11/2026 (ecommerce.pie_elementos con `columna_id` nulo): antes
    -- cabía uno solo porque vivía aquí dentro.
    IF p_config ? 'barra_inferior' THEN
        v_barra := COALESCE(p_config -> 'barra_inferior', '{}'::jsonb);
        v_salida := v_salida || jsonb_build_object('barra_inferior', jsonb_build_object(
            -- {anio} lo cambia la tienda por el año que sea
            'texto',  ecommerce.fn_validar_texto(v_barra ->> 'texto', 'El texto de los derechos', 200),
            'activo', COALESCE((v_barra -> 'activo') <> 'false'::jsonb, true)));
    END IF;

    -- ---------- LOS COLORES Y LA LETRA DEL PIE ----------
    -- Todos pueden ir en nulo, y nulo NO ES «sin color»: es «el que la tienda
    -- le dé». Lo que no se toca sigue acompañando al diseño cuando el diseño
    -- cambie, en vez de quedarse clavado en el rojo de hoy.
    IF p_config ? 'colores' THEN
        v_col := COALESCE(p_config -> 'colores', '{}'::jsonb);
        IF jsonb_typeof(v_col) <> 'object' THEN
            RAISE EXCEPTION 'Los colores del pie no tienen la forma esperada' USING ERRCODE = 'P0015';
        END IF;

        v_estilo := '{}'::jsonb;
        FOREACH v_clave IN ARRAY ARRAY['fondo', 'titulo', 'texto', 'enlace', 'efecto',
                                       'derechos_fondo', 'derechos_texto'] LOOP
            v_estilo := v_estilo || jsonb_build_object(v_clave,
                ecommerce.fn_validar_color(v_col ->> v_clave, 'El color «' || v_clave || '»'));
        END LOOP;
        v_salida := v_salida || jsonb_build_object('colores', v_estilo);
    END IF;

    IF p_config ? 'fuente' THEN
        -- LAS QUE LA TIENDA CARGA, no una lista de nombres: poner «Georgia»
        -- sería pedirle al navegador del cliente una letra que nadie le ha
        -- mandado. Son las mismas siete del título de las redes.
        v_fuente := ecommerce.fn_validar_opcion(p_config ->> 'fuente',
                        ARRAY['titulos', 'texto', 'deportiva',
                              'impacto', 'manuscrita', 'elegante', 'gruesa'], 'La letra del pie');
        v_salida := v_salida || jsonb_build_object('fuente', v_fuente);
    END IF;

    RETURN v_salida;
END;
$$;

-- ============================================================================
-- LEER: LOS ICONOS, EL ÁRBOL DE ELEMENTOS Y EL PIE ENTERO
-- ============================================================================

-- Los iconos de una franja. Van aparte porque los pide el árbol, y el árbol es
-- recursivo: meterlos ahí dentro sería repetir la consulta en cada rama.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_iconos_json(p_elemento_id bigint)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id',            i.id,
               'red',           i.red,
               -- SÓLO EL NOMBRE DEL FICHERO: la dirección para verlo la arma
               -- el controlador con APP_URL (ImagenesDelEcommerce), que es
               -- quien sabe por qué puerto le están preguntando
               'imagen',        i.imagen,
               'imagen_alt',    i.imagen_alt,
               'enlace',        i.enlace,
               'nueva_pestana', i.nueva_pestana,
               'orden',         i.orden,
               'activo',        i.activo)
           ORDER BY i.orden, i.id), '[]'::jsonb)
      FROM ecommerce.pie_iconos i
     WHERE i.elemento_id = p_elemento_id AND i.deleted_at IS NULL;
$$;

-- El árbol de elementos de un pie: los de cada columna y los de la franja de
-- derechos, PLANOS y con su `padre_id`, como el menú del encabezado. Plano y
-- no anidado a propósito: la pantalla lo arma en árbol de un paso y así una
-- rama de tres niveles no obliga a tres consultas.
--
-- Con `p_columna_id` se piden los de una columna; con `p_derechos` los de la
-- franja. Sin ninguno de los dos, TODOS los del pie.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elementos_json(
    p_pie_id bigint DEFAULT NULL,
    p_columna_id bigint DEFAULT NULL,
    p_derechos boolean DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    WITH RECURSIVE
    -- De qué pie, resuelto una vez
    cual AS (SELECT ecommerce.fn_pie_cual(p_pie_id) AS pie_id),
    -- Las raíces: los que no cuelgan de nadie. De una columna del pie, o de
    -- la franja de derechos.
    raices AS (
        SELECT e.*
          FROM ecommerce.pie_elementos e, cual
         WHERE e.padre_id IS NULL AND e.deleted_at IS NULL
           AND (
                (e.columna_id IS NOT NULL AND EXISTS (
                     SELECT 1 FROM ecommerce.pie_columnas c
                      WHERE c.id = e.columna_id AND c.pie_id = cual.pie_id AND c.deleted_at IS NULL)
                 AND (p_columna_id IS NULL OR e.columna_id = p_columna_id)
                 AND COALESCE(p_derechos, false) = false)
             OR (e.columna_id IS NULL AND e.pie_id = cual.pie_id
                 AND p_columna_id IS NULL
                 AND COALESCE(p_derechos, true) = true))
    ),
    arbol AS (
        SELECT r.*, 0 AS nivel,
               ARRAY[lpad(r.orden::text, 6, '0') || '-' || lpad(r.id::text, 12, '0')] AS camino
          FROM raices r
        UNION ALL
        SELECT h.*, a.nivel + 1,
               a.camino || (lpad(h.orden::text, 6, '0') || '-' || lpad(h.id::text, 12, '0'))
          FROM ecommerce.pie_elementos h
          JOIN arbol a ON h.padre_id = a.id
         WHERE h.deleted_at IS NULL
    )
    -- El árbol completo, apagados y fuera de fecha incluidos: esto es la
    -- pantalla de administración. Lo de esconder pasa en fn_secciones_publicas.
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id',            a.id,
               'tipo',          a.tipo,
               'columna_id',    a.columna_id,
               'padre_id',      a.padre_id,
               'orden',         a.orden,
               'activo',        a.activo,
               'nivel',         a.nivel,
               'texto',         a.texto,
               'enlace',        a.enlace,
               'icono',         a.icono,
               'nueva_pestana', a.nueva_pestana,
               -- Lo que la tienda no puede enseñar aunque el enlace esté
               -- encendido: la página a la que lleva está oculta o ya no está
               'pagina_oculta', a.enlace IS NOT NULL
                                AND NOT ecommerce.fn_enlace_a_pagina_visible(a.enlace),
               -- Entre qué fechas se ve. Vacías: siempre
               'desde',         to_char(a.desde, 'YYYY-MM-DD"T"HH24:MI'),
               'hasta',         to_char(a.hasta, 'YYYY-MM-DD"T"HH24:MI'),
               -- EN QUÉ ESTADO ESTÁ, resuelto aquí: que la pantalla compare
               -- fechas con el reloj del navegador es la manera de que diga
               -- «se ve» cuando el servidor cree que no
               'estado',        CASE
                   WHEN NOT a.activo THEN 'oculto'
                   WHEN a.desde IS NOT NULL AND CURRENT_TIMESTAMP < a.desde THEN 'programado'
                   WHEN a.hasta IS NOT NULL AND CURRENT_TIMESTAMP > a.hasta THEN 'terminado'
                   ELSE 'visible' END,
               -- Cómo se pinta el texto
               'negrita',       a.negrita,
               'cursiva',       a.cursiva,
               'mayusculas',    a.mayusculas,
               'tamano',        a.tamano,
               'color',         a.color,
               'color_icono',   a.color_icono,
               -- El elemento imagen
               'imagen',        a.imagen,
               'imagen_alt',    a.imagen_alt,
               'ancho',         a.ancho,
               -- La franja de iconos
               'iconos_tipo',       a.iconos_tipo,
               'forma',             a.forma,
               'alto',              a.alto,
               'color_fondo_icono', a.color_fondo_icono,
               'color_contorno',    a.color_contorno,
               'iconos',        CASE WHEN a.tipo = 'iconos'
                                     THEN ecommerce.fn_pie_iconos_json(a.id) ELSE '[]'::jsonb END,
               -- CUÁNTOS CUELGAN DE ÉL, no quiénes: es lo que necesita la
               -- pantalla para pintar el +/- y para avisar al borrarlo
               'hijos',         (SELECT count(*) FROM ecommerce.pie_elementos c
                                  WHERE c.padre_id = a.id AND c.deleted_at IS NULL))
           ORDER BY a.camino), '[]'::jsonb)
      FROM arbol a;
$$;

-- El pie entero, para la pantalla de administración.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_obtener(p_id bigint DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT jsonb_build_object('success', true, 'message', 'Pie de página',
        'data', jsonb_build_object(
            'id',         p.id,
            'nombre',     p.nombre,
            'desde',      to_char(p.desde, 'YYYY-MM-DD"T"HH24:MI'),
            'hasta',      to_char(p.hasta, 'YYYY-MM-DD"T"HH24:MI'),
            'activo',     p.activo,
            'principal',  p.principal,
            'estado',     CASE
                WHEN NOT p.activo THEN 'oculto'
                WHEN p.desde IS NOT NULL AND CURRENT_TIMESTAMP < p.desde THEN 'programado'
                WHEN p.hasta IS NOT NULL AND CURRENT_TIMESTAMP > p.hasta THEN 'terminado'
                ELSE 'visible' END,
            -- Si es el que la tienda está pintando ahora mismo: es la pregunta
            -- que se hace quien entra, y con cuatro campañas no se contesta
            -- mirando fechas
            'manda',      p.id = ecommerce.fn_pie_vigente_id(),
            'config',     p.config,
            'columnas', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                           'id', c.id, 'titulo', c.titulo, 'orden', c.orden,
                           'activo', c.activo, 'zona', c.zona, 'ancho', c.ancho,
                           -- La imagen de la columna llega siempre, también
                           -- vacía: el texto y el enlace se escriben antes de
                           -- subir el fichero y se guardan igual
                           'imagen', jsonb_build_object(
                               'archivo',       c.imagen,
                               'alt',           c.imagen_alt,
                               'enlace',        c.imagen_enlace,
                               'nueva_pestana', c.imagen_nueva_pestana),
                           'elementos', ecommerce.fn_pie_elementos_json(p.id, c.id, false))
                       ORDER BY c.orden, c.id)
                  FROM ecommerce.pie_columnas c
                 WHERE c.pie_id = p.id AND c.deleted_at IS NULL), '[]'::jsonb),
            -- Los enlaces de la franja de abajo del todo
            'derechos',   ecommerce.fn_pie_elementos_json(p.id, NULL, true),
            'updated_at', to_char(p.updated_at, 'YYYY-MM-DD HH24:MI:SS'),
            'updated_by', p.updated_by))
      FROM ecommerce.pie p WHERE p.id = ecommerce.fn_pie_cual(p_id);
$$;

-- La lista de pies, para la columna de la izquierda de la pantalla.
CREATE OR REPLACE FUNCTION ecommerce.fn_pies_listar()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
    SELECT jsonb_build_object('success', true, 'message', 'Pies de página',
        'data', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id',        p.id,
                       'nombre',    p.nombre,
                       'desde',     to_char(p.desde, 'YYYY-MM-DD"T"HH24:MI'),
                       'hasta',     to_char(p.hasta, 'YYYY-MM-DD"T"HH24:MI'),
                       'activo',    p.activo,
                       'principal', p.principal,
                       'estado',    CASE
                           WHEN NOT p.activo THEN 'oculto'
                           WHEN p.desde IS NOT NULL AND CURRENT_TIMESTAMP < p.desde THEN 'programado'
                           WHEN p.hasta IS NOT NULL AND CURRENT_TIMESTAMP > p.hasta THEN 'terminado'
                           ELSE 'visible' END,
                       'manda',     p.id = ecommerce.fn_pie_vigente_id(),
                       'columnas',  (SELECT count(*) FROM ecommerce.pie_columnas c
                                      WHERE c.pie_id = p.id AND c.deleted_at IS NULL),
                       'elementos', (SELECT count(*) FROM ecommerce.pie_elementos e
                                      JOIN ecommerce.pie_columnas c ON c.id = e.columna_id
                                     WHERE c.pie_id = p.id AND e.deleted_at IS NULL
                                       AND c.deleted_at IS NULL),
                       'updated_at', to_char(p.updated_at, 'YYYY-MM-DD HH24:MI'),
                       'updated_by', p.updated_by)
                   -- El predeterminado primero y las campañas por fecha: es el
                   -- orden en que se leen, no el de creación
                   ORDER BY p.principal DESC, p.desde NULLS FIRST, p.id)
              FROM ecommerce.pie p), '[]'::jsonb));
$$;

-- ============================================================================
-- LOS PIES: CREAR, GUARDAR, ENCENDER, NOMBRAR PREDETERMINADO Y BORRAR
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_pies_crear(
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
    v_fila   record;
    v_nuevo  bigint;
    v_cols   integer := 0;
    v_elem   integer := 0;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_nombre := ecommerce.fn_validar_texto(p_nombre, 'El nombre del pie', 60, true);

    IF EXISTS (SELECT 1 FROM ecommerce.pie WHERE lower(btrim(nombre)) = lower(v_nombre)) THEN
        RAISE EXCEPTION 'Ya hay un pie que se llama «%»', v_nombre USING ERRCODE = 'P0015';
    END IF;

    -- NACE COPIANDO a otro, el predeterminado mientras no se diga: un pie en
    -- blanco sale sin columnas, sin redes y sin derechos, y lo primero que
    -- habría que hacer es volver a escribirlo todo.
    v_de := COALESCE(p_copiar_de, (SELECT id FROM ecommerce.pie WHERE principal));

    IF NOT EXISTS (SELECT 1 FROM ecommerce.pie WHERE id = v_de) THEN
        RAISE EXCEPTION 'El pie del que se quiere copiar no existe' USING ERRCODE = 'P0013';
    END IF;

    INSERT INTO ecommerce.pie (nombre, config, activo, principal)
    SELECT v_nombre, p.config, true, false FROM ecommerce.pie p WHERE p.id = v_de
    RETURNING id INTO v_id;

    -- Las columnas, con el mapa de «cuál era» a «cuál es» para los elementos
    CREATE TEMP TABLE IF NOT EXISTS tmp_mapa_pie_col (viejo bigint, nuevo bigint) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS tmp_mapa_pie_ele (viejo bigint, nuevo bigint) ON COMMIT DROP;
    DELETE FROM tmp_mapa_pie_col;
    DELETE FROM tmp_mapa_pie_ele;

    FOR v_fila IN
        SELECT * FROM ecommerce.pie_columnas
         WHERE pie_id = v_de AND deleted_at IS NULL ORDER BY zona, orden, id
    LOOP
        INSERT INTO ecommerce.pie_columnas
               (pie_id, titulo, orden, activo, zona, ancho,
                imagen, imagen_alt, imagen_enlace, imagen_nueva_pestana)
        VALUES (v_id, v_fila.titulo, v_fila.orden, v_fila.activo, v_fila.zona, v_fila.ancho,
                v_fila.imagen, v_fila.imagen_alt, v_fila.imagen_enlace, v_fila.imagen_nueva_pestana)
        RETURNING id INTO v_nuevo;

        INSERT INTO tmp_mapa_pie_col (viejo, nuevo) VALUES (v_fila.id, v_nuevo);
        v_cols := v_cols + 1;
    END LOOP;

    -- LOS ELEMENTOS, DE ARRIBA ABAJO: cuando toca un hijo, su padre ya está
    -- copiado y su id nuevo está en el mapa. Los de los derechos van en la
    -- misma pasada, que también pueden tener niveles.
    FOR v_fila IN
        WITH RECURSIVE rama AS (
            SELECT e.*, 0 AS nivel
              FROM ecommerce.pie_elementos e
             WHERE e.padre_id IS NULL AND e.deleted_at IS NULL
               AND (e.pie_id = v_de
                 OR e.columna_id IN (SELECT id FROM ecommerce.pie_columnas
                                      WHERE pie_id = v_de AND deleted_at IS NULL))
            UNION ALL
            SELECT h.*, r.nivel + 1
              FROM ecommerce.pie_elementos h
              JOIN rama r ON h.padre_id = r.id
             WHERE h.deleted_at IS NULL
        )
        SELECT * FROM rama ORDER BY nivel, orden, id
    LOOP
        INSERT INTO ecommerce.pie_elementos
               (pie_id, columna_id, padre_id, tipo, texto, enlace, icono, nueva_pestana,
                orden, activo, desde, hasta,
                negrita, cursiva, mayusculas, tamano, color, color_icono,
                imagen, imagen_alt, ancho,
                iconos_tipo, forma, alto, color_fondo_icono, color_contorno)
        VALUES (CASE WHEN v_fila.columna_id IS NULL THEN v_id END,
                (SELECT m.nuevo FROM tmp_mapa_pie_col m WHERE m.viejo = v_fila.columna_id),
                (SELECT m.nuevo FROM tmp_mapa_pie_ele m WHERE m.viejo = v_fila.padre_id),
                v_fila.tipo, v_fila.texto, v_fila.enlace, v_fila.icono, v_fila.nueva_pestana,
                v_fila.orden, v_fila.activo, v_fila.desde, v_fila.hasta,
                v_fila.negrita, v_fila.cursiva, v_fila.mayusculas, v_fila.tamano,
                v_fila.color, v_fila.color_icono,
                v_fila.imagen, v_fila.imagen_alt, v_fila.ancho,
                v_fila.iconos_tipo, v_fila.forma, v_fila.alto,
                v_fila.color_fondo_icono, v_fila.color_contorno)
        RETURNING id INTO v_nuevo;

        INSERT INTO tmp_mapa_pie_ele (viejo, nuevo) VALUES (v_fila.id, v_nuevo);
        v_elem := v_elem + 1;

        -- Y los iconos de la franja, si lo era
        IF v_fila.tipo = 'iconos' THEN
            INSERT INTO ecommerce.pie_iconos
                   (elemento_id, red, imagen, imagen_alt, enlace, nueva_pestana, orden, activo)
            SELECT v_nuevo, i.red, i.imagen, i.imagen_alt, i.enlace, i.nueva_pestana, i.orden, i.activo
              FROM ecommerce.pie_iconos i
             WHERE i.elemento_id = v_fila.id AND i.deleted_at IS NULL;
        END IF;
    END LOOP;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» creado, copiando el de «%s» con sus %s columnas y %s elementos. Ponle sus fechas',
                          v_nombre, (SELECT nombre FROM ecommerce.pie WHERE id = v_de), v_cols, v_elem),
        'id', v_id,
        'data', (ecommerce.fn_pie_obtener(v_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pies_guardar(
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
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT principal INTO v_principal FROM ecommerce.pie WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
    END IF;

    v_nombre := ecommerce.fn_validar_texto(p_datos ->> 'nombre', 'El nombre del pie', 60, true);
    v_desde  := nullif(btrim(COALESCE(p_datos ->> 'desde', '')), '')::timestamptz;
    v_hasta  := nullif(btrim(COALESCE(p_datos ->> 'hasta', '')), '')::timestamptz;
    v_activo := COALESCE((p_datos ->> 'activo')::boolean, true);

    IF EXISTS (SELECT 1 FROM ecommerce.pie
                WHERE lower(btrim(nombre)) = lower(v_nombre) AND id <> p_id) THEN
        RAISE EXCEPTION 'Ya hay otro pie que se llama «%»', v_nombre USING ERRCODE = 'P0015';
    END IF;

    IF v_desde IS NOT NULL AND v_hasta IS NOT NULL AND v_hasta < v_desde THEN
        RAISE EXCEPTION 'Las fechas van al revés: «hasta» es anterior a «desde»' USING ERRCODE = 'P0015';
    END IF;

    -- EL PREDETERMINADO NO SE APAGA: es el que se ve cuando no hay ninguna
    -- campaña en fecha, así que apagarlo dejaría la tienda sin pie.
    IF v_principal AND NOT v_activo THEN
        RAISE EXCEPTION 'El predeterminado no se puede apagar: nombra predeterminado a otro primero'
            USING ERRCODE = 'P0016';
    END IF;

    -- Y TAMPOCO LLEVA FECHAS: un predeterminado con fechas deja a la tienda
    -- sin pie el día que se salgan de ellas, que es justo lo que no puede pasar
    IF v_principal AND (v_desde IS NOT NULL OR v_hasta IS NOT NULL) THEN
        RAISE EXCEPTION 'El predeterminado no lleva fechas: vale siempre, y por eso es el de reserva'
            USING ERRCODE = 'P0016';
    END IF;

    UPDATE ecommerce.pie
       SET nombre = v_nombre, desde = v_desde, hasta = v_hasta, activo = v_activo
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true, 'message', format('«%s» guardado', v_nombre),
                              'data', (ecommerce.fn_pie_obtener(p_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pies_activar(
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
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT * INTO v_fila FROM ecommerce.pie WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
    END IF;

    -- Sin valor, alterna: es lo que hace el interruptor de la lista
    v_activo := COALESCE(p_activo, NOT v_fila.activo);

    IF v_fila.principal AND NOT v_activo THEN
        RAISE EXCEPTION 'El predeterminado no se puede apagar: nombra predeterminado a otro primero'
            USING ERRCODE = 'P0016';
    END IF;

    UPDATE ecommerce.pie SET activo = v_activo WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» %s', v_fila.nombre, CASE WHEN v_activo THEN 'encendido' ELSE 'apagado' END),
        'data', (ecommerce.fn_pie_obtener(p_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pies_principal(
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
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT nombre INTO v_nombre FROM ecommerce.pie WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
    END IF;

    -- Primero se quita el que había: el índice único no admite dos a la vez
    UPDATE ecommerce.pie SET principal = false WHERE principal AND id <> p_id;
    -- Y EL NUEVO SE ENCIENDE Y PIERDE SUS FECHAS: el predeterminado es el de
    -- reserva, y uno con fechas dejaría la tienda sin pie al salirse de ellas
    UPDATE ecommerce.pie
       SET principal = true, activo = true, desde = NULL, hasta = NULL
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» es el predeterminado', v_nombre),
        'data', (ecommerce.fn_pie_obtener(p_id) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pies_eliminar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_fila record;
    v_cols integer;
    v_elem integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT * INTO v_fila FROM ecommerce.pie WHERE id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
    END IF;

    IF v_fila.principal THEN
        RAISE EXCEPTION 'El predeterminado no se borra: nombra predeterminado a otro primero'
            USING ERRCODE = 'P0016';
    END IF;

    -- NO HAY PAPELERA PARA EL PIE ENTERO, igual que en el encabezado y a
    -- propósito: lo que se pierde es un puñado de colores y una copia de las
    -- columnas, y las imágenes siguen en la biblioteca. La papelera SÍ existe
    -- para las columnas y los elementos de uno por uno, que es donde se
    -- borra por error.
    --
    -- A mano aunque la clave ajena lo haría sola: así se puede decir cuánto
    -- se pierde, que es lo que hay que pensarse antes de borrar. Y de abajo
    -- arriba, que las claves ajenas apuntan a estas mismas tablas.
    DELETE FROM ecommerce.pie_iconos i
     WHERE i.elemento_id IN (
         SELECT e.id FROM ecommerce.pie_elementos e
          LEFT JOIN ecommerce.pie_columnas c ON c.id = e.columna_id
          WHERE e.pie_id = p_id OR c.pie_id = p_id);

    -- LOS ELEMENTOS, DE ABAJO ARRIBA. La clave ajena del padre apunta a esta
    -- misma tabla, así que no se puede borrar un enlace antes que sus
    -- sub-enlaces: se borran por nivel, del más hondo al primero.
    v_elem := 0;
    LOOP
        DELETE FROM ecommerce.pie_elementos e
         USING ecommerce.pie_elementos t
         LEFT JOIN ecommerce.pie_columnas c ON c.id = t.columna_id
         WHERE e.id = t.id
           AND (t.pie_id = p_id OR c.pie_id = p_id)
           -- Sólo las hojas de lo que queda
           AND NOT EXISTS (SELECT 1 FROM ecommerce.pie_elementos h WHERE h.padre_id = t.id);
        GET DIAGNOSTICS v_cols = ROW_COUNT;
        v_elem := v_elem + v_cols;
        EXIT WHEN v_cols = 0;
    END LOOP;

    DELETE FROM ecommerce.pie_columnas WHERE pie_id = p_id;
    GET DIAGNOSTICS v_cols = ROW_COUNT;

    DELETE FROM ecommerce.pie WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» borrado, con sus %s columnas y %s elementos',
                          v_fila.nombre, v_cols, v_elem),
        'data', (ecommerce.fn_pie_obtener(NULL) -> 'data'));
END;
$$;

-- La configuración (redes, derechos, colores, letra) de UN pie.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_modificar(
    p_id bigint, p_config jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_id bigint := ecommerce.fn_pie_cual(p_id);
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    -- `||` a nivel de clave: lo que viene manda, lo que no viene se queda.
    -- La pantalla edita las redes por un lado y los colores por otro, y
    -- ninguna de las dos tiene por qué saber de la otra.
    UPDATE ecommerce.pie
       SET config = config || ecommerce.fn_pie_validar_config(p_config)
     WHERE id = v_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Pie de página actualizado',
                              'data', (ecommerce.fn_pie_obtener(v_id) -> 'data'));
END;
$$;

-- ============================================================================
-- LAS COLUMNAS
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_columnas_guardar(
    p_id bigint, p_datos jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_id     bigint := p_id;
    v_pie    bigint;
    v_titulo text;
    v_alt    text;
    v_enlace text;
    v_zona   text;
    v_ancho  text;
    v_n      integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_columnas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_titulo := ecommerce.fn_validar_texto(p_datos ->> 'titulo', 'El título de la columna', 60, true);
    v_alt    := ecommerce.fn_validar_texto(p_datos ->> 'imagen_alt', 'El texto de la imagen', 120);
    -- El mismo portero que en el encabezado y el inicio: ni «javascript:» ni
    -- direcciones inventadas
    v_enlace := ecommerce.fn_validar_enlace(p_datos ->> 'imagen_enlace', 'El enlace de la imagen');
    v_zona   := ecommerce.fn_validar_opcion(p_datos ->> 'zona', ARRAY['arriba', 'abajo'], 'La franja');
    v_ancho  := ecommerce.fn_validar_opcion(p_datos ->> 'ancho',
                    ARRAY['angosta', 'normal', 'ancha'], 'El ancho de la columna');

    IF p_id IS NULL THEN
        v_pie := ecommerce.fn_pie_cual((p_datos ->> 'pie_id')::bigint);
        IF NOT EXISTS (SELECT 1 FROM ecommerce.pie WHERE id = v_pie) THEN
            RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
        END IF;

        -- CUÁNTAS CABEN EN LA FILA: con más de seis, en la tienda no se lee
        -- ninguna, y en el celular se convierten en una lista infinita
        SELECT count(*) INTO v_n FROM ecommerce.pie_columnas
         WHERE pie_id = v_pie AND zona = COALESCE(v_zona, 'arriba') AND deleted_at IS NULL;
        IF v_n >= 6 THEN
            RAISE EXCEPTION 'La franja de «%» ya tiene seis columnas, que es el tope',
                  COALESCE(v_zona, 'arriba') USING ERRCODE = 'P0015';
        END IF;

        INSERT INTO ecommerce.pie_columnas
               (pie_id, titulo, activo, zona, ancho, orden,
                imagen_alt, imagen_enlace, imagen_nueva_pestana)
        VALUES (v_pie, v_titulo, COALESCE((p_datos ->> 'activo')::boolean, true),
                COALESCE(v_zona, 'arriba'), COALESCE(v_ancho, 'normal'),
                -- El orden se cuenta DENTRO de su franja: las dos empiezan en 1
                (SELECT COALESCE(max(orden), 0) + 1 FROM ecommerce.pie_columnas
                  WHERE pie_id = v_pie AND zona = COALESCE(v_zona, 'arriba') AND deleted_at IS NULL),
                v_alt, v_enlace, ecommerce.fn_nueva_pestana(v_enlace, (p_datos ->> 'imagen_nueva_pestana')::boolean))
        RETURNING id, pie_id INTO v_id, v_pie;
    ELSE
        -- `imagen` NO está aquí a propósito: la pone fn_pie_columna_imagen.
        -- `zona` y `pie_id` sólo se tocan si los mandan: cambiar el título no
        -- puede mudar la columna de franja ni de pie sin querer.
        UPDATE ecommerce.pie_columnas
           SET titulo = v_titulo,
               activo = COALESCE((p_datos ->> 'activo')::boolean, true),
               zona   = COALESCE(v_zona, zona),
               ancho  = COALESCE(v_ancho, ancho),
               imagen_alt = v_alt,
               imagen_enlace = v_enlace,
               imagen_nueva_pestana = ecommerce.fn_nueva_pestana(v_enlace, (p_datos ->> 'imagen_nueva_pestana')::boolean)
         WHERE id = p_id AND deleted_at IS NULL
        RETURNING pie_id INTO v_pie;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'La columna no existe' USING ERRCODE = 'P0013';
        END IF;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN p_id IS NULL THEN 'Columna creada' ELSE 'Columna actualizada' END,
        'id', v_id,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_columnas_eliminar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_titulo text;
    v_pie    bigint;
    v_fecha  timestamptz := CURRENT_TIMESTAMP;
    v_hijos  integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_columnas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT titulo, pie_id INTO v_titulo, v_pie
      FROM ecommerce.pie_columnas WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La columna no existe' USING ERRCODE = 'P0013';
    END IF;

    -- Los elementos se van con su columna, con la MISMA marca de tiempo:
    -- restaurarla los devuelve, y sólo a los que se fueron con ella.
    UPDATE ecommerce.pie_elementos
       SET deleted_at = v_fecha, deleted_by = p_usuario_login
     WHERE columna_id = p_id AND deleted_at IS NULL;
    GET DIAGNOSTICS v_hijos = ROW_COUNT;

    UPDATE ecommerce.pie_columnas
       SET deleted_at = v_fecha, deleted_by = p_usuario_login WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE v_hijos
                       WHEN 0 THEN format('Columna «%s» a la papelera', v_titulo)
                       WHEN 1 THEN format('Columna «%s» a la papelera con su elemento', v_titulo)
                       ELSE format('Columna «%s» a la papelera con sus %s elementos', v_titulo, v_hijos) END,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_columna_imagen(
    p_id bigint, p_archivo varchar,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_anterior text;
    v_nuevo    text;
    v_pie      bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_columnas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_nuevo := ecommerce.fn_validar_fichero_imagen(p_archivo, 'La imagen de la columna', false);

    SELECT imagen, pie_id INTO v_anterior, v_pie
      FROM ecommerce.pie_columnas WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La columna no existe' USING ERRCODE = 'P0013';
    END IF;

    UPDATE ecommerce.pie_columnas SET imagen = v_nuevo WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_nuevo IS NULL THEN 'Imagen quitada' ELSE 'Imagen guardada' END,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data') || jsonb_build_object('anterior', v_anterior));
END;
$$;

-- ============================================================================
-- LOS ELEMENTOS
-- ============================================================================
-- De qué pie es un elemento, por su columna o por él mismo. Lo piden casi
-- todas las de abajo para poder devolver el pie entero.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elemento_pie(p_id bigint)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    SELECT COALESCE(e.pie_id, c.pie_id)
      FROM ecommerce.pie_elementos e
      LEFT JOIN ecommerce.pie_columnas c ON c.id = e.columna_id
     WHERE e.id = p_id;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elementos_guardar(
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
    v_nuevo   boolean := p_id IS NULL;
    v_tipo    text;
    v_columna bigint;
    v_pie     bigint;
    v_padre   bigint;
    v_nivel   integer := 1;
    v_texto   text;
    v_enlace  text;
    v_icono   text;
    v_desde   timestamptz;
    v_hasta   timestamptz;
    v_n       integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_elementos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    -- ---------- DÓNDE VA ----------
    IF v_nuevo THEN
        v_padre   := nullif(btrim(COALESCE(p_datos ->> 'padre_id', '')), '')::bigint;
        v_columna := nullif(btrim(COALESCE(p_datos ->> 'columna_id', '')), '')::bigint;

        IF v_padre IS NOT NULL THEN
            -- DEL MISMO SITIO QUE SU PADRE y punto: un sub-enlace de la
            -- columna de al lado no se podría pintar donde dice que está.
            SELECT columna_id, pie_id INTO v_columna, v_pie
              FROM ecommerce.pie_elementos WHERE id = v_padre AND deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'El elemento del que debería colgar no existe' USING ERRCODE = 'P0016';
            END IF;

            -- CUÁNTOS NIVELES: tres, como en la oficina. Más abajo no hay
            -- sitio en la columna y nadie los encuentra.
            WITH RECURSIVE subida AS (
                SELECT id, padre_id, 1 AS nivel FROM ecommerce.pie_elementos WHERE id = v_padre
                UNION ALL
                SELECT e.id, e.padre_id, s.nivel + 1
                  FROM ecommerce.pie_elementos e JOIN subida s ON e.id = s.padre_id
            )
            SELECT max(nivel) + 1 INTO v_nivel FROM subida;
            IF v_nivel > 3 THEN
                RAISE EXCEPTION 'No se puede bajar más: el pie admite tres niveles' USING ERRCODE = 'P0015';
            END IF;
        ELSIF v_columna IS NOT NULL THEN
            SELECT pie_id INTO v_pie FROM ecommerce.pie_columnas
             WHERE id = v_columna AND deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'La columna indicada no existe' USING ERRCODE = 'P0016';
            END IF;
            v_pie := NULL;  -- el elemento de una columna no guarda el pie
        ELSE
            -- Sin columna y sin padre: es de la franja de derechos
            v_pie := ecommerce.fn_pie_cual((p_datos ->> 'pie_id')::bigint);
            IF NOT EXISTS (SELECT 1 FROM ecommerce.pie WHERE id = v_pie) THEN
                RAISE EXCEPTION 'Ese pie no existe' USING ERRCODE = 'P0013';
            END IF;
        END IF;
    ELSE
        -- NI EL PADRE NI LA COLUMNA SE CAMBIAN AL MODIFICAR: mover algo de
        -- sitio es arrastrarlo (fn_pie_elementos_mover), y mezclarlo aquí
        -- dejaría dos caminos para lo mismo.
        SELECT columna_id, pie_id, padre_id, tipo INTO v_columna, v_pie, v_padre, v_tipo
          FROM ecommerce.pie_elementos WHERE id = p_id AND deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'El elemento no existe' USING ERRCODE = 'P0013';
        END IF;
    END IF;

    -- ---------- DE QUÉ TIPO ES ----------
    -- Al modificar no se cambia: un párrafo que se convierte en franja de
    -- iconos deja la mitad de los campos contestando a otra pregunta.
    IF v_nuevo THEN
        v_tipo := COALESCE(ecommerce.fn_validar_opcion(p_datos ->> 'tipo',
                      ARRAY['enlace', 'parrafo', 'imagen', 'iconos'], 'El tipo'), 'enlace');

        -- En la franja de derechos sólo caben enlaces: es una línea de texto
        -- con sus enlaces a la derecha, no una columna
        IF v_columna IS NULL AND v_padre IS NULL AND v_tipo <> 'enlace' THEN
            RAISE EXCEPTION 'En la franja de los derechos sólo caben enlaces' USING ERRCODE = 'P0015';
        END IF;
        -- Y de un enlace sólo cuelgan enlaces
        IF v_padre IS NOT NULL AND v_tipo <> 'enlace' THEN
            RAISE EXCEPTION 'De un enlace sólo pueden colgar otros enlaces' USING ERRCODE = 'P0015';
        END IF;

        -- CUÁNTOS CABEN. Los topes son los de la oficina: quince elementos en
        -- una columna, diez sub-enlaces y cinco enlaces en los derechos.
        IF v_padre IS NOT NULL THEN
            SELECT count(*) INTO v_n FROM ecommerce.pie_elementos
             WHERE padre_id = v_padre AND deleted_at IS NULL;
            IF v_n >= 10 THEN
                RAISE EXCEPTION 'Ese enlace ya tiene diez sub-enlaces, que es el tope' USING ERRCODE = 'P0015';
            END IF;
        ELSIF v_columna IS NOT NULL THEN
            SELECT count(*) INTO v_n FROM ecommerce.pie_elementos
             WHERE columna_id = v_columna AND padre_id IS NULL AND deleted_at IS NULL;
            IF v_n >= 15 THEN
                RAISE EXCEPTION 'La columna ya tiene quince elementos, que es el tope' USING ERRCODE = 'P0015';
            END IF;
        ELSE
            SELECT count(*) INTO v_n FROM ecommerce.pie_elementos
             WHERE pie_id = v_pie AND padre_id IS NULL AND deleted_at IS NULL;
            IF v_n >= 5 THEN
                RAISE EXCEPTION 'La franja de los derechos ya tiene cinco enlaces, que es el tope'
                      USING ERRCODE = 'P0015';
            END IF;
        END IF;
    END IF;

    -- ---------- LO QUE DICE ----------
    -- El texto lo exige el tipo: un enlace sin texto no se puede pinchar y un
    -- párrafo sin texto es un hueco. Una imagen y una franja no llevan.
    IF v_tipo = 'parrafo' THEN
        v_texto := ecommerce.fn_validar_texto(p_datos ->> 'texto', 'El párrafo', 500, true);
    ELSIF v_tipo = 'enlace' THEN
        v_texto := ecommerce.fn_validar_texto(p_datos ->> 'texto', 'El texto del enlace', 60, true);
    ELSE
        -- La columna `texto` es NOT NULL de siempre; en una imagen o una
        -- franja guarda su nombre en la pantalla, que es para lo que sirve ahí
        v_texto := COALESCE(ecommerce.fn_validar_texto(p_datos ->> 'texto', 'El nombre', 60),
                            CASE v_tipo WHEN 'imagen' THEN 'Imagen' ELSE 'Franja de iconos' END);
    END IF;

    -- LA DIRECCIÓN ES OPCIONAL EN TODOS LOS NIVELES desde el 29/11/2026: un
    -- enlace con sub-enlaces se arma de arriba abajo, y exigirle dirección al
    -- padre era impedir construirlo. Sin dirección y sin hijos no se pinta.
    v_enlace := ecommerce.fn_validar_enlace(p_datos ->> 'enlace', 'El enlace');
    v_icono  := ecommerce.fn_validar_texto(p_datos ->> 'icono', 'El icono', 40);
    IF v_icono IS NOT NULL AND v_icono !~ '^[a-z0-9_-]+$' THEN
        RAISE EXCEPTION 'El icono sólo admite letras minúsculas, números y guiones' USING ERRCODE = 'P0015';
    END IF;

    v_desde := nullif(btrim(COALESCE(p_datos ->> 'desde', '')), '')::timestamptz;
    v_hasta := nullif(btrim(COALESCE(p_datos ->> 'hasta', '')), '')::timestamptz;
    IF v_desde IS NOT NULL AND v_hasta IS NOT NULL AND v_hasta < v_desde THEN
        RAISE EXCEPTION 'Las fechas van al revés: «hasta» es anterior a «desde»' USING ERRCODE = 'P0015';
    END IF;

    -- ---------- A ESCRIBIR ----------
    IF v_nuevo THEN
        INSERT INTO ecommerce.pie_elementos
               (pie_id, columna_id, padre_id, tipo, texto, enlace, icono, nueva_pestana,
                activo, desde, hasta, orden,
                negrita, cursiva, mayusculas, tamano, color, color_icono,
                imagen_alt, ancho,
                iconos_tipo, forma, alto, color_fondo_icono, color_contorno)
        VALUES (v_pie, v_columna, v_padre, v_tipo, v_texto, v_enlace, v_icono,
                ecommerce.fn_nueva_pestana(v_enlace, (p_datos ->> 'nueva_pestana')::boolean),
                COALESCE((p_datos ->> 'activo')::boolean, true), v_desde, v_hasta,
                (SELECT COALESCE(max(orden), 0) + 1 FROM ecommerce.pie_elementos
                  WHERE padre_id IS NOT DISTINCT FROM v_padre
                    AND columna_id IS NOT DISTINCT FROM v_columna
                    AND pie_id IS NOT DISTINCT FROM v_pie
                    AND deleted_at IS NULL),
                COALESCE((p_datos ->> 'negrita')::boolean, false),
                COALESCE((p_datos ->> 'cursiva')::boolean, false),
                COALESCE((p_datos ->> 'mayusculas')::boolean, false),
                ecommerce.fn_validar_entero(p_datos ->> 'tamano', 'El tamaño del texto', 8, 40),
                ecommerce.fn_validar_color(p_datos ->> 'color', 'El color del texto'),
                ecommerce.fn_validar_color(p_datos ->> 'color_icono', 'El color del icono'),
                ecommerce.fn_validar_texto(p_datos ->> 'imagen_alt', 'El texto de la imagen', 150),
                ecommerce.fn_validar_entero(p_datos ->> 'ancho', 'El ancho de la imagen', 20, 400),
                ecommerce.fn_validar_opcion(p_datos ->> 'iconos_tipo',
                    ARRAY['redes', 'logos'], 'El tipo de franja'),
                ecommerce.fn_validar_opcion(p_datos ->> 'forma',
                    ARRAY['circulo', 'cuadrado', 'sin_fondo'], 'La forma del icono'),
                ecommerce.fn_validar_entero(p_datos ->> 'alto', 'El alto de los iconos', 16, 80),
                ecommerce.fn_validar_color(p_datos ->> 'color_fondo_icono', 'El fondo del icono'),
                ecommerce.fn_validar_color(p_datos ->> 'color_contorno', 'El contorno del icono'))
        RETURNING id INTO v_id;
    ELSE
        UPDATE ecommerce.pie_elementos
           SET texto = v_texto, enlace = v_enlace, icono = v_icono,
               nueva_pestana = ecommerce.fn_nueva_pestana(v_enlace, (p_datos ->> 'nueva_pestana')::boolean),
               activo = COALESCE((p_datos ->> 'activo')::boolean, true),
               desde = v_desde, hasta = v_hasta,
               negrita    = COALESCE((p_datos ->> 'negrita')::boolean, false),
               cursiva    = COALESCE((p_datos ->> 'cursiva')::boolean, false),
               mayusculas = COALESCE((p_datos ->> 'mayusculas')::boolean, false),
               tamano = ecommerce.fn_validar_entero(p_datos ->> 'tamano', 'El tamaño del texto', 8, 40),
               color  = ecommerce.fn_validar_color(p_datos ->> 'color', 'El color del texto'),
               color_icono = ecommerce.fn_validar_color(p_datos ->> 'color_icono', 'El color del icono'),
               imagen_alt = ecommerce.fn_validar_texto(p_datos ->> 'imagen_alt', 'El texto de la imagen', 150),
               ancho = ecommerce.fn_validar_entero(p_datos ->> 'ancho', 'El ancho de la imagen', 20, 400),
               iconos_tipo = ecommerce.fn_validar_opcion(p_datos ->> 'iconos_tipo',
                                 ARRAY['redes', 'logos'], 'El tipo de franja'),
               forma = ecommerce.fn_validar_opcion(p_datos ->> 'forma',
                           ARRAY['circulo', 'cuadrado', 'sin_fondo'], 'La forma del icono'),
               alto = ecommerce.fn_validar_entero(p_datos ->> 'alto', 'El alto de los iconos', 16, 80),
               color_fondo_icono = ecommerce.fn_validar_color(p_datos ->> 'color_fondo_icono', 'El fondo del icono'),
               color_contorno = ecommerce.fn_validar_color(p_datos ->> 'color_contorno', 'El contorno del icono')
         WHERE id = v_id;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_nuevo THEN 'Elemento creado' ELSE 'Elemento actualizado' END,
        'id', v_id,
        'data', (ecommerce.fn_pie_obtener(ecommerce.fn_pie_elemento_pie(v_id)) -> 'data'));
END;
$$;

-- La imagen de un elemento de tipo imagen. Va aparte, como la de la columna:
-- el fichero se sube por su lado y el formulario se guarda por el suyo.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elemento_imagen(
    p_id bigint, p_archivo varchar,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_anterior text;
    v_nuevo    text;
    v_tipo     text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_elementos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_nuevo := ecommerce.fn_validar_fichero_imagen(p_archivo, 'La imagen', false);

    SELECT imagen, tipo INTO v_anterior, v_tipo
      FROM ecommerce.pie_elementos WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El elemento no existe' USING ERRCODE = 'P0013';
    END IF;
    IF v_tipo <> 'imagen' THEN
        RAISE EXCEPTION 'Ese elemento no es una imagen' USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.pie_elementos SET imagen = v_nuevo WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_nuevo IS NULL THEN 'Imagen quitada' ELSE 'Imagen guardada' END,
        'data', (ecommerce.fn_pie_obtener(ecommerce.fn_pie_elemento_pie(p_id)) -> 'data')
                || jsonb_build_object('anterior', v_anterior));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elementos_activar(
    p_id bigint, p_activo boolean DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_texto  text;
    v_actual boolean;
    v_activo boolean;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_elementos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT texto, activo INTO v_texto, v_actual
      FROM ecommerce.pie_elementos WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El elemento no existe' USING ERRCODE = 'P0013';
    END IF;

    v_activo := COALESCE(p_activo, NOT v_actual);
    UPDATE ecommerce.pie_elementos SET activo = v_activo WHERE id = p_id;

    -- LOS HIJOS NO SE TOCAN: apagar un enlace esconde su rama entera en la
    -- tienda (no se pinta lo que cuelga de algo que no se pinta), pero cada
    -- uno guarda su propio interruptor para cuando el padre vuelva.
    RETURN jsonb_build_object('success', true,
        'message', format('«%s» %s', v_texto, CASE WHEN v_activo THEN 'se muestra' ELSE 'se oculta' END),
        'data', (ecommerce.fn_pie_obtener(ecommerce.fn_pie_elemento_pie(p_id)) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elementos_eliminar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_texto text;
    v_pie   bigint;
    v_fecha timestamptz := CURRENT_TIMESTAMP;
    v_hijos integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_elementos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_pie := ecommerce.fn_pie_elemento_pie(p_id);

    SELECT texto INTO v_texto FROM ecommerce.pie_elementos
     WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El elemento no existe' USING ERRCODE = 'P0013';
    END IF;

    -- LA RAMA ENTERA, con la misma marca de tiempo: restaurarlo la devuelve
    -- completa, y no se queda ningún sub-enlace colgando de algo borrado.
    WITH RECURSIVE rama AS (
        SELECT id FROM ecommerce.pie_elementos WHERE padre_id = p_id AND deleted_at IS NULL
        UNION ALL
        SELECT h.id FROM ecommerce.pie_elementos h JOIN rama r ON h.padre_id = r.id
         WHERE h.deleted_at IS NULL
    )
    UPDATE ecommerce.pie_elementos
       SET deleted_at = v_fecha, deleted_by = p_usuario_login
     WHERE id IN (SELECT id FROM rama);
    GET DIAGNOSTICS v_hijos = ROW_COUNT;

    UPDATE ecommerce.pie_elementos
       SET deleted_at = v_fecha, deleted_by = p_usuario_login WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', CASE v_hijos
            WHEN 0 THEN format('«%s» va a la papelera', v_texto)
            WHEN 1 THEN format('«%s» va a la papelera con su sub-enlace', v_texto)
            ELSE format('«%s» va a la papelera con sus %s sub-enlaces', v_texto, v_hijos) END,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data'));
END;
$$;

-- Arrastrar: cambiar de columna, de padre, o sólo de sitio entre hermanos.
-- Es `fn_encabezado_enlaces_mover` con columnas: la misma renumeración sin
-- huecos y los mismos tres porteros (no a sí mismo, no a otro pie, no dentro
-- de su propia rama).
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_elementos_mover(
    p_id bigint,
    p_columna_id bigint DEFAULT NULL,
    p_padre_id bigint DEFAULT NULL,
    p_antes_de bigint DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_texto      text;
    v_tipo       text;
    v_pie        bigint;
    v_col_actual bigint;
    v_pad_actual bigint;
    v_pie_actual bigint;
    v_columna    bigint := p_columna_id;
    v_padre      bigint := p_padre_id;
    v_pie_nuevo  bigint;
    v_pos        integer;
    v_i          integer := 0;
    v_fila       record;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_elementos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT e.texto, e.tipo, e.columna_id, e.padre_id, e.pie_id
      INTO v_texto, v_tipo, v_col_actual, v_pad_actual, v_pie_actual
      FROM ecommerce.pie_elementos e WHERE e.id = p_id AND e.deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El elemento no existe' USING ERRCODE = 'P0013';
    END IF;

    v_pie := ecommerce.fn_pie_elemento_pie(p_id);

    -- ---------- A DÓNDE VA ----------
    IF v_padre IS NOT NULL THEN
        IF v_padre = p_id THEN
            RAISE EXCEPTION 'Un elemento no puede colgar de sí mismo' USING ERRCODE = 'P0015';
        END IF;
        IF v_tipo <> 'enlace' THEN
            RAISE EXCEPTION 'Sólo un enlace puede colgar de otro enlace' USING ERRCODE = 'P0015';
        END IF;

        SELECT columna_id INTO v_columna FROM ecommerce.pie_elementos
         WHERE id = v_padre AND deleted_at IS NULL AND tipo = 'enlace';
        IF NOT FOUND THEN
            RAISE EXCEPTION 'El enlace del que debería colgar no existe' USING ERRCODE = 'P0016';
        END IF;

        -- EL DESTINO NO PUEDE COLGAR DEL QUE SE MUEVE: sería una rama suelta,
        -- fuera del pie y sin manera de volver a sacarla
        IF EXISTS (
            WITH RECURSIVE rama AS (
                SELECT id FROM ecommerce.pie_elementos WHERE padre_id = p_id AND deleted_at IS NULL
                UNION ALL
                SELECT h.id FROM ecommerce.pie_elementos h JOIN rama r ON h.padre_id = r.id
                 WHERE h.deleted_at IS NULL
            )
            SELECT 1 FROM rama WHERE rama.id = v_padre
        ) THEN
            RAISE EXCEPTION 'No se puede meter «%» dentro de algo que cuelga de él', v_texto
                  USING ERRCODE = 'P0015';
        END IF;
    END IF;

    IF v_columna IS NOT NULL THEN
        SELECT pie_id INTO v_pie_nuevo FROM ecommerce.pie_columnas
         WHERE id = v_columna AND deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'La columna de destino no existe' USING ERRCODE = 'P0016';
        END IF;
    ELSE
        -- Sin columna: a la franja de derechos del mismo pie
        v_pie_nuevo := v_pie;
    END IF;

    -- NI DE UN PIE A OTRO: son dos pies distintos, y arrastrarlo al de al lado
    -- sería sacarlo del que se está editando
    IF v_pie_nuevo IS DISTINCT FROM v_pie THEN
        RAISE EXCEPTION 'Un elemento no se puede mover a otro pie' USING ERRCODE = 'P0016';
    END IF;

    -- En la franja de derechos sólo caben enlaces de primer nivel
    IF v_columna IS NULL AND v_padre IS NULL AND v_tipo <> 'enlace' THEN
        RAISE EXCEPTION 'En la franja de los derechos sólo caben enlaces' USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.pie_elementos
       SET columna_id = v_columna,
           padre_id   = v_padre,
           -- El `pie_id` sólo lo llevan los de los derechos: el CHECK del
           -- lugar exige uno de los dos, nunca los dos
           pie_id     = CASE WHEN v_columna IS NULL AND v_padre IS NULL THEN v_pie END
     WHERE id = p_id;

    -- ---------- LOS HERMANOS DE DONDE CAE ----------
    -- Se le hace sitio delante de `p_antes_de` y se renumeran del 1 al N
    CREATE TEMP TABLE IF NOT EXISTS tmp_hermanos_pie (id bigint, pos integer) ON COMMIT DROP;
    DELETE FROM tmp_hermanos_pie;

    INSERT INTO tmp_hermanos_pie (id, pos)
    SELECT id, row_number() OVER (ORDER BY orden, id)
      FROM ecommerce.pie_elementos
     WHERE padre_id IS NOT DISTINCT FROM v_padre
       AND columna_id IS NOT DISTINCT FROM v_columna
       AND (v_columna IS NOT NULL OR v_padre IS NOT NULL OR pie_id = v_pie)
       AND deleted_at IS NULL AND id <> p_id;

    IF p_antes_de IS NOT NULL AND p_antes_de <> p_id THEN
        SELECT pos INTO v_pos FROM tmp_hermanos_pie WHERE id = p_antes_de;
    END IF;
    IF v_pos IS NULL THEN
        SELECT COALESCE(max(pos), 0) + 1 INTO v_pos FROM tmp_hermanos_pie;
    END IF;

    UPDATE tmp_hermanos_pie SET pos = pos + 1 WHERE pos >= v_pos;
    INSERT INTO tmp_hermanos_pie (id, pos) VALUES (p_id, v_pos);

    FOR v_fila IN SELECT id FROM tmp_hermanos_pie ORDER BY pos LOOP
        v_i := v_i + 1;
        UPDATE ecommerce.pie_elementos SET orden = v_i
         WHERE id = v_fila.id AND orden IS DISTINCT FROM v_i;
    END LOOP;

    -- Y LOS QUE DEJA ATRÁS, también sin huecos
    IF v_col_actual IS DISTINCT FROM v_columna OR v_pad_actual IS DISTINCT FROM v_padre THEN
        v_i := 0;
        FOR v_fila IN
            SELECT id FROM ecommerce.pie_elementos
             WHERE padre_id IS NOT DISTINCT FROM v_pad_actual
               AND columna_id IS NOT DISTINCT FROM v_col_actual
               AND (v_col_actual IS NOT NULL OR v_pad_actual IS NOT NULL OR pie_id = v_pie)
               AND deleted_at IS NULL
             ORDER BY orden, id
        LOOP
            v_i := v_i + 1;
            UPDATE ecommerce.pie_elementos SET orden = v_i
             WHERE id = v_fila.id AND orden IS DISTINCT FROM v_i;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_col_actual IS DISTINCT FROM v_columna
                          OR v_pad_actual IS DISTINCT FROM v_padre
                        THEN format('«%s» movido', v_texto)
                        ELSE format('«%s» cambió de sitio', v_texto) END,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data'));
END;
$$;

-- ============================================================================
-- LOS ICONOS DE UNA FRANJA
-- ============================================================================

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_iconos_guardar(
    p_id bigint, p_datos jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_id    bigint := p_id;
    v_ele   bigint;
    v_tipo  text;
    v_red   text;
    v_img   text;
    v_alt   text;
    v_enl   text;
    v_n     integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_iconos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_id IS NULL THEN
        v_ele := (p_datos ->> 'elemento_id')::bigint;
    ELSE
        SELECT elemento_id INTO v_ele FROM ecommerce.pie_iconos
         WHERE id = p_id AND deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'El icono no existe' USING ERRCODE = 'P0013';
        END IF;
    END IF;

    SELECT iconos_tipo INTO v_tipo FROM ecommerce.pie_elementos
     WHERE id = v_ele AND tipo = 'iconos' AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La franja de iconos indicada no existe' USING ERRCODE = 'P0016';
    END IF;

    -- QUÉ SE LE PIDE DEPENDE DE QUÉ FRANJA SEA: una de redes necesita el
    -- nombre del dibujo que la tienda sabe pintar; una de logos, el fichero.
    IF COALESCE(v_tipo, 'redes') = 'redes' THEN
        v_red := ecommerce.fn_validar_texto(p_datos ->> 'red', 'La red', 30, true);
        IF v_red !~ '^[a-z0-9_-]+$' THEN
            RAISE EXCEPTION 'La red «%» sólo admite letras minúsculas, números y guiones', v_red
                  USING ERRCODE = 'P0015';
        END IF;
        v_img := NULL;
    ELSE
        v_red := NULL;
        -- El fichero puede llegar después: se crea la fila y se sube luego
        v_img := ecommerce.fn_validar_fichero_imagen(p_datos ->> 'imagen', 'El logo', false);
    END IF;

    v_alt := ecommerce.fn_validar_texto(p_datos ->> 'imagen_alt', 'El texto del logo', 150);
    v_enl := ecommerce.fn_validar_enlace(p_datos ->> 'enlace', 'El enlace del icono');

    IF p_id IS NULL THEN
        -- DOCE POR FRANJA, como en la oficina: son una fila, y a partir de ahí
        -- se parten en dos y dejan de parecer una
        SELECT count(*) INTO v_n FROM ecommerce.pie_iconos
         WHERE elemento_id = v_ele AND deleted_at IS NULL;
        IF v_n >= 12 THEN
            RAISE EXCEPTION 'La franja ya tiene doce iconos, que es el tope' USING ERRCODE = 'P0015';
        END IF;

        INSERT INTO ecommerce.pie_iconos
               (elemento_id, red, imagen, imagen_alt, enlace, nueva_pestana, activo, orden)
        VALUES (v_ele, v_red, v_img, v_alt, v_enl,
                ecommerce.fn_nueva_pestana(v_enl, (p_datos ->> 'nueva_pestana')::boolean),
                COALESCE((p_datos ->> 'activo')::boolean, true),
                (SELECT COALESCE(max(orden), 0) + 1 FROM ecommerce.pie_iconos
                  WHERE elemento_id = v_ele AND deleted_at IS NULL))
        RETURNING id INTO v_id;
    ELSE
        UPDATE ecommerce.pie_iconos
           SET red = v_red,
               -- La imagen sólo se cambia si la mandan: la sube su propia ruta
               imagen = CASE WHEN p_datos ? 'imagen' THEN v_img ELSE imagen END,
               imagen_alt = v_alt, enlace = v_enl,
               nueva_pestana = ecommerce.fn_nueva_pestana(v_enl, (p_datos ->> 'nueva_pestana')::boolean),
               activo = COALESCE((p_datos ->> 'activo')::boolean, true)
         WHERE id = v_id;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN p_id IS NULL THEN 'Icono agregado' ELSE 'Icono actualizado' END,
        'id', v_id,
        'data', (ecommerce.fn_pie_obtener(ecommerce.fn_pie_elemento_pie(v_ele)) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_iconos_eliminar(
    p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_ele    bigint;
    v_nombre text;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_iconos',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT elemento_id, COALESCE(red, imagen_alt, 'el icono') INTO v_ele, v_nombre
      FROM ecommerce.pie_iconos WHERE id = p_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'El icono no existe' USING ERRCODE = 'P0013';
    END IF;

    -- A LA PAPELERA, como todo lo demás del pie: un icono borrado por error se
    -- recupera, y el fichero del logo sigue en la biblioteca de imágenes
    UPDATE ecommerce.pie_iconos
       SET deleted_at = CURRENT_TIMESTAMP, deleted_by = p_usuario_login WHERE id = p_id;

    RETURN jsonb_build_object('success', true,
        'message', format('«%s» va a la papelera', v_nombre),
        'data', (ecommerce.fn_pie_obtener(ecommerce.fn_pie_elemento_pie(v_ele)) -> 'data'));
END;
$$;

-- ============================================================================
-- EL ORDEN
-- ============================================================================
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_ordenar(
    p_que text, p_ids jsonb,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_n   integer;
    v_pie bigint;
BEGIN
    IF p_que NOT IN ('columnas', 'elementos', 'iconos') THEN
        RAISE EXCEPTION 'Sólo se pueden ordenar columnas, elementos o iconos' USING ERRCODE = 'P0015';
    END IF;
    IF jsonb_typeof(p_ids) <> 'array' THEN
        RAISE EXCEPTION 'Se esperaba la lista en el orden nuevo' USING ERRCODE = 'P0015';
    END IF;

    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_' || p_que,
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_que = 'columnas' THEN
        SELECT pie_id INTO v_pie FROM ecommerce.pie_columnas
         WHERE id = (p_ids ->> 0)::bigint;

        UPDATE ecommerce.pie_columnas c SET orden = t.posicion
          FROM (SELECT valor::bigint AS id, ordinalidad::integer AS posicion
                  FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS x(valor, ordinalidad)) t
         WHERE c.id = t.id AND c.deleted_at IS NULL;
    ELSIF p_que = 'elementos' THEN
        v_pie := ecommerce.fn_pie_elemento_pie((p_ids ->> 0)::bigint);

        UPDATE ecommerce.pie_elementos e SET orden = t.posicion
          FROM (SELECT valor::bigint AS id, ordinalidad::integer AS posicion
                  FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS x(valor, ordinalidad)) t
         WHERE e.id = t.id AND e.deleted_at IS NULL;
    ELSE
        SELECT ecommerce.fn_pie_elemento_pie(i.elemento_id) INTO v_pie
          FROM ecommerce.pie_iconos i WHERE i.id = (p_ids ->> 0)::bigint;

        UPDATE ecommerce.pie_iconos i SET orden = t.posicion
          FROM (SELECT valor::bigint AS id, ordinalidad::integer AS posicion
                  FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS x(valor, ordinalidad)) t
         WHERE i.id = t.id AND i.deleted_at IS NULL;
    END IF;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('success', true,
        'message', CASE v_n WHEN 1 THEN 'Movido' ELSE format('%s cosas reordenadas', v_n) END,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data'));
END;
$$;

-- ============================================================================
-- LA PAPELERA
-- ============================================================================
-- De UN pie: con cuatro pies, una papelera común sería un cajón donde no se
-- sabe de cuál venía cada cosa.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_papelera_listar(p_id bigint DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    WITH cual AS (SELECT ecommerce.fn_pie_cual(p_id) AS pie_id)
    SELECT jsonb_build_object('success', true, 'message', 'Papelera del pie',
        'data', COALESCE((
            SELECT jsonb_agg(x ORDER BY x ->> 'deleted_at' DESC, x ->> 'texto')
              FROM (
                SELECT jsonb_build_object(
                           'tipo', 'columna', 'id', c.id, 'texto', c.titulo, 'detalle', NULL,
                           'deleted_at', to_char(c.deleted_at, 'YYYY-MM-DD HH24:MI:SS'),
                           'deleted_by', c.deleted_by) AS x
                  FROM ecommerce.pie_columnas c, cual
                 WHERE c.deleted_at IS NOT NULL AND c.pie_id = cual.pie_id
                UNION ALL
                SELECT jsonb_build_object(
                           'tipo', 'elemento', 'id', e.id, 'texto', e.texto,
                           'detalle', COALESCE(e.enlace, e.tipo),
                           'elemento_tipo', e.tipo,
                           'columna_id', e.columna_id,
                           'deleted_at', to_char(e.deleted_at, 'YYYY-MM-DD HH24:MI:SS'),
                           'deleted_by', e.deleted_by)
                  FROM ecommerce.pie_elementos e
                  LEFT JOIN ecommerce.pie_columnas c ON c.id = e.columna_id, cual
                 WHERE e.deleted_at IS NOT NULL
                   AND COALESCE(e.pie_id, c.pie_id) = cual.pie_id
                UNION ALL
                SELECT jsonb_build_object(
                           'tipo', 'icono', 'id', i.id,
                           'texto', COALESCE(i.red, i.imagen_alt, 'icono'),
                           'detalle', i.enlace,
                           'elemento_id', i.elemento_id,
                           'deleted_at', to_char(i.deleted_at, 'YYYY-MM-DD HH24:MI:SS'),
                           'deleted_by', i.deleted_by)
                  FROM ecommerce.pie_iconos i, cual
                 WHERE i.deleted_at IS NOT NULL
                   AND ecommerce.fn_pie_elemento_pie(i.elemento_id) = cual.pie_id
              ) t), '[]'::jsonb));
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_restaurar(
    p_tipo text, p_id bigint,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_fecha timestamptz;
    v_texto text;
    v_pie   bigint;
    v_hijos integer := 0;
BEGIN
    IF p_tipo NOT IN ('columna', 'elemento', 'icono') THEN
        RAISE EXCEPTION 'Sólo se restauran columnas, elementos o iconos' USING ERRCODE = 'P0015';
    END IF;

    PERFORM ecommerce.fn_contexto_auditoria(
        'ecommerce.pie_' || CASE p_tipo WHEN 'columna' THEN 'columnas'
                                        WHEN 'elemento' THEN 'elementos' ELSE 'iconos' END,
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_tipo = 'columna' THEN
        SELECT deleted_at, titulo, pie_id INTO v_fecha, v_texto, v_pie
          FROM ecommerce.pie_columnas WHERE id = p_id;
        IF NOT FOUND OR v_fecha IS NULL THEN
            RAISE EXCEPTION 'Esa columna no está en la papelera' USING ERRCODE = 'P0019';
        END IF;

        -- Vuelven sólo los elementos que se fueron CON ella, por la marca de
        -- tiempo: los que ya estaban borrados antes se quedan donde están.
        UPDATE ecommerce.pie_elementos
           SET deleted_at = NULL, deleted_by = NULL
         WHERE columna_id = p_id AND deleted_at = v_fecha;
        GET DIAGNOSTICS v_hijos = ROW_COUNT;

        UPDATE ecommerce.pie_columnas SET deleted_at = NULL, deleted_by = NULL WHERE id = p_id;

    ELSIF p_tipo = 'elemento' THEN
        SELECT e.deleted_at, e.texto INTO v_fecha, v_texto
          FROM ecommerce.pie_elementos e WHERE e.id = p_id;
        IF NOT FOUND OR v_fecha IS NULL THEN
            RAISE EXCEPTION 'Ese elemento no está en la papelera' USING ERRCODE = 'P0019';
        END IF;
        v_pie := ecommerce.fn_pie_elemento_pie(p_id);

        -- Un elemento cuya columna sigue en la papelera no puede volver: en el
        -- pie no hay «sin columna», se pinta DENTRO de una. Se dice, en vez de
        -- restaurarlo a un sitio que no se ve.
        IF EXISTS (SELECT 1 FROM ecommerce.pie_elementos e
                    JOIN ecommerce.pie_columnas c ON c.id = e.columna_id
                   WHERE e.id = p_id AND c.deleted_at IS NOT NULL) THEN
            RAISE EXCEPTION 'Primero hay que restaurar la columna donde iba «%»', v_texto
                  USING ERRCODE = 'P0016';
        END IF;
        -- Y UNO QUE COLGABA DE OTRO TAMPOCO, si su padre sigue borrado
        IF EXISTS (SELECT 1 FROM ecommerce.pie_elementos e
                    JOIN ecommerce.pie_elementos p ON p.id = e.padre_id
                   WHERE e.id = p_id AND p.deleted_at IS NOT NULL) THEN
            RAISE EXCEPTION 'Primero hay que restaurar el enlace del que colgaba «%»', v_texto
                  USING ERRCODE = 'P0016';
        END IF;

        -- Con su rama, la que se fue con él
        WITH RECURSIVE rama AS (
            SELECT id FROM ecommerce.pie_elementos WHERE padre_id = p_id AND deleted_at = v_fecha
            UNION ALL
            SELECT h.id FROM ecommerce.pie_elementos h JOIN rama r ON h.padre_id = r.id
             WHERE h.deleted_at = v_fecha
        )
        UPDATE ecommerce.pie_elementos
           SET deleted_at = NULL, deleted_by = NULL WHERE id IN (SELECT id FROM rama);
        GET DIAGNOSTICS v_hijos = ROW_COUNT;

        UPDATE ecommerce.pie_elementos SET deleted_at = NULL, deleted_by = NULL WHERE id = p_id;

    ELSE
        SELECT i.deleted_at, COALESCE(i.red, i.imagen_alt, 'icono'),
               ecommerce.fn_pie_elemento_pie(i.elemento_id)
          INTO v_fecha, v_texto, v_pie
          FROM ecommerce.pie_iconos i WHERE i.id = p_id;
        IF NOT FOUND OR v_fecha IS NULL THEN
            RAISE EXCEPTION 'Ese icono no está en la papelera' USING ERRCODE = 'P0019';
        END IF;

        IF EXISTS (SELECT 1 FROM ecommerce.pie_iconos i
                    JOIN ecommerce.pie_elementos e ON e.id = i.elemento_id
                   WHERE i.id = p_id AND e.deleted_at IS NOT NULL) THEN
            RAISE EXCEPTION 'Primero hay que restaurar la franja donde iba «%»', v_texto
                  USING ERRCODE = 'P0016';
        END IF;

        UPDATE ecommerce.pie_iconos SET deleted_at = NULL, deleted_by = NULL WHERE id = p_id;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_hijos > 0
                        THEN format('«%s» restaurado con %s cosas más', v_texto, v_hijos)
                        ELSE format('«%s» restaurado', v_texto) END,
        'data', (ecommerce.fn_pie_obtener(v_pie) -> 'data'));
END;
$$;

CREATE OR REPLACE FUNCTION ecommerce.fn_pie_papelera_vaciar(
    p_id bigint DEFAULT NULL,
    p_usuario_id bigint DEFAULT NULL, p_usuario_login varchar DEFAULT NULL,
    p_usuario_nombre varchar DEFAULT NULL, p_ip_address inet DEFAULT NULL,
    p_user_agent text DEFAULT NULL, p_request_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce', 'auditoria'
AS $$
DECLARE
    v_pie bigint := ecommerce.fn_pie_cual(p_id);
    v_i   integer;
    v_e   integer;
    v_c   integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.pie_columnas',
        p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    -- SÓLO LA DE ESTE PIE. Y de dentro afuera: los iconos cuelgan de un
    -- elemento, y los elementos de una columna.
    DELETE FROM ecommerce.pie_iconos i
     WHERE i.deleted_at IS NOT NULL
       AND ecommerce.fn_pie_elemento_pie(i.elemento_id) = v_pie;
    GET DIAGNOSTICS v_i = ROW_COUNT;

    -- Los hijos antes que los padres: la clave ajena apunta a esta tabla
    DELETE FROM ecommerce.pie_elementos e
     WHERE e.deleted_at IS NOT NULL AND e.padre_id IS NOT NULL
       AND COALESCE(e.pie_id, (SELECT c.pie_id FROM ecommerce.pie_columnas c
                                WHERE c.id = e.columna_id)) = v_pie;
    GET DIAGNOSTICS v_e = ROW_COUNT;

    DELETE FROM ecommerce.pie_elementos e
     WHERE e.deleted_at IS NOT NULL
       AND COALESCE(e.pie_id, (SELECT c.pie_id FROM ecommerce.pie_columnas c
                                WHERE c.id = e.columna_id)) = v_pie;
    GET DIAGNOSTICS v_c = ROW_COUNT;
    v_e := v_e + v_c;

    DELETE FROM ecommerce.pie_columnas WHERE deleted_at IS NOT NULL AND pie_id = v_pie;
    GET DIAGNOSTICS v_c = ROW_COUNT;

    RETURN jsonb_build_object('success', true,
        'message', format('Papelera del pie vaciada: %s columnas, %s elementos y %s iconos',
                          v_c, v_e, v_i),
        'data', jsonb_build_object('columnas', v_c, 'elementos', v_e, 'iconos', v_i));
END;
$$;

-- ============================================================================
-- LO QUE VE LA TIENDA
-- ============================================================================
-- Los elementos de una columna (o de la franja de derechos), ANIDADOS y ya
-- filtrados: lo que no se ve no viaja. Se llama a sí misma, porque aquí no se
-- sabe cuántos niveles hay. Es `fn_encabezado_menu_publico` para el pie.
--
-- SE QUEDA FUERA: lo apagado, lo que está fuera de sus fechas, un enlace a una
-- página oculta, un párrafo sin texto, una imagen sin fichero y una franja sin
-- iconos encendidos. Y un enlace sin dirección y sin hijos, que en la tienda
-- sería una línea que parece pinchable y no lleva a ningún sitio.
CREATE OR REPLACE FUNCTION ecommerce.fn_pie_items_publicos(
    p_columna_id bigint,
    p_pie_id bigint DEFAULT NULL,
    p_padre bigint DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'ecommerce'
AS $$
DECLARE
    v_salida jsonb := '[]'::jsonb;
    v_hijos  jsonb;
    v_fila   record;
    v_estilo jsonb;
    v_iconos jsonb;
BEGIN
    FOR v_fila IN
        SELECT e.*
          FROM ecommerce.pie_elementos e
         WHERE e.padre_id IS NOT DISTINCT FROM p_padre
           AND (CASE
                    WHEN p_padre IS NOT NULL THEN true
                    WHEN p_columna_id IS NOT NULL THEN e.columna_id = p_columna_id
                    ELSE e.pie_id = p_pie_id AND e.columna_id IS NULL
                END)
           AND e.activo AND e.deleted_at IS NULL
           -- Y DENTRO DE SUS FECHAS: un enlace de campaña se apaga solo. Sin
           -- fechas, fn_vigente dice que sí siempre.
           AND ecommerce.fn_vigente(e.desde, e.hasta)
         ORDER BY e.orden, e.id
    LOOP
        -- Lo que se le haya elegido, y sólo eso: las claves en nulo se caen y
        -- la tienda usa las suyas. Así un cambio de diseño no se encuentra
        -- veinte colores escritos a mano que nadie quiso.
        v_estilo := jsonb_strip_nulls(jsonb_build_object(
            'negrita',     CASE WHEN v_fila.negrita THEN true END,
            'cursiva',     CASE WHEN v_fila.cursiva THEN true END,
            'mayusculas',  CASE WHEN v_fila.mayusculas THEN true END,
            'tamano',      v_fila.tamano,
            'color',       v_fila.color,
            'color_icono', v_fila.color_icono));

        IF v_fila.tipo = 'enlace' THEN
            v_hijos := ecommerce.fn_pie_items_publicos(p_columna_id, p_pie_id, v_fila.id);

            -- Sin dirección que valga y sin hijos, no se pinta
            IF v_hijos = '[]'::jsonb
               AND (v_fila.enlace IS NULL
                    OR NOT ecommerce.fn_enlace_a_pagina_visible(v_fila.enlace)) THEN
                CONTINUE;
            END IF;

            v_salida := v_salida || jsonb_build_object(
                'tipo',          'enlace',
                'texto',         v_fila.texto,
                -- Si lleva a una página que ahora está oculta, se queda en
                -- texto: el que la tienda pinte un 404 es peor que no llevar
                'enlace',        CASE WHEN v_fila.enlace IS NOT NULL
                                       AND ecommerce.fn_enlace_a_pagina_visible(v_fila.enlace)
                                      THEN v_fila.enlace END,
                'icono',         v_fila.icono,
                'nueva_pestana', v_fila.nueva_pestana,
                'estilo',        v_estilo,
                'hijos',         v_hijos);

        ELSIF v_fila.tipo = 'parrafo' THEN
            IF nullif(btrim(COALESCE(v_fila.texto, '')), '') IS NULL THEN
                CONTINUE;
            END IF;
            v_salida := v_salida || jsonb_build_object(
                'tipo', 'parrafo', 'texto', v_fila.texto,
                'estilo', v_estilo, 'hijos', '[]'::jsonb);

        ELSIF v_fila.tipo = 'imagen' THEN
            IF nullif(btrim(COALESCE(v_fila.imagen, '')), '') IS NULL THEN
                CONTINUE;
            END IF;
            v_salida := v_salida || jsonb_build_object(
                'tipo', 'imagen',
                -- El nombre del fichero; la dirección la pone el controlador
                'imagen', v_fila.imagen,
                'alt',    v_fila.imagen_alt,
                'ancho',  v_fila.ancho,
                'enlace', CASE WHEN v_fila.enlace IS NOT NULL
                                 AND ecommerce.fn_enlace_a_pagina_visible(v_fila.enlace)
                                THEN v_fila.enlace END,
                'nueva_pestana', v_fila.nueva_pestana,
                'hijos', '[]'::jsonb);

        ELSE  -- iconos
            SELECT COALESCE(jsonb_agg(jsonb_build_object(
                       'red',    i.red,
                       'imagen', i.imagen,
                       'alt',    i.imagen_alt,
                       'enlace', i.enlace,
                       'nueva_pestana', i.nueva_pestana)
                   ORDER BY i.orden, i.id), '[]'::jsonb)
              INTO v_iconos
              FROM ecommerce.pie_iconos i
             WHERE i.elemento_id = v_fila.id AND i.activo AND i.deleted_at IS NULL
               -- Un logo sin fichero no se puede pintar; una red sin nombre
               -- de dibujo tampoco
               AND (CASE WHEN COALESCE(v_fila.iconos_tipo, 'redes') = 'logos'
                         THEN nullif(btrim(COALESCE(i.imagen, '')), '') IS NOT NULL
                         ELSE nullif(btrim(COALESCE(i.red, '')), '')    IS NOT NULL END);

            IF v_iconos = '[]'::jsonb THEN
                CONTINUE;
            END IF;

            v_salida := v_salida || jsonb_build_object(
                'tipo',   'iconos',
                'iconos_tipo', COALESCE(v_fila.iconos_tipo, 'redes'),
                'forma',  v_fila.forma,
                'alto',   v_fila.alto,
                'color_icono',       v_fila.color_icono,
                'color_fondo_icono', v_fila.color_fondo_icono,
                'color_contorno',    v_fila.color_contorno,
                'items',  v_iconos,
                'hijos',  '[]'::jsonb);
        END IF;
    END LOOP;

    RETURN v_salida;
END;
$$;

-- El encabezado y el pie en una sola llamada, que es lo primero que pide la
-- tienda al abrir cualquier página. Se regenera entera porque el trozo del pie
-- cambia de arriba abajo; la parte del encabezado es la que ya había.
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_publicas()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
AS $$
    WITH
    -- EL PIE QUE TOQUE HOY, no el único que había: manda el que esté en fecha
    -- y, si no hay campaña, el predeterminado. Lo decide fn_pie_vigente_id.
    cual AS (SELECT ecommerce.fn_pie_vigente_id() AS pie_id),
    pie AS (SELECT p.* FROM ecommerce.pie p, cual WHERE p.id = cual.pie_id),
    -- Una columna del pie, montada una sola vez y usada por las dos franjas
    columnas AS (
        SELECT c.zona, c.orden, c.id,
               jsonb_build_object(
                   'titulo', c.titulo,
                   'ancho',  c.ancho,
                   'imagen', CASE WHEN nullif(btrim(COALESCE(c.imagen, '')), '') IS NOT NULL
                                  THEN jsonb_build_object(
                                      'archivo',       c.imagen,
                                      'alt',           c.imagen_alt,
                                      'enlace',        c.imagen_enlace,
                                      'nueva_pestana', c.imagen_nueva_pestana)
                             END,
                   -- LOS ELEMENTOS, ANIDADOS Y YA FILTRADOS. Lo que no se ve
                   -- no viaja: ni los apagados, ni los que están fuera de sus
                   -- fechas, ni los enlaces a una página oculta.
                   'items', ecommerce.fn_pie_items_publicos(c.id, NULL)) AS grupo
          FROM ecommerce.pie_columnas c, cual
         WHERE c.pie_id = cual.pie_id AND c.activo AND c.deleted_at IS NULL
    )
    SELECT jsonb_build_array(
        jsonb_build_object(
            'clave', 'header', 'tipo', 'header', 'ubicacion', 'arriba', 'orden', 1, 'titulo', 'Header',
            'config', (SELECT config FROM ecommerce.encabezado WHERE id = ecommerce.fn_encabezado_vigente_id()),
            'logo', (SELECT logo FROM ecommerce.encabezado WHERE id = ecommerce.fn_encabezado_vigente_id()),
            'menu', ecommerce.fn_encabezado_menu_publico(ecommerce.fn_encabezado_vigente_id(), NULL),
            'grupos', '[]'::jsonb),
        jsonb_build_object(
            'clave', 'footer', 'tipo', 'footer', 'ubicacion', 'abajo', 'orden', 1, 'titulo', 'Footer',
            'config', jsonb_build_object(
                'titulo_redes',        (SELECT config ->> 'titulo_redes' FROM pie),
                'titulo_redes_estilo', (SELECT COALESCE(config -> 'titulo_redes_estilo', '{}'::jsonb) FROM pie),
                'descripcion',         (SELECT config ->> 'descripcion' FROM pie),
                -- Los derechos: el texto de la configuración y los enlaces de
                -- la derecha, que son elementos
                'barra_inferior', (SELECT COALESCE(config -> 'barra_inferior', '{}'::jsonb) FROM pie),
                'derechos', ecommerce.fn_pie_items_publicos(NULL, (SELECT id FROM pie)),
                -- LOS COLORES Y LA LETRA. En nulo = los de la tienda, que es
                -- lo normal: lo que no se tocó sigue al diseño.
                'colores', (SELECT COALESCE(config -> 'colores', '{}'::jsonb) FROM pie),
                'fuente',  (SELECT config ->> 'fuente' FROM pie),
                'redes', COALESCE((
                    SELECT jsonb_agg(jsonb_build_object(
                               'icono',  r ->> 'icono',
                               'nombre', r ->> 'nombre',
                               'enlace', r ->> 'enlace'))
                      FROM pie p, jsonb_array_elements(COALESCE(p.config -> 'redes', '[]'::jsonb)) r
                     WHERE (r -> 'activo') = 'true'::jsonb), '[]'::jsonb)),
            'menu', '[]'::jsonb,
            'grupos', COALESCE((SELECT jsonb_agg(c.grupo ORDER BY c.orden, c.id)
                                  FROM columnas c WHERE c.zona = 'arriba'), '[]'::jsonb),
            'grupos_abajo', COALESCE((SELECT jsonb_agg(c.grupo ORDER BY c.orden, c.id)
                                        FROM columnas c WHERE c.zona = 'abajo'), '[]'::jsonb))
    );
$$;

COMMIT;
