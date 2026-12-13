#!/usr/bin/env bash
# 1.3.5 end to end: a WooCommerce store's visibility change purges every page. "Launch your store" (and putting a store
# back into Coming soon) changes only the options woocommerce_coming_soon / woocommerce_store_pages_only - no post, no
# plugin switch - so before 1.3.5 a cached coming soon page outlived the launch. A real WordPress + WP-CLI running this
# working copy; the rig (tools/e2e/hostney-e2e-rig.php) plays this server's nginx for 127.0.0.1 and logs each purge.
# WooCommerce itself is not needed: the hooks are WordPress's option hooks, the same whoever writes the option.
#
# Run by hand before a release - it needs Docker. Everything it starts is removed again.
#
#   bash tools/e2e_store_visibility.sh
#
# E2E_PLUGIN_DIR=<a copy> runs it against another copy of the plugin (a copy without the hooks must fail the purge
# checks); E2E_KEEP=1 leaves the containers up.

set -uo pipefail

# shellcheck source=tools/e2e/debug_log.sh
. "$(dirname "$0")/e2e/debug_log.sh"
HERE=$(cd "$(dirname "$0")/.." && (pwd -W 2>/dev/null || pwd))
PLUGIN=${E2E_PLUGIN_DIR:-$HERE}
RIG="$HERE/tools/e2e/hostney-e2e-rig.php"
export MSYS_NO_PATHCONV=1

PORT=${E2E_PORT:-18193}
NAME="hcstore-$PORT"
WP_IMAGE=${E2E_WP_IMAGE:-wordpress:php8.3-apache}
CLI_IMAGE=${E2E_CLI_IMAGE:-wordpress:cli}
URL="http://localhost:$PORT"
LOG=/var/www/html/wp-content/hny-rig.log
ERRS=$(cygpath -m "$(mktemp)" 2>/dev/null || mktemp)

EXTRA="$E2E_DEBUG_EXTRA if (!empty(\$_SERVER['HTTP_HOST'])) { define('WP_HOME', 'http://' . \$_SERVER['HTTP_HOST']); define('WP_SITEURL', 'http://' . \$_SERVER['HTTP_HOST']); }"

teardown() {
    docker rm -f "$NAME-wp" "$NAME-db" >/dev/null 2>&1 || true
    docker network rm "$NAME" >/dev/null 2>&1 || true
    docker volume rm "$NAME-html" >/dev/null 2>&1 || true
}
cleanup() {
    rm -f "$ERRS"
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
mounts=(-v "$NAME-html:/var/www/html" -v "$PLUGIN:/var/www/html/wp-content/plugins/hostney-cache:ro" -v "$RIG:/var/www/html/wp-content/mu-plugins/hostney-e2e-rig.php:ro")
db_env=(-e WORDPRESS_DB_HOST="$NAME-db" -e WORDPRESS_DB_USER=wp -e WORDPRESS_DB_PASSWORD=wp -e WORDPRESS_DB_NAME=wp "${E2E_DEBUG_ENV[@]}" -e WORDPRESS_CONFIG_EXTRA="$EXTRA")
wpcli() {
    docker run --rm --network "$NAME" "${mounts[@]}" --user 33:33 "${db_env[@]}" "$CLI_IMAGE" wp "$@" 2>>"$ERRS"
}
wpw() { # WP-CLI the way the platform's worker runs it (api library/wp_cli.js WP_CLI_ENV) - how Hostney's install writes them
    docker run --rm --network "$NAME" "${mounts[@]}" --user 33:33 "${db_env[@]}" -e HTTP_HOST=. "$CLI_IMAGE" wp "$@" 2>>"$ERRS"
}
rig_reset() { docker exec -u 33:33 "$NAME-wp" sh -c ": > $LOG"; }
clears() { docker exec "$NAME-wp" sh -c "cat $LOG 2>/dev/null" | grep -F 'hostney-cache-purge' | grep -cF '"body":"{\"action\":\"clear\"}"'; }

echo "=== $WP_IMAGE + $CLI_IMAGE (port $PORT)"
docker network create "$NAME" >/dev/null
docker run -d --name "$NAME-db" --network "$NAME" \
    -e MARIADB_ROOT_PASSWORD=root -e MARIADB_DATABASE=wp -e MARIADB_USER=wp -e MARIADB_PASSWORD=wp \
    mariadb:10.6 >/dev/null
for _ in $(seq 1 90); do
    docker exec -e MYSQL_PWD=wp "$NAME-db" mysql -h127.0.0.1 -uwp -e 'SELECT 1' wp >/dev/null 2>&1 && break
    sleep 2
done

docker volume create "$NAME-html" >/dev/null
docker run -d --name "$NAME-wp" --network "$NAME" -p "$PORT:80" "${db_env[@]}" "${mounts[@]}" "$WP_IMAGE" >/dev/null
for _ in $(seq 1 90); do
    curl -fs "$URL/wp-admin/install.php" >/dev/null && break
    sleep 2
done

wpcli core install --url="$URL" --title=E2E --admin_user=admin --admin_password=e2e-pass --admin_email=e2e@example.com --skip-email >/dev/null
wpcli plugin activate hostney-cache >/dev/null
wpcli plugin is-active hostney-cache || { echo "hostney-cache did not activate - nothing below would mean anything"; exit 1; }
e2e_debug_canary "$NAME-wp"; check $? "the debug log records PHP messages (canary) - the last check reads it"

# --- the store's options first written (WooCommerce's first wp-admin load / Hostney's install) ---
rig_reset
wpw option add woocommerce_coming_soon yes >/dev/null
[ "$(clears)" = 1 ]; check $? "Coming soon switched on (option added): every page purged ($(clears) clear)"

rig_reset
wpw option update woocommerce_store_pages_only no >/dev/null
[ "$(clears)" = 1 ]; check $? "store pages only written: every page purged ($(clears) clear)"

# --- nothing changed = nothing purged (WordPress skips the hook when the value is the same) ---
rig_reset
wpw option update woocommerce_coming_soon yes >/dev/null
[ "$(clears)" = 0 ]; check $? "the same value written again: nothing purged ($(clears) clear)"

# --- the launch ---
rig_reset
wpw option update woocommerce_coming_soon no >/dev/null
[ "$(clears)" = 1 ]; check $? "Launch your store (coming soon -> no): every page purged ($(clears) clear)"

# --- back into Coming soon, and the option removed ---
rig_reset
wpw option update woocommerce_coming_soon yes >/dev/null
[ "$(clears)" = 1 ]; check $? "back into Coming soon: every page purged ($(clears) clear)"
rig_reset
wpw option delete woocommerce_coming_soon >/dev/null
[ "$(clears)" = 1 ]; check $? "the option deleted: every page purged ($(clears) clear)"

# --- the control: any other option purges nothing ---
rig_reset
wpw option update blogname "Another title" >/dev/null
[ "$(clears)" = 0 ]; check $? "another option (blogname): nothing purged ($(clears) clear)"

log=$(e2e_plugin_messages "$NAME-wp" "$ERRS")
[ -z "$log" ]; check $? "no PHP warning, notice or deprecation from the plugin${log:+: $log}"

echo "--- $((total - failed)) of $total passed"
[ "$failed" = 0 ]
