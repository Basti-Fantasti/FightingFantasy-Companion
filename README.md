# Fighting Fantasy Companion

A record-keeping companion for solo play of *Fighting Fantasy* gamebooks. It
contains no gamebook text and does not resolve combat for you. It keeps an
honest log of your playthrough so you can focus on the book while keeping a
complete record of where you went, what you carried, and how your stats
changed. A built-in combat helper tracks an enemy's stats and records each
fight, but you still roll the dice and make the decisions.

UI is available in **German** (default) and **English**.

![License](https://img.shields.io/badge/license-see%20LICENSE-blue)
![Backend](https://img.shields.io/badge/backend-Delphi%20%2B%20DMVCFramework-red)
![Frontend](https://img.shields.io/badge/frontend-HTMX%20%2B%20Bulma-teal)
![Storage](https://img.shields.io/badge/storage-SQLite-lightgrey)

## Features

- **Decision-path tracking** - every section visited, every jump made, every
  revisit. The full chronological trail of your adventure, never just the
  current page.
- **Per-book configurable stats** - Skill, Stamina and Luck are standard, but
  each book defines its own set. *Sorcery!*-style titles get an extra *Magic*
  stat; you can also define **custom books** with arbitrary stat fields from
  the UI.
- **Inventory management** - pick up, drop, consume and use items as you go;
  starting inventory is seeded from the book definition. Each item keeps a
  stable identity and an optional description you can edit without rewriting
  your history, all through touch-friendly add and edit dialogs.
- **Spells / abilities** - for spell-using books, casting a spell is recorded
  and consumption is reverted on undo.
- **Soft-undo** - step back a move; stat changes, inventory pickups and spell
  uses are rolled back together.
- **Timeline view** - chronological list of every section, jump and event,
  paginated newest-first with a page size you choose.
- **Interactive graph view** - a Cytoscape.js graph of the sections you
  visited and the jumps between them. Revisits, branches and dead ends are
  visible at a glance.
- **Combat helper** - a "Kampf" dialog tracks an enemy's Skill and Stamina and
  counts the enemy down as you fight, with 1d6 / 2d6 rolls built in. Each
  resolved fight is recorded against the current step and shown on the
  timeline. You roll and decide; the app keeps score.
- **Per-book notes** - a Notizen tab for takeaways that carry across every run
  of a book. Tag a note with a section number to see it again when you reach
  that section.
- **Re-entry warning** - typing a destination you already visited this run
  highlights the field and shows which step you were there on, so you spot
  loops before you commit to them.
- **Previous-run insight** - a panel shows what your earlier runs of the same
  book did at your current section: where they went next, any fights, and your
  section notes.
- **Dice roller** - built-in d6 / 2d6 roller for stat checks and combat.
- **Multi-adventure** - keep several runs in parallel; switch between them
  freely.
- **Multi-user** - sign up with just username + password (no email). Each
  user's adventures are isolated.
- **Persistent login** - a remember-me cookie keeps you signed in across server
  restarts and redeploys for up to 30 days of inactivity, and a session that
  ends returns you to where you were after you sign back in.
- **Parchment / ink theme** - touch-friendly UI tuned for tablets next to an
  open book.
- **Localized** - full German and English interfaces, including localized
  stat names, item names and spell descriptions per book.
- **Seeded catalog** - *The Citadel of Chaos*, *The Warlock of Firetop
  Mountain* and *Deathtrap Dungeon* ship out of the box.

## Quick start (deployment)

You don't need to clone the repo. The image is published to the GitHub
Container Registry; only the deploy compose file is needed.

```bash
# 1. Fetch the deploy compose file and store it as docker-compose.yaml
curl -fsSLo docker-compose.yaml \
  https://raw.githubusercontent.com/Basti-Fantasti/FightingFantasy-Companion/main/docker/docker-compose.deploy.yaml

# 2. Bring it up
docker compose up -d

# 3. Open the app
xdg-open http://localhost:8099/signup
```

The SQLite database is persisted at `./data/ffcompanion.db` next to the
compose file. Sign up (username + password, no email), and you're in.

### Environment variables

| Variable           | Default                       | Purpose                                     |
|--------------------|-------------------------------|---------------------------------------------|
| `HTTP_PORT`        | `8080`                        | Port the server listens on (inside the container) |
| `DEFAULT_LANGUAGE` | `de`                          | Fallback when no language header / query param given |
| `DATABASE_PATH`    | `/app/data/ffcompanion.db`    | SQLite file path                            |
| `SEED_YAML_PATH`   | `/app/seed/books_seed.yaml`   | Book catalog seed file                      |
| `TZ`               | `Europe/Berlin`               | Container timezone                          |

To use a different host port, change the left-hand side of the `ports:`
mapping in `docker-compose.yaml` (e.g. `"9000:8080"`).

## Contributing

### Adding more books

The seeded catalog covers three titles. **PRs to add further Fighting
Fantasy books are very welcome** - they'll ship in the next release. Add an
entry to [`data/books_seed.yaml`](data/books_seed.yaml) following the
existing pattern (slug, English/German titles, per-book stats, starting
inventory, and - for spell-using titles - the spell list with localized
names and descriptions), then open a pull request.

### Translations

UI strings live in [`l10n/de.json`](l10n/de.json) and
[`l10n/en.json`](l10n/en.json). If you'd like to see another UI language,
or you spot a wording that could be improved, please **open a pull request**
with the new catalog, or **open a GitHub issue** describing what's missing
and we'll coordinate from there.

## Project layout

```
controllers/   DMVC HTTP controllers (one per resource)
models/        Plain record types
services/      Business logic (auth, catalog, graph builder, state folding)
repositories/  FireDAC SQLite access
webmodule/     DMVC engine wiring + migrations + seed-on-boot
templates/     TemplatePro views (pages, layouts, partials)
static/        Bulma, HTMX, Cytoscape, app.css, app.js
l10n/          Flat-JSON message catalogs (de.json, en.json)
data/          books_seed.yaml + SQLite at runtime
docker/        Dockerfile + docker-compose.yaml + docker-compose.deploy.yaml
tests/         DUnitX test suite
```

## Tests

```bash
# Build the test runner ./tests/FFCompanionTests.dproj using the Delphi IDE (Win64 only)

# Run:
tests/bin/Win64/Debug/FFCompanionTests.exe
```

113 tests cover migrations, repositories (including combat records and
per-book notes), services (auth, localized title, YAML reader, book catalog,
state folding, graph builder), and one end-to-end HTTP playthrough that drives
a 6-step adventure (with an undo) and asserts the resulting `graph.json` shape.
