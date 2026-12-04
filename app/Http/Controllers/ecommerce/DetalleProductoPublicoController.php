<?php

namespace App\Http\Controllers\ecommerce;

use Exception;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use App\Http\Controllers\Controller;
use App\Http\Resources\ApiResponder;

/**
 * EL DISEÑO DE LA FICHA que pinta la tienda. SIN TOKEN.
 *
 * NO TIENE RUTA PROPIA: viaja DENTRO de la ficha del producto
 * (`ecommerce/publico/productos/{id}`), en la clave `diseno`. Es lo mismo
 * para todos los productos, así que una llamada aparte por ficha sería una
 * petición de más para devolver siempre lo mismo; y una llamada aparte UNA
 * vez obligaría a la tienda a esperar dos respuestas antes de pintar nada.
 *
 * POR ESO ESTÁ CACHEADO AQUÍ: se arma una vez cada diez minutos y la ficha de
 * cada producto se lo lleva puesto. Lo limpia quien edita (`limpiar`, que
 * llama DetalleProductoController).
 *
 * LAS IMÁGENES SE RESUELVEN DENTRO DE LA CACHÉ: un logo de una cinta viaja en
 * la base como nombre de fichero, y la dirección se arma con APP_URL. Si se
 * armara fuera se recalcularía en cada ficha.
 */
class DetalleProductoPublicoController extends Controller
{
    use ApiResponder;
    use \App\Http\Controllers\Concerns\ImagenesDelEcommerce;

    public const CACHE_CLAVE = 'ecommerce.detalle.publico';
    private const MINUTOS = 10;

    /** La llama la pantalla de administración después de cada cambio. */
    public static function limpiar(): void
    {
        Cache::forget(self::CACHE_CLAVE);
    }

    /**
     * El diseño que toca hoy, listo para la tienda.
     *
     * DEVUELVE null SI ALGO FALLA, y no una excepción: el diseño es la pinta
     * de la ficha, no la ficha. Un producto sin diseño se pinta con los
     * colores de siempre; un producto que no carga por culpa de sus colores
     * sería mucho peor.
     */
    public function paraLaTienda(): ?array
    {
        try {
            return Cache::remember(self::CACHE_CLAVE, now()->addMinutes(self::MINUTOS), function () {
                $fila = DB::selectOne('SELECT ecommerce.fn_detalle_publico() as result');
                $datos = json_decode($fila->result ?? 'null', true);

                return is_array($datos) ? $this->conUrls($datos) : null;
            });
        } catch (Exception $e) {
            Log::error('No se pudo cargar el diseño de la ficha', ['error' => $e->getMessage()]);
            return null;
        }
    }

    /** Los logos de las cintas: del nombre del fichero a su dirección. */
    private function conUrls(array $datos): array
    {
        foreach ($datos['cintas'] ?? [] as $c => $cinta) {
            foreach ($cinta['filas'] ?? [] as $f => $fila) {
                foreach ($fila as $p => $pieza) {
                    if (($pieza['tipo'] ?? '') !== 'iconos') {
                        continue;
                    }
                    foreach ($pieza['iconos'] ?? [] as $i => $icono) {
                        if (!empty($icono['imagen'])) {
                            $datos['cintas'][$c]['filas'][$f][$p]['iconos'][$i]['imagen'] =
                                $this->urlImagenEcommerce($icono['imagen']);
                        }
                    }
                }
            }
        }

        return $datos;
    }
}
