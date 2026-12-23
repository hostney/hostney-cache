=== Hostney Cache ===
Contributors: hostney
Tags: cache, nginx, redis, memcached, performance
Requires at least: 5.0
Tested up to: 7.2
Requires PHP: 7.4
Stable tag: 1.3.7
License: GPLv2 or later
License URI: https://www.gnu.org/licenses/gpl-2.0.html

Page cache purging and Redis or Memcached object caching for Hostney hosting.

== Description ==

Hostney Cache manages both caching layers on a Hostney site: it purges the nginx page cache when content changes, and it wires WordPress up to the account's object cache.

**Features:**

* Automatic cache purge on post publish, update, trash, and restore
* Automatic cache purge on taxonomy and comment changes
* Automatic cache purge after WordPress, plugin, theme and translation updates, a theme switch, a plugin switched on or off, and a Customizer save, followed by a pre-fetch after updates and theme switches
* Hostney Cache menu in the admin bar with Purge cache, Flush and pre-fetch, and Cache settings
* Manual "Purge all cache" button in admin bar and admin page
* "Flush and pre-fetch" button that clears the cache and then warms it back up in the background
* Per-page "Purge cache for this page" button in the post editor
* Object caching via Redis or Memcached, whichever the account is running
* Activity log showing recent purge operations
* Zero configuration required

== Object caching ==

A Hostney account runs one object cache: Redis or Memcached, never both. WordPress has exactly one object-cache slot, so a second engine would only consume memory nothing reads from.

The drop-in this plugin installs detects which engine is running on every request. That means switching engines in the Hostney control panel needs no action here: the next request finds the new socket and connects. If neither engine is running, the drop-in steps back to what WordPress does with no drop-in at all: a per-request in-memory cache, with transients kept in the database.

== Installation ==

This plugin is automatically installed on Hostney hosting accounts. No manual installation is required.

== Flush and pre-fetch ==

Purging the cache is instant, but it leaves the next visitor to each page waiting while it is rendered again. On a site with a few hundred pages that is a slow half hour for whoever happens to arrive first.

"Flush and pre-fetch" clears the page cache and then requests every public page once, so the cache is full again before anyone asks for it. Useful after a theme change, a bulk edit, or a plugin update that touches the front end.

It runs in the background, **one page at a time**. A hosting account has a small, fixed number of PHP workers, and warming is by definition a stream of uncached requests - so a fast warm-up would slow the site down for real visitors while claiming to speed it up. Progress is shown on the plugin page. While that page, or any page with the admin bar, is open, the warm-up moves on its own; if you leave, it carries on whenever WordPress runs its scheduled tasks, and you can come back to it.

After an update the cache is cleared, because a page cached before it can point to files the update replaced. "Pre-fetch after updates" (on by default, on the plugin page) then fills it again: a minute after the last update made in WordPress, or straight after an update run Hostney installs for you.

== WP-CLI ==

* `wp hostney-cache flush-site` empties this site's object cache entries. With Redis only this site's are removed; Memcached cannot tell sites apart, so there it empties the account's whole cache.
* `wp hostney-cache warm` clears the page cache and pre-fetches every public page in the same process, at most 10 minutes by default (`--seconds=<n>`); what is left carries on in the background. `--no-purge` skips the clear.

Both print one line of JSON.

== Changelog ==

= 1.3.7 =
* Fix: with Redis or Memcached running, switching the plugin off and on again could leave it switched off. The site went back to the settings it had cached before, so WordPress kept showing the plugin as inactive however often it was activated, and other settings changed in between were undone too. A newly installed object cache drop-in no longer reads anything that was cached before it was installed
* If this happened to your site, this update puts it right. Should WordPress still show the plugin as inactive after the update, activate it once more
* Fix: installing the object cache drop-in on a full disk could leave half a file behind, and then no page of the site worked. The drop-in that was there now stays as it is, and the plugin page says what went wrong

= 1.3.6 =
* Fix: with Redis, counting in the object cache never worked: wp_cache_incr() and wp_cache_decr() answered false for every value saved with wp_cache_set() or wp_cache_add(). They now count as in WordPress itself, keep the value's expiry, and stay correct when many requests count at once
* Fix: with Redis, clearing the object cache from WordPress (wp_cache_flush(), which WordPress runs on every database update and many plugins run on a settings save) cleared every site on your account. It now clears only this site's entries. If it cannot finish that quickly, it still clears everything, as before, so nothing stale is left
* Fix: "Purge cache", the purge on a single page and Flush and pre-fetch are now listed under Recent activity. Only automatic purges were listed before
* Fix: deleting a post permanently, without the Trash first, now also clears its category and tag pages
* Fix: "Background activity: Only where it is needed" switched off every script that needs WordPress's background activity, including other plugins' features and the Customizer's protection against two people editing at once. It now keeps it wherever something needs it, in the post editor and in the Customizer. Elsewhere an expired login shows at your next click instead of in a pop-up
* Fix: on a multisite network, only a network administrator can now install, replace or remove the object cache drop-in, clear the object cache, or list what the account's cache holds. These change every site of the network, and a site administrator could do them. Switching the plugin off on one site no longer removes the network's drop-in
* The object cache drop-in is now replaced in one step when it updates, so a page loading at that moment never reads a half-written file
* The plugin page no longer loads a font from Google. It uses the same fonts as the rest of your WordPress admin
* Flush and pre-fetch: only one start at a time, and it only fetches this site's own addresses

= 1.3.5 =
* Fix: launching a WooCommerce store (WooCommerce > Home, "Launch your store") now clears the page cache. Launching changes only a setting, so pages cached while the store was coming soon could keep showing the coming soon page to visitors after the launch. Putting a store back into Coming soon clears it too

= 1.3.4 =
* Fix: a pre-fetch running on WordPress's scheduled tasks (WP-Cron) could stop halfway and stay "running". Each batch waited for a visit to reach WordPress, and on a cached site almost none do. Each batch now starts the next one itself, so a pre-fetch after an update finishes on its own
* Fix: a pre-fetch that nothing moved on for five minutes is now saved as stopped, instead of only being shown as stopped
* Fix: with no Redis or Memcached running, an option deleted during a request could still be read back in the same request. WordPress's own cron lock was one of them, so the next scheduled task waited a minute for no reason

= 1.3.3 =
* New: the page cache is cleared after WordPress, a plugin, a theme or a translation is updated, the theme is switched, a plugin is switched on or off, or the Customizer is saved. Pages cached before such a change could point to stylesheets and scripts the change replaced, and look broken until they expired
* New: "Pre-fetch after updates", on by default. After an update or a theme switch every page is pre-fetched again, a minute after the last update made in WordPress. Hostney's own update runs ask for it themselves
* New: WP-CLI commands `wp hostney-cache flush-site` and `wp hostney-cache warm`
* Fix: a cache purge started from WP-CLI never reached the cache. It was sent over http, which a Hostney site redirects to https, and the redirect led away from the server. Purges from WP-CLI now go over https and never follow a redirect
* A pre-fetch on a site without page caching now stops after a few pages and says so, instead of requesting every page first

= 1.3.2 =
* New: a notice on the Dashboard, the Plugins screen and the plugin page when another plugin's object cache file (wp-content/object-cache.php) is installed. While it is in place this site does not use your account's Redis or Memcached. The notice names the plugin and offers to replace the file with Hostney Cache's drop-in, or to keep it

= 1.3.1 =
* Fix: on a site with no Redis or Memcached running, WordPress's scheduled tasks (WP-Cron) never ran, and anything kept as a transient was lost after one page view. The object cache drop-in now keeps transients in the database when no cache service answers, as WordPress does with no drop-in at all
* Fix: "Flush and pre-fetch" could sit at "Warming 0 of N pages" and then report that it stopped responding, because it waited for those scheduled tasks. An open plugin page, or any page with the admin bar, now warms the pages itself, so it also works on a site whose scheduled tasks cannot reach it
* A pre-fetch started from the admin bar keeps moving while you browse the site, and the admin bar shows its progress as it goes
* Stop now always stops: a batch that was half way through the list when you pressed it no longer finishes the run anyway
* The progress check waits for each answer before asking again, so a slow page never piles up requests

= 1.3.0 =
* New: Reduce background work. Turn off the emoji script, embeds, front-end Dashicons and the extra head tags, and slow down or limit the background activity of an open admin tab. Every option is off by default and applies only to this site
* New: Database cleanup. Shows how many post revisions, auto-drafts, trashed posts, spam and binned comments, expired transients and orphaned rows can be removed, and removes them when you ask. Optionally weekly or monthly
* Nothing is removed without showing you the count first, and at least one revision per post is always kept
* Cleanup works in batches, so a large backlog takes a few presses rather than making the site unresponsive while it runs
* The post editor always keeps its background activity, so autosave and edit locking are unaffected
* Redesigned to match the Hostney control panel, and organised into tabs: Overview, Object cache, Optimisation and Activity
* Confirmations are now proper dialogs rather than browser pop-ups, so they can show exactly which sites an action affects
* Removing the object cache drop-in now asks first, and says what stops working

= 1.2.4 =
* Fixed: cache purging silently did nothing when the site was administered over a preview (.hostney.app) address. Hostney serves a site on whichever address you visit, so WordPress reported the preview hostname as the site address, and the purge was sent to the preview instead of to the live domain. Preview addresses do not cache, so the request failed and the live cache was never cleared - edits simply did not appear, with no error anywhere
* Purges are now always addressed to the site's own domain, whichever address you are signed in on
* The plugin page reports on the live domain for the same reason, so what it shows and what the buttons act on can no longer disagree
* Requires the Hostney platform helper, which is installed automatically. Until it arrives, the plugin behaves exactly as before

= 1.2.3 =
* Fixed: two WordPress sites on the same hosting account shared one set of object cache keys. There is one Redis or Memcached instance per account, and the cache key prefix was built from the database table prefix alone, so two installs both using the default wp_ prefix read and wrote each other's cached data. A site could serve a blank page with no error in the logs, because it was reading the other site's options and looking for a theme it does not have
* Cache keys are now namespaced by database name, install path and table prefix, so every site on an account is isolated
* WP_CACHE_KEY_SALT is honoured if it is defined, for installs that deliberately want to share a cache
* Upgrading starts every affected site with an empty object cache, which fills again on the next few requests
* Flushing the object cache now clears THIS site only. It previously emptied the whole instance, which cleared the cache of every other site on the account without telling anyone
* Installing or removing the drop-in is likewise scoped to this site, instead of clearing the account
* Removing the drop-in, or deactivating the plugin, now clears this site's entries and de-registers it, so nothing is left stranded in the shared instance
* New "Flush all sites on this account" button, which names the other sites before it does anything
* New "Account keyspace" panel showing how many entries each site holds, and how many are left over from sites that no longer exist
* Sites register themselves in the account instance so the panel and the hostney CLI can tell whose entries are whose
* Per-site clearing and the keyspace breakdown need Redis. Memcached cannot look up keys by prefix, so it offers only the account-wide flush and says so

= 1.2.2 =
* The admin bar item is now a menu: Purge cache, Flush and pre-fetch, and Cache settings, reachable from any page on the site. While a pre-fetch is running the menu label carries its progress
* New "Flush and pre-fetch" button: clears the page cache and then warms it back up in the background, with a progress bar on the plugin page
* Warming runs one page at a time so it never competes with real visitors for the site's PHP workers
* Requests go through the local nginx rather than the public hostname, so a site behind a CDN warms its own origin cache rather than an edge node
* If a whole run comes back with no page-cache header, the result says page caching looks switched off rather than reporting pages as warmed

= 1.2.1 =
* The object cache drop-in now updates itself when the plugin updates. Before this, updating the plugin left wp-content/object-cache.php untouched, so a site upgraded from 1.1.0 kept a Memcached-only drop-in and would have silently lost its object cache if the account switched to Redis
* The drop-in is stamped with the plugin version, and the admin page reports an out-of-date one instead of showing it as current
* Activating the plugin now installs the drop-in when nothing else owns the object-cache.php slot. Deactivating has always removed it, so the plugin could take the file away but never put it back - the only thing that created one was a button in the admin page

= 1.2.0 =
* Object cache now supports Redis as well as Memcached
* The drop-in detects the running engine at runtime, so switching engines in the control panel needs no action on the site
* Drop-in management moved out of the Memcached class; it is one file serving either engine
* wp_cache_supports('flush_group') now reports false. It reported true while only clearing the in-process array, which told WordPress a group flush had invalidated persistent entries when it had not

= 1.1.0 =
* Memcached object cache support and drop-in management

= 1.0.0 =
* Initial release
