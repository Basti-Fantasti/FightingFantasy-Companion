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
- **Inventory management** - items are grouped by category and can be searched.
  Change quantities with "+" and "-" directly in the list. The starting
  inventory comes from the book definition, and you can add your own items with
  a description, charges and a stat effect.
- **Potions and spell gems** - using one consumes a charge and applies its
  effect to your stats. Undo restores both.
- **Spells / abilities** - for spell-using books, casting a spell is recorded
  and consumption is reverted on undo.
- **Soft-undo** - step back a move; stat changes, inventory pickups and spell
  uses are rolled back together.
- **Timeline view** - chronological list of every section with the items gained
  and lost, stat changes and fights of each step. It is paginated newest-first
  with a page size you choose.
- **Interactive graph view** - a Cytoscape.js graph of the sections you
  visited and the jumps between them. Revisits, branches and dead ends are
  visible at a glance.
- **Combat helper** - a "Kampf" dialog shows your own Skill, Stamina and Luck
  next to the enemy's values. You count the hits on both sides and roll 1d6 or
  2d6 in the dialog, with an optional dice animation. The fight and your losses
  are saved together and shown on the timeline.
- **Per-book notes** - a Notizen tab for takeaways that carry across every run
  of a book. Tag a note with a section number to see it again when you reach
  that section.
- **Re-entry warning** - typing a destination you already visited this run
  highlights the field and shows which step you were there on, so you spot
  loops before you commit to them.
- **Previous-run insight** - a panel shows what your earlier runs of the same
  book did at your current section: where they went next, any fights, and your
  section notes.
- **Dice roller** - built-in roller with 1d6 and 2d6. A book can define other
  dice in the seed file.
- **Book switch** - move a running adventure to another book. A preview shows
  which stats carry over. Your path, inventory and fights are kept.
- **Settings per device** - switch the dice animation on or off behind the gear
  icon in the top bar.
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
  Mountain*, *Deathtrap Dungeon*, *The Forest of Doom* and *Scorpion Swamp* ship
  out of the box.

## Quick start (deployment)

You don't need to clone the repo. The image is published to the GitHub
Container Registry; only the deploy compose file is needed.

```bash
# 1. Fetch the deploy compose file and store it as docker-compose.yaml
curl -fsSLo docker-compose.yaml \
  https://raw.githubusercontent.com/Basti-Fantasti/FightingFantasy-Companion/master/docker/docker-compose.deploy.yaml

# 2. Bring it up
docker compose up -d

# 3. Open the app
xdg-open http://localhost:8099/signup
```

The SQLite database is stored in the Docker volume `ffcompanion-data`. Sign up (username + password, no email), and you're in.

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

The seeded catalog covers five titles. **PRs to add further Fighting
Fantasy books are very welcome** - they'll ship in the next release. Add an
entry to [`data/books_seed.yaml`](data/books_seed.yaml) and open a pull request.
An entry has a slug, English and German titles, stats and the starting inventory.
Dice, potions and spells with localized names are optional.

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

151 tests cover migrations, repositories, services and the HTTP layer. Twelve of
them are end-to-end tests that start the server with a temporary database. One
drives a 6-step adventure (with an undo) and asserts the resulting `graph.json`
shape.
