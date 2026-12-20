#!/usr/bin/env bash
# Multisite (1.3.6): what reaches past one site of a network - the one
# wp-content/object-cache.php of the whole network, a flush of the install or
# the account, the account's keyspace - is a NETWORK administrator's. Until 1.3.6
# every handler asked manage_options alone, which every subsite administrator
# holds, and deactivating the plugin on one subsite removed the network's drop-in.
#
# A real subdirectory network running this working copy. A multisite network
# refuses a host with a port, so requests go to the web container from inside it
# (curl --resolve ms.e2e.test:80:127.0.0.1) - nothing is published on the host.
#
# Run by hand before a release - it needs Docker. Everything it starts is
# removed again.
#
#   bash tools/e2e_multisite.sh
#
# E2E_PLUGIN_DIR=<a copy> runs it against another copy (1.3.5 must fail it);
# E2E_KEEP=1 leaves the containers up; E2E_WP_IMAGE / E2E_CLI_IMAGE pick images.

set -uo pipefail

# shellcheck source=tools/e2e/debug_log.sh
. "$(dirname "$0")/e2e/debug_log.sh"
HERE=$(cd "$(dirname "$0")/.." && (pwd -W 2>/dev/null || pwd))
PLUGIN=${E2E_PLUGIN_DIR:-$HERE}
export MSYS_NO_PATHCONV=1

NAME="hcms-${E2E_PORT:-18193}"
WP_IMAGE=${E2E_WP_IMAGE:-wordpress:php8.3-apache}
CLI_IMAGE=${E2E_CLI_IMAGE:-wordpress:cli}
HOST=ms.e2e.test
SITE="http://$HOST"
PAGE=$(cygpath -m "$(mktemp)" 2>/dev/null || mktemp)
DROPIN=/var/www/html/wp-content/object-cache.php
NETWORK_ONLY='only a network administrator can change the object cache'

teardown() {
    docker rm -f "$NAME-wp" "$NAME-db" >/dev/null 2>&1 || true
    docker network rm "$NAME" >/dev/null 2>&1 || true
    docker volume rm "$NAME-html" >/dev/null 2>&1 || true
}
cleanup() {
    rm -f "$PAGE"
    if [ -n "${E2E_KEEP:-}" ]; then echo "kept: $NAME-wp"; return; fi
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
# Exact case: Git Bash's grep -i aborts on these pages, and an aborted grep in a
# "! has" check would pass for the wrong reason.
has() { grep -qF -- "$1" "$PAGE"; }
db_env=(-e WORDPRESS_DB_HOST="$NAME-db" -e WORDPRESS_DB_USER=wp -e WORDPRESS_DB_PASSWORD=wp -e WORDPRESS_DB_NAME=wp "${E2E_DEBUG_ENV[@]}" -e WORDPRESS_CONFIG_EXTRA="$E2E_DEBUG_EXTRA")
wpcli() {
    docker run --rm --network "$NAME" -v "$NAME-html:/var/www/html" --user 33:33 \
        -v "$PLUGIN:/var/www/html/wp-content/plugins/hostney-cache:ro" "${db_env[@]}" "$CLI_IMAGE" wp "$@"
}
# web <who> <curl args...>: a request as <who> (admin | sub), its body into $PAGE.
web() {
    local who=$1
    shift
    docker exec "$NAME-wp" curl -s --resolve "$HOST:80:127.0.0.1" -b "/tmp/$who.jar" -c "/tmp/$who.jar" "$@" >"$PAGE"
}
login() { # login <who> <user>
    docker exec "$NAME-wp" curl -s --resolve "$HOST:80:127.0.0.1" -c "/tmp/$1.jar" -b "wordpress_test_cookie=WP%20Cookie%20check" \
        --data-urlencode "log=$2" --data-urlencode "pwd=e2e-pass" --data-urlencode "testcookie=1" -o /dev/null "$SITE/wp-login.php"
}
# nonce <who> <user id> <action>: the nonce WordPress issues that session - so a
# refusal below is the handler's, never a missing or wrong nonce's.
nonce() {
    local token
    token=$(docker exec "$NAME-wp" sh -c "awk '\$6 ~ /^wordpress_logged_in_/ {print \$7}' /tmp/$1.jar | head -1" | sed 's/%7C/|/gi' | cut -d'|' -f3)
    wpcli eval "echo substr( wp_hash( wp_nonce_tick( '$3' ) . '|$3|$2|$token', 'nonce' ), -12, 10 );"
}
dropin_ours() { docker exec "$NAME-wp" sh -c "head -c 400 $DROPIN 2>/dev/null" | grep -qF "Hostney Cache Drop-in"; }
inode() { docker exec "$NAME-wp" stat -c %i "$DROPIN" 2>/dev/null; }

echo "=== $WP_IMAGE, subdirectory network $HOST"
docker network create "$NAME" >/dev/null
docker run -d --name "$NAME-db" --network "$NAME" \
    -e MARIADB_ROOT_PASSWORD=root -e MARIADB_DATABASE=wp -e MARIADB_USER=wp -e MARIADB_PASSWORD=wp \
    mariadb:10.6 >/dev/null
for _ in $(seq 1 90); do
    docker exec -e MYSQL_PWD=wp "$NAME-db" mysql -h127.0.0.1 -uwp -e 'SELECT 1' wp >/dev/null 2>&1 && break
    sleep 2
done
docker volume create "$NAME-html" >/dev/null
docker run -d --name "$NAME-wp" --network "$NAME" "${db_env[@]}" -v "$NAME-html:/var/www/html" \
    -v "$PLUGIN:/var/www/html/wp-content/plugins/hostney-cache:ro" "$WP_IMAGE" >/dev/null
for _ in $(seq 1 90); do
    docker exec "$NAME-wp" sh -c 'test -f /var/www/html/wp-config.php' && \
        docker exec "$NAME-wp" curl -fs --resolve "$HOST:80:127.0.0.1" -o /dev/null "$SITE/wp-admin/install.php" && break
    sleep 2
done

wpcli core multisite-install --url="$SITE" --title=E2E --admin_user=admin --admin_password=e2e-pass \
    --admin_email=e2e@example.com --skip-email >/dev/null || { echo "the network did not install"; exit 1; }
# The subdirectory network's rewrite rules (WordPress prints them at network setup).
printf '%s\n' 'RewriteEngine On' 'RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]' 'RewriteBase /' \
    'RewriteRule ^index\.php$ - [L]' 'RewriteRule ^([_0-9a-zA-Z-]+/)?wp-admin$ $1wp-admin/ [R=301,L]' \
    'RewriteCond %{REQUEST_FILENAME} -f [OR]' 'RewriteCond %{REQUEST_FILENAME} -d' 'RewriteRule ^ - [L]' \
    'RewriteRule ^([_0-9a-zA-Z-]+/)?(wp-(content|admin|includes).*) $2 [L]' \
    'RewriteRule ^([_0-9a-zA-Z-]+/)?(.*\.php)$ $2 [L]' 'RewriteRule . index.php [L]' \
    | docker exec -i -u 33:33 "$NAME-wp" sh -c 'cat > /var/www/html/.htaccess'
wpcli site create --slug=site2 --title=Site2 --url="$SITE" >/dev/null
wpcli user create subadmin sub@example.com --user_pass=e2e-pass --url="$SITE" >/dev/null
wpcli user set-role subadmin administrator --url="$SITE/site2/" >/dev/null
SUB_ID=$(wpcli user get subadmin --field=ID --url="$SITE")
ADMIN_ID=$(wpcli user get admin --field=ID --url="$SITE")
e2e_debug_canary "$NAME-wp"; check $? "the debug log records PHP messages (canary) - the last check reads it"
[ "$(wpcli eval 'echo is_multisite() ? "network" : "single";' --url="$SITE")" = network ]; check $? "a multisite network, with a subsite administrator who is not a network administrator"

# --- network activation (WP-CLI, no user = the platform) installs the drop-in ---
out=$(wpcli plugin activate hostney-cache --network --url="$SITE" 2>&1)
# Without the plugin active nothing below means anything (a busy Docker once
# failed this step and every later check failed for that reason alone).
wpcli plugin is-active hostney-cache --network --url="$SITE" || { echo "hostney-cache did not activate network-wide: $out"; exit 1; }
dropin_ours; check $? "network activation installs the drop-in (control)"

login sub subadmin
login admin admin
web sub "$SITE/site2/wp-admin/"
has "Dashboard"; check $? "the subsite administrator is signed in to their site"

# --- the subsite administrator is refused, with valid nonces ---
DN=$(nonce sub "$SUB_ID" hostney_dropin_action)
AN=$(nonce sub "$SUB_ID" hostney_cache_nonce)
before=$(inode)
web sub -e "$SITE/site2/wp-admin/" --data-urlencode "action=hostney_object_cache_remove_dropin" --data-urlencode "_hostney_nonce=$DN" "$SITE/site2/wp-admin/admin-post.php"
has "$NETWORK_ONLY" && dropin_ours; check $? "subsite admin: Remove drop-in refused, the drop-in stays"
web sub -e "$SITE/site2/wp-admin/" --data-urlencode "action=hostney_object_cache_install_dropin" --data-urlencode "force=1" --data-urlencode "_hostney_nonce=$DN" "$SITE/site2/wp-admin/admin-post.php"
has "$NETWORK_ONLY" && [ "$before" = "$(inode)" ]; check $? "subsite admin: Replace drop-in refused, the file untouched"
for action in hostney_object_cache_flush hostney_object_cache_flush_account hostney_object_cache_keyspace; do
    web sub --data-urlencode "action=$action" --data-urlencode "nonce=$AN" --data-urlencode "confirmed=1" "$SITE/site2/wp-admin/admin-ajax.php"
    has '"success":false' && has "$NETWORK_ONLY"; check $? "subsite admin: $action refused"
done

# --- a foreign drop-in: the banner is for whoever can act on it ---
printf '<?php\n/**\n * Plugin Name: Other Cache Drop-In\n */\n' | docker exec -i -u 33:33 "$NAME-wp" sh -c "cat > $DROPIN"
web sub "$SITE/site2/wp-admin/"
! has "is not Hostney Cache's"; check $? "subsite admin: no foreign drop-in banner (nothing there they may do)"
web sub -e "$SITE/site2/wp-admin/" --data-urlencode "action=hostney_object_cache_keep_foreign_dropin" --data-urlencode "_hostney_nonce=$DN" "$SITE/site2/wp-admin/admin-post.php"
has "$NETWORK_ONLY"; check $? "subsite admin: Keep this drop-in refused"
web admin "$SITE/wp-admin/"
has "is not Hostney Cache's"; check $? "network admin: the banner (control)"

# --- the network administrator may (control) ---
ADN=$(nonce admin "$ADMIN_ID" hostney_dropin_action)
web admin -e "$SITE/wp-admin/" --data-urlencode "action=hostney_object_cache_install_dropin" --data-urlencode "force=1" --data-urlencode "_hostney_nonce=$ADN" "$SITE/wp-admin/admin-post.php"
dropin_ours; check $? "network admin: Replace drop-in works"
web admin -e "$SITE/wp-admin/" --data-urlencode "action=hostney_object_cache_remove_dropin" --data-urlencode "_hostney_nonce=$ADN" "$SITE/wp-admin/admin-post.php"
! docker exec "$NAME-wp" test -e "$DROPIN"; check $? "network admin: Remove drop-in works"

# --- activation and deactivation on one subsite ---
wpcli plugin deactivate hostney-cache --network --url="$SITE" >/dev/null
wpcli plugin activate hostney-cache --url="$SITE/site2/" --user=subadmin >/dev/null
! docker exec "$NAME-wp" test -e "$DROPIN"; check $? "activated on one subsite by its administrator: no network drop-in installed"
wpcli eval '( new Hostney_Cache_Dropin() )->install();' --url="$SITE/site2/" >/dev/null
dropin_ours || { echo "could not put the drop-in back for the next checks"; exit 1; }
wpcli plugin deactivate hostney-cache --url="$SITE/site2/" --user=subadmin >/dev/null
dropin_ours; check $? "deactivated on one subsite by its administrator: the network's drop-in stays"
wpcli plugin activate hostney-cache --url="$SITE/site2/" --user=admin >/dev/null
wpcli plugin deactivate hostney-cache --url="$SITE/site2/" --user=admin >/dev/null
! docker exec "$NAME-wp" test -e "$DROPIN"; check $? "deactivated by a network administrator: the drop-in goes (control)"
wpcli plugin activate hostney-cache --url="$SITE" >/dev/null
dropin_ours; check $? "activated by WP-CLI with no user (the platform): installs the drop-in"

log=$(e2e_plugin_messages "$NAME-wp")
[ -z "$log" ]; check $? "no PHP warning, notice or error from the plugin"
[ -n "$log" ] && echo "$log" | head -5

echo
echo "$((total - failed))/$total passed (multisite, $WP_IMAGE)"
[ "$failed" = 0 ]
