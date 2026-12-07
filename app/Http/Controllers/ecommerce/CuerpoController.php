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
 * LOS CUERPOS DE LA TIENDA (administración).
 *
 * Un cuerpo es una página hecha de secciones. UNO ES EL PRINCIPAL y es el que
 * sale al abrir la tienda; los demás son páginas que se llegan por su
 * dirección:
 *
 *     Inicio      principal              /
 *     Movilidad   categoría Movilidad    /movilidad
 *     Bajaj       marca Bajaj            /bajaj
 *     Navidad     suelto                 /navidad
 *
 * A QUÉ APUNTA UN CUERPO ES LO QUE HACE QUE LOS ENLACES SALGAN SOLOS: si un
 * cuerpo dice «yo soy la categoría Movilidad», el clic en Movilidad —en el
 * menú, en las destacadas, en el mosaico— lleva a /movilidad en vez de al
 * catálogo filtrado. La categoría o la marca sin cuerpo sigue yendo a /shop.
 *
 * LAS SECCIONES DE CADA CUERPO SE ADMINISTRAN EN InicioController, que trabaja
 * dentro de uno. Aquí se crean los cuerpos, se dice cuál es el principal y se
 * borran.
 *
 * UN CUERPO NUEVO NACE CON LAS SECCIONES DE FÁBRICA APAGADAS, copiadas del
 * principal y cada banner con su propia galería: así se enciende lo que haga
 * falta en vez de empezar con una página en blanco.
 *
 *   GET    ecommerce/cuerpo/allCuerpos
 *   POST   ecommerce/cuerpo/addCuerpo             { nombre, ruta, categoria_id?, marca_id?,
 *                                                   titulo?, descripcion?, catalogo?, activo? }
 *   POST   ecommerce/cuerpo/editCuerpo/{id}       lo mismo
 *   POST   ecommerce/cuerpo/clonarCuerpo/{id}     { nombre, ruta, secciones?: [ids] }
 *   POST   ecommerce/cuerpo/activarCuerpo/{id}    { activo? }; sin ella, alterna
 *   POST   ecommerce/cuerpo/principalCuerpo/{id}  lo pone de entrada de la tienda
 *   POST   ecommerce/cuerpo/fondoCuerpo/{id}/{cual}   multipart: imagen; cual = pc | movil
 *   DELETE ecommerce/cuerpo/fondoCuerpo/{id}/{cual}   lo quita
 *   DELETE ecommerce/cuerpo/deleteCuerpo/{id}     a la papelera, con sus secciones
 *   GET    ecommerce/cuerpo/papelera
 *   POST   ecommerce/cuerpo/restaurarCuerpo/{id}
 *   DELETE ecommerce/cuerpo/vaciarPapelera        borra de verdad lo que haya ahí
 *
 * SE LIMPIAN LAS DOS CACHÉS PÚBLICAS: la de las páginas (sus secciones) y la
 * del MENÚ DE CATEGORÍAS, que es donde viaja a dónde lleva cada categoría. Si
 * sólo se limpiara la primera, la página nueva existiría y el menú seguiría
 * mandando al catálogo de siempre hasta diez minutos después.
 */
class CuerpoController extends Controller
{
    use ApiResponder;
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce;

    /**
     * El peso máximo de un FONDO DE PÁGINA: 2 MB.
     *
     * Menos que los 4 MB del resto de las imágenes del ecommerce, y a
     * propósito: un fondo se descarga en CADA página que lo lleve y antes que
     * nada, porque es lo primero que se ve. Cuatro megas ahí son diez segundos
     * de pantalla en blanco en un celular con datos.
     *
     * LO QUE MENOS PESA ES WebP —un fondo de 1920 × 1080 baja de 4 MB a unos
     * 200 KB—, y es lo que dice la pantalla; pero no se obliga, porque lo
     * normal es tener la foto en jpg y no poder convertirla en ese momento.
     */
    private const PESO_FONDO = 2097152;

    /** Lo único que sube esta pantalla son fondos, así que vale para todo. */
    protected function pesoMaximoImagen(): int
    {
        return self::PESO_FONDO;
    }

    private const ERRORES_NEGOCIO = [
        'P0001' => 422,   // falta un dato obligatorio
        'P0013' => 404,   // no existe
        'P0015' => 422,   // valor inválido, o algo que no se puede hacer
        'P0019' => 422,   // no está en la papelera
    ];

    private const CASTS_AUDIT = '?::BIGINT, ?::VARCHAR, ?::VARCHAR, ?::INET, ?::TEXT, ?::UUID';

    /** Lo que se guarda de un cuerpo, en los dos sentidos. */
    private const REGLAS = [
        'nombre'       => 'required|string|max:100',
        // Minúsculas, números y guiones: es lo que va en la barra del
        // navegador. La base vuelve a mirarlo y además comprueba que no sea
        // una pantalla de la tienda (/shop, /cart…).
        'ruta'         => 'required|string|max:60',
        // A una o a la otra, nunca a las dos. Lo dice la base.
        'categoria_id' => 'nullable|integer',
        'marca_id'     => 'nullable|integer',
        'titulo'       => 'nullable|string|max:120',
        'descripcion'  => 'nullable|string|max:4000',
        'catalogo'     => 'nullable|boolean',
        'activo'       => 'nullable|boolean',
        // Si las secciones dejan ver la imagen de fondo. Las IMÁGENES no están
        // aquí: van por su propia puerta, o guardar la página las borraría.
        'fondo_transparente' => 'nullable|boolean',
        // CON QUÉ SECCIÓN DE PRODUCTOS NACE, al crearla. Sólo se mira al crear: en una
        // página que ya existe las secciones de productos se ponen y se quitan en su
        // editor. Si no existe, la página tampoco se crea: lo dice la base.
        'seccion_productos_id' => 'nullable|integer',
    ];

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
            sistemaLog('error', 'Error en los cuerpos de la tienda', ['message' => $e->getMessage()]);
            return $this->errorResponse($e->getMessage(), 500);
        }
    }

    /**
     * Contesta y tira las dos cachés públicas.
     *
     * La de las páginas porque sus secciones pueden haber cambiado de sitio, y
     * las de los dos menús del encabezado porque cada categoría y cada marca
     * llevan ahí a dónde van: a su página si tienen, y al catálogo filtrado si
     * no.
     */
    private function responder($result)
    {
        $r = json_decode($result->result, true);

        InicioPublicoController::limpiar();
        CategoriaWebPublicoController::limpiar();
        MarcaWebPublicoController::limpiar();

        return $this->successResponse($this->conUrlDelFondo($r['data'] ?? null),
                                      $r['message'] ?? 'Cuerpos de la tienda');
    }

    /**
     * Le pone a cada página la dirección de sus dos fondos.
     *
     * EN LA BASE VA SÓLO EL NOMBRE DEL FICHERO, así que la dirección se arma
     * aquí, en un sitio: mover el CRM de máquina es cambiar APP_URL y nada
     * más. Va junto al nombre y no en su lugar, porque lo que se vuelve a
     * guardar es el nombre.
     *
     * Entra una ficha o una lista de ellas: las dos cosas salen de
     * `fn_cuerpos_json`, y distinguirlas aquí evita tener dos funciones que un
     * día dejarían de decir lo mismo.
     */
    private function conUrlDelFondo($data)
    {
        if (!is_array($data)) {
            return $data;
        }

        // Una sola ficha
        if (array_key_exists('id', $data)) {
            $data['fondo_imagen_url'] = $this->urlImagenEcommerce($data['fondo_imagen'] ?? null);
            $data['fondo_imagen_movil_url'] = $this->urlImagenEcommerce($data['fondo_imagen_movil'] ?? null);
            return $data;
        }

        foreach ($data as &$c) {
            if (is_array($c)) {
                $c = $this->conUrlDelFondo($c);
            }
        }
        unset($c);

        return $data;
    }

    public function allCuerpos()
    {
        return $this->ejecutar(function () {
            $r = json_decode(DB::selectOne('SELECT ecommerce.fn_cuerpos_listar() as result')->result, true);
            return $this->successResponse($this->conUrlDelFondo($r['data']), $r['message']);
        });
    }

    /**
     * EL FONDO DE UNA PÁGINA: una imagen para PC y otra para celular.
     *
     * VA POR SU PROPIA PUERTA, no con `editCuerpo`: aquélla escribe la fila
     * entera, así que guardar el nombre de la página borraría el fondo que se
     * acaba de subir.
     *
     * `cual` es «pc» o «movil». La de celular es un REEMPLAZO de la de PC, no
     * una imagen suelta: sin la de PC, la base la rechaza.
     */
    public function fondoCuerpo(Request $request, $id, $cual)
    {
        return $this->ejecutar(function () use ($request, $id, $cual) {
            if (!$request->hasFile('imagen')) {
                return $this->errorResponse('Hace falta la imagen', 422);
            }

            [$nuevo, $error] = $this->guardarImagenEcommerce($request->file('imagen'));
            if ($error !== null) {
                return $this->errorResponse($error, 422);
            }

            try {
                $result = DB::selectOne(
                    'SELECT ecommerce.fn_cuerpos_fondo_imagen(?::BIGINT, ?::TEXT, ?::TEXT, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge([(int) $id, $cual, $nuevo], $this->auditoria($request))
                );
            } catch (QueryException $e) {
                // La fila no llegó a guardarse: el fichero recién subido se
                // quedaría en el disco sin que nada apunte a él
                $this->borrarImagenEcommerce($nuevo);
                throw $e;
            }

            return $this->responderFondo($result);
        });
    }

    /** Lo quita y borra el fichero. Quitar el de PC se lleva el de celular. */
    public function quitarFondoCuerpo(Request $request, $id, $cual)
    {
        return $this->ejecutar(function () use ($request, $id, $cual) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_fondo_imagen(?::BIGINT, ?::TEXT, ?::TEXT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $cual, null], $this->auditoria($request))
            );

            return $this->responderFondo($result);
        });
    }

    /**
     * Contesta y borra del disco los fondos que acaban de quedarse sin dueño.
     *
     * LA BASE DICE CUÁLES SON: ella sabe qué había antes y qué se llevó por
     * delante (quitar el de PC arrastra el de celular). Aquí sólo se tocan los
     * ficheros, que es lo que la base no puede hacer.
     *
     * UN FONDO SÍ ES DE SU PÁGINA, al revés que las imágenes de una galería:
     * se sube por esta puerta y por ninguna otra, y el nombre lo pone el
     * servidor al azar, así que nadie más puede estar apuntando a él.
     */
    private function responderFondo($result)
    {
        $r = json_decode($result->result, true);

        foreach (($r['data']['sueltas'] ?? []) as $fichero) {
            $this->borrarImagenEcommerce($fichero);
        }

        InicioPublicoController::limpiar();

        return $this->successResponse($this->conUrlDelFondo($r['data']['cuerpo'] ?? null),
                                      $r['message'] ?? 'Fondo de la página');
    }

    public function addCuerpo(Request $request)
    {
        return $this->guardar($request, null);
    }

    public function editCuerpo(Request $request, $id)
    {
        return $this->guardar($request, (int) $id);
    }

    /** Una sola puerta en la base: sin id, uno nuevo. */
    private function guardar(Request $request, ?int $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, self::REGLAS);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_guardar(?::BIGINT, ?::JSONB, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([$id, json_encode($d)], $this->auditoria($request))
            );

            sistemaLog('info', $id === null ? 'Cuerpo creado' : 'Cuerpo guardado',
                       ['nombre' => (string) ($d['nombre'] ?? ''), 'id' => $id]);
            return $this->responder($result);
        });
    }

    /**
     * CLONAR UNA PÁGINA ENTERA, CON LAS SECCIONES QUE SE ELIJAN.
     *
     * Armar «Navidad 2027» a partir de «Navidad 2026» era repetir a mano
     * quince secciones con sus colores, sus textos y sus imágenes.
     *
     * NOMBRE Y DIRECCIÓN LOS PONE QUIEN CLONA —son los dos únicos datos que no
     * se pueden repetir—; el resto sale del origen. En `secciones` van los ids
     * a copiar y en qué orden; sin esa lista, se copian todas.
     *
     * LOS FICHEROS SE COPIAN DE VERDAD, y ese es el único trabajo que no puede
     * hacer la base. Por eso son tres pasos y el orden importa:
     *
     *   1. la base dice qué ficheros hacen falta
     *   2. aquí se copian, cada uno con un nombre nuevo
     *   3. la base inserta la copia ya con los nombres nuevos
     *
     * Si el tercero falla no queda media página en la base, sólo las copias
     * recién hechas en el disco, y ésas se borran aquí mismo.
     */
    public function clonarCuerpo(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            $validator = Validator::make($d, self::REGLAS + [
                'secciones'   => 'sometimes|array',
                'secciones.*' => 'required|integer|min:1',
            ]);
            if ($validator->fails()) {
                return $this->errorResponse($validator->errors()->first(), 422);
            }

            $secciones = array_key_exists('secciones', $d) ? array_values($d['secciones']) : null;

            // 1. QUÉ FICHEROS HACEN FALTA. Va fuera de la transacción a
            //    propósito: sólo lee, y así la transacción dura lo que dura
            //    escribir, no lo que tarda el disco en copiar diez imágenes.
            $lista = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_clonar_ficheros(?::BIGINT, ?::JSONB) as result',
                [(int) $id, $secciones === null ? null : json_encode($secciones)]
            )->result, true);

            // 2. LAS COPIAS. Lo que no se pueda copiar se queda fuera del mapa
            //    y la copia apunta al fichero del original: mejor una imagen
            //    compartida que una página clonada a medias.
            $mapa = [];
            foreach (($lista['data']['ficheros'] ?? []) as $fichero) {
                $copia = $this->copiarImagenEcommerce($fichero);
                if ($copia !== null) {
                    $mapa[$fichero] = $copia;
                }
            }

            try {
                // 3. LA COPIA EN LA BASE, de una pieza: o entra la página con
                //    todas sus secciones, o no entra nada.
                $result = DB::transaction(fn() => DB::selectOne(
                    'SELECT ecommerce.fn_cuerpos_clonar(?::BIGINT, ?::JSONB, '
                    . self::CASTS_AUDIT . ') as result',
                    array_merge(
                        [(int) $id, json_encode($d + ['secciones' => $secciones, 'ficheros' => $mapa])],
                        $this->auditoria($request)
                    )
                ));
            } catch (Exception $e) {
                // Las copias que acaban de nacer no las apunta nadie
                foreach ($mapa as $copia) {
                    $this->borrarImagenEcommerce($copia);
                }
                throw $e;
            }

            sistemaLog('info', 'Cuerpo clonado',
                       ['origen' => (int) $id, 'nombre' => (string) ($d['nombre'] ?? ''),
                        'ficheros' => count($mapa)]);
            return $this->responder($result);
        });
    }

    public function activarCuerpo(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $d = $this->datosDe($request);

            // Sin `activo`, alterna. Es lo que hace el interruptor de la lista.
            $activo = array_key_exists('activo', $d) && $d['activo'] !== null
                ? filter_var($d['activo'], FILTER_VALIDATE_BOOLEAN) : null;

            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_activar(?::BIGINT, ?::BOOLEAN, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id, $activo], $this->auditoria($request))
            );
            return $this->responder($result);
        });
    }

    /** El que sale al abrir la tienda. El de antes deja de serlo. */
    public function principalCuerpo(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_principal(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->auditoria($request))
            );

            sistemaLog('info', 'Cuerpo principal cambiado', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    /** A la papelera, con sus secciones. El principal no se puede borrar. */
    public function deleteCuerpo(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_eliminar(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->auditoria($request))
            );

            sistemaLog('info', 'Cuerpo enviado a la papelera', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    public function papelera()
    {
        return $this->ejecutar(function () {
            $r = json_decode(DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_papelera_listar() as result')->result, true);
            return $this->successResponse($this->conUrlDelFondo($r['data']), $r['message']);
        });
    }

    public function restaurarCuerpo(Request $request, $id)
    {
        return $this->ejecutar(function () use ($request, $id) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_restaurar(?::BIGINT, '
                . self::CASTS_AUDIT . ') as result',
                array_merge([(int) $id], $this->auditoria($request))
            );

            sistemaLog('info', 'Cuerpo restaurado', ['id' => (int) $id]);
            return $this->responder($result);
        });
    }

    /**
     * Vacía la papelera ENTERA: borra de verdad los cuerpos que haya ahí con
     * sus secciones y las galerías de sus banners. No lleva ids, como el resto
     * de las papeleras de la casa: es un botón, no una selección.
     *
     * Y BORRA SUS FONDOS DEL DISCO. Un fondo sí es de su página —se subió ahí
     * y por ninguna otra puerta—, al revés que las imágenes de una galería,
     * que se eligen de la biblioteca compartida y pueden estar en otras diez
     * partes.
     */
    public function vaciarPapelera(Request $request)
    {
        return $this->ejecutar(function () use ($request) {
            $result = DB::selectOne(
                'SELECT ecommerce.fn_cuerpos_papelera_vaciar(' . self::CASTS_AUDIT . ') as result',
                $this->auditoria($request)
            );

            $r = json_decode($result->result, true);
            foreach (($r['data']['sueltas'] ?? []) as $fichero) {
                $this->borrarImagenEcommerce($fichero);
            }

            InicioPublicoController::limpiar();
            CategoriaWebPublicoController::limpiar();
            MarcaWebPublicoController::limpiar();

            sistemaLog('info', 'Papelera de cuerpos vaciada');
            return $this->successResponse($this->conUrlDelFondo($r['data']['papelera'] ?? null),
                                          $r['message'] ?? 'Papelera de cuerpos');
        });
    }
}
