<?php

namespace App\Http\Controllers\ecommerce;

use Exception;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Validator;
use Illuminate\Support\Str;
use App\Http\Controllers\Controller;
use App\Http\Resources\ApiResponder;

/**
 * LAS SECCIONES DE UNA PÁGINA DE LA TIENDA (motor de plantillas).
 *
 * Una página —un «cuerpo»— es una pila de secciones, y cada sección es una
 * PLANTILLA del catálogo (`ecommerce.plantillas`) con sus valores. La página
 * nace vacía y las secciones se añaden una a una.
 *
 * ESTE CONTROLADOR NO SABE QUÉ AJUSTES TIENE CADA TIPO DE SECCIÓN, y es a
 * propósito: los valores viajan como un objeto y los valida la base contra
 * `plantilla_campos`, campo por campo y según su tipo. Añadir un ajuste a una
 * plantilla —o una plantilla nueva entera— no toca este fichero.
 *
 * SUSTITUYE A InicioController, que trabajaba sobre `ecommerce.inicio_secciones`
 * (una tabla de 45 columnas, una por cada ajuste de cualquier tipo). Aquélla
 * sigue viva hasta que se jubile, pero la tienda ya no la lee.
 *
 *   GET    ecommerce/seccion/allSecciones              ?cuerpo_id=; sin él, el principal
 *   GET    ecommerce/seccion/getSeccion/{id}           la sección con SU PLANTILLA al lado
 *   GET    ecommerce/seccion/gruposDisponibles         ?cuerpo_id=
 *   POST   ecommerce/seccion/addSeccion                { cuerpo_id?, plantilla_id, nombre?,
 *                                                        grupo_id?, valores?, valores_tarjeta? }
 *   POST   ecommerce/seccion/editSeccion/{id}          { nombre, visible?, desde?, hasta?,
 *                                                        valores?, valores_tarjeta? }
 *   POST   ecommerce/seccion/visibleSeccion/{id}       { visible? }; sin ella, alterna
 *   POST   ecommerce/seccion/campoSeccion/{id}         { clave, valor }; UN solo ajuste
 *   POST   ecommerce/seccion/ordenarSecciones          { ids: [...], cuerpo_id? }
 *   POST   ecommerce/seccion/imagenSeccion/{id}        multipart: imagen
 *   DELETE ecommerce/seccion/imagenSeccion/{id}        la quita
 *   DELETE ecommerce/seccion/deleteSeccion/{id}        a la papelera (hay que apagarla antes)
 *   GET    ecommerce/seccion/papelera                  ?cuerpo_id=; sin él, de todas
 *   POST   ecommerce/seccion/restaurarSeccion/{id}
 *   DELETE ecommerce/seccion/vaciarPapelera            borra de verdad lo que haya ahí
 *
 * LA CACHÉ PÚBLICA SE TIRA EN CADA CAMBIO: lo que se toca aquí es justo lo que
 * la tienda tiene guardado un minuto.
 */
class SeccionController extends Controller
{
    use ApiResponder;
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce;
    // Las imágenes de las GALERÍAS están en la carpeta vieja y se sirven por
    // `ecommerce/publico/imagenes`: su dirección la arma este otro.
    use \App\Http\Controllers\Concerns\ArchivosDeLaTienda;

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,   // falta un dato obligatorio
        'P0013' => 404,   // no existe
        'P0015' => 422,   // valor inválido, o algo que no se puede hacer
        'P0019' => 422,   // no está en la papelera
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    public function __construct()
    {
        $this->middleware('auth:api');
    }

    private function traducirErrorPostgres(QueryException $e): array
    {
        $sqlState = $e->errorInfo[0] ?? null;
        if (!isset(self::ERRORES_NEGOCIO[$sqlState])) {
            return ['Ocurrió un error al procesar la solicitud', 500];
        }
        $mensaje = $e->errorInfo[2] ?? $e->getMessage();
        $mensaje = preg_replace('/^.*?ERROR:\s*/s', '', $mensaje);
        $mensaje = preg_split('/\R\s*(CONTEXT|CONTEXTO|DETALLE|DETAIL|HINT):/', $mensaje)[0];
        return [trim($mensaje), self::ERRORES_NEGOCIO[$sqlState]];
    }

    private function auditoria(Request $request): array
    {
        $u = auth('api')->user();
        return [
            isset($u->id) ? (int) $u->id : null,
            $u->login_user ?? null,
            trim(($u->name ?? '') . ' ' . ($u->surname ?? '')) ?: null,
            $request->ip(),
            $request->userAgent(),
            (string) Str::uuid(),
        ];
    }

    private function datosDe(Request $request): array
    {
        if ($request->filled('json')) {
            $datos = json_decode($request->input('json'), true);
            return is_array($datos) ? $datos : [];
        }
        return $request->all();
    }

    private function ejecutar(callable $accion)
    {
        try {
            return $accion();
        } catch (QueryException $e) {
            [$m, $c] = $this->traducirErrorPostgres($e);
            return $this->errorResponse($m, $c);
        } catch (Exception $e) {
            sistemaLog('error', 'Error en las secciones de la tienda', ['message' => $e->getMessage()]);
            return $this->errorResponse($e->getMessage(), 500);
        }
    }

    /** Contesta y tira la caché de las páginas públicas. */
    private function responder($result)
    {
        $r = json_decode($result->result, true);

        InicioPublicoController::limpiar();

        return $this->successResponse($r['data'] ?? null, $r['message'] ?? 'Secciones de la página');
    }

    /**
     * El id de la página, o null para el principal.
     *
     * Se lee igual en todas: por la query (`?cuerpo_id=`) o por el cuerpo de
     * la petición, porque unas llegan por GET y otras por POST.
     */
    private function cuerpoDe(Request $request): ?int
    {
        $v = $request->input('cuerpo_id', $request->query('cuerpo_id'));
        return ($v === null || $v === '') ? null : (int) $v;
    }

    // ========================================================================
    // LEER
    // ========================================================================

    /** El árbol de una página: sus secciones en orden y el catálogo de tipos. */
    public function allSecciones(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_listar(?::BIGINT) as result',
                [$this->cuerpoDe($request)]
            );
            if ($result->result === null) {
                return $this->errorResponse('Esa página no existe', 404);
            }
            $r = json_decode($result->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    /**
     * Una sección con SU PLANTILLA al lado.
     *
     * Los dos en un viaje porque la pantalla no puede dibujar los campos sin
     * la plantilla: ella dice qué ajustes tiene este tipo de sección, de qué
     * tipo es cada uno y qué vale cuando nadie lo ha tocado.
     */
    public function getSeccion($id)
    {
        return $this->ejecutar(function () use ($id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_json(?::BIGINT) as result', [(int) $id]
            );
            if ($result->result === null) {
                return $this->errorResponse('Esa sección no existe', 404);
            }
            $r = json_decode($result->result, true);
            return $this->successResponse($this->conUrlDeImagen($r), 'Sección');
        });
    }

    /** Los grupos de productos que todavía no están en esta página. */
    public function gruposDisponibles(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_secciones_grupos_disponibles(?::BIGINT) as result',
                [$this->cuerpoDe($request)]
            )->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    /**
     * Los productos de un grupo, TAL COMO LOS VA A RECIBIR LA TIENDA.
     *
     * Es para la vista previa del editor de páginas, que pinta los trece tipos
     * nuevos con el mismo dibujo que la tienda. Usa `fn_grupo_productos_publico`
     * —la misma función que la página pública— y les pone la dirección de sus
     * fotos con los mismos ayudantes. Si aquí se usara la lista del CRM
     * (`fn_grupo_productos_contenido`), la previa enseñaría una tarjeta que no
     * existe: aquélla trae el costo y la descripción en HTML, y no trae ni las
     * fotos puestas ni el precio anterior.
     *
     * NO ES PÚBLICA aunque devuelva lo mismo: la pide el CRM con su sesión, y
     * una ruta abierta más es una ruta más que vigilar.
     */
    public function previaProductos($grupo)
    {
        return $this->ejecutar(function () use ($grupo) {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_grupo_productos_publico(?::BIGINT) as result',
                [(int) $grupo]
            )->result, true);

            // ESTA FUNCIÓN DEVUELVE LA LISTA PELADA, no el `{success, data}`
            // de las demás: la llama `fn_cuerpo_publico` para meterla dentro
            // de una sección, y allí un envoltorio sobraría.
            $lista = is_array($r) && array_key_exists('data', $r) ? $r['data'] : $r;
            if (!is_array($lista)) { $lista = []; }
            $lista = array_map(function ($p) {
                if (!is_array($p)) { return $p; }
                $p['imagenes'] = array_values(array_filter(array_map(
                    fn ($archivo) => $this->urlImagenDeProducto($archivo),
                    is_array($p['imagenes'] ?? null) ? $p['imagenes'] : []
                )));
                $p['marca_logo'] = $this->urlLogoDeMarca($p['marca_logo'] ?? null);
                return $p;
            }, $lista);

            return $this->successResponse($lista, 'Productos del grupo.');
        });
    }

    /**
     * EL CONTENIDO DE UNA SECCIÓN CLÁSICA, PARA LA VISTA PREVIA.
     *
     * Las ocho de siempre no guardan su contenido: lo sacan de una galería,
     * del catálogo o de las marcas al pintarse. La previa del CRM dibuja a
     * partir del FORMULARIO, así que esto es lo único que no puede saber —las
     * imágenes, las categorías o las marcas que le tocan—, y sale de la MISMA
     * función que usa la tienda.
     *
     * NO MIRA SI LA SECCIÓN ESTÁ VISIBLE NI EN FECHA: lo que se previsualiza
     * es justo lo que todavía no se ha encendido.
     */
    public function previaContenido($seccion)
    {
        return $this->ejecutar(function () use ($seccion) {
            $fila = DB::selectOne(
                'SELECT ecommerce.fn_seccion_previa_contenido(?::BIGINT) as result',
                [(int) $seccion]
            );
            $r = json_decode($fila->result ?? 'null', true);
            if (!is_array($r)) { $r = []; }

            // SIEMPRE LAS TRES LISTAS, aunque vengan vacías: un `{}` sin
            // claves se serializa como `[]` y al otro lado `data.imagenes`
            // sería `undefined`, que es lo mismo que «no llegó» y hace que
            // la previa no sepa distinguir «no hay» de «falló».
            $r = array_merge(['imagenes' => [], 'categorias' => [], 'marcas' => []], $r);

            // LAS MISMAS CARPETAS QUE EN LA TIENDA (InicioPublicoController::conUrls).
            // De la base sale el nombre del fichero, y un `<img src>` con un
            // nombre pelado se resuelve contra la dirección de la pantalla:
            // imagen rota y ni un error en la consola.
            if (isset($r['imagenes']) && is_array($r['imagenes'])) {
                $r['imagenes'] = array_map(function ($i) {
                    if (!is_array($i)) { return $i; }
                    $i['imagen']       = $this->urlArchivo($i['imagen'] ?? null, 'imagenes');
                    $i['imagen_movil'] = $this->urlArchivo($i['imagen_movil'] ?? null, 'imagenes');
                    return $i;
                }, $r['imagenes']);
            }
            if (isset($r['categorias']) && is_array($r['categorias'])) {
                $r['categorias'] = array_map(function ($c) {
                    if (!is_array($c)) { return $c; }
                    $c['imagen'] = $this->urlImagenEcommerce($c['imagen'] ?? null);
                    return $c;
                }, $r['categorias']);
            }
            // Una marca trae dos candidatas en carpetas distintas: la
            // programada (img/ecommerce) y el logo del catálogo (img/marcas).
            // Manda la programada mientras esté en fecha, igual que allá.
            if (isset($r['marcas']) && is_array($r['marcas'])) {
                $r['marcas'] = array_map(function ($m) {
                    if (!is_array($m)) { return $m; }
                    $m['imagen'] = $this->urlImagenEcommerce($m['imagen'] ?? null)
                                ?? $this->urlLogoDeMarca($m['logo'] ?? null);
                    unset($m['logo']);
                    return $m;
                }, $r['marcas']);
            }

            return $this->successResponse($r, 'Contenido de la sección.');
        });
    }

    /**
     * La dirección de la imagen de la sección.
     *
     * EN LA BASE VA SÓLO EL NOMBRE DEL FICHERO, así que la dirección se arma
     * aquí, en un sitio: mover el CRM de máquina es cambiar APP_URL y nada
     * más. Va junto al nombre y no en su lugar, porque lo que se vuelve a
     * guardar es el nombre.
     */
    private function conUrlDeImagen($r)
    {
        if (!is_array($r)) { return $r; }

        if (isset($r['seccion']['valores']['imagen'])) {
            $r['seccion']['valores']['imagen_url'] =
                $this->urlImagenEcommerce($r['seccion']['valores']['imagen']);
        }

        // Y LAS DE SUS ELEMENTOS, que también vienen en esta ficha.
        //
        // Faltaban: la base manda el nombre del fichero y nada más, así que al
        // abrir una cinta de marcas sus logos salían como cuadros vacíos —y en
        // la vista previa, como imágenes rotas— hasta que se tocaba algo y
        // respondía el controlador de elementos, que sí las pone. Sin ningún
        // error: un `<img>` sin `src` no se queja.
        if (isset($r['elementos']) && is_array($r['elementos'])) {
            foreach ($r['elementos'] as $i => $e) {
                if (!empty($e['imagen'])) {
                    $r['elementos'][$i]['imagen_url'] = $this->urlImagenEcommerce($e['imagen']);
                }
                if (!empty($e['imagen_movil'])) {
                    $r['elementos'][$i]['imagen_movil_url'] =
                        $this->urlImagenEcommerce($e['imagen_movil']);
                }
            }
        }

        return $r;
    }

    // ========================================================================
    // ESCRIBIR
    // ========================================================================

    /**
     * Una sección nueva al final de la página.
     *
     * NACE APAGADA: está vacía —sin imágenes, sin productos—, y la tienda se
     * salta las vacías. Encendida parecería estar en la página sin estarlo.
     */
    public function addSeccion(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'cuerpo_id'    => 'nullable|integer',
                'plantilla_id' => 'required|integer',
                'nombre'       => 'nullable|string|max:100',
                // Sólo las de tipo «Productos»; lo exige la base según la
                // `fuente` de la plantilla.
                'grupo_id'     => 'nullable|integer',
                'valores'         => 'nullable|array',
                'valores_tarjeta' => 'nullable|array',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_crear(?::BIGINT, ?::BIGINT, ?::JSONB, '
                . self::CASTS_AUDIT . ') as result',
                array_merge(
                    [$this->cuerpoDe($request), (int) $d['plantilla_id'], json_encode($d)],
                    $this->auditoria($request)
                )
            );

            sistemaLog('info', 'Sección de la tienda creada',
                       ['plantilla_id' => (int) $d['plantilla_id'],
                        'nombre' => (string) ($d['nombre'] ?? '')]);
            return $this->responder($result);
        });
    }

    /**
     * Guarda la sección entera: su nombre, su interruptor, su vigencia y sus
     * valores.
     *
     * LOS VALORES SE ESCRIBEN COMPLETOS, no clave a clave: lo que no venga
     * deja de estar guardado y vuelve al valor de fábrica de la plantilla. Es
     * lo que hace el botón de «volver al de la plantilla» de cada campo. La
     * imagen es la excepción y va por su propia puerta.
     */
    public function editSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'nombre'  => 'required|string|max:100',
                'visible' => 'nullable|boolean',
                'desde'   => 'nullable|string|max:40',
                'hasta'   => 'nullable|string|max:40',
                'valores'         => 'nullable|array',
                'valores_tarjeta' => 'nullable|array',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            // Los booleanos que llegan por JSON pueden venir en texto, y
            // `"false"` a secas es `true`.
            if (array_key_exists('visible', $d) && $d['visible'] !== null) {
                $d['visible'] = filter_var($d['visible'], FILTER_VALIDATE_BOOLEAN);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_guardar(?::BIGINT, ?::JSONB, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, json_encode($d)], $this->auditoria($request))
            );

            sistemaLog('info', 'Sección de la tienda guardada', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    /**
     * El interruptor, por su propia puerta.
     *
     * Apagar una sección tiene que funcionar SIEMPRE, aunque le falte algo por
     * corregir: si pasara por el guardado entero, una sección a medias no se
     * podría apagar.
     */
    public function visibleSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            // Sin `visible`, alterna. Es lo que hace el interruptor del árbol.
            $visible = array_key_exists('visible', $d) && $d['visible'] !== null
                ? filter_var($d['visible'], FILTER_VALIDATE_BOOLEAN) : null;

            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_visible(?::BIGINT, ?::BOOLEAN, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $visible], $this->auditoria($request))
            );
            return $this->responder($result);
        });
    }

    /**
     * UN SOLO AJUSTE, sin tocar los demás.
     *
     * Para las pantallas que deciden una sola cosa: el MODELADO estira una
     * sección con el ratón y lo único que cambia es su alto. Pasar eso por
     * `editSeccion` —que escribe los valores enteros— borraría lo demás.
     *
     * Es genérico: la pantalla dice qué clave toca y la plantilla decide si
     * existe y si el valor vale.
     */
    public function campoSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'clave' => 'required|string|max:40',
                'valor' => 'nullable|string|max:4000',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_campo(?::BIGINT, ?::TEXT, ?::TEXT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $d['clave'], $d['valor'] ?? null], $this->auditoria($request))
            );
            return $this->responder($result);
        });
    }

    /** El nuevo orden, tal como quedó al arrastrar. Tienen que ir todas. */
    public function ordenarSecciones(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'ids'   => 'required|array|min:1',
                'ids.*' => 'required|integer',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_ordenar(?::JSONB, ?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge(
                    [json_encode(array_map('intval', $d['ids'])), $this->cuerpoDe($request)],
                    $this->auditoria($request)
                )
            );
            return $this->responder($result);
        });
    }

    // ========================================================================
    // LA IMAGEN
    // ========================================================================

    /**
     * Sube (o reemplaza) la imagen de la sección.
     *
     * VA POR SU PROPIA PUERTA, no con `editSeccion`: aquélla escribe los
     * valores enteros, así que guardar el rótulo borraría la imagen.
     */
    public function imagenSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la imagen', 422);
            }

            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            try {
                $result = DB::selectOne(
                    'SELECT ecommerce.fn_secciones_imagen(?::BIGINT, ?::TEXT, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge([(int) $id, $nuevo], $this->auditoria($request))
                );
            } catch (QueryException $e) {
                // La fila no llegó a guardarse: el fichero recién subido se
                // quedaría en el disco sin que nada apunte a él.
                $this->borrarImagenEcommerce($nuevo);
                throw $e;
            }

            return $this->responderImagen($result, $nuevo);
        });
    }

    /** La quita de la sección y borra el fichero. */
    public function quitarImagenSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_imagen(?::BIGINT, ?::TEXT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, null], $this->auditoria($request))
            );

            return $this->responderImagen($result, null);
        });
    }

    /**
     * Contesta y borra del disco la imagen que acaba de dejar de usarse.
     *
     * SE MIRAN LAS DOS TABLAS DE SECCIONES mientras conviven: estos ficheros
     * se suben por esta puerta y por la de `inicio`, y el que se va puede
     * seguir en uso en la otra. El nombre lo pone el servidor al azar, así que
     * no puede coincidir con uno de otra parte.
     */
    private function responderImagen($result, ?string $nuevo)
    {
        $r = json_decode($result->result, true);
        $anterior = $r['data']['anterior'] ?? null;

        if ($anterior && $anterior !== $nuevo) {
            $enUso = DB::selectOne(
                'SELECT (SELECT count(*) FROM ecommerce.secciones
                          WHERE deleted_at IS NULL AND valores ->> ' . "'imagen'" . ' = ?)
                      + (SELECT count(*) FROM ecommerce.inicio_secciones WHERE imagen = ?) as n',
                [$anterior, $anterior]
            );
            if ((int) ($enUso->n ?? 0) === 0) {
                $this->borrarImagenEcommerce($anterior);
            }
        }

        InicioPublicoController::limpiar();

        return $this->successResponse($r['data']['secciones'] ?? null,
                                      $r['message'] ?? 'Secciones de la página');
    }

    // ========================================================================
    // LA PAPELERA
    // ========================================================================

    /** A la papelera. Hay que apagarla antes; lo exige la base. */
    public function deleteSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_eliminar(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->auditoria($request))
            );

            sistemaLog('info', 'Sección de la tienda enviada a la papelera', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    public function papelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_secciones_papelera_listar(?::BIGINT) as result',
                [$this->cuerpoDe($request)]
            )->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    /** Vuelve al final de su página y apagada. */
    public function restaurarSeccion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_restaurar(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->auditoria($request))
            );

            sistemaLog('info', 'Sección de la tienda restaurada', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    /**
     * Vacía la papelera ENTERA: borra de verdad las secciones que haya ahí y
     * las galerías de los banners que se queden sin dueño. No lleva ids, como
     * el resto de las papeleras de la casa: es un botón, no una selección.
     *
     * NO SE BORRA NINGÚN FICHERO. Las imágenes de un banner no son del banner:
     * se eligieron de la biblioteca compartida y pueden estar puestas en otras
     * diez partes. Lo que se va es la fila que las ponía ahí.
     */
    public function vaciarPapelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_secciones_papelera_vaciar(' . self::CASTS_AUDIT . ') as result',
                $this->auditoria($request)
            );

            $r = json_decode($result->result, true);

            // LOS FICHEROS DE LOS ELEMENTOS DE LAS SECCIONES QUE SE FUERON.
            // Los recoge la base ANTES de borrar las filas, porque después no
            // habría de dónde sacar los nombres. Las imágenes de una GALERÍA
            // no vienen aquí: salen de la biblioteca compartida y pueden
            // estar en otras diez partes.
            foreach (($r['data']['sueltas'] ?? []) as $fichero) {
                $this->borrarImagenEcommerce($fichero);
            }

            InicioPublicoController::limpiar();

            sistemaLog('info', 'Papelera de secciones vaciada');
            return $this->successResponse($r['data']['secciones'] ?? null,
                                          $r['message'] ?? 'Papelera de secciones');
        });
    }
}
