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
 * EL DISEÑO DE LA FICHA DEL PRODUCTO
 * (ecommerce.detalle_producto + _bloques + _cintas).
 *
 * Hasta el 29/11/2026 la ficha era FIJA: el orden de la columna de compra,
 * los colores y los botones estaban escritos en el código de la tienda.
 *
 * HAY VARIOS DISEÑOS, como los encabezados y los pies: cada uno con su nombre
 * y sus fechas, uno predeterminado, y la tienda pinta el que toque hoy
 * (`fn_detalle_vigente_id`). El predeterminado no se apaga, no se borra y no
 * lleva fechas.
 *
 * UN DISEÑO SON SEIS BLOQUES Y SUS CINTAS:
 *
 *   · Los SEIS BLOQUES —referencia y marca, nombre, forma de pago, precio,
 *     cintas y botones— son siempre los mismos: nacen con el diseño y no se
 *     crean ni se borran. Lo que se edita es su ORDEN, si se VEN y su PINTA.
 *     El precio y los botones no se pueden esconder.
 *   · Las CINTAS son franjas de una o dos filas, y cada fila lleva frases
 *     (con trozos en negrita) y grupos de iconos. Diez por diseño.
 *
 * AQUÍ NO SE VALIDAN LAS REGLAS, sólo la forma. Los topes, qué cabe en una
 * cinta y qué bloque no se puede esconder los comprueban las funciones: así
 * la regla vive en un sitio y no en dos que se separan.
 *
 *   GET    ecommerce/detalleProducto/disenos                la lista, con quién manda hoy
 *   GET    ecommerce/detalleProducto/getDiseno              ?diseno_id=
 *   POST   ecommerce/detalleProducto/addDiseno              { nombre, copiar_de? }
 *   POST   ecommerce/detalleProducto/saveDiseno/{id}        { nombre, desde?, hasta?, activo? }
 *   POST   ecommerce/detalleProducto/activarDiseno/{id}     { activo? }
 *   POST   ecommerce/detalleProducto/principalDiseno/{id}
 *   DELETE ecommerce/detalleProducto/deleteDiseno/{id}      permiso «eliminar»
 *
 *   POST   ecommerce/detalleProducto/saveBloque/{id}        colores, tamaños, botones
 *   POST   ecommerce/detalleProducto/activarBloque/{id}     { visible? }
 *   POST   ecommerce/detalleProducto/ordenarBloques         { ids: [...] }
 *
 *   POST   ecommerce/detalleProducto/addCinta               { diseno_id?, … }
 *   POST   ecommerce/detalleProducto/saveCinta/{id}         { filas?, fondo?, … }
 *   DELETE ecommerce/detalleProducto/deleteCinta/{id}       va a la papelera
 *   POST   ecommerce/detalleProducto/ordenarCintas          { ids: [...] }
 *   POST   ecommerce/detalleProducto/imagenCinta            multipart: imagen → { archivo, url }
 *
 *   GET    ecommerce/detalleProducto/papelera               ?diseno_id=
 *   POST   ecommerce/detalleProducto/restaurarCinta/{id}
 *   DELETE ecommerce/detalleProducto/vaciarPapelera         ?diseno_id=; permiso «vaciar»
 *   GET    ecommerce/detalleProducto/auditoria              ?tabla=&id=&pagina=&tamanio=
 */
class DetalleProductoController extends Controller
{
    use ApiResponder;
    use \App\Http\Controllers\Concerns\AccesoDeLaPantalla;
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce;

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,
        'P0013' => 404,
        'P0015' => 422,
        'P0016' => 422,
        'P0019' => 404,
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    /** Las tablas de la ficha que se pueden auditar, y nada más. */
    private const TABLAS_AUDITABLES = [
        'detalle_producto', 'detalle_producto_bloques', 'detalle_producto_cintas',
    ];

    /** El programa de la pantalla, para los permisos que se comprueban aquí. */
    private const PANTALLA = 'editFichaProducto';

    public function __construct()
    {
        $this->middleware('auth:api');
    }

    // ================================================================
    // AYUDANTES
    // ================================================================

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

    /**
     * Los seis datos del usuario para `ecommerce.fn_contexto_auditoria`.
     * Sin esto la auditoría se escribe igual, pero el usuario sale «postgres».
     */
    private function contexto(Request $request): array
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

    /** El diseño que se está editando, si vino. */
    private function disenoDe(Request $request): ?int
    {
        $d = $this->datosDe($request);
        $id = $d['diseno_id'] ?? $request->query('diseno_id');
        return ($id === null || $id === '') ? null : (int) $id;
    }

    private function responder($result, string $porDefecto = 'Diseño de la ficha')
    {
        $r = json_decode($result->result, true);

        // La tienda lee el diseño de una caché, como las secciones
        DetalleProductoPublicoController::limpiar();

        return $this->successResponse($this->conUrls($r['data'] ?? null),
                                      $r['message'] ?? $porDefecto);
    }

    /**
     * Las direcciones de los logos que lleven las cintas.
     *
     * En la base va el NOMBRE del fichero, dentro del jsonb de las filas; la
     * pantalla necesita poder enseñarlo. Se arma aquí y no en la base porque
     * mover el CRM de máquina —o cambiarle el puerto— no puede dejar
     * direcciones viejas guardadas.
     */
    private function conUrls($data)
    {
        if (!is_array($data) || !isset($data['cintas']) || !is_array($data['cintas'])) {
            return $data;
        }

        foreach ($data['cintas'] as &$cinta) {
            if (!isset($cinta['filas']) || !is_array($cinta['filas'])) {
                continue;
            }
            foreach ($cinta['filas'] as &$fila) {
                if (!is_array($fila)) {
                    continue;
                }
                foreach ($fila as &$pieza) {
                    if (!is_array($pieza) || ($pieza['tipo'] ?? '') !== 'iconos') {
                        continue;
                    }
                    foreach ($pieza['iconos'] ?? [] as $i => $icono) {
                        if (!empty($icono['imagen'])) {
                            $pieza['iconos'][$i]['imagen_url'] =
                                $this->urlImagenEcommerce($icono['imagen']);
                        }
                    }
                }
                unset($pieza);
            }
            unset($fila);
        }
        unset($cinta);

        return $data;
    }

    /** El try/catch es el mismo en todos: se escribe una vez. */
    private function ejecutar(callable $accion)
    {
        try {
            return $accion();
        } catch (QueryException $e) {
            [$m, $c] = $this->traducirErrorPostgres($e);
            return $this->errorResponse($m, $c);
        } catch (Exception $e) {
            sistemaLog('error', 'Error en el diseño de la ficha', ['message' => $e->getMessage()]);
            return $this->errorResponse($e->getMessage(), 500);
        }
    }

    /** Una función que recibe (p_id, p_datos jsonb) y los seis de auditoría. */
    private function guardarConDatos(Request $request, string $funcion, ?int $id, array $datos)
    {
        $result = DB::selectOne(
            "SELECT ecommerce.$funcion(?::BIGINT, ?::JSONB, " . self::CASTS_AUDIT . ') as result',
            array_merge([$id, json_encode($datos)], $this->contexto($request))
        );
        return $this->responder($result);
    }

    // ================================================================
    // LOS DISEÑOS
    // ================================================================

    public function disenos()
    {
        return $this->ejecutar(function () {
            $r = json_decode(DB::selectOne('SELECT ecommerce.fn_detalles_listar() as result')->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    public function getDiseno(Request $request)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_detalle_obtener(?::BIGINT) as result', [$this->disenoDe($request)])));
    }

    /** Nace COPIANDO a otro: en blanco habría que escribirlo todo otra vez. */
    public function addDiseno(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $validator = Validator::make($this->datosDe($request), [
                'nombre'    => 'required|string|max:60',
                'copiar_de' => 'nullable|integer',
            ], [
                'nombre.required' => 'El nombre del diseño es obligatorio',
                'nombre.max'      => 'El nombre no puede superar los 60 caracteres',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            $result = DB::selectOne(
                'SELECT ecommerce.fn_detalles_crear(?::TEXT, ?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$d['nombre'], $d['copiar_de'] ?? null], $this->contexto($request))
            );

            sistemaLog('info', 'Diseño de ficha creado', ['nombre' => $d['nombre']]);
            return $this->responder($result);
        });
    }

    public function saveDiseno(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'nombre' => 'required|string|max:60',
                // Llegan como las escribe la pantalla ('2026-12-01T00:00');
                // de validarlas se encarga la base
                'desde'  => 'nullable|string|max:40',
                'hasta'  => 'nullable|string|max:40',
                'activo' => 'nullable|boolean',
            ], [
                'nombre.required' => 'El nombre del diseño es obligatorio',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            return $this->guardarConDatos($request, 'fn_detalles_guardar', (int) $id, [
                'nombre' => $d['nombre'],
                'desde'  => $d['desde'] ?? null,
                'hasta'  => $d['hasta'] ?? null,
                'activo' => array_key_exists('activo', $d)
                    ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : true,
            ]);
        });
    }

    /** Sin `activo`, alterna: es lo que hace el interruptor de la lista. */
    public function activarDiseno(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);
            $activo = array_key_exists('activo', $d)
                ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : null;

            return $this->responder(DB::selectOne(
                'SELECT ecommerce.fn_detalles_activar(?::BIGINT, ?::BOOLEAN, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $activo], $this->contexto($request))));
        });
    }

    public function principalDiseno(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_detalles_principal(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    /**
     * Borrar un diseño NO TIENE PAPELERA, así que el permiso se comprueba
     * aquí: esconder el botón no impide la llamada.
     */
    public function deleteDiseno(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            if ($no = $this->exigirPermiso(self::PANTALLA, 'eliminar',
                        'No tiene permiso para borrar un diseño de la ficha')) {
                return $no;
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_detalles_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->contexto($request)));

            sistemaLog('info', 'Diseño de ficha borrado', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    // ================================================================
    // LOS BLOQUES
    // ================================================================

    public function saveBloque(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'visible'          => 'nullable|boolean',
                'color'            => 'nullable|string|max:7',
                'color_secundario' => 'nullable|string|max:7',
                'tamano'           => 'nullable|integer',
                'mayusculas'       => 'nullable|boolean',
                'tachado_visible'  => 'nullable|boolean',
                'redondeo'         => 'nullable|integer',
                'disposicion'      => 'nullable|string|in:lado,debajo',
                'principal_texto'        => 'nullable|string|max:7',
                'principal_borde'        => 'nullable|string|max:7',
                'principal_hover_fondo'  => 'nullable|string|max:7',
                'principal_hover_texto'  => 'nullable|string|max:7',
                'principal_hover_borde'  => 'nullable|string|max:7',
                'secundario_fondo'       => 'nullable|string|max:7',
                'secundario_borde'       => 'nullable|string|max:7',
                'secundario_hover_fondo' => 'nullable|string|max:7',
                'secundario_hover_texto' => 'nullable|string|max:7',
                'secundario_hover_borde' => 'nullable|string|max:7',
            ], [
                'disposicion.in' => 'Los botones van al lado o uno debajo del otro',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            foreach (['visible', 'mayusculas', 'tachado_visible'] as $campo) {
                if (array_key_exists($campo, $d)) {
                    $d[$campo] = filter_var($d[$campo], FILTER_VALIDATE_BOOLEAN);
                }
            }
            // Un número vacío es NULO, no cero: «el que le dé la tienda»
            foreach (['tamano', 'redondeo'] as $campo) {
                if (array_key_exists($campo, $d) && ($d[$campo] === '' || $d[$campo] === null)) {
                    unset($d[$campo]);
                }
            }

            return $this->guardarConDatos($request, 'fn_detalle_bloques_guardar', (int) $id, $d);
        });
    }

    /** Sin `visible`, alterna. El precio y los botones no se esconden. */
    public function activarBloque(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);
            $visible = array_key_exists('visible', $d)
                ? filter_var($d['visible'], FILTER_VALIDATE_BOOLEAN) : null;

            return $this->responder(DB::selectOne(
                'SELECT ecommerce.fn_detalle_bloques_activar(?::BIGINT, ?::BOOLEAN, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $visible], $this->contexto($request))));
        });
    }

    // ================================================================
    // LAS CINTAS
    // ================================================================

    public function addCinta(Request $request)  { return $this->guardarCinta($request, null); }
    public function saveCinta(Request $request, $id) { return $this->guardarCinta($request, (int) $id); }

    private function guardarCinta(Request $request, ?int $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'diseno_id'    => 'nullable|integer',
                'visible'      => 'nullable|boolean',
                'movimiento'   => 'nullable|boolean',
                'velocidad'    => 'nullable|integer',
                'fondo'        => 'nullable|string|max:7',
                'borde_color'  => 'nullable|string|max:7',
                'borde_grosor' => 'nullable|integer',
                'relleno'      => 'nullable|integer',
                'fuente'       => 'nullable|string|max:20',
                // LAS FILAS LLEGAN ENTERAS Y LAS COMPRUEBA LA BASE
                // (fn_detalle_cinta_validar_filas): son tres niveles —filas,
                // piezas e iconos— y repetir aquí esa comprobación sería
                // tenerla en dos sitios que se separan al primer cambio
                'filas'        => 'nullable|array',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            foreach (['visible', 'movimiento'] as $campo) {
                if (array_key_exists($campo, $d)) {
                    $d[$campo] = filter_var($d[$campo], FILTER_VALIDATE_BOOLEAN);
                }
            }
            foreach (['velocidad', 'borde_grosor', 'relleno'] as $campo) {
                if (array_key_exists($campo, $d) && ($d[$campo] === '' || $d[$campo] === null)) {
                    unset($d[$campo]);
                }
            }

            // DE `diseno_id` A `detalle_id`: hacia fuera esto se llama «diseño»
            // —es la palabra de la pantalla— y la tabla se llama
            // `detalle_producto`, así que la función lo pide con su nombre.
            // Sin esta línea la clave no casa, la función no encuentra el
            // diseño y la cinta nueva se va al PREDETERMINADO: no falla nada,
            // simplemente aparece donde no es.
            if (array_key_exists('diseno_id', $d)) {
                $d['detalle_id'] = $d['diseno_id'];
                unset($d['diseno_id']);
            }

            return $this->guardarConDatos($request, 'fn_detalle_cintas_guardar', $id, $d);
        });
    }

    public function deleteCinta(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_detalle_cintas_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    public function ordenarBloques(Request $request) { return $this->ordenar($request, 'bloques'); }
    public function ordenarCintas(Request $request)  { return $this->ordenar($request, 'cintas'); }

    private function ordenar(Request $request, string $que)
    {
        return $this->ejecutar(function () use ($request, $que) {
            $ids = $this->datosDe($request)['ids'] ?? null;
            if (!is_array($ids) || !$ids) {
                return $this->errorResponse('No se indicó el orden nuevo', 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_detalle_ordenar(?::TEXT, ?::JSONB, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$que, json_encode(array_values(array_map('intval', $ids)))],
                            $this->contexto($request))
            );
            return $this->responder($result);
        });
    }

    /**
     * Un logo para un grupo de iconos de una cinta.
     *
     * NO GUARDA NADA EN LA BASE: sube el fichero y devuelve su nombre y su
     * dirección, y la pantalla lo mete donde toca dentro de las filas y
     * guarda la cinta entera. Es así porque un icono vive dentro de un jsonb
     * y no tiene id propio al que colgarle el fichero.
     */
    public function imagenCinta(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la imagen', 422);
            }

            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            return $this->successResponse([
                'archivo' => $nuevo,
                'url'     => $this->urlImagenEcommerce($nuevo),
            ], 'Imagen subida');
        });
    }

    // ================================================================
    // PAPELERA
    // ================================================================

    public function papelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_detalle_cintas_papelera(?::BIGINT) as result',
                [$this->disenoDe($request)])->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    public function restaurarCinta(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_detalle_cintas_restaurar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    /**
     * Vaciar no tiene vuelta atrás, así que el permiso se comprueba AQUÍ:
     * esconder el botón no impide la llamada.
     */
    public function vaciarPapelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            if ($no = $this->exigirPermiso(self::PANTALLA, 'vaciar',
                        'No tiene permiso para vaciar la papelera de cintas')) {
                return $no;
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_detalle_cintas_vaciar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$this->disenoDe($request)], $this->contexto($request))
            );
            $r = json_decode($result->result, true);

            sistemaLog('info', 'Papelera de cintas vaciada', $r['data'] ?? []);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    // ================================================================
    // AUDITORÍA
    // ================================================================

    public function auditoria(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $tabla = $request->query('tabla', 'detalle_producto');
            if (!in_array($tabla, self::TABLAS_AUDITABLES, true)) {
                return $this->errorResponse('Esa tabla no es del diseño de la ficha', 422);
            }

            $id = $request->query('id');
            if ($id === null || $id === '') {
                return $this->errorResponse('Falta el registro', 422);
            }

            $r = json_decode(DB::selectOne(
                'SELECT auditoria.fn_auditoria_listar_paginado(?::TEXT, ?::TEXT, NULL, NULL, NULL, '
                . '?::INTEGER, ?::INTEGER) as result',
                [
                    $tabla,
                    (string) $id,
                    max(1, (int) $request->query('pagina', 1)),
                    min(100, max(1, (int) $request->query('tamanio', 20))),
                ]
            )->result, true);

            return $this->successResponse($r['data'] ?? $r, $r['message'] ?? 'Auditoría');
        });
    }
}
