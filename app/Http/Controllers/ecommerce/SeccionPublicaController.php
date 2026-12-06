<?php

namespace App\Http\Controllers\ecommerce;

use Exception;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use App\Http\Controllers\Controller;
use App\Http\Resources\ApiResponder;

/**
 * El ENCABEZADO Y EL PIE que pinta la tienda, en una sola llamada. SIN TOKEN.
 *
 *   GET ecommerce/publico/secciones
 *
 * Es lo PRIMERO que pide la tienda al abrir cualquier página: sin esto no hay
 * menú, ni buscador, ni pie. Por eso va en una sola petición y con caché.
 *
 * LA CACHÉ ES DE DIEZ MINUTOS y la limpia quien edita (ver el método
 * `limpiar`, que llaman EncabezadoController y PiePaginaController). Esto se
 * consulta en cada visita y cambia dos veces al mes: dejarlo sin caché sería
 * una consulta por visitante para devolver siempre lo mismo. Diez minutos es
 * el techo de lo que puede tardar en verse un cambio si la limpieza fallara.
 *
 * EL JSON LO ARMA LA BASE (`fn_secciones_publicas`), no este controlador: las
 * reglas de qué se enseña y qué no —un enlace con desplegables no lleva
 * dirección propia, uno sin hijos y sin dirección no se pinta— viven junto a
 * los datos y no repartidas entre SQL y PHP.
 */
class SeccionPublicaController extends Controller
{
    use ApiResponder;
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce;

    public const CACHE_CLAVE = 'ecommerce.secciones.publicas';
    private const MINUTOS = 10;

    /** La llaman las pantallas de administración después de cada cambio. */
    public static function limpiar(): void
    {
        Cache::forget(self::CACHE_CLAVE);
    }

    /**
     * Las direcciones de las imágenes de una lista de elementos del pie, y de
     * lo que cuelgue de ellos.
     *
     * SE LLAMA A SÍ MISMA porque los sub-enlaces llegan dentro de su padre, y
     * un sub-enlace puede ser cualquier cosa. Lo que viaja de la base es el
     * NOMBRE del fichero; `url` se añade aquí, como en el resto del ecommerce,
     * para que mover el CRM de máquina o de puerto no deje direcciones viejas
     * guardadas.
     */
    private function urlsDeItems(array &$items): void
    {
        foreach ($items as &$item) {
            if (!is_array($item)) {
                continue;
            }

            // Un elemento de tipo imagen
            if (array_key_exists('imagen', $item) && !is_array($item['imagen'])) {
                $item['imagen'] = $this->urlImagenEcommerce($item['imagen']);
            }

            // Los logos de una franja de iconos
            if (isset($item['items']) && is_array($item['items'])) {
                foreach ($item['items'] as &$icono) {
                    if (is_array($icono) && array_key_exists('imagen', $icono)) {
                        $icono['imagen'] = $this->urlImagenEcommerce($icono['imagen']);
                    }
                }
                unset($icono);
            }

            if (isset($item['hijos']) && is_array($item['hijos'])) {
                $this->urlsDeItems($item['hijos']);
            }
        }
        unset($item);
    }

    public function listar()
    {
        try {
            $data = Cache::remember(self::CACHE_CLAVE, now()->addMinutes(self::MINUTOS), function () {
                $fila = DB::selectOne('SELECT ecommerce.fn_secciones_publicas() as result');
                $datos = json_decode($fila->result, true) ?: [];

                // La base guarda el nombre del fichero de la imagen de cada
                // columna del pie; la dirección se arma aquí, como en el resto
                // del ecommerce. Se hace DENTRO de la caché para no rehacerlo
                // en cada petición.
                //
                // LAS DOS FRANJAS. Desde el 08/11/2026 el pie tiene columnas
                // arriba (`grupos`) y en la franja de abajo (`grupos_abajo`),
                // y las de abajo también pueden llevar imagen. Recorrer sólo
                // la primera las dejaba sin `url`: la tienda no pinta una
                // imagen sin dirección, así que la columna salía vacía.
                foreach ($datos as &$seccion) {
                    // El logo del encabezado, si lo subieron en el CRM. Sin él
                    // la tienda pinta el suyo, así que la clave viaja igual
                    // (null) y allá se decide
                    if (($seccion['clave'] ?? null) === 'header') {
                        $seccion['logo'] = $this->urlImagenEcommerce($seccion['logo'] ?? null);
                        // Y la imagen de fondo de la fila del logo. Sin ella
                        // la clave viaja igual (null) y la tienda pinta sólo
                        // el color, que es como ha ido siempre
                        $seccion['fondo_imagen'] =
                            $this->urlImagenEcommerce($seccion['fondo_imagen'] ?? null);
                    }

                    foreach (['grupos', 'grupos_abajo'] as $franja) {
                        // `$seccion[$franja] ?? []` dentro del foreach NO vale: el `??`
                        // devuelve una copia y la referencia escribiría en ella, no en
                        // los datos. Se mira antes y se recorre el array de verdad
                        if (!isset($seccion[$franja]) || !is_array($seccion[$franja])) {
                            continue;
                        }
                        foreach ($seccion[$franja] as &$grupo) {
                            if (is_array($grupo['imagen'] ?? null)) {
                                $grupo['imagen']['url'] = $this->urlImagenEcommerce($grupo['imagen']['archivo'] ?? null);
                                unset($grupo['imagen']['archivo']);
                            }
                            // Y LAS DE DENTRO DE LA COLUMNA. Desde el
                            // 29/11/2026 un elemento puede ser una imagen, y
                            // una franja de logos lleva una por icono: van
                            // ANIDADAS, porque un enlace puede tener
                            // sub-enlaces con sus propias cosas dentro.
                            if (isset($grupo['items']) && is_array($grupo['items'])) {
                                $this->urlsDeItems($grupo['items']);
                            }
                        }
                        unset($grupo);
                    }
                }
                unset($seccion);

                return $datos;
            });

            return $this->successResponse($data, 'Encabezado y pie de página')
                        ->header('Cache-Control', 'no-cache');

        } catch (Exception $e) {
            Log::error('No se pudo cargar el encabezado y el pie', ['error' => $e->getMessage()]);

            // La tienda tiene su propia maqueta de reserva para este caso, así
            // que un 500 aquí no la deja en blanco: le dice que use la suya.
            return $this->errorResponse('No se pudo cargar el encabezado y el pie', 500)
                        ->header('Cache-Control', 'no-store');
        }
    }
}
