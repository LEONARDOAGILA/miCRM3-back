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
 * EL GIRO 360° DE UN PRODUCTO.
 *
 * Treinta y seis fotos tomadas cada diez grados. La tienda las va pasando
 * según el cliente arrastra el ratón, y da la impresión de que el producto
 * gira.
 *
 * ES DEL PRODUCTO, NO DE LA SECCIÓN. En la oficina las 36 fotos son elementos
 * de la sección: el mismo producto en dos páginas son 72 subidas y dos juegos
 * que se pueden desincronizar. Aquí se suben una vez y las usa cualquier
 * sección «Producto en 360°», en cualquier página.
 *
 *   GET    ecommerce/producto360/all360                 la lista: un producto por fila
 *   GET    ecommerce/producto360/get360/{producto}      las 36 casillas, llenas o vacías
 *   GET    ecommerce/producto360/disponibles360         los COMPLETOS, para el catálogo
 *   POST   ecommerce/producto360/imagen360/{producto}   { orden } + multipart: imagen
 *   DELETE ecommerce/producto360/imagen360/{producto}   ?orden=
 *   POST   ecommerce/producto360/ordenar360/{producto}  { imagenes: [...] }
 *   DELETE ecommerce/producto360/delete360/{producto}   el giro entero
 *
 * NO HAY PAPELERA, y es a propósito: una foto de un giro o está o no está. Al
 * borrar, la base devuelve los ficheros y aquí se quitan del disco.
 *
 * SE SUBE DE UNA EN UNA. Son 36 ficheros: mandarlos juntos es una petición de
 * decenas de megas que, si se corta, no deja nada. De una en una se ve la
 * barra avanzar y se puede parar a medias y seguir mañana.
 */
class Producto360Controller extends Controller
{
    use ApiResponder;
    // 500 KB por foto: son 36 y se descargan todas para que el giro no dé
    // tirones. A 4 MB cada una, el visor pesaría 144 MB.
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce {
        pesoMaximoImagen as private pesoDeSiempre;
    }

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,
        'P0013' => 404,
        'P0015' => 422,
        'P0019' => 422,   // está en uso en alguna sección
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    public function __construct()
    {
        $this->middleware('auth:api');
    }

    protected function pesoMaximoImagen(): int
    {
        return 512000;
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
            sistemaLog('error', 'Error en el giro 360 de un producto',
                       ['message' => $e->getMessage()]);
            return $this->errorResponse($e->getMessage(), 500);
        }
    }

    /**
     * Contesta, borra lo que quedó suelto y tira la caché pública.
     *
     * LA CACHÉ TAMBIÉN AQUÍ: las fotos del giro viajan dentro del json de la
     * página, así que cambiar una sin tirarla dejaría la tienda enseñando la
     * de antes hasta un minuto después.
     */
    private function responder($result, $datos = null)
    {
        $r = json_decode($result->result, true);

        if (!($r['success'] ?? false)) {
            return $this->errorResponse($r['message'] ?? 'No se pudo', 422);
        }

        foreach (($r['data']['sueltas'] ?? []) as $fichero) {
            if (!$this->estaEnUso($fichero)) {
                $this->borrarImagenEcommerce($fichero);
            }
        }

        InicioPublicoController::limpiar();

        return $this->successResponse($datos ?? $r['data'], $r['message'] ?? 'Giro 360');
    }

    private function estaEnUso(?string $fichero): bool
    {
        if (!$fichero) {
            return true;
        }
        $n = DB::selectOne(
            'SELECT count(*) as n FROM ecommerce.productos_360 WHERE imagen = ?', [$fichero]
        );
        return (int) ($n->n ?? 0) > 0;
    }

    /** La dirección de cada foto, junto al nombre. */
    private function conUrls($data)
    {
        if (!is_array($data)) {
            return $data;
        }

        // La ficha: una lista de 36 casillas
        if (isset($data['fotos']) && is_array($data['fotos'])) {
            foreach ($data['fotos'] as $i => $f) {
                $data['fotos'][$i]['imagen_url'] = $this->urlImagenEcommerce($f['imagen'] ?? null);
            }
            return $data;
        }

        // La lista: una fila por producto, con la primera foto de muestra
        foreach ($data as $i => $f) {
            if (is_array($f) && array_key_exists('imagen', $f)) {
                $data[$i]['imagen_url'] = $this->urlImagenEcommerce($f['imagen']);
            }
        }
        return $data;
    }

    // ========================================================================
    // LEER
    // ========================================================================

    /** Un producto por fila: cuántas fotos lleva, si está completo y si se usa. */
    public function all360()
    {
        return $this->ejecutar(function () {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_productos_360_listar() as result'
            )->result, true);
            return $this->successResponse($this->conUrls($r['data']), $r['message']);
        });
    }

    /** Las 36 casillas de un producto, llenas o vacías. */
    public function get360($producto)
    {
        return $this->ejecutar(function () use ($producto) {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_producto_360_json(?::BIGINT) as result', [(int) $producto]
            )->result, true);

            if (!($r['success'] ?? false)) {
                return $this->errorResponse($r['message'] ?? 'No existe', 404);
            }
            return $this->successResponse($this->conUrls($r['data']), $r['message']);
        });
    }

    /** Los que una sección puede elegir: con las 36 y que la tienda pueda enseñar. */
    public function disponibles360()
    {
        return $this->ejecutar(function () {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_productos_360_disponibles() as result'
            )->result, true);
            return $this->successResponse($this->conUrls($r['data']), $r['message']);
        });
    }

    // ========================================================================
    // ESCRIBIR
    // ========================================================================

    /** Una foto en su casilla. Si ya había una, la reemplaza y borra la vieja. */
    public function imagen360(Request $request, $producto)
    {
        return $this->ejecutar(function () use ($request, $producto) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, ['orden' => 'required|integer|min:1|max:36']);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la foto', 422);
            }

            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            try {
                $result = DB::selectOne(
                    'SELECT ecommerce.fn_producto_360_imagen(?::BIGINT, ?::INTEGER, ?::TEXT, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge([(int) $producto, (int) $d['orden'], $nuevo],
                                $this->auditoria($request))
                );
            } catch (QueryException $e) {
                $this->borrarImagenEcommerce($nuevo);
                throw $e;
            }

            $r = json_decode($result->result, true);
            if (!($r['success'] ?? false)) {
                $this->borrarImagenEcommerce($nuevo);
            }

            return $this->responder($result, array_merge(
                $r['data'] ?? [],
                ['imagen_url' => $this->urlImagenEcommerce($nuevo)]
            ));
        });
    }

    /** Vacía una casilla. */
    public function quitarImagen360(Request $request, $producto)
    {
        return $this->ejecutar(function () use ($request, $producto) {
            $orden = (int) $request->input('orden', $request->query('orden', 0));
            if ($orden < 1 || $orden > 36) {
                return $this->errorResponse('La posición tiene que ir de 1 a 36', 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_producto_360_imagen(?::BIGINT, ?::INTEGER, ?::TEXT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $producto, $orden, null], $this->auditoria($request))
            );

            return $this->responder($result);
        });
    }

    /**
     * El orden del giro.
     *
     * Llega la lista de FICHEROS en el orden nuevo, no de ids: la pantalla
     * arrastra casillas y lo que tiene a mano es el nombre de cada foto. La
     * base comprueba que sean exactamente las que ya hay, para que reordenar
     * no pueda quitar ninguna por accidente.
     */
    public function ordenar360(Request $request, $producto)
    {
        return $this->ejecutar(function () use ($request, $producto) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'imagenes'   => 'required|array|min:1|max:36',
                'imagenes.*' => 'required|string|max:200',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_producto_360_ordenar(?::BIGINT, ?::JSONB, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $producto, json_encode(array_values($d['imagenes']))],
                            $this->auditoria($request))
            );

            return $this->responder($result);
        });
    }

    /** El giro entero, con sus 36 ficheros. No deja si alguna sección lo usa. */
    public function delete360(Request $request, $producto)
    {
        return $this->ejecutar(function () use ($request, $producto) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_producto_360_eliminar(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $producto], $this->auditoria($request))
            );

            return $this->responder($result);
        });
    }
}
