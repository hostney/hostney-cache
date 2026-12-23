# TEST ONLY, never in the zip: one container that is website, WP-CLI and the
# account's user at once - WordPress on Apache with phpredis and Memcached.
#
# The images WordPress publishes have neither extension, so a cache can only be
# reached from an image like this. www-data (uid 33) has a name here, and that
# name is what the drop-in looks for: /var/run/redis/redis-www-data.sock.
ARG CLI_BASE=wordpress:cli
ARG WP_IMAGE=wordpress:php8.3-apache
FROM ${CLI_BASE} AS cli
FROM ${WP_IMAGE}
COPY --from=cli /usr/local/bin/wp /usr/local/bin/wp
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends libmemcached-dev zlib1g-dev libssl-dev unzip zip >/dev/null \
 && yes '' | pecl install -s redis memcached >/dev/null \
 && docker-php-ext-enable redis memcached \
 && rm -rf /var/lib/apt/lists/*
