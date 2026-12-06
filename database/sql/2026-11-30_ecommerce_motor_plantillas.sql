-- ============================================================================
-- EL MOTOR DE PLANTILLAS DEL CUERPO DE LAS PÁGINAS  (ETAPA 1 de 5)
-- ============================================================================
-- Hoy los tipos de sección viven EN EL CÓDIGO: una tabla
-- `ecommerce.inicio_secciones` de 45 columnas —una por cada ajuste que pueda
-- tener cualquier tipo— y una `clave` fija que el `@switch` de la tienda sabe
-- pintar. Añadir un tipo es añadir columnas que las demás secciones dejan a
-- nulo.
--
-- Esto trae el motor del CRM de la oficina: los tipos pasan a ser DATOS. Una
-- plantilla dice qué campos tiene una sección de ese tipo, de qué tipo es cada
-- campo, qué valor trae de fábrica y en qué pestaña del editor sale; la sección
-- guarda SÓLO LO QUE SE CAMBIÓ, en un jsonb.
--
-- ----------------------------------------------------------------------------
-- LAS CINCO ETAPAS, Y POR QUÉ ESTE ORDEN
-- ----------------------------------------------------------------------------
--   1. (ESTE FICHERO) Las tablas y el catálogo. NADIE LAS LEE TODAVÍA: la
--      tienda y el CRM siguen con `inicio_secciones`, intactos.
--   2. La mudanza de las secciones que ya existen, con la prueba de que el json
--      que recibe la tienda sale IDÉNTICO.
--   3. El cambio de aguja: la función pública y la pantalla del CRM pasan al
--      modelo nuevo A LA VEZ (si sólo cambiara una, la otra escribiría o leería
--      una tabla que ya no manda).
--   4. Jubilar `inicio_secciones`.
--   5. Los tipos que aquí no existen (cinta promocional, cuenta regresiva…).
--
-- Partirlo así es lo que permite parar en cualquier etapa sin dejar la tienda
-- a medias.
--
-- ----------------------------------------------------------------------------
-- LAS TRES DIFERENCIAS CON LA OFICINA
-- ----------------------------------------------------------------------------
-- 1. LA GALERÍA Y EL GRUPO DE PRODUCTOS SON COLUMNAS, NO ELEMENTOS. Allá las
--    imágenes de un banner son filas de `seccion_elementos`. Aquí las galerías
--    son una pantalla con vida propia —con su papelera y sus imágenes
--    programadas por fechas— y los grupos de productos son otra. Meterlas en
--    el jsonb de la sección sería perder la clave foránea de verdad y dejar
--    secciones apuntando a una galería borrada. Así que `secciones` lleva
--    `galeria_id` y `grupo_id` como columnas con su FK, y la plantilla dice de
--    cuál de las dos come (`fuente`).
--
--    `seccion_elementos` SÍ se crea y SÍ se va a usar: es lo que necesitan los
--    tipos nuevos (las frases e iconos de una cinta, los afiches), que no salen
--    de ninguna otra pantalla.
--
-- 2. LA VIGENCIA ES POR SECCIÓN. Allá una sección se ve o no se ve; aquí
--    además tiene `desde` y `hasta`, que es lo que hay hoy y se usa.
--
-- 3. `alcance` ES 'seccion' O 'tarjeta'. Allá a la segunda la llaman
--    'componente'; aquí sólo hay un componente y es la tarjeta de producto.
--
-- ----------------------------------------------------------------------------
-- LOS VALORES SE GUARDAN POR CLAVE, NO POR ID DE CAMPO
-- ----------------------------------------------------------------------------
-- `secciones.valores` es `{"alto": "amplia", "forma": "cuadrado"}`. Por eso el
-- catálogo se puede volver a sembrar entero —los ids cambian— sin que ninguna
-- sección pierda nada.
--
-- ----------------------------------------------------------------------------
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_motor_plantillas.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 0. UNA FOTO DE LO QUE HAY ANTES DE EMPEZAR
-- ----------------------------------------------------------------------------
-- Para poder demostrar al final que esta etapa NO TOCÓ NI UNA FILA de lo que la
-- tienda está leyendo ahora mismo.
--
-- SE CUENTA AQUÍ Y NO SE ESCRIBE EL NÚMERO A MANO porque Leonardo está
-- trabajando en la misma base: un «tienen que ser 51» envejece en diez minutos
-- y avisa de un problema que no existe.
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE antes_de_todo ON COMMIT DROP AS
SELECT (SELECT count(*) FROM ecommerce.inicio_secciones) AS secciones_viejas,
       (SELECT count(*) FROM ecommerce.cuerpos)          AS cuerpos,
       (SELECT md5(string_agg(x.fila::text, '|' ORDER BY x.fila))
          FROM (SELECT s FROM ecommerce.inicio_secciones s) AS x(fila)) AS huella;

-- ----------------------------------------------------------------------------
-- 1. EL CATÁLOGO DE PLANTILLAS
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.plantillas (
    id          bigserial    PRIMARY KEY,
    -- El que la tienda conoce: es el que viaja como `clave` en el json público,
    -- así que cambiarlo es cambiar lo que la tienda sabe pintar.
    codigo      varchar(40)  NOT NULL,
    nombre      varchar(100) NOT NULL,
    descripcion varchar(250),
    -- 'seccion' se pone en un cuerpo; 'tarjeta' es el estilo de las tarjetas de
    -- otra plantilla y no se pone sola en ninguna parte.
    alcance     varchar(10)  NOT NULL DEFAULT 'seccion',
    -- Qué plantilla de tarjeta usan sus productos (sólo las que enseñan tarjetas)
    tarjeta_id  bigint       NULL REFERENCES ecommerce.plantillas(id),
    -- De dónde saca lo que enseña: 'galeria', 'grupo', 'categorias', 'marcas',
    -- 'catalogo' o 'propio' (de sus propios elementos).
    fuente      varchar(20)  NOT NULL DEFAULT 'propio',
    -- El dibujo del catálogo cuando se elige qué sección añadir (Font Awesome)
    icono       varchar(40),
    orden       integer      NOT NULL DEFAULT 0,
    activo      boolean      NOT NULL DEFAULT true,
    created_at  timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by  varchar(100),
    updated_by  varchar(100)
);

COMMENT ON TABLE ecommerce.plantillas IS
    'Los tipos de sección del cuerpo de una página. El `codigo` es lo que la tienda recibe como `clave`.';

ALTER TABLE ecommerce.plantillas DROP CONSTRAINT IF EXISTS plantillas_alcance_check;
ALTER TABLE ecommerce.plantillas ADD CONSTRAINT plantillas_alcance_check
    CHECK (alcance IN ('seccion', 'tarjeta'));

ALTER TABLE ecommerce.plantillas DROP CONSTRAINT IF EXISTS plantillas_fuente_check;
ALTER TABLE ecommerce.plantillas ADD CONSTRAINT plantillas_fuente_check
    CHECK (fuente IN ('galeria', 'grupo', 'categorias', 'marcas', 'catalogo', 'propio'));

-- UNA TARJETA NO LLEVA TARJETA: si no, se podrían encadenar y el editor no
-- sabría dónde parar.
ALTER TABLE ecommerce.plantillas DROP CONSTRAINT IF EXISTS ck_plantillas_tarjeta;
ALTER TABLE ecommerce.plantillas ADD CONSTRAINT ck_plantillas_tarjeta
    CHECK (alcance = 'seccion' OR tarjeta_id IS NULL);

DROP INDEX IF EXISTS ecommerce.ux_plantillas_codigo;
CREATE UNIQUE INDEX ux_plantillas_codigo ON ecommerce.plantillas (codigo);


-- ----------------------------------------------------------------------------
-- 2. LAS LISTAS QUE ACEPTA UNA PLANTILLA
-- ----------------------------------------------------------------------------
-- «Esta plantilla lleva de 2 a 6 imágenes», «lleva una lista de piezas». Lo que
-- de verdad se mete en ellas son los `seccion_elementos`.
--
-- HOY NINGUNA DE LAS OCHO PLANTILLAS DE AQUÍ USA ESTO, y está bien: las de hoy
-- comen de una galería o de un grupo de productos. Se crea ahora porque es
-- parte del motor y porque los tipos de la etapa 5 no se pueden hacer sin ella;
-- crearla entonces sería tocar otra vez las mismas funciones.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.plantilla_contenidos (
    id             bigserial    PRIMARY KEY,
    plantilla_id   bigint       NOT NULL REFERENCES ecommerce.plantillas(id) ON DELETE CASCADE,
    clave          varchar(40)  NOT NULL,
    etiqueta       varchar(100) NOT NULL,
    ayuda          varchar(250),
    -- 'imagen' (un fichero), 'grupo', 'producto' o 'pieza' (una frase o un
    -- grupo de iconos: todo vive en sus valores)
    tipo           varchar(10)  NOT NULL,
    minimo         integer      NOT NULL DEFAULT 0,
    -- NULL = sin tope
    maximo         integer      NULL,
    acepta_movil   boolean      NOT NULL DEFAULT false,
    peso_maximo_kb integer      NULL,
    -- Medida EXIGIDA (la valida quien sube); las «recomendado» sólo informan
    imagen_ancho   integer      NULL,
    imagen_alto    integer      NULL,
    recomendado_ancho       integer NULL,
    recomendado_alto        integer NULL,
    recomendado_movil_ancho integer NULL,
    recomendado_movil_alto  integer NULL,
    -- La lista sale DENTRO de las tarjetas (los logos de un afiche, por ejemplo)
    en_tarjetas    boolean      NOT NULL DEFAULT false,
    orden          integer      NOT NULL DEFAULT 0,
    created_at     timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at     timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by     varchar(100),
    updated_by     varchar(100)
);

ALTER TABLE ecommerce.plantilla_contenidos DROP CONSTRAINT IF EXISTS plantilla_contenidos_tipo_check;
ALTER TABLE ecommerce.plantilla_contenidos ADD CONSTRAINT plantilla_contenidos_tipo_check
    CHECK (tipo IN ('imagen', 'grupo', 'producto', 'pieza'));

ALTER TABLE ecommerce.plantilla_contenidos DROP CONSTRAINT IF EXISTS ck_plantilla_contenidos_cantidad;
ALTER TABLE ecommerce.plantilla_contenidos ADD CONSTRAINT ck_plantilla_contenidos_cantidad
    CHECK (minimo >= 0 AND (maximo IS NULL OR maximo >= minimo));

DROP INDEX IF EXISTS ecommerce.ux_plantilla_contenidos_clave;
CREATE UNIQUE INDEX ux_plantilla_contenidos_clave
    ON ecommerce.plantilla_contenidos (plantilla_id, clave);


-- ----------------------------------------------------------------------------
-- 3. LOS CAMPOS DE UNA PLANTILLA
-- ----------------------------------------------------------------------------
-- Cada ajuste que hoy es una columna de `inicio_secciones` es aquí una fila de
-- ésta. `defecto` es lo que vale si la sección no lo cambió, y por eso
-- `secciones.valores` sólo guarda lo cambiado: el día que se decida que el alto
-- de fábrica es otro, cambia para todas las que no lo tocaron.
--
-- `contenido_id` NO ES NULO cuando el campo es de CADA ELEMENTO de una lista
-- (el pie de una imagen, el color de una pieza) en vez de la sección entera.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.plantilla_campos (
    id            bigserial    PRIMARY KEY,
    plantilla_id  bigint       NOT NULL REFERENCES ecommerce.plantillas(id) ON DELETE CASCADE,
    -- Si va lleno, el campo es de cada elemento de esa lista, no de la sección
    contenido_id  bigint       NULL REFERENCES ecommerce.plantilla_contenidos(id) ON DELETE CASCADE,
    -- Dentro de una lista de piezas, de qué clase de pieza es ('frase', 'iconos')
    pieza         varchar(20)  NULL,
    clave         varchar(40)  NOT NULL,
    etiqueta      varchar(100) NOT NULL,
    ayuda         varchar(250),
    tipo          varchar(20)  NOT NULL,
    -- Para 'entero': el rango. Para 'texto': `largo_maximo`.
    minimo        integer      NULL,
    maximo        integer      NULL,
    largo_maximo  integer      NULL,
    -- Para 'opcion': las que hay. Vacío en los demás tipos.
    opciones      text[]       NULL,
    defecto       text         NULL,
    obligatorio   boolean      NOT NULL DEFAULT false,
    -- EN QUÉ PESTAÑA DEL EDITOR SALE. Null = en la de siempre ('diseno').
    pestana       varchar(20)  NOT NULL DEFAULT 'diseno',
    -- Este campo es el fondo de la sección: el fondo global de la página lo pisa
    fondo_seccion boolean      NOT NULL DEFAULT false,
    orden         integer      NOT NULL DEFAULT 0,
    created_at    timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by    varchar(100),
    updated_by    varchar(100)
);

-- El vocabulario de tipos es el de la oficina, más 'galeria' y 'grupo', que
-- aquí son un selector de otra pantalla y no una lista de elementos.
ALTER TABLE ecommerce.plantilla_campos DROP CONSTRAINT IF EXISTS plantilla_campos_tipo_check;
ALTER TABLE ecommerce.plantilla_campos ADD CONSTRAINT plantilla_campos_tipo_check
    CHECK (tipo IN ('texto', 'texto_formato', 'entero', 'color', 'booleano', 'fuente',
                    'enlace', 'opcion', 'fecha_hora', 'iconos', 'imagen', 'galeria', 'grupo'));

ALTER TABLE ecommerce.plantilla_campos DROP CONSTRAINT IF EXISTS plantilla_campos_pestana_check;
ALTER TABLE ecommerce.plantilla_campos ADD CONSTRAINT plantilla_campos_pestana_check
    CHECK (pestana IN ('contenido', 'texto', 'diseno', 'cuando', 'tarjeta'));

-- UN CAMPO 'opcion' SIN OPCIONES NO SE PUEDE CONTESTAR, y uno de otro tipo con
-- opciones promete una lista que nadie va a leer.
ALTER TABLE ecommerce.plantilla_campos DROP CONSTRAINT IF EXISTS ck_plantilla_campos_opciones;
ALTER TABLE ecommerce.plantilla_campos ADD CONSTRAINT ck_plantilla_campos_opciones
    CHECK ((tipo = 'opcion') = (opciones IS NOT NULL AND array_length(opciones, 1) > 0));

-- Y SU VALOR DE FÁBRICA TIENE QUE SER UNA DE ELLAS
ALTER TABLE ecommerce.plantilla_campos DROP CONSTRAINT IF EXISTS ck_plantilla_campos_defecto;
ALTER TABLE ecommerce.plantilla_campos ADD CONSTRAINT ck_plantilla_campos_defecto
    CHECK (tipo <> 'opcion' OR defecto IS NULL OR defecto = ANY (opciones));

DROP INDEX IF EXISTS ecommerce.ux_plantilla_campos_clave;
CREATE UNIQUE INDEX ux_plantilla_campos_clave
    ON ecommerce.plantilla_campos (plantilla_id, coalesce(contenido_id, 0), coalesce(pieza, ''), clave);


-- ----------------------------------------------------------------------------
-- 4. LAS SECCIONES DE UN CUERPO
-- ----------------------------------------------------------------------------
-- La que sustituye a `inicio_secciones`. De las 45 columnas de aquélla quedan
-- CINCO que no son presentación: de qué cuerpo es, de qué tipo, cómo se llama,
-- en qué orden va y si se ve. Todo lo demás es `valores`.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.secciones (
    id           bigserial    PRIMARY KEY,
    cuerpo_id    bigint       NOT NULL REFERENCES ecommerce.cuerpos(id),
    plantilla_id bigint       NOT NULL REFERENCES ecommerce.plantillas(id),
    -- Cómo la llamamos NOSOTROS en la lista del CRM. Lo que lee el cliente es
    -- el `titulo`, que va en los valores.
    nombre       varchar(100) NOT NULL,
    orden        integer      NOT NULL DEFAULT 0,
    visible      boolean      NOT NULL DEFAULT true,
    -- DE DÓNDE COME, con clave foránea de verdad (ver la cabecera)
    galeria_id   bigint       NULL REFERENCES ecommerce.galerias(id),
    grupo_id     bigint       NULL REFERENCES ecommerce.grupos_productos(id),
    -- SÓLO LO QUE SE CAMBIÓ; lo que falta lo pone el campo de la plantilla
    valores         jsonb     NOT NULL DEFAULT '{}'::jsonb,
    valores_tarjeta jsonb     NOT NULL DEFAULT '{}'::jsonb,
    -- La vigencia, que la oficina no tiene y aquí sí se usa
    desde        timestamptz  NULL,
    hasta        timestamptz  NULL,
    created_at   timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at   timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by   varchar(100),
    updated_by   varchar(100),
    deleted_at   timestamptz,
    deleted_by   varchar(100)
);

COMMENT ON TABLE ecommerce.secciones IS
    'Las secciones del cuerpo de una página. Sustituye a inicio_secciones: lo que allí eran 45 columnas aquí es `valores`.';

ALTER TABLE ecommerce.secciones DROP CONSTRAINT IF EXISTS ck_secciones_valores;
ALTER TABLE ecommerce.secciones ADD CONSTRAINT ck_secciones_valores
    CHECK (jsonb_typeof(valores) = 'object' AND jsonb_typeof(valores_tarjeta) = 'object');

DROP INDEX IF EXISTS ecommerce.ix_secciones_cuerpo;
CREATE INDEX ix_secciones_cuerpo ON ecommerce.secciones (cuerpo_id, orden, id)
 WHERE deleted_at IS NULL;

DROP INDEX IF EXISTS ecommerce.ix_secciones_grupo;
CREATE INDEX ix_secciones_grupo ON ecommerce.secciones (grupo_id) WHERE grupo_id IS NOT NULL;


-- ----------------------------------------------------------------------------
-- 5. LOS ELEMENTOS DE UNA SECCIÓN
-- ----------------------------------------------------------------------------
-- Lo que llena las listas de la plantilla. Hoy no lo usa ninguna de las ocho
-- —comen de una galería o de un grupo—, y es lo que van a usar los tipos
-- nuevos: las frases y los iconos de una cinta, los afiches, los logos.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ecommerce.seccion_elementos (
    id           bigserial    PRIMARY KEY,
    seccion_id   bigint       NOT NULL REFERENCES ecommerce.secciones(id) ON DELETE CASCADE,
    contenido_id bigint       NOT NULL REFERENCES ecommerce.plantilla_contenidos(id),
    orden        integer      NOT NULL DEFAULT 0,
    -- Para las listas de tipo 'imagen': el NOMBRE del fichero, nunca la dirección
    imagen       varchar(200) NULL,
    imagen_movil varchar(200) NULL,
    -- Para las de 'grupo' y 'producto'
    grupo_id     bigint       NULL REFERENCES ecommerce.grupos_productos(id),
    producto_id  bigint       NULL,
    valores      jsonb        NOT NULL DEFAULT '{}'::jsonb,
    created_at   timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at   timestamptz  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by   varchar(100),
    updated_by   varchar(100)
);

ALTER TABLE ecommerce.seccion_elementos DROP CONSTRAINT IF EXISTS ck_seccion_elementos_valores;
ALTER TABLE ecommerce.seccion_elementos ADD CONSTRAINT ck_seccion_elementos_valores
    CHECK (jsonb_typeof(valores) = 'object');

DROP INDEX IF EXISTS ecommerce.ix_seccion_elementos;
CREATE INDEX ix_seccion_elementos ON ecommerce.seccion_elementos (seccion_id, contenido_id, orden, id);


-- ----------------------------------------------------------------------------
-- 6. LOS DISPARADORES
-- ----------------------------------------------------------------------------
-- Los tres de siempre en las cinco. `_audit` escribe en auditoria.logs_cambios
-- y graba `NEW.id` a pelo: por eso TODAS tienen la clave llamada `id`.
--
-- EL CATÁLOGO TAMBIÉN SE AUDITA. No lo toca el cliente, pero cambiar el valor
-- de fábrica de un campo cambia lo que se ve en todas las secciones que no lo
-- tocaron: es justo el cambio que nadie recuerda haber hecho.
-- ----------------------------------------------------------------------------
DO $disparadores$
DECLARE
    v_tabla text;
BEGIN
    FOREACH v_tabla IN ARRAY ARRAY['plantillas', 'plantilla_contenidos', 'plantilla_campos',
                                   'secciones', 'seccion_elementos'] LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS trg_%1$s_audit ON ecommerce.%1$I', v_tabla);
        EXECUTE format('CREATE TRIGGER trg_%1$s_audit AFTER INSERT OR DELETE OR UPDATE ON ecommerce.%1$I
                        FOR EACH ROW EXECUTE FUNCTION auditoria.fn_auditar_cambios()', v_tabla);

        EXECUTE format('DROP TRIGGER IF EXISTS trg_%1$s_updated_at ON ecommerce.%1$I', v_tabla);
        EXECUTE format('CREATE TRIGGER trg_%1$s_updated_at BEFORE UPDATE ON ecommerce.%1$I
                        FOR EACH ROW EXECUTE FUNCTION auditoria.fn_update_updated_at_column()', v_tabla);

        EXECUTE format('DROP TRIGGER IF EXISTS trg_%1$s_users ON ecommerce.%1$I', v_tabla);
        EXECUTE format('CREATE TRIGGER trg_%1$s_users BEFORE INSERT OR UPDATE ON ecommerce.%1$I
                        FOR EACH ROW EXECUTE FUNCTION auditoria.fn_set_audit_users()', v_tabla);
    END LOOP;
END
$disparadores$;


-- ----------------------------------------------------------------------------
-- 7. EL VALOR QUE SE VE DE UN CAMPO
-- ----------------------------------------------------------------------------
-- El guardado o, si la sección no lo tocó, el de fábrica de la plantilla. Es la
-- pieza central del motor: todo lo que lee una sección pasa por aquí.
--
-- DEVUELVE text Y NO jsonb a propósito: los valores de `inicio_secciones` son
-- texto —colores, opciones, números guardados como texto— y quien llama los
-- convierte. Un jsonb obligaría a saber de antemano si el campo era número o
-- cadena, que es justo lo que el motor quiere dejar de saber.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_campo_valor(
    p_valores      jsonb,
    p_plantilla_id bigint,
    p_clave        text
) RETURNS text
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(
        nullif(btrim(COALESCE(p_valores ->> p_clave, '')), ''),
        (SELECT nullif(btrim(COALESCE(c.defecto, '')), '')
           FROM ecommerce.plantilla_campos c
          WHERE c.plantilla_id = p_plantilla_id
            AND c.contenido_id IS NULL
            AND c.clave = p_clave));
$fn$;

COMMENT ON FUNCTION ecommerce.fn_campo_valor(jsonb, bigint, text) IS
    'Lo que vale un campo de una sección: lo guardado o, si no se tocó, el valor de fábrica de su plantilla.';


-- ----------------------------------------------------------------------------
-- 8. UNA PLANTILLA ENTERA, PARA LA PANTALLA
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_plantilla_json(p_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
        'id', p.id, 'codigo', p.codigo, 'nombre', p.nombre, 'descripcion', p.descripcion,
        'alcance', p.alcance, 'fuente', p.fuente, 'icono', p.icono, 'orden', p.orden,
        'activo', p.activo,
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


-- El catálogo para el botón «Añadir sección»: sólo las de sección, encendidas.
CREATE OR REPLACE FUNCTION ecommerce.fn_plantillas_catalogo()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', p.id, 'codigo', p.codigo, 'nombre', p.nombre,
               'descripcion', p.descripcion, 'fuente', p.fuente, 'icono', p.icono)
           ORDER BY p.orden, p.id), '[]'::jsonb)
      FROM ecommerce.plantillas p
     WHERE p.alcance = 'seccion' AND p.activo;
$fn$;


-- ----------------------------------------------------------------------------
-- 9. LA SEMILLA DEL CATÁLOGO
-- ----------------------------------------------------------------------------
-- Las OCHO de hoy, tal como están: ni un campo más ni uno menos que lo que la
-- pantalla ya deja tocar. Los tipos nuevos son la etapa 5.
--
-- SE PUEDE VOLVER A SEMBRAR las veces que haga falta: las plantillas se
-- reconocen por su `codigo` y los campos por su `clave`, y lo que sobra se
-- borra. Las secciones no se enteran porque guardan sus valores por clave.
-- ----------------------------------------------------------------------------

CREATE TEMP TABLE semilla_plantillas (
    codigo varchar(40), nombre varchar(100), descripcion varchar(250),
    alcance varchar(10), tarjeta_codigo varchar(40), fuente varchar(20),
    icono varchar(40), orden integer
) ON COMMIT DROP;

INSERT INTO semilla_plantillas VALUES
    ('tarjeta_producto', 'Tarjeta de producto',
     'Cómo se ven las tarjetas: sus cuatro botones, el fondo, el borde y el cartel del descuento',
     'tarjeta', NULL, 'propio', 'fa-id-card', 1),

    ('banner_principal', 'Banner principal',
     'La franja grande de arriba, con las imágenes de una galería rotando',
     'seccion', NULL, 'galeria', 'fa-images', 1),
    ('banner_simple', 'Banner',
     'Una franja de imágenes de una galería: rotando, a todo el ancho o en carteles',
     'seccion', NULL, 'galeria', 'fa-image', 2),
    ('categorias_destacadas', 'Categorías destacadas',
     'Los círculos (o cuadros) de las categorías que se marcaron como destacadas',
     'seccion', NULL, 'categorias', 'fa-shapes', 3),
    ('mosaico', 'Categorías en promoción',
     'El mosaico de carteles de las categorías marcadas como promoción',
     'seccion', NULL, 'categorias', 'fa-table-cells-large', 4),
    ('marcas', 'Marcas',
     'La tira con los logos de las marcas de la tienda',
     'seccion', NULL, 'marcas', 'fa-tags', 5),
    ('marcas_promocion', 'Marcas en promoción',
     'Los carteles de las marcas marcadas como promoción',
     'seccion', NULL, 'marcas', 'fa-bullhorn', 6),
    ('productos', 'Productos',
     'Un grupo de productos: en fila con flechas, con una imagen al lado, en carteles o paginado',
     'seccion', 'tarjeta_producto', 'grupo', 'fa-basket-shopping', 7),
    ('catalogo', 'Catálogo',
     'Todos los productos de la página, paginados y con sus filtros',
     'seccion', 'tarjeta_producto', 'catalogo', 'fa-table-cells', 8);

-- Primero las plantillas (sin la tarjeta, que puede no existir aún)...
INSERT INTO ecommerce.plantillas (codigo, nombre, descripcion, alcance, fuente, icono, orden)
SELECT codigo, nombre, descripcion, alcance, fuente, icono, orden FROM semilla_plantillas
    ON CONFLICT (codigo) DO UPDATE
   SET nombre = EXCLUDED.nombre, descripcion = EXCLUDED.descripcion,
       alcance = EXCLUDED.alcance, fuente = EXCLUDED.fuente,
       icono = EXCLUDED.icono, orden = EXCLUDED.orden, activo = true;

-- ...y después a quién apunta cada una, que ya están todas
UPDATE ecommerce.plantillas p
   SET tarjeta_id = t.id
  FROM semilla_plantillas s
  JOIN ecommerce.plantillas t ON t.codigo = s.tarjeta_codigo
 WHERE p.codigo = s.codigo AND s.tarjeta_codigo IS NOT NULL
   AND p.tarjeta_id IS DISTINCT FROM t.id;


-- ---------- Los campos ----------
CREATE TEMP TABLE semilla_campos (
    codigo varchar(40), clave varchar(40), etiqueta varchar(100), ayuda varchar(250),
    tipo varchar(20), minimo integer, maximo integer, largo_maximo integer,
    opciones text[], defecto text, obligatorio boolean, pestana varchar(20), orden integer
) ON COMMIT DROP;

-- EL RÓTULO Y EL ALTO LOS LLEVAN TODAS LAS DE SECCIÓN. No es por comodidad:
-- `fn_cuerpo_publico` le añade hoy `titulo`, `subtitulo`, `estilo` y `alto` a
-- TODAS las secciones que manda, así que si una plantilla no los declarara, la
-- sección perdería algo que la tienda ya sabe pintar.
INSERT INTO semilla_campos
SELECT p.codigo, c.clave, c.etiqueta, c.ayuda, c.tipo, c.minimo, c.maximo, c.largo_maximo,
       c.opciones, c.defecto, c.obligatorio, c.pestana, c.orden
  FROM (SELECT codigo FROM semilla_plantillas WHERE alcance = 'seccion') p
  CROSS JOIN (VALUES
      -- Los NULL de la PRIMERA fila van con su tipo: de ella saca Postgres el
      -- de toda la lista, y sin esto `minimo` acabaría siendo text.
      ('titulo',         'Título',    'Lo que el cliente lee encima de la sección; vacío, el de fábrica de la tienda',
       'texto', NULL::integer, NULL::integer, 150, NULL::text[], NULL::text, false, 'texto', 1),
      ('subtitulo',      'Subtítulo', 'Una línea debajo del título',
       'texto', NULL, NULL, 250, NULL, NULL, false, 'texto', 2),
      ('rotulo_tamano',  'Tamaño del rótulo', NULL,
       'opcion', NULL, NULL, NULL, ARRAY['pequeno','normal','grande','enorme'], 'normal', false, 'diseno', 10),
      ('rotulo_color',   'Color del rótulo', 'Vacío, el color de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', 11),
      ('rotulo_fuente',  'Letra del rótulo', 'Vacío, la de la tienda',
       'fuente', NULL, NULL, NULL, NULL, NULL, false, 'diseno', 12),
      ('alto',           'Alto de la sección', 'El aire de arriba y abajo',
       'opcion', NULL, NULL, NULL, ARRAY['compacta','normal','amplia','extra'], 'normal', false, 'diseno', 13)
  ) AS c(clave, etiqueta, ayuda, tipo, minimo, maximo, largo_maximo, opciones, defecto, obligatorio, pestana, orden);

-- Lo propio de cada una
INSERT INTO semilla_campos VALUES
    -- ---------- Banner principal ----------
    ('banner_principal', 'alto_imagen', 'Alto de las imágenes', NULL, 'opcion', NULL, NULL, NULL,
     ARRAY['imagen','bajo','medio','alto','extra'], 'imagen', false, 'diseno', 20),
    ('banner_principal', 'segundos', 'Cada cuántos segundos cambia', 'Vacío, el de la tienda',
     'entero', 2, 30, NULL, NULL, NULL, false, 'diseno', 21),

    -- ---------- Banner ----------
    ('banner_simple', 'vista', 'Cómo se enseñan', NULL, 'opcion', NULL, NULL, NULL,
     ARRAY['rotativo','completo','carteles'], 'rotativo', false, 'diseno', 20),
    ('banner_simple', 'alto_imagen', 'Alto de las imágenes', NULL, 'opcion', NULL, NULL, NULL,
     ARRAY['imagen','bajo','medio','alto','extra'], 'imagen', false, 'diseno', 21),
    ('banner_simple', 'segundos', 'Cada cuántos segundos cambia', 'Vacío, el de la tienda',
     'entero', 2, 30, NULL, NULL, NULL, false, 'diseno', 22),

    -- ---------- Categorías destacadas ----------
    ('categorias_destacadas', 'forma', 'Forma', NULL, 'opcion', NULL, NULL, NULL,
     ARRAY['circulo','cuadrado'], 'circulo', false, 'diseno', 20),
    ('categorias_destacadas', 'alcance', 'Cuáles enseña',
     'Las de toda la tienda, o sólo las que cuelgan de la categoría de esta página',
     'opcion', NULL, NULL, NULL, ARRAY['tienda','cuerpo'], 'tienda', false, 'contenido', 1),

    -- ---------- Categorías en promoción ----------
    ('mosaico', 'alcance', 'Cuáles enseña',
     'Las de toda la tienda, o sólo las que cuelgan de la categoría de esta página',
     'opcion', NULL, NULL, NULL, ARRAY['tienda','cuerpo'], 'tienda', false, 'contenido', 1),

    -- ---------- Marcas ----------
    ('marcas', 'alcance', 'Cuáles enseña',
     'Las de toda la tienda, o sólo las que tienen productos de la categoría de esta página',
     'opcion', NULL, NULL, NULL, ARRAY['tienda','cuerpo'], 'tienda', false, 'contenido', 1),

    -- ---------- Productos ----------
    ('productos', 'disposicion', 'Cómo se colocan', NULL, 'opcion', NULL, NULL, NULL,
     ARRAY['sola','izquierda','derecha','cartel','paginada'], 'sola', false, 'diseno', 20),
    ('productos', 'segundos', 'Cada cuántos segundos pasa de tarjeta', 'Vacío, quieta',
     'entero', 2, 30, NULL, NULL, NULL, false, 'diseno', 21),
    ('productos', 'por_pagina', 'Cuántas tarjetas antes de «Ver más»', NULL,
     'entero', 2, 60, NULL, NULL, NULL, false, 'diseno', 22),
    ('productos', 'imagen', 'Imagen de al lado', 'Sólo si se colocan con imagen a un lado',
     'imagen', NULL, NULL, NULL, NULL, NULL, false, 'contenido', 5),
    ('productos', 'imagen_alt', 'Texto de la imagen', 'Lo que se lee si la imagen no carga',
     'texto', NULL, NULL, 150, NULL, NULL, false, 'contenido', 6),
    ('productos', 'imagen_enlace', 'A dónde lleva la imagen', NULL,
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', 7),
    ('productos', 'imagen_nueva_pestana', 'Abrir en una pestaña nueva', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'false', false, 'contenido', 8),
    ('productos', 'etiqueta', 'Cinta de la esquina', 'Por ejemplo «NUEVO» o «-20%»',
     'texto', NULL, NULL, 30, NULL, NULL, false, 'diseno', 30),
    ('productos', 'etiqueta_color', 'Color de la cinta', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', 31),
    ('productos', 'etiqueta_texto', 'Color de la letra de la cinta', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', 32),

    -- ---------- Catálogo ----------
    ('catalogo', 'por_pagina', 'Cuántas tarjetas por página', NULL,
     'entero', 4, 60, NULL, NULL, NULL, false, 'diseno', 20),

    -- ---------- La tarjeta de producto ----------
    ('tarjeta_producto', 'boton_favorito_color', 'Fondo del corazón', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 1),
    ('tarjeta_producto', 'boton_favorito_texto', 'Dibujo del corazón', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 2),
    ('tarjeta_producto', 'boton_carrito_color', 'Fondo del carrito', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 3),
    ('tarjeta_producto', 'boton_carrito_texto', 'Dibujo del carrito', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 4),
    ('tarjeta_producto', 'boton_whatsapp_color', 'Fondo del WhatsApp', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 5),
    ('tarjeta_producto', 'boton_whatsapp_texto', 'Dibujo del WhatsApp', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 6),
    ('tarjeta_producto', 'boton_tarjeta_color', 'Fondo del botón de comprar', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 7),
    ('tarjeta_producto', 'boton_tarjeta_texto', 'Letra del botón de comprar', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 8),
    ('tarjeta_producto', 'tarjeta_fondo_color', 'Fondo de la tarjeta', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 9),
    ('tarjeta_producto', 'tarjeta_borde_color', 'Borde de la tarjeta', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 10),
    ('tarjeta_producto', 'descuento_color', 'Fondo del cartel del descuento', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 11),
    ('tarjeta_producto', 'descuento_texto', 'Letra del cartel del descuento', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', 12),
    -- 'ninguna' Y NO 'suave', que es lo que la pantalla ofrece a una sección
    -- nueva. Son dos cosas distintas: el valor de fábrica de un campo es lo que
    -- vale cuando NADIE lo eligió, y hoy `fn_tarjeta_colores` resuelve el nulo
    -- a 'ninguna' — o sea, todas las tarjetas de la tienda están sin sombra.
    -- Poner 'suave' aquí le habría puesto sombra a las 72 secciones de golpe.
    -- Lo cazó la comparación del json de la etapa 2.
    ('tarjeta_producto', 'tarjeta_sombra', 'Sombra', NULL, 'opcion', NULL, NULL, NULL,
     ARRAY['ninguna','suave','media','fuerte'], 'ninguna', false, 'tarjeta', 13);

-- A la tabla de verdad
INSERT INTO ecommerce.plantilla_campos
       (plantilla_id, clave, etiqueta, ayuda, tipo, minimo, maximo, largo_maximo,
        opciones, defecto, obligatorio, pestana, orden)
SELECT p.id, s.clave, s.etiqueta, s.ayuda, s.tipo, s.minimo, s.maximo, s.largo_maximo,
       s.opciones, s.defecto, s.obligatorio, s.pestana, s.orden
  FROM semilla_campos s
  JOIN ecommerce.plantillas p ON p.codigo = s.codigo
    ON CONFLICT (plantilla_id, coalesce(contenido_id, 0), coalesce(pieza, ''), clave) DO UPDATE
   SET etiqueta = EXCLUDED.etiqueta, ayuda = EXCLUDED.ayuda, tipo = EXCLUDED.tipo,
       minimo = EXCLUDED.minimo, maximo = EXCLUDED.maximo, largo_maximo = EXCLUDED.largo_maximo,
       opciones = EXCLUDED.opciones, defecto = EXCLUDED.defecto,
       obligatorio = EXCLUDED.obligatorio, pestana = EXCLUDED.pestana, orden = EXCLUDED.orden;

-- Y lo que sobró de una siembra anterior, fuera. SÓLO DE LAS SEMBRADAS: si
-- algún día hay plantillas hechas a mano, no se tocan.
DELETE FROM ecommerce.plantilla_campos pc
 USING ecommerce.plantillas p
 WHERE pc.plantilla_id = p.id
   AND p.codigo IN (SELECT codigo FROM semilla_plantillas)
   AND pc.contenido_id IS NULL
   AND NOT EXISTS (SELECT 1 FROM semilla_campos s
                    WHERE s.codigo = p.codigo AND s.clave = pc.clave);


-- ----------------------------------------------------------------------------
-- COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta   text[] := ARRAY[]::text[];
    v_int     integer;
    v_texto   text;
    v_json    jsonb;
    v_id      bigint;
    v_cuerpo  bigint;
    v_sec     bigint;
BEGIN
    -- ---------- El catálogo ----------
    SELECT count(*) INTO v_int FROM ecommerce.plantillas WHERE alcance = 'seccion';
    IF v_int <> 8 THEN
        v_falta := array_append(v_falta, 'tendrían que quedar 8 plantillas de sección y hay ' || v_int);
    END IF;

    SELECT count(*) INTO v_int FROM ecommerce.plantillas WHERE alcance = 'tarjeta';
    IF v_int <> 1 THEN
        v_falta := array_append(v_falta, 'falta la plantilla de tarjeta');
    END IF;

    -- LAS OCHO CLAVES QUE LA TIENDA SABE PINTAR tienen que estar, con ese
    -- nombre: el `codigo` es lo que viaja como `clave` en el json público.
    FOREACH v_texto IN ARRAY ARRAY['banner_principal','banner_simple','categorias_destacadas',
                                   'mosaico','marcas','marcas_promocion','productos','catalogo'] LOOP
        IF NOT EXISTS (SELECT 1 FROM ecommerce.plantillas WHERE codigo = v_texto) THEN
            v_falta := array_append(v_falta, 'falta la plantilla «' || v_texto || '»');
        END IF;
    END LOOP;

    -- Las dos que enseñan tarjetas apuntan a la plantilla de tarjeta
    IF EXISTS (SELECT 1 FROM ecommerce.plantillas
                WHERE codigo IN ('productos', 'catalogo') AND tarjeta_id IS NULL) THEN
        v_falta := array_append(v_falta, 'productos o catalogo se quedaron sin plantilla de tarjeta');
    END IF;

    -- Todas las de sección llevan el rótulo y el alto
    SELECT count(*) INTO v_int
      FROM ecommerce.plantillas p
     WHERE p.alcance = 'seccion'
       AND NOT EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                        WHERE c.plantilla_id = p.id AND c.clave = 'alto');
    IF v_int > 0 THEN
        v_falta := array_append(v_falta, v_int || ' plantillas de sección sin el campo «alto»');
    END IF;

    -- ---------- Los CHECK del catálogo ----------
    SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'marcas';

    BEGIN
        INSERT INTO ecommerce.plantilla_campos (plantilla_id, clave, etiqueta, tipo)
        VALUES (v_id, 'zz_opcion_sin_opciones', 'ZZ', 'opcion');
        v_falta := array_append(v_falta, 'aceptó un campo «opcion» sin opciones');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        INSERT INTO ecommerce.plantilla_campos (plantilla_id, clave, etiqueta, tipo, opciones, defecto)
        VALUES (v_id, 'zz_defecto_raro', 'ZZ', 'opcion', ARRAY['a','b'], 'c');
        v_falta := array_append(v_falta, 'aceptó un valor de fábrica que no está entre las opciones');
    EXCEPTION WHEN others THEN NULL;
    END;

    BEGIN
        INSERT INTO ecommerce.plantilla_campos (plantilla_id, clave, etiqueta, tipo)
        VALUES (v_id, 'zz_tipo_raro', 'ZZ', 'arcoiris');
        v_falta := array_append(v_falta, 'aceptó un tipo de campo que no existe');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- Una tarjeta no puede llevar tarjeta
    BEGIN
        UPDATE ecommerce.plantillas SET tarjeta_id = id WHERE codigo = 'tarjeta_producto';
        v_falta := array_append(v_falta, 'una plantilla de tarjeta aceptó llevar tarjeta');
    EXCEPTION WHEN others THEN NULL;
    END;

    -- ---------- EL VALOR QUE SE VE ----------
    -- Lo guardado gana; lo que no se tocó cae en el de fábrica; lo que no
    -- existe es nulo.
    SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'banner_simple';

    IF ecommerce.fn_campo_valor('{"alto": "amplia"}'::jsonb, v_id, 'alto') IS DISTINCT FROM 'amplia' THEN
        v_falta := array_append(v_falta, 'fn_campo_valor no devuelve lo guardado');
    END IF;
    IF ecommerce.fn_campo_valor('{}'::jsonb, v_id, 'alto') IS DISTINCT FROM 'normal' THEN
        v_falta := array_append(v_falta, 'fn_campo_valor no cae en el valor de fábrica');
    END IF;
    -- UN VACÍO NO ES UN VALOR: tiene que caer en el de fábrica igual que la
    -- ausencia, porque es lo que deja un campo que se borró en la pantalla
    IF ecommerce.fn_campo_valor('{"alto": "   "}'::jsonb, v_id, 'alto') IS DISTINCT FROM 'normal' THEN
        v_falta := array_append(v_falta, 'un valor en blanco no cae en el de fábrica');
    END IF;
    IF ecommerce.fn_campo_valor('{}'::jsonb, v_id, 'no_existe') IS NOT NULL THEN
        v_falta := array_append(v_falta, 'un campo que no existe debería dar nulo');
    END IF;
    -- Y un campo sin valor de fábrica (el color del rótulo) da nulo, no cadena vacía
    IF ecommerce.fn_campo_valor('{}'::jsonb, v_id, 'rotulo_color') IS NOT NULL THEN
        v_falta := array_append(v_falta, 'un campo sin valor de fábrica debería dar nulo');
    END IF;

    -- ---------- La plantilla entera ----------
    SELECT ecommerce.fn_plantilla_json(id) INTO v_json
      FROM ecommerce.plantillas WHERE codigo = 'productos';
    IF v_json -> 'tarjeta' IS NULL OR v_json -> 'tarjeta' = 'null'::jsonb THEN
        v_falta := array_append(v_falta, 'la plantilla de productos no trae su tarjeta dentro');
    END IF;
    IF jsonb_array_length(v_json -> 'campos') < 10 THEN
        v_falta := array_append(v_falta, 'la plantilla de productos trae pocos campos: '
                                         || jsonb_array_length(v_json -> 'campos'));
    END IF;
    IF jsonb_array_length(ecommerce.fn_plantillas_catalogo()) <> 8 THEN
        v_falta := array_append(v_falta, 'el catálogo no ofrece las 8 plantillas de sección');
    END IF;

    -- ---------- Una sección de verdad ----------
    SELECT id INTO v_cuerpo FROM ecommerce.cuerpos WHERE deleted_at IS NULL ORDER BY id LIMIT 1;
    IF v_cuerpo IS NULL THEN
        v_falta := array_append(v_falta, 'no hay ningún cuerpo con el que probar');
    ELSE
        INSERT INTO ecommerce.secciones (cuerpo_id, plantilla_id, nombre, orden, valores)
        SELECT v_cuerpo, p.id, 'ZZ motor prueba', 999, '{"alto": "extra"}'::jsonb
          FROM ecommerce.plantillas p WHERE p.codigo = 'marcas'
        RETURNING id INTO v_sec;

        SELECT ecommerce.fn_campo_valor(s.valores, s.plantilla_id, 'alto') INTO v_texto
          FROM ecommerce.secciones s WHERE s.id = v_sec;
        IF v_texto IS DISTINCT FROM 'extra' THEN
            v_falta := array_append(v_falta, 'la sección no lee su propio valor: ' || coalesce(v_texto, 'nulo'));
        END IF;

        -- Un jsonb que no es un objeto no entra
        BEGIN
            UPDATE ecommerce.secciones SET valores = '[1,2]'::jsonb WHERE id = v_sec;
            v_falta := array_append(v_falta, 'aceptó unos valores que no son un objeto');
        EXCEPTION WHEN others THEN NULL;
        END;

        -- LA AUDITORÍA SE ESTÁ ESCRIBIENDO
        SELECT count(*) INTO v_int
          FROM auditoria.logs_cambios
         WHERE tabla_nombre = 'secciones' AND registro_id::text = v_sec::text;
        IF v_int = 0 THEN
            v_falta := array_append(v_falta, 'no se grabó ni un movimiento de la sección en la auditoría');
        END IF;

        DELETE FROM ecommerce.secciones WHERE id = v_sec;
    END IF;

    -- ---------- Limpieza: SÓLO lo mío ----------
    DELETE FROM ecommerce.plantilla_campos WHERE clave LIKE 'zz\_%';
    DELETE FROM ecommerce.secciones WHERE nombre LIKE 'ZZ motor%';

    -- ---------- Y NADA DE LO DE HOY SE TOCÓ ----------
    -- Esta etapa no puede cambiar NI UNA FILA de lo que la tienda está leyendo
    -- ahora mismo. Se compara contra la foto del principio —no contra un número
    -- escrito a mano— porque Leonardo está trabajando en esta misma base.
    IF (SELECT count(*) FROM ecommerce.inicio_secciones)
       IS DISTINCT FROM (SELECT secciones_viejas FROM antes_de_todo) THEN
        v_falta := array_append(v_falta, 'cambió el número de filas de inicio_secciones');
    END IF;

    IF (SELECT md5(string_agg(x.fila::text, '|' ORDER BY x.fila))
          FROM (SELECT s FROM ecommerce.inicio_secciones s) AS x(fila))
       IS DISTINCT FROM (SELECT huella FROM antes_de_todo) THEN
        v_falta := array_append(v_falta, 'cambió el contenido de alguna fila de inicio_secciones');
    END IF;

    IF (SELECT count(*) FROM ecommerce.cuerpos)
       IS DISTINCT FROM (SELECT cuerpos FROM antes_de_todo) THEN
        v_falta := array_append(v_falta, 'cambió el número de cuerpos');
    END IF;

    IF array_length(v_falta, 1) IS NULL THEN
        RAISE NOTICE 'Comprobado: las 5 tablas, sus disparadores, los CHECK del catálogo, las 8 plantillas + la de tarjeta, fn_campo_valor (lo guardado, el de fábrica, el vacío y el que no existe), la plantilla entera en json y una sección de verdad con su auditoría. inicio_secciones intacta.';
    ELSE
        RAISE EXCEPTION 'FALTA: %', array_to_string(v_falta, ' | ');
    END IF;
END
$comprobar$;

COMMIT;
