-- ============================================================================
-- LAS FOTOS DEL GIRO 360° DE UN PRODUCTO            (ETAPA 5, pieza aparte)
-- ============================================================================
-- La sección «Producto en 360°» enseña un producto que gira: 36 fotos tomadas
-- cada 10 grados que se van pasando según el cliente arrastra el ratón.
--
-- ----------------------------------------------------------------------------
-- POR QUÉ ESTO ES UNA PANTALLA Y NO UN CAMPO DE LA SECCIÓN
-- ----------------------------------------------------------------------------
-- En la oficina las 36 fotos son 36 elementos DE LA SECCIÓN: si el mismo
-- producto sale en 360° en la portada y en su categoría, hay que subir las 36
-- dos veces, y quedan dos juegos que se pueden desincronizar.
--
-- Leonardo pidió el 30/11/2026 que fueran «una tabla de imágenes, que se llame
-- productos_360», con su propio CRUD, y que al añadir la sección se PIDA EL
-- PRODUCTO 360. O sea: el juego de fotos es del PRODUCTO, no de la sección.
-- Se sube una vez y lo usa cualquier sección, en cualquier página.
--
-- ----------------------------------------------------------------------------
-- UNA SOLA TABLA, Y EL «360 DE UN PRODUCTO» ES EL CONJUNTO
-- ----------------------------------------------------------------------------
-- No hay tabla cabecera. Un producto «tiene 360» cuando tiene filas aquí, y lo
-- tiene COMPLETO cuando tiene las 36. Se puede subir a tandas —el CRM deja
-- guardar lo que haya— pero `fn_productos_360_disponibles()`, que es lo que
-- ofrece el catálogo de secciones, SÓLO DEVUELVE LOS COMPLETOS: un giro al que
-- le faltan fotos da un salto en el sitio donde faltan, y eso en la tienda se
-- ve como un parpadeo que nadie sabría explicar.
--
-- ----------------------------------------------------------------------------
-- NO HAY PAPELERA, Y ES A PROPÓSITO
-- ----------------------------------------------------------------------------
-- Una foto de un giro no es un dato de negocio: o está o no está. Borrar el 360
-- de un producto devuelve la lista de ficheros para que PHP los borre del
-- disco, igual que el fondo de una página. Si hubiera papelera, 36 ficheros por
-- producto se quedarían ocupando sitio sin que nadie los eche de menos.
--
-- Lo que SÍ hay es auditoría: las tres fechas y el disparador de siempre.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_productos_360.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. LA TABLA
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.productos_360 (
    id          bigserial    PRIMARY KEY,
    producto_id bigint       NOT NULL
                             REFERENCES inventarios.productos (id) ON DELETE CASCADE,
    -- De 1 a 36, en el orden del giro. Es la posición, no un «orden» que se
    -- pueda dejar con huecos: la 7 es la séptima foto del giro.
    orden       smallint     NOT NULL,
    imagen      varchar(200) NOT NULL,
    created_at  timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by  varchar(100),
    updated_by  varchar(100)
);

COMMENT ON TABLE ecommerce.productos_360 IS
    'Las fotos del giro 360° de un producto (hasta 36, una cada 10 grados). El «360» de un producto es el conjunto de sus filas; está completo con 36.';

COMMENT ON COLUMN ecommerce.productos_360.orden IS
    'Posición en el giro, de 1 a 36. No admite huecos repetidos: hay índice único por (producto_id, orden).';

ALTER TABLE ecommerce.productos_360 DROP CONSTRAINT IF EXISTS ck_productos_360_orden;
ALTER TABLE ecommerce.productos_360 ADD CONSTRAINT ck_productos_360_orden
    CHECK (orden BETWEEN 1 AND 36);

DROP INDEX IF EXISTS ecommerce.ux_productos_360_posicion;
CREATE UNIQUE INDEX ux_productos_360_posicion
    ON ecommerce.productos_360 (producto_id, orden);

DROP INDEX IF EXISTS ecommerce.ix_productos_360_producto;
CREATE INDEX ix_productos_360_producto
    ON ecommerce.productos_360 (producto_id, orden);

-- Los tres de siempre. `_audit` graba NEW.id a pelo, por eso la clave se llama
-- `id` y no `p36_id` como se llamaría en la oficina.
DROP TRIGGER IF EXISTS trg_productos_360_audit ON ecommerce.productos_360;
CREATE TRIGGER trg_productos_360_audit
    AFTER INSERT OR DELETE OR UPDATE ON ecommerce.productos_360
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_auditar_cambios();

DROP TRIGGER IF EXISTS trg_productos_360_updated_at ON ecommerce.productos_360;
CREATE TRIGGER trg_productos_360_updated_at
    BEFORE UPDATE ON ecommerce.productos_360
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_update_updated_at_column();

DROP TRIGGER IF EXISTS trg_productos_360_users ON ecommerce.productos_360;
CREATE TRIGGER trg_productos_360_users
    BEFORE INSERT OR UPDATE ON ecommerce.productos_360
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_set_audit_users();


-- ----------------------------------------------------------------------------
-- 2. CUÁNTAS LE FALTAN  (y si está completo)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_producto_360_completo(p_producto_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
AS $fn$
    SELECT count(*) = 36 FROM ecommerce.productos_360 WHERE producto_id = p_producto_id;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_producto_360_completo(bigint) IS
    'Si el producto tiene las 36 fotos. Sólo los completos se ofrecen al catálogo de secciones: a un giro con huecos se le ve el salto.';


-- ----------------------------------------------------------------------------
-- 3. LA LISTA DE LA PANTALLA
-- ----------------------------------------------------------------------------
-- UNA FILA POR PRODUCTO, no por foto. La pantalla enseña el producto, cuántas
-- fotos lleva y la primera como muestra.
--
-- `en_uso` dice si alguna sección viva lo está enseñando: es lo que avisa antes
-- de borrarlo, para no dejar una sección 360° apuntando a un producto sin
-- fotos. La columna `secciones.producto_id` la crea el fichero del catálogo,
-- así que aquí se mira CON CUIDADO: si todavía no existe, `en_uso` es false.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS ecommerce.fn_productos_360_listar();
CREATE OR REPLACE FUNCTION ecommerce.fn_productos_360_listar()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_hay_columna boolean := EXISTS (
        SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'ecommerce' AND table_name = 'secciones'
           AND column_name = 'producto_id');
    v_datos jsonb;
BEGIN
    SELECT coalesce(jsonb_agg(f ORDER BY f.nombre), '[]'::jsonb) INTO v_datos
      FROM (
        SELECT g.producto_id,
               p.codigo,
               p.nombre,
               g.cuantas,
               g.primera                                    AS imagen,
               ecommerce.fn_producto_360_completo(g.producto_id) AS completo,
               CASE WHEN v_hay_columna
                    THEN EXISTS (SELECT 1 FROM ecommerce.secciones s
                                  WHERE s.deleted_at IS NULL
                                    AND s.producto_id = g.producto_id)
                    ELSE false END                          AS en_uso,
               g.actualizado
          FROM (SELECT x.producto_id,
                       count(*)                                    AS cuantas,
                       (array_agg(x.imagen ORDER BY x.orden))[1]    AS primera,
                       max(x.updated_at)                           AS actualizado
                  FROM ecommerce.productos_360 x
                 GROUP BY x.producto_id) g
          JOIN inventarios.productos p ON p.id = g.producto_id
      ) f;

    RETURN jsonb_build_object('success', true, 'message', 'Listado de productos con giro 360.',
                              'data', v_datos);
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 4. LA FICHA DE UNO  (las 36 casillas, llenas o vacías)
-- ----------------------------------------------------------------------------
-- DEVUELVE SIEMPRE LAS 36 CASILLAS, aunque falten fotos. La pantalla pinta una
-- rejilla fija de 36 huecos numerados y se ve de un vistazo cuál falta; si
-- devolviera sólo las que hay, el CRM tendría que inventar los huecos y
-- entonces «la 7 está vacía» y «la 7 no existe» serían la misma cosa.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS ecommerce.fn_producto_360_json(bigint);
CREATE OR REPLACE FUNCTION ecommerce.fn_producto_360_json(p_producto_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_prod jsonb;
    v_fotos jsonb;
BEGIN
    SELECT jsonb_build_object('producto_id', p.id, 'codigo', p.codigo, 'nombre', p.nombre)
      INTO v_prod
      FROM inventarios.productos p
     WHERE p.id = p_producto_id AND p.deleted_at IS NULL;

    IF v_prod IS NULL THEN
        RAISE EXCEPTION 'El producto no existe.' USING ERRCODE = 'P0013';
    END IF;

    SELECT jsonb_agg(jsonb_build_object('orden', n, 'imagen', g.imagen) ORDER BY n)
      INTO v_fotos
      FROM generate_series(1, 36) n
      LEFT JOIN ecommerce.productos_360 g
             ON g.producto_id = p_producto_id AND g.orden = n;

    RETURN jsonb_build_object(
        'success', true, 'message', 'Giro 360 del producto.',
        'data', v_prod
                || jsonb_build_object('fotos', v_fotos)
                || jsonb_build_object('completo', ecommerce.fn_producto_360_completo(p_producto_id)));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 5. LOS QUE PUEDE ELEGIR UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- Sólo los COMPLETOS, y sólo los productos que la tienda puede enseñar: hacen
-- falta las dos palancas, `activo` Y `en_paginaweb`. Un producto apagado en un
-- 360° de la portada sería un enlace a una ficha que la tienda no sirve.
-- ----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS ecommerce.fn_productos_360_disponibles();
CREATE OR REPLACE FUNCTION ecommerce.fn_productos_360_disponibles()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ecommerce, inventarios, public
AS $fn$
DECLARE
    v_datos jsonb;
BEGIN
    SELECT coalesce(jsonb_agg(f ORDER BY f.nombre), '[]'::jsonb) INTO v_datos
      FROM (
        SELECT p.id AS producto_id, p.codigo, p.nombre,
               (SELECT g.imagen FROM ecommerce.productos_360 g
                 WHERE g.producto_id = p.id ORDER BY g.orden LIMIT 1) AS imagen
          FROM inventarios.productos p
         WHERE p.deleted_at IS NULL
           AND p.activo
           AND p.en_paginaweb
           AND ecommerce.fn_producto_360_completo(p.id)
      ) f;

    RETURN jsonb_build_object('success', true, 'message', 'Productos con giro 360 completo.',
                              'data', v_datos);
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 6. PONER (O CAMBIAR) UNA FOTO
-- ----------------------------------------------------------------------------
-- Una casilla a la vez: la pantalla sube las 36 de una en una y así se puede
-- parar a medias y seguir mañana.
--
-- DEVUELVE EL FICHERO QUE QUEDÓ SUELTO para que PHP lo borre del disco. Es el
-- mismo trato que el fondo de una página: la base no sabe borrar ficheros, y
-- quien los escribe es quien tiene que limpiarlos.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_producto_360_imagen(
    p_producto_id    bigint,
    p_orden          integer,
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
-- LAS VALIDACIONES VAN EN EL CUERPO Y NO EN EL `DECLARE`: lo que falla al
-- inicializar una variable local ocurre ANTES del bloque, así que el
-- `EXCEPTION` de aquí abajo no lo ve y el error sale como un 500 pelado en vez
-- del 422 con su mensaje.
DECLARE
    v_orden    integer;
    v_imagen   text;
    v_anterior text;
BEGIN
    v_orden  := ecommerce.fn_validar_entero(p_orden::text, 'La posición de la foto', 1, 36);
    v_imagen := ecommerce.fn_validar_fichero_imagen(p_imagen, 'La foto del giro', false);

    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.productos_360',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF NOT EXISTS (SELECT 1 FROM inventarios.productos
                    WHERE id = p_producto_id AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'El producto no existe.' USING ERRCODE = 'P0013';
    END IF;

    SELECT imagen INTO v_anterior
      FROM ecommerce.productos_360
     WHERE producto_id = p_producto_id AND orden = v_orden;

    IF v_imagen IS NULL THEN
        -- Quitar la foto de esa casilla
        DELETE FROM ecommerce.productos_360
         WHERE producto_id = p_producto_id AND orden = v_orden;
    ELSE
        INSERT INTO ecommerce.productos_360 (producto_id, orden, imagen)
        VALUES (p_producto_id, v_orden, v_imagen)
            ON CONFLICT (producto_id, orden) DO UPDATE SET imagen = EXCLUDED.imagen;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'message', CASE WHEN v_imagen IS NULL THEN 'Foto quitada.' ELSE 'Foto guardada.' END,
        'data', jsonb_build_object(
            'producto_id', p_producto_id,
            'orden',       v_orden,
            'imagen',      v_imagen,
            'completo',    ecommerce.fn_producto_360_completo(p_producto_id),
            -- La de antes queda suelta sólo si de verdad cambió
            'sueltas',     CASE WHEN v_anterior IS NOT NULL AND v_anterior IS DISTINCT FROM v_imagen
                                THEN jsonb_build_array(v_anterior) ELSE '[]'::jsonb END));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 7. CAMBIAR EL ORDEN DEL GIRO
-- ----------------------------------------------------------------------------
-- Llega la lista de ficheros EN EL ORDEN NUEVO y se vuelve a numerar del 1 al
-- N. Hace falta porque la cámara no siempre numera las fotos como gira el
-- producto, y arrastrar una casilla es más rápido que volver a subir 36.
--
-- SE BORRA Y SE VUELVE A INSERTAR dentro de la misma transacción: el índice
-- único por (producto_id, orden) no deja hacerlo a base de UPDATE sin pasar por
-- posiciones repetidas a medio camino.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_producto_360_ordenar(
    p_producto_id    bigint,
    p_imagenes       jsonb,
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
    v_cuantas integer;
    v_tenia   integer;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.productos_360',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF p_imagenes IS NULL OR jsonb_typeof(p_imagenes) <> 'array' THEN
        RAISE EXCEPTION 'Hace falta la lista de fotos en el orden nuevo.' USING ERRCODE = 'P0015';
    END IF;

    v_cuantas := jsonb_array_length(p_imagenes);

    IF v_cuantas > 36 THEN
        RAISE EXCEPTION 'El giro no puede tener más de 36 fotos.' USING ERRCODE = 'P0015';
    END IF;

    SELECT count(*) INTO v_tenia FROM ecommerce.productos_360 WHERE producto_id = p_producto_id;

    -- REORDENAR NO ES GUARDAR: tienen que venir las mismas que ya había. Si no
    -- lo comprobara, una lista corta borraría fotos y sus ficheros se quedarían
    -- en el disco sin que nadie los reclame.
    IF v_cuantas <> v_tenia THEN
        RAISE EXCEPTION 'Llegaron % fotos y el producto tiene %. Reordenar no quita ni añade fotos.',
              v_cuantas, v_tenia USING ERRCODE = 'P0015';
    END IF;

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(p_imagenes) t(f)
         WHERE NOT EXISTS (SELECT 1 FROM ecommerce.productos_360 g
                            WHERE g.producto_id = p_producto_id AND g.imagen = t.f)) THEN
        RAISE EXCEPTION 'Alguna de las fotos no es de este producto.' USING ERRCODE = 'P0015';
    END IF;

    DELETE FROM ecommerce.productos_360 WHERE producto_id = p_producto_id;

    INSERT INTO ecommerce.productos_360 (producto_id, orden, imagen)
    SELECT p_producto_id, t.n::integer, t.f
      FROM jsonb_array_elements_text(p_imagenes) WITH ORDINALITY AS t(f, n);

    RETURN jsonb_build_object('success', true, 'message', 'Orden del giro guardado.',
                              'data', jsonb_build_object('producto_id', p_producto_id,
                                                         'cuantas', v_cuantas));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 8. BORRAR EL GIRO ENTERO
-- ----------------------------------------------------------------------------
-- Devuelve los 36 ficheros para que PHP los borre. NO DEJA BORRAR si alguna
-- sección viva lo está enseñando: la sección se quedaría apuntando a un
-- producto sin fotos y la tienda no tendría nada que pintar.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_producto_360_eliminar(
    p_producto_id    bigint,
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
    v_ficheros jsonb;
    v_hay_columna boolean := EXISTS (
        SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'ecommerce' AND table_name = 'secciones'
           AND column_name = 'producto_id');
    v_usos integer := 0;
BEGIN
    PERFORM ecommerce.fn_contexto_auditoria('ecommerce.productos_360',
            p_usuario_id, p_usuario_login, p_usuario_nombre, p_ip_address, p_user_agent, p_request_id);

    IF v_hay_columna THEN
        EXECUTE 'SELECT count(*) FROM ecommerce.secciones
                  WHERE deleted_at IS NULL AND producto_id = $1'
           INTO v_usos USING p_producto_id;
    END IF;

    IF v_usos > 0 THEN
        RAISE EXCEPTION 'No se puede borrar: % % está enseñando este giro.',
              v_usos, CASE WHEN v_usos = 1 THEN 'sección' ELSE 'secciones' END
              USING ERRCODE = 'P0019';
    END IF;

    SELECT coalesce(jsonb_agg(imagen ORDER BY orden), '[]'::jsonb) INTO v_ficheros
      FROM ecommerce.productos_360 WHERE producto_id = p_producto_id;

    IF jsonb_array_length(v_ficheros) = 0 THEN
        RAISE EXCEPTION 'Este producto no tiene giro 360.' USING ERRCODE = 'P0013';
    END IF;

    DELETE FROM ecommerce.productos_360 WHERE producto_id = p_producto_id;

    RETURN jsonb_build_object('success', true, 'message', 'Giro 360 borrado.',
                              'data', jsonb_build_object('producto_id', p_producto_id,
                                                         'sueltas', v_ficheros));
EXCEPTION WHEN others THEN
    RETURN jsonb_build_object('success', false, 'message', SQLERRM, 'data', NULL);
END;
$fn$;


-- ----------------------------------------------------------------------------
-- 9. LO QUE SE LLEVA LA TIENDA
-- ----------------------------------------------------------------------------
-- Las 36 en orden, nada más. El nombre, el precio y el logo los pone la sección
-- (o el producto), no esta tabla.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_producto_360_publico(p_producto_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT coalesce(jsonb_agg(g.imagen ORDER BY g.orden), '[]'::jsonb)
      FROM ecommerce.productos_360 g
     WHERE g.producto_id = p_producto_id;
$fn$;


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
-- SE PRUEBA CON UN PRODUCTO DE VERDAD y se deja como estaba. No se crean
-- productos: Leonardo prueba en paralelo sobre esta misma base.
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta   text[] := ARRAY[]::text[];
    v_prod    bigint;
    v_json    jsonb;
    v_int     integer;
    v_tenia   integer;
    n         integer;
BEGIN
    -- Un producto cualquiera que la tienda pueda enseñar, y QUE NO TENGA YA UN
    -- GIRO: si cogiera uno con fotos, la prueba borraría las de Leonardo.
    SELECT p.id INTO v_prod
      FROM inventarios.productos p
     WHERE p.deleted_at IS NULL AND p.activo AND p.en_paginaweb
       AND NOT EXISTS (SELECT 1 FROM ecommerce.productos_360 g WHERE g.producto_id = p.id)
     ORDER BY p.id LIMIT 1;

    IF v_prod IS NULL THEN
        v_falta := array_append(v_falta, 'no hay ningún producto libre con el que probar');
    ELSE
        -- ---------- Las 36 casillas salen aunque no haya ni una foto ----------
        v_json := ecommerce.fn_producto_360_json(v_prod);
        IF NOT (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'la ficha falló: ' || (v_json ->> 'message'));
        ELSIF jsonb_array_length(v_json -> 'data' -> 'fotos') <> 36 THEN
            v_falta := array_append(v_falta, 'la ficha no devolvió 36 casillas');
        ELSIF (v_json -> 'data' ->> 'completo')::boolean THEN
            v_falta := array_append(v_falta, 'un producto sin fotos salió como completo');
        END IF;

        -- ---------- Subir una ----------
        v_json := ecommerce.fn_producto_360_imagen(v_prod, 1, 'zz_giro_01.webp', 1, 'ZZPRUEBA');
        IF NOT (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'no dejó poner la primera foto: ' || (v_json ->> 'message'));
        END IF;

        -- ---------- Reemplazarla devuelve la vieja como suelta ----------
        v_json := ecommerce.fn_producto_360_imagen(v_prod, 1, 'zz_giro_01b.webp', 1, 'ZZPRUEBA');
        IF (v_json -> 'data' -> 'sueltas') <> jsonb_build_array('zz_giro_01.webp') THEN
            v_falta := array_append(v_falta,
                'al reemplazar no devolvió la foto vieja como suelta, devolvió ' ||
                coalesce((v_json -> 'data' -> 'sueltas')::text, 'NULL'));
        END IF;

        -- ---------- La posición 0 y la 37 no existen ----------
        v_json := ecommerce.fn_producto_360_imagen(v_prod, 37, 'zz_giro_37.webp', 1, 'ZZPRUEBA');
        IF (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'aceptó una foto en la posición 37');
        END IF;

        -- ---------- Con una sola foto NO está disponible para una sección ----------
        v_json := ecommerce.fn_productos_360_disponibles();
        IF v_json -> 'data' @> jsonb_build_array(jsonb_build_object('producto_id', v_prod)) THEN
            v_falta := array_append(v_falta, 'ofreció un giro incompleto al catálogo de secciones');
        END IF;

        -- ---------- Con las 36 SÍ ----------
        FOR n IN 2..36 LOOP
            PERFORM ecommerce.fn_producto_360_imagen(
                v_prod, n, 'zz_giro_' || lpad(n::text, 2, '0') || '.webp', 1, 'ZZPRUEBA');
        END LOOP;

        IF NOT ecommerce.fn_producto_360_completo(v_prod) THEN
            v_falta := array_append(v_falta, 'con 36 fotos sigue diciendo que está incompleto');
        END IF;

        SELECT count(*) INTO v_int
          FROM jsonb_array_elements(ecommerce.fn_productos_360_disponibles() -> 'data') e
         WHERE (e ->> 'producto_id')::bigint = v_prod;
        IF v_int <> 1 THEN
            v_falta := array_append(v_falta, 'con el giro completo no apareció entre los disponibles');
        END IF;

        -- ---------- Lo que se lleva la tienda va en orden ----------
        IF ecommerce.fn_producto_360_publico(v_prod) -> 0 <> '"zz_giro_01b.webp"'::jsonb THEN
            v_falta := array_append(v_falta, 'la tienda no recibe las fotos en orden');
        END IF;

        -- ---------- Reordenar no deja quitar fotos ----------
        v_json := ecommerce.fn_producto_360_ordenar(
            v_prod, jsonb_build_array('zz_giro_01b.webp', 'zz_giro_02.webp'), 1, 'ZZPRUEBA');
        IF (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'reordenar aceptó una lista más corta y habría borrado fotos');
        END IF;

        -- ---------- Pero sí reordenar de verdad ----------
        SELECT jsonb_agg(imagen ORDER BY orden DESC) INTO v_json
          FROM ecommerce.productos_360 WHERE producto_id = v_prod;
        v_json := ecommerce.fn_producto_360_ordenar(v_prod, v_json, 1, 'ZZPRUEBA');
        IF NOT (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'no dejó reordenar: ' || (v_json ->> 'message'));
        ELSIF (SELECT imagen FROM ecommerce.productos_360
                WHERE producto_id = v_prod AND orden = 1) <> 'zz_giro_36.webp' THEN
            v_falta := array_append(v_falta, 'reordenó pero la primera no es la que tocaba');
        END IF;

        -- ---------- La auditoría quedó, y no a nombre de postgres ----------
        SELECT count(*) INTO v_int
          FROM auditoria.logs_cambios
         WHERE schema_nombre = 'ecommerce' AND tabla_nombre = 'productos_360';
        IF v_int = 0 THEN
            v_falta := array_append(v_falta, 'no se grabó ni un cambio en la auditoría');
        END IF;

        IF NOT EXISTS (SELECT 1 FROM auditoria.logs_cambios
                        WHERE schema_nombre = 'ecommerce' AND tabla_nombre = 'productos_360'
                          AND usuario_login = 'ZZPRUEBA') THEN
            v_falta := array_append(v_falta,
                'la auditoría no guardó el usuario (sale a nombre de postgres)');
        END IF;

        -- ---------- Borrar devuelve los 36 ficheros ----------
        v_json := ecommerce.fn_producto_360_eliminar(v_prod, 1, 'ZZPRUEBA');
        IF NOT (v_json ->> 'success')::boolean THEN
            v_falta := array_append(v_falta, 'no dejó borrar el giro: ' || (v_json ->> 'message'));
        ELSIF jsonb_array_length(v_json -> 'data' -> 'sueltas') <> 36 THEN
            v_falta := array_append(v_falta, 'al borrar no devolvió los 36 ficheros');
        END IF;

        -- ---------- Y no quedó nada ----------
        SELECT count(*) INTO v_int FROM ecommerce.productos_360 WHERE producto_id = v_prod;
        IF v_int <> 0 THEN
            v_falta := array_append(v_falta, 'quedaron ' || v_int || ' fotos de la prueba');
        END IF;
    END IF;

    -- ---------- La limpieza, pase lo que pase ----------
    IF v_prod IS NOT NULL THEN
        DELETE FROM ecommerce.productos_360 WHERE producto_id = v_prod;
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    RAISE NOTICE 'productos_360: tabla, CRUD y comprobación, todo bien.';
END;
$comprobar$;

COMMIT;
