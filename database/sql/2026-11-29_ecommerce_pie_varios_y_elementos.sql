-- ============================================================================
-- EL PIE, COMO EL ENCABEZADO: VARIOS, Y CON ELEMENTOS DENTRO DE LA COLUMNA
-- ============================================================================
-- Hasta hoy el pie era UNA fila (`ck_pie_fila_unica CHECK (id = 1)`) con sus
-- columnas y, dentro de cada columna, una lista de enlaces y nada más. Esta
-- migración lo pone a la altura del encabezado y le añade lo que la pantalla
-- de la oficina sabe hacer:
--
--   1. VARIOS PIES, con fechas y uno predeterminado. Exactamente el molde de
--      `ecommerce.encabezado`: `nombre`, `desde`, `hasta`, `activo`,
--      `principal`, el índice único del predeterminado y la misma regla para
--      elegir cuál manda hoy (ver fn_pie_vigente_id, en el fichero de
--      funciones). NO se copia el molde de la oficina (una tabla `footers`
--      aparte): aquí ya existe esta forma, está probada y la tienda ya sabe
--      leerla para el encabezado.
--
--   2. LA COLUMNA DEJA DE SER «UN TÍTULO Y UNA LISTA DE ENLACES». Ahora lleva
--      ELEMENTOS de cuatro tipos: enlace (con sub-enlaces), párrafo, imagen y
--      franja de iconos. Por eso `pie_enlaces` SE RENOMBRA a `pie_elementos`:
--      un párrafo guardado en una tabla llamada «enlaces» es una trampa para
--      el que venga en un año.
--
--   3. ANCHO DE COLUMNA (angosta / normal / ancha), SUB-ENLACES hasta 3
--      niveles y VIGENCIA por elemento, que es lo que permite dejar escrito
--      el enlace de una campaña con semanas de antelación.
--
-- ----------------------------------------------------------------------------
-- LO QUE NO SE PIERDE de lo que ya había aquí y la oficina no tiene: la franja
-- de abajo (`zona`), la imagen de columna con su enlace, el icono por enlace y
-- el aviso de «página oculta». Todo eso sigue igual.
--
-- ----------------------------------------------------------------------------
-- DOS AVISOS QUE NO SE VEN EN EL CÓDIGO:
--
-- * LA AUDITORÍA YA ESCRITA SE REAPUNTA. `auditoria.logs_cambios` guarda el
--   nombre de la tabla en texto (`tabla_nombre`), así que al renombrar la
--   tabla las 41 filas de historia de los enlaces se quedarían señalando a una
--   tabla que ya no existe y el modal de auditoría no las encontraría nunca
--   más. Se les cambia el nombre —y SÓLO el nombre: son las mismas filas, con
--   los mismos ids— y la comprobación del final cuenta que no quede ninguna
--   con el viejo. Es lo único de este fichero que toca la auditoría.
--
-- * EL ENLACE DE LOS DERECHOS SE CONVIERTE EN UN ELEMENTO. `config ->
--   barra_inferior` guardaba el texto y UN enlace; ahora la franja admite
--   varios, y son elementos con `columna_id` nulo (igual que en la oficina).
--   El que hubiera se migra aquí, y en `barra_inferior` se queda sólo el
--   texto.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: comentar el COMMIT y poner un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-29_ecommerce_pie_varios_y_elementos.sql
--
-- Las funciones van aparte, en 2026-11-29_ecommerce_pie_funciones.sql, y ese
-- fichero se aplica DESPUÉS de este.
-- ============================================================================

BEGIN;

-- ============================================================================
-- 1. VARIOS PIES
-- ============================================================================

-- El CHECK de la fila única es justo lo que impedía que hubiera más de uno
ALTER TABLE ecommerce.pie DROP CONSTRAINT IF EXISTS ck_pie_fila_unica;

-- Y LA CLAVE TENÍA `DEFAULT 1`, NO UNA SECUENCIA. Era coherente con una tabla
-- de una sola fila, pero sin esto el segundo pie choca con el primero:
-- «llave duplicada (id)=(1)». La secuencia arranca en el id más alto que haya.
DO $$
BEGIN
    IF pg_get_serial_sequence('ecommerce.pie', 'id') IS NULL THEN
        EXECUTE 'CREATE SEQUENCE IF NOT EXISTS ecommerce.pie_id_seq OWNED BY ecommerce.pie.id';
        EXECUTE 'ALTER TABLE ecommerce.pie ALTER COLUMN id SET DEFAULT nextval(''ecommerce.pie_id_seq'')';
        PERFORM setval('ecommerce.pie_id_seq', COALESCE((SELECT max(id) FROM ecommerce.pie), 1));
        RAISE NOTICE 'ecommerce.pie.id ya tiene secuencia propia';
    END IF;
END
$$;

ALTER TABLE ecommerce.pie
    ADD COLUMN IF NOT EXISTS nombre    varchar(60),
    ADD COLUMN IF NOT EXISTS desde     timestamptz,
    ADD COLUMN IF NOT EXISTS hasta     timestamptz,
    ADD COLUMN IF NOT EXISTS activo    boolean NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS principal boolean NOT NULL DEFAULT false;

-- El que ya existía es el predeterminado: es el que la tienda está pintando
UPDATE ecommerce.pie
   SET nombre    = COALESCE(nombre, 'Pie principal'),
       principal = true,
       activo    = true
 WHERE id = (SELECT min(id) FROM ecommerce.pie)
   AND NOT EXISTS (SELECT 1 FROM ecommerce.pie WHERE principal);

-- Por si quedara alguno sin nombre (no debería): sin nombre no se puede elegir
UPDATE ecommerce.pie SET nombre = 'Pie ' || id WHERE nombre IS NULL;

ALTER TABLE ecommerce.pie ALTER COLUMN nombre SET NOT NULL;

-- UNO Y SÓLO UNO PREDETERMINADO, como en el encabezado: es la red de
-- seguridad del día que no haya ninguna campaña en fecha
CREATE UNIQUE INDEX IF NOT EXISTS uq_pie_principal
    ON ecommerce.pie (principal) WHERE principal;

-- Y el nombre no se repite entre los que se pueden elegir
CREATE UNIQUE INDEX IF NOT EXISTS uq_pie_nombre
    ON ecommerce.pie (lower(btrim(nombre)));

COMMENT ON COLUMN ecommerce.pie.nombre    IS 'Cómo lo llama quien administra: «Pie principal», «Pie de Navidad»';
COMMENT ON COLUMN ecommerce.pie.desde     IS 'Desde cuándo sale. Vacío = vale siempre (es un pie de los de fondo)';
COMMENT ON COLUMN ecommerce.pie.hasta     IS 'Hasta cuándo sale. Vacío = sin fin';
COMMENT ON COLUMN ecommerce.pie.principal IS 'El que sale cuando ninguna campaña está en fecha. Ni se apaga ni se borra';

-- ============================================================================
-- 2. LA COLUMNA: DE QUÉ PIE ES, Y CUÁNTO OCUPA
-- ============================================================================

ALTER TABLE ecommerce.pie_columnas
    ADD COLUMN IF NOT EXISTS pie_id bigint,
    ADD COLUMN IF NOT EXISTS ancho  varchar(10) NOT NULL DEFAULT 'normal';

UPDATE ecommerce.pie_columnas c
   SET pie_id = (SELECT p.id FROM ecommerce.pie p WHERE p.principal)
 WHERE c.pie_id IS NULL;

ALTER TABLE ecommerce.pie_columnas ALTER COLUMN pie_id SET NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_pie_columnas_pie') THEN
        ALTER TABLE ecommerce.pie_columnas
            ADD CONSTRAINT fk_pie_columnas_pie FOREIGN KEY (pie_id) REFERENCES ecommerce.pie (id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_columnas_ancho') THEN
        ALTER TABLE ecommerce.pie_columnas
            ADD CONSTRAINT ck_pie_columnas_ancho CHECK (ancho IN ('angosta', 'normal', 'ancha'));
    END IF;
END
$$;

CREATE INDEX IF NOT EXISTS ix_pie_columnas_pie ON ecommerce.pie_columnas (pie_id);

COMMENT ON COLUMN ecommerce.pie_columnas.ancho IS
    'Cuánto ocupa en la fila: angosta 0.75fr, normal 1fr, ancha 1.5fr. Lo reparte la tienda con grid';

-- ============================================================================
-- 3. `pie_enlaces` PASA A SER `pie_elementos`
-- ============================================================================
-- Se renombra la tabla y todo lo que lleva su nombre pegado (clave primaria,
-- índices, CHECK, secuencia y los tres disparadores de auditoría): si se deja
-- a medias, el siguiente que lea `\d ecommerce.pie_elementos` ve nombres de
-- una tabla que ya no existe.

DO $$
BEGIN
    IF to_regclass('ecommerce.pie_enlaces') IS NOT NULL
       AND to_regclass('ecommerce.pie_elementos') IS NULL THEN

        ALTER TABLE ecommerce.pie_enlaces RENAME TO pie_elementos;

        ALTER INDEX IF EXISTS ecommerce.pk_pie_enlaces               RENAME TO pk_pie_elementos;
        ALTER INDEX IF EXISTS ecommerce.ix_pie_enlaces_columna       RENAME TO ix_pie_elementos_columna;
        ALTER INDEX IF EXISTS ecommerce.ix_pie_enlaces_deleted_at    RENAME TO ix_pie_elementos_deleted_at;

        ALTER TABLE ecommerce.pie_elementos RENAME CONSTRAINT ck_pie_enlaces_texto   TO ck_pie_elementos_texto;
        ALTER TABLE ecommerce.pie_elementos RENAME CONSTRAINT fk_pie_enlaces_columna TO fk_pie_elementos_columna;

        -- La secuencia del bigserial: su nombre no lo cambia el RENAME
        IF to_regclass('ecommerce.pie_enlaces_id_seq') IS NOT NULL THEN
            ALTER SEQUENCE ecommerce.pie_enlaces_id_seq RENAME TO pie_elementos_id_seq;
        END IF;

        ALTER TRIGGER trg_pie_enlaces_audit      ON ecommerce.pie_elementos RENAME TO trg_pie_elementos_audit;
        ALTER TRIGGER trg_pie_enlaces_updated_at ON ecommerce.pie_elementos RENAME TO trg_pie_elementos_updated_at;
        ALTER TRIGGER trg_pie_enlaces_users      ON ecommerce.pie_elementos RENAME TO trg_pie_elementos_users;

        RAISE NOTICE 'pie_enlaces renombrada a pie_elementos';
    END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- LA AUDITORÍA YA ESCRITA, APUNTANDO AL NOMBRE NUEVO
-- ---------------------------------------------------------------------------
-- Son las mismas filas y los mismos ids: lo único que cambia es el nombre de
-- la tabla a la que señalan. Si no se hace, el modal de auditoría de un
-- enlace que lleva meses en el pie sale vacío.
UPDATE auditoria.logs_cambios
   SET tabla_nombre = 'pie_elementos'
 WHERE schema_nombre = 'ecommerce' AND tabla_nombre = 'pie_enlaces';

-- ---------------------------------------------------------------------------
-- LOS CAMPOS NUEVOS DEL ELEMENTO
-- ---------------------------------------------------------------------------

ALTER TABLE ecommerce.pie_elementos
    -- De qué tipo es. Los que ya estaban son todos enlaces, y el DEFAULT los
    -- deja bien sin tener que recorrerlos.
    ADD COLUMN IF NOT EXISTS tipo      varchar(10) NOT NULL DEFAULT 'enlace',
    -- DE QUIÉN CUELGA. Con `columna_id` es un elemento de una columna; con
    -- `pie_id` es uno de la franja de derechos, que no tiene columna.
    ADD COLUMN IF NOT EXISTS pie_id    bigint,
    ADD COLUMN IF NOT EXISTS padre_id  bigint,
    -- Entre qué fechas se ve, como en el encabezado. Vacías: siempre.
    ADD COLUMN IF NOT EXISTS desde     timestamptz,
    ADD COLUMN IF NOT EXISTS hasta     timestamptz,
    -- Cómo se pinta el texto. En nulo = lo que diga el pie, que es lo normal.
    ADD COLUMN IF NOT EXISTS negrita    boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS cursiva    boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS mayusculas boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS tamano     smallint,
    ADD COLUMN IF NOT EXISTS color      varchar(7),
    ADD COLUMN IF NOT EXISTS color_icono varchar(7),
    -- El elemento imagen
    ADD COLUMN IF NOT EXISTS imagen       varchar(255),
    ADD COLUMN IF NOT EXISTS imagen_alt   varchar(150),
    ADD COLUMN IF NOT EXISTS ancho        smallint,
    -- La franja de iconos: qué son y con qué pinta
    ADD COLUMN IF NOT EXISTS iconos_tipo       varchar(10),
    ADD COLUMN IF NOT EXISTS forma             varchar(10),
    ADD COLUMN IF NOT EXISTS alto              smallint,
    ADD COLUMN IF NOT EXISTS color_fondo_icono varchar(7),
    ADD COLUMN IF NOT EXISTS color_contorno    varchar(7);

-- Un párrafo son hasta 500 caracteres; el texto de un enlace, 60 (eso lo
-- comprueba la función, no la columna: el tope depende del tipo)
ALTER TABLE ecommerce.pie_elementos ALTER COLUMN texto TYPE varchar(500);

-- La franja de derechos no tiene columna, así que `columna_id` deja de ser
-- obligatorio. Lo que sí es obligatorio es tener UNO de los dos padres.
ALTER TABLE ecommerce.pie_elementos ALTER COLUMN columna_id DROP NOT NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_pie_elementos_pie') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT fk_pie_elementos_pie FOREIGN KEY (pie_id) REFERENCES ecommerce.pie (id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_pie_elementos_padre') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT fk_pie_elementos_padre FOREIGN KEY (padre_id) REFERENCES ecommerce.pie_elementos (id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_elementos_tipo') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT ck_pie_elementos_tipo CHECK (tipo IN ('enlace', 'parrafo', 'imagen', 'iconos'));
    END IF;
    -- O DE UNA COLUMNA, O DE LA FRANJA DE DERECHOS. Nunca de las dos ni de
    -- ninguna: sin esto, un elemento huérfano no se ve en ninguna pantalla y
    -- nadie se entera de que está ahí.
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_elementos_lugar') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT ck_pie_elementos_lugar CHECK (
                (columna_id IS NOT NULL AND pie_id IS NULL)
             OR (columna_id IS NULL     AND pie_id IS NOT NULL));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_elementos_iconos_tipo') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT ck_pie_elementos_iconos_tipo
                CHECK (iconos_tipo IS NULL OR iconos_tipo IN ('redes', 'logos'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_elementos_forma') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT ck_pie_elementos_forma
                CHECK (forma IS NULL OR forma IN ('circulo', 'cuadrado', 'sin_fondo'));
    END IF;
    -- UN ELEMENTO NO PUEDE COLGAR DE SÍ MISMO. El resto de los bucles los
    -- corta fn_pie_elementos_mover, que es la única que cambia de padre.
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_elementos_padre_distinto') THEN
        ALTER TABLE ecommerce.pie_elementos
            ADD CONSTRAINT ck_pie_elementos_padre_distinto CHECK (padre_id IS NULL OR padre_id <> id);
    END IF;
END
$$;

CREATE INDEX IF NOT EXISTS ix_pie_elementos_pie   ON ecommerce.pie_elementos (pie_id);
CREATE INDEX IF NOT EXISTS ix_pie_elementos_padre ON ecommerce.pie_elementos (padre_id);

COMMENT ON TABLE ecommerce.pie_elementos IS
    'Lo que va dentro de una columna del pie (o en la franja de derechos, con columna_id nulo): '
    'enlaces con sus sub-enlaces, párrafos, imágenes y franjas de iconos. '
    'Se llamaba pie_enlaces hasta el 29/11/2026';

COMMENT ON COLUMN ecommerce.pie_elementos.tipo   IS 'enlace | parrafo | imagen | iconos';
COMMENT ON COLUMN ecommerce.pie_elementos.pie_id IS 'Sólo en los de la franja de derechos: ahí no hay columna';
COMMENT ON COLUMN ecommerce.pie_elementos.ancho  IS 'Ancho de la imagen en píxeles. Vacío: el que tenga';
COMMENT ON COLUMN ecommerce.pie_elementos.alto   IS 'Alto de los iconos de la franja en píxeles';

-- ============================================================================
-- 4. LOS ICONOS DE UNA FRANJA
-- ============================================================================
-- Una fila de redes sociales, o de logos (bancos, tarjetas, sellos). Son hijos
-- de un elemento de tipo `iconos` y no de la columna: moviendo el elemento se
-- mueve la fila entera.
--
-- La clave se llama `id` y lleva las seis columnas de auditoría de la casa
-- porque el disparador `fn_auditar_cambios()` graba `NEW.id` a pelo: con la
-- clave prefijada no habría auditoría (ver la nota de 2026-11-29 sobre esto).

CREATE TABLE IF NOT EXISTS ecommerce.pie_iconos (
    id            bigserial,
    elemento_id   bigint      NOT NULL,
    -- De redes: el nombre del dibujo que la tienda sabe pintar ('facebook')
    red           varchar(30),
    -- De logos: el fichero subido en la biblioteca de imágenes
    imagen        varchar(255),
    imagen_alt    varchar(150),
    enlace        varchar(250),
    nueva_pestana boolean     NOT NULL DEFAULT false,
    orden         integer     NOT NULL DEFAULT 0,
    activo        boolean     NOT NULL DEFAULT true,
    created_at    timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by    varchar(100),
    updated_by    varchar(100),
    deleted_at    timestamptz,
    deleted_by    varchar(100),
    CONSTRAINT pk_pie_iconos PRIMARY KEY (id),
    CONSTRAINT fk_pie_iconos_elemento FOREIGN KEY (elemento_id)
        REFERENCES ecommerce.pie_elementos (id)
);

CREATE INDEX IF NOT EXISTS ix_pie_iconos_elemento   ON ecommerce.pie_iconos (elemento_id);
CREATE INDEX IF NOT EXISTS ix_pie_iconos_deleted_at ON ecommerce.pie_iconos (deleted_at) WHERE deleted_at IS NOT NULL;

COMMENT ON TABLE ecommerce.pie_iconos IS
    'Los iconos de una franja del pie: redes sociales, o logos de bancos y tarjetas';

-- Los tres de la casa. `CREATE OR REPLACE TRIGGER` para poder volver a aplicar
-- el fichero sin que se dupliquen.
CREATE OR REPLACE TRIGGER trg_pie_iconos_audit
    AFTER INSERT OR DELETE OR UPDATE ON ecommerce.pie_iconos
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_auditar_cambios();

CREATE OR REPLACE TRIGGER trg_pie_iconos_updated_at
    BEFORE UPDATE ON ecommerce.pie_iconos
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_update_updated_at_column();

CREATE OR REPLACE TRIGGER trg_pie_iconos_users
    BEFORE INSERT OR UPDATE ON ecommerce.pie_iconos
    FOR EACH ROW EXECUTE FUNCTION auditoria.fn_set_audit_users();

-- ============================================================================
-- 5. EL ENLACE DE LOS DERECHOS, CONVERTIDO EN ELEMENTO
-- ============================================================================
-- `barra_inferior` guardaba {texto, enlace_texto, enlace, enlace_nueva_pestana}
-- y la franja sólo podía llevar UN enlace. Ahora lleva los que hagan falta, y
-- son elementos con `columna_id` nulo. El que hubiera se trae aquí y se le
-- quitan las tres claves al JSON, que si no quedarían pintándose dos veces.

DO $$
DECLARE
    v_pie    record;
    v_texto  text;
    v_enlace text;
BEGIN
    FOR v_pie IN SELECT id, config FROM ecommerce.pie LOOP
        v_texto  := nullif(btrim(COALESCE(v_pie.config -> 'barra_inferior' ->> 'enlace_texto', '')), '');
        v_enlace := nullif(btrim(COALESCE(v_pie.config -> 'barra_inferior' ->> 'enlace', '')), '');

        IF v_texto IS NOT NULL AND v_enlace IS NOT NULL THEN
            -- Sin duplicar si el fichero se vuelve a aplicar
            IF NOT EXISTS (SELECT 1 FROM ecommerce.pie_elementos
                            WHERE pie_id = v_pie.id AND texto = v_texto AND deleted_at IS NULL) THEN
                INSERT INTO ecommerce.pie_elementos
                       (pie_id, tipo, texto, enlace, nueva_pestana, orden, activo)
                VALUES (v_pie.id, 'enlace', v_texto, v_enlace,
                        COALESCE((v_pie.config -> 'barra_inferior' -> 'enlace_nueva_pestana')::boolean, false),
                        1, true);
                RAISE NOTICE 'Pie %: el enlace «%» de los derechos ahora es un elemento', v_pie.id, v_texto;
            END IF;
        END IF;

        UPDATE ecommerce.pie
           SET config = jsonb_set(config, '{barra_inferior}',
                   (COALESCE(config -> 'barra_inferior', '{}'::jsonb)
                      - 'enlace_texto' - 'enlace' - 'enlace_nueva_pestana'))
         WHERE id = v_pie.id
           AND config -> 'barra_inferior' ?| ARRAY['enlace_texto', 'enlace', 'enlace_nueva_pestana'];
    END LOOP;
END
$$;

-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_n     integer;
BEGIN
    -- ---------- Varios pies ----------
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_pie_fila_unica') THEN
        v_falta := array_append(v_falta, 'el pie sigue limitado a una fila');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM ecommerce.pie WHERE principal) THEN
        v_falta := array_append(v_falta, 'no hay pie predeterminado');
    END IF;
    IF EXISTS (SELECT 1 FROM ecommerce.pie WHERE nombre IS NULL) THEN
        v_falta := array_append(v_falta, 'hay pies sin nombre');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'ecommerce' AND indexname = 'uq_pie_principal') THEN
        v_falta := array_append(v_falta, 'falta el índice del predeterminado');
    END IF;
    -- Y QUE SE PUEDA CREAR UN SEGUNDO: es lo que el DEFAULT 1 impedía
    IF pg_get_serial_sequence('ecommerce.pie', 'id') IS NULL THEN
        v_falta := array_append(v_falta, 'ecommerce.pie.id sigue sin secuencia: el segundo pie choca con el primero');
    END IF;

    -- ---------- La columna ----------
    IF EXISTS (SELECT 1 FROM ecommerce.pie_columnas WHERE pie_id IS NULL) THEN
        v_falta := array_append(v_falta, 'hay columnas sin pie');
    END IF;
    IF EXISTS (SELECT 1 FROM ecommerce.pie_columnas WHERE ancho NOT IN ('angosta', 'normal', 'ancha')) THEN
        v_falta := array_append(v_falta, 'hay columnas con un ancho que no existe');
    END IF;

    -- ---------- El renombrado ----------
    IF to_regclass('ecommerce.pie_elementos') IS NULL THEN
        v_falta := array_append(v_falta, 'no existe pie_elementos');
    END IF;
    IF to_regclass('ecommerce.pie_enlaces') IS NOT NULL THEN
        v_falta := array_append(v_falta, 'pie_enlaces sigue existiendo: el renombrado quedó a medias');
    END IF;
    -- Los tres disparadores, con su nombre nuevo
    SELECT count(*) INTO v_n FROM pg_trigger t
      WHERE t.tgrelid = 'ecommerce.pie_elementos'::regclass AND NOT t.tgisinternal;
    IF v_n <> 3 THEN
        v_falta := array_append(v_falta, format('pie_elementos tiene %s disparadores y deberían ser 3', v_n));
    END IF;
    -- Y LA HISTORIA, APUNTANDO AL NOMBRE NUEVO
    SELECT count(*) INTO v_n FROM auditoria.logs_cambios
      WHERE schema_nombre = 'ecommerce' AND tabla_nombre = 'pie_enlaces';
    IF v_n > 0 THEN
        v_falta := array_append(v_falta,
            format('quedan %s filas de auditoría apuntando a pie_enlaces', v_n));
    END IF;

    -- ---------- El elemento ----------
    IF EXISTS (SELECT 1 FROM ecommerce.pie_elementos WHERE tipo IS NULL) THEN
        v_falta := array_append(v_falta, 'hay elementos sin tipo');
    END IF;
    -- Los que ya estaban son enlaces, y ninguno se quedó sin columna
    IF EXISTS (SELECT 1 FROM ecommerce.pie_elementos WHERE columna_id IS NULL AND pie_id IS NULL) THEN
        v_falta := array_append(v_falta, 'hay elementos que no están ni en una columna ni en los derechos');
    END IF;
    -- LOS DOS CHECK, PUESTOS A PRUEBA DE VERDAD: que la restricción exista en
    -- `pg_constraint` no dice que esté escrita bien, y éstas son las dos que
    -- impiden un elemento que no se vea en ninguna pantalla.
    BEGIN
        INSERT INTO ecommerce.pie_elementos (columna_id, pie_id, tipo, texto, orden)
        VALUES (NULL, NULL, 'enlace', 'ZZ prueba sin lugar', 1);
        v_falta := array_append(v_falta, 'dejó crear un elemento sin columna y sin pie');
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO ecommerce.pie_elementos (pie_id, tipo, texto, orden)
        VALUES ((SELECT id FROM ecommerce.pie WHERE principal), 'cualquiera', 'ZZ prueba tipo', 1);
        v_falta := array_append(v_falta, 'dejó crear un elemento de un tipo que no existe');
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    -- ---------- Los iconos ----------
    IF to_regclass('ecommerce.pie_iconos') IS NULL THEN
        v_falta := array_append(v_falta, 'no existe pie_iconos');
    ELSE
        SELECT count(*) INTO v_n FROM pg_trigger t
          WHERE t.tgrelid = 'ecommerce.pie_iconos'::regclass AND NOT t.tgisinternal;
        IF v_n <> 3 THEN
            v_falta := array_append(v_falta, format('pie_iconos tiene %s disparadores y deberían ser 3', v_n));
        END IF;
    END IF;

    -- ---------- Los derechos ----------
    IF EXISTS (SELECT 1 FROM ecommerce.pie WHERE config -> 'barra_inferior' ? 'enlace') THEN
        v_falta := array_append(v_falta, 'la barra inferior sigue guardando su enlace en el JSON');
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: varios pies, columnas con ancho, pie_elementos con sus tipos y pie_iconos';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
