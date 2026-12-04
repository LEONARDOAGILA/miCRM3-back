<?php

namespace App\Http\Controllers\Concerns;

use Illuminate\Http\UploadedFile;
use Illuminate\Support\Str;

/**
 * LOS VÍDEOS DE LA TIENDA.
 *
 * La hermana de `ImagenesDelEcommerce`, con las mismas tres reglas: van a
 * `storage/app/public`, en la base se guarda SÓLO el nombre del fichero, y el
 * nombre lo pone el servidor.
 *
 * ESTÁ APARTE Y NO DENTRO DE `ImagenesDelEcommerce` porque un vídeo no se
 * comprueba como una imagen y no pesa como una imagen: mezclarlos obligaría a
 * que diez controladores que sólo suben fotos cargaran con los límites de los
 * vídeos, y a que el nombre del trait dejara de decir la verdad.
 *
 * ----------------------------------------------------------------------------
 * CARPETA PROPIA (`video/ecommerce`, no `img/ecommerce`)
 * ----------------------------------------------------------------------------
 * Un mp4 en la carpeta de las imágenes se sirve igual —el enlace
 * `public/storage` entrega cualquier fichero— pero cualquiera que mire la
 * carpeta buscando una foto se encontraría vídeos de 20 MB, y una limpieza por
 * extensión acabaría borrándolos. `move()` crea la carpeta la primera vez.
 *
 * ----------------------------------------------------------------------------
 * QUÉ SE COMPRUEBA
 * ----------------------------------------------------------------------------
 * La extensión NO basta: el nombre y el tipo que manda el navegador los
 * escribe quien sube el fichero. De una imagen se puede preguntar a
 * `getimagesize`; de un vídeo no hay nada parecido en PHP sin extensiones, así
 * que se leen LAS PRIMERAS LETRAS DEL FICHERO ya guardado en el disco temporal,
 * que es lo único que no se puede falsear desde fuera:
 *
 *   · mp4  → la caja `ftyp` en el byte 4 (ISO/IEC 14496-12)
 *   · webm → la firma de Matroska, 1A 45 DF A3
 *
 * No es un análisis del vídeo —un mp4 roto pasaría—, pero sí descarta lo que
 * importa: que alguien suba un .php o un .exe con el nombre cambiado.
 */
trait VideosDelEcommerce
{
    /** Donde se guardan, relativo a `storage/app`. */
    protected function carpetaVideoEcommerce(): string
    {
        return 'public/video/ecommerce';
    }

    /** Lo que se acepta subir. Los dos que todo navegador sabe reproducir solo. */
    protected function extensionesVideo(): array
    {
        return ['mp4', 'webm'];
    }

    /**
     * 25 MB.
     *
     * Una ventana emergente de diez segundos bien exportada pesa 2 ó 3 MB; 25
     * deja sitio de sobra y sigue siendo algo que un celular con datos puede
     * descargar. Más que esto no es un anuncio, es una película.
     *
     * OJO: PHP tiene la última palabra. Si `upload_max_filesize` o
     * `post_max_size` del php.ini están por debajo, el fichero no llega
     * siquiera y lo que se ve es una petición vacía, no este mensaje.
     */
    protected function pesoMaximoVideo(): int
    {
        return 26214400;
    }

    /** El tope en MB, para poder decírselo a la pantalla. */
    protected function pesoMaximoVideoMb(): int
    {
        return (int) round($this->pesoMaximoVideo() / 1048576);
    }

    /** La dirección completa, o null si no hay fichero. */
    protected function urlVideoEcommerce(?string $nombre): ?string
    {
        $nombre = trim((string) $nombre);
        if ($nombre === '') {
            return null;
        }
        return rtrim(config('app.url'), '/') . '/storage/video/ecommerce/' . basename($nombre);
    }

    /**
     * Comprueba el vídeo y lo guarda. Devuelve el nombre del fichero, o un
     * mensaje de error si no vale.
     *
     * @return array{0: ?string, 1: ?string}  [nombre, error]
     */
    protected function guardarVideoEcommerce(UploadedFile $archivo): array
    {
        if (!$archivo->isValid()) {
            return [null, 'El vídeo llegó incompleto: vuelve a intentarlo'];
        }

        $extension = strtolower($archivo->getClientOriginalExtension());
        if (!in_array($extension, $this->extensionesVideo(), true)) {
            return [null, 'Sólo se aceptan vídeos mp4 o webm'];
        }

        if ($archivo->getSize() > $this->pesoMaximoVideo()) {
            return [null, 'El vídeo pesa ' . round($archivo->getSize() / 1048576, 1)
                          . ' MB y el máximo son ' . $this->pesoMaximoVideoMb()
                          . ' MB: expórtalo más ligero antes de subirlo'];
        }

        if (!$this->pareceUnVideo($archivo->getRealPath(), $extension)) {
            return [null, 'El fichero no es un vídeo ' . $extension];
        }

        $nombre = Str::random(40) . '.' . $extension;
        $archivo->move(storage_path('app/' . $this->carpetaVideoEcommerce()), $nombre);

        return [$nombre, null];
    }

    /**
     * Borra el fichero del disco.
     *
     * NO SE LLAMA AL QUITAR UNA FILA, sólo al vaciar la papelera: mientras la
     * fila se pueda restaurar, su vídeo tiene que seguir ahí. Y quien llame ya
     * ha comprobado que ninguna otra fila use ese fichero.
     */
    protected function borrarVideoEcommerce(?string $nombre): void
    {
        $nombre = basename(trim((string) $nombre));
        if ($nombre === '' || $nombre === '.' || $nombre === '..') {
            return;
        }

        $ruta = storage_path('app/' . $this->carpetaVideoEcommerce() . '/' . $nombre);
        if (is_file($ruta)) {
            @unlink($ruta);
        }
    }

    /** Las primeras letras del fichero de verdad, que es lo único que no se puede falsear. */
    private function pareceUnVideo(?string $ruta, string $extension): bool
    {
        if (!$ruta || !is_file($ruta)) {
            return false;
        }

        $f = @fopen($ruta, 'rb');
        if ($f === false) {
            return false;
        }
        $cabecera = (string) fread($f, 12);
        fclose($f);

        if (strlen($cabecera) < 12) {
            return false;
        }

        if ($extension === 'webm') {
            // Matroska: 1A 45 DF A3
            return substr($cabecera, 0, 4) === "\x1A\x45\xDF\xA3";
        }

        // mp4 (y mov, m4v…): la caja `ftyp` empieza en el byte 4
        return substr($cabecera, 4, 4) === 'ftyp';
    }
}
