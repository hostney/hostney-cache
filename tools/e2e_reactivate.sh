#!/usr/bin/env bash
# Switching the plugin off and on again (1.3.7), with a real Redis and a real
# Memcached. While it is off, WordPress saves its settings in the database and
# nothing tells the cache; until 1.3.7 the site went back to the old copy as soon
# as the drop-in returned: the plugin was active in the database and off on the
# site, no second click changed that, and every setting changed in between was
# undone.
#
# Run by hand before a release - it needs Docker. Everything it starts is
# removed again.
#
#   bash tools/e2e_reactivate.sh                       # Redis, then Memcached
#   E2E_ENGINE=memcached bash tools/e2e_reactivate.sh  # one of them
#
# Several can run at the same time with different E2E_PORTs.
# E2E_PLUGIN_DIR=<a copy> runs it against another copy (1.3.6 must fail it);
# E2E_PARTS="3 6" runs only those parts (the numbered functions below);
# E2E_KEEP=1 leaves the containers up; E2E_WP_IMAGE / E2E_CLI_BASE pick images;
# E2E_IMAGE uses an image built elsewhere (WordPress, WP-CLI, phpredis, Memcached).

set -uo pipefail

# shellcheck source=tools/e2e/debug_log.sh
. "$(dirname "$0")/e2e/debug_log.sh"
HERE=$(cd "$(dirname "$0")/.." && (pwd -W 2>/dev/null || pwd))
PLUGIN=${E2E_PLUGIN_DIR:-$HERE}
export MSYS_NO_PATHCONV=1

ENGINES=${E2E_ENGINE:-redis memcached}
PARTS=${E2E_PARTS:-1 2 3 4 5 6 7 8 9 10}
PORT=${E2E_PORT:-18196}
NAME="hcon-$PORT"
IMAGE=${E2E_IMAGE:-hostney-cache-e2e/web-caches}
OLD_TAG=v1.3.6
URL="http://localhost:$PORT"
ROOT=/var/www/html
DROPIN=$ROOT/wp-content/object-cache.php
PAGE=$(cygpath -m "$(mktemp)" 2>/dev/null || mktemp)
JAR=$(cygpath -m "$(mktemp)" 2>/dev/null || mktemp)

teardown() {
    docker rm -f -v "$NAME-web" "$NAME-db" "$NAME-redis" "$NAME-memcached" >/dev/null 2>&1 || true
    docker network rm "$NAME" >/dev/null 2>&1 || true
    docker volume rm "$NAME-redis" "$NAME-memcached" >/dev/null 2>&1 || true
}
cleanup() {
    rm -f "$PAGE" "$JAR"
    if [ -n "${E2E_KEEP:-}" ]; then echo "kept: $URL"; return; fi
    teardown
}
trap cleanup EXIT
teardown

failed=0
total=0
check() { # check <ok 0|1> <label>
    total=$((total + 1))
    if [ "$1" = 0 ]; then echo "PASS  $2"; else echo "FAIL  $2"; failed=$((failed + 1)); fi
}
# Exact case: Git Bash's grep -i aborts on WordPress admin pages.
has() { grep -qF -- "$1" "$PAGE"; }
inside() { docker exec -i -u 33:33 "$NAME-web" "$@"; }
# As the platform's worker runs it (HTTP_HOST='.'). Every call is a process of its own.
wpcli() { docker exec -u 33:33 -e HTTP_HOST=. "$NAME-web" wp --path="$ROOT" "$@" 2>/dev/null; }
db() { docker exec -e MYSQL_PWD=wp "$NAME-db" mysql -h127.0.0.1 -uwp -N -e "$1" wp 2>/dev/null; }

# What WordPress believes, asked through its own functions: by WP-CLI, and by a
# visitor of the website (another PHP, with a compiled copy of every file).
cli_state() { wpcli eval 'echo hny_state();'; }
web_state() { curl -s -m 20 "$URL/?hny_state=1"; }
# The website may run the file from before for about two seconds after a change
# (opcache.revalidate_freq), so it gets a few.
web_becomes() { # web_becomes <line>...
    local try line state
    for try in 1 2 3 4 5 6 7 8 9 10 11 12; do
        state=$(web_state)
        for line in "$@"; do grep -qxF -- "$line" <<<"$state" || { sleep 0.5; continue 2; }; done
        return 0
    done
    echo "      the website says: $(tr '\n' ' ' <<<"$state")"
    return 1
}
cli_says() { # cli_says <line>...
    local line state
    state=$(cli_state)
    for line in "$@"; do grep -qxF -- "$line" <<<"$state" || { echo "      WP-CLI says: $(tr '\n' ' ' <<<"$state")"; return 1; }; done
}
saved_list() { db "SELECT option_value FROM wp_options WHERE option_name='active_plugins'"; }

# put_plugin <folder> [version]: the plugin's files, as an update leaves them.
put_plugin() {
    inside sh -c "rm -rf $ROOT/wp-content/plugins/hostney-cache && mkdir $ROOT/wp-content/plugins/hostney-cache && cd $1 && cp -r LICENSE admin hostney-cache.php includes readme.txt $ROOT/wp-content/plugins/hostney-cache/"
    [ -z "${2:-}" ] || inside sed -i "s/define( 'HOSTNEY_CACHE_VERSION', '[^']*' )/define( 'HOSTNEY_CACHE_VERSION', '$2' )/; s/^ \* Version: .*/ * Version: $2/" "$ROOT/wp-content/plugins/hostney-cache/hostney-cache.php"
}
# A clean site: neither plugin nor drop-in nor anything cached, title One.
fresh() {
    inside rm -rf "$DROPIN" "$ROOT/wp-content/plugins/hostney-cache"
    db "UPDATE wp_options SET option_value='a:0:{}' WHERE option_name='active_plugins'; UPDATE wp_options SET option_value='One' WHERE option_name='blogname'; DELETE FROM wp_options WHERE option_name='hostney_cache_dropin_version' OR option_name LIKE '%transient%';"
    empty_cache
}
empty_cache() {
    if [ "$ENGINE" = redis ]; then docker exec "$NAME-redis" redis-cli -s /var/run/redis/redis-www-data.sock FLUSHALL >/dev/null
    else inside php -r '$m = new Memcached(); $m->addServer( "/var/run/memcached/memcached-www-data.sock", 0 ); $m->flush();'; fi
}
restart_web() {
    docker restart -t 1 "$NAME-web" >/dev/null
    for _ in $(seq 1 40); do curl -fs "$URL/?hny_state=1" >/dev/null && return; sleep 0.25; done
}
use_engine() {
    ENGINE=$1
    docker stop -t 1 "$NAME-redis" "$NAME-memcached" >/dev/null 2>&1
    inside rm -f /var/run/redis/redis-www-data.sock /var/run/memcached/memcached-www-data.sock
    docker start "$NAME-$ENGINE" >/dev/null
    for _ in $(seq 1 40); do inside test -S "/var/run/$ENGINE/$ENGINE-www-data.sock" && return 0; sleep 0.25; done
    echo "$ENGINE did not start"; exit 1
}

echo "=== plugin: $PLUGIN (port $PORT)"
[ -n "${E2E_IMAGE:-}" ] || docker build -q -t "$IMAGE" ${E2E_WP_IMAGE:+--build-arg WP_IMAGE="$E2E_WP_IMAGE"} ${E2E_CLI_BASE:+--build-arg CLI_BASE="$E2E_CLI_BASE"} \
    -f "$HERE/tools/e2e/web-caches.Dockerfile" "$HERE/tools/e2e" >/dev/null || { echo "could not build $IMAGE"; exit 1; }
docker network create "$NAME" >/dev/null
docker run -d --name "$NAME-db" --network "$NAME" \
    -e MARIADB_ROOT_PASSWORD=root -e MARIADB_DATABASE=wp -e MARIADB_USER=wp -e MARIADB_PASSWORD=wp mariadb:10.6 >/dev/null
# As root and straight to the server: the images' own user cannot make a socket in the volume.
docker run -d --name "$NAME-redis" --user 0:0 --entrypoint redis-server -v "$NAME-redis:/var/run/redis" redis:7-alpine \
    --port 0 --unixsocket /var/run/redis/redis-www-data.sock --unixsocketperm 777 --save '' --appendonly no >/dev/null
docker run -d --name "$NAME-memcached" --user 0:0 --entrypoint memcached -v "$NAME-memcached:/var/run/memcached" memcached:1.6-alpine \
    -u root -m 64 -s /var/run/memcached/memcached-www-data.sock -a 0777 >/dev/null
docker run -d --name "$NAME-web" --network "$NAME" -p "$PORT:80" --tmpfs /full:size=16k,mode=1777 \
    -e WORDPRESS_DB_HOST="$NAME-db" -e WORDPRESS_DB_USER=wp -e WORDPRESS_DB_PASSWORD=wp -e WORDPRESS_DB_NAME=wp \
    "${E2E_DEBUG_ENV[@]}" -e WORDPRESS_CONFIG_EXTRA="$E2E_DEBUG_EXTRA" \
    -v "$NAME-redis:/var/run/redis" -v "$NAME-memcached:/var/run/memcached" -v "$PLUGIN:/src:ro" "$IMAGE" >/dev/null
docker exec "$NAME-web" chmod 777 /var/run/redis /var/run/memcached
for _ in $(seq 1 90); do docker exec -e MYSQL_PWD=wp "$NAME-db" mysql -h127.0.0.1 -uwp -e 'SELECT 1' wp >/dev/null 2>&1 && break; sleep 1; done
for _ in $(seq 1 90); do curl -fs "$URL/wp-admin/install.php" >/dev/null && break; sleep 1; done
wpcli core install --url="$URL" --title=One --admin_user=admin --admin_password=e2e-pass --admin_email=e2e@example.com --skip-email >/dev/null
[ "$(wpcli option get blogname)" = One ] || { echo "WordPress did not install"; exit 1; }
e2e_debug_canary "$NAME-web"; check $? "the debug log records PHP messages (canary) - the last check reads it"

inside sh -c "mkdir -p $ROOT/wp-content/mu-plugins $ROOT/wp-content/plugins/hny-other && cat > $ROOT/wp-content/plugins/hny-other/hny-other.php" <<'PHP'
<?php
/** Plugin Name: Another plugin */
PHP
inside sh -c "cat > $ROOT/wp-content/mu-plugins/hny-e2e.php" <<'PHP'
<?php
// TEST ONLY.
function hny_state() {
    $active = (array) get_option( 'active_plugins' );
    $cache  = $GLOBALS['wp_object_cache'];
    return sprintf(
        "plugin=%s\nother=%s\ntitle=%s\nengine=%s\ninstallation=%s\nprobe=%s\n",
        in_array( 'hostney-cache/hostney-cache.php', $active, true ) ? 'on' : 'off',
        in_array( 'hny-other/hny-other.php', $active, true ) ? 'on' : 'off',
        get_option( 'blogname' ),
        method_exists( $cache, 'hostney_engine' ) ? $cache->hostney_engine() : 'none',
        defined( 'WP_Object_Cache::INSTALLATION' ) ? WP_Object_Cache::INSTALLATION : '-',
        (string) wp_cache_get( 'hny_probe', 'e2e' )
    );
}
if ( isset( $_GET['hny_state'] ) ) {
    add_action( 'init', function () {
        header( 'Content-Type: text/plain' );
        echo hny_state();
        exit;
    }, 0 );
}
// A visitor who arrives while the plugin is being switched on: its own activation
// code has run, WordPress has not saved the list of active plugins yet.
add_action( 'activate_hostney-cache/hostney-cache.php', function () {
    if ( file_exists( '/tmp/hny-visitor' ) ) {
        file_put_contents( '/tmp/hny-visitor', (string) file_get_contents( 'http://127.0.0.1/?hny_state=1', false,
            stream_context_create( array( 'http' => array( 'header' => 'Host: ' . file_get_contents( '/tmp/hny-host' ) ) ) ) ) );
    }
}, 1000 );
PHP
inside sh -c "printf 'localhost:$PORT' > /tmp/hny-host"

# The release before, and this copy as a zip: what the platform installs.
git -C "$HERE" archive "$OLD_TAG" | docker exec -i -u 33:33 "$NAME-web" sh -c 'mkdir -p /tmp/old && tar x -C /tmp/old'
inside sh -c 'mkdir -p /tmp/zip/hostney-cache && cd /src && cp -r LICENSE admin hostney-cache.php includes readme.txt /tmp/zip/hostney-cache/ && cd /tmp/zip && zip -qr /tmp/hostney-cache.zip hostney-cache'

# 1. Off, two changes, on: the way the panel's worker does it.
part_1() { # off_change_on
fresh; put_plugin /src
wpcli plugin activate hostney-cache >/dev/null
cli_says plugin=on "engine=$ENGINE" title=One; check $? "$ENGINE: switched on, and the cache is in use"
web_becomes plugin=on "engine=$ENGINE" title=One; check $? "$ENGINE: ... on the website too"
wpcli plugin deactivate hostney-cache >/dev/null
if [ "$ENGINE" = redis ]; then
    left=$(docker exec "$NAME-redis" redis-cli -s /var/run/redis/redis-www-data.sock --scan | grep -v '^hostney:' | tr '\n' ' ')
    [ -z "$left" ]; check $? "$ENGINE: switching off leaves nothing of the site in Redis ${left:+(left: $left)}"
fi
cli_says plugin=off engine=none; check $? "$ENGINE: switched off (control)"
wpcli option update blogname Two >/dev/null
wpcli plugin activate hny-other >/dev/null
wpcli plugin activate hostney-cache >/dev/null
cli_says plugin=on "engine=$ENGINE"; check $? "$ENGINE: switched on again: WordPress knows it"
cli_says title=Two other=on; check $? "$ENGINE: ... and what changed in between stays changed"
web_becomes plugin=on title=Two other=on "engine=$ENGINE"; check $? "$ENGINE: ... on the website too"
grep -q hostney-cache <<<"$(saved_list)"; check $? "$ENGINE: the database agrees (control)"
}

# 2. Three times in a row, without a pause.
part_2() { # three_times
fresh; put_plugin /src
wpcli plugin activate hostney-cache >/dev/null
ok=0
for n in 3 4 5; do
    wpcli plugin deactivate hostney-cache >/dev/null; wpcli option update blogname "T$n" >/dev/null; wpcli plugin activate hostney-cache >/dev/null
    cli_says plugin=on "title=T$n" || ok=1
done
[ "$ok" = 0 ] && web_becomes plugin=on title=T5; check $? "$ENGINE: off and on three times in a row"
}

# 3. A visitor arrives half way.
part_3() { # visitor_half_way
fresh; put_plugin /src
inside touch /tmp/hny-visitor
wpcli plugin activate hostney-cache >/dev/null
visitor=$(inside cat /tmp/hny-visitor); inside rm -f /tmp/hny-visitor
grep -qx plugin=off <<<"$visitor" && grep -qx "engine=$ENGINE" <<<"$visitor"; check $? "$ENGINE: a visitor half way has the new file and sees the plugin off (control)"
cli_says plugin=on && web_becomes plugin=on; check $? "$ENGINE: ... and what that visitor cached does not stay"
}

# 4. In wp-admin, with the plugin's own page.
part_4() { # wp_admin
fresh; put_plugin /src
wpcli plugin activate hostney-cache >/dev/null
rm -f "$JAR"
curl -s -c "$JAR" -b "wordpress_test_cookie=WP%20Cookie%20check" --data-urlencode "log=admin" --data-urlencode "pwd=e2e-pass" \
    --data-urlencode "testcookie=1" -o "$PAGE" "$URL/wp-login.php"
fetch() { curl -s -L -b "$JAR" -c "$JAR" -o "$PAGE" "$1"; }
row() { grep -o '<tr class="[^"]*" data-slug="hostney-cache"' "$PAGE" | grep -o 'class="[^"]*"' | head -1; }
press() { # press <activate|deactivate>: the plugin's link on the Plugins page
    local link
    fetch "$URL/wp-admin/plugins.php"
    link=$(grep -o "plugins.php?action=$1&amp;plugin=hostney-cache%2Fhostney-cache.php[^\"]*" "$PAGE" | head -1 | sed 's/&amp;/\&/g')
    [ -n "$link" ] && fetch "$URL/wp-admin/$link"
}
press deactivate; [[ "$(row)" == 'class="inactive'* ]]; check $? "$ENGINE: wp-admin: switched off ($(row))"
wpcli option update blogname Six >/dev/null
press activate; sleep 2.5; fetch "$URL/wp-admin/plugins.php"
[[ "$(row)" == 'class="active'* ]]; check $? "$ENGINE: wp-admin: switched on again ($(row))"
web_becomes plugin=on title=Six "engine=$ENGINE" && cli_says plugin=on title=Six; check $? "$ENGINE: ... and the title changed in between stays"

fetch "$URL/wp-admin/admin.php?page=hostney-cache"
nonce=$(grep -o 'name="_hostney_nonce" value="[^"]*"' "$PAGE" | head -1 | sed 's/.*value="//; s/"$//')
button() { curl -s -L -b "$JAR" -c "$JAR" -o "$PAGE" -e "$URL/wp-admin/" --data-urlencode "action=$1" --data-urlencode "_hostney_nonce=$nonce" "$URL/wp-admin/admin-post.php"; }
button hostney_object_cache_remove_dropin
! inside test -f "$DROPIN" && web_becomes engine=none plugin=on; check $? "$ENGINE: Remove drop-in: gone, the plugin stays on"
wpcli option update blogname Seven >/dev/null
button hostney_object_cache_install_dropin
inside test -f "$DROPIN" && web_becomes title=Seven plugin=on "engine=$ENGINE"; check $? "$ENGINE: Install drop-in: the title changed in between stays"
}

# 5. An update of the plugin rewrites the file and keeps what is cached.
part_5() { # plugin_update
fresh; put_plugin /src
wpcli plugin activate hostney-cache >/dev/null
wpcli eval 'wp_cache_set( "hny_probe", "kept", "e2e" );' >/dev/null
before=$(cli_state | grep installation)
put_plugin /src 9.9.9
wpcli eval '1;' >/dev/null
inside grep -q '@version 9.9.9' "$DROPIN"; check $? "$ENGINE: an update rewrites the drop-in (control)"
cli_says probe=kept "$before" && web_becomes probe=kept; check $? "$ENGINE: ... and keeps what is cached"
}

# 6. A site an older version left like that, updated the way the platform does it.
part_6() { # stuck_site
fresh; put_plugin /tmp/old
wpcli plugin activate hostney-cache >/dev/null; cli_says plugin=on "engine=$ENGINE" >/dev/null
wpcli plugin deactivate hostney-cache >/dev/null
wpcli option update blogname Two >/dev/null; wpcli plugin activate hny-other >/dev/null
wpcli plugin activate hostney-cache >/dev/null
cli_says plugin=off title=One >/dev/null && grep -q hostney-cache <<<"$(saved_list)"; check $? "$ENGINE: $OLD_TAG leaves a site stuck: on in the database, off on the site (control)"
wpcli plugin install /tmp/hostney-cache.zip --force --activate >/dev/null
cli_says plugin=on title=Two other=on "engine=$ENGINE" && web_becomes plugin=on title=Two other=on; check $? "$ENGINE: the update brings it back, with the title and the other plugin"
[ "$(saved_list | grep -o 'hostney-cache/hostney-cache.php' | wc -l)" = 1 ]; check $? "$ENGINE: ... named once in the list of active plugins"
wpcli plugin deactivate hostney-cache >/dev/null; cli_says plugin=off other=on; check $? "$ENGINE: ... so one click switches it off again"
}

# 7. An older version that is in use and fine, updated the same way: nothing is emptied.
part_7() { # update_from_old
fresh; put_plugin /tmp/old
wpcli plugin activate hostney-cache >/dev/null
wpcli eval 'wp_cache_set( "hny_probe", "old", "e2e" );' >/dev/null
wpcli plugin install /tmp/hostney-cache.zip --force --activate >/dev/null; wpcli eval '1;' >/dev/null
cli_says plugin=on probe=old "engine=$ENGINE" installation= && web_becomes plugin=on probe=old; check $? "$ENGINE: updating from $OLD_TAG keeps what is cached"
wpcli plugin deactivate hostney-cache >/dev/null; wpcli option update blogname Two >/dev/null; wpcli plugin activate hostney-cache >/dev/null
cli_says plugin=on probe= title=Two && web_becomes plugin=on title=Two; check $? "$ENGINE: ... and from there on, off and on starts with an empty cache"
}

# 8. A key salt in wp-config.php.
part_8() { # key_salt
fresh; put_plugin /src
wpcli config set WP_CACHE_KEY_SALT 'a salt of its own' >/dev/null
wpcli plugin activate hostney-cache >/dev/null; cli_says plugin=on "engine=$ENGINE" >/dev/null
wpcli plugin deactivate hostney-cache >/dev/null; wpcli option update blogname Salt >/dev/null; wpcli plugin activate hostney-cache >/dev/null
cli_says plugin=on title=Salt && web_becomes plugin=on title=Salt; check $? "$ENGINE: with WP_CACHE_KEY_SALT set: off and on"
wpcli config delete WP_CACHE_KEY_SALT >/dev/null
}

# 9. PHP that does not look whether a file changed (opcache.validate_timestamps=0):
# the website goes on running the drop-in from before, WP-CLI has the new one.
part_9() { # compiled_files
fresh; put_plugin /src
wpcli plugin activate hostney-cache >/dev/null
docker exec "$NAME-web" sh -c 'echo "opcache.validate_timestamps=0" > /usr/local/etc/php/conf.d/zz-hny.ini'
restart_web
sleep 2.5; web_state >/dev/null # old enough to be kept compiled (opcache.file_update_protection)
wpcli plugin deactivate hostney-cache >/dev/null; wpcli option update blogname Eight >/dev/null; wpcli plugin activate hostney-cache >/dev/null
there=$(inside sed -n "s/.*const INSTALLATION = '\([^']*\)'.*/\1/p" "$DROPIN")
web=$(web_state | sed -n 's/^installation=//p')
[ -n "$web" ] && [ "$web" != "$there" ]; check $? "$ENGINE: the website runs the file from before ($web, on disk $there) (control)"
cli_says plugin=on title=Eight && web_becomes plugin=on title=Eight; check $? "$ENGINE: ... and still sees what changed"
wpcli option update blogname Nine >/dev/null; web_becomes title=Nine; check $? "$ENGINE: ... and what WP-CLI changes next"
curl -s "$URL/?hny_state=1" >/dev/null; wpcli cache flush >/dev/null; wpcli option update blogname Ten >/dev/null
web_becomes title=Ten && cli_says title=Ten; check $? "$ENGINE: ... after a flush as well"
docker exec "$NAME-web" rm /usr/local/etc/php/conf.d/zz-hny.ini; restart_web
}

# 10. A disk that is full.
part_10() { # full_disk
fresh; put_plugin /src
wpcli plugin activate hostney-cache >/dev/null
out=$(wpcli eval 'class Hny_Full extends Hostney_Cache_Dropin { public function get_path() { return "/full/object-cache.php"; } }
    file_put_contents( "/full/object-cache.php", "<?php /* Hostney Cache Drop-in */" );
    $r = ( new Hny_Full() )->install( true ); clearstatcache();
    echo $r["success"] ? "installed" : "refused", " ", file_get_contents( "/full/object-cache.php" ), " ", count( scandir( "/full" ) ) - 2;')
[ "$out" = 'refused <?php /* Hostney Cache Drop-in */ 1' ]; check $? "$ENGINE: a full disk: refused, the file that was there is whole, nothing left behind ($out)"
}

for engine in $ENGINES; do
    use_engine "$engine"
    echo "--- $ENGINE"
    for part in $PARTS; do "part_$part"; done
done

log=$(e2e_plugin_messages "$NAME-web")
[ -z "$log" ]; check $? "no PHP warning, notice or error from the plugin"
[ -n "$log" ] && echo "$log" | head -5

echo
echo "$((total - failed))/$total passed ($ENGINES)"
[ "$failed" = 0 ]
