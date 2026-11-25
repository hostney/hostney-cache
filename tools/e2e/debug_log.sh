# Sourced by the tools/e2e_*.sh scripts - TEST ONLY, never in the zip.
#
# WordPress's debug log for an e2e run, shared by the web container and every
# WP-CLI container, and the check that reads it.
#
# ⚠ WP_DEBUG COMES FROM THE IMAGE'S OWN SWITCH, WORDPRESS_DEBUG. The official
# image's wp-config.php defines WP_DEBUG from it BEFORE it evaluates
# WORDPRESS_CONFIG_EXTRA, so a define('WP_DEBUG', true) in the extra is refused
# and WP_DEBUG stays false: until 2026-11-25 every "no PHP warning, notice or
# error from the plugin" check read a log nothing was ever written to.
#
# The log lives in the shared volume, not /tmp: each WP-CLI call runs in its own
# throwaway container, and what it logged to its own /tmp went with it.
# e2e_debug_canary proves on every run that a PHP message reaches the file.

E2E_DEBUG_LOG=/var/www/html/wp-content/hny-e2e-debug.log
E2E_DEBUG_ENV=(-e WORDPRESS_DEBUG=1)
E2E_DEBUG_EXTRA="define('WP_DEBUG_LOG', '$E2E_DEBUG_LOG'); define('WP_DEBUG_DISPLAY', false);"

# e2e_debug_canary <wp container>
#   Raise a known deprecation through WP-CLI (the caller's wpcli function) and
#   report whether it reached the log. Call it after WordPress is installed.
e2e_debug_canary() {
    wpcli eval 'trigger_error( "hny-e2e-canary", E_USER_DEPRECATED );' >/dev/null 2>&1
    docker exec "$1" sh -c "cat $E2E_DEBUG_LOG 2>/dev/null" | grep -qF 'hny-e2e-canary'
}

# e2e_plugin_messages <wp container> [stderr file]
#   Print the PHP warnings, notices, deprecations and errors raised in the
#   plugin's files: the debug log, plus WP-CLI's stderr when the caller keeps it.
e2e_plugin_messages() {
    {
        docker exec "$1" sh -c "cat $E2E_DEBUG_LOG 2>/dev/null"
        if [ -n "${2:-}" ]; then cat "$2" 2>/dev/null; fi
    } | grep -iE 'PHP (Warning|Fatal|Notice|Deprecated|Parse)|^(Warning|Fatal error|Deprecated|Notice):' | grep -i hostney-cache || true
}
