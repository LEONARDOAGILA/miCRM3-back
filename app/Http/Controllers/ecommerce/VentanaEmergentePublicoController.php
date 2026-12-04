<?php

namespace App\Http\Controllers\ecommerce;

use Exception;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use App\Http\Controllers\Controller;
use App\Http\Controllers\Concerns\ImagenesDelEcommerce;
use App\Http\Controllers\Concerns\VideosDelEcommerce;
use App\Http\Resources\ApiResponder;

/**
 * LAS VENTANAS EMERGENTES que salen hoy. SIN TOKEN.
 *
 *   GET ecommerce/publico/ventanas-emergentes/hoy
 *
 * Devuelve una LISTA —puede estar vacía— con las ventanas que hay que enseñar
 * hoy, EN EL ORDEN en que se le enseñan al cliente. Cuáles son lo decide la
 * base (`fn_ventanas_de_hoy`): las que están en fecha, y si hoy no hay ninguna,
 * las marcadas como predeterminadas.
 *
 * ES UNA LISTA Y NO UNA FILA, y ahí está la diferencia con el CRM de la
 * oficina, donde sale una sola. Si el día de mañana se quisiera volver a «una»,
 * se cambia la base y esto no se toca.
 *
 * De cada una viaja:
 *   · `tipo`          'imagen' o 'video'
 *   · `imagen`/`video` la DIRECCIÓN ya armada (en la base sólo está el nombre)
 *   · `presentacion`  'modal' (ventana centrada) o 'completa' (toda la pantalla)
 *   · `alcance`       'inicio' sólo en la portada, 'tienda' en cualquier página
 *   · `enlace`        a dónde lleva al pulsarla, o null
 *   · `repetir`       sólo vídeo: al acabar vuelve a empezar
 *   · `sonido`        sólo vídeo: si TIENE sonido, para enseñar el botón del
 *                     altavoz. El vídeo empieza mudo igual —ningún navegador
 *                     deja que uno con sonido arranque solo— y lo enciende el
 *                     visitante de un clic
 *   · `segundos`      null = hasta que la cierren; con número, se va a los N
 *   · `clave`         identifica esta salida (id + día). Hoy la tienda no la
 *                     guarda —la ✕ no se recuerda entre recargas— pero es lo
 *                     que haría falta si algún día se quiere.
 *
 * LA CLAVE DE LA CACHÉ LLEVA LA FECHA DE ECUADOR, igual que las decoraciones:
 * una campaña cambia de DÍA, no de minuto, así que al pasar la medianoche la
 * clave es otra y se pregunta de nuevo sola. Dentro del mismo día, diez minutos
 * no retrasan nada porque el CRM tira la caché en cuanto alguien guarda.
 *
 * SI ALGO FALLA, LA TIENDA NO ENSEÑA NINGUNA: se contesta 200 con una lista
 * vacía y el error va al log. Un anuncio que no sale es mucho menos grave que
 * una portada que enseña un error.
 */
class VentanaEmergentePublicoController extends Controller
{
    use ApiResponder;
    use ImagenesDelEcommerce;
    use VideosDelEcommerce;

    private const CACHE_PREFIJO = 'ecommerce.ventanas.hoy.';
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
                return array_map(
                    fn ($v) => [
                        'id'           => (int) $v->id,
                        'nombre'       => $v->nombre,
                        'tipo'         => $v->tipo,
                        // La dirección, no el nombre: en la base sólo está el fichero
                        'imagen'       => $this->urlImagenEcommerce($v->imagen),
                        'video'        => $this->urlVideoEcommerce($v->video),
                        'presentacion' => $v->presentacion,
                        'alcance'      => $v->alcance,
                        'enlace'       => $v->enlace,
                        'enlace_nueva' => (bool) $v->enlace_nueva,
                        'repetir'      => (bool) $v->repetir,
                        // Sólo dice si se le enseña el botón del altavoz: el
                        // vídeo empieza MUDO siempre, porque ningún navegador
                        // deja que uno con sonido arranque solo. La base ya lo
                        // devuelve en false cuando la ventana es una imagen.
                        'sonido'       => (bool) $v->sonido,
                        'segundos'     => $v->segundos === null ? null : (int) $v->segundos,
                        'clave'        => $v->clave,
                    ],
                    DB::select('SELECT * FROM ecommerce.fn_ventanas_de_hoy()')
                );
            });

            // no-cache: el navegador siempre pregunta, así un cambio del CRM se
            // ve al recargar y no cuando al navegador le parezca.
            return $this->successResponse($data, 'Ventanas emergentes de hoy')
                        ->header('Cache-Control', 'no-cache');

        } catch (Exception $e) {
            Log::error('No se pudieron cargar las ventanas emergentes de la tienda',
                       ['error' => $e->getMessage()]);
            return $this->successResponse([], 'Ventanas emergentes de hoy')
                        ->header('Cache-Control', 'no-store');
        }
    }

    /** Hoy EN ECUADOR, igual que fn_ventanas_de_hoy: si no, cambiaría de día a las 19:00. */
    private static function clave(): string
    {
        return self::CACHE_PREFIJO . now('America/Guayaquil')->toDateString();
    }
}
