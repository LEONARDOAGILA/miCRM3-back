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
 * LAS DECORACIONES DE TEMPORADA DE LA TIENDA (administración).
 *
 * Nieve en diciembre, corazones en febrero, calabazas en octubre: una capa de
 * partículas que cae encima de la página en ciertas fechas.
 *
 * SÓLO SE DIBUJA UNA, y quién gana lo decide la base (`fn_decoracion_hoy`): la
 * puntual tapa a la que se repite cada año y, entre iguales, la de orden más
 * bajo. Aquí no hay nada de esa lógica; esta pantalla sólo mantiene la lista.
 *
 *   GET    ecommerce/decoracion/allDecoraciones
 *   GET    ecommerce/decoracion/catalogos            efectos, intensidades, alcances y el tope de segundos
 *   POST   ecommerce/decoracion/addDecoracion        { nombre, efecto, intensidad?, segundos?, alcance?,
 *                                                      desde, hasta, anual?, activo? }
 *   POST   ecommerce/decoracion/editDecoracion/{id}  lo mismo
 *   POST   ecommerce/decoracion/activarDecoracion/{id}  { activo? }; sin ella, alterna
 *   POST   ecommerce/decoracion/ordenarDecoraciones  { ids: [...] }  la lista entera
 *   DELETE ecommerce/decoracion/deleteDecoracion/{id}   a la papelera
 *   GET    ecommerce/decoracion/papelera
 *   POST   ecommerce/decoracion/restaurar            { ids: [...] }
 *   DELETE ecommerce/decoracion/vaciarPapelera       borra de verdad lo que haya ahí
 *   GET    ecommerce/decoracion/auditoria            ?id=&pagina=&tamanio=
 *
 * LOS SEGUNDOS SON «TODO EL TIEMPO» CUANDO NO VIENEN. Un `segundos` vacío o
 * ausente se guarda como NULL, que es lo que la tienda lee como «no se quita
 * sola». Entre 5 y 60 si viene; lo dice la base y además el CHECK.
 *
 * LA CACHÉ PÚBLICA SE TIRA EN CUALQUIER CAMBIO, incluido apagar y ordenar: un
 * cambio de orden puede cambiar cuál es la decoración que gana hoy.
 */
class DecoracionController extends Controller
{
    use ApiResponder;

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,   // falta un dato obligatorio
        'P0013' => 404,   // no existe
        'P0015' => 422,   // valor inválido, o algo que no se puede hacer
        'P0019' => 422,   // no está en la papelera
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    /**
     * Sólo forma y tipos. Las reglas de verdad —el catálogo de efectos, el
     * rango de los segundos, las fechas, el nombre repetido— las decide
     * `fn_decoracion_validaciones`, que es la única que las sabe todas.
     */
    private const REGLAS = [
        'nombre'     => 'required|string|max:100',
        'efecto'     => 'required|string|max:20',
        'intensidad' => 'nullable|string|max:10',
        // Nullable a propósito: vacío = todo el tiempo.
        'segundos'   => 'nullable|integer',
        'alcance'    => 'nullable|string|max:10',
        'desde'      => 'required|date_format:Y-m-d',
        'hasta'      => 'required|date_format:Y-m-d',
        'anual'      => 'nullable|boolean',
        'activo'     => 'nullable|boolean',
    ];

    public function __construct()
    {
        $this->middleware('auth:api');
    }

    // ================================================================
    // LISTADOS
    // ================================================================

    public function allDecoraciones()
    {
        return $this->ejecutar(function () {
            return $this->successResponse(
                DB::select('SELECT * FROM ecommerce.fn_decoracion_listar()'),
                'Decoraciones de la tienda'
            );
        });
    }

    /** Lo que llenan los combos del formulario. Sale de la base para que no se desincronice del CHECK. */
    public function catalogos()
    {
        return $this->ejecutar(function () {
            $r = DB::selectOne('SELECT ecommerce.fn_decoracion_catalogos() as result');
            return $this->successResponse(json_decode($r->result, true), 'Catálogos de las decoraciones');
        });
    }

    public function papelera()
    {
        return $this->ejecutar(function () {
            return $this->successResponse(
                DB::select('SELECT * FROM ecommerce.fn_decoracion_papelera_listar()'),
                'Papelera de las decoraciones'
            );
        });
    }

    /**
     * Los movimientos de UNA decoración.
     *
     * NO HAY SQL PROPIO PARA ESTO: la auditoría la escribe el disparador
     * `trg_decoraciones_audit` y se lee con el lector general de la casa. Por
     * eso la tabla tiene la clave llamada `id` y no `dec_id` —
     * `auditoria.fn_auditar_cambios()` graba `NEW.id` a pelo.
     */
    public function auditoria(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $id = (int) $request->query('id', 0);
            if ($id <= 0) {
                return $this->errorResponse('No se indicó de qué decoración ver los movimientos', 422);
            }

            $pagina  = max((int) $request->query('pagina', 1), 1);
            $tamanio = min(max((int) $request->query('tamanio', 20), 1), 100);

            $r = DB::selectOne(
                'SELECT auditoria.fn_auditoria_listar_paginado(?::TEXT, ?::TEXT, NULL, NULL, NULL, ?::INTEGER, ?::INTEGER) as result',
                ['decoraciones', (string) $id, $pagina, $tamanio]
            );

            return $this->successResponse(json_decode($r->result, true), 'Movimientos de la decoración');
        });
    }

    // ================================================================
    // GUARDAR
    // ================================================================

    public function addDecoracion(Request $request)
    {
        return $this->guardar($request, null);
    }

    public function editDecoracion(Request $request, $id)
    {
        return $this->guardar($request, (int) $id);
    }

    private function guardar(Request $request, ?int $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, self::REGLAS);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            // Los booleanos llegan como texto desde el formulario: "false" a
            // secas es true si se lee sin más (regla de la casa).
            foreach (['anual', 'activo'] as $campo) {
                if (array_key_exists($campo, $d) && $d[$campo] !== null) {
                    $d[$campo] = filter_var($d[$campo], FILTER_VALIDATE_BOOLEAN);
                }
            }

            // Vacío = todo el tiempo. Si se dejara '' la base vería un texto y
            // no un NULL, y el entero no validaría.
            if (array_key_exists('segundos', $d) && ($d['segundos'] === '' || $d['segundos'] === null)) {
                unset($d['segundos']);
            }

            $sql = $id === null
                ? 'SELECT ecommerce.fn_decoracion_crear(?::JSONB, ' . self::CASTS_AUDIT . ') as id'
                : 'SELECT ecommerce.fn_decoracion_modificar(?::BIGINT, ?::JSONB, ' . self::CASTS_AUDIT . ') as id';

            $params = $id === null
                ? array_merge([json_encode($d)], $this->auditoria2($request))
                : array_merge([$id, json_encode($d)], $this->auditoria2($request));

            $r = DB::selectOne($sql, $params);

            DecoracionPublicoController::limpiar();
            sistemaLog('info', $id === null ? 'Decoración creada' : 'Decoración guardada',
                       ['nombre' => (string) ($d['nombre'] ?? ''), 'id' => $r->id]);

            return $this->successResponse(['id' => (int) $r->id],
                                          $id === null ? 'Decoración creada' : 'Decoración guardada');
        });
    }

    /** Sin `activo` alterna; con él, lo deja como se diga. Es el interruptor de la lista. */
    public function activarDecoracion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $activo = array_key_exists('activo', $d) && $d['activo'] !== null
                ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : null;

            $r = DB::selectOne(
                'SELECT ecommerce.fn_decoracion_activar(?::BIGINT, ?::BOOLEAN, ' . self::CASTS_AUDIT . ') as activo',
                array_merge([(int) $id, $activo], $this->auditoria2($request))
            );

            DecoracionPublicoController::limpiar();
            return $this->successResponse(['activo' => (bool) $r->activo],
                                          $r->activo ? 'Decoración encendida' : 'Decoración apagada');
        });
    }

    /** La lista entera en el orden nuevo, no sólo la que se movió. */
    public function ordenarDecoraciones(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $ids = $this->idsDe($request);
            if (!$ids) {
                return $this->errorResponse('No se indicó el orden', 422);
            }

            DB::selectOne(
                'SELECT ecommerce.fn_decoracion_ordenar(?::BIGINT[], ' . self::CASTS_AUDIT . ')',
                array_merge(['{' . implode(',', $ids) . '}'], $this->auditoria2($request))
            );

            DecoracionPublicoController::limpiar();
            return $this->successResponse(['ids' => $ids], 'Orden guardado');
        });
    }

    // ================================================================
    // PAPELERA
    // ================================================================

    public function deleteDecoracion(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            DB::selectOne(
                'SELECT ecommerce.fn_decoracion_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ')',
                array_merge([(int) $id], $this->auditoria2($request))
            );

            DecoracionPublicoController::limpiar();
            return $this->successResponse(['id' => (int) $id], 'Decoración enviada a la papelera');
        });
    }

    public function restaurar(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $ids = $this->idsDe($request);
            if (!$ids) {
                return $this->errorResponse('No se indicó qué restaurar', 422);
            }

            $r = DB::selectOne(
                'SELECT ecommerce.fn_decoracion_restaurar(?::BIGINT[], ' . self::CASTS_AUDIT . ') as cuantas',
                array_merge(['{' . implode(',', $ids) . '}'], $this->auditoria2($request))
            );

            DecoracionPublicoController::limpiar();
            return $this->successResponse(['cuantas' => (int) $r->cuantas], 'Decoraciones restauradas');
        });
    }

    /**
     * Vacía la papelera ENTERA; no lleva ids, igual que el resto de la casa.
     * No tiene vuelta atrás.
     */
    public function vaciarPapelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $r = DB::selectOne(
                'SELECT ecommerce.fn_decoracion_papelera_vaciar(' . self::CASTS_AUDIT . ') as cuantas',
                $this->auditoria2($request)
            );

            return $this->successResponse(['cuantas' => (int) $r->cuantas], 'Papelera vaciada');
        });
    }

    // ================================================================
    // INTERNOS
    // ================================================================

    private function ejecutar(callable $accion)
    {
        try {
            return $accion();
        } catch (QueryException $e) {
            [$m, $c] = $this->traducirErrorPostgres($e);
            return $this->errorResponse($m, $c);
        } catch (Exception $e) {
            sistemaLog('error', 'Error en las decoraciones de la tienda', ['message' => $e->getMessage()]);
            return $this->errorResponse($e->getMessage(), 500);
        }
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

    /**
     * El contexto para la auditoría.
     *
     * Se llama `auditoria2` y no `auditoria` porque ya hay un método público
     * con ese nombre —el endpoint que lee los movimientos— y en PHP no pueden
     * convivir los dos.
     */
    private function auditoria2(Request $request): array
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

    /** `{ ids: [...] }`, sólo los enteros positivos y sin repetidos. */
    private function idsDe(Request $request): array
    {
        $ids = $this->datosDe($request)['ids'] ?? [];
        if (!is_array($ids)) {
            return [];
        }
        return array_values(array_unique(array_filter(array_map('intval', $ids), fn ($i) => $i > 0)));
    }
}
