<?php

namespace App\Http\Controllers\ecommerce;

use Exception;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Validator;
use Illuminate\Support\Str;
use App\Http\Controllers\Controller;
use App\Http\Controllers\Concerns\ImagenesDelEcommerce;
use App\Http\Controllers\Concerns\VideosDelEcommerce;
use App\Http\Resources\ApiResponder;

/**
 * LAS VENTANAS EMERGENTES DE LA TIENDA (administración).
 *
 * La publicidad que salta al entrar. Traída de «Publicidad de inicio» del CRM
 * de la oficina el 29/11/2026, con tres cosas que allá no se pueden hacer:
 * acepta VÍDEOS además de imágenes, SALEN VARIAS una detrás de otra en el
 * orden configurado, y cada una elige si se enseña como ventana centrada o a
 * TODA LA PANTALLA.
 *
 *   GET    ecommerce/ventanaEmergente/allVentanas
 *   GET    ecommerce/ventanaEmergente/catalogos          tipos, presentaciones, alcances y los límites de los ficheros
 *   GET    ecommerce/ventanaEmergente/auditoria          ?id=&pagina=&tamanio=
 *   POST   ecommerce/ventanaEmergente/subirImagen        multipart: imagen  -> { nombre, url }
 *   POST   ecommerce/ventanaEmergente/subirVideo         multipart: video   -> { nombre, url }
 *   POST   ecommerce/ventanaEmergente/addVentana         { nombre, tipo, imagen|video, presentacion?, alcance?,
 *                                                          enlace?, enlace_nueva?, repetir?, segundos?,
 *                                                          predeterminada?, desde?, hasta?, activo? }
 *   POST   ecommerce/ventanaEmergente/editVentana/{id}   lo mismo
 *   POST   ecommerce/ventanaEmergente/activarVentana/{id}   { activo? }; sin ella, alterna
 *   POST   ecommerce/ventanaEmergente/ordenarVentanas    { ids: [...] }  la lista entera
 *   DELETE ecommerce/ventanaEmergente/deleteVentana/{id}    a la papelera
 *   GET    ecommerce/ventanaEmergente/papelera
 *   POST   ecommerce/ventanaEmergente/restaurar          { ids: [...] }
 *   DELETE ecommerce/ventanaEmergente/vaciarPapelera     borra de verdad, y los ficheros con ella
 *
 * ----------------------------------------------------------------------------
 * EL FICHERO SE SUBE ANTES DE GUARDAR
 * ----------------------------------------------------------------------------
 * `subirImagen` / `subirVideo` dejan el fichero en el disco y devuelven su
 * nombre; la ficha lo guarda en el campo y el nombre viaja como un dato más al
 * crear o modificar. Es lo mismo que hace la oficina y lo que permite la vista
 * previa: se ve el vídeo antes de decidir si se guarda la ventana.
 *
 * EL PRECIO DE ESO son ficheros subidos que nadie llegó a usar, si quien estaba
 * editando cierra la ficha. Es el mismo precio que paga el resto del CRM y se
 * paga a gusto: lo contrario —subir al guardar— significa no poder ver nada
 * hasta después de guardar.
 *
 * ----------------------------------------------------------------------------
 * LOS FICHEROS SE BORRAN AL VACIAR LA PAPELERA, NO AL ELIMINAR
 * ----------------------------------------------------------------------------
 * Mientras una ventana se pueda restaurar, su imagen o su vídeo tienen que
 * seguir ahí. Y se borran SÓLO los que ya no usa ninguna fila viva: la misma
 * imagen puede estar en dos ventanas. Quién quedó libre lo dice la base
 * (`fn_ventana_papelera_vaciar` devuelve las listas), porque PHP no lo sabría
 * sin volver a preguntar y la base no sabe borrar un fichero.
 *
 * LA CACHÉ PÚBLICA SE TIRA EN CUALQUIER CAMBIO, incluido apagar y ordenar: el
 * orden es el orden en que el cliente las ve, así que moverlas cambia la tienda.
 */
class VentanaEmergenteController extends Controller
{
    use ApiResponder;
    use ImagenesDelEcommerce;
    use VideosDelEcommerce;

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,   // falta un dato obligatorio
        'P0013' => 404,   // no existe
        'P0015' => 422,   // valor inválido, o algo que no se puede hacer
        'P0019' => 422,   // no está en la papelera
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    /**
     * Sólo forma y tipos. Las reglas de verdad —los catálogos, el rango de los
     * segundos, las fechas, la predeterminada sin fechas, el nombre repetido,
     * qué fichero le toca a cada tipo— las decide
     * `fn_ventana_validaciones`, que es la única que las sabe todas.
     */
    private const REGLAS = [
        'nombre'         => 'required|string|max:100',
        'tipo'           => 'nullable|string|max:10',
        'imagen'         => 'nullable|string|max:200',
        'video'          => 'nullable|string|max:200',
        'presentacion'   => 'nullable|string|max:10',
        'alcance'        => 'nullable|string|max:10',
        'enlace'         => 'nullable|string|max:250',
        'enlace_nueva'   => 'nullable|boolean',
        'repetir'        => 'nullable|boolean',
        'sonido'         => 'nullable|boolean',
        // Nullable a propósito: vacío = hasta que la cierren.
        'segundos'       => 'nullable|integer',
        'predeterminada' => 'nullable|boolean',
        // Nullable a propósito: la predeterminada no lleva fechas.
        'desde'          => 'nullable|date_format:Y-m-d',
        'hasta'          => 'nullable|date_format:Y-m-d',
        'activo'         => 'nullable|boolean',
    ];

    public function __construct()
    {
        $this->middleware('auth:api');
    }

    // ================================================================
    // LISTADOS
    // ================================================================

    public function allVentanas()
    {
        return $this->ejecutar(function () {
            $filas = array_map(
                fn ($f) => $this->conUrls((array) $f),
                DB::select('SELECT * FROM ecommerce.fn_ventana_listar()')
            );

            return $this->successResponse($filas, 'Ventanas emergentes de la tienda');
        });
    }

    /**
     * Lo que llenan los combos del formulario.
     *
     * LAS LISTAS SALEN DE LA BASE para que no se desincronicen de los CHECK;
     * LOS LÍMITES DE LOS FICHEROS SALEN DE AQUÍ porque es PHP quien los
     * comprueba. Si el peso máximo viviera también en el SQL habría dos sitios
     * que decir lo mismo, y el que miente es siempre el que no comprueba.
     */
    public function catalogos()
    {
        return $this->ejecutar(function () {
            $r = DB::selectOne('SELECT ecommerce.fn_ventana_catalogos() as result');
            $datos = json_decode($r->result, true);

            $datos['imagen'] = [
                'extensiones' => $this->extensionesImagen(),
                'mb'          => (int) round($this->pesoMaximoImagen() / 1048576),
            ];
            $datos['video'] = [
                'extensiones' => $this->extensionesVideo(),
                'mb'          => $this->pesoMaximoVideoMb(),
            ];

            return $this->successResponse($datos, 'Catálogos de las ventanas emergentes');
        });
    }

    public function papelera()
    {
        return $this->ejecutar(function () {
            $filas = array_map(
                fn ($f) => $this->conUrls((array) $f),
                DB::select('SELECT * FROM ecommerce.fn_ventana_papelera_listar()')
            );

            return $this->successResponse($filas, 'Papelera de las ventanas emergentes');
        });
    }

    /**
     * Los movimientos de UNA ventana.
     *
     * NO HAY SQL PROPIO PARA ESTO: la auditoría la escribe el disparador
     * `trg_ventanas_emergentes_audit` y se lee con el lector general de la
     * casa. Por eso la tabla tiene la clave llamada `id` y no `ven_id` como en
     * la oficina — `auditoria.fn_auditar_cambios()` graba `NEW.id` a pelo.
     */
    public function auditoria(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $id = (int) $request->query('id', 0);
            if ($id <= 0) {
                return $this->errorResponse('No se indicó de qué ventana ver los movimientos', 422);
            }

            $pagina  = max((int) $request->query('pagina', 1), 1);
            $tamanio = min(max((int) $request->query('tamanio', 20), 1), 100);

            $r = DB::selectOne(
                'SELECT auditoria.fn_auditoria_listar_paginado(?::TEXT, ?::TEXT, NULL, NULL, NULL, ?::INTEGER, ?::INTEGER) as result',
                ['ventanas_emergentes', (string) $id, $pagina, $tamanio]
            );

            return $this->successResponse(json_decode($r->result, true), 'Movimientos de la ventana');
        });
    }

    // ================================================================
    // FICHEROS
    // ================================================================

    /** Deja la imagen en el disco y devuelve su nombre: se aplica al guardar. */
    public function subirImagen(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('No llegó ninguna imagen', 422);
            }

            [$nombre, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            return $this->successResponse(
                ['nombre' => $nombre, 'url' => $this->urlImagenEcommerce($nombre)],
                'Imagen lista: se aplica al guardar'
            );
        });
    }

    /** Lo mismo con el vídeo. Pesa más y se comprueba distinto: VideosDelEcommerce. */
    public function subirVideo(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            if (!$request->hasFile('video')) {
                return $this->errorResponse('No llegó ningún vídeo', 422);
            }

            [$nombre, $error] = $this->guardarVideoEcommerce($request->file('video'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            return $this->successResponse(
                ['nombre' => $nombre, 'url' => $this->urlVideoEcommerce($nombre)],
                'Vídeo listo: se aplica al guardar'
            );
        });
    }

    // ================================================================
    // GUARDAR
    // ================================================================

    public function addVentana(Request $request)
    {
        return $this->guardar($request, null);
    }

    public function editVentana(Request $request, $id)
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
            foreach (['enlace_nueva', 'repetir', 'sonido', 'predeterminada', 'activo'] as $campo) {
                if (array_key_exists($campo, $d) && $d[$campo] !== null) {
                    $d[$campo] = filter_var($d[$campo], FILTER_VALIDATE_BOOLEAN);
                }
            }

            // Vacío = hasta que la cierren. Si se dejara '' la base vería un
            // texto y no un NULL, y el entero no validaría.
            if (array_key_exists('segundos', $d) && ($d['segundos'] === '' || $d['segundos'] === null)) {
                unset($d['segundos']);
            }

            $sql = $id === null
                ? 'SELECT ecommerce.fn_ventana_crear(?::JSONB, ' . self::CASTS_AUDIT . ') as id'
                : 'SELECT ecommerce.fn_ventana_modificar(?::BIGINT, ?::JSONB, ' . self::CASTS_AUDIT . ') as id';

            $params = $id === null
                ? array_merge([json_encode($d)], $this->contexto($request))
                : array_merge([$id, json_encode($d)], $this->contexto($request));

            $r = DB::selectOne($sql, $params);

            VentanaEmergentePublicoController::limpiar();
            sistemaLog('info', $id === null ? 'Ventana emergente creada' : 'Ventana emergente guardada',
                       ['nombre' => (string) ($d['nombre'] ?? ''), 'id' => $r->id]);

            return $this->successResponse(['id' => (int) $r->id],
                                          $id === null ? 'Ventana creada' : 'Ventana guardada');
        });
    }

    /**
     * Sin `activo` alterna; con él, lo deja como se diga. Es el interruptor de
     * la lista.
     *
     * APAGAR NO REVALIDA NADA (una ventana guardada antes de que existiera
     * alguna regla tiene que poder apagarse igual); ENCENDER sí comprueba lo
     * único que la haría inútil —sin fechas y sin ser el respaldo no saldría
     * nunca—, y entonces la base lo dice con un mensaje que se entiende.
     */
    public function activarVentana(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $activo = array_key_exists('activo', $d) && $d['activo'] !== null
                ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : null;

            $r = DB::selectOne(
                'SELECT ecommerce.fn_ventana_activar(?::BIGINT, ?::BOOLEAN, ' . self::CASTS_AUDIT . ') as activo',
                array_merge([(int) $id, $activo], $this->contexto($request))
            );

            VentanaEmergentePublicoController::limpiar();
            return $this->successResponse(['activo' => (bool) $r->activo],
                                          $r->activo ? 'Ventana encendida' : 'Ventana apagada');
        });
    }

    /**
     * La lista entera en el orden nuevo, no sólo la que se movió.
     *
     * AQUÍ EL ORDEN NO ES ESTÉTICA: es el orden en que el cliente va viendo las
     * ventanas, una detrás de otra.
     */
    public function ordenarVentanas(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $ids = $this->idsDe($request);
            if (!$ids) {
                return $this->errorResponse('No se indicó el orden', 422);
            }

            DB::selectOne(
                'SELECT ecommerce.fn_ventana_ordenar(?::BIGINT[], ' . self::CASTS_AUDIT . ')',
                array_merge(['{' . implode(',', $ids) . '}'], $this->contexto($request))
            );

            VentanaEmergentePublicoController::limpiar();
            return $this->successResponse(['ids' => $ids], 'Orden guardado');
        });
    }

    // ================================================================
    // PAPELERA
    // ================================================================

    public function deleteVentana(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            DB::selectOne(
                'SELECT ecommerce.fn_ventana_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ')',
                array_merge([(int) $id], $this->contexto($request))
            );

            VentanaEmergentePublicoController::limpiar();
            return $this->successResponse(['id' => (int) $id], 'Ventana enviada a la papelera');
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
                'SELECT ecommerce.fn_ventana_restaurar(?::BIGINT[], ' . self::CASTS_AUDIT . ') as cuantas',
                array_merge(['{' . implode(',', $ids) . '}'], $this->contexto($request))
            );

            VentanaEmergentePublicoController::limpiar();
            return $this->successResponse(['cuantas' => (int) $r->cuantas], 'Ventanas restauradas');
        });
    }

    /**
     * Vacía la papelera ENTERA; no lleva ids, igual que el resto de la casa. No
     * tiene vuelta atrás.
     *
     * Y AQUÍ SÍ SE BORRAN LOS FICHEROS, que es lo que esta papelera tiene de
     * distinto: la base devuelve los que quedaron sin dueño —los que ya no usa
     * ninguna fila viva— y PHP los quita del disco. Si un borrado falla no se
     * deshace nada: la fila ya no está, y un fichero de más en el disco es
     * mucho menos grave que una ventana que vuelve a aparecer.
     */
    public function vaciarPapelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $r = DB::selectOne(
                'SELECT ecommerce.fn_ventana_papelera_vaciar(' . self::CASTS_AUDIT . ') as result',
                $this->contexto($request)
            );

            $salida = json_decode($r->result, true) ?: [];

            foreach ((array) ($salida['imagenes'] ?? []) as $fichero) {
                $this->borrarImagenEcommerce($fichero);
            }
            foreach ((array) ($salida['videos'] ?? []) as $fichero) {
                $this->borrarVideoEcommerce($fichero);
            }

            return $this->successResponse([
                'cuantas'   => (int) ($salida['cuantas'] ?? 0),
                'ficheros'  => count((array) ($salida['imagenes'] ?? []))
                             + count((array) ($salida['videos'] ?? [])),
            ], 'Papelera vaciada');
        });
    }

    // ================================================================
    // INTERNOS
    // ================================================================

    /**
     * La dirección del fichero que le toque.
     *
     * Se añaden las dos claves siempre, con null en la que no toca: así la
     * pantalla puede escribir `fila.imagen_url` sin preguntar antes por el
     * tipo, y una ventana a la que se le cambió el tipo no arrastra la
     * dirección de lo que fue.
     */
    private function conUrls(array $fila): array
    {
        $fila['imagen_url'] = $this->urlImagenEcommerce($fila['imagen'] ?? null);
        $fila['video_url']  = $this->urlVideoEcommerce($fila['video'] ?? null);
        return $fila;
    }

    private function ejecutar(callable $accion)
    {
        try {
            return $accion();
        } catch (QueryException $e) {
            [$m, $c] = $this->traducirErrorPostgres($e);
            return $this->errorResponse($m, $c);
        } catch (Exception $e) {
            sistemaLog('error', 'Error en las ventanas emergentes de la tienda', ['message' => $e->getMessage()]);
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
     * Se llama `contexto` y no `auditoria` porque ya hay un método público con
     * ese nombre —el endpoint que lee los movimientos— y en PHP no pueden
     * convivir los dos.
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
