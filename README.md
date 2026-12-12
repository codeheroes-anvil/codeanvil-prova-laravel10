# codeanvil-prova-laravel10

Repositorio de PROVA do CodeAnvil (fixture de teste, nao e produto). Skeleton Laravel 10 com composer.lock versionado, ramo `main`, igual ao primeiro cliente (Laravel 10, em fim de vida).

`policy.advisories.block=false` no composer.json: o Composer 2.9 recusa resolver o Laravel 10 por avisos de seguranca (Carbon 2.x e o proprio framework). Fica so neste fixture para gerar o lock; o site de prova desliga-se depois do teste.
