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
 * EL PIE DE LA TIENDA
 * (ecommerce.pie + pie_columnas + pie_elementos + pie_iconos).
 *
 * HAY VARIOS PIES desde el 29/11/2026, igual que encabezados: cada uno con su
 * nombre y sus fechas, uno marcado como predeterminado, y la tienda pinta el
 * que toque hoy (ecommerce.fn_pie_vigente_id). El predeterminado no se apaga,
 * no se borra y no lleva fechas: es el de reserva.
 *
 * Y LA COLUMNA YA NO ES «UN TÍTULO Y UNA LISTA DE ENLACES». Lleva ELEMENTOS de
 * cuatro tipos —enlace (con sub-enlaces hasta tres niveles), párrafo, imagen y
 * franja de iconos—, cada uno con su pinta y, si hace falta, sus fechas. De ahí
 * el nombre de la tabla: `pie_enlaces` se renombró a `pie_elementos`.
 *
 * DOS FRANJAS: una columna lleva su `zona` («arriba» o «abajo»). Y debajo de
 * todo, la de los DERECHOS, cuyos enlaces son elementos sin columna.
 *
 * AQUÍ NO SE VALIDAN LAS REGLAS, sólo la forma. Los topes (seis columnas,
 * quince elementos, diez sub-enlaces, cinco enlaces en los derechos, doce
 * iconos), qué campos pide cada tipo y qué puede colgar de qué los comprueban
 * las funciones: así la regla vive en un solo sitio y no en dos que se separan.
 *
 * Como en el encabezado, casi todo devuelve EL PIE ENTERO: cualquier cambio
 * mueve órdenes de otras ramas, y la pantalla repinta de una vez.
 *
 *   GET    ecommerce/pie/pies                     la lista, con quién manda hoy
 *   GET    ecommerce/pie/getPie                   ?pie_id=; sin él, el predeterminado
 *   POST   ecommerce/pie/addPie                   { nombre, copiar_de? }
 *   POST   ecommerce/pie/savePie/{id}             { nombre, desde?, hasta?, activo? }
 *   POST   ecommerce/pie/activarPie/{id}          { activo? }  sin valor, alterna
 *   POST   ecommerce/pie/principalPie/{id}
 *   DELETE ecommerce/pie/deletePie/{id}           se lleva columnas y elementos
 *   POST   ecommerce/pie/editPie                  { pie_id?, config }  redes, derechos, colores, letra
 *
 *   POST   ecommerce/pie/addColumna               { pie_id?, titulo, zona?, ancho?, … }
 *   POST   ecommerce/pie/editColumna/{id}
 *   DELETE ecommerce/pie/deleteColumna/{id}       se lleva sus elementos
 *   POST   ecommerce/pie/imagenColumna/{id}       multipart: imagen
 *   DELETE ecommerce/pie/imagenColumna/{id}
 *
 *   POST   ecommerce/pie/addElemento              { columna_id | padre_id | pie_id, tipo, … }
 *   POST   ecommerce/pie/editElemento/{id}
 *   POST   ecommerce/pie/activarElemento/{id}     { activo? }
 *   POST   ecommerce/pie/moverElemento/{id}       { columna_id?, padre_id?, antes_de? }
 *   DELETE ecommerce/pie/deleteElemento/{id}      se lleva su rama
 *   POST   ecommerce/pie/imagenElemento/{id}      multipart: imagen
 *   DELETE ecommerce/pie/imagenElemento/{id}
 *
 *   POST   ecommerce/pie/addIcono                 { elemento_id, red | imagen, … }
 *   POST   ecommerce/pie/editIcono/{id}
 *   DELETE ecommerce/pie/deleteIcono/{id}
 *   POST   ecommerce/pie/imagenIcono/{id}         multipart: imagen
 *
 *   POST   ecommerce/pie/ordenarColumnas          { ids: [...] }
 *   POST   ecommerce/pie/ordenarElementos         { ids: [...] }
 *   POST   ecommerce/pie/ordenarIconos            { ids: [...] }
 *
 *   GET    ecommerce/pie/papelera                 ?pie_id=
 *   POST   ecommerce/pie/restaurar                { tipo: columna|elemento|icono, id }
 *   DELETE ecommerce/pie/vaciarPapelera           ?pie_id=; permiso «vaciar»
 *   GET    ecommerce/pie/auditoria                ?tabla=&id=&pagina=&tamanio=
 */
class PiePaginaController extends Controller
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

    /**
     * Las tablas del pie que se pueden auditar, y nada más.
     *
     * El nombre viaja desde la pantalla, y `fn_auditoria_listar_paginado` lo
     * usa tal cual: sin esta lista, cualquiera podría leer la auditoría de
     * cualquier tabla de la base pasando otro nombre.
     */
    private const TABLAS_AUDITABLES = ['pie', 'pie_columnas', 'pie_elementos', 'pie_iconos'];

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
     * Los seis datos del usuario que las funciones le pasan a
     * `ecommerce.fn_contexto_auditoria`. Sin esto la auditoría se escribe
     * igual, pero el usuario sale como «postgres».
     *
     * Se llama `contexto` y no `auditoria` porque `auditoria()` es una puerta
     * pública de esta misma clase.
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

    /** El id del pie que se está editando, si vino. */
    private function pieDe(Request $request): ?int
    {
        $d = $this->datosDe($request);
        $id = $d['pie_id'] ?? $request->query('pie_id');
        return ($id === null || $id === '') ? null : (int) $id;
    }

    private function responder($result, string $porDefecto = 'Pie de página')
    {
        $r = json_decode($result->result, true);

        // Misma razón que en el encabezado: la tienda lee de caché
        SeccionPublicaController::limpiar();

        return $this->successResponse($this->conUrlDeImagen($r['data'] ?? null),
                                      $r['message'] ?? $porDefecto);
    }

    /**
     * La dirección de cada imagen del pie.
     *
     * En la base va sólo el nombre del fichero; la pantalla necesita poder
     * enseñarla. Se arma aquí y no en la base porque mover el CRM de máquina
     * —o cambiarle el puerto— no puede dejar direcciones viejas guardadas.
     *
     * Hay imágenes en TRES sitios: la de la columna, la de un elemento de
     * tipo imagen y la de cada logo de una franja de iconos.
     */
    private function conUrlDeImagen($data)
    {
        if (!is_array($data)) {
            return $data;
        }

        if (isset($data['columnas']) && is_array($data['columnas'])) {
            foreach ($data['columnas'] as &$columna) {
                if (!is_array($columna)) {
                    continue;
                }
                if (isset($columna['imagen']) && is_array($columna['imagen'])) {
                    $columna['imagen']['url'] = $this->urlImagenEcommerce($columna['imagen']['archivo'] ?? null);
                }
                // El `isset` no es decoración: `urlsDeElementos` recibe la
                // lista POR REFERENCIA, y pasarle `$columna['elementos'] ??
                // null` sería pasarle una expresión, que PHP no deja.
                if (isset($columna['elementos'])) {
                    $this->urlsDeElementos($columna['elementos']);
                }
            }
            unset($columna);
        }

        if (isset($data['derechos'])) {
            $this->urlsDeElementos($data['derechos']);
        }

        return $data;
    }

    /** Las direcciones de una lista de elementos (y de sus iconos). */
    private function urlsDeElementos(&$elementos): void
    {
        if (!is_array($elementos)) {
            return;
        }

        foreach ($elementos as &$elemento) {
            if (!is_array($elemento)) {
                continue;
            }
            if (array_key_exists('imagen', $elemento)) {
                $elemento['imagen_url'] = $this->urlImagenEcommerce($elemento['imagen'] ?? null);
            }
            if (isset($elemento['iconos']) && is_array($elemento['iconos'])) {
                foreach ($elemento['iconos'] as &$icono) {
                    if (is_array($icono) && array_key_exists('imagen', $icono)) {
                        $icono['imagen_url'] = $this->urlImagenEcommerce($icono['imagen'] ?? null);
                    }
                }
                unset($icono);
            }
        }
        unset($elemento);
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
            sistemaLog('error', 'Error en el pie de página', ['message' => $e->getMessage()]);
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
    // LOS PIES
    // ================================================================

    /** La lista de la izquierda: nombre, fechas, estado y quién manda hoy. */
    public function pies()
    {
        return $this->ejecutar(function () {
            $r = json_decode(DB::selectOne('SELECT ecommerce.fn_pies_listar() as result')->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    /** Uno entero: su configuración, sus columnas con sus elementos y los derechos. */
    public function getPie(Request $request)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_pie_obtener(?::BIGINT) as result', [$this->pieDe($request)])));
    }

    /** Nace COPIANDO a otro: en blanco habría que escribirlo todo otra vez. */
    public function addPie(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $validator = Validator::make($this->datosDe($request), [
                'nombre'    => 'required|string|max:60',
                'copiar_de' => 'nullable|integer',
            ], [
                'nombre.required' => 'El nombre del pie es obligatorio',
                'nombre.max'      => 'El nombre no puede superar los 60 caracteres',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            $result = DB::selectOne(
                'SELECT ecommerce.fn_pies_crear(?::TEXT, ?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$d['nombre'], $d['copiar_de'] ?? null], $this->contexto($request))
            );

            sistemaLog('info', 'Pie de la tienda creado', ['nombre' => $d['nombre']]);
            return $this->responder($result);
        });
    }

    /** Sus datos: nombre y fechas de campaña. */
    public function savePie(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'nombre' => 'required|string|max:60',
                // Las fechas llegan como las escribe la pantalla
                // («2026-12-01T00:00»); de validarlas se encarga la base
                'desde'  => 'nullable|string|max:40',
                'hasta'  => 'nullable|string|max:40',
                'activo' => 'nullable|boolean',
            ], [
                'nombre.required' => 'El nombre del pie es obligatorio',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            return $this->guardarConDatos($request, 'fn_pies_guardar', (int) $id, [
                'nombre' => $d['nombre'],
                'desde'  => $d['desde'] ?? null,
                'hasta'  => $d['hasta'] ?? null,
                'activo' => array_key_exists('activo', $d)
                    ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : true,
            ]);
        });
    }

    /** Sin `activo`, alterna: es lo que hace el interruptor de la lista. */
    public function activarPie(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);
            $activo = array_key_exists('activo', $d)
                ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : null;

            return $this->responder(DB::selectOne(
                'SELECT ecommerce.fn_pies_activar(?::BIGINT, ?::BOOLEAN, ' . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $activo], $this->contexto($request))));
        });
    }

    public function principalPie(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_pies_principal(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    /**
     * Borrar un pie NO TIENE PAPELERA, así que el permiso se comprueba aquí:
     * esconder el botón no impide la llamada.
     */
    public function deletePie(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            if ($no = $this->exigirPermiso('editPie', 'eliminar',
                        'No tiene permiso para borrar un pie')) {
                return $no;
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_pies_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->contexto($request)));

            sistemaLog('info', 'Pie de la tienda borrado', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    // ================================================================
    // LA CONFIGURACIÓN: REDES, DERECHOS, COLORES Y LETRA
    // ================================================================

    public function editPie(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $d = $this->datosDe($request);
            if (!isset($d['config']) || !is_array($d['config'])) {
                return $this->errorResponse('Falta la configuración del pie', 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_pie_modificar(?::BIGINT, ?::JSONB, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$this->pieDe($request), json_encode($d['config'])], $this->contexto($request))
            );

            sistemaLog('info', 'Pie de la tienda modificado');
            return $this->responder($result);
        });
    }

    // ================================================================
    // COLUMNAS
    // ================================================================

    public function addColumna(Request $request)       { return $this->guardarColumna($request, null); }
    public function editColumna(Request $request, $id) { return $this->guardarColumna($request, (int) $id); }

    private function guardarColumna(Request $request, ?int $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'pie_id' => 'nullable|integer',
                'titulo' => 'required|string|max:60',
                'activo' => 'nullable|boolean',
                // El FICHERO no está aquí: va por imagenColumna(), porque esta
                // puerta escribe todos sus campos y renombrar la columna lo
                // borraría.
                'imagen_alt'           => 'nullable|string|max:120',
                'imagen_enlace'        => 'nullable|string|max:250',
                'imagen_nueva_pestana' => 'nullable|boolean',
                'zona'  => 'nullable|string|in:arriba,abajo',
                'ancho' => 'nullable|string|in:angosta,normal,ancha',
            ], [
                'titulo.required' => 'El título de la columna es obligatorio',
                'titulo.max'      => 'El título no puede superar los 60 caracteres',
                'zona.in'         => 'La columna sólo puede ir arriba o abajo',
                'ancho.in'        => 'El ancho sólo puede ser angosta, normal o ancha',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            return $this->guardarConDatos($request, 'fn_pie_columnas_guardar', $id, [
                // Al modificar no se manda: una columna no cambia de pie
                'pie_id' => $id === null ? ($d['pie_id'] ?? null) : null,
                'titulo' => $d['titulo'],
                'activo' => array_key_exists('activo', $d)
                    ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : true,
                'imagen_alt'           => $d['imagen_alt'] ?? null,
                'imagen_enlace'        => $d['imagen_enlace'] ?? null,
                'imagen_nueva_pestana' => array_key_exists('imagen_nueva_pestana', $d)
                    ? filter_var($d['imagen_nueva_pestana'], FILTER_VALIDATE_BOOLEAN) : null,
                'zona'  => $d['zona'] ?? null,
                'ancho' => $d['ancho'] ?? null,
            ]);
        });
    }

    public function deleteColumna(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_pie_columnas_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    // ================================================================
    // ELEMENTOS
    // ================================================================

    public function addElemento(Request $request)       { return $this->guardarElemento($request, null); }
    public function editElemento(Request $request, $id) { return $this->guardarElemento($request, (int) $id); }

    /**
     * Un elemento de cualquiera de los cuatro tipos.
     *
     * AQUÍ SÓLO SE MIRA LA FORMA (que un número sea un número y que un texto
     * no sea un libro). Qué campos necesita cada tipo, de qué puede colgar y
     * cuántos caben lo dice `fn_pie_elementos_guardar`, que es la que tiene
     * delante la fila de verdad.
     */
    private function guardarElemento(Request $request, ?int $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                // Dónde va. Al modificar no se manda ninguno: mover algo es
                // arrastrarlo (moverElemento), no editarlo.
                'columna_id' => 'nullable|integer',
                'padre_id'   => 'nullable|integer',
                'pie_id'     => 'nullable|integer',
                'tipo'       => 'nullable|string|in:enlace,parrafo,imagen,iconos',
                // Un párrafo llega a 500; de los topes de cada tipo se encarga
                // la función
                'texto'         => 'nullable|string|max:500',
                'enlace'        => 'nullable|string|max:250',
                'icono'         => 'nullable|string|max:40',
                'nueva_pestana' => 'nullable|boolean',
                'activo'        => 'nullable|boolean',
                'desde'         => 'nullable|string|max:40',
                'hasta'         => 'nullable|string|max:40',
                // Cómo se pinta
                'negrita'     => 'nullable|boolean',
                'cursiva'     => 'nullable|boolean',
                'mayusculas'  => 'nullable|boolean',
                'tamano'      => 'nullable|integer',
                'color'       => 'nullable|string|max:7',
                'color_icono' => 'nullable|string|max:7',
                // El elemento imagen (el fichero va por imagenElemento())
                'imagen_alt' => 'nullable|string|max:150',
                'ancho'      => 'nullable|integer',
                // La franja de iconos
                'iconos_tipo'       => 'nullable|string|in:redes,logos',
                'forma'             => 'nullable|string|in:circulo,cuadrado,sin_fondo',
                'alto'              => 'nullable|integer',
                'color_fondo_icono' => 'nullable|string|max:7',
                'color_contorno'    => 'nullable|string|max:7',
            ], [
                'tipo.in'        => 'Ese tipo de elemento no existe',
                'iconos_tipo.in' => 'La franja sólo puede ser de redes o de logos',
                'forma.in'       => 'La forma sólo puede ser círculo, cuadrado o sin fondo',
                'texto.max'      => 'El texto no puede superar los 500 caracteres',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            // Los booleanos: «false» en texto es true a secas
            foreach (['nueva_pestana', 'activo', 'negrita', 'cursiva', 'mayusculas'] as $campo) {
                if (array_key_exists($campo, $d)) {
                    $d[$campo] = filter_var($d[$campo], FILTER_VALIDATE_BOOLEAN);
                }
            }
            // Un número vacío es NULO, no cero: «el que la tienda le dé»
            foreach (['tamano', 'ancho', 'alto'] as $campo) {
                if (array_key_exists($campo, $d) && ($d[$campo] === '' || $d[$campo] === null)) {
                    unset($d[$campo]);
                }
            }
            if ($id !== null) {
                unset($d['columna_id'], $d['padre_id'], $d['pie_id'], $d['tipo']);
            }

            return $this->guardarConDatos($request, 'fn_pie_elementos_guardar', $id, $d);
        });
    }

    /** Sin `activo`, alterna: es el ojo de la tarjeta. */
    public function activarElemento(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);
            $activo = array_key_exists('activo', $d)
                ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : null;

            return $this->responder(DB::selectOne(
                'SELECT ecommerce.fn_pie_elementos_activar(?::BIGINT, ?::BOOLEAN, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $activo], $this->contexto($request))));
        });
    }

    /**
     * Arrastrar: a otra columna, dentro de otro enlace, o sólo a otro sitio
     * entre sus hermanos.
     *
     * `columna_id` y `padre_id` en nulo a la vez = a la franja de los
     * derechos. `antes_de` es el hermano delante del cual cae; sin él, al final.
     */
    public function moverElemento(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'columna_id' => 'nullable|integer',
                'padre_id'   => 'nullable|integer',
                'antes_de'   => 'nullable|integer',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            return $this->responder(DB::selectOne(
                'SELECT ecommerce.fn_pie_elementos_mover(?::BIGINT, ?::BIGINT, ?::BIGINT, ?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([
                    (int) $id,
                    $d['columna_id'] ?? null,
                    $d['padre_id'] ?? null,
                    $d['antes_de'] ?? null,
                ], $this->contexto($request))));
        });
    }

    public function deleteElemento(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_pie_elementos_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    // ================================================================
    // LOS ICONOS DE UNA FRANJA
    // ================================================================

    public function addIcono(Request $request)       { return $this->guardarIcono($request, null); }
    public function editIcono(Request $request, $id) { return $this->guardarIcono($request, (int) $id); }

    private function guardarIcono(Request $request, ?int $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $validator = Validator::make($this->datosDe($request), [
                'elemento_id'   => ($id === null ? 'required' : 'nullable') . '|integer',
                // De redes: el nombre del dibujo. De logos: el fichero, que
                // sube imagenIcono()
                'red'           => 'nullable|string|max:30',
                'imagen_alt'    => 'nullable|string|max:150',
                'enlace'        => 'nullable|string|max:250',
                'nueva_pestana' => 'nullable|boolean',
                'activo'        => 'nullable|boolean',
            ], [
                'elemento_id.required' => 'Falta decir en qué franja va',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }
            $d = $validator->validated();

            foreach (['nueva_pestana', 'activo'] as $campo) {
                if (array_key_exists($campo, $d)) {
                    $d[$campo] = filter_var($d[$campo], FILTER_VALIDATE_BOOLEAN);
                }
            }

            return $this->guardarConDatos($request, 'fn_pie_iconos_guardar', $id, $d);
        });
    }

    public function deleteIcono(Request $request, $id)
    {
        return $this->ejecutar(fn () => $this->responder(DB::selectOne(
            'SELECT ecommerce.fn_pie_iconos_eliminar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
            array_merge([(int) $id], $this->contexto($request)))));
    }

    // ================================================================
    // LOS FICHEROS DE IMAGEN
    // ================================================================
    //
    // VAN POR SU PROPIA PUERTA: las puertas de guardar escriben todos los
    // campos de la fila, así que meter aquí el fichero haría que renombrarla
    // lo borrara.

    public function imagenColumna(Request $request, $id)
    {
        return $this->subirImagen($request, 'fn_pie_columna_imagen', (int) $id, 'pie_columnas', 'imagen');
    }

    public function quitarImagenColumna(Request $request, $id)
    {
        return $this->quitarImagen($request, 'fn_pie_columna_imagen', (int) $id, 'pie_columnas', 'imagen');
    }

    public function imagenElemento(Request $request, $id)
    {
        return $this->subirImagen($request, 'fn_pie_elemento_imagen', (int) $id, 'pie_elementos', 'imagen');
    }

    public function quitarImagenElemento(Request $request, $id)
    {
        return $this->quitarImagen($request, 'fn_pie_elemento_imagen', (int) $id, 'pie_elementos', 'imagen');
    }

    /**
     * El logo de un icono de la franja.
     *
     * No tiene función propia: `fn_pie_iconos_guardar` acepta la clave
     * `imagen`, y aquí sólo hace falta subir el fichero y decirle el nombre.
     */
    public function imagenIcono(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la imagen', 422);
            }

            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            $anterior = DB::selectOne(
                'SELECT imagen FROM ecommerce.pie_iconos WHERE id = ?', [(int) $id])->imagen ?? null;

            try {
                $result = DB::selectOne(
                    'SELECT ecommerce.fn_pie_iconos_guardar(?::BIGINT, ?::JSONB, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge([(int) $id, json_encode(['imagen' => $nuevo])], $this->contexto($request))
                );
            } catch (QueryException $e) {
                // La fila no llegó a guardarse: el fichero recién subido se
                // quedaría en el disco sin que nada apunte a él
                $this->borrarImagenEcommerce($nuevo);
                throw $e;
            }

            $this->borrarSiNadieLaUsa($anterior, $nuevo, 'pie_iconos', 'imagen');
            return $this->responder($result);
        });
    }

    private function subirImagen(Request $request, string $funcion, int $id, string $tabla, string $campo)
    {
        return $this->ejecutar(function () use ($request, $funcion, $id, $tabla, $campo) {
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la imagen', 422);
            }

            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            try {
                $result = DB::selectOne(
                    "SELECT ecommerce.$funcion(?::BIGINT, ?::VARCHAR, " . self::CASTS_AUDIT . ') as result',
                    array_merge([$id, $nuevo], $this->contexto($request))
                );
            } catch (QueryException $e) {
                $this->borrarImagenEcommerce($nuevo);
                throw $e;
            }

            return $this->responderImagen($result, $nuevo, $tabla, $campo);
        });
    }

    private function quitarImagen(Request $request, string $funcion, int $id, string $tabla, string $campo)
    {
        return $this->ejecutar(function () use ($request, $funcion, $id, $tabla, $campo) {
            $result = DB::selectOne(
                "SELECT ecommerce.$funcion(?::BIGINT, ?::VARCHAR, " . self::CASTS_AUDIT . ') as result',
                array_merge([$id, null], $this->contexto($request))
            );

            return $this->responderImagen($result, null, $tabla, $campo);
        });
    }

    /** Contesta y borra del disco la imagen que acaba de dejar de usarse. */
    private function responderImagen($result, ?string $nuevo, string $tabla, string $campo)
    {
        $r = json_decode($result->result, true);
        $this->borrarSiNadieLaUsa($r['data']['anterior'] ?? null, $nuevo, $tabla, $campo);

        SeccionPublicaController::limpiar();

        return $this->successResponse($this->conUrlDeImagen($r['data'] ?? null),
                                      $r['message'] ?? 'Pie de página');
    }

    /**
     * Borra el fichero que ya no usa nadie.
     *
     * SE MIRA EN LAS TRES TABLAS, no sólo en la suya: la misma imagen de la
     * biblioteca puede estar elegida en una columna y en un logo a la vez, y
     * borrarla por quitarla de uno dejaría al otro sin dibujo. El nombre lo
     * pone el servidor al azar, así que no puede coincidir por casualidad.
     */
    private function borrarSiNadieLaUsa(?string $anterior, ?string $nuevo, string $tabla, string $campo): void
    {
        if (!$anterior || $anterior === $nuevo) {
            return;
        }

        $enUso = DB::selectOne(
            'SELECT (SELECT count(*) FROM ecommerce.pie_columnas  WHERE imagen = ?)
                  + (SELECT count(*) FROM ecommerce.pie_elementos WHERE imagen = ?)
                  + (SELECT count(*) FROM ecommerce.pie_iconos    WHERE imagen = ?) as n',
            [$anterior, $anterior, $anterior]
        );

        if ((int) ($enUso->n ?? 0) === 0) {
            $this->borrarImagenEcommerce($anterior);
        }
    }

    // ================================================================
    // ORDEN
    // ================================================================

    public function ordenarColumnas(Request $request)  { return $this->ordenar($request, 'columnas'); }
    public function ordenarElementos(Request $request) { return $this->ordenar($request, 'elementos'); }
    public function ordenarIconos(Request $request)    { return $this->ordenar($request, 'iconos'); }

    private function ordenar(Request $request, string $que)
    {
        return $this->ejecutar(function () use ($request, $que) {
            $ids = $this->datosDe($request)['ids'] ?? null;
            if (!is_array($ids) || !$ids) {
                return $this->errorResponse('No se indicó el orden nuevo', 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_pie_ordenar(?::TEXT, ?::JSONB, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$que, json_encode(array_values(array_map('intval', $ids)))],
                            $this->contexto($request))
            );
            return $this->responder($result);
        });
    }

    // ================================================================
    // PAPELERA
    // ================================================================

    /**
     * Un solo cesto por pie: columnas, elementos e iconos. Borrar una columna
     * se lleva los suyos, y hay que verlos juntos para entender qué falta.
     */
    public function papelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_pie_papelera_listar(?::BIGINT) as result',
                [$this->pieDe($request)])->result, true);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    /** { tipo: 'columna'|'elemento'|'icono', id } */
    public function restaurar(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $d = $this->datosDe($request);
            $tipo = $d['tipo'] ?? null;
            $id   = $d['id'] ?? null;

            if (!in_array($tipo, ['columna', 'elemento', 'icono'], true) || !$id) {
                return $this->errorResponse('No se indicó qué restaurar', 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_pie_restaurar(?::TEXT, ?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$tipo, (int) $id], $this->contexto($request))
            );
            return $this->responder($result);
        });
    }

    /**
     * Vaciar no tiene vuelta atrás, así que el permiso se comprueba AQUÍ:
     * esconder el botón no impide la llamada.
     */
    public function vaciarPapelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            if ($no = $this->exigirPermiso('editPie', 'vaciar',
                        'No tiene permiso para vaciar la papelera del pie')) {
                return $no;
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_pie_papelera_vaciar(?::BIGINT, ' . self::CASTS_AUDIT . ') as result',
                array_merge([$this->pieDe($request)], $this->contexto($request))
            );
            $r = json_decode($result->result, true);

            sistemaLog('info', 'Papelera del pie vaciada', $r['data'] ?? []);
            return $this->successResponse($r['data'], $r['message']);
        });
    }

    // ================================================================
    // AUDITORÍA
    // ================================================================

    /**
     * Quién tocó qué, con el lector general
     * (`auditoria.fn_auditoria_listar_paginado`).
     *
     * `tabla` viaja desde la pantalla porque el pie son cuatro tablas, pero
     * sólo se admiten ÉSAS: el nombre se usa tal cual en la consulta.
     */
    public function auditoria(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $tabla = $request->query('tabla', 'pie');
            if (!in_array($tabla, self::TABLAS_AUDITABLES, true)) {
                return $this->errorResponse('Esa tabla no es del pie de página', 422);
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
