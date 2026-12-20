<?php
/**
 * Admin page template for Hostney Cache
 */

if ( ! defined( 'ABSPATH' ) ) {
    exit;
}

$hostney_cache_purger = new Hostney_Cache_Purger();
$hostney_cache_domain = $hostney_cache_purger->get_domain();
$hostney_cache_endpoint_reachable = $hostney_cache_purger->check_endpoint();

// Two questions, two probes. "Can we purge?" and "is anything being cached?" are
// independent - a vhost can do either without the other - and answering both
// from the purge check is what made this page report a caching problem that did
// not exist on every HUC and staging address.
$hostney_cache_page_cached = $hostney_cache_purger->detect_page_cache();

// Tuning + cleanup settings (1.3.0). One autoloaded option read.
$hostney_settings = Hostney_Cache_Settings::all();
$hostney_cache_log = get_option( 'hostney_cache_log', array() );
if ( ! is_array( $hostney_cache_log ) ) {
    $hostney_cache_log = array();
}
$hostney_cache_log = array_slice( $hostney_cache_log, 0, 20 );

// Object cache status.
//
// THREE DISTINCT STATES, and they are three different messages to a customer:
//   $hostney_oc_active     an engine is running and answering
//   $hostney_oc_installable an engine's PHP extension is present but the service
//                          is off  -> "switch it on in your control panel"
//   neither                no extension at all -> "not available on this server"
// Collapsing the last two would tell someone to enable a service their plan
// does not include, or tell someone whose plan includes it that it is
// unavailable.
$hostney_oc             = new Hostney_Cache_Object_Cache();
$hostney_oc_active      = $hostney_oc->active_backend();
$hostney_oc_installable = $hostney_oc_active ? $hostney_oc_active : $hostney_oc->installable_backend();
$hostney_oc_stats       = $hostney_oc_active ? $hostney_oc_active->get_stats() : null;
$hostney_oc_dropin      = $hostney_oc->dropin()->get_status();

// ⚠ 'outdated' WAS ADDED IN 1.2.1 AND IS STILL A WORKING DROP-IN. Every check
// that used to ask "=== 'installed'" to mean "we have a drop-in" must ask this
// instead, or a stale one is reported as "not installed" - which is both wrong
// and the opposite of reassuring, since the site IS caching.
$hostney_oc_dropin_ours = in_array( $hostney_oc_dropin, array( 'installed', 'outdated' ), true );
$hostney_oc_label       = $hostney_oc_installable ? $hostney_oc_installable->get_label() : 'Object cache';
$hostney_oc_socket      = $hostney_oc_installable ? $hostney_oc_installable->get_socket_path() : '';

// ⚠ ON A MULTISITE NETWORK THE OBJECT CACHE CONTROLS ARE A NETWORK
// ADMINISTRATOR'S (1.3.6): the drop-in is one file for every site of the
// network, and a flush reaches all of them. The handlers refuse anyone else;
// this only stops offering a subsite administrator buttons that would refuse.
$hostney_oc_may_change  = Hostney_Cache_Object_Cache::may_act_beyond_this_site();

// ── Account keyspace ────────────────────────────────────────────────────────
// There is ONE Redis (or Memcached) per ACCOUNT, not per site, so the flush
// buttons below are the difference between clearing your own cache and clearing
// your neighbour's. See Hostney_Cache_Registry for why the mapping from key
// prefix to site has to be recorded rather than derived.
//
// ⚠ THE TWO CALLS HERE ARE CHEAP AND THE ONE ON THE BUTTON IS NOT. announce()
// is a single HSET and other_sites() a single HGETALL, both O(1)-ish and fine
// on a page render. The per-site key BREAKDOWN walks the whole keyspace and is
// deliberately not here - it is behind a button, in scan_keyspace().
$hostney_oc_registry = $hostney_oc->registry();
$hostney_oc_scoped   = $hostney_oc_active ? $hostney_oc_active->supports_scoped_flush() : false;
$hostney_oc_others   = array();

if ( $hostney_oc_active && $hostney_oc_active->supports_keyspace_registry() ) {
    // Announce on every render of this page, not just on the 12-hour schedule.
    // Somebody looking at this page is the one person most likely to press a
    // button whose blast radius depends on the list being current.
    $hostney_oc_registry->announce();

    foreach ( $hostney_oc_registry->other_sites() as $hostney_oc_other ) {
        $hostney_oc_others[] = Hostney_Cache_Registry::label( $hostney_oc_other );
    }
}

// Check for redirect notices from drop-in install/remove
$hostney_notice_type = isset( $_GET['hostney-notice'] ) ? sanitize_key( $_GET['hostney-notice'] ) : '';
$hostney_notice_msg  = isset( $_GET['hostney-message'] ) ? sanitize_text_field( rawurldecode( $_GET['hostney-message'] ) ) : '';
?>

<div class="wrap">
    <div class="hostney-page-heading">
        <?php
        // The control panel's own mark (frontend components/layout/Logo.jsx),
        // inlined rather than shipped as a file: it needs no asset URL, cannot
        // 404 behind a CDN or a moved plugin directory, and inherits its colour
        // from CSS so there is one place to change it.
        ?>
        <svg class="hostney-logo" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg" aria-hidden="true" focusable="false">
            <rect x="5" y="4" width="4" height="16" rx="1.4" fill="currentColor" />
            <rect x="14" y="4" width="4" height="16" rx="1.4" fill="currentColor" />
            <path d="M8.6 10 H17.6 L23.8 12 L17.6 14 H8.6 Z" fill="currentColor" />
        </svg>
        <h1><span class="hostney-brand">Hostney</span> <span class="hostney-brand-subtitle">Cache</span></h1>
    </div>

    <?php if ( $hostney_notice_type === 'dropin-installed' ) : ?>
        <div class="notice notice-success is-dismissible"><p><?php echo esc_html( $hostney_notice_msg ); ?></p></div>
    <?php elseif ( $hostney_notice_type === 'dropin-removed' ) : ?>
        <div class="notice notice-success is-dismissible"><p><?php echo esc_html( $hostney_notice_msg ); ?></p></div>
    <?php elseif ( $hostney_notice_type === 'dropin-error' ) : ?>
        <div class="notice notice-error is-dismissible"><p><?php echo esc_html( $hostney_notice_msg ); ?></p></div>
    <?php endif; ?>

    <?php
    // Normally unreachable: the drop-in rewrites itself on the first request
    // after a plugin update. Seeing this means the rewrite FAILED, and the only
    // realistic cause is wp-content not being writable - so the message names
    // that rather than saying "out of date" and leaving the reader to guess.
    // Worth stating the consequence: a stale drop-in keeps working on the engine
    // it knows and goes quiet on the other one.
    ?>
    <?php if ( $hostney_oc_dropin === 'outdated' ) : ?>
        <div class="notice notice-warning">
            <p>
                <strong>The object cache drop-in is out of date.</strong>
                It should have updated itself, so <code>wp-content/</code> is most likely not writable.
                Until it is updated this site keeps using the older drop-in, which may not support the
                object cache engine your account is running.
            </p>
        </div>
    <?php endif; ?>


    <?php
    // ⚠ TABS RATHER THAN ONE LONG COLUMN, and rather than the auto-fit grid
    // this replaces. The cards differ enormously in height - "Purge cache" is
    // four lines and "Flush and pre-fetch" is a screenful - so a multi-column
    // grid left a short card beside a tall one with a void underneath it.
    //
    // ⚠ THE PANELS ARE VISIBLE BY DEFAULT and JS hides the inactive ones. The
    // other way round means a JS error leaves a page with no content at all,
    // rather than a page that is merely long.
    ?>
    <div class="hostney-tabs" role="tablist" aria-label="Hostney Cache sections">
        <button type="button" class="hostney-tab" role="tab" id="hostney-tab-overview" data-tab="overview" aria-controls="hostney-panel-overview" aria-selected="false">Overview</button>
        <button type="button" class="hostney-tab" role="tab" id="hostney-tab-object" data-tab="object" aria-controls="hostney-panel-object" aria-selected="false">Object cache</button>
        <button type="button" class="hostney-tab" role="tab" id="hostney-tab-optimise" data-tab="optimise" aria-controls="hostney-panel-optimise" aria-selected="false">Optimisation</button>
        <button type="button" class="hostney-tab" role="tab" id="hostney-tab-activity" data-tab="activity" aria-controls="hostney-panel-activity" aria-selected="false">Activity</button>
    </div>

    <div id="hostney-cache-container">
        <div class="hostney-panel" role="tabpanel" id="hostney-panel-overview" data-panel="overview" aria-labelledby="hostney-tab-overview">
        <!-- Card 1: Status -->
        <div class="hostney-card">
            <span class="hostney-status-badge hostney-status-badge-active">Active</span>
            <h2>Cache management</h2>
            <p>Automatic cache purging is enabled for this site.</p>

            <table class="hostney-checks-table">
                <tr>
                    <td>Detected website</td>
                    <td><strong><?php echo esc_html( $hostney_cache_domain ); ?></strong></td>
                </tr>
                <tr>
                    <td>Page caching</td>
                    <td>
                        <?php
                        // ⚠⚠ ITS OWN CHECK. Both this row and the one below used
                        // to be rendered from $hostney_cache_endpoint_reachable,
                        // so a vhost that caches but has no purge location
                        // reported "Page caching: Not detected" - which is false,
                        // and is the row people act on. That was every HUC
                        // (.hostney.app) and staging address.
                        ?>
                        <?php if ( $hostney_cache_page_cached ) : ?>
                            <span class="hostney-check-pass">Enabled</span>
                        <?php else : ?>
                            <span>Not used on this address</span>
                        <?php endif; ?>
                    </td>
                </tr>
                <tr>
                    <td>Purge endpoint</td>
                    <td>
                        <?php
                        // ⚠⚠ THREE STATES, NOT TWO, AND THE THIRD IS THE COMMON ONE.
                        // "No page cache AND no purge endpoint" is not a fault - it
                        // is a vhost that does not cache, which every preview
                        // (.hostney.app) address is by design: the HUC template
                        // vars hardcode is_caching=0, so neither the cache nor the
                        // purge location is rendered. Showing a red "Not reachable"
                        // there reports a broken site to somebody whose site is
                        // fine, and it cost a real afternoon of chasing a caching
                        // problem that did not exist.
                        //
                        // The genuinely broken combination is cached-but-unpurgeable
                        // and it keeps its red, below.
                        ?>
                        <?php if ( $hostney_cache_endpoint_reachable ) : ?>
                            <span class="hostney-check-pass">Available</span>
                        <?php elseif ( $hostney_cache_page_cached ) : ?>
                            <span class="hostney-check-fail">Not reachable</span>
                        <?php else : ?>
                            <span>Not required</span>
                        <?php endif; ?>
                    </td>
                </tr>
                <?php if ( ! $hostney_cache_page_cached && ! $hostney_cache_endpoint_reachable ) : ?>
                    <tr>
                        <td colspan="2">
                            <span class="hostney-muted">
                                This address does not use the page cache, so there is nothing to purge here.
                                Preview addresses never cache. Object caching below is unaffected, and if this
                                site also answers on its own domain, that address caches and purges normally.
                            </span>
                        </td>
                    </tr>
                <?php endif; ?>
                <?php if ( $hostney_cache_page_cached && ! $hostney_cache_endpoint_reachable ) : ?>
                    <?php
                    // The combination that has no single-word answer, and the one
                    // that actually costs the customer something: pages are being
                    // cached and nothing can clear them, so edits wait for the TTL.
                    ?>
                    <tr>
                        <td colspan="2">
                            <span class="hostney-check-fail">
                                This site's pages are cached, but the purge endpoint is not reachable on this
                                address, so content changes will not appear until the cache expires on its own.
                                Contact Hostney support with the address shown above.
                            </span>
                        </td>
                    </tr>
                <?php endif; ?>
                <tr>
                    <td>Auto-purge</td>
                    <td><span class="hostney-check-pass">Active</span></td>
                </tr>
                <tr>
                    <td>Object caching</td>
                    <td>
                        <?php if ( $hostney_oc_active && $hostney_oc_dropin_ours ) : ?>
                            <span class="hostney-check-pass">Active (<?php echo esc_html( $hostney_oc_active->get_label() ); ?>)</span>
                        <?php elseif ( $hostney_oc_active ) : ?>
                            <span class="hostney-check-warn">Available (drop-in not installed)</span>
                        <?php elseif ( $hostney_oc_installable ) : ?>
                            <span class="hostney-check-warn">Service not running</span>
                        <?php else : ?>
                            <span class="hostney-check-neutral">Not available</span>
                        <?php endif; ?>
                    </td>
                </tr>
            </table>
        </div>
        <!-- Card 3: Purge cache -->
        <div class="hostney-card">
            <h2>Purge cache</h2>

            <?php if ( ! $hostney_cache_page_cached && ! $hostney_cache_endpoint_reachable ) : ?>
                <?php
                // ⚠ THE BUTTON USED TO BE OFFERED UNCONDITIONALLY, and on an
                // address with no page cache it answered "HTTP 404" in red. That
                // is a true statement about a request nobody should have been
                // invited to make: there is no purge location on a vhost that
                // does not cache. Offering an action that cannot work, and then
                // reporting its failure as an error, is how a working site gets
                // diagnosed as a broken one.
                ?>
                <p>
                    There are no cached pages to clear on this address, so there is nothing to purge.
                    Object caching is separate and is managed above.
                </p>
            <?php else : ?>
                <p>Clear all cached pages for this site. Use this if content changes are not reflecting.</p>

                <button id="hostney-purge-all-btn" class="hostney-btn hostney-btn-primary">Purge all cache</button>

                <div id="hostney-purge-feedback" style="display: none;"></div>
            <?php endif; ?>
        </div>
        <!-- Card 4: Flush and pre-fetch -->
        <div class="hostney-card">
            <h2>Flush and pre-fetch</h2>
            <p>
                Clear the page cache and then visit every public page once, so the cache is already
                full before your visitors arrive. Useful after a theme change or a bulk edit, when a
                plain purge would leave the next visitor to each page waiting for it to be rendered.
            </p>
            <p>
                This works one page at a time, so it never competes with real visitors for this
                site&rsquo;s PHP workers. That makes it deliberately unhurried &mdash; a few hundred pages
                takes tens of minutes. It moves on its own while this page (or any page with the admin
                bar) is open. If you leave, it carries on whenever WordPress runs its scheduled tasks,
                and the progress comes back when you return.
            </p>

            <?php if ( ! $hostney_cache_endpoint_reachable ) : ?>
                <?php
                // Without page caching there is nothing to fill: every page
                // would be rendered and immediately thrown away. Better to say
                // so than to let somebody run it and wonder why the site is no
                // faster afterwards.
                ?>
                <p class="hostney-check-warn" style="margin-bottom:0;">
                    Page caching is not enabled for this site, so there is nothing to pre-fetch into.
                </p>
            <?php else : ?>
                <div class="hostney-btn-group">
                    <button id="hostney-warm-start-btn" class="hostney-btn hostney-btn-primary">Flush and pre-fetch</button>
                    <button id="hostney-warm-stop-btn" class="hostney-btn hostney-btn-outline-neutral" style="display:none;">Stop</button>
                </div>

                <div id="hostney-warm-progress" style="display:none;">
                    <div class="hostney-progress-track">
                        <div class="hostney-progress-bar" id="hostney-warm-bar" style="width:0%;"></div>
                    </div>
                    <p class="hostney-progress-label" id="hostney-warm-label"></p>
                    <p class="hostney-progress-current" id="hostney-warm-current"></p>
                </div>

                <div id="hostney-warm-feedback" style="display: none;"></div>

                <?php
                // ⚠ ON BY DEFAULT, the one setting that is (see
                // Hostney_Cache_Settings::defaults()). Rendered only here, where
                // page caching exists; Settings::save() keeps the stored value
                // when a save comes from a page without it.
                ?>
                <table class="hostney-checks-table">
                    <tr>
                        <td><label for="hostney-warm-after-updates">After updates</label></td>
                        <td>
                            <label class="hostney-toggle-row">
                                <input type="checkbox" id="hostney-warm-after-updates" class="hostney-setting" data-setting="warm_after_updates" <?php checked( $hostney_settings['warm_after_updates'] ); ?>>
                                <span>Pre-fetch every page again after an update</span>
                            </label>
                            <p class="hostney-muted">
                                An update to WordPress, a plugin, a theme or a translation, and a theme
                                switch, clear the page cache so no visitor gets a page built for the old
                                version. With this on, every page is then pre-fetched again, the same way
                                as the button above. It works for updates made here and for updates
                                Hostney installs for you.
                            </p>
                        </td>
                    </tr>
                </table>

                <div class="hostney-btn-group">
                    <button class="hostney-btn hostney-btn-primary hostney-save-settings-btn">Save settings</button>
                </div>
                <div class="hostney-settings-feedback" style="display: none;"></div>
            <?php endif; ?>
        </div>
        </div>

        <div class="hostney-panel" role="tabpanel" id="hostney-panel-object" data-panel="object" aria-labelledby="hostney-tab-object">
        <!-- Card 2: Object cache (Redis or Memcached, whichever is running) -->
        <div class="hostney-card">
            <?php if ( $hostney_oc_active ) : ?>
                <span class="hostney-status-badge hostney-status-badge-active">Active</span>
                <h2>Object cache</h2>
                <p>
                    Object caching is active via <strong><?php echo esc_html( $hostney_oc_active->get_label() ); ?></strong>.
                    Database queries and options are cached in memory for faster page generation.
                </p>

                <table class="hostney-checks-table">
                    <tr>
                        <td>Engine</td>
                        <td><strong><?php echo esc_html( $hostney_oc_active->get_label() ); ?></strong></td>
                    </tr>
                    <tr>
                        <td>PHP extension</td>
                        <td><span class="hostney-check-pass">Loaded</span></td>
                    </tr>
                    <tr>
                        <td>Service</td>
                        <td><span class="hostney-check-pass">Running</span></td>
                    </tr>
                    <tr>
                        <td>Socket</td>
                        <td><strong><?php echo esc_html( $hostney_oc_active->get_socket_path() ); ?></strong></td>
                    </tr>
                    <tr>
                        <td>Drop-in</td>
                        <td>
                            <?php if ( $hostney_oc_dropin === 'installed' ) : ?>
                                <span class="hostney-check-pass">Installed</span>
                            <?php elseif ( $hostney_oc_dropin === 'outdated' ) : ?>
                                <span class="hostney-check-warn">Installed, update pending</span>
                            <?php elseif ( $hostney_oc_dropin === 'foreign' ) : ?>
                                <span class="hostney-check-warn">Foreign (not managed by Hostney)</span>
                            <?php else : ?>
                                <span class="hostney-check-warn">Not installed</span>
                            <?php endif; ?>
                        </td>
                    </tr>
                    <?php if ( $hostney_oc_stats ) : ?>
                        <tr>
                            <td>Hit ratio</td>
                            <td><strong><?php echo esc_html( $hostney_oc_stats['hit_ratio'] ); ?>%</strong></td>
                        </tr>
                        <tr>
                            <td>Memory</td>
                            <td>
                                <strong>
                                    <?php echo esc_html( $hostney_oc_active->format_bytes( $hostney_oc_stats['memory_used'] ) ); ?>
                                </strong>
                                <?php
                                // A limit of 0 means "unlimited" to both engines, so rendering it
                                // as "/ 0 B" would read as a full cache rather than an unbounded one.
                                if ( $hostney_oc_stats['memory_limit'] > 0 ) {
                                    echo ' / ' . esc_html( $hostney_oc_active->format_bytes( $hostney_oc_stats['memory_limit'] ) );
                                }
                                ?>
                            </td>
                        </tr>
                        <tr>
                            <td>Cached items</td>
                            <td><strong><?php echo esc_html( number_format_i18n( $hostney_oc_stats['items'] ) ); ?></strong></td>
                        </tr>
                        <tr>
                            <td>Uptime</td>
                            <td><?php echo esc_html( $hostney_oc_active->format_uptime( $hostney_oc_stats['uptime'] ) ); ?></td>
                        </tr>
                    <?php endif; ?>
                </table>

                <?php if ( ! empty( $hostney_oc_others ) ) : ?>
                    <p class="hostney-shared-note">
                        This account's <?php echo esc_html( $hostney_oc_label ); ?> is shared with
                        <strong><?php echo esc_html( implode( ', ', $hostney_oc_others ) ); ?></strong>.
                        Each site's entries are kept separate, so clearing this site does not affect them.
                    </p>
                <?php endif; ?>

                <?php if ( ! $hostney_oc_may_change ) : ?>
                    <p class="hostney-muted"><?php echo esc_html( Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ); ?></p>
                <?php else : ?>
                <div class="hostney-btn-group">
                    <?php if ( $hostney_oc_scoped ) : ?>
                        <button id="hostney-object-cache-flush-btn" class="hostney-btn hostney-btn-primary">Flush this site</button>
                        <?php
                        // ⚠ THE OTHER SITES' NAMES RIDE ON THE BUTTON so the
                        // confirmation can name them without a round trip. They
                        // are re-read server-side before anything is deleted -
                        // this attribute is for the wording of the question, and
                        // is never what the flush acts on.
                        ?>
                        <button
                            id="hostney-object-cache-flush-account-btn"
                            class="hostney-btn hostney-btn-outline-neutral"
                            data-others="<?php echo esc_attr( wp_json_encode( $hostney_oc_others ) ); ?>"
                        >Flush all sites on this account</button>
                    <?php else : ?>
                        <?php
                        // Memcached. It has no SCAN and no way to match keys by
                        // prefix, so "clear one site" is not an operation the
                        // protocol can express. One button, and the label says
                        // what it really does rather than implying a scope it
                        // does not have.
                        ?>
                        <button
                            id="hostney-object-cache-flush-account-btn"
                            class="hostney-btn hostney-btn-primary"
                            data-others="<?php echo esc_attr( wp_json_encode( $hostney_oc_others ) ); ?>"
                        >Flush object cache (all sites)</button>
                    <?php endif; ?>
                    <?php if ( $hostney_oc_dropin === 'not_installed' ) : ?>
                        <form method="post" action="<?php echo esc_url( admin_url( 'admin-post.php' ) ); ?>" style="display:inline;">
                            <?php wp_nonce_field( 'hostney_dropin_action', '_hostney_nonce' ); ?>
                            <input type="hidden" name="action" value="hostney_object_cache_install_dropin">
                            <button type="submit" class="hostney-btn hostney-btn-outline-neutral">Install drop-in</button>
                        </form>
                    <?php elseif ( $hostney_oc_dropin === 'foreign' ) : ?>
                        <form method="post" action="<?php echo esc_url( admin_url( 'admin-post.php' ) ); ?>" style="display:inline;">
                            <?php wp_nonce_field( 'hostney_dropin_action', '_hostney_nonce' ); ?>
                            <input type="hidden" name="action" value="hostney_object_cache_install_dropin">
                            <input type="hidden" name="force" value="1">
                            <button type="submit" class="hostney-btn hostney-btn-outline-neutral">Replace drop-in</button>
                        </form>
                    <?php elseif ( $hostney_oc_dropin === 'outdated' ) : ?>
                        <?php
                        // No force flag: the file is already ours, so install()
                        // overwrites it without one. force exists to overwrite
                        // ANOTHER plugin's drop-in, which this is not.
                        ?>
                        <form method="post" action="<?php echo esc_url( admin_url( 'admin-post.php' ) ); ?>" style="display:inline;">
                            <?php wp_nonce_field( 'hostney_dropin_action', '_hostney_nonce' ); ?>
                            <input type="hidden" name="action" value="hostney_object_cache_install_dropin">
                            <button type="submit" class="hostney-btn hostney-btn-primary">Update drop-in</button>
                        </form>
                    <?php elseif ( $hostney_oc_dropin === 'installed' ) : ?>
                        <?php
                        // ⚠ STILL A REAL FORM POST, NOT AJAX, and deliberately.
                        // Removing the drop-in changes the WordPress bootstrap
                        // environment - object-cache.php is loaded before
                        // plugins exist - so the page has to reload for what it
                        // reports afterwards to be true. The modal only gates
                        // the submit; it does not replace it.
                        ?>
                        <form method="post" action="<?php echo esc_url( admin_url( 'admin-post.php' ) ); ?>" style="display:inline;" data-hostney-confirm="remove-dropin">
                            <?php wp_nonce_field( 'hostney_dropin_action', '_hostney_nonce' ); ?>
                            <input type="hidden" name="action" value="hostney_object_cache_remove_dropin">
                            <button type="submit" class="hostney-btn hostney-btn-outline-neutral">Remove drop-in</button>
                        </form>
                    <?php endif; ?>
                </div>
                <?php endif; ?>

            <?php elseif ( $hostney_oc_installable ) : ?>
                <span class="hostney-status-badge hostney-status-badge-warn">Not connected</span>
                <h2>Object cache</h2>
                <p>
                    No object cache is running for this account. Enable
                    <strong>Redis</strong> or <strong>Memcached</strong> from your
                    <strong>Hostney control panel</strong> to activate object caching.
                    Your account runs one or the other, not both.
                </p>

                <table class="hostney-checks-table">
                    <tr>
                        <td>PHP extension</td>
                        <td><span class="hostney-check-pass"><?php echo esc_html( $hostney_oc_label ); ?> loaded</span></td>
                    </tr>
                    <tr>
                        <td>Service</td>
                        <td><span class="hostney-check-warn">Not running</span></td>
                    </tr>
                    <tr>
                        <td>Socket</td>
                        <td><?php echo esc_html( $hostney_oc_socket ); ?></td>
                    </tr>
                </table>

            <?php else : ?>
                <span class="hostney-status-badge hostney-status-badge-inactive">Not available</span>
                <h2>Object cache</h2>
                <p>Neither the Redis nor the Memcached PHP extension is available on this server.</p>
            <?php endif; ?>

            <div id="hostney-object-cache-feedback" style="display: none;"></div>
        </div>
        <!-- Card: Account keyspace -->
        <div class="hostney-card">
            <h2>Account keyspace</h2>

            <?php if ( $hostney_oc_scoped ) : ?>
                <p>
                    Your account has one <?php echo esc_html( $hostney_oc_label ); ?> instance shared by every site on it.
                    Each site's entries are stored under its own prefix. This shows how many entries each site is holding,
                    so you can see what is using the memory before clearing anything.
                </p>
                <p class="hostney-muted">
                    <?php
                    // Say the cost out loud. Somebody who understands that this
                    // reads every key will press it when it is a good idea and
                    // not in a loop while debugging.
                    ?>
                    This reads every key in the instance, so run it when you need it rather than repeatedly.
                </p>

                <?php if ( $hostney_oc_may_change ) : ?>
                    <button id="hostney-keyspace-scan-btn" class="hostney-btn hostney-btn-outline-neutral">Scan keyspace</button>
                    <div id="hostney-keyspace-result" class="hostney-keyspace-result" style="display: none;"></div>
                <?php else : ?>
                    <p class="hostney-muted"><?php echo esc_html( Hostney_Cache_Object_Cache::NETWORK_ONLY_MESSAGE ); ?></p>
                <?php endif; ?>
            <?php else : ?>
                <p>
                    Your account has one <?php echo esc_html( $hostney_oc_label ); ?> instance shared by every site on it.
                    Each site's entries are stored under its own prefix, so the sites stay separate.
                </p>
                <p>
                    <?php echo esc_html( $hostney_oc_label ); ?> cannot list what it is holding, so a per-site breakdown
                    is not available on this engine, and neither is clearing a single site.
                    Both are available on Redis.
                </p>
            <?php endif; ?>
        </div>
        </div>

        <div class="hostney-panel" role="tabpanel" id="hostney-panel-optimise" data-panel="optimise" aria-labelledby="hostney-tab-optimise">
        <!-- Card: Reduce background work -->
        <div class="hostney-card">
            <h2>Reduce background work</h2>
            <p>
                Turn off features this site does not use. Each one removes work WordPress would
                otherwise do on every page view or every few seconds in the background.
            </p>

            <?php
            // ⚠ EVERY CONTROL DEFAULTS TO OFF and reflects only what this site
            // stored. This plugin is installed and updated by the platform, so
            // a default that changed the front end would mean a Hostney release
            // silently altering sites nobody asked.
            ?>
            <table class="hostney-checks-table">
                <tr>
                    <td>
                        <label for="hostney-heartbeat-mode">Background activity</label>
                    </td>
                    <td>
                        <select id="hostney-heartbeat-mode" class="hostney-setting" data-setting="heartbeat_mode">
                            <option value="default" <?php selected( $hostney_settings['heartbeat_mode'], 'default' ); ?>>Normal</option>
                            <option value="slow" <?php selected( $hostney_settings['heartbeat_mode'], 'slow' ); ?>>Slower (every 2 minutes)</option>
                            <option value="minimal" <?php selected( $hostney_settings['heartbeat_mode'], 'minimal' ); ?>>Only where it is needed</option>
                        </select>
                        <p class="hostney-muted">
                            An open admin tab checks in with the server every 15 seconds by default.
                            The post editor and the Customizer always keep it, so autosave and edit locking keep working.
                            "Only where it is needed" also keeps it for anything another plugin builds on it; elsewhere an
                            expired login shows at your next click instead of in a pop-up.
                        </p>
                    </td>
                </tr>
            </table>

            <table class="hostney-checks-table">
                <tr>
                    <td><label for="hostney-disable-emoji">Emoji script</label></td>
                    <td>
                        <label class="hostney-toggle-row">
                            <input type="checkbox" id="hostney-disable-emoji" class="hostney-setting" data-setting="disable_emoji" <?php checked( $hostney_settings['disable_emoji'] ); ?>>
                            <span>Remove it from the front end</span>
                        </label>
                        <p class="hostney-muted">Modern browsers render emoji without it. The editor keeps it either way.</p>
                    </td>
                </tr>
                <tr>
                    <td><label for="hostney-disable-embeds">Embeds</label></td>
                    <td>
                        <label class="hostney-toggle-row">
                            <input type="checkbox" id="hostney-disable-embeds" class="hostney-setting" data-setting="disable_embeds" <?php checked( $hostney_settings['disable_embeds'] ); ?>>
                            <span>Remove the embed script and discovery links</span>
                        </label>
                        <p class="hostney-muted">
                            Only affects other sites embedding <em>this</em> one. Embedding YouTube,
                            X and the rest into your own posts is unaffected.
                        </p>
                    </td>
                </tr>
                <tr>
                    <td><label for="hostney-disable-dashicons">Dashicons</label></td>
                    <td>
                        <label class="hostney-toggle-row">
                            <input type="checkbox" id="hostney-disable-dashicons" class="hostney-setting" data-setting="disable_dashicons" <?php checked( $hostney_settings['disable_dashicons'] ); ?>>
                            <span>Remove from the front end for signed-out visitors</span>
                        </label>
                        <p class="hostney-muted">
                            Kept whenever the toolbar is showing, because the toolbar is built from them.
                            Some themes use Dashicons too — check your site after turning this on.
                        </p>
                    </td>
                </tr>
                <tr>
                    <td><label for="hostney-remove-head-links">Extra head tags</label></td>
                    <td>
                        <label class="hostney-toggle-row">
                            <input type="checkbox" id="hostney-remove-head-links" class="hostney-setting" data-setting="remove_head_links" <?php checked( $hostney_settings['remove_head_links'] ); ?>>
                            <span>Remove RSD, Windows Live Writer, shortlink and generator tags</span>
                        </label>
                        <p class="hostney-muted">Editing interfaces almost nothing still uses. Existing shortlink URLs keep working.</p>
                    </td>
                </tr>
            </table>

            <div class="hostney-btn-group">
                <button class="hostney-btn hostney-btn-primary hostney-save-settings-btn">Save settings</button>
            </div>
            <div class="hostney-settings-feedback" style="display: none;"></div>
        </div>
        <!-- Card: Database cleanup -->
        <div class="hostney-card">
            <h2>Database cleanup</h2>
            <p>
                WordPress keeps a lot it never removes: every revision of every post, drafts nobody
                finished, comments you binned months ago. None of it is served to visitors, and all
                of it is backed up and restored with your site.
            </p>

            <?php
            // ⚠ THE COUNTS ARE SHOWN BEFORE ANY BUTTON DOES ANYTHING. "Remove
            // 12,904 revisions" is a decision; "Optimise database" is a gamble
            // with someone else's content. Loaded on demand so the page render
            // itself stays cheap.
            ?>
            <button id="hostney-cleanup-scan-btn" class="hostney-btn hostney-btn-outline-neutral">Check what can be removed</button>
            <div id="hostney-cleanup-result" class="hostney-keyspace-result" style="display: none;"></div>

            <table class="hostney-checks-table" style="margin-top:18px;">
                <tr>
                    <td><label for="hostney-keep-revisions">Revisions to keep</label></td>
                    <td>
                        <input type="number" id="hostney-keep-revisions" class="hostney-setting hostney-number" data-setting="keep_revisions"
                               min="1" max="50" value="<?php echo esc_attr( $hostney_settings['keep_revisions'] ); ?>">
                        <p class="hostney-muted">Per post, newest first. At least one is always kept — revisions are the only undo an old edit has.</p>
                    </td>
                </tr>
                <tr>
                    <td><label for="hostney-cleanup-schedule">Run automatically</label></td>
                    <td>
                        <select id="hostney-cleanup-schedule" class="hostney-setting" data-setting="cleanup_schedule">
                            <option value="off" <?php selected( $hostney_settings['cleanup_schedule'], 'off' ); ?>>Never</option>
                            <option value="weekly" <?php selected( $hostney_settings['cleanup_schedule'], 'weekly' ); ?>>Weekly</option>
                            <option value="monthly" <?php selected( $hostney_settings['cleanup_schedule'], 'monthly' ); ?>>Monthly</option>
                        </select>
                        <p class="hostney-muted">Uses the same limits as the buttons above.</p>
                    </td>
                </tr>
            </table>

            <?php
            // ⚠ A SECOND SAVE BUTTON, NOT A SECOND FORM. Both buttons submit
            // every control on the page, because Settings::save() rebuilds the
            // option from defaults - a per-card save that posted only its own
            // fields would silently reset the other card back to defaults.
            //
            // It exists because the controls above are settings and the only
            // Save was two cards away, so the obvious thing to do after changing
            // one of them was to leave the page, which discarded it.
            ?>
            <div class="hostney-btn-group">
                <button class="hostney-btn hostney-btn-primary hostney-save-settings-btn">Save settings</button>
            </div>
            <div class="hostney-settings-feedback" style="display: none;"></div>
        </div>
        </div>

        <div class="hostney-panel" role="tabpanel" id="hostney-panel-activity" data-panel="activity" aria-labelledby="hostney-tab-activity">
        <!-- Card 5: Recent activity -->
        <div class="hostney-card">
            <h2>Recent activity</h2>

            <?php if ( empty( $hostney_cache_log ) ) : ?>
                <p>No purge activity recorded yet.</p>
            <?php else : ?>
                <table class="hostney-log-table">
                    <thead>
                        <tr>
                            <th>Time</th>
                            <th>Action</th>
                            <th>URLs</th>
                            <th>Result</th>
                        </tr>
                    </thead>
                    <tbody>
                        <?php foreach ( $hostney_cache_log as $hostney_cache_entry ) : ?>
                            <tr>
                                <td><?php echo esc_html( $hostney_cache_entry['time'] ); ?></td>
                                <td>
                                    <?php echo esc_html( $hostney_cache_entry['action'] ); ?>
                                    <?php if ( ! empty( $hostney_cache_entry['source'] ) ) : ?>
                                        <?php // Who asked: a button or the admin bar ("manual"), or Flush and pre-fetch. The automatic purges carry none. ?>
                                        <span class="hostney-muted">(<?php echo esc_html( $hostney_cache_entry['source'] ); ?>)</span>
                                    <?php endif; ?>
                                </td>
                                <td>
                                    <?php
                                    $hostney_cache_count = $hostney_cache_entry['count'] ?? count( $hostney_cache_entry['urls'] ?? array() );
                                    if ( $hostney_cache_count <= 1 && ! empty( $hostney_cache_entry['urls'][0] ) ) {
                                        echo esc_html( $hostney_cache_entry['urls'][0] );
                                    } else {
                                        echo esc_html( $hostney_cache_count . ' item' . ( $hostney_cache_count !== 1 ? 's' : '' ) );
                                    }
                                    ?>
                                </td>
                                <td>
                                    <?php if ( $hostney_cache_entry['success'] ) : ?>
                                        <span class="hostney-check-pass">OK</span>
                                    <?php else : ?>
                                        <span class="hostney-check-fail"><?php echo esc_html( $hostney_cache_entry['message'] ); ?></span>
                                    <?php endif; ?>
                                </td>
                            </tr>
                        <?php endforeach; ?>
                    </tbody>
                </table>

                <div style="margin-top: 16px;">
                    <button id="hostney-clear-log-btn" class="hostney-btn hostney-btn-outline-neutral">Clear log</button>
                </div>
            <?php endif; ?>
        </div>
        </div>

    </div>
</div>
