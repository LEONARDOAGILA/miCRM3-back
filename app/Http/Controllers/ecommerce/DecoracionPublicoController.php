<?php

namespace App\Http\Controllers\ecommerce;

use Exception;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use App\Http\Controllers\Controller;
use App\Http\Resources\ApiResponder;

/**
 * LA DECORACIÓN DE TEMPORADA que toca hoy. SIN TOKEN.
 *
 *   GET ecommerce/publico/decoraciones/hoy
 *
 * Devuelve `{ efecto, intensidad, segundos, alcance, clave }`, o `null` si hoy
 * no hay ninguna. La base decide cuál es (`fn_decoracion_hoy`); aquí no se
 * elige nada.
 *
 *   · `segundos` null = se queda todo el tiempo; con número, se va a los N.
 *   · `alcance`  'inicio' sólo en la portada, 'tienda' en cualquier página.
 *   · `clave`    identifica esta temporada (id + año). Hoy la tienda no la usa
 *                —la ✕ no se recuerda— pero es lo que haría falta si algún día
 *                se quiere recordar que el visitante la cerró.
 *
 * LA CLAVE DE LA CACHÉ LLEVA LA FECHA DE ECUADOR, y eso es lo que hace que no
 * haga falta una caché corta como la de las galerías: una decoración cambia de
 * DÍA, no de minuto, así que al pasar la medianoche la clave es otra y se
 * pregunta de nuevo sola. Dentro del mismo día, diez minutos no retrasan nada
 * porque el CRM tira la caché en cuanto alguien guarda.
 *
 * SI ALGO FALLA, LA TIENDA SIMPLEMENTE NO DECORA: se contesta 200 con `null` y
 * el error va al log. Una decoración es un adorno; que no salga no es motivo
 * para que la portada enseñe un error.
 */
class DecoracionPublicoController extends Controller
{
    use ApiResponder;

    private const CACHE_PREFIJO = 'ecommerce.decoraciones.hoy.';
    private const MINUTOS = 10;

    /** El CRM guardó un cambio: la tienda lo ve en la próxima petición. */
    public static function limpiar(): void
    {
        Cache::forget(self::clave());
    }

    public function hoy()
    {
        try {
            $data = Cache::remember(self::clave(), now()->addMinutes(self::MINUTOS), function () {
                $d = DB::selectOne('SELECT * FROM ecommerce.fn_decoracion_hoy()');

                // Cache::remember no guarda null: «hoy no hay» se guarda como false.
                return $d ? [
                    'efecto'     => $d->efecto,
                    'intensidad' => $d->intensidad,
                    'segundos'   => $d->segundos === null ? null : (int) $d->segundos,
                    'alcance'    => $d->alcance,
                    'clave'      => $d->clave,
                ] : false;
            });

            // no-cache: el navegador siempre pregunta, así un cambio del CRM se
            // ve al recargar y no cuando al navegador le parezca.
            return $this->successResponse($data ?: null, 'Decoración de hoy')
                        ->header('Cache-Control', 'no-cache');

        } catch (Exception $e) {
            Log::error('No se pudo cargar la decoración de la tienda', ['error' => $e->getMessage()]);
            return $this->successResponse(null, 'Decoración de hoy')
                        ->header('Cache-Control', 'no-store');
        }
    }

    /** Hoy EN ECUADOR, igual que fn_decoracion_hoy: si no, cambiaría de día a las 19:00. */
    private static function clave(): string
    {
        return self::CACHE_PREFIJO . now('America/Guayaquil')->toDateString();
    }
}
