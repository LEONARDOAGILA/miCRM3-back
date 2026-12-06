-- ============================================================================
-- LOS ELEMENTOS DE UNA SECCIÓN                            (ETAPA 5, cimientos)
-- ============================================================================
-- Hasta hoy una sección tenía UN juego de ajustes y punto: lo que enseñaba
-- salía de otra pantalla (una galería, un grupo de productos, las categorías).
-- Los tipos que faltan no son así. Una cinta promocional lleva SUS frases, una
-- vitrina lleva SUS tarjetas-imagen, un banner lleva SU imagen. Eso son los
-- ELEMENTOS: filas de `ecommerce.secciones_elementos`... perdón, de
-- `ecommerce.seccion_elementos`, que es como se llamó en la etapa 1.
--
-- La tabla y la declaración (`plantilla_contenidos`, y los campos con
-- `contenido_id`) SE CREARON EN LA ETAPA 1 y llevan desde entonces vacías
-- esperando esto. Aquí va lo que les faltaba: cómo se escriben, cómo se leen y
-- cómo viajan a la tienda.
--
-- ----------------------------------------------------------------------------
-- LAS TRES PIEZAS QUE TRAE ESTE FICHERO
-- ----------------------------------------------------------------------------
-- 1. UN VALIDADOR QUE SIRVE PARA LOS DOS. Los ajustes de la sección y los de
--    un elemento se validan EXACTAMENTE IGUAL —mismo tipo, mismo largo, misma
--    lista de opciones—, sólo cambia de qué fila de `plantilla_campos` salen.
--    Así que `fn_secciones_valores_validar` se queda como la cara pública de
--    una función nueva que recibe también el contenido. Copiarla habría dejado
--    dos sitios donde arreglar el mismo mensaje de error.
--
-- 2. LOS AJUSTES RESUELTOS, DE GOLPE (`fn_seccion_ajustes`). Las ocho
--    secciones de hoy viajan a la tienda con los campos escritos a mano, uno a
--    uno, en `fn_cuerpo_publico`. Con doce tipos más y trescientos campos eso
--    serían trescientas líneas que hay que tocar cada vez que el catálogo
--    cambia —justo lo que el motor venía a quitar—. Los tipos nuevos viajan
--    con un `ajustes` que ya trae TODOS sus campos resueltos (lo guardado o,
--    si no, el de fábrica) Y CON SU TIPO: un entero llega como número y un
--    booleano como sí/no, no como texto.
--
--    LAS OCHO DE SIEMPRE NO CAMBIAN. Su forma es el contrato que la tienda ya
--    sabe leer y que la etapa 2 demostró byte a byte; tocarlo ahora sería
--    rehacer esa prueba sin ganar nada.
--
-- 3. EL CRUD DE LOS ELEMENTOS, con sus topes: un contenido dice cuántos
--    admite (`minimo`, `maximo`) y aquí no se pasa de ahí.
--
-- ----------------------------------------------------------------------------
-- LA COLUMNA `producto_id` DE UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- La sección «Producto en 360°» enseña UN producto concreto, el que tenga sus
-- 36 fotos en `ecommerce.productos_360`. Va como columna con su clave foránea,
-- por lo mismo que `galeria_id` y `grupo_id`: dentro del jsonb sería un número
-- suelto que nadie comprueba, y el día que se borre el producto la sección
-- apuntaría al vacío.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_seccion_elementos_crud.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LO QUE LE FALTA AL MODELO
-- ----------------------------------------------------------------------------

-- El producto del giro 360
ALTER TABLE ecommerce.secciones
    ADD COLUMN IF NOT EXISTS producto_id bigint;

DO $fk$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conname = 'secciones_producto_id_fkey'
                      AND conrelid = 'ecommerce.secciones'::regclass) THEN
        ALTER TABLE ecommerce.secciones
            ADD CONSTRAINT secciones_producto_id_fkey
            FOREIGN KEY (producto_id) REFERENCES inventarios.productos (id);
    END IF;
END;
$fk$;

COMMENT ON COLUMN ecommerce.secciones.producto_id IS
    'El producto de una sección «Producto en 360°». Sus fotos están en ecommerce.productos_360.';

-- Una fuente más: el producto con giro. Las otras seis siguen igual.
ALTER TABLE ecommerce.plantillas DROP CONSTRAINT IF EXISTS plantillas_fuente_check;
ALTER TABLE ecommerce.plantillas ADD CONSTRAINT plantillas_fuente_check
    CHECK (fuente IN ('galeria', 'grupo', 'categorias', 'marcas', 'catalogo',
                      'producto360', 'propio'));

-- Los elementos de una sección tienen que poder ordenarse y recorrerse rápido
DROP INDEX IF EXISTS ecommerce.ix_seccion_elementos_orden;
CREATE INDEX ix_seccion_elementos_orden
    ON ecommerce.seccion_elementos (seccion_id, contenido_id, orden, id);


-- ----------------------------------------------------------------------------
-- 2. EL VALIDADOR, AHORA PARA LOS DOS
-- ----------------------------------------------------------------------------
-- `p_contenido_id` NULL = los ajustes de la sección (los campos sueltos de la
-- plantilla); con un número = los de un elemento de ese contenido.
--
-- Es el mismo cuerpo que tenía `fn_secciones_valores_validar` desde la etapa 3,
-- con el `WHERE` parametrizado y nada más. La de antes se queda como una línea
-- que llama a ésta, para no tocar las ocho funciones que ya la usan.
-- ----------------------------------------------------------------------------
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

            -- EL TEXTO CON FORMATO Y LOS ÍCONOS VIAJAN ENTEROS. Son objetos
            -- con su propia forma ({texto, marcas} y una lista de íconos) que
            -- arma y lee la pantalla; la base guarda y devuelve, y lo único
            -- que comprueba es que sea un objeto o una lista y no un texto
            -- suelto, que sería un guardado a medias pasando por bueno.
            WHEN 'texto_formato', 'iconos', 'galeria', 'grupo' THEN
                IF v_campo.tipo IN ('texto_formato', 'iconos')
                   AND jsonb_typeof(p_valores -> v_campo.clave) NOT IN ('object', 'array') THEN
                    RAISE EXCEPTION '%: llegó un valor suelto donde va un bloque con formato',
                          v_campo.etiqueta USING ERRCODE = 'P0015';
                END IF;
                v_salida := v_salida || jsonb_build_object(v_campo.clave,
                                p_valores -> v_campo.clave);

            ELSE
                RAISE EXCEPTION 'El catálogo tiene un ajuste de tipo «%» que nadie sabe validar (%)',
                      v_campo.tipo, v_campo.clave USING ERRCODE = 'P0015';
        END CASE;
    END LOOP;

    -- Abrir en otra pestaña sólo tiene sentido si el enlace sale del sitio.
    -- Hay dos parejas con ese trato: la imagen de una sección de productos y
    -- el enlace suelto de un elemento (una tarjeta-imagen, una imagen del
    -- banner). La regla es la misma, sólo cambia cómo se llaman.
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

COMMENT ON FUNCTION ecommerce.fn_campos_valores_validar(bigint, bigint, jsonb) IS
    'Valida unos valores contra los campos de una plantilla: con contenido_id NULL los de la sección, con un número los de un elemento de ese contenido.';


-- La de siempre, ahora una línea. Las ocho funciones que la llaman no se enteran.
CREATE OR REPLACE FUNCTION ecommerce.fn_secciones_valores_validar(
    p_plantilla_id bigint,
    p_valores      jsonb
) RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT ecommerce.fn_campos_valores_validar(p_plantilla_id, NULL, p_valores);
$fn$;


-- ----------------------------------------------------------------------------
-- 3. LO QUE VALE UN CAMPO DE UN ELEMENTO
-- ----------------------------------------------------------------------------
-- La hermana de `fn_campo_valor`, que sólo mira los campos sueltos de la
-- plantilla. Aquí el campo se busca por su contenido.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_campo_valor_elemento(
    p_valores      jsonb,
    p_contenido_id bigint,
    p_clave        text
) RETURNS text
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(
        nullif(btrim(COALESCE(p_valores ->> p_clave, '')), ''),
        (SELECT nullif(btrim(COALESCE(c.defecto, '')), '')
           FROM ecommerce.plantilla_campos c
          WHERE c.contenido_id = p_contenido_id AND c.clave = p_clave));
$fn$;


-- ----------------------------------------------------------------------------
-- 4. TODOS LOS AJUSTES RESUELTOS, Y CON SU TIPO
-- ----------------------------------------------------------------------------
-- Esto es lo que se lleva la tienda de los tipos nuevos: un objeto con TODOS
-- los campos de la plantilla, cada uno con lo guardado o, si no se tocó, con
-- su valor de fábrica.
--
-- CADA UNO CON SU TIPO DE JSON, no todos como texto. Un `entero` llega como
-- número y un `booleano` como true/false, porque al otro lado hay un
-- `[style.width.px]` y un `@if`: con «"28"» y «"true"» la tienda tendría que
-- convertir a mano campo por campo, y es justo lo que se intenta evitar.
--
-- `texto_formato` e `iconos` salen como vienen (son objetos), y lo que no
-- tenga valor ni defecto sale como `null` —presente y vacío—, que es
-- distinto de que el campo no exista.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_valor_tipado(
    p_valores jsonb,
    p_campo   ecommerce.plantilla_campos
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_crudo jsonb := p_valores -> p_campo.clave;
    v_texto text;
BEGIN
    -- Los que viajan enteros no se tocan: si no hay valor, el defecto no
    -- aplica (un bloque con formato no tiene valor de fábrica razonable).
    IF p_campo.tipo IN ('texto_formato', 'iconos') THEN
        RETURN COALESCE(v_crudo, 'null'::jsonb);
    END IF;

    v_texto := ecommerce.fn_campo_valor(p_valores, p_campo.plantilla_id, p_campo.clave);

    -- El booleano no puede pasar por `fn_campo_valor`: ahí un `false` guardado
    -- se leería como «vacío» y saldría el defecto, que puede ser `true`. O sea,
    -- apagar la palanca no habría servido de nada.
    IF p_campo.tipo = 'booleano' THEN
        IF jsonb_typeof(v_crudo) = 'boolean' THEN
            RETURN v_crudo;
        END IF;
        RETURN to_jsonb(lower(COALESCE(nullif(btrim(COALESCE(p_valores ->> p_campo.clave, '')), ''),
                                       p_campo.defecto, 'false')) = 'true');
    END IF;

    IF v_texto IS NULL THEN
        RETURN 'null'::jsonb;
    END IF;

    IF p_campo.tipo = 'entero' THEN
        RETURN to_jsonb(v_texto::integer);
    END IF;

    RETURN to_jsonb(v_texto);
END;
$fn$;


CREATE OR REPLACE FUNCTION ecommerce.fn_seccion_ajustes(
    p_valores      jsonb,
    p_plantilla_id bigint
) RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(jsonb_object_agg(c.clave, ecommerce.fn_valor_tipado(p_valores, c)), '{}'::jsonb)
      FROM ecommerce.plantilla_campos c
     WHERE c.plantilla_id = p_plantilla_id
       AND c.contenido_id IS NULL;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_seccion_ajustes(jsonb, bigint) IS
    'TODOS los ajustes de una sección resueltos y con su tipo de json. Es lo que se llevan los tipos nuevos a la tienda, en vez de escribir campo por campo en fn_cuerpo_publico.';


-- ----------------------------------------------------------------------------
-- 5. LOS ELEMENTOS DE UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- Para la PANTALLA: con el id de cada uno, su contenido y sus valores crudos
-- (la pantalla ya sabe el defecto, que viene en la plantilla).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_elementos_json(p_seccion_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', e.id,
               'contenido_id', e.contenido_id,
               'contenido', k.clave,
               'orden', e.orden,
               'imagen', e.imagen,
               'imagen_movil', e.imagen_movil,
               'grupo_id', e.grupo_id,
               'producto_id', e.producto_id,
               'valores', e.valores)
           ORDER BY k.orden, k.id, e.orden, e.id), '[]'::jsonb)
      FROM ecommerce.seccion_elementos e
      JOIN ecommerce.plantilla_contenidos k ON k.id = e.contenido_id
     WHERE e.seccion_id = p_seccion_id;
$fn$;


-- La hermana de `fn_valor_tipado` para los campos de un elemento: el defecto
-- se busca por contenido, no por plantilla.
CREATE OR REPLACE FUNCTION ecommerce.fn_valor_tipado_elemento(
    p_valores jsonb,
    p_campo   ecommerce.plantilla_campos
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $fn$
DECLARE
    v_crudo jsonb := p_valores -> p_campo.clave;
    v_texto text;
BEGIN
    IF p_campo.tipo IN ('texto_formato', 'iconos') THEN
        RETURN COALESCE(v_crudo, 'null'::jsonb);
    END IF;

    IF p_campo.tipo = 'booleano' THEN
        IF jsonb_typeof(v_crudo) = 'boolean' THEN
            RETURN v_crudo;
        END IF;
        RETURN to_jsonb(lower(COALESCE(nullif(btrim(COALESCE(p_valores ->> p_campo.clave, '')), ''),
                                       p_campo.defecto, 'false')) = 'true');
    END IF;

    v_texto := ecommerce.fn_campo_valor_elemento(p_valores, p_campo.contenido_id, p_campo.clave);

    IF v_texto IS NULL THEN
        RETURN 'null'::jsonb;
    END IF;

    IF p_campo.tipo = 'entero' THEN
        RETURN to_jsonb(v_texto::integer);
    END IF;

    RETURN to_jsonb(v_texto);
END;
$fn$;


-- Para la TIENDA: agrupados por la clave de su contenido, con los valores ya
-- resueltos. `{"imagenes": [...], "logos": [...]}` — que es como los pide un
-- `@for` del otro lado.
CREATE OR REPLACE FUNCTION ecommerce.fn_elementos_publicos(p_seccion_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(jsonb_object_agg(x.clave, x.lista), '{}'::jsonb)
      FROM (
        SELECT k.clave,
               jsonb_agg(jsonb_build_object(
                   'id', e.id,
                   'imagen', e.imagen,
                   'imagen_movil', e.imagen_movil,
                   'producto_id', e.producto_id,
                   'grupo_id', e.grupo_id)
                   || COALESCE((
                        SELECT jsonb_object_agg(c.clave, ecommerce.fn_valor_tipado_elemento(e.valores, c))
                          FROM ecommerce.plantilla_campos c
                         WHERE c.contenido_id = k.id), '{}'::jsonb)
                   ORDER BY e.orden, e.id) AS lista
          FROM ecommerce.plantilla_contenidos k
          JOIN ecommerce.seccion_elementos e ON e.contenido_id = k.id AND e.seccion_id = p_seccion_id
         GROUP BY k.clave
      ) x;
$fn$;


-- ----------------------------------------------------------------------------
-- 6. AÑADIR UN ELEMENTO
-- ----------------------------------------------------------------------------
-- NACE AL FINAL DE SU CONTENIDO. Los topes son los del catálogo: si el
-- contenido dice `maximo = 10`, el undécimo no entra y lo dice con su número,
-- no con un «error en el servidor».
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_elemento_crear(
    p_seccion_id     bigint,
    p_contenido_id   bigint,
    p_json           jsonb              DEFAULT '{}'::jsonb,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_plantilla  bigint;
    v_contenido  record;
    v_cuantos    integer;
    v_valores    jsonb;
    v_imagen     text;
    v_imagen_mov text;
    v_producto   bigint;
    v_grupo      bigint;
    v_id         bigint;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.seccion_elementos',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT s.plantilla_id INTO v_plantilla
      FROM ecommerce.secciones s WHERE s.id = p_seccion_id AND s.deleted_at IS NULL;

    IF v_plantilla IS NULL THEN
        RAISE EXCEPTION 'La sección no existe o está en la papelera.' USING ERRCODE = 'P0013';
    END IF;

    SELECT k.* INTO v_contenido
      FROM ecommerce.plantilla_contenidos k
     WHERE k.id = p_contenido_id AND k.plantilla_id = v_plantilla;

    IF v_contenido IS NULL THEN
        RAISE EXCEPTION 'Este tipo de sección no lleva ese contenido.' USING ERRCODE = 'P0015';
    END IF;

    SELECT count(*) INTO v_cuantos
      FROM ecommerce.seccion_elementos
     WHERE seccion_id = p_seccion_id AND contenido_id = p_contenido_id;

    IF v_contenido.maximo IS NOT NULL AND v_cuantos >= v_contenido.maximo THEN
        RAISE EXCEPTION '%: no caben más de %.', v_contenido.etiqueta, v_contenido.maximo
              USING ERRCODE = 'P0019';
    END IF;

    v_valores    := ecommerce.fn_campos_valores_validar(v_plantilla, p_contenido_id,
                        COALESCE(p_json -> 'valores', '{}'::jsonb));
    v_imagen     := ecommerce.fn_validar_fichero_imagen(p_json ->> 'imagen', v_contenido.etiqueta, false);
    v_imagen_mov := ecommerce.fn_validar_fichero_imagen(p_json ->> 'imagen_movil',
                        v_contenido.etiqueta || ' (celular)', false);
    v_producto   := nullif(p_json ->> 'producto_id', '')::bigint;
    v_grupo      := nullif(p_json ->> 'grupo_id', '')::bigint;

    -- LA DE CELULAR NO VA SOLA, igual que el fondo de una página: es un
    -- reemplazo de la de PC, y sin ella no habría nada que reemplazar.
    IF v_imagen_mov IS NOT NULL AND v_imagen IS NULL THEN
        RAISE EXCEPTION '%: la imagen de celular reemplaza a la de PC, y no hay ninguna.',
              v_contenido.etiqueta USING ERRCODE = 'P0015';
    END IF;

    INSERT INTO ecommerce.seccion_elementos
           (seccion_id, contenido_id, orden, imagen, imagen_movil, grupo_id, producto_id, valores)
    VALUES (p_seccion_id, p_contenido_id, v_cuantos + 1,
            v_imagen, v_imagen_mov, v_grupo, v_producto, v_valores)
    RETURNING id INTO v_id;

    RETURN jsonb_build_object('success', true, 'message', 'Elemento añadido.',
                              'data', jsonb_build_object('id', v_id,
                                                         'elementos', ecommerce.fn_elementos_json(p_seccion_id)));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7. GUARDAR UN ELEMENTO
-- ----------------------------------------------------------------------------
-- Los valores, el producto y el grupo. LA IMAGEN NO: va por su propia puerta
-- (`fn_elemento_imagen`), por lo mismo que el fondo de una página —ésta
-- escribe la fila entera y un guardado normal, que no lleva fichero, la
-- borraría—.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_elemento_guardar(
    p_id             bigint,
    p_json           jsonb,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_el        record;
    v_plantilla bigint;
    v_valores   jsonb;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.seccion_elementos',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT e.*, s.plantilla_id INTO v_el
      FROM ecommerce.seccion_elementos e
      JOIN ecommerce.secciones s ON s.id = e.seccion_id AND s.deleted_at IS NULL
     WHERE e.id = p_id;

    IF v_el IS NULL THEN
        RAISE EXCEPTION 'El elemento no existe.' USING ERRCODE = 'P0013';
    END IF;

    v_valores := ecommerce.fn_campos_valores_validar(v_el.plantilla_id, v_el.contenido_id,
                     COALESCE(p_json -> 'valores', '{}'::jsonb));

    UPDATE ecommerce.seccion_elementos
       SET valores     = v_valores,
           producto_id = CASE WHEN p_json ? 'producto_id'
                              THEN nullif(p_json ->> 'producto_id', '')::bigint
                              ELSE producto_id END,
           grupo_id    = CASE WHEN p_json ? 'grupo_id'
                              THEN nullif(p_json ->> 'grupo_id', '')::bigint
                              ELSE grupo_id END
     WHERE id = p_id;

    RETURN jsonb_build_object('success', true, 'message', 'Elemento guardado.',
                              'data', jsonb_build_object('id', p_id,
                                                         'elementos', ecommerce.fn_elementos_json(v_el.seccion_id)));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 8. LA IMAGEN DE UN ELEMENTO
-- ----------------------------------------------------------------------------
-- `p_cual` es 'pc' o 'movil'. Devuelve el fichero que quedó suelto, como todo
-- lo que escribe imágenes aquí.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_elemento_imagen(
    p_id             bigint,
    p_cual           text,
    p_imagen         text,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_cual    text;
    v_imagen  text;
    v_el      record;
    v_sueltas jsonb := '[]'::jsonb;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.seccion_elementos',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    v_cual   := ecommerce.fn_validar_opcion(p_cual, ARRAY['pc', 'movil'], 'La imagen');
    v_imagen := ecommerce.fn_validar_fichero_imagen(p_imagen, 'La imagen', false);

    SELECT e.* INTO v_el
      FROM ecommerce.seccion_elementos e
      JOIN ecommerce.secciones s ON s.id = e.seccion_id AND s.deleted_at IS NULL
     WHERE e.id = p_id;

    IF v_el IS NULL THEN
        RAISE EXCEPTION 'El elemento no existe.' USING ERRCODE = 'P0013';
    END IF;

    IF v_cual = 'pc' THEN
        IF v_el.imagen IS NOT NULL AND v_el.imagen IS DISTINCT FROM v_imagen THEN
            v_sueltas := v_sueltas || to_jsonb(v_el.imagen);
        END IF;
        -- Quitar la de PC se lleva la de celular: sola no significa nada
        IF v_imagen IS NULL AND v_el.imagen_movil IS NOT NULL THEN
            v_sueltas := v_sueltas || to_jsonb(v_el.imagen_movil);
        END IF;
        UPDATE ecommerce.seccion_elementos
           SET imagen       = v_imagen,
               imagen_movil = CASE WHEN v_imagen IS NULL THEN NULL ELSE imagen_movil END
         WHERE id = p_id;
    ELSE
        IF v_imagen IS NOT NULL AND v_el.imagen IS NULL THEN
            RAISE EXCEPTION 'La imagen de celular reemplaza a la de PC, y no hay ninguna.'
                  USING ERRCODE = 'P0015';
        END IF;
        IF v_el.imagen_movil IS NOT NULL AND v_el.imagen_movil IS DISTINCT FROM v_imagen THEN
            v_sueltas := v_sueltas || to_jsonb(v_el.imagen_movil);
        END IF;
        UPDATE ecommerce.seccion_elementos SET imagen_movil = v_imagen WHERE id = p_id;
    END IF;

    RETURN jsonb_build_object('success', true,
        'message', CASE WHEN v_imagen IS NULL THEN 'Imagen quitada.' ELSE 'Imagen guardada.' END,
        'data', jsonb_build_object('id', p_id, 'sueltas', v_sueltas,
                                   'elementos', ecommerce.fn_elementos_json(v_el.seccion_id)));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 9. ORDENAR Y BORRAR
-- ----------------------------------------------------------------------------
-- Llega la lista de ids EN EL ORDEN NUEVO, de un solo contenido. Tienen que
-- ser todos los de ese contenido y de esa sección: con una lista a medias, los
-- que faltan se quedarían con un orden viejo que ya usa otro.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_elementos_ordenar(
    p_seccion_id     bigint,
    p_contenido_id   bigint,
    p_ids            jsonb,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_llegaron integer;
    v_hay      integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.seccion_elementos',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_ids IS NULL OR jsonb_typeof(p_ids) <> 'array' THEN
        RAISE EXCEPTION 'Hace falta la lista de elementos en el orden nuevo.' USING ERRCODE = 'P0015';
    END IF;

    v_llegaron := jsonb_array_length(p_ids);

    SELECT count(*) INTO v_hay
      FROM ecommerce.seccion_elementos
     WHERE seccion_id = p_seccion_id AND contenido_id = p_contenido_id;

    IF v_llegaron <> v_hay THEN
        RAISE EXCEPTION 'Llegaron % elementos y hay %. Ordenar no quita ni añade.',
              v_llegaron, v_hay USING ERRCODE = 'P0015';
    END IF;

    UPDATE ecommerce.seccion_elementos e
       SET orden = t.n::integer
      FROM jsonb_array_elements_text(p_ids) WITH ORDINALITY AS t(x, n)
     WHERE e.id = t.x::bigint
       AND e.seccion_id = p_seccion_id
       AND e.contenido_id = p_contenido_id;

    -- Si alguno de los ids no era de aquí, el UPDATE lo saltó y quedan
    -- posiciones repetidas. Se mira en vez de confiar.
    IF EXISTS (SELECT 1 FROM ecommerce.seccion_elementos
                WHERE seccion_id = p_seccion_id AND contenido_id = p_contenido_id
                GROUP BY orden HAVING count(*) > 1) THEN
        RAISE EXCEPTION 'Alguno de los elementos no es de esta sección.' USING ERRCODE = 'P0015';
    END IF;

    RETURN jsonb_build_object('success', true, 'message', 'Orden guardado.',
                              'data', jsonb_build_object('elementos', ecommerce.fn_elementos_json(p_seccion_id)));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- Borrar de verdad, sin papelera: un elemento es un trozo de la sección, no un
-- registro con vida propia. Devuelve sus ficheros para que PHP los borre.
CREATE OR REPLACE FUNCTION ecommerce.fn_elemento_eliminar(
    p_id             bigint,
    p_usuario_id     bigint             DEFAULT NULL,
    p_usuario_login  character varying  DEFAULT NULL,
    p_usuario_nombre character varying  DEFAULT NULL,
    p_ip_address     inet               DEFAULT NULL,
    p_user_agent     text               DEFAULT NULL,
    p_request_id     uuid               DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_el      record;
    v_min     integer;
    v_etiq    text;
    v_cuantos integer;
    v_sueltas jsonb := '[]'::jsonb;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.seccion_elementos',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    SELECT e.* INTO v_el
      FROM ecommerce.seccion_elementos e
      JOIN ecommerce.secciones s ON s.id = e.seccion_id AND s.deleted_at IS NULL
     WHERE e.id = p_id;

    IF v_el IS NULL THEN
        RAISE EXCEPTION 'El elemento no existe.' USING ERRCODE = 'P0013';
    END IF;

    SELECT k.minimo, k.etiqueta INTO v_min, v_etiq
      FROM ecommerce.plantilla_contenidos k WHERE k.id = v_el.contenido_id;

    SELECT count(*) INTO v_cuantos
      FROM ecommerce.seccion_elementos
     WHERE seccion_id = v_el.seccion_id AND contenido_id = v_el.contenido_id;

    -- EL MÍNIMO SE AVISA PERO NO SE IMPIDE. Quitar el penúltimo para poner
    -- otro es lo normal; lo que el mínimo decide es si la sección se puede
    -- ENSEÑAR, y de eso se encarga `fn_secciones_falta` al encenderla.
    IF v_el.imagen IS NOT NULL THEN
        v_sueltas := v_sueltas || to_jsonb(v_el.imagen);
    END IF;
    IF v_el.imagen_movil IS NOT NULL THEN
        v_sueltas := v_sueltas || to_jsonb(v_el.imagen_movil);
    END IF;

    DELETE FROM ecommerce.seccion_elementos WHERE id = p_id;

    -- Y los que quedan, numerados otra vez del 1 en adelante
    WITH nuevo AS (
        SELECT id, row_number() OVER (ORDER BY orden, id) AS n
          FROM ecommerce.seccion_elementos
         WHERE seccion_id = v_el.seccion_id AND contenido_id = v_el.contenido_id)
    UPDATE ecommerce.seccion_elementos e
       SET orden = nuevo.n
      FROM nuevo WHERE e.id = nuevo.id AND e.orden <> nuevo.n;

    RETURN jsonb_build_object('success', true, 'message', 'Elemento borrado.',
        'data', jsonb_build_object(
            'sueltas', v_sueltas,
            'quedan', v_cuantos - 1,
            'minimo', v_min,
            'aviso', CASE WHEN v_min IS NOT NULL AND v_cuantos - 1 < v_min
                          THEN v_etiq || ': hacen falta al menos ' || v_min ||
                               ' para que la sección se pueda enseñar.'
                          ELSE NULL END,
            'elementos', ecommerce.fn_elementos_json(v_el.seccion_id)));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 10. LOS FICHEROS DE UNA SECCIÓN QUE SE VA
-- ----------------------------------------------------------------------------
-- Al vaciar la papelera de secciones hay que borrar del disco las imágenes de
-- sus elementos. Las de una GALERÍA no: ésas se eligen de la biblioteca
-- compartida y pueden estar en otras diez partes.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_elementos_ficheros(p_seccion_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(jsonb_agg(f), '[]'::jsonb)
      FROM (SELECT imagen AS f FROM ecommerce.seccion_elementos
             WHERE seccion_id = p_seccion_id AND imagen IS NOT NULL
             UNION ALL
            SELECT imagen_movil FROM ecommerce.seccion_elementos
             WHERE seccion_id = p_seccion_id AND imagen_movil IS NOT NULL) t;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta    text[] := ARRAY[]::text[];
    v_pla      bigint;
    v_cont     bigint;
    v_cuerpo   bigint;
    v_sec      bigint;
    v_json     jsonb;
    v_el1      bigint;
    v_el2      bigint;
    v_int      integer;
BEGIN
    -- ---------- Un banco de pruebas propio, que se deshace al final ----------
    -- SE CREA UNA PLANTILLA ZZ en vez de usar una de verdad: así los topes, los
    -- tipos de campo y los errores se prueban con lo que hace falta probar, y
    -- no con lo que casualmente tenga el catálogo.
    INSERT INTO ecommerce.plantillas (codigo, nombre, descripcion, alcance, fuente, orden, activo)
    VALUES ('zz_prueba_elementos', 'ZZ prueba', 'ZZ', 'seccion', 'propio', 999, false)
    RETURNING id INTO v_pla;

    INSERT INTO ecommerce.plantilla_campos (plantilla_id, clave, etiqueta, tipo, opciones, defecto, orden)
    VALUES (v_pla, 'alto', 'Alto', 'opcion',
            ARRAY['compacta','normal','amplia','extra'], 'normal', 1);

    INSERT INTO ecommerce.plantilla_campos (plantilla_id, clave, etiqueta, tipo, minimo, maximo, defecto, orden)
    VALUES (v_pla, 'relleno', 'Relleno', 'entero', 0, 40, '10', 2);

    INSERT INTO ecommerce.plantilla_campos (plantilla_id, clave, etiqueta, tipo, defecto, orden)
    VALUES (v_pla, 'pausar', 'Pausar', 'booleano', 'true', 3);

    INSERT INTO ecommerce.plantilla_contenidos (plantilla_id, clave, etiqueta, tipo, minimo, maximo, orden)
    VALUES (v_pla, 'piezas', 'Piezas', 'pieza', 1, 2, 1)
    RETURNING id INTO v_cont;

    INSERT INTO ecommerce.plantilla_campos (plantilla_id, contenido_id, pieza, clave, etiqueta, tipo, largo_maximo, orden)
    VALUES (v_pla, v_cont, 'pieza', 'frase', 'Frase', 'texto', 50, 1);
    INSERT INTO ecommerce.plantilla_campos (plantilla_id, contenido_id, pieza, clave, etiqueta, tipo, defecto, orden)
    VALUES (v_pla, v_cont, 'pieza', 'color', 'Color', 'color', '#ffffff', 2);

    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE deleted_at IS NULL ORDER BY id LIMIT 1;

    INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, visible)
    VALUES (v_cuerpo, v_pla, 'ZZ sección de prueba', 999, false)
    RETURNING id INTO v_sec;

    -- ---------- Los ajustes salen TODOS, y con su tipo ----------
    v_json := ecommerce.fn_seccion_ajustes('{"relleno": 25}'::jsonb, v_pla);

    IF jsonb_typeof(v_json -> 'relleno') <> 'number' THEN
        v_falta := array_append(v_falta, 'un entero no salió como número, salió como ' ||
                                         jsonb_typeof(v_json -> 'relleno'));
    ELSIF (v_json ->> 'relleno')::integer <> 25 THEN
        v_falta := array_append(v_falta, 'el entero guardado no es el que salió');
    END IF;

    IF jsonb_typeof(v_json -> 'pausar') <> 'boolean' THEN
        v_falta := array_append(v_falta, 'un booleano no salió como sí/no');
    ELSIF NOT (v_json -> 'pausar')::boolean THEN
        v_falta := array_append(v_falta, 'el defecto «true» de un booleano no llegó');
    END IF;

    IF (v_json ->> 'alto') <> 'normal' THEN
        v_falta := array_append(v_falta, 'el valor de fábrica de una opción no llegó');
    END IF;

    -- ESTO ES LO QUE SE ESCAPABA ANTES: un `false` guardado tiene que ganarle
    -- al defecto `true`. Por el camino de `fn_campo_valor` se leería como
    -- vacío y saldría `true`, o sea: apagar la palanca no habría servido.
    v_json := ecommerce.fn_seccion_ajustes('{"pausar": false}'::jsonb, v_pla);
    IF (v_json -> 'pausar')::boolean THEN
        v_falta := array_append(v_falta, 'un «no» guardado se perdió y salió el «sí» de fábrica');
    END IF;

    -- ---------- Un elemento ----------
    v_json := ecommerce.fn_elemento_crear(v_sec, v_cont,
                  '{"valores": {"frase": "ZZ hola"}}'::jsonb, 1, 'ZZPRUEBA');
    IF NOT (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'no dejó crear un elemento: ' || (v_json ->> 'message'));
    END IF;
    v_el1 := (v_json -> 'data' ->> 'id')::bigint;

    v_json := ecommerce.fn_elemento_crear(v_sec, v_cont,
                  '{"valores": {"frase": "ZZ adios"}}'::jsonb, 1, 'ZZPRUEBA');
    v_el2 := (v_json -> 'data' ->> 'id')::bigint;

    -- ---------- El tope del contenido se respeta ----------
    v_json := ecommerce.fn_elemento_crear(v_sec, v_cont, '{}'::jsonb, 1, 'ZZPRUEBA');
    IF (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'aceptó un tercer elemento cuando el tope son 2');
    END IF;

    -- ---------- Un ajuste que no existe se rechaza con su nombre ----------
    v_json := ecommerce.fn_elemento_guardar(v_el1, '{"valores": {"arcoiris": "si"}}'::jsonb, 1, 'ZZPRUEBA');
    IF (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'aceptó un ajuste que el elemento no tiene');
    ELSIF (v_json ->> 'message') NOT LIKE '%arcoiris%' THEN
        v_falta := array_append(v_falta, 'el error no dice qué ajuste sobraba');
    END IF;

    -- ---------- Y uno demasiado largo, también ----------
    v_json := ecommerce.fn_elemento_guardar(v_el1,
                  jsonb_build_object('valores', jsonb_build_object('frase', repeat('x', 60))), 1, 'ZZPRUEBA');
    IF (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'aceptó una frase más larga que el máximo del campo');
    END IF;

    -- ---------- Los públicos salen agrupados y con el defecto puesto ----------
    v_json := ecommerce.fn_elementos_publicos(v_sec);
    IF v_json -> 'piezas' IS NULL OR jsonb_array_length(v_json -> 'piezas') <> 2 THEN
        v_falta := array_append(v_falta, 'los elementos públicos no salieron agrupados por contenido');
    ELSIF (v_json -> 'piezas' -> 0 ->> 'color') <> '#ffffff' THEN
        v_falta := array_append(v_falta, 'el color de fábrica de un elemento no llegó a la tienda');
    ELSIF (v_json -> 'piezas' -> 0 ->> 'frase') <> 'ZZ hola' THEN
        v_falta := array_append(v_falta, 'las piezas no salieron en orden');
    END IF;

    -- ---------- Ordenar ----------
    v_json := ecommerce.fn_elementos_ordenar(v_sec, v_cont,
                  jsonb_build_array(v_el2, v_el1), 1, 'ZZPRUEBA');
    IF NOT (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'no dejó ordenar: ' || (v_json ->> 'message'));
    ELSIF (ecommerce.fn_elementos_publicos(v_sec) -> 'piezas' -> 0 ->> 'frase') <> 'ZZ adios' THEN
        v_falta := array_append(v_falta, 'ordenó pero el primero no es el que tocaba');
    END IF;

    -- ---------- Ordenar con una lista corta NO ----------
    v_json := ecommerce.fn_elementos_ordenar(v_sec, v_cont, jsonb_build_array(v_el1), 1, 'ZZPRUEBA');
    IF (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'ordenar aceptó una lista a medias');
    END IF;

    -- ---------- La de celular no va sola ----------
    v_json := ecommerce.fn_elemento_imagen(v_el1, 'movil', 'zz_movil.webp', 1, 'ZZPRUEBA');
    IF (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'aceptó una imagen de celular sin la de PC');
    END IF;

    v_json := ecommerce.fn_elemento_imagen(v_el1, 'pc', 'zz_pc.webp', 1, 'ZZPRUEBA');
    IF NOT (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'no dejó poner la imagen de PC: ' || (v_json ->> 'message'));
    END IF;

    v_json := ecommerce.fn_elemento_imagen(v_el1, 'movil', 'zz_movil.webp', 1, 'ZZPRUEBA');
    IF NOT (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'no dejó poner la de celular habiendo la de PC');
    END IF;

    -- ---------- Y quitar la de PC se lleva la de celular ----------
    v_json := ecommerce.fn_elemento_imagen(v_el1, 'pc', NULL, 1, 'ZZPRUEBA');
    IF jsonb_array_length(v_json -> 'data' -> 'sueltas') <> 2 THEN
        v_falta := array_append(v_falta,
            'al quitar la de PC no devolvió las dos como sueltas, devolvió ' ||
            (v_json -> 'data' -> 'sueltas')::text);
    END IF;
    IF (SELECT imagen_movil FROM ecommerce.seccion_elementos WHERE id = v_el1) IS NOT NULL THEN
        v_falta := array_append(v_falta, 'la de celular se quedó sin la de PC');
    END IF;

    -- ---------- Borrar renumera a los que quedan ----------
    v_json := ecommerce.fn_elemento_eliminar(v_el2, 1, 'ZZPRUEBA');
    IF NOT (v_json ->> 'success')::boolean THEN
        v_falta := array_append(v_falta, 'no dejó borrar: ' || (v_json ->> 'message'));
    END IF;
    SELECT orden INTO v_int FROM ecommerce.seccion_elementos WHERE id = v_el1;
    IF v_int <> 1 THEN
        v_falta := array_append(v_falta, 'tras borrar, el que queda no se quedó en la posición 1');
    END IF;

    -- ---------- Y avisa de que ya no llega al mínimo... no, sí llega (1 de 1) ----------
    v_json := ecommerce.fn_elemento_eliminar(v_el1, 1, 'ZZPRUEBA');
    IF (v_json -> 'data' ->> 'aviso') IS NULL THEN
        v_falta := array_append(v_falta, 'al quedarse por debajo del mínimo no avisó');
    END IF;

    -- ---------- La auditoría quedó a nombre de quien la hizo ----------
    IF NOT EXISTS (SELECT 1 FROM auditoria.logs_cambios
                    WHERE schema_nombre = 'ecommerce' AND tabla_nombre = 'seccion_elementos'
                      AND usuario_login = 'ZZPRUEBA') THEN
        v_falta := array_append(v_falta,
            'la auditoría de los elementos no guardó el usuario (sale a nombre de postgres)');
    END IF;

    -- ---------- La fuente nueva se admite ----------
    BEGIN
        UPDATE ecommerce.plantillas SET fuente = 'producto360' WHERE id = v_pla;
    EXCEPTION WHEN others THEN
        v_falta := array_append(v_falta, 'el CHECK de `fuente` no admite «producto360»');
    END;

    BEGIN
        UPDATE ecommerce.plantillas SET fuente = 'arcoiris' WHERE id = v_pla;
        v_falta := array_append(v_falta, 'el CHECK de `fuente` admite cualquier cosa');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- La limpieza: SÓLO LO MÍO, por id ----------
    DELETE FROM ecommerce.seccion_elementos WHERE seccion_id = v_sec;
    DELETE FROM ecommerce.secciones          WHERE id = v_sec;
    DELETE FROM ecommerce.plantilla_campos   WHERE plantilla_id = v_pla;
    DELETE FROM ecommerce.plantilla_contenidos WHERE plantilla_id = v_pla;
    DELETE FROM ecommerce.plantillas         WHERE id = v_pla;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'Elementos de sección: validador, ajustes tipados y CRUD, todo bien.';
END;
$comprobar$;

COMMIT;
