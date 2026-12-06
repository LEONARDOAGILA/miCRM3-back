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
 * LOS ELEMENTOS DE UNA SECCIÓN.
 *
 * Los tipos de sección de la etapa 5 llevan listas de cosas propias: las
 * imágenes de un banner, las tarjetas de una vitrina, los logos de una cinta
 * de marcas, las frases de una cinta promocional. Eso son los ELEMENTOS, y
 * viven en `ecommerce.seccion_elementos`.
 *
 * NO SON LO MISMO QUE UNA GALERÍA NI QUE UN GRUPO DE PRODUCTOS: aquéllos son
 * pantallas con vida propia que una sección APUNTA; esto es contenido que no
 * existe fuera de su sección y se va con ella.
 *
 * ESTE CONTROLADOR NO SABE QUÉ LLEVA CADA TIPO, igual que SeccionController.
 * Qué listas tiene una plantilla lo dice `plantilla_contenidos`; qué campos
 * tiene cada elemento, `plantilla_campos` con su `contenido_id`. Un tipo nuevo
 * no toca este fichero.
 *
 *   POST   ecommerce/elemento/addElemento            { seccion_id, contenido_id,
 *                                                      valores? } + multipart: imagen?
 *   POST   ecommerce/elemento/editElemento/{id}      { valores?, producto_id?, grupo_id? }
 *   POST   ecommerce/elemento/imagenElemento/{id}    { cual: pc|movil } + multipart: imagen
 *   DELETE ecommerce/elemento/imagenElemento/{id}    ?cual=pc|movil
 *   POST   ecommerce/elemento/ordenarElementos       { seccion_id, contenido_id, ids: [...] }
 *   DELETE ecommerce/elemento/deleteElemento/{id}
 *
 * LOS FICHEROS SE BORRAN DE VERDAD, sin papelera: un elemento es un trozo de
 * la sección, no un registro que alguien vaya a echar de menos. La base
 * devuelve en `sueltas` los que dejaron de usarse y aquí se quitan del disco.
 *
 * LA CACHÉ PÚBLICA SE TIRA EN CADA CAMBIO, como en las secciones.
 */
class SeccionElementoController extends Controller
{
    use ApiResponder;
    // El tope de peso lo decide el contenido, así que aquí se reescribe
    // `pesoMaximoImagen()`. El del trait se guarda con otro nombre para poder
    // caer en él cuando el contenido no diga nada.
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce {
        pesoMaximoImagen as private pesoDeSiempre;
    }

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,   // falta un dato obligatorio
        'P0013' => 404,   // no existe
        'P0015' => 422,   // valor inválido
        'P0019' => 422,   // no caben más
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    /**
     * El tope de peso de la imagen que se está subiendo AHORA.
     *
     * Lo dice el contenido (`plantilla_contenidos.peso_maximo_kb`): un logo de
     * cinta son 200 KB y un fondo de cuenta regresiva 2 MB. Se deja aquí y lo
     * lee `pesoMaximoImagen()`, que es lo que mira el trait al guardar Y lo que
     * sale en el mensaje de error, así que el número que se le enseña a quien
     * sube es siempre el de su campo.
     */
    private ?int $topeDeEsteContenido = null;

    public function __construct()
    {
        $this->middleware('auth:api');
    }

    protected function pesoMaximoImagen(): int
    {
        return $this->topeDeEsteContenido ?? $this->pesoDeSiempre();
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

    /**
     * Los datos, vengan como vengan.
     *
     * CON UNA IMAGEN DELANTE LA PETICIÓN ES MULTIPART, y ahí no caben objetos
     * ni listas: `valores` llega como una cadena de json dentro de un campo.
     * Por eso se mira si hay un `json` y, si no, se lee el cuerpo normal.
     */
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
            sistemaLog('error', 'Error en los elementos de una sección',
                       ['message' => $e->getMessage()]);
            return $this->errorResponse($e->getMessage(), 500);
        }
    }

    /**
     * Contesta, borra del disco lo que quedó suelto y tira la caché.
     *
     * ANTES DE BORRAR SE MIRA QUE NADIE MÁS USE EL FICHERO. El nombre lo pone
     * el servidor al azar, así que en la práctica no se repite; pero estas
     * imágenes comparten carpeta con las de las secciones y las de la tabla
     * vieja, y una comprobación barata evita el día en que alguien duplique
     * una fila a mano y se lleve por delante la imagen de otra.
     */
    private function responder($result)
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

        return $this->successResponse(
            $this->conUrls($r['data']['elementos'] ?? null),
            $r['data']['aviso'] ?? $r['message'] ?? 'Elementos de la sección'
        );
    }

    private function estaEnUso(?string $fichero): bool
    {
        if (!$fichero) {
            return true;   // nada que borrar
        }
        $n = DB::selectOne(
            'SELECT (SELECT count(*) FROM ecommerce.seccion_elementos
                      WHERE imagen = ? OR imagen_movil = ?)
                  + (SELECT count(*) FROM ecommerce.secciones
                      WHERE deleted_at IS NULL AND valores ->> ' . "'imagen'" . ' = ?)
                  + (SELECT count(*) FROM ecommerce.cuerpos
                      WHERE deleted_at IS NULL
                        AND (fondo_imagen = ? OR fondo_imagen_movil = ?)) as n',
            [$fichero, $fichero, $fichero, $fichero, $fichero]
        );
        return (int) ($n->n ?? 0) > 0;
    }

    /** La dirección de cada imagen, junto al nombre (no en su lugar). */
    private function conUrls($elementos)
    {
        if (!is_array($elementos)) {
            return $elementos;
        }
        foreach ($elementos as $i => $e) {
            if (!empty($e['imagen'])) {
                $elementos[$i]['imagen_url'] = $this->urlImagenEcommerce($e['imagen']);
            }
            if (!empty($e['imagen_movil'])) {
                $elementos[$i]['imagen_movil_url'] = $this->urlImagenEcommerce($e['imagen_movil']);
            }
        }
        return $elementos;
    }

    /**
     * El tope de peso de un contenido, y de paso que exista.
     *
     * Devuelve null si el contenido no existe: la base lo dirá con su mensaje,
     * y aquí no hace falta adelantarse.
     */
    private function topeDe(?int $contenidoId): void
    {
        $this->topeDeEsteContenido = null;
        if (!$contenidoId) {
            return;
        }
        $fila = DB::selectOne(
            'SELECT peso_maximo_kb FROM ecommerce.plantilla_contenidos WHERE id = ?',
            [$contenidoId]
        );
        if ($fila && $fila->peso_maximo_kb) {
            $this->topeDeEsteContenido = ((int) $fila->peso_maximo_kb) * 1024;
        }
    }

    private function contenidoDelElemento(int $id): ?int
    {
        $fila = DB::selectOne('SELECT contenido_id FROM ecommerce.seccion_elementos WHERE id = ?', [$id]);
        return $fila ? (int) $fila->contenido_id : null;
    }

    // ========================================================================
    // ESCRIBIR
    // ========================================================================

    /**
     * Un elemento nuevo al final de su lista.
     *
     * PUEDE LLEGAR CON SU IMAGEN EN EL MISMO VIAJE. Es lo normal: en una
     * vitrina, «añadir una tarjeta» ES elegir una imagen, y hacerlo en dos
     * peticiones dejaría una fila vacía en la pantalla si la segunda falla.
     */
    public function addElemento(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'seccion_id'   => 'required|integer',
                'contenido_id' => 'required|integer',
                'valores'      => 'nullable|array',
                'producto_id'  => 'nullable|integer',
                'grupo_id'     => 'nullable|integer',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $nuevo = null;
            if ($request->hasFile('imagen')) {
                $this->topeDe((int) $d['contenido_id']);
                [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
                if ($error !== null) {
                    return $this->errorResponse($error, 422);
                }
            }

            $payload = [
                'imagen'      => $nuevo,
                'valores'     => $d['valores'] ?? new \stdClass(),
                'producto_id' => $d['producto_id'] ?? null,
                'grupo_id'    => $d['grupo_id'] ?? null,
            ];

            try {
                $result = DB::selectOne(
                    'SELECT ecommerce.fn_elemento_crear(?::BIGINT, ?::BIGINT, ?::JSONB, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge(
                        [(int) $d['seccion_id'], (int) $d['contenido_id'], json_encode($payload)],
                        $this->auditoria($request)
                    )
                );
            } catch (QueryException $e) {
                // La fila no llegó a guardarse: el fichero se quedaría suelto
                if ($nuevo) {
                    $this->borrarImagenEcommerce($nuevo);
                }
                throw $e;
            }

            // La función devuelve el error dentro del json, no como excepción:
            // si no entró (el tope del contenido), el fichero también sobra.
            $r = json_decode($result->result, true);
            if (!($r['success'] ?? false) && $nuevo) {
                $this->borrarImagenEcommerce($nuevo);
            }

            return $this->responder($result);
        });
    }

    /** Los ajustes de un elemento. LA IMAGEN NO: va por su propia puerta. */
    public function editElemento(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'valores'     => 'nullable|array',
                'producto_id' => 'nullable|integer',
                'grupo_id'    => 'nullable|integer',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $payload = ['valores' => $d['valores'] ?? new \stdClass()];
            // Sólo se mandan si venían: la base deja lo que había cuando falta
            // la clave, y así guardar los textos no borra el producto elegido.
            foreach (['producto_id', 'grupo_id'] as $k) {
                if (array_key_exists($k, $d)) {
                    $payload[$k] = $d[$k];
                }
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_elemento_guardar(?::BIGINT, ?::JSONB, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, json_encode($payload)], $this->auditoria($request))
            );

            return $this->responder($result);
        });
    }

    /** La imagen de PC o la de celular. */
    public function imagenElemento(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $cual = $request->input('cual', 'pc');
            if (!in_array($cual, ['pc', 'movil'], true)) {
                return $this->errorResponse('La imagen tiene que ser «pc» o «movil»', 422);
            }
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la imagen', 422);
            }

            $this->topeDe($this->contenidoDelElemento((int) $id));
            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            try {
                $result = DB::selectOne(
                    'SELECT ecommerce.fn_elemento_imagen(?::BIGINT, ?::TEXT, ?::TEXT, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge([(int) $id, $cual, $nuevo], $this->auditoria($request))
                );
            } catch (QueryException $e) {
                $this->borrarImagenEcommerce($nuevo);
                throw $e;
            }

            $r = json_decode($result->result, true);
            if (!($r['success'] ?? false)) {
                $this->borrarImagenEcommerce($nuevo);
            }

            return $this->responder($result);
        });
    }

    /** La quita y borra el fichero. */
    public function quitarImagenElemento(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $cual = $request->input('cual', $request->query('cual', 'pc'));
            if (!in_array($cual, ['pc', 'movil'], true)) {
                return $this->errorResponse('La imagen tiene que ser «pc» o «movil»', 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_elemento_imagen(?::BIGINT, ?::TEXT, ?::TEXT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $cual, null], $this->auditoria($request))
            );

            return $this->responder($result);
        });
    }

    /** El orden dentro de una lista. Llegan TODOS los ids de ese contenido. */
    public function ordenarElementos(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, [
                'seccion_id'   => 'required|integer',
                'contenido_id' => 'required|integer',
                'ids'          => 'required|array|min:1',
                'ids.*'        => 'required|integer',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_elementos_ordenar(?::BIGINT, ?::BIGINT, ?::JSONB, '
                . self::CASTS_AUDIT . ') as result',
                array_merge(
                    [(int) $d['seccion_id'], (int) $d['contenido_id'],
                     json_encode(array_map('intval', $d['ids']))],
                    $this->auditoria($request)
                )
            );

            return $this->responder($result);
        });
    }

    /** Lo borra y se lleva sus ficheros. */
    public function deleteElemento(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_elemento_eliminar(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->auditoria($request))
            );

            return $this->responder($result);
        });
    }
}
