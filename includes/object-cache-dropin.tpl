<?php
/**
 * Hostney Cache Drop-in — WordPress Object Cache
 *
 * This file is managed by the Hostney Cache plugin.
 * Do not edit it directly — changes will be overwritten on the next update.
 *
 * Supports Redis (ext-redis) and Memcached (ext-memcached). The backend is
 * chosen AT RUNTIME by probing for each engine's socket, so switching engines
 * in the Hostney control panel needs no change here and no action on the site.
 *
 * @version {{HOSTNEY_CACHE_VERSION}}
 *
 * ⚠⚠ THE @version LINE ABOVE MUST STAY NEAR THE TOP OF THIS FILE, and nothing
 * long may be inserted above it. Hostney_Cache_Dropin::get_version() reads only
 * the first bytes of the installed drop-in rather than pulling ~20 KB into
 * memory, so a header that grows past that window makes the version unreadable
 * - and an unreadable version reads as "stale", which puts a permanent and
 * false "update pending" warning on the admin page of every site. This was
 * caught exactly once, by adding four lines of comment here.
 *
 * ⚠ The placeholder is substituted as this file is written. Do not replace it
 * with a literal version: the plugin constant is the only place a version is
 * bumped, and a hardcoded one here would silently drift out of step with it.
 */

/* Hostney Cache Drop-in */

if ( ! defined( 'ABSPATH' ) ) {
    exit;
}

/**
 * Initialise the object cache.
 *
 * ⚠⚠ NO ENGINE ANSWERING = TELL WORDPRESS THIS IS NOT AN EXTERNAL CACHE.
 * WordPress marks the object cache external the moment this file defines
 * wp_cache_init(), and an external cache is where it keeps TRANSIENTS - in the
 * cache only, never in the database. The fallback below is a per-request
 * array, so until 1.3.1 every transient on a site with no Redis or Memcached
 * running lasted exactly one request. WP-Cron's lock (doing_cron) is a
 * transient: wp-cron.php found it missing and exited without running
 * anything, every time, so NO scheduled task ran on those sites - and with the
 * lock never holding, every page view that reached PHP spawned another cron
 * request. Login lockouts, API caches and everything else built on transients
 * broke the same way, with no error anywhere.
 *
 * With the flag off, transients go to the options table exactly as on a site
 * with no drop-in; the wp_cache_* calls still land here, in memory.
 *
 * ⚠⚠ NEVER FLIP IT HERE ON MULTISITE. ms-settings.php starts the object cache
 * a second time, and with the flag already off that call require()s core's
 * cache.php, which declares wp_cache_init() again - a fatal error on every
 * page. ms_loaded fires straight after that second start.
 */
function wp_cache_init() {
    $GLOBALS['wp_object_cache'] = new WP_Object_Cache();

    if ( $GLOBALS['wp_object_cache']->hostney_engine() !== '' ) {
        return;
    }

    if ( function_exists( 'is_multisite' ) && is_multisite() ) {
        add_action( 'ms_loaded', 'hostney_object_cache_not_external', 0 );
    } else {
        hostney_object_cache_not_external();
    }
}

/**
 * No engine is answering this request: WordPress keeps transients in the
 * database, as it does with no drop-in at all. See wp_cache_init().
 */
function hostney_object_cache_not_external() {
    wp_using_ext_object_cache( false );
}

/**
 * Retrieve a cached value.
 */
function wp_cache_get( $key, $group = 'default', $force = false, &$found = null ) {
    return $GLOBALS['wp_object_cache']->get( $key, $group, $force, $found );
}

/**
 * Store a value in the cache.
 */
function wp_cache_set( $key, $data, $group = 'default', $expire = 0 ) {
    return $GLOBALS['wp_object_cache']->set( $key, $data, $group, $expire );
}

/**
 * Add a value only if it does not already exist.
 */
function wp_cache_add( $key, $data, $group = 'default', $expire = 0 ) {
    return $GLOBALS['wp_object_cache']->add( $key, $data, $group, $expire );
}

/**
 * Replace a value only if it already exists.
 */
function wp_cache_replace( $key, $data, $group = 'default', $expire = 0 ) {
    return $GLOBALS['wp_object_cache']->replace( $key, $data, $group, $expire );
}

/**
 * Delete a cached value.
 */
function wp_cache_delete( $key, $group = 'default' ) {
    return $GLOBALS['wp_object_cache']->delete( $key, $group );
}

/**
 * Increment a numeric value.
 */
function wp_cache_incr( $key, $offset = 1, $group = 'default' ) {
    return $GLOBALS['wp_object_cache']->incr( $key, $offset, $group );
}

/**
 * Decrement a numeric value.
 */
function wp_cache_decr( $key, $offset = 1, $group = 'default' ) {
    return $GLOBALS['wp_object_cache']->decr( $key, $offset, $group );
}

/**
 * Flush the entire cache.
 */
function wp_cache_flush() {
    return $GLOBALS['wp_object_cache']->flush();
}

/**
 * Close the connection.
 */
function wp_cache_close() {
    return true;
}

/**
 * Register global cache groups.
 */
function wp_cache_add_global_groups( $groups ) {
    $GLOBALS['wp_object_cache']->add_global_groups( $groups );
}

/**
 * Register non-persistent cache groups (kept in local memory only).
 */
function wp_cache_add_non_persistent_groups( $groups ) {
    $GLOBALS['wp_object_cache']->add_non_persistent_groups( $groups );
}

/**
 * Switch the cache to a different blog (multisite).
 */
function wp_cache_switch_to_blog( $blog_id ) {
    $GLOBALS['wp_object_cache']->switch_to_blog( $blog_id );
}

/**
 * Retrieve multiple cached values at once.
 */
function wp_cache_get_multiple( $keys, $group = 'default', $force = false ) {
    return $GLOBALS['wp_object_cache']->get_multiple( $keys, $group, $force );
}

/**
 * Delete multiple cached values at once.
 */
function wp_cache_delete_multiple( $keys, $group = 'default' ) {
    return $GLOBALS['wp_object_cache']->delete_multiple( $keys, $group );
}

/**
 * Flush the cache for one group.
 */
function wp_cache_flush_group( $group ) {
    return $GLOBALS['wp_object_cache']->flush_group( $group );
}

/**
 * Check whether a feature is supported.
 */
function wp_cache_supports( $feature ) {
    return $GLOBALS['wp_object_cache']->supports( $feature );
}

/**
 * WordPress Object Cache backed by Redis or Memcached.
 *
 * ═══════════════════════════════════════════════════════════════════════════
 * SELF-CONTAINED. This file is loaded during WordPress bootstrap, long before
 * plugins exist, so it must not depend on the Hostney Cache plugin being active
 * or even installed. Everything it needs is in this file.
 * ═══════════════════════════════════════════════════════════════════════════
 *
 * THE BACKEND IS CHOSEN PER REQUEST, by probing for a socket. That is the whole
 * point of the 1.2.0 rewrite: an account that switches from Memcached to Redis
 * in the control panel needs no plugin action, no re-install and no drop-in
 * rewrite. The next PHP request finds the new socket and connects.
 *
 * Falls back to a non-persistent in-memory array when neither engine answers,
 * and then tells WordPress it is NOT an external cache (wp_cache_init()), so
 * transients go to the database. Only both together are what WordPress does
 * with no drop-in at all: the array alone lost every transient after one
 * request, and WP-Cron with them.
 */
class WP_Object_Cache {

    /**
     * When the plugin put this file here, in microseconds, as 13 hexadecimal
     * digits. '' in a file that replaced one written by 1.3.6 or older.
     *
     * ⚠⚠ IT DECIDES WHICH KEYS THIS FILE MAY READ (enter_keyspace()): only what was
     * cached since it was installed. While the file is gone, WordPress saves its
     * settings in the database and nothing tells the cache, so whatever is still in
     * there is out of date. Until 1.3.7 a new file simply read it again: switching
     * the plugin off and on left it active in the database but off on the site, along
     * with every other setting changed in between - and a second click changed
     * nothing, because WordPress leaves the cache alone when the database already
     * holds the value it is asked to save.
     *
     * ⚠ EVERY INSTALLATION GETS A NEW ONE, AN UPDATE KEEPS IT. The file was there all
     * the time then, so what is cached is right and an update empties nobody's
     * cache. Hostney_Cache_Dropin writes it in.
     */
    const INSTALLATION = '{{HOSTNEY_CACHE_INSTALLATION}}';

    /** The key under which this site's newest installation is written down (enter_keyspace()). */
    const NEWEST_KEY = 'newest-installation';

    /** @var Redis|Memcached|null */
    private $client = null;

    /** @var string '' | 'redis' | 'memcached' */
    private $engine = '';

    /** @var bool Whether a persistent backend is connected */
    private $connected = false;

    /** @var array In-memory cache. Always used for non-persistent groups, and the whole cache when no backend answers. */
    private $cache = array();

    /** @var array Non-persistent groups — never sent to the backend */
    private $non_persistent_groups = array();

    /** @var array Global groups — not prefixed with the blog ID */
    private $global_groups = array();

    /** @var string Key prefix that isolates this site's keys from every other site on the account */
    private $key_prefix = '';

    /** @var string What every key starts with: the prefix, then the installation it was cached under */
    private $key_start = '';

    /** @var string Current blog prefix */
    private $blog_prefix = '';

    /** @var int */
    public $cache_hits = 0;

    /** @var int */
    public $cache_misses = 0;

    /**
     * How many times a Redis counter change is tried when another request
     * changes the same key between our read and our write (see
     * redis_change_counter()). Each try is a few round trips on a local socket.
     */
    const COUNTER_ATTEMPTS = 10;

    /**
     * A counter change inside Redis (see redis_change_counter()). KEYS[1] = the
     * key, ARGV[1] = the offset. Answers {0} for a missing key, {1, "<new>"}
     * when it changed a stored integer, {2} for anything else (the caller then
     * takes the WATCH way). Keeps the key's expiry; never below 0.
     *
     * ⚠ ONLY `i:<n>;` - EXACTLY THE BYTES PHP's serialize() WRITES FOR AN INT, and
     * what it writes back must stay that, or the next get() cannot unserialize
     * it. At most 15 digits: Lua 5.1 numbers are doubles, exact to 2^53. The new
     * value goes back as a STRING so nothing rounds it on the way out.
     */
    const COUNTER_SCRIPT = <<<'LUA'
local v = redis.call('GET', KEYS[1])
if not v then return {0} end
local digits = string.match(v, '^i:(%-?%d+);$')
if not digits or string.len(digits) > 15 then return {2} end
local n = tonumber(digits) + tonumber(ARGV[1])
if n < 0 then n = 0 end
local s = string.format('%d', n)
local ttl = redis.call('PTTL', KEYS[1])
if ttl > 0 then
  redis.call('SET', KEYS[1], 'i:' .. s .. ';', 'PX', ttl)
else
  redis.call('SET', KEYS[1], 'i:' .. s .. ';')
end
return {1, s}
LUA;

    /** Keys asked for per SCAN round trip when wp_cache_flush() clears this install's keys. */
    const FLUSH_SCAN_COUNT = 500;

    /**
     * How many keys of the whole account wp_cache_flush() may walk past before
     * it gives up on clearing only this install's keys and empties the
     * instance instead (see redis_flush_own_keys()). HOSTNEY_CACHE_FLUSH_SCAN_LIMIT
     * in wp-config.php overrides it.
     */
    const FLUSH_SCAN_MAX_KEYS = 250000;

    public function __construct() {
        global $blog_id;

        $this->key_prefix  = substr( md5( $this->site_salt() ), 0, 12 ) . ':';
        $this->key_start   = $this->key_prefix;
        $this->blog_prefix = ( function_exists( 'is_multisite' ) && is_multisite() ? (int) $blog_id : 1 ) . ':';

        $this->connect();
    }

    /**
     * The string that makes this site's keys its own.
     *
     * ⚠⚠ THERE IS ONE REDIS (AND ONE MEMCACHED) PER LINUX ACCOUNT, NOT PER SITE.
     * Both socket paths are built from the account username - see connect() -
     * so EVERY domain on an account shares one instance and one database. This
     * prefix is the ONLY thing keeping their keyspaces apart, which makes it a
     * correctness boundary rather than a tidiness one.
     *
     * ⚠⚠ IT USED TO BE md5($table_prefix) ALONE, AND THAT IS NOT UNIQUE PER
     * SITE. Two WordPress installs on one account both using the default `wp_`
     * hash to the same value, so they shared every key. The visible failure is
     * a WHITE SCREEN WITH NO ERROR: the second site reads the first site's
     * cached `alloptions`, so `template` and `stylesheet` name a theme that is
     * not installed there, the template loader finds no file to include, and
     * WordPress returns an empty 200. Nothing is logged, because nothing went
     * wrong from PHP's point of view. Deactivating the plugin removes the
     * drop-in, options come from the database again and the site returns -
     * which makes the plugin look like the culprit rather than the collision.
     * (Hostney pins WP_HOME/WP_SITEURL per request from the Host header, so not
     * even a redirect to the other domain gives it away.)
     *
     * DB_NAME is the discriminator that actually matters here - every Hostney
     * site gets its own database. ABSPATH covers the case it cannot: two
     * installs sharing one database, which is exactly what $table_prefix was
     * reaching for. $table_prefix stays in for the same reason. All three are
     * cheap; a wrong answer here is silent cross-site data bleed, so this is not
     * the place to be minimal.
     *
     * ⚠ CHANGING THIS SALT INVALIDATES EVERY EXISTING KEY. That is a cold cache
     * on the next request, not an outage, and it is the intended effect of the
     * upgrade: keys written under the colliding prefix are not trustworthy and
     * must not be read back.
     *
     * WP_CACHE_KEY_SALT is honoured first because it is the de-facto convention
     * across object cache drop-ins, and it is the escape hatch for anyone who
     * needs two installs to deliberately SHARE a cache.
     */
    private function site_salt() {
        if ( defined( 'WP_CACHE_KEY_SALT' ) && WP_CACHE_KEY_SALT !== '' ) {
            return (string) WP_CACHE_KEY_SALT;
        }

        global $table_prefix;

        // wp-settings.php globalises $table_prefix and starts the object cache
        // in that order, so it is set by the time this runs. Cast anyway: an
        // unset one would make md5('') the prefix for every site on the box,
        // i.e. the exact collision this function exists to prevent.
        return implode(
            '|',
            array(
                defined( 'DB_NAME' ) ? (string) DB_NAME : '',
                defined( 'ABSPATH' ) ? (string) ABSPATH : '',
                (string) $table_prefix,
            )
        );
    }

    /**
     * Probe for a backend and connect to the first one that answers.
     *
     * ⚠ REDIS IS TRIED FIRST, AND THE SAME ORDER IS IN THE PLUGIN
     * (Hostney_Cache_Object_Cache::__construct). The two must agree, or the
     * admin page reports one engine while the site caches into the other.
     *
     * Accounts run exactly one engine, so the order should never decide
     * anything. It matters only in the seconds during a switch when both
     * sockets can exist.
     */
    private function connect() {
        $username = $this->detect_username();
        if ( $username === '' ) {
            return;
        }

        if ( $this->connect_redis( '/var/run/redis/redis-' . $username . '.sock' ) ) {
            return;
        }

        $this->connect_memcached( '/var/run/memcached/memcached-' . $username . '.sock' );
    }

    /**
     * The Linux account PHP runs as. Both socket paths are derived from it.
     */
    private function detect_username() {
        if ( function_exists( 'posix_geteuid' ) && function_exists( 'posix_getpwuid' ) ) {
            $info = posix_getpwuid( posix_geteuid() );
            if ( $info && ! empty( $info['name'] ) ) {
                return $info['name'];
            }
        }

        $name = get_current_user();
        return is_string( $name ) ? $name : '';
    }

    /**
     * @return bool True when connected.
     */
    private function connect_redis( $socket ) {
        if ( ! extension_loaded( 'redis' ) || ! file_exists( $socket ) ) {
            return false;
        }

        try {
            $redis = new Redis();

            // Port 0 means "the first argument is a unix socket".
            // ⚠ THE TIMEOUT IS IN SECONDS HERE. The Memcached extension below
            // wants milliseconds for the same idea. 0.5s is generous for a
            // socket on the same box, and short enough that a dead cache costs
            // half a second rather than hanging the page.
            if ( ! @$redis->connect( $socket, 0, 0.5 ) ) {
                return false;
            }

            // Store PHP-serialized values, so objects and arrays survive the
            // round trip. Without this phpredis stores everything as a string
            // and every cached array comes back as "Array".
            $redis->setOption( Redis::OPT_SERIALIZER, Redis::SERIALIZER_PHP );

            // The first question does two jobs. It asks which keys are current,
            // and any answer shows that a server is there: a socket that accepts
            // a connection is not a server that answers. false alone means
            // "nothing written down yet"; an error leaves its text behind.
            $newest = @$redis->get( $this->key_prefix . self::NEWEST_KEY );
            if ( $newest === false && $redis->getLastError() !== null ) {
                return false;
            }

            $this->client    = $redis;
            $this->engine    = 'redis';
            $this->connected = true;
            $this->enter_keyspace( $newest );
            return true;
        } catch ( Exception $e ) {
            // phpredis THROWS on connection failure rather than returning
            // false, so this is the ordinary "not running" path. An uncaught
            // exception here would be a fatal error during bootstrap, i.e. a
            // white screen on every page of the site.
            return false;
        }
    }

    /**
     * @return bool True when connected.
     */
    private function connect_memcached( $socket ) {
        if ( ! extension_loaded( 'memcached' ) || ! file_exists( $socket ) ) {
            return false;
        }

        $mc = new Memcached( 'hostney_object_cache' );

        // The persistent-id constructor reuses a pooled server list, so adding
        // the server again on every request would grow the pool without bound.
        $servers = $mc->getServerList();
        if ( empty( $servers ) ) {
            $mc->setOption( Memcached::OPT_CONNECT_TIMEOUT, 500 );   // milliseconds
            $mc->setOption( Memcached::OPT_SEND_TIMEOUT, 1000000 );  // microseconds
            $mc->setOption( Memcached::OPT_RECV_TIMEOUT, 1000000 );  // microseconds
            $mc->setOption( Memcached::OPT_SERIALIZER, Memcached::SERIALIZER_PHP );
            $mc->setOption( Memcached::OPT_COMPRESSION, true );
            $mc->addServer( $socket, 0 );
        }

        // Which keys are current - and proof that a server answers, as with Redis.
        $newest = @$mc->get( $this->key_prefix . self::NEWEST_KEY );
        if ( ! in_array( $mc->getResultCode(), array( Memcached::RES_SUCCESS, Memcached::RES_NOTFOUND ), true ) ) {
            return false;
        }

        $this->client    = $mc;
        $this->engine    = 'memcached';
        $this->connected = true;
        $this->enter_keyspace( $newest );
        return true;
    }

    /**
     * Use only what was cached since this site's drop-in was last installed (see
     * INSTALLATION). Everything older stays where it is and is never read again;
     * the engine drops it when it needs the room.
     *
     * ⚠⚠ THE NEWEST INSTALLATION DECIDES, NOT THIS FILE'S OWN. Two copies of the
     * file can be at work at once: PHP keeps a compiled copy, and goes on running the
     * old one for a few seconds after the file changed - or until PHP restarts, on a
     * site whose opcache.validate_timestamps is off - while WP-CLI reads the new one
     * straight away. And two installs can share a cache on purpose
     * (WP_CACHE_KEY_SALT). Each under its own keys would never hear what the other
     * one saved, so the number is written down in the engine and the higher one wins.
     *
     * @param mixed $newest the number the engine holds, false when it holds none
     */
    private function enter_keyspace( $newest ) {
        if ( ! is_string( $newest ) || ! preg_match( '/^[0-9a-f]{13}$/', $newest ) ) {
            $newest = '';
        }

        // Always 13 digits, so comparing the text compares the numbers.
        if ( strlen( self::INSTALLATION ) === 13 && strcmp( self::INSTALLATION, $newest ) > 0 ) {
            $newest = self::INSTALLATION;
            $this->backend_set( $this->key_prefix . self::NEWEST_KEY, $newest, 0 );
        }

        $this->key_start = $this->key_prefix . ( $newest === '' ? '' : $newest . ':' );
    }

    /**
     * Let go of Redis or Memcached for the rest of this request.
     *
     * ⚠⚠ THE PLUGIN CALLS THIS THE MOMENT IT HAS REMOVED THIS FILE
     * (Hostney_Cache_Dropin::remove()). Removing a file does not unload it: this
     * object goes on answering until the request ends, and WordPress saves its list
     * of active plugins AFTER a plugin's own deactivation code has run. Until 1.3.7
     * that put the site's settings straight back into the cache that had just been
     * cleared for good.
     *
     * What this request has already read stays in memory, and its transients go to
     * the database from here on - as in every request after it.
     */
    public function hostney_disconnect() {
        $this->client    = null;
        $this->engine    = '';
        $this->connected = false;

        hostney_object_cache_not_external();
    }

    /* ── Backend primitives ──────────────────────────────────────────────
       The only four places this class knows which engine it is talking to.
       Everything below them is engine-agnostic.
       ──────────────────────────────────────────────────────────────────── */

    /**
     * @param mixed $found Set to true/false so a legitimately cached `false`
     *                     is not mistaken for a miss. That distinction is the
     *                     reason this returns via a reference rather than
     *                     returning false for both cases.
     */
    private function backend_get( $key, &$found ) {
        $found = false;
        if ( ! $this->connected ) {
            return false;
        }

        if ( $this->engine === 'redis' ) {
            try {
                $value = $this->client->get( $key );
            } catch ( Exception $e ) {
                return false;
            }
            // phpredis returns false for a missing key AND for a stored false.
            // exists() is the only way to tell them apart.
            if ( $value === false ) {
                try {
                    if ( ! $this->client->exists( $key ) ) {
                        return false;
                    }
                } catch ( Exception $e ) {
                    return false;
                }
            }
            $found = true;
            return $value;
        }

        $value = $this->client->get( $key );
        if ( $this->client->getResultCode() !== Memcached::RES_SUCCESS ) {
            return false;
        }
        $found = true;
        return $value;
    }

    private function backend_set( $key, $data, $expire ) {
        if ( ! $this->connected ) {
            return true;
        }

        $expire = max( 0, (int) $expire );

        if ( $this->engine === 'redis' ) {
            try {
                // setex refuses a TTL of 0; a zero expiry means "no expiry",
                // which is plain set.
                return $expire > 0
                    ? (bool) $this->client->setex( $key, $expire, $data )
                    : (bool) $this->client->set( $key, $data );
            } catch ( Exception $e ) {
                return false;
            }
        }

        return $this->client->set( $key, $data, $expire );
    }

    private function backend_add( $key, $data, $expire ) {
        if ( ! $this->connected ) {
            return true;
        }

        $expire = max( 0, (int) $expire );

        if ( $this->engine === 'redis' ) {
            try {
                // NX makes this atomic; a get-then-set would race.
                $options = array( 'nx' );
                if ( $expire > 0 ) {
                    $options['ex'] = $expire;
                }
                return (bool) $this->client->set( $key, $data, $options );
            } catch ( Exception $e ) {
                return false;
            }
        }

        return $this->client->add( $key, $data, $expire );
    }

    private function backend_replace( $key, $data, $expire ) {
        if ( ! $this->connected ) {
            return false;
        }

        $expire = max( 0, (int) $expire );

        if ( $this->engine === 'redis' ) {
            try {
                $options = array( 'xx' );
                if ( $expire > 0 ) {
                    $options['ex'] = $expire;
                }
                return (bool) $this->client->set( $key, $data, $options );
            } catch ( Exception $e ) {
                return false;
            }
        }

        return $this->client->replace( $key, $data, $expire );
    }

    private function backend_delete( $key ) {
        if ( ! $this->connected ) {
            return true;
        }

        if ( $this->engine === 'redis' ) {
            try {
                // A key that was already gone is a successful delete as far as
                // the caller is concerned.
                $this->client->del( $key );
                return true;
            } catch ( Exception $e ) {
                return false;
            }
        }

        $result = $this->client->delete( $key );
        return $result || $this->client->getResultCode() === Memcached::RES_NOTFOUND;
    }

    /* ── WordPress object cache API ──────────────────────────────────── */

    private function build_key( $key, $group = 'default' ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $prefix = $this->key_start;

        if ( ! isset( $this->global_groups[ $group ] ) ) {
            $prefix .= $this->blog_prefix;
        }

        return $prefix . $group . ':' . $key;
    }

    private function is_non_persistent( $group ) {
        return isset( $this->non_persistent_groups[ $group ] );
    }

    public function get( $key, $group = 'default', $force = false, &$found = null ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $cache_key = $this->build_key( $key, $group );

        // ⚠ $force = "skip this request's copy, ask the backend". With NO backend (nothing
        // connected: the per-request fallback) this request's array IS the cache, and
        // WordPress's own WP_Object_Cache ignores $force there. Answering "not found" left
        // every option deleted in the request reading back: delete_option() reloads
        // alloptions with wp_load_alloptions( true ) and re-adds a fresh copy with
        // wp_cache_add(), which never overwrites the stale one (1.3.4 - wp-cron.php's lock
        // read back after it was released, so the warmer's cron kick stood down).
        if ( ( ! $force || ! $this->connected ) && array_key_exists( $cache_key, $this->cache ) ) {
            $found = true;
            $this->cache_hits++;
            return is_object( $this->cache[ $cache_key ] ) ? clone $this->cache[ $cache_key ] : $this->cache[ $cache_key ];
        }

        if ( $this->is_non_persistent( $group ) ) {
            $found = array_key_exists( $cache_key, $this->cache );
            if ( $found ) {
                $this->cache_hits++;
                return is_object( $this->cache[ $cache_key ] ) ? clone $this->cache[ $cache_key ] : $this->cache[ $cache_key ];
            }
            $this->cache_misses++;
            return false;
        }

        $backend_found = false;
        $value         = $this->backend_get( $cache_key, $backend_found );

        if ( $backend_found ) {
            $found = true;
            $this->cache_hits++;
            $this->cache[ $cache_key ] = $value;
            return is_object( $value ) ? clone $value : $value;
        }

        $found = false;
        $this->cache_misses++;
        return false;
    }

    public function get_multiple( $keys, $group = 'default', $force = false ) {
        $results = array();
        foreach ( $keys as $key ) {
            $results[ $key ] = $this->get( $key, $group, $force );
        }
        return $results;
    }

    public function set( $key, $data, $group = 'default', $expire = 0 ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $cache_key = $this->build_key( $key, $group );

        if ( is_object( $data ) ) {
            $data = clone $data;
        }

        $this->cache[ $cache_key ] = $data;

        if ( $this->is_non_persistent( $group ) ) {
            return true;
        }

        return $this->backend_set( $cache_key, $data, $expire );
    }

    public function add( $key, $data, $group = 'default', $expire = 0 ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $cache_key = $this->build_key( $key, $group );

        if ( array_key_exists( $cache_key, $this->cache ) ) {
            return false;
        }

        if ( $this->is_non_persistent( $group ) || ! $this->connected ) {
            $this->cache[ $cache_key ] = is_object( $data ) ? clone $data : $data;
            return true;
        }

        $result = $this->backend_add( $cache_key, $data, $expire );
        if ( $result ) {
            $this->cache[ $cache_key ] = is_object( $data ) ? clone $data : $data;
        }

        return $result;
    }

    public function replace( $key, $data, $group = 'default', $expire = 0 ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $cache_key = $this->build_key( $key, $group );

        if ( $this->is_non_persistent( $group ) || ! $this->connected ) {
            if ( ! array_key_exists( $cache_key, $this->cache ) ) {
                return false;
            }
            $this->cache[ $cache_key ] = is_object( $data ) ? clone $data : $data;
            return true;
        }

        $result = $this->backend_replace( $cache_key, $data, $expire );
        if ( $result ) {
            $this->cache[ $cache_key ] = is_object( $data ) ? clone $data : $data;
        }

        return $result;
    }

    public function delete( $key, $group = 'default' ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $cache_key = $this->build_key( $key, $group );

        unset( $this->cache[ $cache_key ] );

        if ( $this->is_non_persistent( $group ) ) {
            return true;
        }

        return $this->backend_delete( $cache_key );
    }

    public function delete_multiple( $keys, $group = 'default' ) {
        $results = array();
        foreach ( $keys as $key ) {
            $results[ $key ] = $this->delete( $key, $group );
        }
        return $results;
    }

    public function incr( $key, $offset = 1, $group = 'default' ) {
        return $this->change_counter( $key, (int) $offset, $group );
    }

    public function decr( $key, $offset = 1, $group = 'default' ) {
        return $this->change_counter( $key, - (int) $offset, $group );
    }

    /**
     * wp_cache_incr() / wp_cache_decr(), on WordPress's own rules
     * (WP_Object_Cache::incr / decr in core): a key that does not exist answers
     * false; a key that exists holding something that is not a number (null,
     * false, a word, an array) is set to 0 and THEN counted - it answers 1 for
     * +1, never false; a float keeps its fraction (1.5 + 1 = 2.5) - core never
     * casts the stored value, only the offset; the result never goes below 0.
     * Checked case by case against core 7.2's own class (Redis, the no-engine
     * fallback, and a fresh client reading the stored value back): identical.
     *
     * @param string $key
     * @param int    $offset positive to count up, negative to count down
     * @param string $group
     * @return int|float|false the new value, false when the key does not exist
     */
    private function change_counter( $key, $offset, $group ) {
        if ( empty( $group ) ) {
            $group = 'default';
        }

        $cache_key = $this->build_key( $key, $group );

        if ( $this->is_non_persistent( $group ) || ! $this->connected ) {
            if ( ! array_key_exists( $cache_key, $this->cache ) ) {
                return false;
            }
            $this->cache[ $cache_key ] = self::counter_after( $this->cache[ $cache_key ], $offset );
            return $this->cache[ $cache_key ];
        }

        $result = $this->engine === 'redis'
            ? $this->redis_change_counter( $cache_key, $offset )
            : $this->memcached_change_counter( $cache_key, $offset );

        if ( $result !== false ) {
            $this->cache[ $cache_key ] = $result;
        }

        return $result;
    }

    /** A counter's value after a change, the way WordPress's own cache works it out. */
    private static function counter_after( $value, $offset ) {
        $value = ( is_numeric( $value ) ? $value : 0 ) + $offset;
        return $value < 0 ? 0 : $value;
    }

    /**
     * Change a counter in Redis: read it, work out the new value, write it back -
     * atomically (WATCH + MULTI), keeping the key's expiry.
     *
     * ⚠⚠ NEVER INCRBY. Every value this class writes is PHP-serialized
     * (OPT_SERIALIZER): a counter set to 5 is stored as the bytes `i:5;`, and
     * Redis refuses INCRBY on those. Until 1.3.6 incr() switched the serializer
     * off and called INCRBY, so it answered false for every counter WordPress
     * code had written with wp_cache_set() or wp_cache_add() - no counter worked
     * on Redis at all, while Memcached and the no-engine fallback counted fine.
     * Switching the serializer back before a write (to "fix" the format) would
     * not help either: the next INCRBY meets the serialized bytes again.
     *
     * The value is read and written THROUGH the serializer, like every other
     * value: a fresh request reads an int back, not a string. A raw integer some
     * older code left behind reads as a numeric string and still counts.
     *
     * Two ways, the first one nearly always: COUNTER_SCRIPT changes a stored
     * integer (`i:<n>;`, what the serializer writes for an int) inside Redis in
     * one round trip - atomic, so it never loses a race. Anything else (a float,
     * a numeric string, a value that is not a number, a server refusing
     * scripts) goes the WATCH way, which retries when another request changed
     * the key in between: under eight processes hammering one key that alone
     * gave up on 1 change in 60.
     *
     * @return int|float|false
     */
    private function redis_change_counter( $cache_key, $offset ) {
        try {
            $done = $this->client->eval( self::COUNTER_SCRIPT, array( $cache_key, (string) $offset ), 1 );
            if ( is_array( $done ) && isset( $done[0] ) ) {
                if ( (int) $done[0] === 0 ) {
                    return false;
                }
                if ( (int) $done[0] === 1 && isset( $done[1] ) ) {
                    return (int) $done[1];
                }
            }
        } catch ( Exception $e ) {
            // Scripts refused, or the script failed: the WATCH way below.
        }

        try {
            for ( $attempt = 0; $attempt < self::COUNTER_ATTEMPTS; $attempt++ ) {
                if ( $attempt > 0 ) {
                    // Lost a race: step aside a moment, longer each time, so the
                    // requests contending for the key stop colliding in step.
                    usleep( mt_rand( 100, 500 ) * $attempt );
                }
                $this->client->watch( $cache_key );

                $current = $this->client->get( $cache_key );
                if ( $current === false && ! $this->client->exists( $cache_key ) ) {
                    $this->client->unwatch();
                    return false;
                }

                // -1 = no expiry, -2 = gone since the read (WATCH sees that too).
                $ttl  = (int) $this->client->pttl( $cache_key );
                $next = self::counter_after( $current, $offset );

                $this->client->multi();
                if ( $ttl > 0 ) {
                    $this->client->set( $cache_key, $next, array( 'px' => $ttl ) );
                } else {
                    $this->client->set( $cache_key, $next );
                }
                $done = $this->client->exec();

                // An aborted EXEC (the key changed after WATCH) answers false or
                // null depending on the phpredis version: read it again.
                if ( is_array( $done ) && ! empty( $done[0] ) ) {
                    return $next;
                }
            }
        } catch ( Exception $e ) {
            // Never leave the connection inside a transaction or a WATCH: every
            // later call of this request would queue instead of running.
            try {
                $this->client->discard();
            } catch ( Exception $ignored ) {
                // Not in a transaction.
            }
            try {
                $this->client->unwatch();
            } catch ( Exception $ignored ) {
                // Nothing watched.
            }
        }

        return false;
    }

    /**
     * Memcached counts natively. Its increment takes no negative offset, so a
     * decrement goes to decrement() (which stops at 0 by itself). A value that
     * is not a number fails there, where WordPress's own cache would count it as
     * 0: an accepted difference - Memcached has no atomic read-and-replace a
     * counter could use without a CAS loop per PHP extension version.
     */
    private function memcached_change_counter( $cache_key, $offset ) {
        return $offset < 0
            ? $this->client->decrement( $cache_key, - $offset )
            : $this->client->increment( $cache_key, $offset );
    }

    /**
     * wp_cache_flush(): empty the cache.
     *
     * ⚠⚠ ON REDIS, THIS INSTALL'S KEYS ONLY (1.3.6). There is ONE Redis per
     * hosting account, shared by every site on it, and flushDB empties all of
     * them. WordPress itself calls wp_cache_flush() twice in every database
     * upgrade (wp_upgrade()), as do plenty of plugins on a settings save - so
     * each of those, on any one site, dropped every other site's cache on the
     * account. The keys under this install's prefix are what wp_cache_flush()
     * means; the rest belong to other installs.
     *
     * ⚠⚠ BUT A FLUSH THAT CANNOT FINISH FALLS BACK TO flushDB - the opposite of
     * Hostney_Cache_Object_Cache::flush_site(), which refuses to widen, and both
     * are right. That one is a person asking to clear one site; telling them it
     * worked while clearing everyone would be a lie. This one is WordPress asking
     * for its cache to be empty, usually because what is cached no longer matches
     * the database. Leaving some of this install's keys behind would serve stale
     * data; emptying the neighbours too is only a cold cache for them, and was
     * what every flush did before.
     *
     * Memcached cannot list keys by prefix: there, a flush stays account-wide.
     */
    public function flush() {
        $this->cache = array();

        if ( ! $this->connected ) {
            return true;
        }

        if ( $this->engine === 'redis' ) {
            return $this->redis_flush_own_keys();
        }

        return $this->client->flush();
    }

    /**
     * Delete every key under this install's prefix, walking the account's
     * keyspace with SCAN (never KEYS: KEYS blocks an instance serving other live
     * sites for the whole walk).
     *
     * ⚠ SCAN_NORETRY, AND THE LOOP COMPARES WITH false. Without retry, a round
     * trip whose slice of the keyspace matched nothing answers an EMPTY array -
     * normal mid-walk. A truthiness loop would stop there with keys left behind.
     * NORETRY rather than RETRY because the rounds are what the limit counts:
     * with RETRY phpredis loops inside one call through any number of rounds.
     */
    private function redis_flush_own_keys() {
        // 12 hex characters and a colon (site_salt() -> md5): no glob
        // metacharacter can reach the MATCH pattern. Anything else = no scoped
        // flush.
        if ( ! preg_match( '/^[0-9a-f]{12}:$/', $this->key_prefix ) ) {
            return $this->redis_flush_everything();
        }

        $limit = defined( 'HOSTNEY_CACHE_FLUSH_SCAN_LIMIT' ) ? max( 1, (int) HOSTNEY_CACHE_FLUSH_SCAN_LIMIT ) : self::FLUSH_SCAN_MAX_KEYS;

        try {
            if ( defined( 'Redis::OPT_SCAN' ) && defined( 'Redis::SCAN_NORETRY' ) ) {
                $this->client->setOption( Redis::OPT_SCAN, Redis::SCAN_NORETRY );
            }

            $walked   = 0;
            $iterator = null;
            while ( ( $keys = $this->client->scan( $iterator, $this->key_prefix . '*', self::FLUSH_SCAN_COUNT ) ) !== false ) {
                if ( ! empty( $keys ) ) {
                    $this->delete_keys( $keys );
                }

                // Each round looks at about FLUSH_SCAN_COUNT keys of the whole
                // account, whatever it matched.
                $walked += self::FLUSH_SCAN_COUNT;
                if ( $walked >= $limit ) {
                    return $this->redis_flush_everything();
                }
            }

            return true;
        } catch ( Exception $e ) {
            return $this->redis_flush_everything();
        }
    }

    /**
     * Remove a batch of keys: UNLINK where the server has it (the memory is
     * freed on a background thread), DEL otherwise.
     */
    private function delete_keys( array $keys ) {
        if ( method_exists( $this->client, 'unlink' ) ) {
            $removed = $this->client->unlink( $keys );
            if ( $removed !== false ) {
                return;
            }
        }
        $this->client->del( $keys );
    }

    /** The whole instance: every site on the account. See flush(). */
    private function redis_flush_everything() {
        try {
            // flushDB, not flushAll: the instance is configured with a single
            // database, so they are equivalent today and flushDB stays correct
            // if that ever changes.
            return (bool) $this->client->flushDB();
        } catch ( Exception $e ) {
            return false;
        }
    }

    /**
     * Flush one cache group.
     *
     * ⚠ THIS ONLY CLEARS THE IN-PROCESS ARRAY. Neither engine can delete by
     * prefix without walking the keyspace, which is not something to do on a
     * cache serving a live site.
     *
     * supports('flush_group') therefore returns FALSE — see the note there.
     * This method stays because WordPress may still call it, and clearing the
     * local copy is strictly better than doing nothing.
     */
    public function flush_group( $group ) {
        if ( empty( $group ) ) {
            return false;
        }

        $prefix = $this->build_key( '', $group );
        foreach ( array_keys( $this->cache ) as $cached_key ) {
            if ( strpos( $cached_key, $prefix ) === 0 ) {
                unset( $this->cache[ $cached_key ] );
            }
        }

        return false;
    }

    public function add_global_groups( $groups ) {
        foreach ( (array) $groups as $group ) {
            $this->global_groups[ $group ] = true;
        }
    }

    public function add_non_persistent_groups( $groups ) {
        foreach ( (array) $groups as $group ) {
            $this->non_persistent_groups[ $group ] = true;
        }
    }

    public function switch_to_blog( $blog_id ) {
        $this->blog_prefix = (int) $blog_id . ':';
    }

    /**
     * ⚠ flush_group NOW REPORTS FALSE. It reported true through 1.1.0 while
     * only clearing the in-process array, which is worse than not supporting it:
     * WordPress takes a true here as a promise that a group flush really
     * invalidates persistent entries, and skips its own fallback. Anything
     * relying on that promise was reading stale data from the cache for the rest
     * of the entry's TTL.
     *
     * Doing it properly needs a per-group version counter folded into build_key.
     * That is a change to the hottest path in WordPress and belongs in its own
     * release, not bundled with the engine switch.
     */
    public function supports( $feature ) {
        switch ( $feature ) {
            case 'get_multiple':
            case 'delete_multiple':
                return true;
            case 'flush_group':
                return false;
            default:
                return false;
        }
    }

    /** Which engine is serving, for the plugin's admin page and for debugging. */
    public function hostney_engine() {
        return $this->connected ? $this->engine : '';
    }

    /**
     * This site's key prefix, including the trailing colon.
     *
     * ⚠⚠ THE PLUGIN MUST READ THE PREFIX FROM HERE AND NEVER RECOMPUTE IT.
     * The salt lives in site_salt() in this file and nowhere else. A second
     * implementation in the plugin would be a copy that has to be kept in step
     * by hand, and the failure is silent in the worst possible way: the plugin
     * would register the wrong prefix in the account registry, then "flush this
     * site" would scan for keys that do not exist while the site's real keys
     * sat untouched - reporting success and doing nothing.
     *
     * Returned unconditionally, not gated on $this->connected. The prefix is a
     * property of the SITE, not of the connection, and the registry and the
     * admin page both want it even when no engine is answering.
     *
     * The installation that follows it in a key (enter_keyspace()) is left out on
     * purpose: the prefix alone finds everything this site ever cached, whichever
     * installation of the file wrote it.
     */
    public function hostney_key_prefix() {
        return $this->key_prefix;
    }

    /**
     * Debug output. WordPress core calls this from wp_cache_stats().
     */
    public function stats() {
        echo '<p>';
        echo '<strong>Cache hits:</strong> ' . esc_html( $this->cache_hits ) . '<br />';
        echo '<strong>Cache misses:</strong> ' . esc_html( $this->cache_misses ) . '<br />';
        echo '<strong>Backend:</strong> ' . ( $this->connected ? esc_html( $this->engine ) : 'none (in-memory only)' ) . '<br />';
        echo '</p>';
    }
}
