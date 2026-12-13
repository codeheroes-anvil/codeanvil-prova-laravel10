# Gerado pelo CodeAnvil para Laravel 10 (PHP 8.3). Pode editar: o CodeAnvil nunca sobrescreve um Dockerfile que ja exista.
# Imagem linux/amd64, um so processo (Apache com mod_php), escuta na porta 8080 e arranca JA como utilizador sem privilegios (USER numerico, sem gosu/su-exec).
# Corre com rootfs so de leitura, cap-drop ALL e no-new-privileges: no site do CodeAnvil declare RUN_AS=33:33 e
# WRITABLE=/var/www/html/storage /var/www/html/bootstrap/cache  (/tmp ja e gravavel). Para uploads que devem durar, monte um volume em storage/app.
# Nao leva segredos: APP_KEY, base de dados e o resto vem do ambiente do site, em tempo de execucao.

# --- 1. dependencias PHP (sem as de desenvolvimento)
FROM composer:2 AS vendor
WORKDIR /app
COPY composer.json composer.lock* ./
# A versao de PHP da imagem final e a que conta (sem lock, e ela que resolve as dependencias; com lock, um lock incompativel falha aqui, no build).
# As extensoes ficam por ignorar: so existem na imagem final.
RUN composer config platform.php 8.3.99 \
 && composer install --no-dev --no-interaction --no-progress --prefer-dist --no-scripts --no-autoloader --ignore-platform-req='ext-*'
COPY . .
RUN composer dump-autoload --no-dev --no-interaction --optimize --no-scripts

# --- 2. assets (Vite)
FROM node:22-alpine AS assets
WORKDIR /app
COPY --from=vendor /app ./
RUN npm install && npm run build

# --- 3. imagem final
FROM php:8.3-apache
# Pacotes do Debian com a correccao de seguranca mais recente (a imagem base atrasa-se): sem isto o Trivy do CodeAnvil pode recusar o deploy por um CRITICAL ja corrigido.
RUN apt-get update && apt-get -y --no-install-recommends upgrade && rm -rf /var/lib/apt/lists/*
COPY --from=ghcr.io/mlocati/php-extension-installer:2 /usr/bin/install-php-extensions /usr/local/bin/
RUN install-php-extensions pdo_mysql \
 && a2enmod rewrite \
 && mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"

# Apache na 8080, com a raiz em public/, sem privilegios e com os registos no stdout/stderr.
ENV APACHE_DOCUMENT_ROOT=/var/www/html/public
RUN sed -ri -e 's!/var/www/html!${APACHE_DOCUMENT_ROOT}!g' /etc/apache2/sites-available/*.conf \
 && sed -ri -e 's!/var/www/!${APACHE_DOCUMENT_ROOT}/!g' /etc/apache2/apache2.conf /etc/apache2/conf-available/*.conf \
 && sed -ri -e 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf \
 && sed -ri -e 's/<VirtualHost \*:80>/<VirtualHost *:8080>/' /etc/apache2/sites-available/*.conf \
 && printf 'ServerName localhost\nServerTokens Prod\nServerSignature Off\nErrorLog "|/bin/cat"\nCustomLog "|/bin/cat" combined\n<Directory ${APACHE_DOCUMENT_ROOT}>\n    AllowOverride All\n    Require all granted\n</Directory>\n' > /etc/apache2/conf-available/codeanvil.conf \
 && a2enconf codeanvil \
 && sed -ri -e 's/^expose_php = On/expose_php = Off/' "$PHP_INI_DIR/php.ini"
# O rootfs e so de leitura: o pid, o lock e os sockets do Apache vivem em /tmp (tmpfs); o entrypoint cria as pastas.
ENV APACHE_RUN_DIR=/tmp/apache2 APACHE_LOCK_DIR=/tmp/apache2/lock APACHE_PID_FILE=/tmp/apache2/apache2.pid

WORKDIR /var/www/html
COPY --from=vendor --chown=www-data:www-data /app ./
COPY --from=assets --chown=www-data:www-data /app/public/build ./public/build
COPY --chown=www-data:www-data --chmod=0755 docker/entrypoint.sh /usr/local/bin/codeanvil-entrypoint
# public/storage e criado agora: com o rootfs so de leitura o entrypoint nao o poderia criar. storage/ e bootstrap/cache sao tmpfs em runtime (o entrypoint recria as pastas).
RUN mkdir -p storage/app/public storage/framework/cache/data storage/framework/sessions storage/framework/views storage/logs bootstrap/cache \
 && rm -rf public/storage && ln -s /var/www/html/storage/app/public public/storage \
 && chown -R www-data:www-data storage bootstrap/cache

# Prova que o Apache, o PHP e o Laravel arrancaram com a configuracao do site, sem tocar na base de dados: so 2xx e 3xx passam (curl -f falha em 4xx e 5xx).
# O Laravel 10 nao tem /up e um 404 do framework nao prova nada, por isso a sonda e um ficheiro PHP proprio em public/ (o Apache serve-o sem passar pelo router):
# arranca a aplicacao e responde 500 se a APP_KEY nao chegou (segredos por montar). Um 404, um 500, um 503 de manutencao ou nenhuma resposta tornam o contentor unhealthy.
COPY --chmod=0644 <<'PHPPROBE' /var/www/html/public/codeanvil-healthcheck.php
<?php
require __DIR__ . '/../vendor/autoload.php';
$app = require __DIR__ . '/../bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$key = config('app.key');
http_response_code(is_string($key) && $key !== '' ? 200 : 500);
echo is_string($key) && $key !== '' ? 'ok' : 'app key em falta';
PHPPROBE
COPY --chmod=0755 <<'PROBE' /usr/local/bin/codeanvil-healthcheck
#!/bin/sh
exec curl -fsS -o /dev/null --max-time 4 http://127.0.0.1:8080/codeanvil-healthcheck.php
PROBE
HEALTHCHECK --interval=10s --timeout=6s --start-period=30s --retries=3 CMD ["/usr/local/bin/codeanvil-healthcheck"]

USER 33:33
EXPOSE 8080
ENTRYPOINT ["codeanvil-entrypoint"]
CMD ["apache2-foreground"]
