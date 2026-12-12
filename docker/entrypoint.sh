#!/bin/sh
# Gerado pelo CodeAnvil. Corre a cada arranque do contentor: o ambiente (APP_KEY, base de dados, ...) so existe agora, nao no build.
# NAO corre migracoes: configure o comando de migracao no site do CodeAnvil (php artisan migrate --force).
set -eu
cd /var/www/html

# Rootfs so de leitura: storage/, bootstrap/cache e /tmp sao tmpfs (ou volume) e chegam VAZIOS; as pastas que o Laravel e o Apache esperam criam-se aqui.
mkdir -p /tmp/apache2/lock storage/app/public storage/framework/cache/data storage/framework/sessions storage/framework/views storage/logs bootstrap/cache

# Segredos do site: o agente de no escreve um ficheiro por segredo em /run/secrets (nome ^[A-Z][A-Z0-9_]{0,63}$, 0400) e o Laravel so le variaveis de ambiente.
# Exportam-se aqui, antes de qualquer `php artisan` (o config:cache grava o que ve agora). O valor e o conteudo exacto do ficheiro (newlines incluidos), nunca passa por eval nem e impresso.
# Um segredo do site ganha a uma variavel com o mesmo nome vinda da imagem: foi o operador quem o definiu.
if [ -d /run/secrets ]; then
  for secret_file in /run/secrets/*; do
    [ -f "$secret_file" ] && [ ! -L "$secret_file" ] || continue
    secret_name=${secret_file##*/}
    case $secret_name in
      [A-Z]*) ;;
      *) continue ;;
    esac
    case $secret_name in
      *[!A-Z0-9_]*) continue ;;
    esac
    [ ${#secret_name} -le 64 ] || continue
    secret_value=$(cat "$secret_file" && printf x) || continue
    export "$secret_name=${secret_value%x}"
  done
  unset secret_file secret_name secret_value
fi

php artisan package:discover --ansi
php artisan config:cache
# O Laravel nao consegue por em cache rotas com closure; sem cache o site funciona na mesma, so arranca um pouco mais devagar.
php artisan route:cache || { echo "aviso: route:cache falhou (rotas com closure?); a continuar sem cache de rotas" >&2; php artisan route:clear; }
php artisan view:cache || echo "aviso: view:cache falhou; as vistas compilam no primeiro pedido" >&2
# public/storage ja vem criado na imagem (o rootfs e so de leitura); so se cria aqui se alguem o tiver removido e for gravavel.
[ -e public/storage ] || [ -L public/storage ] || php artisan storage:link

exec "$@"
