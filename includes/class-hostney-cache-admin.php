<?php
/**
 * Hostney Cache - Admin UI
 *
 * Top-level admin menu page, post editor meta box, and AJAX handlers.
 */

if ( ! defined( 'ABSPATH' ) ) {
    exit;
}

class Hostney_Cache_Admin {

    /**
     * The Plugin Name of the foreign drop-in the site chose to keep. Stored by
     * NAME, not by file hash: the other plugin rewrites its file on every update
     * of its own, and the choice is about which plugin owns the slot. A drop-in
     * from a different plugin brings the banner back.
     */
    const KEPT_FOREIGN_DROPIN_OPTION = 'hostney_cache_kept_foreign_dropin';

    /** @var Hostney_Cache_Purger */
    private $purger;

    /** @var Hostney_Cache_Object_Cache */
    private $object_cache;

    /** @var Hostney_Cache_Warmer */
    private $warmer;

    public function __construct( Hostney_Cache_Purger $purger, Hostney_Cache_Object_Cache $object_cache, Hostney_Cache_Warmer $warmer ) {
        $this->purger       = $purger;
        $this->object_cache = $object_cache;
        $this->warmer       = $warmer;

        add_action( 'admin_menu', array( $this, 'add_admin_menu' ) );
        add_action( 'admin_enqueue_scripts', array( $this, 'enqueue_admin_scripts' ) );
        add_action( 'add_meta_boxes', array( $this, 'add_meta_boxes' ) );

        // AJAX handlers — nginx cache
        add_action( 'wp_ajax_hostney_cache_purge_all', array( $this, 'ajax_purge_all' ) );
        add_action( 'wp_ajax_hostney_cache_purge_post', array( $this, 'ajax_purge_post' ) );
        add_action( 'wp_ajax_hostney_cache_clear_log', array( $this, 'ajax_clear_log' ) );

        // AJAX handlers — flush and pre-fetch
        add_action( 'wp_ajax_hostney_cache_warm_start', array( $this, 'ajax_warm_start' ) );
        add_action( 'wp_ajax_hostney_cache_warm_status', array( $this, 'ajax_warm_status' ) );
        add_action( 'wp_ajax_hostney_cache_warm_stop', array( $this, 'ajax_warm_stop' ) );

        // AJAX handler — object cache flush (whichever engine is running)
        //
        // ⚠ RENAMED FROM hostney_memcached_flush IN 1.2.0, and admin/js/cache.js
        // was changed in the same commit. Both sides are in this plugin, so
        // nothing external breaks - but they must move together, and a stale
        // browser cache during the upgrade will simply get "Bad Request" from
        // admin-ajax until it reloads.
        // ⚠ THIS ACTION NOW MEANS "THIS SITE ONLY". It used to flush the whole
        // instance, i.e. every site on the account. Repointing the EXISTING name
        // at the narrower operation is deliberate: a browser holding cached JS
        // from an older version keeps working, and what it does is the safe half
        // of what it used to do. Adding the scoped call under a new name and
        // leaving this one account-wide would have had exactly the reverse
        // property.
        add_action( 'wp_ajax_hostney_object_cache_flush', array( $this, 'ajax_object_cache_flush_site' ) );
        add_action( 'wp_ajax_hostney_object_cache_flush_account', array( $this, 'ajax_object_cache_flush_account' ) );
        add_action( 'wp_ajax_hostney_object_cache_keyspace', array( $this, 'ajax_object_cache_keyspace' ) );

        // AJAX handlers - tuning settings and database cleanup (1.3.0)
        add_action( 'wp_ajax_hostney_cache_save_settings', array( $this, 'ajax_save_settings' ) );
        add_action( 'wp_ajax_hostney_cache_cleanup_counts', array( $this, 'ajax_cleanup_counts' ) );
        add_action( 'wp_ajax_hostney_cache_cleanup_run', array( $this, 'ajax_cleanup_run' ) );

        // Form POST handlers — drop-in (redirect-based, not AJAX)
        add_action( 'admin_post_hostney_object_cache_install_dropin', array( $this, 'handle_install_dropin' ) );
        add_action( 'admin_post_hostney_object_cache_remove_dropin', array( $this, 'handle_remove_dropin' ) );
        add_action( 'admin_post_hostney_object_cache_keep_foreign_dropin', array( $this, 'handle_keep_foreign_dropin' ) );

        // Another plugin's object-cache.php in the one drop-in slot (1.3.2).
        add_action( 'admin_notices', array( $this, 'render_foreign_dropin_notice' ) );
    }

    /**
     * Banner: another plugin's object-cache.php holds the drop-in slot.
     *
     * WHY (2026-10-19). A site migrated in with Redis Object Cache on its defaults
     * (127.0.0.1:6379) kept its object cache in the SERVER's own Valkey - the one
     * holding every queue of the hosting worker - and each of its cache flushes
     * emptied those queues. The server refuses that connection now, so a drop-in
     * like that simply has no cache. Either way the site is not using its
     * account's own Redis / Memcached, and nothing said so: the cache page shows
     * the drop-in row only while an engine runs, and only on its own page.
     *
     * Shown on the Dashboard, the Plugins screen and this plugin's page, to
     * people who can act on it - never on every admin screen. "Keep this
     * drop-in" quiets the first two for THAT plugin's drop-in, because a site
     * deliberately running, say, Object Cache Pro against its account socket is
     * legitimate. This plugin's own page always shows it.
     */
    public function render_foreign_dropin_notice() {
        if ( ! current_user_can( 'manage_options' ) || ! function_exists( 'get_current_screen' ) ) {
            return;
        }

        // Every button here acts on the network's one drop-in: nothing to offer
        // a subsite administrator (Hostney_Cache_Object_Cache::may_act_beyond_this_site).
        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            return;
        }

        $screen    = get_current_screen();
        $screen_id = $screen ? $screen->id : '';
        $own_page  = ( $screen_id === 'toplevel_page_hostney-cache' );
        if ( ! $own_page && ! in_array( $screen_id, array( 'dashboard', 'plugins' ), true ) ) {
            return;
        }

        // The screen check first: this opens the drop-in, and only these three
        // screens should pay for it.
        if ( $this->object_cache->dropin()->get_status() !== 'foreign' ) {
            return;
        }

        $name = $this->foreign_dropin_name();
        if ( ! $own_page && get_option( self::KEPT_FOREIGN_DROPIN_OPTION ) === $name ) {
            return;
        }

        $backend = $this->object_cache->active_backend();
        ?>
        <div class="notice notice-warning">
            <p><strong>This site's object cache is not Hostney Cache's.</strong></p>
            <p>
                <code>wp-content/object-cache.php</code> belongs to
                <strong><?php echo esc_html( $name !== '' ? $name : 'another plugin' ); ?></strong>.
                <?php if ( $backend ) : ?>
                    Your account's <?php echo esc_html( $backend->get_label() ); ?> is running, but this site does not use it while that file is in place.
                <?php else : ?>
                    On Hostney, object caching runs on your account's own Redis or Memcached, which you switch on in the
                    Hostney control panel. That file may point at a cache server that does not exist here, in which case
                    this site has no persistent object cache.
                <?php endif; ?>
            </p>
            <p>
                Replace it with Hostney Cache's drop-in, then deactivate the plugin that installed it on the
                <a href="<?php echo esc_url( admin_url( 'plugins.php' ) ); ?>">Plugins</a> screen, so it does not put its file back.
            </p>
            <div style="margin: 0.5em 0 1em; display: flex; gap: 12px; align-items: center; flex-wrap: wrap;">
                <form method="post" action="<?php echo esc_url( admin_url( 'admin-post.php' ) ); ?>">
                    <?php wp_nonce_field( 'hostney_dropin_action', '_hostney_nonce' ); ?>
                    <input type="hidden" name="action" value="hostney_object_cache_install_dropin">
                    <input type="hidden" name="force" value="1">
                    <button type="submit" class="button button-primary">Replace with Hostney Cache's drop-in</button>
                </form>
                <?php if ( ! $own_page ) : ?>
                    <form method="post" action="<?php echo esc_url( admin_url( 'admin-post.php' ) ); ?>">
                        <?php wp_nonce_field( 'hostney_dropin_action', '_hostney_nonce' ); ?>
                        <input type="hidden" name="action" value="hostney_object_cache_keep_foreign_dropin">
                        <button type="submit" class="button-link">Keep this drop-in</button>
                    </form>
                <?php endif; ?>
            </div>
        </div>
        <?php
    }

    /**
     * The foreign drop-in's Plugin Name header, or '' when it has none.
     */
    private function foreign_dropin_name() {
        $data = get_file_data( $this->object_cache->dropin()->get_path(), array( 'name' => 'Plugin Name' ) );
        return isset( $data['name'] ) ? trim( (string) $data['name'] ) : '';
    }

    /**
     * Form POST: keep the foreign drop-in - quiets the banner on the Dashboard
     * and the Plugins screen for this plugin's drop-in.
     */
    public function handle_keep_foreign_dropin() {
        check_admin_referer( 'hostney_dropin_action', '_hostney_nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_die( 'Unauthorized.', 403 );
        }

        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            wp_die( esc_html( Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ), 403 );
        }

        // Read from the file, never from the request: what is kept is the drop-in
        // actually in place now.
        if ( $this->object_cache->dropin()->get_status() === 'foreign' ) {
            // Not autoloaded: only the three banner screens read it, and only on
            // a site that has a foreign drop-in at all.
            update_option( self::KEPT_FOREIGN_DROPIN_OPTION, $this->foreign_dropin_name(), false );
        }

        $back = wp_get_referer();
        wp_safe_redirect( $back ? $back : admin_url() );
        exit;
    }

    /**
     * Add top-level admin menu page
     */
    public function add_admin_menu() {
        add_menu_page(
            'Hostney Cache',
            'Hostney Cache',
            'manage_options',
            'hostney-cache',
            array( $this, 'render_admin_page' ),
            'dashicons-performance',
            81
        );
    }

    /**
     * Enqueue admin scripts and styles
     */
    public function enqueue_admin_scripts( $hook ) {
        // Admin page CSS (only on plugin page)
        if ( 'toplevel_page_hostney-cache' === $hook ) {
            wp_enqueue_style(
                'hostney-cache-css',
                HOSTNEY_CACHE_PLUGIN_URL . 'admin/css/cache.css',
                array(),
                HOSTNEY_CACHE_VERSION
            );
        }

        // Single JS for admin page, meta box, and admin bar (all admin pages)
        if ( current_user_can( 'manage_options' ) ) {
            wp_enqueue_script(
                'hostney-cache-js',
                HOSTNEY_CACHE_PLUGIN_URL . 'admin/js/cache.js',
                array( 'jquery' ),
                HOSTNEY_CACHE_VERSION,
                true
            );

            wp_localize_script( 'hostney-cache-js', 'hostneyCache', array(
                'ajaxUrl'     => admin_url( 'admin-ajax.php' ),
                'nonce'       => wp_create_nonce( 'hostney_cache_nonce' ),
                // A run in flight makes this page one of its engines (cache.js
                // hostneyAdminBarFollowWarm). A string, because
                // wp_localize_script turns every scalar into one anyway.
                'warmRunning' => $this->warmer->is_running() ? '1' : '0',
            ) );
        }
    }

    /**
     * Add meta box on public post type edit screens
     */
    public function add_meta_boxes() {
        $post_types = get_post_types( array( 'public' => true ), 'names' );
        foreach ( $post_types as $post_type ) {
            add_meta_box(
                'hostney-cache-metabox',
                'Hostney Cache',
                array( $this, 'render_meta_box' ),
                $post_type,
                'side',
                'default'
            );
        }
    }

    /**
     * Render meta box content
     */
    public function render_meta_box( $post ) {
        if ( $post->post_status !== 'publish' ) {
            echo '<p style="color:#656871;font-size:13px;margin:0;">Publish this post to enable cache purging.</p>';
            return;
        }
        ?>
        <p style="margin:0 0 10px;">
            <button type="button" class="button hostney-purge-post-btn" data-post-id="<?php echo esc_attr( $post->ID ); ?>">
                Purge cache for this page
            </button>
        </p>
        <div class="hostney-metabox-feedback" style="display:none;font-size:13px;margin:0;"></div>
        <?php
    }

    /**
     * Render admin page
     */
    public function render_admin_page() {
        include HOSTNEY_CACHE_PLUGIN_DIR . 'admin/views/cache-page.php';
    }

    /**
     * AJAX: Purge all cache
     */
    public function ajax_purge_all() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $result = $this->purger->purge_all();

        if ( $result['success'] ) {
            wp_send_json_success( array( 'message' => 'Cache purged successfully.' ) );
        } else {
            wp_send_json_error( array( 'message' => $result['message'] ?? 'Failed to purge cache.' ) );
        }
    }

    /**
     * AJAX: Purge a specific post's cache
     */
    public function ajax_purge_post() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $post_id = isset( $_POST['post_id'] ) ? intval( $_POST['post_id'] ) : 0;
        if ( ! $post_id || ! get_post( $post_id ) ) {
            wp_send_json_error( array( 'message' => 'Invalid post.' ) );
        }

        $result = $this->purger->purge_post( $post_id );

        if ( $result['success'] ) {
            wp_send_json_success( array( 'message' => $result['message'] ) );
        } else {
            wp_send_json_error( array( 'message' => $result['message'] ) );
        }
    }

    /**
     * AJAX: Clear the purge log
     */
    public function ajax_clear_log() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        delete_option( 'hostney_cache_log' );
        wp_send_json_success( array( 'message' => 'Log cleared.' ) );
    }

    /**
     * AJAX: Flush the page cache, then start warming it in the background.
     */
    public function ajax_warm_start() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $result = $this->warmer->start();

        // The state goes back with both outcomes so the browser can render the
        // bar without a second round trip, and so a refusal ("already running")
        // shows the run it is refusing to duplicate.
        $result['state'] = $this->warmer->get_state();

        if ( ! empty( $result['success'] ) ) {
            wp_send_json_success( $result );
        }
        wp_send_json_error( $result );
    }

    /**
     * AJAX: Progress of the current or last warm-up.
     *
     * ⚠⚠ THIS ALSO WARMS THE NEXT PAGE (Hostney_Cache_Warmer::advance()). While
     * somebody has the settings page - or any page with the admin bar - open,
     * this poll is what moves the run. It used to only nudge WP-Cron, whose
     * request goes out to the site's public address and back, so on a site
     * where that route is refused the bar never moved at all.
     */
    public function ajax_warm_status() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $this->warmer->advance();

        wp_send_json_success( array( 'state' => $this->warmer->get_state() ) );
    }

    /**
     * AJAX: Cancel a running warm-up.
     */
    public function ajax_warm_stop() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $result          = $this->warmer->stop();
        $result['state'] = $this->warmer->get_state();

        wp_send_json_success( $result );
    }

    /**
     * AJAX: Flush THIS site's object cache entries only.
     */
    public function ajax_object_cache_flush_site() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            wp_send_json_error( array( 'message' => Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ) );
        }

        $result = $this->object_cache->flush_site();

        if ( $result['success'] ) {
            wp_send_json_success( array( 'message' => $result['message'] ) );
        } else {
            wp_send_json_error( array( 'message' => $result['message'] ) );
        }
    }

    /**
     * AJAX: Flush every site on the account.
     *
     * ⚠ THE CONFIRMATION IS NOT ENOUGH ON ITS OWN. The browser dialog names the
     * other sites, but a dialog is advisory - this re-reads the registry and
     * puts the affected sites in the RESPONSE, so what actually happened is
     * recorded in what the customer is shown rather than only in what they were
     * asked. `confirmed` is required so this can never be triggered by a stale
     * or replayed request that was aimed at the scoped flush.
     */
    public function ajax_object_cache_flush_account() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            wp_send_json_error( array( 'message' => Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ) );
        }

        if ( ! isset( $_POST['confirmed'] ) || $_POST['confirmed'] !== '1' ) {
            wp_send_json_error( array( 'message' => 'This action clears every site on the account and was not confirmed.' ) );
        }

        $others = $this->object_cache->registry()->other_sites();
        $result = $this->object_cache->flush();

        if ( ! $result['success'] ) {
            wp_send_json_error( array( 'message' => $result['message'] ) );
        }

        $message = 'Object cache cleared for every site on this account.';
        if ( ! empty( $others ) ) {
            $labels = array();
            foreach ( $others as $site ) {
                $labels[] = Hostney_Cache_Registry::label( $site );
            }
            $message .= ' This also cleared: ' . implode( ', ', $labels ) . '.';
        }

        wp_send_json_success( array( 'message' => $message ) );
    }

    /**
     * AJAX: Key counts grouped by site.
     *
     * ⚠ ON DEMAND ONLY, NEVER ON PAGE RENDER. This walks the whole keyspace of
     * an instance that is serving other people's live sites. It is behind a
     * button so that cost is always something a human just asked for.
     */
    public function ajax_object_cache_keyspace() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            wp_send_json_error( array( 'message' => Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ) );
        }

        // Make sure this site is in the list it is about to render. Otherwise
        // the first thing a new site shows you is a breakdown that does not
        // include the site you are looking at.
        $this->object_cache->registry()->announce();

        $keyspace = $this->object_cache->keyspace();
        if ( $keyspace === null ) {
            $backend = $this->object_cache->active_backend();
            wp_send_json_error(
                array(
                    'message' => $backend
                        ? $backend->get_label() . ' cannot list what is in its cache, so a per-site breakdown is not available on this engine.'
                        : 'No object cache is running for this account.',
                )
            );
        }

        wp_send_json_success( $keyspace );
    }

    /**
     * AJAX: Save the tuning and cleanup settings.
     */
    public function ajax_save_settings() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        // ⚠ THE WHOLE FORM IS SENT AND THE WHOLE FORM IS STORED. An unchecked
        // checkbox posts NOTHING, so a partial update that only wrote the keys
        // present in the request could never turn a toggle back off - it would
        // read as "not mentioned" and keep the old true. Settings::save()
        // rebuilds from defaults for the same reason.
        $settings = Hostney_Cache_Settings::save(
            isset( $_POST['settings'] ) && is_array( $_POST['settings'] ) ? wp_unslash( $_POST['settings'] ) : array()
        );

        // The cron event has to follow the setting in the same request, or
        // switching the schedule off leaves an event that keeps firing.
        Hostney_Cache_Cleanup::sync_schedule();

        wp_send_json_success( array(
            'message'  => 'Settings saved.',
            'settings' => $settings,
        ) );
    }

    /**
     * AJAX: How many rows each cleanup category would remove.
     */
    public function ajax_cleanup_counts() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $cleanup = new Hostney_Cache_Cleanup();

        wp_send_json_success( array(
            'counts'     => $cleanup->counts(),
            'categories' => Hostney_Cache_Cleanup::categories(),
        ) );
    }

    /**
     * AJAX: Remove one batch from one cleanup category.
     *
     * ⚠ ONE CATEGORY PER CALL, AND ONE BATCH PER CALL. This deletes rows from a
     * customer's database through a PHP worker, and the site has five. A "clean
     * everything" button would hold one of them for as long as the largest
     * table takes, which on a site with 40,000 revisions is where "the admin
     * hung" reports come from. The browser asks again while the count is
     * non-zero, so a backlog still clears - it just never blocks the site.
     */
    public function ajax_cleanup_run() {
        check_ajax_referer( 'hostney_cache_nonce', 'nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_send_json_error( array( 'message' => 'Unauthorized.' ) );
        }

        $category = isset( $_POST['category'] ) ? sanitize_key( wp_unslash( $_POST['category'] ) ) : '';
        $known    = Hostney_Cache_Cleanup::categories();

        if ( ! isset( $known[ $category ] ) ) {
            wp_send_json_error( array( 'message' => 'Unknown cleanup category.' ) );
        }

        $cleanup = new Hostney_Cache_Cleanup();
        $result  = $cleanup->clean( $category );

        $message = $result['removed'] > 0
            ? sprintf( 'Removed %s from %s.', number_format_i18n( $result['removed'] ), strtolower( $result['label'] ) )
            : sprintf( 'Nothing left to remove from %s.', strtolower( $result['label'] ) );

        if ( $result['remaining'] > 0 ) {
            $message .= sprintf( ' %s still to go.', number_format_i18n( $result['remaining'] ) );
        }

        wp_send_json_success( array(
            'message'   => $message,
            'category'  => $category,
            'removed'   => $result['removed'],
            'remaining' => $result['remaining'],
        ) );
    }

    /**
     * Form POST: Install the object cache drop-in
     *
     * Uses a regular form submission + redirect instead of AJAX because
     * installing the drop-in changes the WordPress bootstrap environment.
     * A full page reload ensures the new object-cache.php is loaded cleanly.
     */
    public function handle_install_dropin() {
        check_admin_referer( 'hostney_dropin_action', '_hostney_nonce' );


        if ( ! current_user_can( 'manage_options' ) ) {
            wp_die( 'Unauthorized.', 403 );
        }

        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            wp_die( esc_html( Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ), 403 );
        }

        $force  = isset( $_POST['force'] ) && $_POST['force'] === '1';
        $result = $this->object_cache->dropin()->install(
            $force,
            $this->object_cache->active_backend()
        );

        if ( $result['success'] ) {
            // ⚠⚠ THIS USED TO CALL flush(), WHICH EMPTIES THE WHOLE INSTANCE.
            // On a shared per-account Redis that meant installing a drop-in on
            // one site dropped every neighbour's cache - a stall on somebody
            // else's site, caused by an action they never took and are never
            // told about.
            //
            // Scoped now, and NOT widened when the scope cannot be worked out.
            // On a FIRST install the prefix is unknowable here by construction:
            // it is defined by the drop-in, and the drop-in did not exist when
            // this request booted, so $GLOBALS['wp_object_cache'] is still the
            // old one. flush_site() correctly declines. On a REINSTALL over our
            // own drop-in the prefix is known and this clears exactly this site.
            //
            // ⚠ THIS ONLY FREES THE MEMORY. That nothing old is read again is
            // install()'s doing: every installation starts with keys of its own.
            // Until 1.3.7 this said that keys found under our prefix were "safe
            // to read" because our own drop-in wrote them - they were as old as
            // the last time it was there, and the site went back to them.
            $this->object_cache->flush_site();
            $this->object_cache->clear_availability_cache();

            // The slot is ours now. A "keep it" from before must not silence the
            // banner if that plugin puts its file back later.
            delete_option( self::KEPT_FOREIGN_DROPIN_OPTION );

            // The prefix may be brand new, and maybe_announce() would otherwise
            // sit behind its 12-hour guard - leaving this site invisible in
            // every other site's "who else is affected" warning for half a day,
            // which is precisely when it matters most.
            delete_transient( Hostney_Cache_Registry::REFRESH_TRANSIENT );
        }

        $redirect = add_query_arg(
            array(
                'page'            => 'hostney-cache',
                'hostney-notice'  => $result['success'] ? 'dropin-installed' : 'dropin-error',
                'hostney-message' => rawurlencode( $result['message'] ),
            ),
            admin_url( 'admin.php' )
        );

        wp_safe_redirect( $redirect );
        exit;
    }

    /**
     * Form POST: Remove the object cache drop-in
     */
    public function handle_remove_dropin() {
        check_admin_referer( 'hostney_dropin_action', '_hostney_nonce' );

        if ( ! current_user_can( 'manage_options' ) ) {
            wp_die( 'Unauthorized.', 403 );
        }

        if ( ! Hostney_Cache_Object_Cache::may_act_beyond_this_site() ) {
            wp_die( esc_html( Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ), 403 );
        }

        // ⚠ ORDER: BOTH OF THESE MUST HAPPEN BEFORE THE FILE GOES, in the sense
        // that both depend on knowing this site's key prefix - and the prefix
        // comes from the drop-in. It is still loaded in THIS request (it was
        // there when the request booted, and unlinking a file does not unload
        // it), but nothing after this request will be able to work it out. Once
        // the drop-in is gone the keys are unattributable forever: they would
        // sit in the account's Redis as "unknown" until eviction, counting
        // against the memory limit of sites that had nothing to do with them.
        $prefix  = $this->object_cache->registry()->local_prefix();
        $cleared = $this->object_cache->flush_site();

        // No return value checked on purpose. A site with no registry entry is
        // the ordinary case on Memcached and behind a foreign drop-in, so a
        // false here is "nothing to do", not a failure worth surfacing.
        if ( $prefix !== '' ) {
            $this->object_cache->registry()->forget( $prefix );
        }

        $result = $this->object_cache->dropin()->remove();

        if ( $result['success'] ) {
            $this->object_cache->clear_availability_cache();

            if ( ! empty( $cleared['deleted'] ) ) {
                $result['message'] .= sprintf( ' %d cached entries for this site were cleared.', (int) $cleared['deleted'] );
            }
        }

        $redirect = add_query_arg(
            array(
                'page'            => 'hostney-cache',
                'hostney-notice'  => $result['success'] ? 'dropin-removed' : 'dropin-error',
                'hostney-message' => rawurlencode( $result['message'] ),
            ),
            admin_url( 'admin.php' )
        );

        wp_safe_redirect( $redirect );
        exit;
    }
}
