# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
