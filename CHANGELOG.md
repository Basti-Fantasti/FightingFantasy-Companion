# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - 2026-12-30

### Added
- Two new books in the catalog: *The Forest of Doom* and *Scorpion Swamp*.
- Potions with charges. In *Deathtrap Dungeon* and *The Forest of Doom* you choose one of three potions when you create the adventure. Drinking it uses up a charge and restores the matching stat to its initial value. The Potion of Fortune restores Luck to the initial value plus one.
- The twelve spell gems of *Scorpion Swamp*, grouped by neutral, good and evil. You can carry any number of each.
- Inventory groups for equipment, potions, spell gems, provisions, treasure and other items. Groups can be collapsed. A search field appears from ten items on.
- "+" and "-" buttons on each inventory row, and a "Benutzen" button for potions and gems. An item that reaches zero leaves the list, and a message offers to undo the change.
- Your own items can have a category, charges and a stat effect.
- The add dialog can stay open to record several finds in a row. Adding an item that you already carry raises its quantity.
- Book switch for a running adventure. A preview lists the stats that carry over and those that are hidden. Steps, inventory, fights and dice rolls stay, and you choose which book notes move along.
- The combat dialog shows your own Skill, Stamina and Luck next to the enemy. Losses are counted during the fight and saved together with it.
- Dice animation in the combat dialog. It shows one or two rolling dice before the result appears.
- Settings dialog behind the gear icon in the top bar, with a switch for the dice animation. The setting applies to the current device. The animation is off by default on devices that request reduced motion.
- Each book can define its own dice in the seed file, for example `dice: 1d6, 2d6, 1d20`. The server rejects other dice.

### Changed
- Timeline entries now show what happened in each step: items gained and lost, potions used, and stat changes with their reason. Several changes to one stat within a step appear as one net change.
- The three manual checkboxes in the step form are gone. Markers set in earlier versions stay visible.
- The layout uses larger touch targets. In landscape format, tablets show the timeline beside stats and inventory. In portrait format, the stats stay visible at the top.
- The combat dialog places both fighters side by side and fits on a tablet without scrolling. Tapping the background no longer closes it.

### Fixed
- After an update, browsers could combine new pages with an outdated stylesheet or script. Static files now carry a version derived from their content, and browsers revalidate them.
- Undo and redo now refresh stats, inventory and timeline together.
- The buttons at the bottom of long dialogs were unreachable on small phones.

### Upgrade notes
- The database is migrated on the first start, and existing adventures are kept. Back up the database before you update. Returning to v0.2.0 with a migrated database is untested.

## [0.2.0] - 2026-06-01

### Added
- App version is now shown in the page footer, sourced from a single `APP_VERSION` constant in `TAppConfig`. On release, bump that constant, the `## [x.y.z]` heading in this file, and `IMAGE_TAG` in `docker/.env` together.
- Play-page timeline is now paginated: entries are shown newest-first with a "Load more" button and a 10/20/50 page-size selector. The chosen page size is persisted in `localStorage` and restored on the next visit.
- Persistent "remember me" login. You stay signed in across server restarts, redeploys, and browser restarts for up to 30 days of inactivity. A long-lived token is stored server-side (only its SHA-256 hash is persisted, in the `sessions` table) and carried in a secure `ff_remember` cookie (HttpOnly, SameSite=Lax, Secure behind an HTTPS proxy). The session is transparently re-established on the next request, and the token rotates on each top-level navigation for a sliding 30-day window.
- Graceful session expiry. When a session ends, you are redirected to the login page with a localized "session expired" notice (DE/EN) and returned to the page you were on after signing back in, via a safe `next` redirect that is whitelisted against open-redirect and injection.
- Expired remember-me tokens are purged on startup, and logging out now revokes the token server-side and clears the cookie.
- Inventory items now have a stable identity and an optional, player-authored description. Items are stored in a new `inventory_items` table (existing inventory is migrated automatically), so renaming an item or editing its description no longer rewrites your playthrough history.
- Add and edit inventory items through modals, mirroring the stat editor: a "+ Gegenstand" button opens an add dialog (name, quantity, description); clicking an item opens a dialog to view/edit its description, fix a typo in its name, adjust the quantity, or remove it.
- A "Kampf" button on the play page opens a combat modal to track an enemy's STAMINA countdown, with in-modal 2d6 and 1d6 rolls. Confirming records a structured fight against the current step, flags the step as a combat encounter, and displays the fight as a chip in the timeline.
- Per-book notes ("Notizen" tab) that persist across every run of a book, each optionally tagged with a section number.
- The next-step field is highlighted when you re-enter a section already visited in the current run, giving an immediate visual warning.
- A "previous runs here" panel on the play page shows what other runs of the same book did at the current section (next chapter, fights, section notes), and updates live as you advance.

### Changed
- Reworked the inventory panel: the inline add form and the inline delete button were replaced by the item modals above. Deleting an item now happens from the item dialog.

### Fixed
- Opening a deep link such as `/adventures/1` with an expired session showed a "cannot be loaded" / not-found error instead of redirecting to login. The auth gate now aborts the action and issues a proper redirect (302 for browsers, `HX-Redirect` for HTMX requests).
- Undoing the most recent step now rolls the "from" section of the next move back to the previous destination (it previously stayed on the undone section), and the step form updates live without a page reload.
- Adding an inventory item no longer requires a page refresh to take effect; item creation runs through a modal that refreshes the panel in place.

## [0.1.1] - 2026-05-29

### Fixed
- Container failed to start on a fresh host with `ESQLiteNativeException ... unable to open database file`. The data directory was a bind mount (`./data`), which Docker creates as `root` on first run, so the non-root `ff` user (UID 999) could not create the SQLite file. Both compose files now use a Docker-managed named volume (`ffcompanion-data`), which is initialized with the image directory's `ff:ff` ownership and is writable by the runtime user.

### Changed
- `docker/.env`: bumped `IMAGE_TAG` to `v0.1.1`.

## [0.1.0] - 2026-05-28

### Added
- Initial release of the Fighting Fantasy Companion DMVC server.
- Books catalog with seed data (Citadel of Chaos) and custom book creation.
- Authentication (login, signup, logout) with bcrypt password hashing.
- Adventures: dashboard, create form, play view, and state-folding service.
- Step logging with monotonic sequence and soft undo/redo, HTMX timeline refresh.
- Stat changes with undo-aware folding and touch-friendly stat editor.
- Inventory panel with gain/lose/modify events and folding.
- Spells and starting gear: spell catalog, casting (oldest-first), revert on undo.
- Dice roller (2d6, 1d6) with history.
- Cytoscape graph view backed by a graph builder service and revisit highlighting.
- DE/EN localization catalogs with key-parity test.
- SQLite migration runner and in-memory test harness.
- Dockerfile (Linux64) and docker-compose for deployment, with GHCR image tag.
