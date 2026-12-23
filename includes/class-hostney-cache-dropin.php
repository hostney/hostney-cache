<?php
/**
 * Hostney Cache - object-cache.php drop-in management
 *
 * ⚠ ENGINE-AGNOSTIC ON PURPOSE. There is exactly ONE object-cache.php slot in
 * WordPress, and the file we install into it detects at runtime which engine is
 * actually running. So installing, checking and removing it are not per-engine
 * operations, and in 1.1.0 - where this code lived inside the Memcached class -
 * Memcached nominally owned Redis's drop-in.
 *
 * @package Hostney_Cache
 */

if ( ! defined( 'ABSPATH' ) ) {
    exit;
}

class Hostney_Cache_Dropin {

    /**
     * Marker comment used to recognise a drop-in as ours.
     *
     * ⚠⚠ DO NOT CHANGE THIS STRING, EVER. It is matched against files already
     * on disk at every existing installation. Change it and is_dropin_ours()
     * stops recognising drop-ins this plugin wrote, remove_dropin() starts
     * refusing to remove them, and install_dropin() starts reporting a foreign
     * drop-in on sites whose drop-in we installed ourselves.
     */
    const DROPIN_MARKER = 'Hostney Cache Drop-in';

    /**
     * Replaced with HOSTNEY_CACHE_VERSION as the template is written.
     *
     * A placeholder rather than a literal version in the template, so the plugin
     * constant stays the ONLY place a version is bumped. A hardcoded @version in
     * the .tpl is a second list that has to be kept in step by hand, and the
     * failure is silent: the drop-in claims a version it is not.
     */
    const VERSION_PLACEHOLDER = '{{HOSTNEY_CACHE_VERSION}}';

    /**
     * Replaced with the number of this installation of the file: the drop-in reads
     * only what was cached since then. See WP_Object_Cache::INSTALLATION in the
     * template for what goes wrong without it.
     */
    const INSTALLATION_PLACEHOLDER = '{{HOSTNEY_CACHE_INSTALLATION}}';

    /**
     * Version of the drop-in currently on disk.
     *
     * ⚠ THIS OPTION IS THE CHEAP GUARD, NOT THE TRUTH. maybe_upgrade() runs on
     * every request, and it must not stat and read wp-content/object-cache.php
     * to decide it has nothing to do. One autoloaded option read answers that in
     * the overwhelmingly common case; the file is only opened when this says the
     * versions differ, which is once per plugin upgrade.
     */
    const VERSION_OPTION = 'hostney_cache_dropin_version';

    /** Back-off after a failed rewrite, so a read-only wp-content is not retried every request. */
    const RETRY_TRANSIENT = 'hostney_cache_dropin_retry';

    /** @var bool Whether start_over() already waits for the end of this request. */
    private static $starts_over = false;

    /** Absolute path to the drop-in slot. */
    public function get_path() {
        return WP_CONTENT_DIR . '/object-cache.php';
    }

    public function is_installed() {
        return file_exists( $this->get_path() );
    }

    /**
     * Whether the installed drop-in is ours.
     *
     * Only the first 512 bytes are read: the marker is in the header, and the
     * file is ~20 KB that there is no reason to pull into memory on every admin
     * page load.
     */
    public function is_ours() {
        $path = $this->get_path();
        if ( ! file_exists( $path ) ) {
            return false;
        }

        // phpcs:ignore WordPress.WP.AlternativeFunctions.file_get_contents_file_get_contents -- Reading local plugin file
        $contents = file_get_contents( $path, false, null, 0, 512 );
        return $contents !== false && strpos( $contents, self::DROPIN_MARKER ) !== false;
    }

    /**
     * Version stamped into the installed drop-in, or '' if there is none.
     *
     * ⚠ 2048 BYTES, NOT THE 512 is_ours() USES. is_ours() is called on every
     * admin page load and its marker is on the second line, so a tight window is
     * free there. This stamp sits further down a header that people edit, and
     * coupling it to a byte budget is how it silently stops being found: adding
     * four lines of comment to the template pushed @version past 512 during this
     * very change, which would have shown a permanent, false "update pending"
     * on every site. get_version() runs on the admin page and once per upgrade,
     * never in the hot path, so the extra 1.5 KB costs nothing worth counting.
     *
     * An UNSUBSTITUTED placeholder deliberately fails the numeric match and
     * returns '', which reads as "older than anything" and triggers a rewrite.
     * That is the right direction to fail in - a drop-in whose version cannot be
     * established is exactly the one worth replacing.
     */
    public function get_version() {
        $path = $this->get_path();
        if ( ! file_exists( $path ) ) {
            return '';
        }

        // phpcs:ignore WordPress.WP.AlternativeFunctions.file_get_contents_file_get_contents -- Reading local plugin file
        $contents = file_get_contents( $path, false, null, 0, 2048 );
        if ( $contents === false ) {
            return '';
        }

        if ( ! preg_match( '/@version\s+([0-9]+\.[0-9]+\.[0-9]+)/', $contents, $matches ) ) {
            return '';
        }

        return $matches[1];
    }

    /**
     * The installation number in the drop-in on disk, '' when it has none (written
     * by 1.3.6 or older). Reads the whole file - only an update asks for it.
     */
    private function get_installation() {
        // phpcs:ignore WordPress.WP.AlternativeFunctions.file_get_contents_file_get_contents -- Reading the drop-in
        $contents = @file_get_contents( $this->get_path() );
        if ( ! is_string( $contents ) || ! preg_match( "/const INSTALLATION = '([0-9a-f]{13})';/", $contents, $matches ) ) {
            return '';
        }

        return $matches[1];
    }

    /** The time in microseconds as 13 hexadecimal digits: a later installation always has a higher number. */
    private static function new_installation() {
        return dechex( (int) ( microtime( true ) * 1000000 ) );
    }

    /** Ours AND written by this version of the plugin. */
    public function is_current() {
        return $this->is_ours() && $this->get_version() === HOSTNEY_CACHE_VERSION;
    }

    /**
     * @return string 'installed' | 'outdated' | 'foreign' | 'not_installed'
     */
    public function get_status() {
        if ( ! $this->is_installed() ) {
            return 'not_installed';
        }
        if ( ! $this->is_ours() ) {
            return 'foreign';
        }
        // Not is_current(): it re-runs is_ours(), which we have already answered,
        // and each of these opens the file.
        return $this->get_version() === HOSTNEY_CACHE_VERSION ? 'installed' : 'outdated';
    }

    /**
     * Rewrite a stale drop-in. Runs on every request; does nothing on almost all
     * of them.
     *
     * ⚠⚠ WHY THIS EXISTS. Updating the PLUGIN does not update the DROP-IN, and
     * before 1.2.1 nothing ever did. object-cache.php is written by exactly one
     * code path - the button on the admin page - and none of the automated
     * routes touch it: the Hostney discovery worker `rm -rf`s the plugin
     * directory (so deactivate(), which removes the drop-in, never runs) and
     * then installs and activates, while activate() only checks the PHP version.
     *
     * The result was a site upgraded from 1.1.0 keeping a MEMCACHED-ONLY
     * drop-in. Harmless while the account stayed on Memcached, and silent data
     * loss of the useful kind the moment it switched to Redis: no socket found,
     * fall back to a per-request array, no error, no notice, and a control panel
     * still reporting Redis as on. Raising HOSTNEY_CACHE_MIN_VERSION in the
     * worker upgrades the plugin and does nothing about this.
     *
     * NEVER TOUCHES A FOREIGN DROP-IN. A site running Object Cache Pro or W3
     * Total Cache owns that slot, and replacing it uninvited is worse than
     * anything this function is fixing.
     *
     * NEVER INSTALLS ONE THAT IS NOT THERE - that is activate()'s job, not a
     * per-request one. Creating a file is a deliberate, one-time event and
     * belongs on an explicit hook; this path runs on every request and exists
     * only to repair. Keeping the two apart is what stops a bug here from
     * writing wp-content on a loop.
     *
     * Two concurrent requests can both decide to rewrite. They write identical
     * bytes from the same template, so the race is harmless and not worth a lock.
     *
     * The rewrite does NOT affect the request that performs it - object-cache.php
     * was loaded during bootstrap, long before plugins_loaded. write()
     * invalidates opcache, so the next request gets the new file.
     *
     * ⚠ AN UPDATE KEEPS THE FILE'S INSTALLATION NUMBER, and with it everything the
     * site has cached. The old file was in place until now and saw every change, so
     * there is nothing out of date to leave behind - and a new number here would
     * empty the cache of every site at once with each release.
     */
    public function maybe_upgrade() {
        if ( get_option( self::VERSION_OPTION ) === HOSTNEY_CACHE_VERSION ) {
            return;
        }

        if ( get_transient( self::RETRY_TRANSIENT ) ) {
            return;
        }

        // 'outdated' is exactly "ours, and stale" - the only state to repair.
        // Anything else means there is nothing of ours to fix: record the version
        // so this stops looking until the next plugin upgrade. install() sets it
        // too, so a drop-in added later still lands on the right value.
        if ( $this->get_status() !== 'outdated' ) {
            // ⚠ AUTOLOAD MUST STAY ON (the default). maybe_upgrade() reads this
            // option on EVERY request, so writing it with autoload=false turns
            // the cheap guard this option exists to be into a database query per
            // request on any site without a warm object cache - which includes
            // every site this code is trying to repair.
            update_option( self::VERSION_OPTION, HOSTNEY_CACHE_VERSION );
            return;
        }

        if ( $this->write( $this->get_installation() ) !== '' ) {
            // Back off rather than retrying on every request. wp-content being
            // unwritable is a real state on hardened installs and it does not
            // resolve itself within the hour.
            set_transient( self::RETRY_TRANSIENT, 1, HOUR_IN_SECONDS );
            return;
        }

        $this->record_version();
    }

    /**
     * Install the drop-in, starting with an empty cache for this site.
     *
     * Over our own drop-in too: activate() does that when the plugin was off while
     * the file was still there.
     *
     * @param bool                        $force   Overwrite a foreign drop-in.
     * @param Hostney_Cache_Backend|null  $backend The engine currently running, for the error message only.
     * @return array{success:bool,message:string}
     */
    public function install( $force = false, $backend = null ) {
        // ⚠ NO PER-ENGINE EXTENSION CHECK HERE, unlike 1.1.0, which refused to
        // install unless ext-memcached was loaded. The drop-in probes for BOTH
        // engines at runtime and, if neither answers, steps back to WordPress's
        // own behaviour (in-memory cache, transients in the database - the
        // second half only since 1.3.1, see wp_cache_init() in the drop-in),
        // so installing it is never harmful - and refusing
        // on the wrong engine's extension is exactly how a Redis account would
        // have been blocked from installing a drop-in that supports Redis.
        if ( $backend === null ) {
            // Not fatal, just worth saying plainly: the file will install and do
            // nothing useful until an object cache is enabled in the panel.
            $warning = ' No object cache is running yet - enable one in your Hostney control panel.';
        } else {
            $warning = '';
        }

        if ( $this->is_installed() && ! $this->is_ours() && ! $force ) {
            return array(
                'success' => false,
                'message' => 'Another object cache drop-in is already installed. Use the replace option to overwrite it.',
            );
        }

        $error = $this->write( self::new_installation() );
        if ( $error !== '' ) {
            return array(
                'success' => false,
                'message' => $error,
            );
        }

        $this->record_version();

        if ( ! self::$starts_over ) {
            self::$starts_over = true;
            add_action( 'shutdown', array( $this, 'start_over' ), PHP_INT_MAX );
        }

        return array(
            'success' => true,
            'message' => 'Object cache drop-in installed.' . $warning,
        );
    }

    /**
     * The last thing a request does that installed the drop-in: start with an empty
     * cache once more.
     *
     * ⚠⚠ THIS REQUEST IS NOT USING THE FILE IT INSTALLED. It loaded WordPress before
     * the file was there, so everything it saves after install() reaches the database
     * and nothing tells the cache - and WordPress adds a plugin to the list of active
     * plugins only AFTER the plugin's activation code has run. A visitor arriving in
     * between already has the new drop-in and caches the list without this plugin:
     * on a busy site that alone would leave it switched off again. So whatever was
     * cached before this request is done does not count.
     */
    public function start_over() {
        if ( $this->is_ours() ) {
            $this->write( self::new_installation() );
        }
    }

    /**
     * Write the drop-in from its template.
     *
     * @param string $installation Its number: new_installation() starts with an empty cache, the number of
     *                             the file in place keeps what is cached.
     * @return string '' when it is written, otherwise what went wrong.
     */
    private function write( $installation ) {
        $dest   = $this->get_path();
        $source = HOSTNEY_CACHE_PLUGIN_DIR . 'includes/object-cache-dropin.tpl';

        if ( ! file_exists( $source ) ) {
            return 'Drop-in template not found.';
        }

        // phpcs:ignore WordPress.WP.AlternativeFunctions.file_get_contents_file_get_contents -- Reading local plugin file
        $contents = file_get_contents( $source );
        if ( $contents === false ) {
            return 'Could not read drop-in template.';
        }

        // Stamp the version. This is what lets a later plugin update recognise
        // this file as stale - without it, a drop-in from any version is
        // indistinguishable from a current one, which is the bug 1.2.1 fixes.
        $contents = str_replace(
            array( self::VERSION_PLACEHOLDER, self::INSTALLATION_PLACEHOLDER ),
            array( HOSTNEY_CACHE_VERSION, $installation ),
            $contents
        );

        if ( ! $this->write_whole( $dest, $contents ) ) {
            return 'Could not write object-cache.php. Check file permissions on wp-content/ and the free disk space.';
        }

        // ⚠ LOAD-BEARING. object-cache.php is loaded during WordPress bootstrap,
        // so opcache has the OLD file compiled and would keep serving it for the
        // life of the process. Without this, installing appears to do nothing
        // until the pool recycles.
        $this->forget_compiled( $dest );

        return '';
    }

    /**
     * Remember which version wrote the drop-in.
     *
     * AFTER a confirmed write, never before. Recording the version on a failed
     * write would tell maybe_upgrade() the repair had happened and leave the stale
     * drop-in in place permanently.
     * Autoload left at the default on purpose - see maybe_upgrade().
     */
    private function record_version() {
        update_option( self::VERSION_OPTION, HOSTNEY_CACHE_VERSION );
        delete_transient( self::RETRY_TRANSIENT );
    }

    /**
     * Have PHP drop its compiled copy of a file.
     *
     * Where several sites share one PHP the call is reserved (opcache.restrict_api):
     * it would do nothing there but log a warning. PHP notices the change by itself
     * within seconds.
     */
    private function forget_compiled( $path ) {
        if ( function_exists( 'opcache_invalidate' ) && ! ini_get( 'opcache.restrict_api' ) ) {
            opcache_invalidate( $path, true );
        }
    }

    /**
     * Put $contents at $dest in one step: a temporary file beside it, renamed
     * over it.
     *
     * ⚠ WHY NOT file_put_contents( $dest ). That truncates the file first and
     * writes after, and EVERY request loads object-cache.php while WordPress
     * boots - maybe_upgrade() runs this on a live site after each plugin update.
     * A request starting inside that window loaded an empty file (that request
     * ran with no object cache) or a half-written one (a parse error: one white
     * page). rename() swaps the whole file at once: a request loads the old
     * drop-in or the new one, never a piece.
     *
     * Falls back to writing in place when the temporary file cannot be made -
     * a hardened wp-content the site user cannot create files in, while the
     * drop-in itself stays writable. That is how every install worked before.
     *
     * ⚠⚠ ONLY THEN (1.3.7). A temporary file that could be made but not filled means
     * a full disk or a used-up quota. Writing in place would empty the working
     * drop-in first and then fail as well, and half a PHP file there is a parse error
     * on every page of the site.
     *
     * The temporary name ends in .tmp, never .php: for the moment it exists, a
     * visitor asking for it gets a file, not a script.
     *
     * @return bool
     */
    private function write_whole( $dest, $contents ) {
        $tmp = dirname( $dest ) . '/.object-cache.php.' . wp_generate_password( 12, false ) . '.tmp';

        // phpcs:ignore WordPress.WP.AlternativeFunctions.file_system_operations_file_put_contents -- Writing wp-content drop-in
        $written = @file_put_contents( $tmp, $contents );
        if ( $written === strlen( $contents ) ) {
            // A drop-in that is already there keeps its permissions.
            if ( file_exists( $dest ) ) {
                $mode = @fileperms( $dest );
                if ( $mode !== false ) {
                    // phpcs:ignore WordPress.WP.AlternativeFunctions.file_system_operations_chmod -- Matching the file it replaces
                    @chmod( $tmp, $mode & 0777 );
                }
            }
            // phpcs:ignore WordPress.WP.AlternativeFunctions.rename_rename -- The atomic swap is the point
            if ( @rename( $tmp, $dest ) ) {
                return true;
            }
        }
        if ( file_exists( $tmp ) ) {
            wp_delete_file( $tmp );
            if ( $written !== strlen( $contents ) ) {
                return false;
            }
        }

        // phpcs:ignore WordPress.WP.AlternativeFunctions.file_system_operations_file_put_contents -- Writing wp-content drop-in
        if ( @file_put_contents( $dest, $contents ) === strlen( $contents ) ) {
            return true;
        }

        // It broke off half way - or the file could not be opened at all, and then
        // this cannot open it either. An empty file is as good as none: WordPress
        // uses its own cache.
        if ( file_exists( $dest ) ) {
            // phpcs:ignore WordPress.WP.AlternativeFunctions.file_system_operations_file_put_contents -- Writing wp-content drop-in
            @file_put_contents( $dest, '' );
        }

        return false;
    }

    /**
     * Remove the drop-in, but only if we wrote it.
     *
     * @return array{success:bool,message:string}
     */
    public function remove() {
        if ( ! $this->is_installed() ) {
            return array(
                'success' => false,
                'message' => 'No object cache drop-in is installed.',
            );
        }

        if ( ! $this->is_ours() ) {
            return array(
                'success' => false,
                'message' => 'The installed drop-in was not created by Hostney Cache.',
            );
        }

        $path = $this->get_path();

        // Invalidate BEFORE unlinking: after the file is gone opcache_invalidate
        // has nothing to act on, and the compiled copy would keep serving.
        $this->forget_compiled( $path );

        // phpcs:ignore WordPress.WP.AlternativeFunctions.unlink_unlink -- Removing wp-content drop-in
        if ( ! unlink( $path ) ) {
            return array(
                'success' => false,
                'message' => 'Could not remove object-cache.php. Check file permissions.',
            );
        }

        // ⚠⚠ THE FILE IS GONE, THE OBJECT CACHE THIS REQUEST LOADED FROM IT IS NOT.
        // It has to let go before anything else is saved - the next line, and
        // WordPress's own list of active plugins, which it writes after deactivate()
        // has returned. A drop-in from 1.3.6 or older cannot; what it still writes is
        // out of reach of the next installation.
        if ( isset( $GLOBALS['wp_object_cache'] ) && is_object( $GLOBALS['wp_object_cache'] )
            && method_exists( $GLOBALS['wp_object_cache'], 'hostney_disconnect' ) ) {
            $GLOBALS['wp_object_cache']->hostney_disconnect();
        }

        // The recorded version described a file that no longer exists. Leaving
        // it set is harmless today - maybe_upgrade() checks is_installed()
        // first - but it would be a lie on disk waiting for someone to trust it.
        delete_option( self::VERSION_OPTION );

        return array(
            'success' => true,
            'message' => 'Object cache drop-in removed.',
        );
    }
}
