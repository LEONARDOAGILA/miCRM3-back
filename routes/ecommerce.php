<?php

use Illuminate\Support\Facades\Route;
use App\Http\Controllers\ecommerce\ArchivoPublicoController;
use App\Http\Controllers\ecommerce\AuthTiendaController;
use App\Http\Controllers\ecommerce\CarritoPublicoController;
use App\Http\Controllers\ecommerce\CategoriaWebController;
use App\Http\Controllers\ecommerce\CategoriaWebPublicoController;
use App\Http\Controllers\ecommerce\MarcaWebPublicoController;
use App\Http\Controllers\ecommerce\CuerpoController;
use App\Http\Controllers\ecommerce\DecoracionController;
use App\Http\Controllers\ecommerce\DecoracionPublicoController;
use App\Http\Controllers\ecommerce\DetalleProductoController;
use App\Http\Controllers\ecommerce\EncabezadoController;
use App\Http\Controllers\ecommerce\GaleriaController;
use App\Http\Controllers\ecommerce\GaleriaPublicoController;
use App\Http\Controllers\ecommerce\ImagenController;
use App\Http\Controllers\ecommerce\InicioController;
use App\Http\Controllers\ecommerce\InicioPublicoController;
use App\Http\Controllers\ecommerce\MarcaWebController;
use App\Http\Controllers\ecommerce\PaginaInformativaController;
use App\Http\Controllers\ecommerce\PaginaInformativaPublicoController;
use App\Http\Controllers\ecommerce\PiePaginaController;
use App\Http\Controllers\ecommerce\Producto360Controller;
use App\Http\Controllers\ecommerce\ProductoPublicoController;
use App\Http\Controllers\ecommerce\GrupoProductosController;
use App\Http\Controllers\ecommerce\ResumenController;
use App\Http\Controllers\ecommerce\SeccionController;
use App\Http\Controllers\ecommerce\SeccionElementoController;
use App\Http\Controllers\ecommerce\SeccionPublicaController;
use App\Http\Controllers\ecommerce\VentanaEmergenteController;
use App\Http\Controllers\ecommerce\VentanaEmergentePublicoController;

// ============================================================================
// MÓDULO ECOMMERCE. Prefijo global: /ecommerce (RouteServiceProvider).
//
// Aquí hay DOS PÚBLICOS distintos, y por eso dos bloques:
//
//   · /ecommerce/publico/…  lo pide LA TIENDA, sin token. Es un visitante
//     cualquiera con su navegador; no hay sesión que pedirle.
//   · el resto lo pide el CRM, con jwt.auth y usuario.activo como todos los
//     demás módulos.
//
// Lo público va PRIMERO y FUERA de los grupos. Si cayera dentro del grupo con
// jwt.auth, un <img src> de la tienda recibiría un 302 al login en vez de la
// imagen, y lo que se vería es el icono de imagen rota.
//
// Este módulo se traslada por pantallas desde el CRM viejo (crm-back,
// app/Http/Controllers/paginaWeb). De las quince, aquí están las páginas
// informativas; las demás se van añadiendo a este mismo fichero.
// ============================================================================

// ----------------------------------------------------------------------------
// LO QUE LEE LA TIENDA (sin token)
// ----------------------------------------------------------------------------
Route::group(['prefix' => 'publico'], function () {

    // Los ficheros. Van antes que nada porque `documentos/{nombre}` y
    // `documentos` son rutas distintas y conviene verlas juntas.
    Route::get('imagenes/{nombre}',   [ArchivoPublicoController::class, 'imagen'])
         ->where('nombre', '[A-Za-z0-9][A-Za-z0-9._-]*');
    Route::get('documentos/{nombre}', [ArchivoPublicoController::class, 'documento'])
         ->where('nombre', '[A-Za-z0-9][A-Za-z0-9._-]*\.pdf');

    // El encabezado y el pie, en una sola llamada: es lo primero que pide la
    // tienda al abrir cualquier página.
    Route::get('secciones',        [SeccionPublicaController::class, 'listar']);

    // El árbol de categorías: el desplegable del encabezado y los filtros de
    // /shop. Va anidado, no plano.
    Route::get('categorias-menu',  [CategoriaWebPublicoController::class, 'menu']);

    // Y el de al lado: las marcas visibles, en su orden, con su enlace ya
    // decidido. Plano, porque una marca no tiene marcas dentro.
    Route::get('marcas-menu',      [MarcaWebPublicoController::class, 'menu']);

    // La portada: la lista de secciones en su orden. Crece sola segun se
    // migran sus fuentes; la tienda ignora las claves que no conoce.
    Route::get('inicio',           [InicioPublicoController::class, 'inicio']);

    // Y cualquier otra página de secciones, por su dirección: /movilidad,
    // /bajaj. La que no existe, está apagada o está en la papelera da 404.
    Route::get('cuerpo/{ruta}',    [InicioPublicoController::class, 'cuerpo'])
         ->where('ruta', '[a-z0-9][a-z0-9-]*');

    // Los bloques de imágenes: el banner del inicio, las tarjetas, los logos
    // de «dónde pagar» del pie. La clave es el sitio del diseño.
    Route::get('galerias/{clave}', [GaleriaPublicoController::class, 'listar'])
         ->where('clave', '[a-z0-9_]+');

    // EL CATÁLOGO: lo que pintan /shop, las páginas de marca y el micro-sitio
    // de motos. Una página de fichas más las opciones del panel de filtros,
    // con cuántos productos habría con cada una.
    Route::get('productos',        [ProductoPublicoController::class, 'listar']);

    // Y la ficha de uno (/product/:slug). Lo que no se puede ver da 404.
    Route::get('productos/{id}',   [ProductoPublicoController::class, 'ficha'])->whereNumber('id');

    // Y el desplegable del encabezado, mientras se escribe: la MISMA búsqueda,
    // con unas pocas fichas y sus sugerencias.
    Route::get('buscador',         [ProductoPublicoController::class, 'buscador']);

    // EL CARRITO. El `token` no es una sesión: es el identificador del
    // carrito, lo da el servidor en el primer «agregar» y la tienda lo
    // guarda. Los precios NO viajan hacia acá: se dice qué producto y
    // cuántos, y los importes los pone la base con el catálogo de ese momento.
    //
    // Todo por POST menos ver, incluido quitar y vaciar: un DELETE con cuerpo
    // es terreno pantanoso y el cuerpo lleva el token.
    Route::get('carrito',          [CarritoPublicoController::class, 'ver']);               // ?token=

    // LAS QUE ESCRIBEN VAN CON TOPE (120 por minuto y por IP, ver
    // RouteServiceProvider): crean filas sin que nadie haya iniciado sesión.
    // 120 le sobra a cualquiera comprando —cada clic es una llamada— y le
    // estorba a un script que quiera llenar la tabla de carritos.
    Route::middleware('throttle:tienda-carrito')->group(function () {
        Route::post('carrito/agregar', [CarritoPublicoController::class, 'agregar']);       // { token?, producto_id, cantidad? }
        Route::post('carrito/cantidad',[CarritoPublicoController::class, 'cantidad']);      // { token, producto_id, cantidad }
        Route::post('carrito/quitar',  [CarritoPublicoController::class, 'quitar']);        // { token, producto_id }
        Route::post('carrito/vaciar',  [CarritoPublicoController::class, 'vaciar']);        // { token }
    });

    // ------------------------------------------------------------------
    // LAS CUENTAS DE LA TIENDA
    // ------------------------------------------------------------------
    // La OTRA puerta. Se entra con el CORREO, el token lleva `ambito=tienda`
    // y no sirve para el CRM; y al revés, un usuario del CRM no entra por
    // aquí. Nada de horarios ni de tope de sesiones: eso es del personal.
    //
    // Con tope de llamadas, como el carrito: son puertas abiertas que crean
    // cuentas y mandan correos. El registro más estrecho que el resto.
    Route::prefix('auth')->group(function () {
        // Los topes van con NOMBRE (ver RouteServiceProvider): un
        // `throttle:5,1` suelto se agrupa por dominio e IP —no por ruta—, así
        // que todas estas puertas compartirían un único contador
        Route::post('registro',      [AuthTiendaController::class, 'registro'])->middleware('throttle:tienda-registro');
        Route::post('login',         [AuthTiendaController::class, 'login'])->middleware('throttle:tienda-login');
        Route::post('verificar',     [AuthTiendaController::class, 'verificar'])->middleware('throttle:tienda-codigo');
        Route::post('reenviar',      [AuthTiendaController::class, 'reenviar'])->middleware('throttle:tienda-codigo');
        Route::post('recuperar',     [AuthTiendaController::class, 'recuperar'])->middleware('throttle:tienda-codigo');
        Route::post('cambiar-clave', [AuthTiendaController::class, 'cambiarClave'])->middleware('throttle:tienda-codigo');

        // Con la sesión de la tienda puesta
        Route::middleware('tienda.auth')->group(function () {
            Route::get('yo',    [AuthTiendaController::class, 'yo']);
            Route::post('salir',[AuthTiendaController::class, 'salir']);
        });
    });

    // Páginas de texto
    Route::get('documentos',       [PaginaInformativaPublicoController::class, 'documentos']);
    Route::get('paginas/{clave}',  [PaginaInformativaPublicoController::class, 'pagina'])
         ->where('clave', '[a-z0-9_-]+');

    // La decoración de temporada que toca hoy, o null. La pide el layout de la
    // tienda al abrir cualquier página; el `alcance` que devuelve dice si se
    // dibuja sólo en la portada o en todas.
    Route::get('decoraciones/hoy', [DecoracionPublicoController::class, 'hoy']);

    // Las ventanas emergentes que salen hoy, EN ORDEN. Devuelve una LISTA, no
    // una sola: salen varias, una detrás de otra. La pide el layout de la
    // tienda al abrir cualquier página; el `alcance` de cada una dice si se
    // enseña sólo en la portada o en todas.
    Route::get('ventanas-emergentes/hoy', [VentanaEmergentePublicoController::class, 'hoy']);
});

// ----------------------------------------------------------------------------
// LA PORTADA DEL MÓDULO
// ----------------------------------------------------------------------------
// Todas las tarjetas con su conteo, en una sola llamada.
Route::group([
    'prefix' => 'resumen', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('getResumen', [ResumenController::class, 'getResumen']);
});

// ----------------------------------------------------------------------------
// CATEGORÍAS DE LA TIENDA (administración)
// ----------------------------------------------------------------------------
// El árbol es de Inventarios; aquí sólo se decide qué sale y con qué nombre.
Route::group([
    'prefix' => 'categoriaWeb', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allCategoriasWeb',       [CategoriaWebController::class, 'allCategoriasWeb']);
    Route::post('editCategoriaWeb/{id}', [CategoriaWebController::class, 'editCategoriaWeb'])->whereNumber('id');

    // El orden de los circulos de la portada. Llega entero: todas las destacadas.
    Route::post('ordenarDestacadas',     [CategoriaWebController::class, 'ordenarDestacadas']);  // { ids: [...] }
    Route::post('ordenarPromocion',      [CategoriaWebController::class, 'ordenarPromocion']);   // { ids: [...] }
    // El orden dentro de una rama: todas las hijas del mismo padre.
    Route::post('ordenarCategorias',     [CategoriaWebController::class, 'ordenarCategorias']);  // { ids: [...] }

    // Las imágenes de cada categoría, programadas por fechas. El fichero sube
    // en multipart y acaba en storage/app/public/img/ecommerce.
    //
    // SON DOS LISTAS EN LAS MISMAS RUTAS, y las separa `?tipo=banner`:
    // «imagen» (lo que no diga nada) es el círculo de la portada, y «banner»
    // la tira ancha de /shop de esa categoría.
    Route::get('imagenesCuentas',          [CategoriaWebController::class, 'imagenesCuentas']);
    Route::get('imagenes/{categoria}',     [CategoriaWebController::class, 'imagenes'])->whereNumber('categoria');
    Route::post('addImagen/{categoria}',   [CategoriaWebController::class, 'addImagen'])->whereNumber('categoria');
    Route::post('editImagen/{categoria}/{id}', [CategoriaWebController::class, 'editImagen'])
         ->whereNumber('categoria')->whereNumber('id');
    Route::post('activarImagen/{id}',      [CategoriaWebController::class, 'activarImagen'])->whereNumber('id');
    Route::post('ordenarImagenes',         [CategoriaWebController::class, 'ordenarImagenes']);   // { ids: [...] }
    Route::delete('deleteImagen/{id}',     [CategoriaWebController::class, 'deleteImagen'])->whereNumber('id');

    Route::get('papeleraImagenes/{categoria}', [CategoriaWebController::class, 'papeleraImagenes'])
         ->whereNumber('categoria');
    Route::post('restaurarImagenes',       [CategoriaWebController::class, 'restaurarImagenes']); // { ids: [...] }
    Route::post('vaciarImagenes/{categoria}', [CategoriaWebController::class, 'vaciarImagenes'])
         ->whereNumber('categoria');
});

// ----------------------------------------------------------------------------
// LOS CUERPOS DE LA TIENDA (administración)
// ----------------------------------------------------------------------------
// Un cuerpo es una página hecha de secciones. Uno es el PRINCIPAL y sale al
// abrir la tienda; los demás se llegan por su dirección, y si apuntan a una
// categoría o a una marca, el clic en ella lleva ahí en vez de a /shop.
Route::group([
    'prefix' => 'cuerpo', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allCuerpos',                [CuerpoController::class, 'allCuerpos']);
    Route::post('addCuerpo',                [CuerpoController::class, 'addCuerpo']);        // { nombre, ruta, categoria_id?, marca_id?, … }
    Route::post('editCuerpo/{id}',          [CuerpoController::class, 'editCuerpo'])->whereNumber('id');
    // CLONAR UNA PÁGINA con las secciones que se elijan: { nombre, ruta,
    // secciones?: [ids en su orden] }. Sin la lista, se copian todas
    Route::post('clonarCuerpo/{id}',        [CuerpoController::class, 'clonarCuerpo'])->whereNumber('id');
    Route::post('activarCuerpo/{id}',       [CuerpoController::class, 'activarCuerpo'])->whereNumber('id');
    // Cuál es la entrada de la tienda. El de antes deja de serlo solo.
    Route::post('principalCuerpo/{id}',     [CuerpoController::class, 'principalCuerpo'])->whereNumber('id');
    // EL FONDO DE LA PÁGINA, una imagen para PC y otra para celular. Por su
    // propia puerta: editCuerpo escribe la fila entera y las borraría
    Route::post('fondoCuerpo/{id}/{cual}',  [CuerpoController::class, 'fondoCuerpo'])
         ->whereNumber('id')->where('cual', 'pc|movil');                         // multipart: imagen
    Route::delete('fondoCuerpo/{id}/{cual}', [CuerpoController::class, 'quitarFondoCuerpo'])
         ->whereNumber('id')->where('cual', 'pc|movil');
    Route::delete('deleteCuerpo/{id}',      [CuerpoController::class, 'deleteCuerpo'])->whereNumber('id');

    Route::get('papelera',                  [CuerpoController::class, 'papelera']);
    Route::post('restaurarCuerpo/{id}',     [CuerpoController::class, 'restaurarCuerpo'])->whereNumber('id');
    // Sin ids: vacía la papelera entera, como el resto de las de la casa
    Route::delete('vaciarPapelera',         [CuerpoController::class, 'vaciarPapelera']);
});

// ----------------------------------------------------------------------------
// LAS SECCIONES DE UNA PÁGINA (motor de plantillas)
// ----------------------------------------------------------------------------
// Una página es una pila de secciones, y cada sección es una PLANTILLA del
// catálogo con sus valores. La página nace VACÍA y las secciones se añaden una
// a una: crear, ordenar, apagar, eliminar y restaurar.
//
// SUSTITUYE AL GRUPO `inicio`, que sigue más abajo hasta que se jubile junto
// con `ecommerce.inicio_secciones`. La tienda ya lee sólo estas tablas.
//
// TODO VA POR EL `id` DE LA SECCIÓN: una misma plantilla puede estar varias
// veces en la misma página (tres banners, dos grupos de productos), así que la
// clave del tipo no diría de cuál se habla.
Route::group([
    'prefix' => 'seccion', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allSecciones',           [SeccionController::class, 'allSecciones']);   // ?cuerpo_id=; sin él, el principal
    Route::get('getSeccion/{id}',        [SeccionController::class, 'getSeccion'])
         ->whereNumber('id');                                                           // la sección CON SU PLANTILLA
    Route::get('gruposDisponibles',      [SeccionController::class, 'gruposDisponibles']); // ?cuerpo_id=

    // LO QUE LA VISTA PREVIA NECESITA PARA PINTAR PRODUCTOS DE VERDAD.
    //
    // Es la MISMA tarjeta que recibe la tienda —misma función, mismas
    // direcciones de imagen—, y por eso no vale la lista del CRM: la del CRM
    // trae el costo, los códigos y la descripción en HTML, y no trae ni las
    // fotos puestas ni el precio anterior, que es justo lo que se mira en la
    // previa. Pintar con otra lista sería enseñar una tarjeta que no existe.
    Route::get('previaProductos/{grupo}', [SeccionController::class, 'previaProductos'])
         ->whereNumber('grupo');

    // Y LO MISMO PARA LAS OCHO CLÁSICAS: las imágenes de su galería, sus
    // categorías o sus marcas, resueltas por la misma función que la tienda.
    // Éstas no guardan su contenido en ninguna parte —lo buscan al pintarse—,
    // así que el formulario del CRM no tiene de dónde sacarlo.
    Route::get('previaContenido/{seccion}', [SeccionController::class, 'previaContenido'])
         ->whereNumber('seccion');

    Route::post('addSeccion',            [SeccionController::class, 'addSeccion']);     // { cuerpo_id?, plantilla_id, nombre?, grupo_id?, valores? }
    Route::post('editSeccion/{id}',      [SeccionController::class, 'editSeccion'])
         ->whereNumber('id');                                                           // { nombre, visible?, desde?, hasta?, valores?, valores_tarjeta? }
    // Aparte del guardado a propósito: apagar una sección tiene que funcionar
    // aunque le falte algo por corregir
    Route::post('visibleSeccion/{id}',   [SeccionController::class, 'visibleSeccion'])
         ->whereNumber('id');                                                           // { visible? }; sin ella, alterna
    // UN solo ajuste, sin tocar los demás: lo usa el modelado, que estira una
    // sección con el ratón y sólo cambia su alto
    Route::post('campoSeccion/{id}',     [SeccionController::class, 'campoSeccion'])
         ->whereNumber('id');                                                           // { clave, valor }
    Route::post('ordenarSecciones',      [SeccionController::class, 'ordenarSecciones']); // { ids: [...], cuerpo_id? }

    // El FICHERO de la imagen va aparte: editSeccion escribe los valores
    // enteros, así que guardar el rótulo la borraría
    Route::post('imagenSeccion/{id}',    [SeccionController::class, 'imagenSeccion'])
         ->whereNumber('id');                                                           // multipart: imagen
    Route::delete('imagenSeccion/{id}',  [SeccionController::class, 'quitarImagenSeccion'])
         ->whereNumber('id');

    Route::delete('deleteSeccion/{id}',  [SeccionController::class, 'deleteSeccion'])
         ->whereNumber('id');                                                           // a la papelera; hay que apagarla antes
    Route::get('papelera',               [SeccionController::class, 'papelera']);       // ?cuerpo_id=; sin él, de todas
    Route::post('restaurarSeccion/{id}', [SeccionController::class, 'restaurarSeccion'])
         ->whereNumber('id');
    // Sin ids: vacía la papelera entera, como el resto de las de la casa
    Route::delete('vaciarPapelera',      [SeccionController::class, 'vaciarPapelera']);
});

// ----------------------------------------------------------------------------
// LOS ELEMENTOS DE UNA SECCIÓN
// ----------------------------------------------------------------------------
// Las listas que lleva una sección POR DENTRO: las imágenes de un banner, las
// tarjetas de una vitrina, los logos de una cinta de marcas, las frases de una
// cinta promocional.
//
// NO ES UNA GALERÍA NI UN GRUPO DE PRODUCTOS. Aquéllos son pantallas con vida
// propia que una sección APUNTA (y por eso van como clave foránea); esto es
// contenido que no existe fuera de su sección y se va con ella.
//
// QUÉ LISTAS TIENE CADA TIPO lo dice `ecommerce.plantilla_contenidos`, y qué
// campos tiene cada elemento, `plantilla_campos` por su `contenido_id`. Añadir
// un tipo no toca estas rutas.
// ----------------------------------------------------------------------------
Route::group([
    'prefix' => 'elemento', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    // Puede llegar con su imagen en el mismo viaje (multipart): en una vitrina,
    // «añadir una tarjeta» ES elegir una imagen
    Route::post('addElemento',             [SeccionElementoController::class, 'addElemento']);
    Route::post('editElemento/{id}',       [SeccionElementoController::class, 'editElemento'])
         ->whereNumber('id');                                                    // { valores?, producto_id?, grupo_id? }

    // El fichero va aparte, como en las secciones: editElemento escribe los
    // valores enteros y borraría la imagen
    Route::post('imagenElemento/{id}',     [SeccionElementoController::class, 'imagenElemento'])
         ->whereNumber('id');                                                    // { cual: pc|movil } + multipart
    Route::delete('imagenElemento/{id}',   [SeccionElementoController::class, 'quitarImagenElemento'])
         ->whereNumber('id');                                                    // ?cual=pc|movil

    Route::post('ordenarElementos',        [SeccionElementoController::class, 'ordenarElementos']);
    Route::delete('deleteElemento/{id}',   [SeccionElementoController::class, 'deleteElemento'])
         ->whereNumber('id');                                                    // sin papelera: se lleva sus ficheros
});

// ----------------------------------------------------------------------------
// EL GIRO 360° DE UN PRODUCTO
// ----------------------------------------------------------------------------
// Las 36 fotos que hacen girar un producto en la tienda. SON DEL PRODUCTO, no
// de la sección: se suben una vez y las usa cualquier sección «Producto en
// 360°», en cualquier página.
//
// TODO VA POR EL id DEL PRODUCTO, que es la identidad del giro: no hay tabla
// cabecera, un producto «tiene 360» cuando tiene filas.
// ----------------------------------------------------------------------------
Route::group([
    'prefix' => 'producto360', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('all360',                   [Producto360Controller::class, 'all360']);
    Route::get('disponibles360',           [Producto360Controller::class, 'disponibles360']);  // los COMPLETOS
    Route::get('get360/{producto}',        [Producto360Controller::class, 'get360'])
         ->whereNumber('producto');                                              // las 36 casillas

    // De una en una: 36 ficheros en un solo viaje son decenas de megas que, si
    // se cortan, no dejan nada
    Route::post('imagen360/{producto}',    [Producto360Controller::class, 'imagen360'])
         ->whereNumber('producto');                                              // { orden } + multipart
    Route::delete('imagen360/{producto}',  [Producto360Controller::class, 'quitarImagen360'])
         ->whereNumber('producto');                                              // ?orden=
    Route::post('ordenar360/{producto}',   [Producto360Controller::class, 'ordenar360'])
         ->whereNumber('producto');                                              // { imagenes: [...] }
    Route::delete('delete360/{producto}',  [Producto360Controller::class, 'delete360'])
         ->whereNumber('producto');                                              // el giro entero
});

// ----------------------------------------------------------------------------
// LAS SECCIONES DE UN CUERPO (administración) — EN RETIRADA
// ----------------------------------------------------------------------------
// Lo de antes del motor de plantillas, sobre `ecommerce.inicio_secciones`.
// Sigue en pie mientras las dos tablas conviven, pero la tienda ya no lo lee y
// la pantalla del CRM tampoco: lo que manda es el grupo `seccion` de arriba.
// ----------------------------------------------------------------------------
// Las de fábrica no se crean ni se borran: cada una existe porque la tienda
// sabe pintarla, y nacen con el cuerpo. Lo que se administra es su orden, su
// título y su vigencia.
//
// TODO VA POR EL `id` DE LA SECCIÓN: la clave es única dentro del cuerpo, no
// en la tabla —cada cuerpo tiene su «banner_principal»—, así que una clave
// sola no diría de cuál se habla.
Route::group([
    'prefix' => 'inicio', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allInicio',                [InicioController::class, 'allInicio']);  // ?cuerpo_id=; sin él, el principal
    Route::post('editSeccion/{id}',        [InicioController::class, 'editSeccion'])
         ->whereNumber('id');                                                        // { titulo?, subtitulo?, alcance?, activo?, desde?, hasta? }
    Route::post('activarSeccion/{id}',     [InicioController::class, 'activarSeccion'])
         ->whereNumber('id');                                                        // { activo? }; sin ella, alterna
    Route::post('altoSeccion/{id}',        [InicioController::class, 'altoSeccion'])
         ->whereNumber('id');                                                        // { alto }; sólo el alto, sin tocar el rótulo
    // El FICHERO de la imagen de al lado va aparte: editSeccion escribe todos
    // sus campos, así que guardar el rótulo la borraría
    Route::post('imagenSeccion/{id}',      [InicioController::class, 'imagenSeccion'])
         ->whereNumber('id');                                                        // multipart: imagen
    Route::delete('imagenSeccion/{id}',    [InicioController::class, 'quitarImagenSeccion'])
         ->whereNumber('id');
    // Los banners SÍ se crean y se borran desde la pantalla: son una galería de
    // imágenes con su sitio, y la tienda ya sabe pintarlos
    Route::post('addBanner',               [InicioController::class, 'addBanner']);   // { nombre, cuerpo_id? }
    Route::post('nombreBanner/{id}',       [InicioController::class, 'nombreBanner'])
         ->whereNumber('id');                                                         // { nombre }
    Route::delete('deleteBanner/{id}',     [InicioController::class, 'deleteBanner'])
         ->whereNumber('id');

    // Las secciones de productos de «Grupos de productos» se pueden enseñar en VARIAS
    // páginas: aquí se añade uno a ésta y se quita de ésta. Quitarlo no lo
    // borra; sus productos siguen en su pantalla.
    Route::get('seccionesProductosDisponibles',   [InicioController::class, 'seccionesProductosDisponibles']); // ?cuerpo_id=
    Route::post('addSeccionProductos',           [InicioController::class, 'addSeccionProductos']);  // { grupo_id, cuerpo_id? }
    Route::delete('quitarSeccionProductos/{id}', [InicioController::class, 'quitarSeccionProductos'])
         ->whereNumber('id');

    Route::post('ordenarSecciones',        [InicioController::class, 'ordenarSecciones']);  // { ids: [...], cuerpo_id? }
});

// ----------------------------------------------------------------------------
// LAS GALERÍAS (administración)
// ----------------------------------------------------------------------------
// Una galería es un sitio del diseño con su clave fija. El fichero no se sube
// aquí: se elige de la biblioteca de imágenes y en la base va sólo el nombre.
Route::group([
    'prefix' => 'galeria', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allGalerias',          [GaleriaController::class, 'allGalerias']);
    Route::get('getGaleria/{clave}',   [GaleriaController::class, 'getGaleria'])
         ->where('clave', '[a-z0-9_]+');

    Route::post('addImagen/{clave}',       [GaleriaController::class, 'addImagen'])
         ->where('clave', '[a-z0-9_]+');
    Route::post('editImagen/{clave}/{id}', [GaleriaController::class, 'editImagen'])
         ->where('clave', '[a-z0-9_]+')->whereNumber('id');
    Route::post('activarImagen/{id}',      [GaleriaController::class, 'activarImagen'])->whereNumber('id');
    Route::post('ordenarImagenes',         [GaleriaController::class, 'ordenarImagenes']);   // { ids: [...] }
    Route::delete('deleteImagen/{id}',     [GaleriaController::class, 'deleteImagen'])->whereNumber('id');

    // La papelera es POR GALERÍA: el botón está dentro de una sola, y vaciar
    // la de todas desde ahí haría justo lo que nadie quería.
    Route::get('papelera/{clave}',         [GaleriaController::class, 'papelera'])
         ->where('clave', '[a-z0-9_]+');
    Route::post('restaurar',               [GaleriaController::class, 'restaurar']);         // { ids: [...] }
    Route::post('vaciarPapelera/{clave}',  [GaleriaController::class, 'vaciarPapelera'])
         ->where('clave', '[a-z0-9_]+');
});

// ----------------------------------------------------------------------------
// LA BIBLIOTECA DE IMÁGENES (administración)
// ----------------------------------------------------------------------------
// Una sola carpeta para toda la página web: el fondo de España Motos, los
// banners, las tarjetas del inicio y los logos del pie salen de aquí. Se sube
// una vez y se elige donde haga falta.
Route::group([
    'prefix' => 'imagen', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('listar', [ImagenController::class, 'listar']);   // ?buscar=
    Route::post('subir', [ImagenController::class, 'subir']);    // multipart, campo `imagen`
});

// ----------------------------------------------------------------------------
// LAS MARCAS DE LA TIENDA (administración)
// ----------------------------------------------------------------------------
// El catálogo es de Inventarios; aquí sólo se decide qué marcas salen, con qué
// nombre, en qué orden y con qué imagen. La imagen programada manda sobre el
// logo del catálogo mientras esté en fecha.
Route::group([
    'prefix' => 'marcaWeb', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allMarcasWeb',        [MarcaWebController::class, 'allMarcasWeb']);
    Route::post('editMarcaWeb/{id}',  [MarcaWebController::class, 'editMarcaWeb'])->whereNumber('id');
    Route::post('ordenarMarcas',      [MarcaWebController::class, 'ordenarMarcas']);      // { ids: [...] }
    // El orden de los carteles de «Marcas en promoción», que es otro
    Route::post('ordenarPromocion',   [MarcaWebController::class, 'ordenarPromocion']);   // { ids: [...] }

    // Las imágenes de cada marca, programadas por fechas. El fichero sube en
    // multipart y acaba en storage/app/public/img/ecommerce.
    Route::get('imagenesCuentas',     [MarcaWebController::class, 'imagenesCuentas']);
    Route::get('imagenes/{marca}',    [MarcaWebController::class, 'imagenes'])->whereNumber('marca');
    Route::post('addImagen/{marca}',  [MarcaWebController::class, 'addImagen'])->whereNumber('marca');
    Route::post('editImagen/{marca}/{id}', [MarcaWebController::class, 'editImagen'])
         ->whereNumber('marca')->whereNumber('id');
    Route::post('activarImagen/{id}', [MarcaWebController::class, 'activarImagen'])->whereNumber('id');
    Route::post('ordenarImagenes',    [MarcaWebController::class, 'ordenarImagenes']);    // { ids: [...] }
    Route::delete('deleteImagen/{id}', [MarcaWebController::class, 'deleteImagen'])->whereNumber('id');

    Route::get('papeleraImagenes/{marca}', [MarcaWebController::class, 'papeleraImagenes'])
         ->whereNumber('marca');
    Route::post('restaurarImagenes',  [MarcaWebController::class, 'restaurarImagenes']);  // { ids: [...] }
    Route::post('vaciarImagenes/{marca}', [MarcaWebController::class, 'vaciarImagenes'])
         ->whereNumber('marca');
});

// ----------------------------------------------------------------------------
// ENCABEZADO (administración)
// ----------------------------------------------------------------------------
Route::group([
    'prefix' => 'encabezado', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {

    // CUÁL de los encabezados, con ?encabezado_id=; sin él, el predeterminado
    Route::get('getEncabezado',   [EncabezadoController::class, 'getEncabezado']);   // config + menú + todos
    Route::post('editEncabezado', [EncabezadoController::class, 'editEncabezado']);  // { encabezado_id?, config }

    // Los encabezados de campaña: uno por temporada, con sus fechas. El
    // predeterminado no se apaga ni se borra (lo impide la base)
    Route::post('addEncabezado',            [EncabezadoController::class, 'addEncabezado']);                        // { nombre, copiar_de? }
    Route::post('editDatos/{id}',           [EncabezadoController::class, 'editDatos'])->whereNumber('id');         // { nombre, desde?, hasta?, activo? }
    Route::post('activarEncabezado/{id}',   [EncabezadoController::class, 'activarEncabezado'])->whereNumber('id'); // { activo? }; sin ella, alterna
    Route::post('predeterminado/{id}',      [EncabezadoController::class, 'predeterminado'])->whereNumber('id');
    Route::delete('deleteEncabezado/{id}',  [EncabezadoController::class, 'deleteEncabezado'])->whereNumber('id');

    // El logo: va aparte de la configuración porque aquélla reescribe el
    // config entero y se lo llevaría por delante
    Route::post('logo',           [EncabezadoController::class, 'logo']);            // { logo: fichero }
    Route::delete('logo',         [EncabezadoController::class, 'quitarLogo']);      // vuelve al de la tienda

    // Y la imagen de fondo de la FILA DEL LOGO, por lo mismo y por su puerta.
    // Sin ella, esa fila se pinta con su color, como siempre.
    Route::post('fondoImagen',    [EncabezadoController::class, 'fondoImagen']);        // { imagen: fichero }
    Route::delete('fondoImagen',  [EncabezadoController::class, 'quitarFondoImagen']);  // vuelve a sólo color

    // EL MENÚ ES DE CADA ENCABEZADO: las que crean, reordenan o vacían
    // llevan `encabezado_id`; sin él se entiende el predeterminado. Las que
    // van por id de enlace no lo necesitan: la fila ya dice de cuál es.
    Route::post('addEnlace',           [EncabezadoController::class, 'addEnlace']);                        // { encabezado_id?, padre_id?, texto, … }
    Route::post('editEnlace/{id}',     [EncabezadoController::class, 'editEnlace'])->whereNumber('id');
    Route::post('activarEnlace/{id}',  [EncabezadoController::class, 'activarEnlace'])->whereNumber('id'); // { activo? }; sin ella, alterna
    Route::post('ordenarEnlaces',      [EncabezadoController::class, 'ordenarEnlaces']);                   // { encabezado_id?, ids: [...] }
    // El arrastre de la rejilla: cambia de padre y de sitio a la vez. El menú
    // no tiene límite de niveles; lo único que no se admite es un ciclo
    Route::post('moverEnlace/{id}',    [EncabezadoController::class, 'moverEnlace'])->whereNumber('id');   // { padre_id?, antes_de? }
    Route::delete('deleteEnlace/{id}', [EncabezadoController::class, 'deleteEnlace'])->whereNumber('id');  // se lleva su rama

    // Y LA PAPELERA TAMBIÉN ES DE CADA UNO: lo que se borró del menú de
    // Navidad no asoma en la del de siempre
    Route::get('papelera',          [EncabezadoController::class, 'papelera']);        // ?encabezado_id=
    Route::post('restaurar',        [EncabezadoController::class, 'restaurar']);      // { encabezado_id?, ids: [...] }
    Route::delete('vaciarPapelera', [EncabezadoController::class, 'vaciarPapelera']); // ?encabezado_id=; permiso «vaciar»
});

// ----------------------------------------------------------------------------
// PIE DE PÁGINA (administración)
// ----------------------------------------------------------------------------
Route::group([
    'prefix' => 'pie', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {

    // LOS PIES. Como los encabezados de campaña: varios, con fechas y uno
    // predeterminado. Las demás rutas llevan `pie_id`; sin él se entiende el
    // predeterminado (ecommerce.fn_pie_cual).
    Route::get('pies',                [PiePaginaController::class, 'pies']);         // la lista, con quién manda hoy
    Route::post('addPie',             [PiePaginaController::class, 'addPie']);       // { nombre, copiar_de? }
    Route::post('savePie/{id}',       [PiePaginaController::class, 'savePie'])->whereNumber('id');       // { nombre, desde?, hasta?, activo? }
    Route::post('activarPie/{id}',    [PiePaginaController::class, 'activarPie'])->whereNumber('id');    // { activo? }; sin valor, alterna
    Route::post('principalPie/{id}',  [PiePaginaController::class, 'principalPie'])->whereNumber('id');
    Route::delete('deletePie/{id}',   [PiePaginaController::class, 'deletePie'])->whereNumber('id');     // sin papelera; permiso «eliminar»

    Route::get('getPie',   [PiePaginaController::class, 'getPie']);    // ?pie_id=; config + columnas + elementos + derechos
    Route::post('editPie', [PiePaginaController::class, 'editPie']);   // { pie_id?, config } redes, derechos, colores y letra

    Route::post('addColumna',           [PiePaginaController::class, 'addColumna']);
    Route::post('editColumna/{id}',     [PiePaginaController::class, 'editColumna'])->whereNumber('id');
    Route::delete('deleteColumna/{id}', [PiePaginaController::class, 'deleteColumna'])->whereNumber('id'); // se lleva sus elementos

    // El FICHERO de la imagen de una columna va aparte: editColumna escribe
    // todos sus campos, así que renombrarla la borraría
    Route::post('imagenColumna/{id}',   [PiePaginaController::class, 'imagenColumna'])->whereNumber('id');   // multipart: imagen
    Route::delete('imagenColumna/{id}', [PiePaginaController::class, 'quitarImagenColumna'])->whereNumber('id');

    // LOS ELEMENTOS de una columna: enlace (con sub-enlaces), párrafo, imagen
    // y franja de iconos. Sin `columna_id` ni `padre_id`, va a la franja de
    // los derechos.
    Route::post('addElemento',           [PiePaginaController::class, 'addElemento']);       // { columna_id|padre_id|pie_id, tipo, … }
    Route::post('editElemento/{id}',     [PiePaginaController::class, 'editElemento'])->whereNumber('id');
    Route::post('activarElemento/{id}',  [PiePaginaController::class, 'activarElemento'])->whereNumber('id'); // { activo? }
    Route::post('moverElemento/{id}',    [PiePaginaController::class, 'moverElemento'])->whereNumber('id');   // { columna_id?, padre_id?, antes_de? }
    Route::delete('deleteElemento/{id}', [PiePaginaController::class, 'deleteElemento'])->whereNumber('id');  // se lleva su rama

    Route::post('imagenElemento/{id}',   [PiePaginaController::class, 'imagenElemento'])->whereNumber('id');  // multipart: imagen
    Route::delete('imagenElemento/{id}', [PiePaginaController::class, 'quitarImagenElemento'])->whereNumber('id');

    // Los iconos de una franja: redes sociales, o logos de bancos y tarjetas
    Route::post('addIcono',           [PiePaginaController::class, 'addIcono']);     // { elemento_id, red | … }
    Route::post('editIcono/{id}',     [PiePaginaController::class, 'editIcono'])->whereNumber('id');
    Route::delete('deleteIcono/{id}', [PiePaginaController::class, 'deleteIcono'])->whereNumber('id');
    Route::post('imagenIcono/{id}',   [PiePaginaController::class, 'imagenIcono'])->whereNumber('id');  // multipart: imagen

    Route::post('ordenarColumnas',  [PiePaginaController::class, 'ordenarColumnas']);  // { ids: [...] }
    Route::post('ordenarElementos', [PiePaginaController::class, 'ordenarElementos']); // { ids: [...] }
    Route::post('ordenarIconos',    [PiePaginaController::class, 'ordenarIconos']);    // { ids: [...] }

    // La papelera es UNA por pie: columnas, elementos e iconos. Borrar una
    // columna se lleva los suyos y hay que verlos juntos.
    Route::get('papelera',          [PiePaginaController::class, 'papelera']);        // ?pie_id=
    Route::post('restaurar',        [PiePaginaController::class, 'restaurar']);       // { tipo: columna|elemento|icono, id }
    Route::delete('vaciarPapelera', [PiePaginaController::class, 'vaciarPapelera']);  // ?pie_id=; permiso «vaciar»

    // Quién tocó qué. `tabla` viaja porque el pie son cuatro tablas, y el
    // controlador sólo admite ésas.
    Route::get('auditoria',         [PiePaginaController::class, 'auditoria']);       // ?tabla=&id=&pagina=&tamanio=
});

// ----------------------------------------------------------------------------
// EL DISEÑO DE LA FICHA DEL PRODUCTO (administración)
// ----------------------------------------------------------------------------
// Varios diseños con sus fechas, como los encabezados y los pies. Las rutas
// llevan `diseno_id`; sin él se entiende el predeterminado.
//
// LO QUE VE LA TIENDA NO TIENE RUTA: viaja dentro de la ficha del producto
// (`publico/productos/{id}`), en la clave `diseno`.
Route::group([
    'prefix' => 'detalleProducto', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {

    Route::get('disenos',               [DetalleProductoController::class, 'disenos']);
    Route::get('getDiseno',             [DetalleProductoController::class, 'getDiseno']);        // ?diseno_id=
    Route::post('addDiseno',            [DetalleProductoController::class, 'addDiseno']);        // { nombre, copiar_de? }
    Route::post('saveDiseno/{id}',      [DetalleProductoController::class, 'saveDiseno'])->whereNumber('id');
    Route::post('activarDiseno/{id}',   [DetalleProductoController::class, 'activarDiseno'])->whereNumber('id');
    Route::post('principalDiseno/{id}', [DetalleProductoController::class, 'principalDiseno'])->whereNumber('id');
    Route::delete('deleteDiseno/{id}',  [DetalleProductoController::class, 'deleteDiseno'])->whereNumber('id'); // permiso «eliminar»

    // Los seis bloques: no se crean ni se borran, sólo se ordenan, se
    // esconden y se les cambia la pinta
    Route::post('saveBloque/{id}',    [DetalleProductoController::class, 'saveBloque'])->whereNumber('id');
    Route::post('activarBloque/{id}', [DetalleProductoController::class, 'activarBloque'])->whereNumber('id');
    Route::post('ordenarBloques',     [DetalleProductoController::class, 'ordenarBloques']);     // { ids: [...] }

    Route::post('addCinta',          [DetalleProductoController::class, 'addCinta']);
    Route::post('saveCinta/{id}',    [DetalleProductoController::class, 'saveCinta'])->whereNumber('id');
    Route::delete('deleteCinta/{id}',[DetalleProductoController::class, 'deleteCinta'])->whereNumber('id');
    Route::post('ordenarCintas',     [DetalleProductoController::class, 'ordenarCintas']);       // { ids: [...] }
    // Sube un logo y devuelve su nombre: la pantalla lo mete en las filas de
    // la cinta y guarda la cinta entera (un icono no tiene id propio)
    Route::post('imagenCinta',       [DetalleProductoController::class, 'imagenCinta']);         // multipart: imagen

    Route::get('papelera',             [DetalleProductoController::class, 'papelera']);          // ?diseno_id=
    Route::post('restaurarCinta/{id}', [DetalleProductoController::class, 'restaurarCinta'])->whereNumber('id');
    Route::delete('vaciarPapelera',    [DetalleProductoController::class, 'vaciarPapelera']);    // permiso «vaciar»
    Route::get('auditoria',            [DetalleProductoController::class, 'auditoria']);         // ?tabla=&id=
});

// ----------------------------------------------------------------------------
// PÁGINAS INFORMATIVAS (administración)
// ----------------------------------------------------------------------------
Route::group([
    'prefix' => 'paginaInformativa', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {

    Route::get('allPaginasInformativas', [PaginaInformativaController::class, 'allPaginasInformativas']); // páginas + carpetas
    Route::get('findByIdPaginaInformativa/{id}',       [PaginaInformativaController::class, 'findByIdPaginaInformativa'])->whereNumber('id');
    Route::get('findByClavePaginaInformativa/{clave}', [PaginaInformativaController::class, 'findByClavePaginaInformativa'])->where('clave', '[a-z0-9_-]+');

    Route::post('addPaginaInformativa',          [PaginaInformativaController::class, 'addPaginaInformativa']);
    Route::post('editPaginaInformativa/{id}',    [PaginaInformativaController::class, 'editPaginaInformativa'])->whereNumber('id');
    Route::post('activarPaginaInformativa/{id}', [PaginaInformativaController::class, 'activarPaginaInformativa'])->whereNumber('id'); // { activo? }; sin ella, alterna
    Route::post('ordenarPaginasInformativas',    [PaginaInformativaController::class, 'ordenarPaginasInformativas']);                  // { ids: [...] }
    Route::delete('deletePaginaInformativa/{id}',[PaginaInformativaController::class, 'deletePaginaInformativa'])->whereNumber('id');   // a la papelera

    Route::get('papelera',          [PaginaInformativaController::class, 'papelera']);
    Route::post('restaurar',        [PaginaInformativaController::class, 'restaurar']);      // { ids: [...] }
    Route::delete('vaciarPapelera', [PaginaInformativaController::class, 'vaciarPapelera']); // permiso «vaciar»

    // La imagen y el PDF van por su cuenta: un fichero no viaja en un JSON, y
    // qué página los lleva lo decide después el guardado con el contenido
    // entero.
    Route::post('addImagenPaginaInformativa', [PaginaInformativaController::class, 'addImagenPaginaInformativa']); // { imagen_file }
    Route::post('addPdfPaginaInformativa',    [PaginaInformativaController::class, 'addPdfPaginaInformativa']);    // { pdf_file }
});

// ----------------------------------------------------------------------------
// SECCIONES DE PRODUCTOS (administración)
// ----------------------------------------------------------------------------
// Secciones de productos armados a mano: «Los más vendidos», «Ofertas de navidad». La
// sección sólo tiene nombre, orden y vigencia; lo que lleva dentro va en el
// cruce, y entra de uno en uno o de golpe por filtro.
//
// EL CATÁLOGO NO ESTÁ AQUÍ: la rejilla de la pantalla lo pide a
// `inventarios/producto/allProductos`, la misma que usa la pantalla de
// productos. Y `agregarFiltro` recibe EL FILTRO, no los ids: el navegador
// sólo tiene la página que está viendo, y los 340 que cumplen el filtro los
// resuelve la base con esa misma función de listado.
Route::group([
    'prefix' => 'grupoProductos', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {

    Route::get('allGrupos',           [GrupoProductosController::class, 'allGrupos']);
    Route::post('addGrupo',           [GrupoProductosController::class, 'addGrupo']);                       // { nombre, desde?, hasta? }
    Route::post('editGrupo/{id}',     [GrupoProductosController::class, 'editGrupo'])->whereNumber('id');
    Route::post('activarGrupo/{id}',  [GrupoProductosController::class, 'activarGrupo'])->whereNumber('id'); // { activo? }; sin ella, alterna
    Route::post('ordenarGrupos',      [GrupoProductosController::class, 'ordenarGrupos']);                  // { ids: [...] }
    Route::delete('deleteGrupo/{id}', [GrupoProductosController::class, 'deleteGrupo'])->whereNumber('id');  // a la papelera

    Route::get('papeleraGrupos',      [GrupoProductosController::class, 'papeleraGrupos']);
    Route::post('restaurarGrupo/{id}', [GrupoProductosController::class, 'restaurarGrupo'])->whereNumber('id');

    // Lo que lleva dentro. `productos` trae las fichas completas —las mismas
    // que el catálogo, para que la rejilla pinte igual las dos vistas— e
    // `ids` sólo los números, que es lo que necesita el catálogo para marcar
    // qué filas ya están dentro.
    Route::get('productos/{id}',     [GrupoProductosController::class, 'productos'])->whereNumber('id');
    Route::get('ids/{id}',           [GrupoProductosController::class, 'ids'])->whereNumber('id');
    Route::post('agregar/{id}',      [GrupoProductosController::class, 'agregar'])->whereNumber('id');       // { producto_ids: [...] }
    Route::post('quitar/{id}',       [GrupoProductosController::class, 'quitar'])->whereNumber('id');        // { producto_ids: [...] }
    Route::post('ordenar/{id}',      [GrupoProductosController::class, 'ordenar'])->whereNumber('id');       // { producto_ids: [...] }
    Route::post('agregarFiltro/{id}', [GrupoProductosController::class, 'agregarFiltro'])->whereNumber('id'); // { search?, marca_ids?, … }
});

// ----------------------------------------------------------------------------
// LAS DECORACIONES DE TEMPORADA (administración)
// ----------------------------------------------------------------------------
// Nieve en diciembre, corazones en febrero, calabazas en octubre. SÓLO SE
// DIBUJA UNA y quién gana lo decide la base: la puntual tapa a la que se repite
// cada año y, entre iguales, la de orden más bajo. Por eso `ordenarDecoraciones`
// también tira la caché pública: mover una puede cambiar cuál sale hoy.
//
// La auditoría NO tiene SQL propio: la escribe el disparador de la tabla y se
// lee con el lector general (auditoria.fn_auditoria_listar_paginado).
Route::group([
    'prefix' => 'decoracion', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allDecoraciones',          [DecoracionController::class, 'allDecoraciones']);
    Route::get('catalogos',                [DecoracionController::class, 'catalogos']);
    Route::get('auditoria',                [DecoracionController::class, 'auditoria']);          // ?id=&pagina=&tamanio=

    Route::post('addDecoracion',           [DecoracionController::class, 'addDecoracion']);
    Route::post('editDecoracion/{id}',     [DecoracionController::class, 'editDecoracion'])->whereNumber('id');
    Route::post('activarDecoracion/{id}',  [DecoracionController::class, 'activarDecoracion'])->whereNumber('id'); // { activo? }
    Route::post('ordenarDecoraciones',     [DecoracionController::class, 'ordenarDecoraciones']); // { ids: [...] }

    Route::delete('deleteDecoracion/{id}', [DecoracionController::class, 'deleteDecoracion'])->whereNumber('id');
    Route::get('papelera',                 [DecoracionController::class, 'papelera']);
    Route::post('restaurar',               [DecoracionController::class, 'restaurar']);           // { ids: [...] }
    Route::delete('vaciarPapelera',        [DecoracionController::class, 'vaciarPapelera']);
});

// ----------------------------------------------------------------------------
// LAS VENTANAS EMERGENTES (administración)
// ----------------------------------------------------------------------------
// La publicidad que salta al entrar a la tienda. Traída de «Publicidad de
// inicio» del CRM de la oficina, con tres cosas que allá no se pueden hacer:
// acepta VÍDEOS además de imágenes, SALEN VARIAS en el orden configurado, y
// cada una elige entre ventana centrada y TODA LA PANTALLA.
//
// `ordenarVentanas` tira la caché pública igual que guardar: aquí el orden es
// el orden en que el cliente las ve, no estética.
//
// El fichero SE SUBE ANTES de guardar (subirImagen / subirVideo devuelven su
// nombre) para poder verlo en la vista previa antes de decidir.
//
// La auditoría NO tiene SQL propio: la escribe el disparador de la tabla y se
// lee con el lector general (auditoria.fn_auditoria_listar_paginado).
Route::group([
    'prefix' => 'ventanaEmergente', 'middleware' => ['jwt.auth', 'usuario.activo']
], function () {
    Route::get('allVentanas',           [VentanaEmergenteController::class, 'allVentanas']);
    Route::get('catalogos',             [VentanaEmergenteController::class, 'catalogos']);
    Route::get('auditoria',             [VentanaEmergenteController::class, 'auditoria']);      // ?id=&pagina=&tamanio=

    Route::post('subirImagen',          [VentanaEmergenteController::class, 'subirImagen']);    // multipart: imagen
    Route::post('subirVideo',           [VentanaEmergenteController::class, 'subirVideo']);     // multipart: video

    Route::post('addVentana',           [VentanaEmergenteController::class, 'addVentana']);
    Route::post('editVentana/{id}',     [VentanaEmergenteController::class, 'editVentana'])->whereNumber('id');
    Route::post('activarVentana/{id}',  [VentanaEmergenteController::class, 'activarVentana'])->whereNumber('id'); // { activo? }
    Route::post('ordenarVentanas',      [VentanaEmergenteController::class, 'ordenarVentanas']); // { ids: [...] }

    Route::delete('deleteVentana/{id}', [VentanaEmergenteController::class, 'deleteVentana'])->whereNumber('id');
    Route::get('papelera',              [VentanaEmergenteController::class, 'papelera']);
    Route::post('restaurar',            [VentanaEmergenteController::class, 'restaurar']);       // { ids: [...] }
    Route::delete('vaciarPapelera',     [VentanaEmergenteController::class, 'vaciarPapelera']);
});
