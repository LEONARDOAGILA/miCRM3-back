-- ============================================================================
-- EL DISEÑO DE LA FICHA DEL PRODUCTO
-- ============================================================================
-- Hasta hoy la ficha del producto era FIJA: el orden de lo que hay en la
-- columna de compra, los colores y los botones estaban escritos en el código
-- de la tienda, y desde el CRM no se podía tocar nada.
--
-- Esto trae lo que hace la pantalla de la oficina («Detalle del producto»),
-- con el molde de aquí:
--
--   1. VARIOS DISEÑOS, con fechas y uno predeterminado. El mismo patrón que
--      el encabezado y el pie: `ecommerce.detalle_producto` con `nombre`,
--      `desde`, `hasta`, `activo` y `principal`, y la misma regla para elegir
--      cuál manda hoy (fn_detalle_vigente_id).
--
--   2. SEIS BLOQUES por diseño —referencia y marca, nombre, forma de pago,
--      precio, cintas y botones—, que se ordenan, se esconden y llevan sus
--      colores y tamaños. Nacen con el diseño: son siempre los mismos seis,
--      no se crean ni se borran.
--
--   3. LAS CINTAS, con el modelo de la oficina: cada una es una o dos FILAS
--      de PIEZAS, y una pieza es una frase (con trozos en negrita) o un grupo
--      de iconos. Antes aquí eran una línea suelta con un texto, un resaltado
--      y unos logos.
--
-- ----------------------------------------------------------------------------
-- SE JUBILA `ecommerce.franjas_detalle`.
--
-- Esa tabla era la versión de aquí de las cintas, y estaba A MEDIAS: tenía sus
-- 11 funciones y la tienda sabía pintarla, pero NINGÚN controlador la pedía
-- —la tienda recibía siempre una lista vacía— y no había pantalla para
-- tocarla. Sus dos filas se traen a la cinta del diseño predeterminado y la
-- tabla se va, con sus funciones.
--
-- ANTES DE BORRARLA SE BUSCÓ SU NOMBRE EN `pg_proc.prosrc`: la nombraban
-- `fn_resumen` y `fn_pagina_web_proximo_cambio`. Por eso ESTE fichero sólo
-- copia sus filas, y QUIEN LA BORRA ES EL DE LAS FUNCIONES, que es donde esas
-- dos se arreglan. Al revés, la portada del módulo y el aviso de «próximo
-- cambio» reventarían con un 42P01 en cuanto alguien las llamara.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_detalle_producto.sql
--
-- Las funciones van aparte, en 2026-11-29_ecommerce_detalle_producto_funciones.sql,
-- y ese fichero se aplica DESPUÉS de este.
-- ============================================================================

BEGIN;

-- ============================================================================
-- 1. LOS DISEÑOS
-- ============================================================================

CREATE TABLE IF NOT EXISTS ecommerce.detalle_producto (
    id         bigserial,
    nombre     varchar(60)  NOT NULL,
    -- Entre qué fechas manda. Vacías: vale siempre (es el de reserva)
    desde      timestamptz,
    hasta      timestamptz,
    activo     boolean      NOT NULL DEFAULT true,
    principal  boolean      NOT NULL DEFAULT false,
    created_at timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by varchar(100),
    updated_by varchar(100),
    CONSTRAINT pk_detalle_producto PRIMARY KEY (id),
    CONSTRAINT ck_detalle_producto_nombre CHECK (length(btrim(nombre)) >= 1)
);

-- UNO Y SÓLO UNO PREDETERMINADO: es el de reserva del día que no haya ninguna
-- campaña en fecha, igual que en el encabezado y en el pie
CREATE UNIQUE INDEX IF NOT EXISTS uq_detalle_producto_principal
    ON ecommerce.detalle_producto (principal) WHERE principal;

CREATE UNIQUE INDEX IF NOT EXISTS uq_detalle_producto_nombre
    ON ecommerce.detalle_producto (lower(btrim(nombre)));

COMMENT ON TABLE ecommerce.detalle_producto IS
    'Diseños de la ficha del producto: cómo se ve la columna de compra. Uno manda hoy (fn_detalle_vigente_id)';

-- ============================================================================
-- 2. LOS SEIS BLOQUES
-- ============================================================================
-- Son SIEMPRE LOS MISMOS SEIS y nacen con el diseño: lo que se edita es su
-- orden, si se ven y su pinta. No hay «crear bloque» ni «borrar bloque»,
-- porque cada uno pinta una cosa concreta que la tienda sabe dibujar.
--
-- TODOS LOS COLORES Y TAMAÑOS PUEDEN IR EN NULO, y nulo NO es «sin color»: es
-- «el que la tienda le dé». Lo que no se toca sigue al diseño de la tienda
-- cuando el diseño cambie, en vez de quedarse clavado en el valor de hoy.

CREATE TABLE IF NOT EXISTS ecommerce.detalle_producto_bloques (
    id           bigserial,
    detalle_id   bigint      NOT NULL,
    -- referencia | titulo | forma_pago | precio | cintas | botones
    tipo         varchar(20) NOT NULL,
    orden        integer     NOT NULL DEFAULT 0,
    visible      boolean     NOT NULL DEFAULT true,

    -- Lo común: en «referencia» el color es el del código y el secundario el
    -- de la marca; en «precio», el del importe y el del tachado
    color            varchar(7),
    color_secundario varchar(7),
    tamano           smallint,
    mayusculas       boolean,
    tachado_visible  boolean,

    -- Sólo los botones de compra
    redondeo                 smallint,
    -- lado | debajo
    disposicion              varchar(10),
    principal_texto          varchar(7),
    principal_borde          varchar(7),
    principal_hover_fondo    varchar(7),
    principal_hover_texto    varchar(7),
    principal_hover_borde    varchar(7),
    secundario_fondo         varchar(7),
    secundario_borde         varchar(7),
    secundario_hover_fondo   varchar(7),
    secundario_hover_texto   varchar(7),
    secundario_hover_borde   varchar(7),

    created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by varchar(100),
    updated_by varchar(100),

    CONSTRAINT pk_detalle_producto_bloques PRIMARY KEY (id),
    CONSTRAINT fk_detalle_producto_bloques_diseno FOREIGN KEY (detalle_id)
        REFERENCES ecommerce.detalle_producto (id),
    CONSTRAINT ck_detalle_producto_bloques_tipo CHECK (
        tipo IN ('referencia', 'titulo', 'forma_pago', 'precio', 'cintas', 'botones')),
    CONSTRAINT ck_detalle_producto_bloques_disposicion CHECK (
        disposicion IS NULL OR disposicion IN ('lado', 'debajo'))
);

-- CADA TIPO UNA VEZ POR DISEÑO: dos bloques «precio» en la misma ficha no
-- significan nada, y el que se editara sería cuestión de suerte
CREATE UNIQUE INDEX IF NOT EXISTS uq_detalle_producto_bloques_tipo
    ON ecommerce.detalle_producto_bloques (detalle_id, tipo);

COMMENT ON TABLE ecommerce.detalle_producto_bloques IS
    'Los seis bloques de la columna de compra de la ficha, con su orden y su pinta';

-- ============================================================================
-- 3. LAS CINTAS
-- ============================================================================
-- El modelo de la oficina: una cinta es un marco (fondo, borde, relleno,
-- letra, quieta o en movimiento) y dentro una o dos FILAS de PIEZAS.
--
-- LAS FILAS VAN EN UN `jsonb` Y NO EN DOS TABLAS MÁS, que es lo que haría
-- falta para guardarlas «bien» (filas, piezas, iconos). Son tres niveles que
-- siempre se leen juntos, que siempre se escriben juntos desde una sola
-- pantalla y que no se consultan por separado jamás: en tablas serían tres
-- JOIN y tres funciones de ordenar para no ganar nada. La forma la comprueba
-- `fn_detalle_cinta_validar_filas`, que es lo que una tabla daría gratis.
--
-- Una pieza es:
--   { "tipo": "frase",  "trozos": [{ "texto": "…", "negrita": true }], "tamano": 18, "color": "#0b2545" }
--   { "tipo": "iconos", "iconos": [{ "icono": "camion" } | { "imagen": "x.png" }], "alto": 24 }

CREATE TABLE IF NOT EXISTS ecommerce.detalle_producto_cintas (
    id           bigserial,
    detalle_id   bigint      NOT NULL,
    orden        integer     NOT NULL DEFAULT 0,
    visible      boolean     NOT NULL DEFAULT true,
    -- Quieta o desfilando. La tienda la deja quieta igual si el navegador
    -- dice que no quiere movimiento (prefers-reduced-motion)
    movimiento   boolean     NOT NULL DEFAULT false,
    velocidad    smallint,
    fondo        varchar(7),
    borde_color  varchar(7),
    borde_grosor smallint,
    relleno      smallint,
    -- Una de las letras que la tienda carga, por su nombre de aquí
    fuente       varchar(20),
    filas        jsonb       NOT NULL DEFAULT '[[]]'::jsonb,

    created_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by varchar(100),
    updated_by varchar(100),
    deleted_at timestamptz,
    deleted_by varchar(100),

    CONSTRAINT pk_detalle_producto_cintas PRIMARY KEY (id),
    CONSTRAINT fk_detalle_producto_cintas_diseno FOREIGN KEY (detalle_id)
        REFERENCES ecommerce.detalle_producto (id),
    CONSTRAINT ck_detalle_producto_cintas_filas CHECK (jsonb_typeof(filas) = 'array')
);

CREATE INDEX IF NOT EXISTS ix_detalle_producto_cintas_diseno
    ON ecommerce.detalle_producto_cintas (detalle_id);
CREATE INDEX IF NOT EXISTS ix_detalle_producto_cintas_deleted_at
    ON ecommerce.detalle_producto_cintas (deleted_at) WHERE deleted_at IS NOT NULL;

COMMENT ON TABLE ecommerce.detalle_producto_cintas IS
    'Las cintas de un diseño de ficha: una o dos filas de frases y grupos de iconos';
COMMENT ON COLUMN ecommerce.detalle_producto_cintas.filas IS
    'Array de filas; cada fila, array de piezas {tipo: frase|iconos, …}. Lo valida fn_detalle_cinta_validar_filas';

-- ============================================================================
-- 4. LOS DISPARADORES DE LA CASA
-- ============================================================================
-- Los tres en las tres tablas. La clave se llama `id` a propósito:
-- `auditoria.fn_auditar_cambios()` graba `NEW.id` a pelo, y con una clave
-- prefijada no habría auditoría (es justo lo que le pasaba a
-- `franjas_detalle`, que llevaba `fde_id`).

DO $$
DECLARE
    v_tabla text;
BEGIN
    FOREACH v_tabla IN ARRAY ARRAY['detalle_producto', 'detalle_producto_bloques',
                                   'detalle_producto_cintas'] LOOP
        EXECUTE format(
            'CREATE OR REPLACE TRIGGER trg_%1$s_audit AFTER INSERT OR DELETE OR UPDATE ON ecommerce.%1$s '
            'FOR EACH ROW EXECUTE FUNCTION auditoria.fn_auditar_cambios()', v_tabla);
        EXECUTE format(
            'CREATE OR REPLACE TRIGGER trg_%1$s_updated_at BEFORE UPDATE ON ecommerce.%1$s '
            'FOR EACH ROW EXECUTE FUNCTION auditoria.fn_update_updated_at_column()', v_tabla);
        EXECUTE format(
            'CREATE OR REPLACE TRIGGER trg_%1$s_users BEFORE INSERT OR UPDATE ON ecommerce.%1$s '
            'FOR EACH ROW EXECUTE FUNCTION auditoria.fn_set_audit_users()', v_tabla);
    END LOOP;
END
$$;

-- ============================================================================
-- 5. EL DISEÑO DE SIEMPRE, Y LAS FRANJAS QUE YA EXISTÍAN
-- ============================================================================
-- El predeterminado nace con los seis bloques en el orden en que la ficha se
-- pinta HOY, todos visibles y sin colores elegidos: así, el día que se aplica
-- esto, la tienda se ve exactamente igual que el día anterior.

DO $$
DECLARE
    v_id     bigint;
    v_orden  integer := 0;
    v_tipo   text;
    v_franja record;
    v_filas  jsonb;
    v_piezas jsonb;
    v_n      integer := 0;
BEGIN
    SELECT id INTO v_id FROM ecommerce.detalle_producto WHERE principal;

    IF v_id IS NULL THEN
        INSERT INTO ecommerce.detalle_producto (nombre, activo, principal)
        VALUES ('Ficha principal', true, true)
        RETURNING id INTO v_id;
        RAISE NOTICE 'Creado el diseño predeterminado de la ficha (id %)', v_id;
    END IF;

    -- EL ORDEN ES EL DE LA TIENDA DE HOY: referencia y marca, nombre, forma
    -- de pago, precio, cintas y botones
    FOREACH v_tipo IN ARRAY ARRAY['referencia', 'titulo', 'forma_pago',
                                  'precio', 'cintas', 'botones'] LOOP
        v_orden := v_orden + 1;
        INSERT INTO ecommerce.detalle_producto_bloques (detalle_id, tipo, orden, visible)
        VALUES (v_id, v_tipo, v_orden, true)
        ON CONFLICT (detalle_id, tipo) DO NOTHING;
    END LOOP;

    -- ---------- Las dos franjas que ya existían ----------
    -- Cada una era una línea: un icono, un texto, un resaltado y una nota.
    -- Pasa a ser una cinta con una fila: el grupo de iconos, la frase con su
    -- trozo en negrita y, si había nota, una segunda fila con ella pequeña.
    IF to_regclass('ecommerce.franjas_detalle') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM ecommerce.detalle_producto_cintas WHERE detalle_id = v_id) THEN

        FOR v_franja IN
            SELECT * FROM ecommerce.franjas_detalle
             WHERE fde_eliminado_en IS NULL ORDER BY fde_orden, fde_id
        LOOP
            v_piezas := '[]'::jsonb;

            IF nullif(btrim(COALESCE(v_franja.fde_icono, '')), '') IS NOT NULL THEN
                v_piezas := v_piezas || jsonb_build_array(jsonb_build_object(
                    'tipo', 'iconos', 'alto', 24,
                    'iconos', jsonb_build_array(jsonb_build_object('icono', v_franja.fde_icono))));
            END IF;

            v_piezas := v_piezas || jsonb_build_array(jsonb_build_object(
                'tipo', 'frase', 'tamano', 18, 'color', '#0b2545',
                'trozos', (
                    SELECT jsonb_agg(t) FROM (
                        SELECT jsonb_build_object('texto', v_franja.fde_texto, 'negrita', false) AS t
                         WHERE nullif(btrim(COALESCE(v_franja.fde_texto, '')), '') IS NOT NULL
                        UNION ALL
                        SELECT jsonb_build_object('texto', v_franja.fde_texto_resaltado, 'negrita', true)
                         WHERE nullif(btrim(COALESCE(v_franja.fde_texto_resaltado, '')), '') IS NOT NULL
                    ) x)));

            v_filas := jsonb_build_array(v_piezas);

            -- La nota, en una segunda fila y más pequeña: es la letra chica
            IF nullif(btrim(COALESCE(v_franja.fde_nota, '')), '') IS NOT NULL THEN
                v_filas := v_filas || jsonb_build_array(jsonb_build_array(jsonb_build_object(
                    'tipo', 'frase', 'tamano', 11, 'color', '#6b7280',
                    'trozos', jsonb_build_array(
                        jsonb_build_object('texto', v_franja.fde_nota, 'negrita', false)))));
            END IF;

            INSERT INTO ecommerce.detalle_producto_cintas
                   (detalle_id, orden, visible, movimiento, filas)
            VALUES (v_id, v_franja.fde_orden, v_franja.fde_activo,
                    v_franja.fde_tipo = 'cinta', v_filas);
            v_n := v_n + 1;
        END LOOP;

        IF v_n > 0 THEN
            RAISE NOTICE 'Traídas % franjas de la ficha como cintas', v_n;
        END IF;
    END IF;
END
$$;

-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_id    bigint;
    v_n     integer;
BEGIN
    SELECT id INTO v_id FROM ecommerce.detalle_producto WHERE principal;
    IF v_id IS NULL THEN
        v_falta := array_append(v_falta, 'no hay diseño predeterminado');
    END IF;

    SELECT count(*) INTO v_n FROM ecommerce.detalle_producto_bloques WHERE detalle_id = v_id;
    IF v_n <> 6 THEN
        v_falta := array_append(v_falta, format('el diseño tiene %s bloques y deberían ser 6', v_n));
    END IF;

    -- Y EN EL ORDEN DE LA TIENDA DE HOY, que es lo que hace que al aplicar
    -- esto no cambie nada a la vista
    IF (SELECT string_agg(tipo, ',' ORDER BY orden)
          FROM ecommerce.detalle_producto_bloques WHERE detalle_id = v_id)
       <> 'referencia,titulo,forma_pago,precio,cintas,botones' THEN
        v_falta := array_append(v_falta, 'los bloques no están en el orden de la tienda');
    END IF;

    -- Las dos franjas que había
    IF to_regclass('ecommerce.franjas_detalle') IS NOT NULL THEN
        SELECT count(*) INTO v_n FROM ecommerce.franjas_detalle WHERE fde_eliminado_en IS NULL;
        IF v_n <> (SELECT count(*) FROM ecommerce.detalle_producto_cintas
                    WHERE detalle_id = v_id AND deleted_at IS NULL) THEN
            v_falta := array_append(v_falta,
                format('había %s franjas y no se trajeron todas como cintas', v_n));
        END IF;
    END IF;

    -- UN SEGUNDO DISEÑO TIENE QUE PODER NACER: es lo que el `DEFAULT 1` de la
    -- clave le impedía al pie, y por eso se mira aquí antes de que pase
    IF pg_get_serial_sequence('ecommerce.detalle_producto', 'id') IS NULL THEN
        v_falta := array_append(v_falta, 'detalle_producto.id no tiene secuencia');
    END IF;

    -- Dos bloques del mismo tipo, no
    BEGIN
        INSERT INTO ecommerce.detalle_producto_bloques (detalle_id, tipo, orden)
        VALUES (v_id, 'precio', 99);
        v_falta := array_append(v_falta, 'dejó repetir un bloque del mismo tipo');
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    -- Ni un tipo inventado
    BEGIN
        INSERT INTO ecommerce.detalle_producto_bloques (detalle_id, tipo, orden)
        VALUES (v_id, 'carrusel', 99);
        v_falta := array_append(v_falta, 'dejó crear un bloque de un tipo que no existe');
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    -- Los tres disparadores en las tres tablas
    FOR v_n IN
        SELECT count(*) FROM pg_trigger t
         WHERE t.tgrelid IN ('ecommerce.detalle_producto'::regclass,
                             'ecommerce.detalle_producto_bloques'::regclass,
                             'ecommerce.detalle_producto_cintas'::regclass)
           AND NOT t.tgisinternal
    LOOP
        IF v_n <> 9 THEN
            v_falta := array_append(v_falta, format('hay %s disparadores y deberían ser 9', v_n));
        END IF;
    END LOOP;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: el diseño de la ficha, sus seis bloques y sus cintas';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
