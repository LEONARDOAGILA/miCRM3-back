-- =============================================================================
-- LA CINTA PROMOCIONAL: EL ÍCONO ES LA IMAGEN DE LA PIEZA
-- =============================================================================
-- Fecha: 01/12/2026
--
-- QUÉ ESTABA MAL. La pieza de una cinta tenía un ajuste `iconos` de tipo
-- `iconos`, pensado para guardar una lista de dibujos dentro del jsonb. No
-- tenía editor —el panel lo pintaba como una caja de texto, que es su
-- respaldo— y la base rechazaba lo que esa caja escribía, porque un `iconos`
-- tiene que ser un objeto. Y no podía tenerlo: un ícono es un FICHERO, y un
-- fichero no se sube a un campo de texto.
--
-- QUÉ SE HACE. El ícono pasa a ser la imagen de la propia pieza
-- (`seccion_elementos.imagen`), que ya tiene su puerta para subir
-- (`fn_elemento_imagen`), su borrado de fichero al vaciar la papelera y su
-- dirección puesta en `InicioPublicoController::conUrls`. Una pieza es
-- entonces una frase, un ícono, o las dos cosas seguidas.
--
-- 200 KB POR ÍCONO, que es lo que el contenido dice ahora en
-- `peso_maximo_kb`: son muchos y pasan todos a la vez por la tira.
--
-- Es idempotente: se puede volver a aplicar.
-- =============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. FUERA EL CAMPO SIN EDITOR
-- ----------------------------------------------------------------------------
-- Primero los valores que alguien hubiera llegado a guardar: si se borra el
-- campo con valores puestos, `fn_campos_valores_validar` rechazaría el
-- siguiente guardado de esa pieza con «el ajuste iconos no existe» y la pieza
-- se quedaría sin poder tocarse.
UPDATE ecommerce.seccion_elementos e
   SET valores = e.valores - 'iconos'
  FROM ecommerce.plantilla_contenidos c
       JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
 WHERE e.contenido_id = c.id
   AND p.codigo = 'cinta_promocional'
   AND c.clave  = 'piezas'
   AND e.valores ? 'iconos';

DELETE FROM ecommerce.plantilla_campos campo
 USING ecommerce.plantilla_contenidos c
       JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
 WHERE campo.contenido_id = c.id
   AND campo.clave = 'iconos'
   AND p.codigo = 'cinta_promocional'
   AND c.clave  = 'piezas';

-- ----------------------------------------------------------------------------
-- 2. LA LISTA DICE QUE ADMITE UN ÍCONO, Y CUÁNTO PUEDE PESAR
-- ----------------------------------------------------------------------------
UPDATE ecommerce.plantilla_contenidos c
   SET ayuda = 'Pasan de derecha a izquierda en este orden, sin parar. '
               'Cada pieza es una frase, un ícono, o las dos cosas.',
       peso_maximo_kb = 200
  FROM ecommerce.plantillas p
 WHERE p.id = c.plantilla_id
   AND p.codigo = 'cinta_promocional'
   AND c.clave  = 'piezas';

-- ----------------------------------------------------------------------------
-- 3. COMPROBACIÓN
-- ----------------------------------------------------------------------------
DO $comprobar$
DECLARE
    v_falta text[] := ARRAY[]::text[];
    v_cont  bigint;
    v_n     integer;
BEGIN
    SELECT c.id INTO v_cont
      FROM ecommerce.plantilla_contenidos c
      JOIN ecommerce.plantillas p ON p.id = c.plantilla_id
     WHERE p.codigo = 'cinta_promocional' AND c.clave = 'piezas';

    IF v_cont IS NULL THEN
        RAISE EXCEPTION 'no está el contenido «piezas» de la cinta promocional';
    END IF;

    SELECT count(*) INTO v_n
      FROM ecommerce.plantilla_campos
     WHERE contenido_id = v_cont AND clave = 'iconos';
    IF v_n <> 0 THEN
        v_falta := array_append(v_falta, 'el ajuste «iconos» sigue ahí');
    END IF;

    -- Los que quedan tienen que tener editor en el panel. `texto_formato`,
    -- `color` y `booleano` lo tienen; un tipo sin caso en el `@switch` cae en
    -- el respaldo de texto, que es justo lo que estamos quitando.
    SELECT count(*) INTO v_n
      FROM ecommerce.plantilla_campos
     WHERE contenido_id = v_cont
       AND tipo NOT IN ('texto', 'texto_formato', 'entero', 'color', 'booleano',
                        'opcion', 'fuente', 'enlace', 'fecha_hora');
    IF v_n <> 0 THEN
        v_falta := array_append(v_falta,
            'a la pieza le quedan ' || v_n || ' ajustes de un tipo que el panel no sabe pintar');
    END IF;

    SELECT count(*) INTO v_n
      FROM ecommerce.plantilla_contenidos
     WHERE id = v_cont AND peso_maximo_kb = 200;
    IF v_n <> 1 THEN
        v_falta := array_append(v_falta, 'el tope de peso del ícono no quedó en 200 KB');
    END IF;

    -- Y que no quede ninguna pieza con el valor viejo guardado
    SELECT count(*) INTO v_n
      FROM ecommerce.seccion_elementos
     WHERE contenido_id = v_cont AND valores ? 'iconos';
    IF v_n <> 0 THEN
        v_falta := array_append(v_falta, v_n || ' piezas siguen con el valor «iconos» guardado');
    END IF;

    IF array_length(v_falta, 1) > 0 THEN
        RAISE EXCEPTION 'La comprobación falló: %', array_to_string(v_falta, ' | ');
    END IF;

    RAISE NOTICE 'Cinta promocional: el ícono es ya la imagen de la pieza.';
END
$comprobar$;

COMMIT;
