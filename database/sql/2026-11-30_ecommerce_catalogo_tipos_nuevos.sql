-- ============================================================================
-- LOS TIPOS DE SECCIÓN QUE FALTABAN                              (ETAPA 5)
-- ============================================================================
-- Leonardo pasó el 30/11/2026 las dos pantallas del «Agregar sección» de la
-- oficina y pidió que aquí estuvieran los mismos. Allá hay 15 tipos y 4
-- tarjetas; aquí había 8 tipos y 1 tarjeta. Esto trae los que faltan: TRECE
-- tipos y TRES tarjetas.
--
-- ----------------------------------------------------------------------------
-- LOS TRECE
-- ----------------------------------------------------------------------------
--   banner_ancho          Banner a todo el ancho con botón
--   banner_texto          Banner lateral + texto
--   banner_productos      Banner lateral + carrusel de productos
--   productos_carrusel    Carrusel de productos con título y «Ver todo»
--   productos_horizontal  Carrusel de tarjetas horizontales
--   afiches_oferta        Cuadrícula de afiches de oferta
--   ofertas_flash         Ofertas flash con contador
--   cuenta_regresiva      Cuenta regresiva para un evento
--   franja_llamado        Franja de llamado a la acción
--   vitrina_imagenes      Carrusel de tarjetas-imagen
--   cinta_promocional     Cinta con frases e íconos que pasan solos
--   cinta_marcas          Cinta con logos de marcas que pasan solos
--   producto_360          Producto que gira con 36 fotos
--
-- Y las tarjetas: `tarjeta_horizontal`, `tarjeta_afiche` y `tarjeta_flash`.
--
-- ----------------------------------------------------------------------------
-- CUATRO DECISIONES QUE SEPARAN ESTO DE LA OFICINA
-- ----------------------------------------------------------------------------
-- 1. LOS PRODUCTOS SON EL GRUPO ENTERO. Allá cada sección elige el grupo y
--    luego marca uno a uno qué productos salen. Leonardo eligió lo de aquí: la
--    sección apunta a un grupo de productos y enseña lo que ese grupo tenga.
--    Los afiches, que allá son un producto por elemento, aquí son el grupo
--    pintado con la tarjeta de afiche. Un producto menos en el afiche es un
--    producto menos en el grupo, y eso se arregla donde se arregla todo lo del
--    grupo: en su pantalla.
--
-- 2. LOS COLORES NACEN VACÍOS, NO ROJOS. En la oficina cada campo de color
--    trae su hexadecimal de fábrica (#E30613, su rojo). Aquí el valor de
--    fábrica es NULO y la tienda pone el suyo: es lo que ya hacen las ocho
--    secciones de siempre («Vacío, el color de la tienda»), y es lo que hace
--    que cambiar el tema mueva la tienda entera en vez de dejar doce secciones
--    con el rojo de otra empresa escrito a mano.
--
--    LOS TAMAÑOS Y LOS SEGUNDOS SÍ LLEVAN NÚMERO: un tamaño vacío no tiene
--    ningún «el de la tienda» al que caer.
--
-- 3. LA LETRA VA POR SU NOMBRE DE AQUÍ. Allá se guarda 'Inter' o 'Montserrat';
--    aquí las letras son `titulos`, `texto`, `deportiva`, `serif`, `impacto`,
--    `manuscrita`, `elegante` y `gruesa`, cada una con su variable CSS. Meter
--    'Inter' habría dejado un `font-family` que la tienda no sabe resolver.
--
-- 4. ESTOS TIPOS VIAJAN CON `ajustes`, NO CAMPO POR CAMPO. Las ocho de siempre
--    van a la tienda con cada campo escrito a mano en `fn_cuerpo_publico`.
--    Trescientos campos más por ese camino serían trescientas líneas que tocar
--    cada vez que el catálogo cambie, que es justo lo que el motor venía a
--    quitar. Los nuevos llevan `ajustes_resueltos = true` y viajan con todo su
--    jsonb resuelto de una vez (`fn_seccion_ajustes`) más sus `elementos`.
--
--    LAS OCHO NO SE TOCAN: su forma es el contrato que la etapa 2 demostró
--    byte a byte.
--
-- ----------------------------------------------------------------------------
-- SE PUEDE VOLVER A SEMBRAR las veces que haga falta. Las plantillas se
-- reconocen por su `codigo`, los contenidos por su `clave` y los campos por la
-- suya; lo que sobra de una siembra anterior se borra. Las secciones ya
-- creadas no se enteran, porque guardan sus valores POR CLAVE.
--
-- SE EJECUTA A MANO. Para ensayar: cambiar el COMMIT del final por un ROLLBACK.
--
--   psql -h 192.168.2.173 -U postgres -d crm3 -f 2026-11-30_ecommerce_catalogo_tipos_nuevos.sql
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 0. UNA FOTO DE ANTES
-- ----------------------------------------------------------------------------
-- Para demostrar al final que las ocho de siempre mandan A LA TIENDA
-- EXACTAMENTE EL MISMO JSON. Esta etapa añade tipos; no puede mover ni una
-- coma de lo que ya se está viendo.
CREATE TEMP TABLE antes_del_catalogo ON COMMIT DROP AS
SELECT r.ruta, ecommerce.fn_cuerpo_publico(r.ruta) AS json
  FROM (SELECT c.ruta FROM ecommerce.cuerpos c WHERE c.deleted_at IS NULL
         UNION ALL SELECT NULL) r;


-- ----------------------------------------------------------------------------
-- 1. QUIÉN VIAJA CON LOS AJUSTES RESUELTOS
-- ----------------------------------------------------------------------------
ALTER TABLE ecommerce.plantillas
    ADD COLUMN IF NOT EXISTS ajustes_resueltos boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN ecommerce.plantillas.ajustes_resueltos IS
    'true = la sección viaja a la tienda con TODOS sus ajustes resueltos en un jsonb (fn_seccion_ajustes) más sus elementos. false = la arma fn_cuerpo_publico campo por campo (las ocho clásicas).';


-- ----------------------------------------------------------------------------
-- 2. LAS PLANTILLAS
-- ----------------------------------------------------------------------------
-- El `orden` es el del catálogo de «Agregar sección», y sigue al de la
-- oficina: primero los banners, luego los de productos, luego los sueltos y
-- las cintas al final.
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE nuevas_plantillas (
    codigo varchar(40), nombre varchar(100), descripcion varchar(250),
    alcance varchar(10), tarjeta_codigo varchar(40), fuente varchar(20),
    icono varchar(40), orden integer
) ON COMMIT DROP;

INSERT INTO nuevas_plantillas VALUES
    -- ---------- Las tarjetas (van primero: alguien las apunta) ----------
    ('tarjeta_horizontal', 'Tarjeta horizontal',
     'Foto a la izquierda; marca, nombre, precios y botón a la derecha',
     'tarjeta', NULL, 'propio', 'fa-rectangle-list', 2),
    ('tarjeta_afiche', 'Tarjeta afiche',
     'Foto grande con caja de precio oscura, etiqueta de regalo y botón de comprar',
     'tarjeta', NULL, 'propio', 'fa-rectangle-ad', 3),
    ('tarjeta_flash', 'Tarjeta flash',
     'Etiquetas de oferta y destacado, foto, marca, nombre, precio y dos botones',
     'tarjeta', NULL, 'propio', 'fa-bolt', 4),

    -- ---------- Los banners ----------
    ('banner_ancho', 'Banner a todo el ancho con botón',
     'Una imagen a todo el ancho con el título, el texto y el botón a un lado',
     'seccion', NULL, 'propio', 'fa-panorama', 20),
    ('banner_texto', 'Banner lateral + texto',
     'Título y subtítulo arriba; la imagen a un lado y un texto al otro',
     'seccion', NULL, 'propio', 'fa-newspaper', 21),
    ('banner_productos', 'Banner lateral + carrusel',
     'Título y subtítulo arriba; la imagen a un lado y un carrusel de productos al otro',
     'seccion', 'tarjeta_producto', 'grupo', 'fa-images', 22),

    -- ---------- Los de productos ----------
    ('productos_carrusel', 'Carrusel de productos con título',
     'Título, enlace «Ver todo» y un carrusel de tarjetas verticales',
     'seccion', 'tarjeta_producto', 'grupo', 'fa-rectangle-list', 23),
    ('productos_horizontal', 'Carrusel de tarjetas horizontales',
     'Título en dos tonos y un carrusel de tarjetas anchas',
     'seccion', 'tarjeta_horizontal', 'grupo', 'fa-bars', 24),
    ('afiches_oferta', 'Cuadrícula de afiches de oferta',
     'Afiches de producto con su caja de precio, el regalo y el botón de comprar',
     'seccion', 'tarjeta_afiche', 'grupo', 'fa-rectangle-ad', 25),
    ('ofertas_flash', 'Ofertas flash',
     'Título con rayo, contador «Termina en» y las tarjetas de un grupo; se programa cuándo sale y cuándo acaba',
     'seccion', 'tarjeta_flash', 'grupo', 'fa-bolt', 26),

    -- ---------- Los sueltos ----------
    ('cuenta_regresiva', 'Cuenta regresiva',
     'Contador para un evento y, al llegar a cero, el aviso de que ya empezó; con imagen o color de fondo',
     'seccion', NULL, 'propio', 'fa-hourglass-half', 27),
    ('franja_llamado', 'Franja de llamado a la acción',
     'Una franja a todo el ancho con texto grande y un botón',
     'seccion', NULL, 'propio', 'fa-bullhorn', 28),
    ('vitrina_imagenes', 'Carrusel de tarjetas-imagen',
     'Título centrado y un carrusel de imágenes verticales que llevan a un enlace',
     'seccion', NULL, 'propio', 'fa-image', 29),
    ('producto_360', 'Producto en 360°',
     'Un producto que gira con sus 36 fotos; al lado su nombre, su precio y un logo',
     'seccion', NULL, 'producto360', 'fa-arrows-rotate', 30),

    -- ---------- Las cintas, al final ----------
    ('cinta_promocional', 'Cinta promocional',
     'Una tira a todo el ancho con frases e íconos que pasan solos, sin parar. Sólo decorativa',
     'seccion', NULL, 'propio', 'fa-ellipsis', 31),
    ('cinta_marcas', 'Cinta de marcas',
     'Una tira a todo el ancho con logos de marcas que pasan solos, sin parar. Sólo decorativa',
     'seccion', NULL, 'propio', 'fa-tags', 32);

INSERT INTO ecommerce.plantillas (codigo, nombre, descripcion, alcance, fuente, icono, orden,
                                  ajustes_resueltos)
SELECT codigo, nombre, descripcion, alcance, fuente, icono, orden, true FROM nuevas_plantillas
    ON CONFLICT (codigo) DO UPDATE
   SET nombre = EXCLUDED.nombre, descripcion = EXCLUDED.descripcion,
       alcance = EXCLUDED.alcance, fuente = EXCLUDED.fuente,
       icono = EXCLUDED.icono, orden = EXCLUDED.orden,
       ajustes_resueltos = true, activo = true;

UPDATE ecommerce.plantillas p
   SET tarjeta_id = t.id
  FROM nuevas_plantillas s
  JOIN ecommerce.plantillas t ON t.codigo = s.tarjeta_codigo
 WHERE p.codigo = s.codigo AND s.tarjeta_codigo IS NOT NULL
   AND p.tarjeta_id IS DISTINCT FROM t.id;


-- ----------------------------------------------------------------------------
-- 3. LOS CONTENIDOS (de qué listas se compone cada tipo)
-- ----------------------------------------------------------------------------
-- Un contenido es «esta sección lleva N de estas cosas»: las imágenes de una
-- vitrina, los logos de una cinta, las frases de la cinta promocional. Los
-- tamaños recomendados salen de la oficina, que ya los tiene medidos contra
-- su maqueta.
--
-- LOS QUE COMEN DE UN GRUPO NO LLEVAN CONTENIDO DE PRODUCTOS: ésa es la
-- decisión 1 de la cabecera.
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE nuevos_contenidos (
    codigo varchar(40), clave varchar(40), etiqueta varchar(100), ayuda varchar(250),
    tipo varchar(20), minimo integer, maximo integer, acepta_movil boolean,
    peso_maximo_kb integer, imagen_ancho integer, imagen_alto integer,
    recomendado_ancho integer, recomendado_alto integer,
    recomendado_movil_ancho integer, recomendado_movil_alto integer, orden integer
) ON COMMIT DROP;

INSERT INTO nuevos_contenidos VALUES
    ('banner_ancho', 'imagen', 'Imagen del banner',
     'A todo el ancho. Lo importante, al centro: en pantallas estrechas se recorta por los lados.',
     'imagen', 1, 1, true, 2048, NULL, NULL, 1600, 450, 1200, 900, 1),

    ('banner_texto', 'imagen', 'Imagen del banner',
     'Cuadrada: se ve entera al lado del texto.',
     'imagen', 1, 1, true, 2048, NULL, NULL, 1536, 1536, 1080, 1080, 1),

    ('banner_productos', 'imagen', 'Imagen del banner',
     'Cuadrada: se ve entera, del mismo alto que las tarjetas del carrusel.',
     'imagen', 1, 1, true, 2048, NULL, NULL, 1536, 1536, 1080, 1080, 1),

    ('afiches_oferta', 'logos', 'Logos de tarjetas',
     'Salen en los afiches cuando enseñan el precio a crédito.',
     'imagen', 0, 6, false, 200, NULL, NULL, 80, 32, NULL, NULL, 1),

    ('vitrina_imagenes', 'tarjetas', 'Tarjetas',
     'Cada tarjeta lleva a una marca, a una categoría o a donde se diga.',
     'imagen', 2, 15, false, 500, NULL, NULL, 600, 750, NULL, NULL, 1),

    ('cuenta_regresiva', 'fondo', 'Imagen de fondo',
     'Opcional: sin ella queda el color. Cubre toda la sección, así que lo importante va al centro.',
     'imagen', 0, 1, true, 2048, NULL, NULL, 1920, 700, 1080, 1350, 1),

    ('franja_llamado', 'fondo', 'Imagen de fondo',
     'Decorativa y opcional: va detrás del texto y del botón.',
     'imagen', 0, 1, true, 1024, NULL, NULL, 1600, 200, 800, 400, 1),

    ('producto_360', 'logo', 'Logo',
     'Opcional, sale debajo del precio. Mejor un WebP de fondo transparente.',
     'imagen', 0, 1, false, 300, NULL, NULL, 560, 240, NULL, NULL, 1),

    -- LA CINTA DE MARCAS EXIGE 125 × 70 EXACTOS y no un «recomendado»: los
    -- logos pasan uno detrás de otro y uno más alto que los demás rompe la
    -- línea de toda la tira.
    ('cinta_marcas', 'logos', 'Logos',
     'Pasan de derecha a izquierda en este orden, sin parar. Cada logo: 125 × 70 px exactos, mejor con fondo transparente.',
     'imagen', 1, 30, false, 200, 125, 70, NULL, NULL, NULL, NULL, 1),

    -- UNA PIEZA ES UNA FRASE O UN ÍCONO, y el ícono es una imagen de la propia
    -- pieza (su columna `imagen`), no una lista dentro de un ajuste: subir
    -- ficheros a un jsonb no se puede, y un campo «Íconos» sin editor era una
    -- caja de texto que la base rechazaba.
    ('cinta_promocional', 'piezas', 'Frases e íconos',
     'Pasan de derecha a izquierda en este orden, sin parar. Cada pieza es una frase, un ícono, o las dos cosas.',
     'pieza', 1, 30, false, 200, NULL, NULL, NULL, NULL, NULL, NULL, 1);

INSERT INTO ecommerce.plantilla_contenidos
       (plantilla_id, clave, etiqueta, ayuda, tipo, minimo, maximo, acepta_movil,
        peso_maximo_kb, imagen_ancho, imagen_alto, recomendado_ancho, recomendado_alto,
        recomendado_movil_ancho, recomendado_movil_alto, orden)
SELECT p.id, k.clave, k.etiqueta, k.ayuda, k.tipo, k.minimo, k.maximo, k.acepta_movil,
       k.peso_maximo_kb, k.imagen_ancho, k.imagen_alto, k.recomendado_ancho, k.recomendado_alto,
       k.recomendado_movil_ancho, k.recomendado_movil_alto, k.orden
  FROM nuevos_contenidos k
  JOIN ecommerce.plantillas p ON p.codigo = k.codigo
    ON CONFLICT (plantilla_id, clave) DO UPDATE
   SET etiqueta = EXCLUDED.etiqueta, ayuda = EXCLUDED.ayuda, tipo = EXCLUDED.tipo,
       minimo = EXCLUDED.minimo, maximo = EXCLUDED.maximo,
       acepta_movil = EXCLUDED.acepta_movil, peso_maximo_kb = EXCLUDED.peso_maximo_kb,
       imagen_ancho = EXCLUDED.imagen_ancho, imagen_alto = EXCLUDED.imagen_alto,
       recomendado_ancho = EXCLUDED.recomendado_ancho, recomendado_alto = EXCLUDED.recomendado_alto,
       recomendado_movil_ancho = EXCLUDED.recomendado_movil_ancho,
       recomendado_movil_alto = EXCLUDED.recomendado_movil_alto, orden = EXCLUDED.orden;


-- ----------------------------------------------------------------------------
-- 4. LOS CAMPOS
-- ----------------------------------------------------------------------------
-- Aquí está el grueso. Para no escribir trescientas filas a mano —y para que
-- un tipo nuevo salga igual que los demás sin que nadie se acuerde— los
-- BLOQUES QUE SE REPITEN se declaran una vez y se reparten con un CROSS JOIN,
-- igual que hizo la etapa 1 con el rótulo y el alto.
--
-- Lo que es de un tipo y sólo de uno va después, a mano.
-- ----------------------------------------------------------------------------
CREATE TEMP TABLE nuevos_campos (
    codigo varchar(40), contenido varchar(40), pieza varchar(40),
    clave varchar(40), etiqueta varchar(100), ayuda varchar(250),
    tipo varchar(20), minimo integer, maximo integer, largo_maximo integer,
    opciones text[], defecto text, obligatorio boolean, pestana varchar(20),
    fondo_seccion boolean, orden integer
) ON COMMIT DROP;

-- Qué bloques lleva cada tipo
CREATE TEMP TABLE reparto (codigo varchar(40), bloque varchar(20)) ON COMMIT DROP;
INSERT INTO reparto VALUES
    -- El contenedor (fondo y aire arriba y abajo): todos menos las cintas,
    -- que son una franja de borde a borde y llevan el suyo.
    ('banner_ancho','contenedor'),         ('banner_texto','contenedor'),
    ('banner_productos','contenedor'),     ('productos_carrusel','contenedor'),
    ('productos_horizontal','contenedor'), ('afiches_oferta','contenedor'),
    ('ofertas_flash','contenedor'),        ('cuenta_regresiva','contenedor'),
    ('franja_llamado','contenedor'),       ('vitrina_imagenes','contenedor'),
    ('producto_360','contenedor'),

    -- Título y subtítulo con formato (dos tonos, negritas…). La cuenta
    -- regresiva NO lo lleva: tiene dos juegos propios, el de antes y el del
    -- aviso, y un tercero sin usar sólo confundiría.
    ('banner_ancho','titulo'),             ('banner_texto','titulo'),
    ('banner_productos','titulo'),         ('productos_carrusel','titulo'),
    ('productos_horizontal','titulo'),     ('afiches_oferta','titulo'),
    ('ofertas_flash','titulo'),            ('franja_llamado','titulo'),
    ('vitrina_imagenes','titulo'),         ('producto_360','titulo'),

    ('banner_ancho','subtitulo'),          ('banner_texto','subtitulo'),
    ('banner_productos','subtitulo'),      ('productos_carrusel','subtitulo'),
    ('productos_horizontal','subtitulo'),  ('afiches_oferta','subtitulo'),
    ('ofertas_flash','subtitulo'),         ('franja_llamado','subtitulo'),
    ('vitrina_imagenes','subtitulo'),      ('producto_360','subtitulo'),

    -- Los que tienen carrusel: si rota solo y cada cuánto, y el color de las
    -- flechas.
    ('banner_productos','carrusel'),       ('productos_carrusel','carrusel'),
    ('productos_horizontal','carrusel'),   ('afiches_oferta','carrusel'),
    ('ofertas_flash','carrusel'),          ('vitrina_imagenes','carrusel'),

    ('banner_productos','flechas'),        ('productos_carrusel','flechas'),
    ('productos_horizontal','flechas'),    ('afiches_oferta','flechas'),
    ('ofertas_flash','flechas'),           ('vitrina_imagenes','flechas'),

    -- Los que llevan botón
    ('banner_ancho','boton'),              ('franja_llamado','boton'),
    ('cuenta_regresiva','boton'),

    -- Y los dos contadores
    ('ofertas_flash','contador'),          ('cuenta_regresiva','contador'),

    -- La franja de las cintas (su fondo y su aire), que hace de contenedor
    ('cinta_promocional','franja'),        ('cinta_marcas','franja'),
    ('cinta_promocional','movimiento'),    ('cinta_marcas','movimiento');

INSERT INTO nuevos_campos
SELECT r.codigo, NULL, b.pieza, b.clave, b.etiqueta, b.ayuda, b.tipo,
       b.minimo, b.maximo, b.largo_maximo, b.opciones, b.defecto, b.obligatorio,
       b.pestana, b.fondo_seccion, b.orden
  FROM reparto r
  JOIN (VALUES
      -- Los NULL de la PRIMERA fila llevan su tipo escrito: de ella saca
      -- Postgres el de toda la lista.
      ('contenedor', 'contenedor', 'fondo', 'Color de fondo', 'Vacío, el de la tienda',
       'color', NULL::integer, NULL::integer, NULL::integer, NULL::text[], NULL::text,
       false, 'diseno', true, 1),
      ('contenedor', 'contenedor', 'espacio_arriba', 'Espacio arriba (px)', NULL,
       'entero', 0, 80, NULL, NULL, '32', false, 'diseno', false, 2),
      ('contenedor', 'contenedor', 'espacio_abajo', 'Espacio abajo (px)', NULL,
       'entero', 0, 80, NULL, NULL, '32', false, 'diseno', false, 3),

      ('titulo', 'titulo', 'titulo', 'Título',
       'Escriba la frase entera; después marque un pedazo para darle color, negrita, cursiva o mayúsculas',
       'texto_formato', NULL, NULL, 120, NULL, NULL, false, 'texto', false, 10),
      ('titulo', 'titulo', 'titulo_fuente', 'Letra del título y del subtítulo', 'Vacío, la de la tienda',
       'fuente', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 11),
      ('titulo', 'titulo', 'titulo_tamano', 'Tamaño del título (px)', NULL,
       'entero', 16, 64, NULL, NULL, '28', false, 'diseno', false, 12),
      ('titulo', 'titulo', 'titulo_color', 'Color del título', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 13),

      ('subtitulo', 'subtitulo', 'subtitulo', 'Subtítulo',
       'Una línea debajo del título; admite el mismo formato',
       'texto_formato', NULL, NULL, 250, NULL, NULL, false, 'texto', false, 15),
      ('subtitulo', 'subtitulo', 'subtitulo_tamano', 'Tamaño del subtítulo (px)', NULL,
       'entero', 12, 32, NULL, NULL, '16', false, 'diseno', false, 16),
      ('subtitulo', 'subtitulo', 'subtitulo_color', 'Color del subtítulo', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 17),

      ('carrusel', 'carrusel', 'rotar_solo', 'Pasar solo', NULL,
       'booleano', NULL, NULL, NULL, NULL, 'false', false, 'diseno', false, 20),
      ('carrusel', 'carrusel', 'segundos', 'Segundos entre giros', NULL,
       'entero', 3, 30, NULL, NULL, '6', false, 'diseno', false, 21),

      ('flechas', 'flechas', 'flecha_fondo', 'Color del círculo de las flechas', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 22),
      ('flechas', 'flechas', 'flecha_color', 'Color de la flecha', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 23),

      ('boton', 'boton', 'boton', 'Texto del botón', 'Vacío, no sale botón',
       'texto', NULL, NULL, 25, NULL, NULL, false, 'texto', false, 30),
      ('boton', 'boton', 'enlace', 'A dónde lleva el botón', NULL,
       'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 31),
      ('boton', 'boton', 'nueva_pestana', 'Abrir en una pestaña nueva', NULL,
       'booleano', NULL, NULL, NULL, NULL, 'false', false, 'contenido', false, 32),
      ('boton', 'boton', 'boton_fondo', 'Fondo del botón', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 33),
      ('boton', 'boton', 'boton_color_texto', 'Letra del botón', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 34),

      -- EL CONTADOR LLEVA SUS FECHAS EN LA PESTAÑA «CUÁNDO», junto a la
      -- vigencia de la sección, que es donde alguien las va a buscar.
      ('contador', 'contador', 'contador_texto', 'Texto antes del contador', NULL,
       'texto', NULL, NULL, 20, NULL, NULL, false, 'texto', false, 40),
      ('contador', 'contador', 'contador_texto_color', 'Color de ese texto', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 41),
      ('contador', 'contador', 'contador_fondo', 'Fondo de los cuadros', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 42),
      ('contador', 'contador', 'contador_numero_color', 'Color de los números', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 43),
      ('contador', 'contador', 'segundos_visible', 'Enseñar los segundos', NULL,
       'booleano', NULL, NULL, NULL, NULL, 'true', false, 'diseno', false, 44),

      ('franja', 'franja', 'color_fondo', 'Color de la franja', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', true, 1),
      ('franja', 'franja', 'relleno', 'Espacio arriba y abajo (px)', NULL,
       'entero', 0, 60, NULL, NULL, '12', false, 'diseno', false, 2),

      ('movimiento', 'movimiento', 'velocidad', 'Velocidad (px por segundo)',
       'Cuántos píxeles se mueve la tira cada segundo',
       'entero', 10, 300, NULL, NULL, '60', false, 'diseno', false, 10),
      ('movimiento', 'movimiento', 'separacion', 'Separación entre elementos (px)', NULL,
       'entero', 8, 200, NULL, NULL, '48', false, 'diseno', false, 11),
      ('movimiento', 'movimiento', 'pausar', 'Parar al pasar el mouse', NULL,
       'booleano', NULL, NULL, NULL, NULL, 'true', false, 'diseno', false, 12)
  ) AS b(bloque, pieza, clave, etiqueta, ayuda, tipo, minimo, maximo, largo_maximo,
         opciones, defecto, obligatorio, pestana, fondo_seccion, orden)
    ON b.bloque = r.bloque;


-- ---------- Lo propio de cada tipo ----------
INSERT INTO nuevos_campos VALUES
    -- ======================= Banner a todo el ancho =======================
    ('banner_ancho', NULL, 'texto', 'lado', 'Lado del texto', NULL,
     'opcion', NULL, NULL, NULL, ARRAY['izquierda','derecha'], 'izquierda', false, 'diseno', false, 5),
    ('banner_ancho', NULL, 'celular', 'celular_fondo', 'Fondo del texto en celular',
     'En pantallas estrechas el texto baja debajo de la imagen y necesita su propio fondo',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 50),
    ('banner_ancho', NULL, 'celular', 'celular_titulo_color', 'Color del título en celular', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 51),
    ('banner_ancho', NULL, 'celular', 'celular_texto_color', 'Color del texto en celular', NULL,
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 52),

    -- ========================= Banner + texto =============================
    ('banner_texto', NULL, 'contenedor', 'posicion_imagen', 'Lado de la imagen', NULL,
     'opcion', NULL, NULL, NULL, ARRAY['izquierda','derecha'], 'izquierda', false, 'diseno', false, 5),
    ('banner_texto', NULL, 'imagen', 'redondeo', 'Redondeo de la imagen (px)', NULL,
     'entero', 0, 40, NULL, NULL, '16', false, 'diseno', false, 6),
    ('banner_texto', NULL, 'texto', 'texto', 'Texto', 'Va al lado de la imagen',
     'texto_formato', NULL, NULL, 1200, NULL, NULL, false, 'texto', false, 18),
    ('banner_texto', NULL, 'texto', 'texto_tamano', 'Tamaño del texto (px)', NULL,
     'entero', 12, 24, NULL, NULL, '16', false, 'diseno', false, 19),
    ('banner_texto', NULL, 'texto', 'texto_color', 'Color del texto', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 24),

    -- ====================== Banner + carrusel =============================
    ('banner_productos', NULL, 'contenedor', 'posicion_imagen', 'Lado de la imagen', NULL,
     'opcion', NULL, NULL, NULL, ARRAY['izquierda','derecha'], 'izquierda', false, 'diseno', false, 5),
    ('banner_productos', NULL, 'imagen', 'redondeo', 'Redondeo de la imagen (px)', NULL,
     'entero', 0, 40, NULL, NULL, '16', false, 'diseno', false, 6),

    -- ==================== Carrusel de productos ===========================
    ('productos_carrusel', NULL, 'titulo', 'texto_ver_todo', 'Texto de «Ver todo»', NULL,
     'texto', NULL, NULL, 20, NULL, 'Ver todo', false, 'texto', false, 14),
    ('productos_carrusel', NULL, 'titulo', 'enlace_ver_todo', 'A dónde lleva «Ver todo»',
     'Vacío, no sale',
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 5),
    ('productos_carrusel', NULL, 'titulo', 'acento', 'Color de «Ver todo»', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 18),
    ('productos_carrusel', NULL, 'carrusel', 'filas', 'Cuántas filas de tarjetas', NULL,
     'entero', 1, 3, NULL, NULL, '2', false, 'diseno', false, 19),

    -- ====================== Afiches de oferta =============================
    ('afiches_oferta', NULL, 'afiche', 'por_fila', 'Cuántos afiches por fila',
     'Con más de los que caben en dos filas, pasan a un carrusel',
     'entero', 2, 6, NULL, NULL, '4', false, 'diseno', false, 19),

    -- ========================= Ofertas flash ==============================
    ('ofertas_flash', NULL, 'titulo', 'icono_visible', 'Rayo delante del título', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'true', false, 'diseno', false, 14),
    ('ofertas_flash', NULL, 'titulo', 'icono_color', 'Color del rayo', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 18),
    ('ofertas_flash', NULL, 'contenedor', 'caja_fondo', 'Color de la caja', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 4),
    ('ofertas_flash', NULL, 'contenedor', 'caja_redondeo', 'Redondeo de la caja (px)', NULL,
     'entero', 0, 40, NULL, NULL, '16', false, 'diseno', false, 5),
    -- LAS FECHAS DEL CONTADOR SON LAS DE LA SECCIÓN, no unas suyas: la
    -- sección ya tiene `desde` y `hasta` y los respeta la tienda. Dos juegos
    -- de fechas diciendo cuándo sale la misma sección es el tipo de cosa que
    -- nadie recuerda al mes siguiente.
    ('ofertas_flash', NULL, 'contador', 'fin', 'Hasta cuándo cuenta',
     'Hasta esta fecha cuenta el contador. Vacío, usa el «hasta» de la vigencia de la sección',
     'fecha_hora', NULL, NULL, NULL, NULL, NULL, false, 'cuando', false, 45),

    -- ======================= Cuenta regresiva =============================
    ('cuenta_regresiva', NULL, 'contenedor', 'alto', 'Alto mínimo (px)', NULL,
     'entero', 200, 800, NULL, NULL, '420', false, 'diseno', false, 4),
    ('cuenta_regresiva', NULL, 'contenedor', 'oscurecer', 'Oscurecer la imagen (%)',
     'Para que el texto se lea encima de la foto',
     'entero', 0, 80, NULL, NULL, '35', false, 'diseno', false, 5),
    ('cuenta_regresiva', NULL, 'contador', 'fin', 'Cuándo empieza el evento',
     'Hasta aquí cuenta el contador; después sale el aviso',
     'fecha_hora', NULL, NULL, NULL, NULL, NULL, false, 'cuando', false, 45),

    -- Lo de antes del evento
    ('cuenta_regresiva', NULL, 'antes', 'etiqueta', 'Etiqueta', 'Vacío, no sale',
     'texto', NULL, NULL, 30, NULL, NULL, false, 'texto', false, 10),
    ('cuenta_regresiva', NULL, 'antes', 'etiqueta_fondo', 'Fondo de la etiqueta', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 11),
    ('cuenta_regresiva', NULL, 'antes', 'etiqueta_color', 'Letra de la etiqueta', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 12),
    ('cuenta_regresiva', NULL, 'antes', 'titulo', 'Título', NULL,
     'texto_formato', NULL, NULL, 120, NULL, NULL, false, 'texto', false, 13),
    ('cuenta_regresiva', NULL, 'antes', 'titulo_fuente', 'Letra del título', 'Vacío, la de la tienda',
     'fuente', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 14),
    ('cuenta_regresiva', NULL, 'antes', 'titulo_tamano', 'Tamaño del título (px)', NULL,
     'entero', 24, 96, NULL, NULL, '64', false, 'diseno', false, 15),
    ('cuenta_regresiva', NULL, 'antes', 'titulo_color', 'Color del título', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 16),
    ('cuenta_regresiva', NULL, 'antes', 'titulo_brillo', 'Brillo detrás del título', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'true', false, 'diseno', false, 17),
    ('cuenta_regresiva', NULL, 'antes', 'subtitulo', 'Subtítulo', NULL,
     'texto_formato', NULL, NULL, 250, NULL, NULL, false, 'texto', false, 18),
    ('cuenta_regresiva', NULL, 'antes', 'subtitulo_tamano', 'Tamaño del subtítulo (px)', NULL,
     'entero', 12, 32, NULL, NULL, '18', false, 'diseno', false, 19),
    ('cuenta_regresiva', NULL, 'antes', 'subtitulo_color', 'Color del subtítulo', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 20),

    -- Y lo de después, cuando el contador llega a cero
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_etiqueta', 'Etiqueta del aviso', 'Vacío, no sale',
     'texto', NULL, NULL, 30, NULL, NULL, false, 'texto', false, 25),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_etiqueta_fondo', 'Fondo de la etiqueta', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 26),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_etiqueta_color', 'Letra de la etiqueta', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 27),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_titulo', 'Título del aviso', NULL,
     'texto_formato', NULL, NULL, 120, NULL, NULL, false, 'texto', false, 28),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_titulo_tamano', 'Tamaño del título (px)', NULL,
     'entero', 24, 96, NULL, NULL, '64', false, 'diseno', false, 29),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_titulo_color', 'Color del título', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 30),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_titulo_brillo', 'Brillo detrás del título', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'true', false, 'diseno', false, 31),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_subtitulo', 'Subtítulo del aviso', NULL,
     'texto_formato', NULL, NULL, 250, NULL, NULL, false, 'texto', false, 32),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_subtitulo_tamano', 'Tamaño del subtítulo (px)', NULL,
     'entero', 12, 32, NULL, NULL, '18', false, 'diseno', false, 33),
    ('cuenta_regresiva', NULL, 'aviso', 'aviso_subtitulo_color', 'Color del subtítulo', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 34),

    -- ===================== Franja de llamado ==============================
    ('franja_llamado', NULL, 'contenedor', 'alineacion', 'Dónde va el texto', NULL,
     'opcion', NULL, NULL, NULL, ARRAY['izquierda','centro'], 'izquierda', false, 'diseno', false, 4),

    -- ==================== Carrusel de tarjetas-imagen =====================
    ('vitrina_imagenes', NULL, 'tarjetas', 'redondeo', 'Redondeo de las tarjetas (px)', NULL,
     'entero', 0, 32, NULL, NULL, '16', false, 'diseno', false, 19),

    -- ========================= Producto 360 ===============================
    ('producto_360', NULL, 'modelo', 'posicion_modelo', 'Lado del producto', NULL,
     'opcion', NULL, NULL, NULL, ARRAY['izquierda','derecha'], 'izquierda', false, 'diseno', false, 5),
    ('producto_360', NULL, 'modelo', 'alt', 'Texto alternativo del producto',
     'Lo que se lee si las fotos no cargan',
     'texto', NULL, NULL, 150, NULL, NULL, false, 'contenido', false, 6),
    ('producto_360', NULL, 'modelo', 'giro_automatico', 'Girar solo', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'false', false, 'diseno', false, 7),
    ('producto_360', NULL, 'modelo', 'giro_segundos', 'Segundos por vuelta', NULL,
     'entero', 2, 20, NULL, NULL, '5', false, 'diseno', false, 8),
    ('producto_360', NULL, 'texto', 'nombre_fuente', 'Letra del nombre', 'Vacío, la de la tienda',
     'fuente', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 24),
    ('producto_360', NULL, 'texto', 'nombre_tamano', 'Tamaño del nombre (px)', NULL,
     'entero', 20, 56, NULL, NULL, '32', false, 'diseno', false, 25),
    ('producto_360', NULL, 'texto', 'nombre_color', 'Color del nombre', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 26),
    ('producto_360', NULL, 'precio', 'precio_visible', 'Enseñar el precio', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'true', false, 'diseno', false, 27),
    ('producto_360', NULL, 'precio', 'precio_rotulo', 'Rótulo del precio', NULL,
     'texto', NULL, NULL, 15, NULL, 'PRECIO', false, 'texto', false, 28),
    ('producto_360', NULL, 'precio', 'precio_tamano', 'Tamaño del precio (px)', NULL,
     'entero', 16, 40, NULL, NULL, '24', false, 'diseno', false, 29),
    ('producto_360', NULL, 'precio', 'precio_color', 'Color del precio', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 30),

    -- ======================= Cinta promocional ============================
    ('cinta_promocional', NULL, 'texto', 'fuente', 'Letra', 'Vacío, la de la tienda',
     'fuente', NULL, NULL, NULL, NULL, NULL, false, 'diseno', false, 5),
    ('cinta_promocional', NULL, 'texto', 'texto_tamano', 'Tamaño del texto (px)', NULL,
     'entero', 12, 40, NULL, NULL, '20', false, 'diseno', false, 6),
    ('cinta_promocional', NULL, 'iconos', 'iconos_alto', 'Alto de los íconos (px)', NULL,
     'entero', 12, 64, NULL, NULL, '28', false, 'diseno', false, 7),

    -- ========================= Cinta de marcas ============================
    ('cinta_marcas', NULL, 'logos', 'logo_alto', 'Alto de los logos (px)',
     'Los logos se suben a 125 × 70; aquí se dice de qué alto se ven',
     'entero', 20, 120, NULL, NULL, '70', false, 'diseno', false, 5);


-- ---------- Los campos de los elementos ----------
-- Van aparte porque cuelgan de un CONTENIDO, no de la plantilla: su `defecto`
-- lo busca `fn_campo_valor_elemento` por contenido, y en el formulario salen
-- dentro de la fila de cada elemento, no en una pestaña.
INSERT INTO nuevos_campos VALUES
    -- Las imágenes de un banner: su texto alternativo y a dónde llevan
    ('banner_ancho', 'imagen', 'imagen', 'alt', 'Texto alternativo',
     'Lo que se lee si la imagen no carga', 'texto', NULL, NULL, 150, NULL, NULL,
     true, 'contenido', false, 1),
    ('banner_ancho', 'imagen', 'imagen', 'enlace', 'A dónde lleva', NULL,
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 2),
    ('banner_ancho', 'imagen', 'imagen', 'nueva_pestana', 'Abrir en una pestaña nueva', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'false', false, 'contenido', false, 3),

    ('banner_texto', 'imagen', 'imagen', 'alt', 'Texto alternativo',
     'Lo que se lee si la imagen no carga', 'texto', NULL, NULL, 150, NULL, NULL,
     true, 'contenido', false, 1),
    ('banner_texto', 'imagen', 'imagen', 'enlace', 'A dónde lleva', NULL,
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 2),
    ('banner_texto', 'imagen', 'imagen', 'nueva_pestana', 'Abrir en una pestaña nueva', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'false', false, 'contenido', false, 3),

    ('banner_productos', 'imagen', 'imagen', 'alt', 'Texto alternativo',
     'Lo que se lee si la imagen no carga', 'texto', NULL, NULL, 150, NULL, NULL,
     true, 'contenido', false, 1),
    ('banner_productos', 'imagen', 'imagen', 'enlace', 'A dónde lleva', NULL,
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 2),
    ('banner_productos', 'imagen', 'imagen', 'nueva_pestana', 'Abrir en una pestaña nueva', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'false', false, 'contenido', false, 3),

    -- El fondo de la cuenta regresiva y el de la franja: decorativos, sin
    -- enlace. Sólo su texto alternativo.
    ('cuenta_regresiva', 'fondo', 'fondo', 'alt', 'Texto alternativo', NULL,
     'texto', NULL, NULL, 150, NULL, NULL, false, 'contenido', false, 1),
    ('franja_llamado', 'fondo', 'fondo', 'alt', 'Texto alternativo', NULL,
     'texto', NULL, NULL, 150, NULL, NULL, false, 'contenido', false, 1),

    -- Las tarjetas-imagen de la vitrina
    ('vitrina_imagenes', 'tarjetas', 'tarjeta', 'alt', 'Texto alternativo',
     'Lo que se lee si la imagen no carga', 'texto', NULL, NULL, 150, NULL, NULL,
     true, 'contenido', false, 1),
    ('vitrina_imagenes', 'tarjetas', 'tarjeta', 'enlace', 'A dónde lleva', NULL,
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 2),
    ('vitrina_imagenes', 'tarjetas', 'tarjeta', 'nueva_pestana', 'Abrir en una pestaña nueva', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'false', false, 'contenido', false, 3),

    -- Los logos de tarjeta de los afiches
    ('afiches_oferta', 'logos', 'logo', 'alt', 'Nombre de la tarjeta', NULL,
     'texto', NULL, NULL, 60, NULL, NULL, false, 'contenido', false, 1),

    -- El logo del 360
    ('producto_360', 'logo', 'logo', 'alt', 'Texto alternativo', NULL,
     'texto', NULL, NULL, 150, NULL, NULL, false, 'contenido', false, 1),

    -- Los logos de la cinta de marcas: se pueden apagar uno a uno sin
    -- borrarlos, que es lo que se quiere cuando una marca deja de trabajarse
    -- un mes y vuelve.
    ('cinta_marcas', 'logos', 'logo', 'alt', 'Nombre de la marca', NULL,
     'texto', NULL, NULL, 60, NULL, NULL, false, 'contenido', false, 1),
    ('cinta_marcas', 'logos', 'logo', 'enlace', 'A dónde lleva', NULL,
     'enlace', NULL, NULL, 250, NULL, NULL, false, 'contenido', false, 2),
    ('cinta_marcas', 'logos', 'logo', 'visible', 'Se ve', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'true', false, 'contenido', false, 3),

    -- Las piezas de la cinta promocional. El ÍCONO no está aquí: es la imagen
    -- de la propia pieza, que se sube por su puerta como la de cualquier otro
    -- elemento. Frase e ícono a la vez caben, y salen uno detrás de otro.
    ('cinta_promocional', 'piezas', 'pieza', 'frase', 'Frase',
     'Marque un pedazo para ponerlo en negrita o de otro color',
     'texto_formato', NULL, NULL, 150, NULL, NULL, false, 'contenido', false, 1),
    ('cinta_promocional', 'piezas', 'pieza', 'color', 'Color de la frase', 'Vacío, el de la tienda',
     'color', NULL, NULL, NULL, NULL, NULL, false, 'contenido', false, 2),
    ('cinta_promocional', 'piezas', 'pieza', 'visible', 'Se ve', NULL,
     'booleano', NULL, NULL, NULL, NULL, 'true', false, 'contenido', false, 4);


-- ---------- Las tres tarjetas ----------
-- Son plantillas de alcance 'tarjeta': sus valores viven en
-- `secciones.valores_tarjeta` y los pinta la sección que las apunta.
CREATE TEMP TABLE reparto_tarjetas (codigo varchar(40), bloque varchar(20)) ON COMMIT DROP;
INSERT INTO reparto_tarjetas VALUES
    ('tarjeta_horizontal','caja'), ('tarjeta_afiche','caja'), ('tarjeta_flash','caja'),
    ('tarjeta_horizontal','boton'), ('tarjeta_afiche','boton'), ('tarjeta_flash','boton'),
    ('tarjeta_horizontal','precio'), ('tarjeta_flash','precio');

INSERT INTO nuevos_campos
SELECT r.codigo, NULL, b.pieza, b.clave, b.etiqueta, b.ayuda, b.tipo,
       b.minimo, b.maximo, b.largo_maximo, b.opciones, b.defecto, b.obligatorio,
       'tarjeta', false, b.orden
  FROM reparto_tarjetas r
  JOIN (VALUES
      ('caja', 'tarjeta', 'fondo', 'Fondo de la tarjeta', 'Vacío, el de la tienda',
       'color', NULL::integer, NULL::integer, NULL::integer, NULL::text[], NULL::text, false, 1),
      ('caja', 'tarjeta', 'borde_color', 'Color del contorno', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 2),
      ('caja', 'tarjeta', 'borde_grosor', 'Grosor del contorno (px)', NULL,
       'entero', 0, 6, NULL, NULL, '1', false, 3),
      ('caja', 'tarjeta', 'redondeo', 'Redondeo de esquinas (px)', NULL,
       'entero', 0, 24, NULL, NULL, '8', false, 4),
      ('caja', 'tarjeta', 'fuente', 'Letra', 'Vacío, la de la tienda',
       'fuente', NULL, NULL, NULL, NULL, NULL, false, 5),
      ('caja', 'nombre', 'nombre_color', 'Color del nombre', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 6),
      ('caja', 'nombre', 'nombre_tamano', 'Tamaño del nombre (px)', NULL,
       'entero', 12, 20, NULL, NULL, '14', false, 7),

      ('precio', 'precio', 'marca_color', 'Color de la marca', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 10),
      ('precio', 'precio', 'precio_color', 'Color del precio', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 11),
      ('precio', 'precio', 'precio_tamano', 'Tamaño del precio (px)', NULL,
       'entero', 16, 32, NULL, NULL, '20', false, 12),
      ('precio', 'precio', 'precio_antes_color', 'Color del precio anterior', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 13),

      ('boton', 'boton', 'boton_texto', 'Texto del botón', NULL,
       'texto', NULL, NULL, 20, NULL, 'Agregar', false, 20),
      ('boton', 'boton', 'boton_fondo', 'Fondo del botón', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 21),
      ('boton', 'boton', 'boton_color_texto', 'Letra del botón', 'Vacío, el de la tienda',
       'color', NULL, NULL, NULL, NULL, NULL, false, 22),
      ('boton', 'boton', 'boton_redondeo', 'Redondeo del botón (px)', NULL,
       'entero', 0, 24, NULL, NULL, '6', false, 23)
  ) AS b(bloque, pieza, clave, etiqueta, ayuda, tipo, minimo, maximo, largo_maximo,
         opciones, defecto, obligatorio, orden)
    ON b.bloque = r.bloque;

INSERT INTO nuevos_campos VALUES
    -- La de afiche: su caja de precio oscura y la etiqueta del regalo
    ('tarjeta_afiche', NULL, 'caja_precio', 'caja_precio_fondo', 'Fondo de la caja de precio',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 10),
    ('tarjeta_afiche', NULL, 'caja_precio', 'caja_precio_texto', 'Letra de la caja de precio',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 11),
    ('tarjeta_afiche', NULL, 'caja_precio', 'precio_tamano', 'Tamaño del precio (px)', NULL,
     'entero', 24, 48, NULL, NULL, '32', false, 'tarjeta', false, 12),
    ('tarjeta_afiche', NULL, 'caja_precio', 'precio_antes_color', 'Color del precio anterior',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 13),
    ('tarjeta_afiche', NULL, 'caja_precio', 'rotulo_contado', 'Rótulo del precio', NULL,
     'texto', NULL, NULL, 25, NULL, 'OFERTA CONTADO', false, 'tarjeta', false, 14),
    ('tarjeta_afiche', NULL, 'regalo', 'regalo_fondo', 'Fondo de la etiqueta del regalo',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 15),
    ('tarjeta_afiche', NULL, 'regalo', 'regalo_texto', 'Letra de la etiqueta del regalo',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 16),
    ('tarjeta_afiche', NULL, 'celular', 'vista_celular', 'Cómo se ven en celular', NULL,
     'opcion', NULL, NULL, NULL, ARRAY['columna','carrusel'], 'carrusel', false, 'tarjeta', false, 30),

    -- La flash: dos etiquetas y un segundo botón
    ('tarjeta_flash', NULL, 'etiqueta', 'oferta_rotulo', 'Etiqueta de oferta', 'Vacío, no sale',
     'texto', NULL, NULL, 15, NULL, 'Oferta', false, 'tarjeta', false, 14),
    ('tarjeta_flash', NULL, 'etiqueta', 'oferta_fondo', 'Fondo de la etiqueta de oferta',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 15),
    ('tarjeta_flash', NULL, 'etiqueta', 'oferta_texto', 'Letra de la etiqueta de oferta',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 16),
    ('tarjeta_flash', NULL, 'etiqueta', 'destacado_rotulo', 'Etiqueta de destacado', 'Vacío, no sale',
     'texto', NULL, NULL, 15, NULL, 'Destacado', false, 'tarjeta', false, 17),
    ('tarjeta_flash', NULL, 'etiqueta', 'destacado_fondo', 'Fondo de la etiqueta de destacado',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 18),
    ('tarjeta_flash', NULL, 'etiqueta', 'destacado_texto', 'Letra de la etiqueta de destacado',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 19),
    ('tarjeta_flash', NULL, 'boton', 'boton2_texto', 'Texto del segundo botón', 'Vacío, no sale',
     'texto', NULL, NULL, 20, NULL, 'COMPRAR AHORA', false, 'tarjeta', false, 24),
    ('tarjeta_flash', NULL, 'boton', 'boton2_color', 'Contorno y letra del segundo botón',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 25),
    ('tarjeta_flash', NULL, 'boton', 'boton2_fondo', 'Fondo del segundo botón',
     'Vacío, el de la tienda', 'color', NULL, NULL, NULL, NULL, NULL, false, 'tarjeta', false, 26);


-- ---------- A las tablas de verdad ----------
INSERT INTO ecommerce.plantilla_campos
       (plantilla_id, contenido_id, pieza, clave, etiqueta, ayuda, tipo, minimo, maximo,
        largo_maximo, opciones, defecto, obligatorio, pestana, fondo_seccion, orden)
SELECT p.id, k.id, s.pieza, s.clave, s.etiqueta, s.ayuda, s.tipo, s.minimo, s.maximo,
       s.largo_maximo, s.opciones, s.defecto, s.obligatorio, s.pestana, s.fondo_seccion, s.orden
  FROM nuevos_campos s
  JOIN ecommerce.plantillas p ON p.codigo = s.codigo
  LEFT JOIN ecommerce.plantilla_contenidos k
         ON k.plantilla_id = p.id AND k.clave = s.contenido
 WHERE s.contenido IS NULL OR k.id IS NOT NULL
    ON CONFLICT (plantilla_id, coalesce(contenido_id, 0), coalesce(pieza, ''), clave) DO UPDATE
   SET etiqueta = EXCLUDED.etiqueta, ayuda = EXCLUDED.ayuda, tipo = EXCLUDED.tipo,
       minimo = EXCLUDED.minimo, maximo = EXCLUDED.maximo, largo_maximo = EXCLUDED.largo_maximo,
       opciones = EXCLUDED.opciones, defecto = EXCLUDED.defecto,
       obligatorio = EXCLUDED.obligatorio, pestana = EXCLUDED.pestana,
       fondo_seccion = EXCLUDED.fondo_seccion, orden = EXCLUDED.orden;

-- Lo que sobró de una siembra anterior. SÓLO DE LAS PLANTILLAS DE ESTE
-- FICHERO: las ocho de siempre no se tocan ni por asomo.
DELETE FROM ecommerce.plantilla_campos pc
 USING ecommerce.plantillas p
 WHERE pc.plantilla_id = p.id
   AND p.codigo IN (SELECT codigo FROM nuevas_plantillas)
   AND NOT EXISTS (
        SELECT 1 FROM nuevos_campos s
         LEFT JOIN ecommerce.plantilla_contenidos k
                ON k.plantilla_id = p.id AND k.clave = s.contenido
         WHERE s.codigo = p.codigo
           AND s.clave = pc.clave
           AND coalesce(k.id, 0) = coalesce(pc.contenido_id, 0));

DELETE FROM ecommerce.plantilla_contenidos pk
 USING ecommerce.plantillas p
 WHERE pk.plantilla_id = p.id
   AND p.codigo IN (SELECT codigo FROM nuevas_plantillas)
   AND NOT EXISTS (SELECT 1 FROM nuevos_contenidos k
                    WHERE k.codigo = p.codigo AND k.clave = pk.clave);


-- ----------------------------------------------------------------------------
-- 5. QUE LA TIENDA LOS RECIBA
-- ----------------------------------------------------------------------------
-- `fn_cuerpo_publico` se queda EXACTAMENTE IGUAL para las ocho de siempre, y
-- gana una rama al principio: si la plantilla viaja con los ajustes resueltos,
-- la sección sale como
--
--     {clave, ajustes: {...}, elementos: {...}, grupo_id, productos, giro, …}
--
-- y no pasa por el `CASE` de abajo. Así, un tipo nuevo es una fila en el
-- catálogo más su componente en la tienda: aquí no se toca nada.
--
-- LO QUE SIGUE SIENDO DE AQUÍ es de dónde salen los productos y las fotos del
-- giro, porque eso son consultas, no ajustes.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ecommerce.fn_seccion_nueva_publica(
    p_seccion_id   bigint,
    p_codigo       text,
    p_plantilla_id bigint,
    p_valores      jsonb,
    p_tarjeta_id   bigint,
    p_valores_tarj jsonb,
    p_grupo_id     bigint,
    p_producto_id  bigint
) RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
               'clave',     p_codigo,
               'ajustes',   ecommerce.fn_seccion_ajustes(p_valores, p_plantilla_id),
               'elementos', ecommerce.fn_elementos_publicos(p_seccion_id),
               'tarjeta',   CASE WHEN p_tarjeta_id IS NULL THEN NULL
                                 ELSE ecommerce.fn_seccion_ajustes(p_valores_tarj, p_tarjeta_id) END)
        -- Los productos del grupo, si come de un grupo
        || CASE WHEN p_grupo_id IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object(
                         'grupo_id',  p_grupo_id,
                         'productos', ecommerce.fn_grupo_productos_publico(p_grupo_id)) END
        -- Y las 36 fotos del giro, si es un 360
        || CASE WHEN p_producto_id IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object(
                         'producto_id', p_producto_id,
                         'giro',        ecommerce.fn_producto_360_publico(p_producto_id),
                         'producto',    (SELECT jsonb_build_object(
                                                    'nombre', pr.nombre,
                                                    'precio', pr.precio,
                                                    'marca',  m.nombre)
                                           FROM inventarios.productos pr
                                           LEFT JOIN inventarios.marcas m ON m.id = pr.marca_id
                                          WHERE pr.id = p_producto_id)) END;
$fn$;

COMMENT ON FUNCTION ecommerce.fn_seccion_nueva_publica(bigint, text, bigint, jsonb, bigint, jsonb, bigint, bigint) IS
    'Una sección de los tipos de la etapa 5, lista para la tienda: sus ajustes resueltos, sus elementos y, si toca, los productos de su grupo o las fotos de su giro.';


-- ============================================================================
-- COMPROBACIÓN
-- ============================================================================
DO $comprobar$
DECLARE
    v_falta   text[] := ARRAY[]::text[];
    v_int     integer;
    v_texto   text;
    v_json    jsonb;
    v_id      bigint;
    v_distinto text;
BEGIN
    -- ---------- Están las dieciséis ----------
    SELECT count(*) INTO v_int
      FROM nuevas_plantillas s
     WHERE NOT EXISTS (SELECT 1 FROM ecommerce.plantillas p WHERE p.codigo = s.codigo);
    IF v_int > 0 THEN
        v_falta := array_append(v_falta, 'faltan ' || v_int || ' plantillas por sembrar');
    END IF;

    SELECT count(*) INTO v_int FROM ecommerce.plantillas WHERE alcance = 'seccion' AND activo;
    IF v_int <> 21 THEN
        v_falta := array_append(v_falta,
            'tendrían que quedar 21 tipos de sección (8 + 13) y hay ' || v_int);
    END IF;

    SELECT count(*) INTO v_int FROM ecommerce.plantillas WHERE alcance = 'tarjeta' AND activo;
    IF v_int <> 4 THEN
        v_falta := array_append(v_falta, 'tendrían que quedar 4 tarjetas (1 + 3) y hay ' || v_int);
    END IF;

    -- ---------- Las que enseñan tarjetas apuntan a una ----------
    FOR v_texto IN SELECT codigo FROM nuevas_plantillas
                    WHERE tarjeta_codigo IS NOT NULL LOOP
        IF (SELECT tarjeta_id FROM ecommerce.plantillas WHERE codigo = v_texto) IS NULL THEN
            v_falta := array_append(v_falta, v_texto || ' se quedó sin su plantilla de tarjeta');
        END IF;
    END LOOP;

    -- ---------- Las que comen de un grupo lo dicen ----------
    FOR v_texto IN SELECT unnest(ARRAY['banner_productos','productos_carrusel',
                                       'productos_horizontal','afiches_oferta','ofertas_flash']) LOOP
        IF (SELECT fuente FROM ecommerce.plantillas WHERE codigo = v_texto) <> 'grupo' THEN
            v_falta := array_append(v_falta, v_texto || ' no come de un grupo de productos');
        END IF;
    END LOOP;

    IF (SELECT fuente FROM ecommerce.plantillas WHERE codigo = 'producto_360') <> 'producto360' THEN
        v_falta := array_append(v_falta, 'el 360 no pide un producto con giro');
    END IF;

    -- ---------- Y TODAS las nuevas viajan con los ajustes resueltos ----------
    SELECT count(*) INTO v_int
      FROM ecommerce.plantillas p
      JOIN nuevas_plantillas s ON s.codigo = p.codigo
     WHERE p.alcance = 'seccion' AND NOT p.ajustes_resueltos;
    IF v_int > 0 THEN
        v_falta := array_append(v_falta, v_int || ' tipos nuevos no están marcados como resueltos');
    END IF;

    -- ---------- Y NINGUNA de las ocho viejas lo está ----------
    SELECT count(*) INTO v_int
      FROM ecommerce.plantillas p
     WHERE p.alcance = 'seccion' AND p.ajustes_resueltos
       AND p.codigo NOT IN (SELECT codigo FROM nuevas_plantillas);
    IF v_int > 0 THEN
        v_falta := array_append(v_falta,
            v_int || ' de las ocho clásicas quedaron marcadas como resueltas y cambiarían de forma');
    END IF;

    -- ---------- NINGÚN COLOR TRAE UN HEXADECIMAL DE FÁBRICA ----------
    -- Es la decisión 2 de la cabecera, y es la que más fácil se escapa al
    -- copiar una fila de la oficina.
    SELECT count(*), string_agg(DISTINCT p.codigo || '.' || c.clave, ', ')
      INTO v_int, v_distinto
      FROM ecommerce.plantilla_campos c
      JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
     WHERE p.codigo IN (SELECT codigo FROM nuevas_plantillas)
       AND c.tipo = 'color' AND c.defecto IS NOT NULL;
    IF v_int > 0 THEN
        v_falta := array_append(v_falta,
            v_int || ' colores traen un hexadecimal de fábrica en vez del de la tienda (' ||
            left(v_distinto, 120) || ')');
    END IF;

    -- ---------- NI NINGUNA LETRA EL NOMBRE DE LA OFICINA ----------
    SELECT count(*) INTO v_int
      FROM ecommerce.plantilla_campos c
      JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
     WHERE p.codigo IN (SELECT codigo FROM nuevas_plantillas)
       AND c.tipo = 'fuente' AND c.defecto IS NOT NULL
       AND c.defecto NOT IN ('titulos','texto','deportiva','serif','impacto',
                             'manuscrita','elegante','gruesa');
    IF v_int > 0 THEN
        v_falta := array_append(v_falta,
            v_int || ' letras traen un nombre que la tienda no sabe resolver (tipo «Inter»)');
    END IF;

    -- ---------- Los campos de elemento cuelgan de su contenido ----------
    SELECT count(*) INTO v_int
      FROM ecommerce.plantilla_contenidos k
     WHERE k.plantilla_id IN (SELECT p.id FROM ecommerce.plantillas p
                               JOIN nuevas_plantillas s ON s.codigo = p.codigo)
       AND NOT EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c WHERE c.contenido_id = k.id);
    IF v_int > 0 THEN
        v_falta := array_append(v_falta, v_int || ' contenidos se quedaron sin ningún campo');
    END IF;

    -- ---------- Y ninguno al revés: un campo con contenido de otra plantilla ----------
    IF EXISTS (SELECT 1 FROM ecommerce.plantilla_campos c
                JOIN ecommerce.plantilla_contenidos k ON k.id = c.contenido_id
               WHERE k.plantilla_id <> c.plantilla_id) THEN
        v_falta := array_append(v_falta, 'hay campos colgando del contenido de OTRA plantilla');
    END IF;

    -- ---------- Los ajustes de un tipo nuevo salen enteros y tipados ----------
    SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'cinta_marcas';
    v_json := ecommerce.fn_seccion_ajustes('{}'::jsonb, v_id);

    IF NOT (v_json ? 'velocidad') THEN
        v_falta := array_append(v_falta, 'los ajustes de la cinta de marcas no traen la velocidad');
    ELSIF jsonb_typeof(v_json -> 'velocidad') <> 'number' THEN
        v_falta := array_append(v_falta, 'la velocidad no salió como número');
    ELSIF (v_json ->> 'velocidad')::integer <> 60 THEN
        v_falta := array_append(v_falta, 'la velocidad de fábrica no es la que se sembró');
    END IF;

    IF jsonb_typeof(v_json -> 'color_fondo') <> 'null' THEN
        v_falta := array_append(v_falta,
            'el color de la cinta no salió vacío, salió ' || (v_json -> 'color_fondo')::text);
    END IF;

    -- ---------- Y los de una tarjeta nueva, también ----------
    SELECT id INTO v_id FROM ecommerce.plantillas WHERE codigo = 'tarjeta_afiche';
    v_json := ecommerce.fn_seccion_ajustes('{}'::jsonb, v_id);
    IF (v_json ->> 'rotulo_contado') <> 'OFERTA CONTADO' THEN
        v_falta := array_append(v_falta, 'la tarjeta de afiche perdió el rótulo del precio');
    END IF;
    IF (v_json ->> 'vista_celular') <> 'carrusel' THEN
        v_falta := array_append(v_falta, 'la tarjeta de afiche perdió su vista de celular');
    END IF;

    -- ---------- EL CATÁLOGO LOS OFRECE TODOS ----------
    SELECT count(*) INTO v_int
      FROM jsonb_array_elements(ecommerce.fn_plantillas_catalogo()) e
     WHERE (e ->> 'codigo') IN (SELECT codigo FROM nuevas_plantillas WHERE alcance = 'seccion');
    IF v_int <> 13 THEN
        v_falta := array_append(v_falta,
            'el botón de «Añadir sección» sólo ofrece ' || v_int || ' de los 13 tipos nuevos');
    END IF;

    -- ---------- LA PRUEBA QUE IMPORTA: la tienda recibe lo mismo ----------
    FOR v_texto, v_json IN SELECT a.ruta, a.json FROM antes_del_catalogo a LOOP
        IF ecommerce.fn_cuerpo_publico(v_texto) IS DISTINCT FROM v_json THEN
            v_falta := array_append(v_falta,
                'la página «' || COALESCE(v_texto, '(la principal)') ||
                '» cambió de json al sembrar el catálogo');
        END IF;
    END LOOP;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION E'LA COMPROBACIÓN FALLÓ:\n  - %', array_to_string(v_falta, E'\n  - ');
    END IF;

    SELECT count(*) INTO v_int
      FROM ecommerce.plantilla_campos c
      JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
     WHERE p.codigo IN (SELECT codigo FROM nuevas_plantillas);

    RAISE NOTICE 'Catálogo: 13 tipos y 3 tarjetas con % campos. Las ocho de siempre, intactas.', v_int;
END;
$comprobar$;

COMMIT;
